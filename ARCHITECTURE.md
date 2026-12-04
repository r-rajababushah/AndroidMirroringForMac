# ARCHITECTURE.md — System Architecture

## 1. High-Level System Topology

```
+----------------------------------------------------------------------------------+
|                         Android Mirroring.app (macOS Native)                     |
|                                                                                  |
|  +-----------------------+    +---------------------+    +--------------------+  |
|  | SwiftUI + AppKit UI   |    | SessionCoordinator  |    | Security & Storage |  |
|  | - Onboarding & Setup  |    | - Lifecycle FSM     |    | - KeychainStore    |  |
|  | - Mirroring Window    |<-->| - Recovery Engine   |<-->| - LocalAuth (Touch |  |
|  |   (NSWindow + Chrome) |    | - Perf Profiles     |    |   ID / Password)   |  |
|  | - Floating Hover Bar  |    | - Thermal Monitor   |    | - SettingsStore    |  |
|  | - App Launcher / Dash |    +----------+----------+    | - DiagnosticsLog   |  |
|  | - Settings Window     |               |               +--------------------+  |
|  +-----------+-----------+               |                                       |
|              |                           v                                       |
|  +-----------v-----------+    +---------------------+    +--------------------+  |
|  | MetalVideoView        |    | ScrcpyNativeEngine  |    | ADBKit             |  |
|  | - CVMetalTextureCache |<---| - Reverse/Forward   |<-->| - Process Runner   |  |
|  | - NV12->RGB Shader    |    |   Socket Manager    |    | - Pair / Connect   |  |
|  | - Aspect Ratio Lock   |    | - Video Demuxer     |    | - NWBrowser mDNS   |  |
|  | - Input Hit-Testing   |    | - Audio Demuxer     |    | - ADB Push/Pull    |  |
|  +-----------------------+    | - Control Channel   |    | - Shell & Telemetry|  |
|              ^                +------+-------+------+    +---------+----------+  |
|              |                       |       |                     |             |
|  +-----------+-----------+    +------v--+ +--v---------------+     |             |
|  | VideoToolboxDecoder   |    |AudioEng.| | Recorder/Capture |     |             |
|  | - Annex-B -> AVCC/HVCC|    |AudioTBX | | - AVAssetWriter  |     |             |
|  | - HW VTDecompression  |    |AVAudio  | | - PNG Snapshot   |     |             |
|  | - SW Fallback         |    +---------+ +------------------+     |             |
|  +-----------------------+                                         |             |
+--------------------------------------------------------------------|-------------+
                                                                     |
                        USB or Wi-Fi (ADB TLS / TCP Tunnel)          |
                                                                     v
+----------------------------------------------------------------------------------+
|                           Android Smartphone (Android 11+)                       |
|                                                                                  |
|  +----------------------------------+    +------------------------------------+  |
|  | scrcpy-server v5.0.1 (shell uid) |    | Android Companion APK (Optional)   |  |
|  | - MediaCodec SurfaceEncoder      |    | - NotificationListenerService      |  |
|  | - AudioPlaybackCapture           |    | - LauncherApps + App Icons         |  |
|  | - InputManager Injection         |    | - Battery/Device Telemetry         |  |
|  | - DisplayPower (SurfaceControl)  |    | - TLS + HMAC Auth Local Socket     |  |
|  | - CleanUp Watchdog Process       |    +------------------------------------+  |
|  +----------------------------------+                                            |
+----------------------------------------------------------------------------------+
```

## 2. Repository & Module Structure

