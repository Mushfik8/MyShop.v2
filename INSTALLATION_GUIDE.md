# HishabFlow Commercial Installation & Release Build Guide (`INSTALLATION_GUIDE.md`)

**Version:** `1.0.0+1` (`versionCode: 1`)  
**Package ID / Bundle ID:** `com.hishabflow.app.hishabflow`  

---

## 1. Platform Support & Verified Build Status (As of 2026-12-29)

| Platform | Binary Type | Local Build Verification Status on Current Host | Required Release Prerequisites |
| :--- | :--- | :--- | :--- |
| **Android** (`minSdk 24` / API 36+) | Native APK & Play App Bundle (`.aab`) with R8 + `sqlite3mc` | **VERIFIED & BUILT** (`app-release.apk`: `93.0 MB`, `app-release.aab`: `82.6 MB`) | Provide git-ignored `android/key.properties` + `.jks` keystore (`create_release_keystore.ps1`) for Play Store / commercial release signing |
| **Windows** (`Windows 10 21H2+ x64`) | Native Win32/x64 C++ Runner (`hishabflow.exe`) + Inno Setup Installer (`.exe`) — *not a web wrapper* | **CONFIGURED ONLY — NOT BUILT ON CURRENT HOST** (`flutter build windows --release` blocked by missing Developer Mode symlinks, missing Visual Studio C++ + ATL, and missing Inno Setup 6) | Enable Windows Developer Mode, install VS 2022/2026 "Desktop development with C++" + "C++ ATL", and install Inno Setup 6 (`ISCC.exe`) |
| **iOS / iPadOS** (`iOS 15.0+`) | Native Swift/UIKit Runner + Swift Package Manager + `.ipa` Archive | **CONFIGURED ONLY — CANNOT BUILD ON WINDOWS** (Apple Xcode requires macOS) | macOS host with Xcode, Apple Developer Distribution Certificate & Provisioning Profile |

---

## 2. Vendor Ed25519 Key Injection (All Platforms)

Before compiling any commercial release binary, generate a vendor Ed25519 keypair offline (never commit the private seed):

```powershell
dart run tool/provision_license.dart keygen
```

Supply the generated Base64URL public key via `--dart-define=HISHABFLOW_VENDOR_PUBKEY_B64=<PUBLIC_KEY_B64>` to embed signature verification for commercial `.hbflic` licenses.

---

## 3. Android Installation & Release Build

### End-User Installation
- **Play Store:** Distribute `hishabflow-release.aab`.
- **Direct Commercial Sideload:** Distribute signed `hishabflow-release.apk` (Android 7.0+ / API 24+).
- **Upgrade Installation:** Install the newer APK/AAB signed with the **same release keystore** and matching `applicationId` (`com.hishabflow.app.hishabflow`) cleanly over the previous version. Local encrypted SQLite (`hishabflow_local_v1.sqlite`) and Android Keystore vault keys remain intact in app-private storage (`android:allowBackup="false"` prevents external cloud extraction). Always export a passphrase `.hbfbak` archive before upgrading.

### Commercial Release Build Steps (Windows / macOS / Linux)
1. Create a persistent release signing keystore (once, back up offline):
   ```powershell
   .\packaging\android\create_release_keystore.ps1
   ```
2. Build signed APK & Play Store App Bundle:
   ```powershell
   .\packaging\android\build_android_release.ps1 `
     -RequireReleaseKeystore `
     -VendorPubKeyB64 "<PUBLIC_KEY_B64>"
   ```
3. Outputs appear in `dist\android\hishabflow-release.apk` and `dist\android\hishabflow-release.aab` with `.sha256` checksum files.

---

## 4. Windows Desktop Installation & Installer Packaging

HishabFlow compiles to a native Win32/x64 C++ application (`windows/runner/hishabflow.exe`, bundled `flutter_windows.dll`, plugin DLLs, `sqlite3mc` native assets, `Inter`/`NotoSansBengali` fonts) with a Windows single-instance mutex (`Local\HishabFlow_SingleInstance_Mutex`) and `960x640` DPI-aware minimum window bounds.

### Build Machine Prerequisites
1. Enable **Windows Developer Mode** (`Settings -> System -> For developers -> Developer Mode = On`, required for Flutter plugin symlinks).
2. Install **Visual Studio 2022 or 2026 Build Tools** with:
   - **Desktop development with C++**
   - **C++ ATL for latest build tools** (required by `flutter_secure_storage`)
3. Install **Inno Setup 6** (`ISCC.exe`).

### Building the Genuine Windows Installer
```powershell
.\packaging\windows\build_windows_installer.ps1 `
  -AppVersion "1.0.0" `
  -VendorPubKeyB64 "<PUBLIC_KEY_B64>"
```
This runs `flutter analyze --no-pub`, `flutter test --no-pub`, compiles `build\windows\x64\runner\Release\hishabflow.exe`, and packages `dist\windows\HishabFlow-Setup-1.0.0-x64.exe` with `.sha256` digest. (Code-sign the final Setup `.exe` with your Authenticode certificate via `signtool.exe` before customer distribution.)

### Windows Clean Install vs Upgrade Install & Data Preservation
- **Clean Install:** Run `HishabFlow-Setup-<version>-x64.exe`. Installs per-user or system-wide (`{autopf}\HishabFlow`), creates Start Menu & optional Desktop shortcuts, and stores encrypted SQLite data outside the program folder under `%LOCALAPPDATA%` / `%APPDATA%` plus Windows Credential Manager DPAPI keys.
- **Upgrade Install:** Fixed `AppId={{9E7B6E8C-3A4F-4D89-B92D-2F4D0A7F1101}` updates binaries cleanly in place without deleting user databases or secure vault credentials. Export a passphrase `.hbfbak` backup before every upgrade.

---

## 5. iOS / iPadOS Release Configuration & Build (macOS Only)

Configured files ready in `ios/`:
- [Info.plist](file:///c:/Users/mushf/OneDrive/Desktop/pppppppp/ios/Runner/Info.plist): `NSCameraUsageDescription`, `NSPhotoLibraryUsageDescription`, `NSLocalNetworkUsageDescription`, `NSBonjourServices` (`_ipp._tcp`, `_ipps._tcp`, `_pdl-datastream._tcp`, `_http._tcp`), `NSBluetoothAlwaysUsageDescription`, `LSSupportsOpeningDocumentsInPlace`, `UIFileSharingEnabled`, and `ITSAppUsesNonExemptEncryption` (`<true/>`).
- [Release.entitlements](file:///c:/Users/mushf/OneDrive/Desktop/pppppppp/ios/Runner/Release.entitlements), [ExportOptions.plist](file:///c:/Users/mushf/OneDrive/Desktop/pppppppp/ios/ExportOptions.plist), and `IPHONEOS_DEPLOYMENT_TARGET = 15.0` using Flutter Swift Package Manager (`enable-swift-package-manager`).

### Building `.ipa` on macOS
1. Open `ios/Runner.xcworkspace` in Xcode once to select your Apple Developer **Team** under *Signing & Capabilities*.
2. Execute on macOS:
   ```bash
   export HISHABFLOW_VENDOR_PUBKEY_B64="<PUBLIC_KEY_B64>"
   ./packaging/ios/build_ios_release.sh
   ```
3. Distribute via TestFlight / App Store Connect or Ad-Hoc / Apple Business Manager Enterprise MDM.
