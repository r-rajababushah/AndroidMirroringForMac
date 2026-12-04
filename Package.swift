// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "AndroidMirroring",
    platforms: [
        .macOS(.v12)
    ],
    products: [
        .library(name: "MirroringCore", targets: ["MirroringCore"]),
        .library(name: "ADBKit", targets: ["ADBKit"]),
        .library(name: "ScrcpyKit", targets: ["ScrcpyKit"]),
        .library(name: "CompanionBridge", targets: ["CompanionBridge"]),
        .executable(name: "AndroidMirroringApp", targets: ["AndroidMirroringApp"]),
    ],
    targets: [
        .target(
            name: "MirroringCore",
            dependencies: [],
            swiftSettings: [
                .enableUpcomingFeature("StrictConcurrency")
            ]
        ),
        .target(
            name: "ADBKit",
            dependencies: ["MirroringCore"],
            swiftSettings: [
                .enableUpcomingFeature("StrictConcurrency")
            ]
        ),
        .target(
            name: "ScrcpyKit",
            dependencies: ["MirroringCore", "ADBKit"],
            swiftSettings: [
                .enableUpcomingFeature("StrictConcurrency")
            ]
        ),
        .target(
            name: "CompanionBridge",
            dependencies: ["MirroringCore", "ADBKit"],
            swiftSettings: [
                .enableUpcomingFeature("StrictConcurrency")
            ]
        ),
        .executableTarget(
            name: "AndroidMirroringApp",
            dependencies: [
                "MirroringCore",
                "ADBKit",
                "ScrcpyKit",
                "CompanionBridge"
            ],
            resources: [
                .process("Resources")
            ],
            swiftSettings: [
                .enableUpcomingFeature("StrictConcurrency")
            ]
        ),
        .testTarget(
            name: "MirroringCoreTests",
            dependencies: ["MirroringCore"]
        ),
        .testTarget(
            name: "ADBKitTests",
            dependencies: ["ADBKit", "MirroringCore"]
        ),
        .testTarget(
            name: "ScrcpyKitTests",
            dependencies: ["ScrcpyKit", "MirroringCore", "ADBKit"]
        ),
        .testTarget(
            name: "CompanionBridgeTests",
            dependencies: ["CompanionBridge", "MirroringCore"]
        ),
    ]
)