```
androidM/
├── Package.swift                          # SwiftPM multi-module manifest (macOS 12+)
├── AGENTS.md
├── IMPLEMENTATION_PLAN.md
├── FEASIBILITY.md
├── ARCHITECTURE.md
├── TASKS.md
├── Sources/
│   ├── MirroringCore/                     # Platform-neutral domain models, settings, diagnostics, security, hardware probe
│   │   ├── Hardware/                      # SystemCapabilityProbe (CPU, RAM, GPU, VideoToolbox)
│   │   ├── Models/                        # AndroidDevice, PerformanceProfile, MirroringError, AppEntry, TransferItem, SessionStats
│   │   ├── Security/                      # KeychainManager, AuthenticationManager, PathValidator
│   │   ├── Persistence/                   # SettingsManager, PairedDeviceStore
│   │   └── Diagnostics/                   # DiagnosticsManager (sanitized ring-buffer log + export)
│   ├── ADBKit/                            # ADB process management, mDNS discovery, pairing, file transfer, shell telemetry
│   │   ├── ADBBinaryResolver.swift
│   │   ├── ADBManager.swift
│   │   ├── DeviceDiscoveryManager.swift   # NWBrowser (_adb-tls-connect._tcp, _adb-tls-pairing._tcp) + `adb mdns services`
│   │   ├── DevicePairingManager.swift     # Wireless code pairing + USB->TCP/IP pairing
│   │   ├── FileTransferManager.swift      # Multi-file & folder push/pull with progress, SHA-256 verification, cancel/retry
│   │   └── DeviceTelemetryClient.swift    # Verified dumpsys/settings queries (battery, model, Android version, screen state)
│   ├── ScrcpyKit/                         # Native scrcpy v5.0.1 wire protocol & managed-subprocess fallback
│   │   ├── Protocol/                      # WireConstants, ControlMessageSerializer, DeviceMessageParser, PacketDemuxer
│   │   ├── Video/                         # AnnexBParser, VideoToolboxDecoder (HW + SW fallback)
│   │   ├── Audio/                         # AudioStreamDecoder (RAW PCM + AudioToolbox AAC/FLAC) + AVAudioEngine player
│   │   ├── Recording/                     # MP4ScreenRecorder (AVAssetWriter) + ScreenshotCapture
│   │   ├── ScrcpyEngine.swift             # Native socket server/client engine + managed scrcpy subprocess backend
│   │   └── SubprocessScrcpyRunner.swift   # Phase 1 managed scrcpy subprocess runner
│   ├── CompanionBridge/                   # Encrypted & token-authenticated bridge to optional Android Companion APK
│   │   ├── CompanionProtocol.swift        # Length-prefixed JSON/binary framing + HMAC/TLS auth
│   │   └── CompanionClient.swift          # Notification stream, icon fetcher, launch requests, dismissal sync
│   └── AndroidMirroringApp/               # SwiftUI + AppKit native macOS application
│       ├── App/                           # AppDelegate, MenuBarController, ShortcutCoordinator, WindowControllers
│       ├── Services/                      # SessionManager, ConnectionManager, DisplayPowerManager, RemoteInputManager, ClipboardManager, NotificationBridge
│       ├── VideoRenderer/                 # MetalVideoRenderer (CVMetalTextureCache + Metal shaders), MirroringCanvasNSView
│       ├── Views/                         # OnboardingView, DeviceHubView, MirroringWindowView, HoverToolbarView, AppLauncherView, DeviceDashboardView, FileTransferHUD, SettingsView
│       └── Resources/                     # AppIcon.icns, Metal shaders, bundled scrcpy-server/adb/scrcpy, LICENSES
├── Tests/
│   ├── MirroringCoreTests/
│   ├── ADBKitTests/
│   ├── ScrcpyKitTests/
│   └── CompanionBridgeTests/
├── AndroidCompanion/                      # Optional Kotlin Android Companion app + offline APK build
├── Scripts/
│   ├── build_app.sh
│   ├── build_companion.sh
│   ├── package_dmg.sh
│   └── setup_dependencies.sh
├── Vendor/
│   └── scrcpy/                            # Pinned v5.0.1 binaries, server jar, SHA256SUMS, upstream source reference
└── Documentation/
    ├── USER_GUIDE.md
    ├── SECURITY.md
    ├── KNOWN_LIMITATIONS.md
    ├── RELEASE_AND_SIGNING.md
    └── THIRD_PARTY_LICENSES.md
```

## 3. Native Protocol & Media Pipeline Details (`scrcpy v5.0.1`)

### 3.1 Tunnel & Socket Bootstrap
1. Generate random 31-bit hex `scid` (`0x00000001..0x7fffffff`).
2. **Preferred Reverse Tunnel**:
   - Bind local BSD TCP listener on `127.0.0.1:0` (ephemeral free port `P`).
   - Run `adb -s <serial> reverse localabstract:scrcpy_<scid> tcp:<P>`.
   - Launch `adb -s <serial> shell CLASSPATH=/data/local/tmp/scrcpy-server.jar app_process / com.genymobile.scrcpy.Server 5.0.1 ...`.
   - Accept sockets sequentially in strict order: `video` (if enabled), `audio` (if enabled), `control` (if enabled).
3. **Automatic Forward Fallback** (if `adb reverse` fails):
   - Run `adb -s <serial> forward tcp:<P> localabstract:scrcpy_<scid>` and pass `tunnel_forward=true`.
   - Connect sockets sequentially to `127.0.0.1:<P>` and read 1 dummy byte (`0x00`) from the first socket.
4. Read 64-byte UTF-8 null-terminated `deviceName` from the first opened socket.

### 3.2 Video Demux & VideoToolbox Zero-Copy Pipeline
1. Read 4-byte BE `codecId` (`0x68323634` = H.264, `0x68323635` = H.265).
2. Loop reading 12-byte headers:
   - **Session packet** (`header[0] & 0x80 != 0`): extract `width = u32be[4..7]`, `height = u32be[8..11]`, `clientResized = (header[3] & 1) != 0`; notify UI/aspect ratio & reset decoder format description if dimensions changed.
   - **Media packet** (`header[0] & 0x80 == 0`): extract `isConfig = (ptsFlags >> 62) & 1`, `isKeyFrame = (ptsFlags >> 61) & 1`, `ptsUs`, `size = u32be[8..11]`, and `size` payload bytes.
