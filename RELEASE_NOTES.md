# HishabFlow Commercial Release Notes (`RELEASE_NOTES.md`)

**Release:** `v1.0.0+1` (`versionCode: 1`)  
**Release Date:** 2026-12-29  
**Product:** HishabFlow Retail Management & Offline-First POS  

---

## 1. Platform Readiness Summary (Observed Truth)

- **Android (`v1.0.0+1`):** Release **APK** (`93.0 MB`, SHA-256 `1DCCDB19082A5F26674D798476DF21B0E11B465B75C376CFE2F469917EC08FC8`) and **App Bundle (`.aab`)** (`82.6 MB`, SHA-256 `774CDF4C78730364B4ADF152B4153FE9667785723A0DE366E964C33A9AAB9E65`) compiled with R8 optimization (`isMinifyEnabled = true`, `isShrinkResources = true`), tree-shaken icon fonts (`lucide.ttf` `-96.3%`), release `INTERNET` + `ACCESS_NETWORK_STATE` + `CAMERA` permissions, and backup extraction exclusion rules. Local verification build used debug keystore fallback; commercial release signing uses `android/key.properties`.
- **Windows Desktop (`Win32 x64 Native Runner`):** Commercial runner hardening (`Local\HishabFlow_SingleInstance_Mutex`, DPI-scaled `960x640` `WM_GETMINMAXINFO` floor, branded `Runner.rc`) and Inno Setup installer script ([hishabflow_installer.iss](file:///c:/Users/mushf/OneDrive/Desktop/pppppppp/packaging/windows/hishabflow_installer.iss)) are committed. **Not marked release-ready on current workstation yet** because Visual Studio C++ + ATL, Windows Developer Mode symlinks, and Inno Setup 6 (`ISCC.exe`) are absent on this build host and `flutter build windows --release` must be run on a configured Windows build agent.
- **iOS / iPadOS (`iOS 15.0+`):** Production `Info.plist` permissions (`Camera`, `Local Network`, `Bonjour`, `Bluetooth`, `Files`, `ITSAppUsesNonExemptEncryption`), `Release.entitlements`, `ExportOptions.plist`, and macOS archive script ([build_ios_release.sh](file:///c:/Users/mushf/OneDrive/Desktop/pppppppp/packaging/ios/build_ios_release.sh)) are configured. **Cannot be compiled or signed on Windows**; must run on macOS + Xcode prior to App Store / TestFlight distribution.

---

## 2. Highlights Included in `v1.0.0+1`

### Core Retail & POS Engine
- **Fast POS Workspace:** Multi-variant & multi-unit checkout, decimals (`ScaledQty`), quick manual items, customer lookup & Baki (due) credit limits, split multi-tender checkout (`Cash`, `bKash`, `Nagad`, `Rocket`, `Card`, `Bank`, `Due`), held/parked carts, sales returns/voids with inline Supervisor PIN override, and full cash shift drawer reconciliation.
- **Keyboard & Hardware Integration:** Desktop shortcuts (`F1`–`F12`), global USB/Bluetooth HID keyboard-wedge scanner decoding (`HidBarcodeWedgeController`), live camera barcode/QR scanning (`MobileScanner` on Android/iOS), A4/80mm/58mm Bangla+English PDF print/export (`ReceiptPdfService`), and raw LAN TCP port `9100` ESC/POS thermal receipt + cash drawer kick streaming (`EscPosReceiptBuilder`).
- **Purchasing, Financial Accounting & Historical Cost Invariance:** Integer-paisa half-up & MWAC accounting (`DecimalMoneyMath`), suppliers & payables, GRN purchases & purchase returns, expenses, store stock transfers, cycle-count audits, damaged write-offs, and store/consolidated P&L.
- **Offline & Distributed Sync:** Durable outbox with idempotency keys, exponential backoff retries, Strict vs Allocated offline quota modes, server atomic stock validation (`CloudSyncAuthorityServer`), optimistic version conflict detection, and `CloudServerRbacGateway` HTTP `403` enforcement.

### Security, Licensing & Backup/Restore
- **Local Encrypted SQLite:** `sqlite3mc` encryption at rest, WAL journal mode, foreign-key enforcement (`PRAGMA foreign_keys = ON`), schema `v6` (`v1..v5 -> v6` upgrade paths verified), and tamper-evident `audit_logs` hash chain.
- **Encrypted Backup & Restore (`HBFBAK1`):** AES-256-GCM + PBKDF2-HMAC-SHA256 + SHA-256 full business archives (`46` tables) with atomic transaction rollback and permanent read/export access even after license expiry.
- **Commercial Ed25519 Licensing:** Compile-time vendor public key injection (`--dart-define=HISHABFLOW_VENDOR_PUBKEY_B64`) and offline provisioning CLI (`tool/provision_license.dart`).
- **Six-Viewport Quality Audit:** Cleanly verified across `320x640`, `412x915`, `390x844`, `800x1280`, `1024x700`, and `1440x900` with `0` analyzer issues and `0` formatting diffs. See [QA_REPORT.md](file:///c:/Users/mushf/OneDrive/Desktop/pppppppp/QA_REPORT.md) and [KNOWN_LIMITATIONS.md](file:///c:/Users/mushf/OneDrive/Desktop/pppppppp/KNOWN_LIMITATIONS.md).
