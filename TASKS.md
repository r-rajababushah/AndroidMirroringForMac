# TASKS.md — Development Execution Checklist

## Phase 0 — Environment & Research
- [x] Detect Mac model (`MacBookPro15,2`), CPU (`Intel Core i7-8569U`), RAM (`16 GB`), GPU (`Intel Iris Plus Graphics 655`), macOS (`15.8.3`), Swift (`6.1.2`), VideoToolbox HW H.264/HEVC
- [x] Verify ADB (`37.0.1`) and Android SDK / Kotlin / build-tools availability
- [x] Download, SHA-256 verify, and inspect official `Genymobile/scrcpy v5.0.1` source, server protocol, CLI options, dylib dependencies, and Apache-2.0 license
- [x] Author `AGENTS.md`, `FEASIBILITY.md`, `ARCHITECTURE.md`, `IMPLEMENTATION_PLAN.md`, `TASKS.md`
- [x] Initialize `.gitignore` and Git milestone tracking

## Phase 1 — Minimum Working Core
- [x] Create `Package.swift` and modular directory structure
- [x] Implement `MirroringCore` (models, hardware probe, settings, Keychain, diagnostics, validators)
- [x] Implement `ADBKit` core (`ADBBinaryResolver`, `ADBManager`, USB device detection)
- [x] Implement `ScrcpyKit` Phase 1 managed subprocess runner (`SubprocessScrcpyRunner`)
- [x] Implement Phase 1 UI (device detection, Connect, screen-off toggle, Disconnect)
- [x] Compile (`swift build`) and pass Phase 1 unit tests (`swift test`)

## Phase 2 — Wireless Discovery, Pairing & Recovery
- [x] Implement `DeviceDiscoveryManager` (`NWBrowser` mDNS + `adb mdns services`)
- [x] Implement `HotspotNetworkDetector` & Phone Personal Hotspot gateway / SoftAP support
- [x] Implement `DevicePairingManager` (pairing code, manual IP:port, USB-to-WiFi/Hotspot, multi-device persistence)
- [x] Implement `ConnectionManager` & `SessionManager` (auto-reconnect, Mac sleep/wake, Wi-Fi transitions, timeout, cancellation)
- [x] Implement Onboarding wizard & Dependency checker UI

## Phase 3 — Native Mirroring Engine & Native macOS UI
- [x] Implement `scrcpy v5.0.1` wire protocol (tunnel, demuxer, control serializer, device message parser)
- [x] Implement `VideoToolboxDecoder` (Annex-B -> AVCC/HVCC, HW decode + SW fallback, error recovery)
- [x] Implement `MetalVideoRenderer` (`CVMetalTextureCache` NV12 -> RGB shader, Retina scaling)
- [x] Implement `RemoteInputManager` (touch, mouse, scroll, pinch-to-zoom, keyboard, Unicode, modifier safety)
- [x] Implement `DisplayPowerManager` (screen-off control, lock-screen handling)
- [x] Build iPhone Mirroring-inspired window chrome, hover toolbar, menu bar, shortcuts, accessibility

## Phase 4 — Audio, Profiles & Intel Optimization
- [x] Implement `AudioStreamDecoder` + `AVAudioEngine` (RAW + AAC/FLAC, AirPods/headphone routing, mute/volume)
- [x] Implement 4 performance profiles + thermal/inactivity optimization + Intel default selection
- [x] Build full 8-tab Settings window

## Phase 5 — Productivity Features & Dashboard
- [x] Implement bidirectional clipboard (`NSPasteboard` + loop prevention)
- [x] Implement Finder drag-and-drop & bidirectional `FileTransferManager`
- [x] Implement screenshot capture & `AVAssetWriter` MP4 screen recording
- [x] Implement Android App Launcher & Device Dashboard

## Phase 6 — Optional Kotlin Android Companion
- [x] Author Kotlin Android Companion app (`NotificationListenerService`, `LauncherApps`, telemetry, authenticated socket)
- [x] Compile & sign `AndroidCompanion.apk` offline
- [x] Integrate `CompanionBridge` & `UNUserNotificationCenter` notification forwarding on macOS

## Phase 7 — Quality Assurance & Benchmarking
- [x] Complete unit & integration test suites (`MirroringCoreTests`, `ADBKitTests`, `ScrcpyKitTests`, `CompanionBridgeTests`)
- [x] Verify security invariants, memory leaks, loopback decode/render benchmarks, and document physical-device testing scope

## Phase 8 — Packaging & Distribution
- [x] Build ad-hoc signed `Android Mirroring.app` (`x86_64`)
- [x] Create Intel-compatible `.dmg` installer
- [x] Complete `README.md` & `Documentation/` (`USER_GUIDE.md`, `SECURITY.md`, `KNOWN_LIMITATIONS.md`, `RELEASE_AND_SIGNING.md`, `THIRD_PARTY_LICENSES.md`)
