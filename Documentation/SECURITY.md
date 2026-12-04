# Security & Privacy Architecture

## Core Security Guarantees
1. **Explicit Authorization Only**:
   - Relies on standard Android ADB RSA/TLS key authorization and user-confirmed 6-digit Wireless Debugging pairing.
   - Never silently enables ADB debugging or installs APKs without user action.
   - Never bypasses Android Keyguard (PIN, pattern, password, biometrics) or `FLAG_SECURE` / DRM protected windows.
2. **Local-Only Zero-Telemetry Transport**:
   - Zero cloud servers, zero user accounts, and zero external analytics/telemetry.
   - All video, audio, input, clipboard, and file streams travel exclusively over local USB or encrypted/authenticated local Wi-Fi ADB tunnels.
3. **Companion Mutual Authentication**:
   - `AndroidCompanion` communicates over `localabstract:android_mirroring_companion` forwarded via ADB and enforces a 256-bit shared secret HMAC-SHA256 mutual challenge-response handshake before transmitting notifications, app icons, or telemetry.
   - Companion pairing tokens are stored in **macOS Keychain** (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`) and Android `MODE_PRIVATE` SharedPreferences.
4. **Command Injection & Path Traversal Defenses**:
   - Subprocesses (`adb`, `scrcpy`) are always invoked via `Process` with explicit `executableURL` and `[String]` argument arrays—zero shell string interpolation.
   - `PathValidator` rejects `..`, null bytes, forbidden path separators, non-`/sdcard/` remote escape paths, invalid ADB serials, and malformed Android package names.
5. **Privacy & Log Sanitization**:
   - Clipboard contents, notification titles/bodies, pairing codes, and HMAC tokens are never written to diagnostic logs (`DiagnosticsManager.sanitizeMessage` redacts pairing codes and tokens).
   - Sensitive/OTP notifications (`VISIBILITY_SECRET` or OTP patterns) can be redacted automatically on Android before transmission.
   - Mac Screen Lock policy (`Suspend & Require Touch ID / Mac Password` or `Disconnect Immediately`) protects active phone sessions when you step away from your Mac.
