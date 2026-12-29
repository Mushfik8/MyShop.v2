# HishabFlow — Platform Compatibility & Toolchain Audit (`PLATFORM_COMPATIBILITY.md`)

**Status:** Milestone 1 Draft (Pre-Implementation Architectural Review)  
**Last Environment Audit:** 2026-12-29 (Read-Only Inspection on Target Build Host)  
**Cross-References:** [ARCHITECTURE.md](./ARCHITECTURE.md), [RISK_REGISTER.md](./RISK_REGISTER.md)  

---

## 1. Inspected Local Development Environment (Observed Facts)

Inspection of the current workstation (`c:\Users\mushf\OneDrive\Desktop\pppppppp`) established the following verified baseline:

| Component | Observed Status | Details / Version | Impact on Development |
|---|---|---|---|
| **Operating System** | Present | `Microsoft Windows NT 10.0.26300.0` (`AMD64`) | Supports Windows & Android development; **cannot compile/sign iOS locally** |
| **Disk Space** | Healthy | `C:\` 87.07 GB free; `D:\` 196.74 GB free | Sufficient for Flutter SDK, Visual Studio, Android builds |
| **Git / Node / Python** | Installed on `PATH` | `git 2.56.1.windows.1`, `node v26.13.1`, `npm 11.20.0`, Python 3.12 | Ready for scripts, Supabase local workflows (with Docker), Git |
| **Android Studio** | Installed | `AI-262.10968.63.2622.16840690` (`AndroidStudio2026.2.2`), bundled OpenJDK `25.0.4` | **Risk:** Android Gradle Plugin / Flutter Gradle compatibility with JDK 25 must be tested vs JDK 17/21 |
| **Android SDK** | Installed | `platforms`: `android-36.1`, `android-37.0`; `build-tools`: `36.0.0`; `adb 37.0.1`; AVD `Medium_Phone_API_37.0` | Ready once `ANDROID_HOME` / Flutter toolchain is linked |
| **Flutter & Dart SDK** | **MISSING** | Not on `PATH` or standard directories | **Blocker:** Must install stable Flutter SDK before Phase 1 spike |
| **Visual Studio / MSVC / CMake** | **MISSING** | No Visual Studio Build Tools, C++ ATL, or `cmake` found | **Blocker for Windows target:** Required to build Flutter Windows desktop & `flutter_secure_storage` / `sqlite3` native code |
| **Windows Installer Tooling** | **MISSING** | Neither Inno Setup (`iscc`) nor `msix` CLI found | Needed before Windows release packaging phase |
| **Docker / Postgres / Supabase CLI** | **MISSING** | `docker`, `psql`, `supabase` not found | Needed for local integration testing of PostgreSQL RLS & atomic RPCs |
| **macOS / Xcode** | **UNAVAILABLE** | Windows host only | iOS/iPadOS release builds, CocoaPods, and Simulator tests require a macOS machine or macOS CI runner |

---

## 2. Target Platform Baseline Matrix

| Platform | Target Form Factors | Min OS Baseline (`UAD-014`) | Distributable Artifacts | Hardware Features |
|---|---|---|---|---|
| **Windows** | Small resizable windows (`1024x700+`), Full HD/4K desktop monitors | Windows 10 21H2+ (x64) | Signed Inno Setup `.exe` installer and/or `.msix` bundle | USB/Bluetooth HID keyboard-wedge barcode scanner, system printer spooler, USB/LAN/Serial thermal ESC/POS |
| **Android** | Small/large phones, 8"–11" retail tablets | Android 7.0 (API 24+ recommended; hard floor API 23 for `flutter_secure_storage`) | Signed `.aab` (Play Store) + `.apk` (direct commercial install) | Built-in CameraX + ML Kit scanner, Bluetooth Classic/BLE/USB OTG/LAN ESC/POS printer, optional HID scanner |
| **iOS / iPadOS** | iPhone SE–Pro Max, iPad / iPad Air / Pro | iOS / iPadOS 15.0+ | Signed `.ipa` / Xcode Release Archive (App Store / Ad-Hoc / Business Distribution) | Built-in AVFoundation/Vision camera scanner, Network/BLE ESC/POS & AirPrint PDF |

---

## 3. Dependency Strategy & Cross-Platform Compatibility Matrix

Per Master Instruction Section 9, dependencies are kept minimal and verified across all three targets before pinning exact versions in `pubspec.yaml` during Phase 1:

| Capability | Recommended Package Strategy | Windows Support | Android Support | iOS Support | Verification Notes & Risks |
|---|---|---|---|---|---|
| **State & DI** | `flutter_riverpod` | Yes | Yes | Yes | Pure Dart core + Flutter provider scope |
| **Local DB & Encryption** | `drift` + `sqlite3` (`sqlite3mc` via build hooks per `UAD-009`) | Yes (Native Assets) | Yes (Native Assets) | Yes (Native Assets) | Replaces legacy `sqlite3_flutter_libs` & `sqlcipher_flutter_libs` (`drift >= 2.32`, `sqlite3 >= 3.x`). **Spike required in Phase 1** on all 3 OSes! |
| **Secure Key Storage** | `flutter_secure_storage` | Yes (Win CredMgr + AES-GCM; **needs C++ ATL**) | Yes (Keystore; minSdk >= 23; **disable Auto Backup**) | Yes (Keychain) | Must verify C++ ATL workload in Visual Studio install |
| **Cloud Backend** | `supabase_flutter` / HTTP + PostgreSQL RPCs behind `CloudBackendPort` | Yes | Yes | Yes | Never rely on `supabase_flutter` alone for offline sync; use Drift + Outbox |
| **Camera Barcode** | `mobile_scanner` | Beta (`zxing-cpp`) | Yes (CameraX/ML Kit) | Yes (AVFoundation/Vision) | On Windows, primary scanner path is **HID Keyboard-Wedge**, camera optional |
| **Google Sign-In & Drive Backup** | `google_sign_in` (Android/iOS) + Desktop OAuth 2.0 PKCE loopback (`google_sign_in_all_platforms` or custom `CloudAuthPort`) + `googleapis` | **Custom/Loopback Desktop OAuth Client ID required** (`CONF-003`) | Yes | Yes | Standard `google_sign_in` does NOT natively support Windows! Separate Desktop OAuth client ID needed |
| **PDF & System Printing** | `pdf` + `printing` | Yes (Windows Print Spooler) | Yes | Yes (AirPrint) | Embed `NotoSansBengali` + `Inter` TTF for accurate Bangla/BDT rendering |
| **Thermal ESC/POS Printing** | Dedicated thin `PrinterPort` (`unified_esc_pos_printer` or `srag_printer` / raw TCP+USB/BLE bridge) | USB/LAN/RAW driver | LAN/BLE/BT SPP/USB OTG | LAN/BLE (MFi/AirPrint caveat for Classic BT) | **Important iOS Constraint:** Standard non-MFi Classic Bluetooth SPP thermal printers do NOT work on iOS without MFi certification; iOS thermal relies on **BLE** or **LAN (Wi-Fi/Ethernet)**! |
| **Iconography** | `lucide_icons_flutter` | Yes | Yes | Yes | Use `forceCompileTimeTreeShaking()` in release builds |
| **Cryptography** | `cryptography` / `pointycastle` (Ed25519 verify, Argon2id/PBKDF2, AES-GCM, SHA-256) | Pure Dart / FFI | Pure Dart / FFI | Pure Dart / FFI | Benchmark Argon2id latency on low-end Android phones |

---

## 4. Platform-Specific Setup & Build Requirements

### 4.1 Windows Desktop
- Install Visual Studio 2022/2026 Build Tools with **"Desktop development with C++"** AND **C++ ATL for latest build tools** (required by `flutter_secure_storage`).
- Configure `windows/runner` app icon, single-instance lock (prevent two instances opening the same un-coordinated POS counter window unintentionally, or share WAL cleanly), and minimum window bounds (`960x640`).
- Packaging: Inno Setup script (`.iss`) bundling release executable, MSVC runtime redistributables, and signed `.exe` / `.msix`.

### 4.2 Android
- Configure `minSdkVersion >= 24` (or `23`), `compileSdk` matching installed SDK (`36+`).
- Set `android:allowBackup="false"` and explicit `android:dataExtractionRules` / `fullBackupContent` excluding `flutter_secure_storage` & SQLite files (`SECURITY_MODEL.md`).
- Configure `CAMERA`, `INTERNET`, `ACCESS_NETWORK_STATE`, `BLUETOOTH_SCAN`/`BLUETOOTH_CONNECT` (Android 12+ scoped permissions) with graceful permission-rationale UI.
- ProGuard/R8 keep rules for native FFI/SQLite/ML Kit symbols.

### 4.3 iOS / iPadOS
- `Info.plist` usage descriptions: `NSCameraUsageDescription`, `NSBluetoothAlwaysUsageDescription`, `NSLocalNetworkUsageDescription` (LAN thermal printer discovery on iOS 14+).
- Dedicated iOS OAuth URL scheme in `Info.plist` for Google Sign-In.
- Release signing via macOS Xcode / CI runner (`xcodebuild -exportArchive`).
