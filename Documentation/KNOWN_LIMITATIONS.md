# Known Technical Limitations & Platform Boundaries

1. **Android Secure Lock Screen**:
   - Unlike Apple's privileged iPhone Mirroring, ADB `shell` (`uid 2000`) cannot bypass Android Keyguard. When the phone locks, the user must enter their PIN/password via the mirrored screen or unlock via fingerprint/face on the physical phone.
2. **DRM & `FLAG_SECURE` Content**:
   - Banking apps, password managers, and Widevine DRM streams intentionally render black frames over screen capture; Android Mirroring preserves these Android security policies.
3. **OEM Screen-Off & Input Quirks**:
   - Certain OEM builds (e.g., Xiaomi MIUI/HyperOS) require enabling **USB debugging (Security settings)** in Developer Options before remote touch/key injection works.
   - Some devices still briefly wake their physical display if the physical power button on the handset is pressed.
4. **Wireless Debugging Persistence Across Reboots & Phone Hotspot Quirks**:
   - Android frequently disables Wireless Debugging upon reboot or Wi-Fi network change and assigns a new randomized TCP port each time it is toggled on. Re-enabling Wireless Debugging allows automatic mDNS rediscovery.
   - On some Android devices, **Settings → Developer options → Wireless debugging** cannot be toggled on while the phone is acting as a Wi-Fi Hotspot without an external Wi-Fi connection. In that case, a brief 5-second USB connection using **Enable Hotspot Wireless (USB → 5555)** enables ADB TCP/IP (`5555`) over the hotspot gateway interface (`ap0`/`swlan0`/`wlan1`) until the phone reboots.
5. **Android Version Matrix**:
   - **Android 11+ (API 30+)**: Full wireless pairing (`adb pair`), mDNS discovery, and internal system audio forwarding (`AudioPlaybackCapture`).
   - **Android 5.0–10**: USB mirroring, screen-off power mode (where SurfaceControl permits), input, clipboard, and ADB file transfer work; internal system audio capture is unsupported by Android before API 30.
6. **Audio Codec Note**:
   - Native Apple `AudioToolbox` / `AVAudioEngine` decoding supports **AAC** (low-bandwidth Wi-Fi default), **Raw PCM 48kHz**, and **FLAC** with zero external C audio codecs. **Opus** is supported only when using the optional managed `scrcpy` subprocess fallback.
7. **Android 15+ OTP Notification Restriction**:
   - Android 15 restricts `NotificationListenerService` access to sensitive 2FA/OTP notifications (`RECEIVE_SENSITIVE_NOTIFICATIONS` is restricted to system-signed roles). Additionally, AndroidCompanion redacts OTP-like messages when "Hide Sensitive & OTP Verification Codes" is enabled.
8. **Physical Device Verification Status**:
   - As documented in `AGENTS.md`, automated builds, protocol byte-vector conformance tests, VideoToolbox H.264 decode/MP4/PNG pipelines, AudioToolbox PCM/ESDS paths, and Companion HMAC protocol tests were executed and passed on the development MacBook Pro; live physical Android handset testing requires attaching a physical Android phone.
