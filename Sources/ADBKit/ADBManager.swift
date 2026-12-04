import Foundation
import MirroringCore

/// Thread-safe actor managing all Android Debug Bridge (ADB) operations.
public actor ADBManager {
    public static let shared = ADBManager()

    private var cachedBinary: ResolvedBinary?
    private let diagnostics: DiagnosticsManager

    public init(
        binary: ResolvedBinary? = nil,
        diagnostics: DiagnosticsManager = .shared
    ) {
        self.cachedBinary = binary
        self.diagnostics = diagnostics
    }

    public func resolveADB() throws -> ResolvedBinary {
        if let cachedBinary, FileManager.default.isExecutableFile(atPath: cachedBinary.url.path) {
            return cachedBinary
        }
        guard let resolved = ADBBinaryResolver.resolve() else {
            throw MirroringError.adbNotInstalled
        }
        cachedBinary = resolved
        return resolved
    }

    public func versionString() async throws -> String {
        let adb = try resolveADB()
        let result = try await ADBProcessRunner.run(executableURL: adb.url, arguments: ["--version"])
        guard result.exitCode == 0 else {
            throw MirroringError.processFailed(command: "adb --version", exitCode: result.exitCode, stderr: result.stderr)
        }
        return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func listDevices() async throws -> [AndroidDevice] {
        let adb = try resolveADB()
        let result = try await ADBProcessRunner.run(executableURL: adb.url, arguments: ["devices", "-l"], timeoutSeconds: 8)
        guard result.exitCode == 0 else {
            throw MirroringError.processFailed(command: "adb devices -l", exitCode: result.exitCode, stderr: result.stderr)
        }
        return ADBOutputParsers.parseDevicesList(result.stdout)
    }

    /// Queries manufacturer, model, Android release version, SDK level, and IP address for an authorized device.
    public func enrichDeviceDetails(_ device: AndroidDevice) async throws -> AndroidDevice {
        guard device.adbState.isAuthorizedAndOnline else {
            return device
        }
        let validSerial = try PathValidator.validateADBSerial(device.serial)
        let adb = try resolveADB()

        let script = """
        echo "manufacturer=$(getprop ro.product.manufacturer)"
        echo "model=$(getprop ro.product.model)"
        echo "market=$(getprop ro.product.marketname)"
        echo "release=$(getprop ro.build.version.release)"
        echo "sdk=$(getprop ro.build.version.sdk)"
        """
        let result = try await ADBProcessRunner.run(
            executableURL: adb.url,
            arguments: ["-s", validSerial, "shell", script],
            timeoutSeconds: 8
        )
        guard result.exitCode == 0 else {
            return device
        }
        let props = ADBOutputParsers.parsePropsDictionary(result.stdout)
        var updated = device
        if let mfg = props["manufacturer"], !mfg.isEmpty { updated.manufacturer = mfg }
        if let mdl = props["model"], !mdl.isEmpty { updated.model = mdl }
        if let mkt = props["market"], !mkt.isEmpty { updated.marketName = mkt }
        if let rel = props["release"], !rel.isEmpty { updated.androidVersion = rel }
        if let sdkStr = props["sdk"], let sdk = Int(sdkStr) { updated.sdkInt = sdk }

        if updated.ipAddress == nil {
            let macGateway = (await HotspotNetworkDetector.detectCurrentCandidate())?.gatewayIP
            if let reachable = try? await queryBestReachableIPv4(serial: validSerial, macHotspotGatewayIP: macGateway) {
                updated.ipAddress = reachable.ip
                if reachable.isHotspot {
                    updated.hotspotGatewayIP = reachable.ip
                    if updated.transport == .wifi {
                        updated.transport = .hotspot
                    }
                }
            }
        }
        return updated
    }

    public func queryAndroidIPv4Interfaces(serial: String) async throws -> [AndroidNetworkInterfaceAddress] {
        let validSerial = try PathValidator.validateADBSerial(serial)
        let adb = try resolveADB()
        let result = try await ADBProcessRunner.run(
            executableURL: adb.url,
            arguments: ["-s", validSerial, "shell", "ip", "-4", "-o", "addr", "show"],
            timeoutSeconds: 5
        )
        guard result.exitCode == 0 else { return [] }
        return HotspotNetworkDetector.parseAndroidIPv4Interfaces(result.stdout)
    }

    public func queryBestReachableIPv4(serial: String, macHotspotGatewayIP: String?) async throws -> (ip: String, isHotspot: Bool)? {
        let interfaces = try await queryAndroidIPv4Interfaces(serial: serial)
        if let selected = HotspotNetworkDetector.selectBestReachableIP(from: interfaces, macHotspotGatewayIP: macHotspotGatewayIP) {
            return selected
        }
        if let fallback = try await queryDeviceWLANIPv4(serial: serial) {
            return (fallback, false)
        }
        return nil
    }

    public func queryDeviceWLANIPv4(serial: String) async throws -> String? {
        let validSerial = try PathValidator.validateADBSerial(serial)
        let adb = try resolveADB()
        let result = try await ADBProcessRunner.run(
            executableURL: adb.url,
            arguments: ["-s", validSerial, "shell", "ip", "-f", "inet", "addr", "show", "wlan0"],
            timeoutSeconds: 5
        )
        guard result.exitCode == 0 else { return nil }
        for line in result.stdout.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("inet ") {
                let parts = trimmed.split(separator: " ")
                if parts.count >= 2 {
                    return parts[1].split(separator: "/").first.map(String.init)
                }
            }
        }
        return nil
    }

    public func fetchBatteryInfo(serial: String) async throws -> ADBBatteryInfo {
        let validSerial = try PathValidator.validateADBSerial(serial)
        let adb = try resolveADB()
        let result = try await ADBProcessRunner.run(
            executableURL: adb.url,
            arguments: ["-s", validSerial, "shell", "dumpsys", "battery"],
            timeoutSeconds: 5
        )
        guard result.exitCode == 0 else {
            throw MirroringError.processFailed(command: "dumpsys battery", exitCode: result.exitCode, stderr: result.stderr)
        }
        return ADBOutputParsers.parseBatteryDump(result.stdout)
    }

    public func fetchPowerAndLockState(serial: String) async throws -> ADBPowerAndLockState {
        let validSerial = try PathValidator.validateADBSerial(serial)
        let adb = try resolveADB()
        let result = try await ADBProcessRunner.run(
            executableURL: adb.url,
            arguments: ["-s", validSerial, "shell", "dumpsys power | grep -E 'mWakefulness=|mInteractive=|mScreenState='; dumpsys window policy | grep -E 'isStatusBarKeyguard=|mShowingLockscreen=|mInputRestricted='"],
            timeoutSeconds: 5
        )
        return ADBOutputParsers.parsePowerAndKeyguardDump(result.stdout)
    }

    public func pair(host: String, port: Int, pairingCode: String) async throws -> String {
        let (cleanHost, cleanPort) = try PathValidator.validateHostAndPort(host: host, port: port)
        let cleanCode = try PathValidator.validatePairingCode(pairingCode)
        let adb = try resolveADB()

        await diagnostics.log(.info, category: "ADB", "Attempting wireless pairing to \(cleanHost):\(cleanPort)")
        var result = try await ADBProcessRunner.run(
            executableURL: adb.url,
            arguments: ["pair", "\(cleanHost):\(cleanPort)", cleanCode],
            timeoutSeconds: 20
        )
        var combined = (result.stdout + "\n" + result.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
        if combined.localizedCaseInsensitiveContains("Operation not permitted") {
            await killServer()
            result = try await ADBProcessRunner.run(
                executableURL: adb.url,
                arguments: ["pair", "\(cleanHost):\(cleanPort)", cleanCode],
                timeoutSeconds: 20
            )
            combined = (result.stdout + "\n" + result.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
            if combined.localizedCaseInsensitiveContains("Operation not permitted") {
                throw MirroringError.localNetworkPermissionDenied
            }
        }
        if result.exitCode != 0 || combined.localizedCaseInsensitiveContains("failed") {
            await diagnostics.log(.warning, category: "ADB", "Pairing failed for \(cleanHost):\(cleanPort): \(combined)")
            throw MirroringError.incorrectPairingCode
        }
        await diagnostics.log(.info, category: "ADB", "Wireless pairing succeeded for \(cleanHost):\(cleanPort)")
        return combined
    }

    public func connect(host: String, port: Int = 5555) async throws -> String {
        let (cleanHost, cleanPort) = try PathValidator.validateHostAndPort(host: host, port: port)
        let adb = try resolveADB()

        await diagnostics.log(.info, category: "ADB", "Connecting to \(cleanHost):\(cleanPort)")
        var result = try await ADBProcessRunner.run(
            executableURL: adb.url,
            arguments: ["connect", "\(cleanHost):\(cleanPort)"],
            timeoutSeconds: 12
        )
        var combined = (result.stdout + "\n" + result.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
        if combined.localizedCaseInsensitiveContains("Operation not permitted") {
            await killServer()
            result = try await ADBProcessRunner.run(
                executableURL: adb.url,
                arguments: ["connect", "\(cleanHost):\(cleanPort)"],
                timeoutSeconds: 12
            )
            combined = (result.stdout + "\n" + result.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
            if combined.localizedCaseInsensitiveContains("Operation not permitted") {
                throw MirroringError.localNetworkPermissionDenied
            }
        }
        if result.exitCode != 0
            || combined.localizedCaseInsensitiveContains("failed to connect")
            || combined.localizedCaseInsensitiveContains("cannot connect")
            || combined.localizedCaseInsensitiveContains("refused") {
            await diagnostics.log(.warning, category: "ADB", "ADB connect failed: \(combined)")
            if combined.localizedCaseInsensitiveContains("timed out") {
                throw MirroringError.connectionTimeout(endpoint: "\(cleanHost):\(cleanPort)")
            }
            throw MirroringError.processFailed(command: "adb connect", exitCode: result.exitCode, stderr: combined)
        }
        return combined
    }

    public func disconnect(endpoint: String? = nil) async throws {
        let adb = try resolveADB()
        var args = ["disconnect"]
        if let endpoint, !endpoint.isEmpty {
            let valid = try PathValidator.validateADBSerial(endpoint)
            args.append(valid)
        }
        _ = try await ADBProcessRunner.run(executableURL: adb.url, arguments: args, timeoutSeconds: 8)
    }

    public func enableTCPIP(serial: String, port: Int = 5555) async throws {
        let validSerial = try PathValidator.validateADBSerial(serial)
        guard (1024...65535).contains(port) else {
            throw MirroringError.invalidInput(detail: "TCP/IP port must be 1024–65535.")
        }
        let adb = try resolveADB()
        let result = try await ADBProcessRunner.run(
            executableURL: adb.url,
            arguments: ["-s", validSerial, "tcpip", "\(port)"],
            timeoutSeconds: 10
        )
        guard result.exitCode == 0 else {
            throw MirroringError.processFailed(command: "adb tcpip", exitCode: result.exitCode, stderr: result.stderr)
        }
    }

    public func listMDNSServices() async throws -> [DiscoveredMDNSService] {
        let adb = try resolveADB()
        let result = try await ADBProcessRunner.run(executableURL: adb.url, arguments: ["mdns", "services"], timeoutSeconds: 6)
        guard result.exitCode == 0 else {
            return []
        }
        return ADBOutputParsers.parseMDNSServices(result.stdout)
    }

    public func checkMDNSAvailable() async -> Bool {
        guard let adb = try? resolveADB() else { return false }
        guard let res = try? await ADBProcessRunner.run(executableURL: adb.url, arguments: ["mdns", "check"], timeoutSeconds: 5) else {
            return false
        }
        return res.exitCode == 0 && !res.stdout.localizedCaseInsensitiveContains("disabled")
    }

    public func reverse(serial: String, remote: String, local: String) async throws {
        let validSerial = try PathValidator.validateADBSerial(serial)
        let adb = try resolveADB()
        let result = try await ADBProcessRunner.run(
            executableURL: adb.url,
            arguments: ["-s", validSerial, "reverse", remote, local],
            timeoutSeconds: 8
        )
        guard result.exitCode == 0 else {
            throw MirroringError.processFailed(command: "adb reverse", exitCode: result.exitCode, stderr: result.stderr)
        }
    }

    public func removeReverse(serial: String, remote: String) async {
        guard let validSerial = try? PathValidator.validateADBSerial(serial),
              let adb = try? resolveADB() else { return }
        _ = try? await ADBProcessRunner.run(
            executableURL: adb.url,
            arguments: ["-s", validSerial, "reverse", "--remove", remote],
            timeoutSeconds: 5
        )
    }

    public func forward(serial: String, local: String, remote: String) async throws {
        let validSerial = try PathValidator.validateADBSerial(serial)
        let adb = try resolveADB()
        let result = try await ADBProcessRunner.run(
            executableURL: adb.url,
            arguments: ["-s", validSerial, "forward", local, remote],
            timeoutSeconds: 8
        )
        guard result.exitCode == 0 else {
            throw MirroringError.processFailed(command: "adb forward", exitCode: result.exitCode, stderr: result.stderr)
        }
    }

    public func removeForward(serial: String, local: String) async {
        guard let validSerial = try? PathValidator.validateADBSerial(serial),
              let adb = try? resolveADB() else { return }
        _ = try? await ADBProcessRunner.run(
            executableURL: adb.url,
            arguments: ["-s", validSerial, "forward", "--remove", local],
            timeoutSeconds: 5
        )
    }

    public func push(serial: String, localPath: String, remotePath: String, timeoutSeconds: TimeInterval = 60) async throws {
        let validSerial = try PathValidator.validateADBSerial(serial)
        let adb = try resolveADB()
        let result = try await ADBProcessRunner.run(
            executableURL: adb.url,
            arguments: ["-s", validSerial, "push", localPath, remotePath],
            timeoutSeconds: timeoutSeconds
        )
        guard result.exitCode == 0 else {
            throw MirroringError.processFailed(command: "adb push", exitCode: result.exitCode, stderr: result.stderr)
        }
    }

    public func pull(serial: String, remotePath: String, localPath: String, timeoutSeconds: TimeInterval = 60) async throws {
        let validSerial = try PathValidator.validateADBSerial(serial)
        let adb = try resolveADB()
        let result = try await ADBProcessRunner.run(
            executableURL: adb.url,
            arguments: ["-s", validSerial, "pull", remotePath, localPath],
            timeoutSeconds: timeoutSeconds
        )
        guard result.exitCode == 0 else {
            throw MirroringError.processFailed(command: "adb pull", exitCode: result.exitCode, stderr: result.stderr)
        }
    }

    public func shell(serial: String, arguments: [String], timeoutSeconds: TimeInterval = 15) async throws -> CommandResult {
        let validSerial = try PathValidator.validateADBSerial(serial)
        let adb = try resolveADB()
        return try await ADBProcessRunner.run(
            executableURL: adb.url,
            arguments: ["-s", validSerial, "shell"] + arguments,
            timeoutSeconds: timeoutSeconds
        )
    }

    public func installAPK(serial: String, apkURL: URL) async throws {
        let validSerial = try PathValidator.validateADBSerial(serial)
        let adb = try resolveADB()
        let result = try await ADBProcessRunner.run(
            executableURL: adb.url,
            arguments: ["-s", validSerial, "install", "-r", apkURL.path],
            timeoutSeconds: 45
        )
        guard result.exitCode == 0 else {
            throw MirroringError.processFailed(command: "adb install", exitCode: result.exitCode, stderr: result.stderr)
        }
    }

    public func reconnectOffline() async {
        guard let adb = try? resolveADB() else { return }
        _ = try? await ADBProcessRunner.run(executableURL: adb.url, arguments: ["reconnect", "offline"], timeoutSeconds: 6)
    }

    public func killServer() async {
        guard let adb = try? resolveADB() else { return }
        _ = try? await ADBProcessRunner.run(executableURL: adb.url, arguments: ["kill-server"], timeoutSeconds: 5)
    }
}
