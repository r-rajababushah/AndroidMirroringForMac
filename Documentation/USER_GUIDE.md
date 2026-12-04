# Android Mirroring — User Setup & Usage Guide

## 1. System Requirements
- **Mac**: Intel (`x86_64`) or Apple Silicon (via Rosetta/Universal build) running macOS 12 Monterey or later (built and verified on `MacBookPro15,2`, Intel Core i7, macOS 15.8.3).
- **Android Smartphone**: Android 11 (API 30) or newer for complete Wireless Debugging pairing + audio forwarding; Android 5.0–10 supported over USB (video + input).
- **Root / Bootloader**: No root access, no bootloader unlock, and no macOS SIP changes required.

## 2. First-Launch Setup & Wireless Pairing (No Terminal Required)
1. Open **Android Mirroring.app**.
2. On your Android phone:
   - Open **Settings → About phone** and tap **Build number** 7 times to enable **Developer options**.
   - Open **Settings → System → Developer options** and enable **Wireless debugging** (and **USB debugging** if you plan to use USB fallback).
   - Ensure your Mac and phone are on the same local Wi-Fi network without client/AP isolation.
3. In **Android Mirroring**, click **Pair Device** (or open the Onboarding Wizard):
   - **Option A (Android 11+ Wireless Pairing Code)**: On Android, tap **Wireless debugging → Pair device with pairing code**. Select the discovered pairing endpoint in the Mac app (or enter the IP, pairing port, and 6-digit code) and click **Pair & Connect**. Note that Android uses separate ports for pairing vs connecting—Android Mirroring discovers the connection port automatically via mDNS.
   - **Option B (USB-to-Wi-Fi)**: Plug in your phone via USB, tap **Allow** on the Android RSA fingerprint prompt, then click **Enable Wi-Fi & Pair**.
   - **Option C (Manual IP:Port)**: Enter the IP and connection port shown on Android's Wireless debugging screen.
   - **Option D (Phone Personal Hotspot — No Separate Wi-Fi Needed)**:
     1. Turn on your Android phone's **Personal Hotspot** and connect your Mac to it over Wi-Fi (or USB tethering).
     2. **Android Mirroring** automatically inspects your Mac's Wi-Fi default gateway (e.g. `192.168.43.1` or `172.26.x.x`) and shows a **Phone Hotspot Detected** card.
     3. If your Android phone allows enabling **Wireless debugging** while Hotspot is active, pair or connect using that gateway IP and port. If Android disables the Wireless debugging toggle when no external Wi-Fi router is connected, plug in USB for 5 seconds and click **Enable Hotspot Wireless (USB → 5555)** — then unplug and mirror wirelessly over your phone's hotspot!
4. Once paired, subsequent sessions only require opening **Android Mirroring** and clicking **Connect**.

## 3. Screen-Off Mirroring
- By default (**Settings → Display → Turn physical Android screen off when session begins**), the phone's physical screen turns off immediately after connecting while live video, audio, and touch/keyboard input continue on your Mac.
- Move your pointer to the **top edge** of the mirrored window to reveal the floating toolbar:
  - **Screen On/Off** (`⌘⌥P`): Toggle the phone's physical display anytime.
  - **Home (`⌘⌥H`)**, **Back (`⌘⌥B`)**, **Recent Apps (`⌘⌥R`)**, **App Launcher (`⌘K`)**, **Audio Mute**, **Connection Quality / Device Dashboard**, and **Disconnect (`⌘⌥D`)**.
- Disconnecting safely restores your phone's display power and any temporary `stay_on_while_plugged_in` settings.

## 4. Controls, Shortcuts, Clipboard & Files
- **Touch / Gestures**: Left-click & drag to tap/swipe; right-click for Back; two-finger trackpad scroll; trackpad pinch-to-zoom.
- **Typing & Shortcuts**: Full Unicode, emojis, `⌘C` / `⌘V` / `⌘X` / `⌘A`, `⌘⇧S` screenshot (saved & copied to clipboard), `⌘⇧R` MP4 recording.
- **File Sharing**: Drag any files or folders from Finder directly onto the mirrored screen to send them to `/sdcard/Download/AndroidMirroring` (or open **File Sharing…** to browse and pull files from Android to Mac with SHA-256 verification).

## 5. Optional Android Companion App (Notifications & App Icons)
1. Connect your phone and open **Android Mirroring → Settings → Notifications**.
2. Click **Install Companion APK** (explicit user action—APKs are never installed silently).
3. On Android, open **Android Mirroring Companion**, tap **Open Notification Access Settings**, and allow **Android Mirroring Notifications**.
4. Copy the 64-character HMAC pairing token shown in the Android Companion app into **Settings → Notifications → Connect Companion** on your Mac.
