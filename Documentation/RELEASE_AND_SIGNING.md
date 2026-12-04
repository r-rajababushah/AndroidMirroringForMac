# Building, Signing, Notarization & Distribution Guide

## Local Development Build & DMG Packaging
1. Ensure pinned `scrcpy v5.0.1` assets exist (`./Scripts/setup_dependencies.sh` downloads and SHA-256 verifies them into `Vendor/scrcpy/`).
2. Build the optional Kotlin Android Companion APK offline:
   ```bash
   ./Scripts/build_companion.sh
   ```
3. Build the Release `x86_64` `.app` bundle and `.dmg` installer:
   ```bash
   ./Scripts/package_app.sh
   ```
   Outputs:
   - `dist/Android Mirroring.app` (ad-hoc signed for local development)
   - `dist/Android-Mirroring-v1.0.0-macOS-x86_64.dmg`

## Future Universal Binary (`x86_64` + `arm64`) Notes
- All Swift code avoids Intel-only assembly or intrinsics and guards architecture-specific defaults via `#if arch(x86_64)` / `#if arch(arm64)`.
- The bundled `adb` binary (`37.0.1`) is already a Universal `x86_64` + `arm64` Mach-O binary.
- For Universal `.app` distribution on Apple Silicon + Intel, build with:
  ```bash
  swift build -c release --arch x86_64 --arch arm64
  ```
  and bundle `scrcpy-macos-aarch64-v5.0.1` alongside or via `lipo` if retaining the optional subprocess fallback.

## Public Distribution: Developer ID Signing & Notarization
Ad-hoc signed bundles (`codesign --sign -`) run locally on your development Mac (right-click → Open if Gatekeeper prompts), whereas public distribution to other users requires an Apple Developer Program account:
1. Obtain a **Developer ID Application** certificate in Keychain Access.
2. Create an `entitlements.plist` enabling Hardened Runtime (`com.apple.security.cs.allow-unsigned-executable-memory` is NOT needed; keep standard hardened runtime + local network / USB entitlements if sandboxed).
3. Sign nested binaries (`adb`, `scrcpy`) and the `.app` with timestamps & hardened runtime:
   ```bash
   codesign --force --options runtime --timestamp --sign "Developer ID Application: <Your Name> (<TEAMID>)" "dist/Android Mirroring.app/Contents/Resources/adb"
   codesign --force --options runtime --timestamp --sign "Developer ID Application: <Your Name> (<TEAMID>)" "dist/Android Mirroring.app/Contents/Resources/scrcpy"
   codesign --force --deep --options runtime --timestamp --sign "Developer ID Application: <Your Name> (<TEAMID>)" "dist/Android Mirroring.app"
   ```
4. Package the `.dmg` and sign the `.dmg`, then submit to Apple notarization:
   ```bash
   xcrun notarytool submit "dist/Android-Mirroring-v1.0.0-macOS-x86_64.dmg" --keychain-profile "AC_NOTARY" --wait
   xcrun stapler staple "dist/Android-Mirroring-v1.0.0-macOS-x86_64.dmg"
   ```