3. **Annex-B -> VideoToolbox**:
   - On `isConfig`: parse Annex-B NALUs (`00 00 00 01` / `00 00 01`), store SPS/PPS (or VPS/SPS/PPS for HEVC), recreate `CMVideoFormatDescription` and `VTDecompressionSession` (`kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange`).
   - On frame packet: rewrite start codes to 4-byte big-endian NALU lengths (AVCC/HVCC), wrap in `CMBlockBuffer` + `CMSampleBuffer`, decode via `VTDecompressionSessionDecodeFrame`.
   - Pass decoded `CVPixelBuffer` directly to `MetalVideoRenderer` (`CVMetalTextureCacheCreateTextureFromImage` for Y plane `r8Unorm` and CbCr plane `rg8Unorm` -> BT.709/BT.601 YUV-to-RGB Metal shader) AND optionally tee to `MP4ScreenRecorder` (`AVAssetWriter`).

### 3.3 Audio Pipeline
1. Read 4-byte BE `codecId`:
   - `0x00000000`: stream disabled on Android (e.g., Android < 11 or capture unsupported) — mark audio unavailable, keep video active!
   - `0x00726177` (`raw`): 48 kHz stereo signed 16-bit LE PCM -> zero-decoder direct conversion to `AVAudioPCMBuffer` on `AVAudioEngine` + `AVAudioPlayerNode`.
   - `0x00616163` (`aac`): `isConfig` contains 2+ byte `AudioSpecificConfig` -> configure `AudioToolbox` `AudioConverterRef` (`kAudioFormatMPEG4AAC` -> `kAudioFormatLinearPCM` float32 stereo 48 kHz) -> schedule into `AVAudioPlayerNode` with bounded jitter target (keep queue <= 60 ms).
   - `0x666c6163` (`flac`): configure `AudioToolbox` `AudioConverterRef` (`kAudioFormatFLAC` -> PCM).
2. Audio route changes (`AVAudioEngineConfigurationChangeNotification`) automatically rebuild/reattach output node for AirPods / Bluetooth / Mac speakers.

### 3.4 Control & Clipboard Bidirectional Channel
- **Client -> Server** (big-endian binary frames per `ControlMessageReader.java`):
  - `0`: InjectKeycode (`action`, `keycode`, `repeat`, `metaState`)
  - `1`: InjectText (`u32 len`, UTF-8 <= 300 bytes)
  - `2`: InjectTouchEvent (`action`, `i64 pointerId`, `i32 x, y`, `u16 w, h`, `u16 pressure`, `u32 actionButton`, `u32 buttons`)
  - `3`: InjectScrollEvent (`i32 x, y`, `u16 w, h`, `i16 hScroll*2048`, `i16 vScroll*2048`, `u32 buttons`)
  - `4`: BackOrScreenOn (`action`)
  - `5/6/7`: ExpandNotificationPanel / ExpandSettingsPanel / CollapsePanels
  - `8/9`: GetClipboard (`copyKey`), SetClipboard (`u64 seq`, `bool paste`, `u32 len`, UTF-8)
  - `10`: SetDisplayPower (`bool on`)
  - `11`: RotateDevice
  - `16`: StartApp (`u8 len`, package/app name)
  - `17`: ResetVideo
  - `21`: ResizeDisplay (`u16 w`, `u16 h`)
  - `22`: ScanFile (`u32 len`, path)
- **Server -> Client**:
  - `0`: Device Clipboard (`u32 len`, UTF-8) -> compare hash against last Mac-pushed clipboard to prevent sync loops -> update `NSPasteboard.general`.
  - `1`: Ack Clipboard (`u64 seq`)
  - `2`: UHID Output (`u16 id`, `u16 len`, data)

## 4. Coordinate Mapping & Input Safety
- Normalize pointer events `(viewX, viewY)` inside the aspect-fitted video rect in `MirroringCanvasNSView` to exact `videoWidth x videoHeight` integer coordinates.
- Track active pointer IDs (`mousePointerId = -1` for mouse, virtual finger IDs for pinch-to-zoom). On window blur, session end, or disconnect, automatically emit synthetic `ACTION_UP` for active pointers and key-up for held modifiers to eliminate stuck touch/key states.
- Pinch magnification gesture (`NSMagnificationGestureRecognizer`) synthesizes dual-finger symmetric touch points around cursor center (`pointerId = 0x1001, 0x1002`) moving apart/together so native Android pinch-to-zoom works seamlessly in Maps, Photos, and Chrome.

## 5. Companion Security Architecture (`AndroidCompanion`)
- Transport runs over `adb forward tcp:<local> localabstract:android_mirroring_companion` (already encrypted/authenticated over ADB RSA/TLS transport) OR LAN TLS socket with a 256-bit shared pairing token generated on first authorized ADB pairing and stored in macOS Keychain + Android Encrypted/Private App Prefs.
- Every companion control/notification packet includes an HMAC-SHA256 tag + monotonic nonce/sequence number when over LAN, and all paths/package names are strictly validated before execution.
