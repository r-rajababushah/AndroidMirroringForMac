# IMPLEMENTATION_PLAN.md — Phased Delivery Roadmap

## Phase 0 — Environment Audit & Specification (Current)
- Detect hardware, macOS SDKs, Swift 6.1.2, ADB `37.0.1`, Intel Iris Plus Graphics 655, VideoToolbox HW H.264/HEVC support, Android SDK/Kotlin tools.
- Download, SHA-256 verify, and inspect official `Genymobile/scrcpy v5.0.1` binaries and source code.
- Produce `AGENTS.md`, `FEASIBILITY.md`, `ARCHITECTURE.md`, `IMPLEMENTATION_PLAN.md`, `TASKS.md`.

## Phase 1 — Minimum Working Core (USB + Managed scrcpy)
- Initialize SwiftPM multi-target package (`Package.swift` targeting macOS 12+ x86_64, structured for arm64).
- Implement `MirroringCore` (hardware probe, settings, diagnostics, models, path validation, Keychain).
- Implement `ADBKit` (`ADBBinaryResolver`, safe `Process` runner, `adb devices -l` parser, USB device monitor, error classification).
- Implement `ScrcpyKit` Milestone 1 (`SubprocessScrcpyRunner` executing pinned `scrcpy v5.0.1` with `--turn-screen-off`, configurable bitrate/max-size/fps, graceful SIGTERM/cleanup).
- Build Phase 1 macOS SwiftUI/AppKit app capable of detecting authorized USB devices, starting a session with physical display off, toggling screen/disconnecting gracefully.
- Compile and verify with `swift build` & `swift test`.

## Phase 2 — Wireless Discovery, Pairing & Connection Recovery
- Implement `DeviceDiscoveryManager` combining `NWBrowser` (`_adb-tls-connect._tcp`, `_adb-tls-pairing._tcp`) and `adb mdns services`.
- Implement `DevicePairingManager` handling Android 11+ wireless pairing codes (`adb pair host:port code`), manual IP:port connect, USB-to-TCP/IP transition (`adb tcpip 5555`), separate pairing vs connection ports, and Keychain/store persistence for multiple paired phones (rename, forget, reconnect).
- Implement `ConnectionManager` & `SessionManager` state machine: Mac sleep/wake (`NSWorkspace.willSleepNotification` / `didWakeNotification`), Wi-Fi path transitions (`NWPathMonitor`), IP/port change re-discovery, exponential backoff reconnection, timeout, and graceful cancellation.
- Build polished first-launch Onboarding & Dependency Check UI + Device Hub UI.

## Phase 3 — Native Mirroring Engine & Apple-Inspired macOS UI
- Implement native `ScrcpyKit` v5.0.1 protocol engine:
  - Reverse/forward ADB tunnel + BSD socket stream demuxers (`Video`, `Audio`, `Control`).
  - `VideoToolboxDecoder` (Annex-B parser, SPS/PPS/VPS -> `CMVideoFormatDescription`, `VTDecompressionSession` with HW acceleration + SW fallback, error recovery & keyframe reset).
  - `MetalVideoRenderer` (`MTKView` / `CVMetalTextureCache` NV12 -> RGB shaders, Retina scaling, aspect preservation).
  - `RemoteInputManager` (mouse click, drag, swipe, double-click, long press, two-finger scroll, pinch-to-zoom, Unicode/emoji text injection, hardware key mapping, stuck-touch/modifier release guard).
  - `DisplayPowerManager` (`TYPE_SET_DISPLAY_POWER`, screen-off session management, lock-screen detection guidance).
- Build minimal native macOS window chrome (rounded corners, transparent titlebar, edge-to-edge phone view, portrait/landscape live resizing, always-on-top/floating mode, full-screen, hover-revealed top toolbar, native menu bar + customizable keyboard shortcuts, VoiceOver accessibility labels).

