import CoreMedia
import Foundation
import Metal
import VideoToolbox

public struct GPUDeviceInfo: Sendable, Codable, Equatable, Identifiable {
    public var id: String { "\(name)-\(registryID)" }
    public let name: String
    public let registryID: UInt64
    public let isLowPower: Bool
    public let isHeadless: Bool
    public let isRemovable: Bool
    public let recommendedMaxWorkingSetBytes: UInt64

    public var isIntegratedIntel: Bool {
        name.localizedCaseInsensitiveContains("Intel")
    }

    public var isDiscreteAMD: Bool {
        name.localizedCaseInsensitiveContains("AMD") || name.localizedCaseInsensitiveContains("Radeon")
    }
}

public struct HostCapabilities: Sendable, Codable, Equatable {
    public let macModelIdentifier: String
    public let cpuBrand: String
    public let architecture: String
    public let isIntel: Bool
    public let isAppleSilicon: Bool
    public let logicalCores: Int
    public let physicalMemoryBytes: UInt64
    public let macOSVersionString: String
    public let gpus: [GPUDeviceInfo]
    public let supportsHardwareH264Decode: Bool
    public let supportsHardwareHEVCDecode: Bool

    public var recommendedDefaultProfile: PerformanceProfile {
        PerformanceProfile.recommendedDefault(isIntel: isIntel)
    }

    public var physicalMemoryGB: Double {
        Double(physicalMemoryBytes) / 1_073_741_824.0
    }
}

public enum SystemCapabilityProbe {
    public static func detect() -> HostCapabilities {
        let model = sysctlString("hw.model") ?? "Unknown Mac"
        let cpuBrand = sysctlString("machdep.cpu.brand_string") ?? "Unknown CPU"

        #if arch(x86_64)
        let arch = "x86_64"
        let isIntel = true
        let isAppleSilicon = false
        #elseif arch(arm64)
        let arch = "arm64"
        let isIntel = false
        let isAppleSilicon = true
        #else
        let arch = "unknown"
        let isIntel = false
        let isAppleSilicon = false
        #endif

        let osVer = ProcessInfo.processInfo.operatingSystemVersion
        let osString = "\(osVer.majorVersion).\(osVer.minorVersion).\(osVer.patchVersion)"

        let metalDevices = MTLCopyAllDevices()
        let gpuInfos = metalDevices.map { device in
            GPUDeviceInfo(
                name: device.name,
                registryID: device.registryID,
                isLowPower: device.isLowPower,
                isHeadless: device.isHeadless,
                isRemovable: device.isRemovable,
                recommendedMaxWorkingSetBytes: device.recommendedMaxWorkingSetSize
            )
        }

        let hwH264 = VTIsHardwareDecodeSupported(kCMVideoCodecType_H264)
        let hwHEVC = VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)

        return HostCapabilities(
            macModelIdentifier: model,
            cpuBrand: cpuBrand,
            architecture: arch,
            isIntel: isIntel,
            isAppleSilicon: isAppleSilicon,
            logicalCores: ProcessInfo.processInfo.processorCount,
            physicalMemoryBytes: ProcessInfo.processInfo.physicalMemory,
            macOSVersionString: osString,
            gpus: gpuInfos,
            supportsHardwareH264Decode: hwH264,
            supportsHardwareHEVCDecode: hwHEVC
        )
    }

    private static func sysctlString(_ name: String) -> String? {
        var size: size_t = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else {
            return nil
        }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else {
            return nil
        }
        return String(cString: buffer)
    }
}
