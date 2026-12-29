# HishabFlow Known Limitations & Platform Notes (`KNOWN_LIMITATIONS.md`)

**Version:** `1.0.0+1`  
**Last Verified:** 2026-12-29  

This document records verified technical constraints, intentionally unbuilt/deferred hardware pathways, and current build-host limitations so operators and release engineers never rely on assumed capabilities.

---

## 1. Current Build Host Toolchain Constraints (Verified 2026-12-29)

1. **Windows Release Build & Installer Not Built on This Workstation:**
   - Executing `flutter build windows --release` on the current Windows 11 workstation failed with: `Building with plugins requires symlink support. Please enable Developer Mode in your system settings`, and `flutter doctor -v` reported `[X] Visual Studio not installed` (missing C++ Desktop Development & C++ ATL workloads) and no Inno Setup (`ISCC.exe`).
   - All native Windows runner hardening (`main.cpp`, `win32_window.cpp`, `Runner.rc`) and packaging scripts ([hishabflow_installer.iss](file:///c:/Users/mushf/OneDrive/Desktop/pppppppp/packaging/windows/hishabflow_installer.iss), [build_windows_installer.ps1](file:///c:/Users/mushf/OneDrive/Desktop/pppppppp/packaging/windows/build_windows_installer.ps1)) are prepared, **but a compiled Windows `.exe` / Setup installer has not yet been built or verified on a Visual Studio-equipped Windows build machine.**
2. **iOS Release Archive (`.ipa`) Not Compiled on This Workstation:**
   - This workstation runs Microsoft Windows 11; Apple Xcode, CocoaPods/SPM iOS SDK linking, and Apple code signing require macOS. Complete iOS release configs ([Info.plist](file:///c:/Users/mushf/OneDrive/Desktop/pppppppp/ios/Runner/Info.plist), [Release.entitlements](file:///c:/Users/mushf/OneDrive/Desktop/pppppppp/ios/Runner/Release.entitlements), [ExportOptions.plist](file:///c:/Users/mushf/OneDrive/Desktop/pppppppp/ios/ExportOptions.plist), [build_ios_release.sh](file:///c:/Users/mushf/OneDrive/Desktop/pppppppp/packaging/ios/build_ios_release.sh)) are in place, **but `flutter build ipa --release` must be run and verified on macOS before App Store / TestFlight distribution.**
3. **Device UI Tests Run Under Headless Flutter Test Harness Only:**
   - Automated tests verify `93` cases (unit, widget, responsive 6-viewport integration, migration, WAL SQLite, backup/restore, sync HTTP loopback, RBAC) under `flutter test --no-pub`. There is no separate `integration_test/` suite run on attached physical Android/iOS/Windows hardware in this session.

---

## 2. Printer Hardware Limitations

- **Supported Printer Paths:**
  - **System Print Spooler & AirPrint (`ReceiptPdfService`):** A4 tax invoices, 80mm/58mm PDF receipts, and A5 due receipts via Windows Print Spooler, Android Print Framework, and iOS AirPrint, including full Bangla (`NotoSansBengali`) & English (`Inter`) glyphs.
  - **Direct LAN / Wi-Fi Raw ESC/POS (`EscPosReceiptBuilder.sendToNetworkPrinter`):** Direct TCP socket streaming on port `9100` (`58mm` 32-col / `80mm` 48-col, cash-drawer kick `ESC p`, paper cut `GS V`).
- **Limitations:**
  - **No raw direct Bluetooth Classic SPP (`RFCOMM`) or raw USB-Serial COM port driver inside Dart:** Thermal printers connected strictly via Bluetooth Classic SPP (especially non-MFi printers on iOS) or raw USB serial ports **without** an OS print queue/TCP bridge are not directly streamed by raw socket. On Windows/Android, install the manufacturer's OS printer driver to print via **Print (A4/80mm/58mm PDF)** or connect via LAN/Wi-Fi `9100` (`192.168.x.x:9100`).
  - **Hardware ESC/POS character set encoding:** Raw ESC/POS mode normalizes `৳` to ASCII `Tk ` and strips non-ASCII codepoints (`EscPosReceiptBuilder`) so generic thermal printers without custom Bangla codepages print clean aligned receipts without garbled bytes. For native Bangla/Unicode script printing, use the OS PDF print path (`Printing.layoutPdf`).

---

## 3. Barcode Scanner Limitations

- **Camera Scanning (`MobileScanner`):** Supported on **Android** and **iOS** only (`BarcodeScannerCapabilities.supportsCameraScanner`).
- **Windows Desktop:** Built-in webcam scanning is intentionally disabled on desktop; **USB or Bluetooth HID keyboard-wedge barcode scanners** (`HidBarcodeWedgeController`) and manual input are primary (`BarcodeScannerCapabilities.supportsHidWedgePrimary`). HID burst detection assumes scanner inter-character interval `<= 80ms` ending with `Enter` or `Tab` (`HidScannerConfig`).

---

## 4. Cryptography, Licensing & Sync Boundaries

- **Development Fallback Vendor Public Key:** Without `--dart-define=HISHABFLOW_VENDOR_PUBKEY_B64=<base64url>` at compile time, `HishabLicenseVerifier` falls back to its built-in development bytes ([license_verifier.dart](file:///c:/Users/mushf/OneDrive/Desktop/pppppppp/lib/core/security/license_verifier.dart)). Commercial releases **must** generate a real vendor Ed25519 keypair via `tool/provision_license.dart keygen` and bake the public key via `--dart-define`.
- **Device-Vault vs Passphrase Backup Portability:** `.hbfbak` backups exported with a blank passphrase (`device_vault` mode) are bound to the originating device's secure storage key (`flutter_secure_storage`) and **cannot** be decrypted on another device. Always supply a passphrase (`passphrase_pbkdf2`) for cross-device migration or disaster recovery.
- **Sync Architecture Scope:** The bundled server authority ([cloud_sync_authority_server.dart](file:///c:/Users/mushf/OneDrive/Desktop/pppppppp/lib/data/sync/cloud_sync_authority_server.dart), [cloud_server_rbac_gateway.dart](file:///c:/Users/mushf/OneDrive/Desktop/pppppppp/lib/data/sync/cloud_server_rbac_gateway.dart), and [sync_transport.dart](file:///c:/Users/mushf/OneDrive/Desktop/pppppppp/lib/data/sync/sync_transport.dart)) runs local loopback / self-hosted HTTP REST sync against SQLite. Hosted third-party multi-region SaaS deployment & Windows desktop Google OAuth client ID setup require external cloud configuration before enabling `cloud_synced` over public internet (`PLATFORM_COMPATIBILITY.md`).
- **Physical Clock Tamper Floor:** `LocalSecurityVaultService` flags backward system clock jumps larger than `24h` against local monotonic high-watermark timestamps, not external NTP servers when operating 100% offline.