## Phase 4 — Audio Forwarding, Profiles & Intel Optimization
- Implement `AudioStreamDecoder` + `AVAudioEngine` (`RAW` PCM + `AudioToolbox` `AAC`/`FLAC` decode, route changes for speakers/AirPods/headphones, mute/volume, non-fatal audio disable handling).
- Implement 4 engineering performance profiles (`Battery Saver`, `Balanced` [Intel default], `High Quality`, `Maximum Quality`), thermal-state observer (`ProcessInfo.thermalStateDidChangeNotification`), inactivity frame throttling, and real measured session telemetry (FPS, latency estimate, bitrate, codec, resolution).
- Build Settings window covering all 8 requested sections (`General`, `Display`, `Audio`, `Input`, `Devices`, `Notifications`, `Privacy & Security`, `Advanced` with sanitized diagnostics export).

## Phase 5 — Productivity Features & Device Dashboard
- Implement bidirectional `ClipboardManager` (`NSPasteboard` change-count polling + `TYPE_GET_CLIPBOARD` / `TYPE_SET_CLIPBOARD` + loop prevention, privacy toggle, zero clipboard logging).
- Implement `FileTransferManager` (Finder drag-and-drop onto mirroring window, multi-file & folder push/pull, progress/speed, cancel/retry, duplicate handling, SHA-256 verification, media scan broadcast `TYPE_SCAN_FILE`, safe destination handling).
- Implement `ScreenshotCapture` (PNG save + copy to clipboard) & `MP4ScreenRecorder` (`AVAssetWriter` video + optional forwarded audio + visible recording badge).
- Implement `AppLauncherView` (fetch apps via `scrcpy-server list_apps` or Companion, search, favorites, recent apps, launch via `TYPE_START_APP`).
- Implement `DeviceDashboardView` (verified device metadata, battery %, charging, connection type/quality, live codec/FPS/bitrate/resolution/display state).

## Phase 6 — Optional Kotlin Android Companion App & Notification Bridge
- Build `AndroidCompanion/` Kotlin app (compile offline to `AndroidCompanion.apk` via `kotlinc` + Android SDK + `d8` + `apksigner`):
  - `NotificationListenerService` with per-app privacy/OTP safeguards.
  - `LauncherApps` icon/app JSON provider.
  - Battery/device status provider.
  - Authenticated local socket server (`android_mirroring_companion`) + optional LAN TLS+HMAC channel.
- Integrate `CompanionBridge` & `UNUserNotificationCenter` `NotificationBridge` on macOS (display notifications with app name/icon, click to open app on phone, dismissal sync, Mac-lock privacy suspension via `LocalAuthentication` / `DistributedNotificationCenter`).

## Phase 7 — Quality Assurance & Benchmarking
- Run unit tests across all 4 test targets (`MirroringCoreTests`, `ADBKitTests`, `ScrcpyKitTests`, `CompanionBridgeTests`) including protocol byte-vector conformance against `scrcpy v5.0.1` C/Java tests, VideoToolbox synthetic H.264 IDR decode test, AudioToolbox loopback, coordinate mapping, security injection/path-traversal tests, and memory leak profiling (`leaks` / allocations).
- Measure and document actual launch time, CPU/memory footprint, and decode latency on this Intel i7 MacBook Pro (distinguishing loopback benchmarks from physical phone testing).

## Phase 8 — Distribution & Documentation
- Build ad-hoc signed `Android Mirroring.app` (`x86_64` native) embedding pinned `scrcpy-server`, `adb`, `scrcpy`, `AndroidCompanion.apk`, and `THIRD_PARTY_LICENSES.md`.
- Generate `Android-Mirroring-v1.0.0-macOS-x86_64.dmg`.
- Complete `README.md`, `Documentation/USER_GUIDE.md`, `Documentation/SECURITY.md`, `Documentation/KNOWN_LIMITATIONS.md`, `Documentation/RELEASE_AND_SIGNING.md`, `Scripts/setup_dependencies.sh`.
