# AGENTS.md — Android Mirroring for macOS

## Project Overview

**Android Mirroring** is a native macOS application (Swift, SwiftUI, AppKit, Metal, VideoToolbox, AudioToolbox, AVAudioEngine) paired with an optional Kotlin Android Companion app (`AndroidCompanion/`), powered by a verified, version-pinned **scrcpy `v5.0.1`** server and wire protocol.

## Verified Development Machine Profile

Measured directly on the host machine during Phase 0:

- **Mac Model**: `MacBookPro15,2`
- **CPU**: `Intel(R) Core(TM) i7-8569U CPU @ 2.80GHz` (x86_64, 4 cores / 8 threads)
- **Memory**: `16 GB` (`17,179,869,184` bytes)
- **GPU**: `Intel(R) Iris(TM) Plus Graphics 655` (Built-In, Dynamic Max VRAM 1536 MB, Metal 3)
- **Internal Display**: `2560 x 1600` Retina (ARGB8888)
- **VideoToolbox Hardware Decode**: H.264 (`true`), HEVC/H.265 (`true`)
- **macOS Version**: `15.8.3` (Build `24H314`, Darwin Kernel `24.6.0 x86_64`)
- **Swift Toolchain**: Apple Swift `6.1.2` (`swiftlang-6.1.2.1.2`, CommandLineTools)
- **Available macOS SDKs**: `MacOSX14.5.sdk`, `MacOSX15.2.sdk`, `MacOSX15.5.sdk` (CLT); `MacOSX26.0.sdk` (`Xcode-beta.app`)
- **ADB**: Version `1.0.41` / `37.0.1-15733141` (Universal `x86_64` + `arm64`)
- **Pinned scrcpy Release**: `v5.0.1` (`scrcpy-macos-x86_64-v5.0.1.tar.gz`, `scrcpy-server-v5.0.1`, SHA-256 verified against upstream `SHA256SUMS.txt`)
- **Android Build Toolchain**: OpenJDK `25.0.4.1` (Android Studio JBR), `kotlinc` (Android Studio Kotlin plugin), Android SDK `android-35` & `android-37.0`, Build-Tools `34.0.0` & `36.0.0`

## Engineering Rules & Conventions

1. **Native First & Architecture Discipline**
   - Build natively for `x86_64` macOS (minimum deployment target macOS `12.0` Monterey where Swift/SDK permits; tested on macOS `15.8.3`), structured for clean `arm64` / Universal Binary compilation.
   - Zero Electron, zero web views, zero Homebrew runtime dylib dependencies (`Vendor/scrcpy/macos-x86_64/scrcpy` and `adb` link strictly against macOS system frameworks).
   - Keep networking, demuxing, VideoToolbox decoding, and audio processing off the MainActor/UI thread using Swift `actor`s, structured concurrency, and dedicated I/O dispatch queues.

2. **Pinned Protocol Integrity (`scrcpy v5.0.1`)**
   - Client/server version string MUST match `"5.0.1"` verbatim (`Options.parse` in `Server.java`).
   - All wire formats (12-byte session/media packet headers, 23 `ControlMessage` opcodes, 3 `DeviceMessage` opcodes) must strictly match `Vendor/scrcpy/upstream-src/` (`Server.java`, `DesktopConnection.java`, `Streamer.java`, `ControlMessageReader.java`, `DeviceMessageWriter.java`, `test_control_msg_serialize.c`, `test_device_msg_deserialize.c`).
   - Always bundle `scrcpy-server` (`v5.0.1`) inside the `.app` Resources and verify its SHA-256 or path before pushing to `/data/local/tmp/scrcpy-server.jar`.

3. **Security & Privacy Mandates**
   - Never invoke shell strings with interpolated device names, serials, filenames, or user text; always use `Process` with explicit `executableURL` and `arguments: [String]`.
   - Never bypass Android lock screens (PIN, pattern, password, biometrics) or DRM/FLAG_SECURE flags.
   - Never log clipboard payloads, notification contents, pairing codes, or tokens in plaintext.
   - Validate all incoming protocol lengths and sanitize all file transfer paths against path traversal (`..`, absolute escape).
   - Store companion pairing tokens and authentication secrets in macOS Keychain (`Security` framework).

4. **Verification Honesty**
   - Strictly separate **automated unit/integration/loopback tests** (run via `swift test` and synthetic protocol/VideoToolbox/Metal/AudioToolbox harnesses) from **physical Android device tests** (which require a real Android phone connected via USB or Wi-Fi).
   - Never claim a hardware feature works on a physical phone unless directly executed and observed on one.

## Build & Test Commands

```bash
# Build native macOS Swift package & app target
swift build --scratch-path .build

# Run unit & integration test suite
swift test --scratch-path .build

# Build Android Companion APK (offline via Android SDK + kotlinc)
./Scripts/build_companion.sh

# Package signed macOS .app and Intel .dmg
./Scripts/package_app.sh
```

> Note: When building inside restricted sandboxes where `/var/folders/...` module cache is read-only, prefix `env TMPDIR=/tmp CLANG_MODULE_CACHE_PATH=/tmp/clang-cache`.
