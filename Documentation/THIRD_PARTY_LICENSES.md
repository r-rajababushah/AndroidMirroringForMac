# Third-Party Open-Source Licenses & Attribution

## 1. scrcpy (`v5.0.1`)
- **Upstream**: https://github.com/Genymobile/scrcpy
- **Copyright**: Copyright (C) 2018 Genymobile, Copyright (C) 2018–2026 Romain Vimont
- **License**: Apache License, Version 2.0 (see `scrcpy-LICENSE.txt` bundled in `Resources/LICENSES/`)
- **Integration**: `scrcpy-server` (`v5.0.1`) is bundled unmodified inside `Android Mirroring.app/Contents/Resources/scrcpy-server`. The native Swift protocol engine implements the `scrcpy v5.0.1` wire protocol, and the unmodified official `scrcpy` macOS x86_64 binary is bundled as an optional fallback engine.

## 2. Android Debug Bridge (`adb` 1.0.41 / 37.0.1)
- **Upstream**: Android Open Source Project (AOSP) Platform Tools (bundled via official `scrcpy-macos-x86_64-v5.0.1` distribution)
- **License**: Apache License, Version 2.0

## 3. Kotlin Standard Library (AndroidCompanion APK)
- **Upstream**: JetBrains / Kotlin (`kotlin-stdlib.jar` 2.4.0)
- **License**: Apache License, Version 2.0

## 4. Bundled Fallback `scrcpy` Binary Static Libraries
The optional unmodified `scrcpy` fallback binary (`v5.0.1`) statically links:
- **SDL 3.4.18** (zlib License)
- **FFmpeg (`libavcodec` 63.1.102, `libavformat` 63.1.102, `libavutil` 61.1.102)** (LGPL v2.1+ / GPL where applicable in upstream build)
- **libusb 1.0.30** (LGPL v2.1+)
- Note: The primary native rendering & audio pipeline of **Android Mirroring** uses Apple system frameworks (`VideoToolbox`, `Metal`, `AudioToolbox`, `AVAudioEngine`, `AVAssetWriter`) directly with zero FFmpeg/SDL linkage.
