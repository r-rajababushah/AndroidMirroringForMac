import Foundation
import MirroringCore
import Network

/// Combines Bonjour/mDNS (`_adb-tls-connect._tcp`, `_adb-tls-pairing._tcp`), `adb mdns services`, and `adb devices -l`
/// using an event-driven architecture that pauses background polling when idle.
@MainActor
public final class DeviceDiscoveryManager: NSObject, ObservableObject {
    @Published public private(set) var attachedADBDevices: [AndroidDevice] = []
    @Published public private(set) var mdnsConnectServices: [DiscoveredMDNSService] = []
    @Published public private(set) var mdnsPairingServices: [DiscoveredMDNSService] = []
    @Published public private(set) var detectedHotspotGateway: HotspotCandidate?
    @Published public private(set) var isLocalNetworkReachable: Bool = true
    @Published public private(set) var isWifiConnected: Bool = true
    @Published public private(set) var isMDNSSupported: Bool = true
    @Published public private(set) var lastScanError: MirroringError?

    private let adb: ADBManager
    private let diagnostics: DiagnosticsManager
    private var pathMonitor: NWPathMonitor?
    private let monitorQueue = DispatchQueue(label: "com.androidmirroring.discovery.network", qos: .utility)

    private var connectBrowser: NWBrowser?
    private var pairingBrowser: NWBrowser?
    private var activeNetServices: [String: NetService] = [:]
    private var resolvedBonjourEndpoints: [String: DiscoveredMDNSService] = [:]

    private var refreshTask: Task<Void, Never>?
    private var isMonitoringActive = false

    public init(adb: ADBManager = .shared, diagnostics: DiagnosticsManager = .shared) {
        self.adb = adb
        self.diagnostics = diagnostics
        super.init()
    }

    public func startMonitoring(pollIntervalSeconds: TimeInterval = 4.0) {
        guard !isMonitoringActive else { return }
        isMonitoringActive = true
        startPathMonitor()
        startBonjourBrowsers()

        refreshTask = Task { [weak self] in
            while let self, !Task.isCancelled, self.isMonitoringActive {
                await self.refreshNow()
                try? await Task.sleep(nanoseconds: UInt64(pollIntervalSeconds * 1_000_000_000))
            }
        }
    }

    public func stopMonitoring() {
        isMonitoringActive = false
        refreshTask?.cancel()
        refreshTask = nil
        connectBrowser?.cancel()
        connectBrowser = nil
        pairingBrowser?.cancel()
        pairingBrowser = nil
        pathMonitor?.cancel()
        pathMonitor = nil
        for (_, ns) in activeNetServices {
            ns.stop()
        }
        activeNetServices.removeAll()
    }

    public func refreshNow() async {
        isMDNSSupported = await adb.checkMDNSAvailable()
        detectedHotspotGateway = await HotspotNetworkDetector.detectCurrentCandidate()

        do {
            let rawDevices = try await adb.listDevices()
            var enriched: [AndroidDevice] = []
            for dev in rawDevices {
                if dev.adbState.isAuthorizedAndOnline {
                    let existing = attachedADBDevices.first(where: { $0.serial == dev.serial && !$0.model.isEmpty && $0.sdkInt > 0 })
                    if let existing, existing.adbState == dev.adbState {
                        var merged = dev
                        merged.manufacturer = existing.manufacturer
                        merged.model = existing.model
                        merged.marketName = existing.marketName
                        merged.androidVersion = existing.androidVersion
                        merged.sdkInt = existing.sdkInt
                        merged.ipAddress = merged.ipAddress ?? existing.ipAddress
                        enriched.append(merged)
                    } else {
                        let details = (try? await adb.enrichDeviceDetails(dev)) ?? dev
                        enriched.append(details)
                    }
                } else {
                    enriched.append(dev)
                }
            }
            attachedADBDevices = enriched
            lastScanError = nil
        } catch let err as MirroringError {
            lastScanError = err
        } catch {
            lastScanError = .processFailed(command: "adb devices", exitCode: -1, stderr: error.localizedDescription)
        }

        let adbMDNS = (try? await adb.listMDNSServices()) ?? []
        mergeDiscoveredServices(adbMDNS: adbMDNS)
    }

