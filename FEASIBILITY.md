# FEASIBILITY.md — Technical Feasibility & Constraints Analysis

## 1. Host Hardware & OS Feasibility (`MacBookPro15,2`)

| Component | Measured Capability | Feasibility Assessment |
|---|---|---|
| CPU | Intel Core i7-8569U @ 2.80 GHz (4C/8T) | Sufficient for native H.264/HEVC VideoToolbox hardware decode + Metal NV12 render + AudioToolbox + ADB with <15% CPU in steady state. |
| GPU | Intel Iris Plus Graphics 655 (1536 MB Dynamic VRAM, Metal 3) | Supports zero-copy `CVMetalTextureCache` NV12 -> RGB fragment shaders and Retina `2560x1600` scaling at 60 FPS. |
| Video Decode | `VTIsHardwareDecodeSupported(H264) = true`, `(HEVC) = true` | Full Apple QuickSync hardware decode via `VTDecompressionSession`. Software fallback supported via `EnableHardwareAcceleratedVideoDecoder = false`. |
| Memory | 16 GB LPDDR3 | Ample for bounded frame/audio pools (<150 MB app footprint target). |
| macOS | macOS 15.8.3 (`MacOSX15.5.sdk` / `14.5.sdk`) | Supports Swift 6.1.2, SwiftUI, AppKit, Metal, Network framework, LocalAuthentication, UNUserNotificationCenter, AVAssetWriter. Targeting macOS 12.0+ (`@available` guards where needed). |
| Dependencies | Self-contained `scrcpy v5.0.1` & `adb 37.0.1` | Official `scrcpy-macos-x86_64-v5.0.1` and `adb` link exclusively to Apple system frameworks — zero Homebrew requirement on end-user Macs. |

## 2. Screen-Off Mirroring Feasibility & Security Boundaries

### What IS Feasible (Verified in `scrcpy v5.0.1` Source)
- **Physical Display Power Off (`TYPE_SET_DISPLAY_POWER = 10`)**:
  - `Device.setDisplayPower(displayId, false)` in `scrcpy-server` invokes hidden `SurfaceControl.setDisplayPowerMode(token, POWER_MODE_OFF)` (Android 10–13) or `DisplayControl.setDisplayPowerMode` (Android 14–16+), turning off the physical OLED/LCD panel while the display compositor continues rendering into `MediaCodec` and accepting injected `InputManager.injectInputEvent()` touches/keys.
  - When `keepDisplayPowerOff` is active, `Controller.java` automatically re-schedules display off (200 ms) if `KEYCODE_POWER` or `KEYCODE_WAKEUP` is injected from the host.
  - `CleanUp.java` runs in an independent `setsid()` `app_process` watcher that **automatically restores display power, `stay_on_while_plugged_in`, `screen_off_timeout`, and `show_touches`** even if the USB cable is pulled or the Mac app crashes.
- **Virtual Display Mode (`new_display=...`)**:
  - Supported on Android 10+ (best on Android 13–15+ with `flex_display=true` and `display_ime_policy=local`). Allows launching isolated app windows without disturbing the physical phone's main screen.

### Genuine Platform Limitations (Explicitly Documented)
1. **Android Secure Lock Screen**:
   - Unlike Apple's privileged iPhone Mirroring (which uses Secure Enclave + private Continuity entitlements), `adb shell` (`uid 2000`) **cannot and must not** bypass Android Keyguard (PIN, pattern, password, biometric prompt).
   - If the phone is locked, the user sees the Android lock screen (or blank frame if `FLAG_SECURE` / keyguard restricts capture) and can enter PIN/password via keyboard/mouse or unlock physically. Biometric prompts must be completed on the physical device.
2. **OEM Display-Off Quirks**:
   - Certain OEMs (e.g., Honor Android 14 multi-display quirk handled in `Device.java`, some Xiaomi/MIUI/ColorOS builds requiring "USB debugging (Security settings)" for input injection, or Android 15 `requestDisplayPower` regression noted in `scrcpy #5530`) restrict display power control or require a one-time Developer Options toggle.
   - Some devices still illuminate the physical panel when the physical power button is pressed on the phone itself.
3. **DRM / `FLAG_SECURE` Windows**:
   - Banking apps, password managers, and Widevine DRM video players mark windows with `FLAG_SECURE`; Android SurfaceFlinger outputs black frames for those windows by design.
4. **Audio Forwarding**:
   - Requires **Android 11 (API 30)+** (`AudioPlaybackCapture` / `AudioPolicy` shell capture). Android 10 and earlier cannot capture internal system audio without root; video + input mirroring continues normally when audio is disabled (`codec_id == 0`).
   - Apps that opt out with `allowAudioPlaybackCapture="false"` (e.g., some DRM/VoIP apps) will output silence during capture.
5. **Wireless Debugging Persistence**:
   - Android Wireless Debugging (`Settings -> Developer options -> Wireless debugging`) frequently turns off after device reboot, Wi-Fi network switch, or battery saver transitions, and randomizes the connection port on re-enable.
   - Therefore, mDNS discovery (`_adb-tls-connect._tcp` and `_adb-tls-pairing._tcp`) + clear one-click recovery guidance are essential rather than assuming static `ip:port` persistence.
6. **Optional Android Companion App Constraints**:
   - Basic screen mirroring requires **zero** companion app.
   - Notification forwarding requires the user to manually grant `NotificationListenerService` access in Android Settings.
   - Android 15+ restricts `NotificationListenerService` access to sensitive OTP/2FA notifications (`RECEIVE_SENSITIVE_NOTIFICATIONS` is privileged/system-only); companion must respect and clearly surface this limitation.
   - On Android 13+, `POST_NOTIFICATIONS` / `READ_MEDIA_*` runtime permissions apply if companion file helper is used.

## 3. Intel Core i7 Optimization Feasibility

- **Thermal & Power Budget**: On `i7-8569U` (28W TDP dual-fan ultrabook), decoding 1080p60 H.264 in software causes heavy fan spin and battery drain, whereas **VideoToolbox hardware decode (`VTDecompressionSession`) + Metal NV12 rendering (`CVMetalTextureCache`)** keeps decode + render on Intel QuickSync + Iris 655 EUs with minimal CPU wakeups.
- **Conservative Intel Default**: Default profile on Intel Macs is **Balanced** (`1280px max dimension`, `30 FPS`, `5 Mbps`, `H.264`, `AAC` or `RAW` audio), with instant switching to **Battery Saver** (`720px`, `30 FPS`, `3 Mbps`), **High Quality** (`1920px`, `60 FPS`, `10 Mbps`), or **Maximum Quality** (`native`, `60 FPS`, `16 Mbps+`, optional `H.265`).
- **Low-Latency Frame Pacing**: Drop stale queued frames on decode backlog (`preferFreshFrames`) rather than buffering seconds of delayed video; use `MTKView` / `CAMetalLayer` presentation synced to display link or direct frame arrival.

## 4. Packaging & Distribution Feasibility

- **Local Development Build**: Ad-hoc signed `Android Mirroring.app` bundle containing native `x86_64` executable, `Resources/scrcpy-server` (`v5.0.1`), `Resources/adb`, `Resources/scrcpy` (for optional fallback), `Resources/AndroidCompanion.apk`, and `Resources/LICENSES/`, packaged into an Intel-compatible `.dmg` via `hdiutil`.
- **Public Distribution**: Documented Developer ID Application certificate signing (`codesign --options runtime`), Hardened Runtime entitlements, and `notarytool` notarization workflow (cannot run without Apple Developer account credentials, so local build uses ad-hoc signing).
