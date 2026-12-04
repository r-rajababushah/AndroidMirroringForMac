# Android Mirroring for macOS

A native macOS application (Swift, SwiftUI, AppKit, Metal, VideoToolbox, AudioToolbox, AVAudioEngine) with an optional Kotlin Android Companion app (`AndroidCompanion/`), enabling low-latency **wireless and USB mirroring** of Android smartphones—including **physical screen-off operation**—inspired by Apple's iPhone Mirroring.

Powered by a verified, version-pinned **scrcpy `v5.0.1`** server & wire protocol and **ADB `37.0.1`**.

## Key Capabilities

- **Native Intel x86_64 macOS App** (macOS 12 Monterey+, verified on `MacBookPro15,2` Intel Core i7-8569U / Intel Iris Plus Graphics 655 / macOS 15.8.3; structured for Universal Binary / Apple Silicon).
- **Screen-Off Mirroring**: Turn off the physical Android display (`TYPE_SET_DISPLAY_POWER`) while continuing live VideoToolbox/Metal streaming and full mouse/trackpad/keyboard interaction, with automatic safe restoration on disconnect.
- **Zero-Terminal Wireless & Phone Hotspot Setup**: Graphical onboarding wizard with dependency check, Bonjour/mDNS discovery (`_adb-tls-connect._tcp`, `_adb-tls-pairing._tcp`), 6-digit Android 11+ wireless pairing, **automatic Phone Hotspot gateway detection** (works directly over your phone's Personal Hotspot when no separate Wi-Fi router is available), manual `IP:port` connect, USB-to-Wi-Fi/Hotspot transition, and multi-device persistence.
- **Hardware-Accelerated Video & Audio**:
  - `VideoToolbox` H.264 (default on Intel) and HEVC/H.265 hardware decoding with automatic software fallback.
  - Zero-copy `CVMetalTextureCache` NV12 -> RGB Metal shader rendering with Retina scaling and automatic portrait/landscape resizing.
  - Native `AudioToolbox` + `AVAudioEngine` audio forwarding (AAC / Raw PCM / FLAC) supporting Mac speakers, wired headphones, Bluetooth, and AirPods.
  - 4 configurable profiles (`Battery Saver`, `Balanced` [Intel default], `High Quality`, `Maximum Quality`) plus thermal monitoring.
- **Full Remote Input & Productivity**:
  - Mouse click, drag, swipe, two-finger scroll, pinch-to-zoom, Unicode/emoji typing, hardware keycodes, and customizable macOS shortcuts.
  - Bidirectional `NSPasteboard` clipboard sync with SHA-256 loop prevention.
  - Finder drag-and-drop & bidirectional `FileTransferManager` with progress, speed, cancel/retry, and SHA-256 verification.
  - Instant PNG screenshots (file + clipboard), MP4 screen recording (`AVAssetWriter`) with optional forwarded audio, Android App Launcher, and Device Dashboard.
- **Optional Kotlin Android Companion (`AndroidCompanion.apk`)**:
  - `NotificationListenerService` -> `UNUserNotificationCenter` forwarding, app icons, click-to-open, dismissal sync, OTP/sensitive redaction, and 256-bit HMAC-SHA256 mutual authentication over local ADB forward sockets.

## Quick Build, Test & Package

```bash
# 1. Fetch & SHA-256 verify scrcpy v5.0.1 assets (if not already present in Vendor/scrcpy)
./Scripts/setup_dependencies.sh

# 2. Build & run unit/integration test suite (Swift Testing)
swift test --disable-sandbox --scratch-path .build

# 3. Compile & sign AndroidCompanion.apk offline
./Scripts/build_companion.sh

# 4. Build Release macOS .app and Intel .dmg installer
./Scripts/package_app.sh
```

## Documentation

- [User Setup & Usage Guide](Documentation/USER_GUIDE.md)
- [Architecture Overview](ARCHITECTURE.md)
- [Feasibility & Hardware Profile](FEASIBILITY.md)
- [Security & Privacy Architecture](Documentation/SECURITY.md)
- [Known Technical Limitations](Documentation/KNOWN_LIMITATIONS.md)
- [Release, Signing & Notarization](Documentation/RELEASE_AND_SIGNING.md)
- [Third-Party Licenses](Documentation/THIRD_PARTY_LICENSES.md)