    private func mergeDiscoveredServices(adbMDNS: [DiscoveredMDNSService]) {
        var connectMap: [String: DiscoveredMDNSService] = [:]
        var pairingMap: [String: DiscoveredMDNSService] = [:]

        for svc in resolvedBonjourEndpoints.values + adbMDNS {
            switch svc.kind {
            case .tlsConnect, .tcpLegacy:
                connectMap["\(svc.host):\(svc.port)"] = svc
            case .tlsPairing:
                pairingMap["\(svc.host):\(svc.port)"] = svc
            }
        }

        mdnsConnectServices = connectMap.values.sorted { $0.serviceName < $1.serviceName }
        mdnsPairingServices = pairingMap.values.sorted { $0.serviceName < $1.serviceName }
    }

    private func startPathMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let reachable = (path.status == .satisfied)
                let wifi = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
                let changed = (self.isLocalNetworkReachable != reachable || self.isWifiConnected != wifi)
                self.isLocalNetworkReachable = reachable
                self.isWifiConnected = wifi
                if changed {
                    await self.diagnostics.log(.info, category: "Discovery", "Network path changed: status=\(path.status), wifiOrEth=\(wifi)")
                    if reachable {
                        await self.refreshNow()
                    }
                }
            }
        }
        monitor.start(queue: monitorQueue)
        pathMonitor = monitor
    }

    private func startBonjourBrowsers() {
        let params = NWParameters.tcp
        params.includePeerToPeer = false

        let cBrowser = NWBrowser(for: .bonjour(type: "_adb-tls-connect._tcp", domain: "local."), using: params)
        cBrowser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor [weak self] in
                self?.handleBrowseResults(results, kind: .tlsConnect)
            }
        }
        cBrowser.start(queue: monitorQueue)
        connectBrowser = cBrowser

        let pBrowser = NWBrowser(for: .bonjour(type: "_adb-tls-pairing._tcp", domain: "local."), using: params)
        pBrowser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor [weak self] in
                self?.handleBrowseResults(results, kind: .tlsPairing)
            }
        }
        pBrowser.start(queue: monitorQueue)
        pairingBrowser = pBrowser
    }

    private func handleBrowseResults(_ results: Set<NWBrowser.Result>, kind: DiscoveredMDNSService.Kind) {
        for result in results {
            if case let .service(name, type, domain, _) = result.endpoint {
                let key = "\(kind.rawValue):\(name)"
                if activeNetServices[key] == nil {
                    let netService = NetService(domain: domain, type: type, name: name)
                    netService.delegate = self
                    activeNetServices[key] = netService
                    netService.resolve(withTimeout: 4.0)
                }
            }
        }
    }
}

extension DeviceDiscoveryManager: NetServiceDelegate {
    nonisolated public func netServiceDidResolveAddress(_ sender: NetService) {
        let name = sender.name
        let type = sender.type
        let port = sender.port
        let addresses = sender.addresses ?? []
        let resolvedHost = Self.extractIPv4String(from: addresses) ?? sender.hostName?.trimmingCharacters(in: CharacterSet(charactersIn: "."))

        Task { @MainActor [weak self] in
            guard let self, let host = resolvedHost, port > 0 else { return }
            let kind: DiscoveredMDNSService.Kind = type.contains("_adb-tls-pairing") ? .tlsPairing : .tlsConnect
            let service = DiscoveredMDNSService(serviceName: name, kind: kind, host: host, port: port)
            self.resolvedBonjourEndpoints["\(kind.rawValue):\(name)"] = service
            self.mergeDiscoveredServices(adbMDNS: [])
        }
    }

    private nonisolated static func extractIPv4String(from addresses: [Data]) -> String? {
        for addrData in addresses {
            let ip: String? = addrData.withUnsafeBytes { rawBuffer -> String? in
                guard let base = rawBuffer.baseAddress else { return nil }
                let sockaddrPtr = base.assumingMemoryBound(to: sockaddr.self)
                if Int32(sockaddrPtr.pointee.sa_family) == AF_INET {
                    var inAddr = base.assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
                    var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    guard inet_ntop(AF_INET, &inAddr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else {
                        return nil
                    }
                    return String(cString: buffer)
                }
                return nil
            }
            if let ip {
                return ip
            }
        }
        return nil
    }
}
