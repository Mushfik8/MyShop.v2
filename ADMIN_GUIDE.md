# HishabFlow Administrator & Governance Guide (`ADMIN_GUIDE.md`)

**Version:** `1.0.0+1`  
**Audience:** Business Owners, IT Administrators, Operations Managers, Commercial Release Provisioners  

---

## 1. Security Architecture Overview

- **At-Rest Database Encryption:** Local SQLite database (`hishabflow_local_v1.sqlite`) runs under `sqlite3` with `sqlite3mc` encryption hooks and `PRAGMA journal_mode = WAL; PRAGMA foreign_keys = ON;`. The 32-byte key is stored in hardware-backed/OS secure storage (`flutter_secure_storage`: Windows DPAPI/Credential Manager, Android Keystore, iOS Keychain) and excluded from Android Auto Backup (`android:allowBackup="false"`, `backup_rules.xml`, `data_extraction_rules.xml`).
- **Password & PIN Hardening:** Passwords and 4–6 digit staff PINs use salted `PBKDF2-HMAC-SHA256` (`120,000` iterations default; minimum verification floor `1,000` iterations) with constant-time comparison and exponential lockout (`5` failures -> `30s`, `2m`, `10m`).
- **Tamper-Evident Audit Hash Chain:** Every sensitive action (sale, void, refund, discount/supervisor override, purchase, expense, stock adjustment, backup/restore, license activation, failed login, sync access denial) appends a linked `prev_hash` -> `entry_hash` row to `audit_logs`. Administrators can run integrity verification from **Settings -> Audit Log -> Verify Hash Chain**.

---

## 2. Multi-Store Management & Isolation

Under **Settings -> Business & Stores**:
- **Business Profile:** Configure legal name, BIN/VAT registration, phone/email/address, retail categories, default currency (`BDT`, etc.), and language (`English` / `বাংলা`).
- **Branches (`Stores`):** Owners can create additional stores up to the active license tier's `maxStores` ceiling, toggle **Strict** vs **Allocated** offline stock policy per branch, and update store details.
- **Strict Store Scoping:** Non-owner/non-all-store staff (`Manager`, `Cashier`, scoped `Custom` roles) are restricted both locally in repository methods (`session.canAccessStore(storeId)`) and on the HTTP sync gateway (`CloudServerRbacGateway`). Cross-store sales voids, returns, shift closes, expenses, purchases, device revocations, and reports throw `PermissionDeniedException` / HTTP `403`.

---

## 3. Staff, Roles & Permissions

Under **Settings -> Staff & Roles**:
- **Built-in System Roles (`SystemRoleCode`):**
  - `owner` (`Business Owner`): Holds all permissions including `business.ownership.transfer`, `license.manage`, `backup.create_restore`, consolidated business reports, P&L, and role management.
  - `manager` (`Manager`): Scoped store operations, purchasing, expenses, stock audits, inventory transfers, operational reports, and supervisor PIN overrides; denied `license.manage`, `backup.create_restore`, and ownership transfer.
  - `cashier` (`Cashier`): Strictly limited to counter POS checkout, hold/resume cart, own shift operations, and viewing customer balances. Blocked from `Settings`, `Backup/License`, `Suppliers`, `Purchases`, `Expenses`, `catalog.view_cost`, `report.profit_margin`, `report.consolidated`, both in UI navigation (`RoutePermissionGuard` redirecting to `/access-denied`), repository calls, and HTTP sync routes (`403 Forbidden`).
  - `admin` / `Custom Role`: Custom roles sanitize away `business.ownership.transfer` automatically via `RolePermissionDefaults.sanitizeCustomPermissions`.
- **Supervisor Override:** Cashiers performing line discounts/price overrides beyond role cap (`maxDiscountBps`) or sales returns/voids require an inline Manager/Owner PIN prompt; the supervisor's user ID, action, and reason are recorded in `audit_logs` and `sales`/`sale_returns`.

---

## 4. Commercial Licensing & Vendor Provisioning (`.hbflic`)

HishabFlow enforces offline-verifiable commercial entitlements signed with **Ed25519** (`HBFLIC1.<payloadB64Url>.<sigB64Url>`):
- **Vendor Keypair Generation (Keep Private Key Strictly Offline):**
  ```powershell
  dart run tool/provision_license.dart keygen
  ```
- **Baking Public Key into Release Builds:** Pass `--dart-define=HISHABFLOW_VENDOR_PUBKEY_B64=<PUBLIC_KEY_B64>` when invoking `flutter build` or packaging scripts (`packaging/windows/build_windows_installer.ps1`, `packaging/android/build_android_release.ps1`, `packaging/ios/build_ios_release.sh`). Never bundle or commit the vendor private seed.
- **Issuing a Customer License:**
  ```powershell
  dart run tool/provision_license.dart sign `
    --priv=<PRIVATE_SEED_B64> `
    --business-id=<TARGET_BUSINESS_UUID_OR_*> `
    --customer="Shop Name Ltd" `
    --tier=multi_store `
    --max-stores=5 `
    --max-devices=10 `
    --days=365
  ```
- **Activating Offline in HishabFlow:** Open **Settings -> License**, paste the `HBFLIC1...` token, and click activate.
- **Clock Tamper & Expiry Protection:** `LocalSecurityVaultService` records high-watermark monotonic UTC timestamps and flags backward clock jumps `> 24h` (`clockTampered`). On expiry beyond `graceDays`, new record creation locks down safely while read access, reporting, and encrypted `.hbfbak` export remain enabled permanently.

---

## 5. Device Registration, Offline Stock Quota & Sync Center

Under **Settings -> Business & Stores** (`Registered Devices`) and **Sync Center**:
- **Device Management:** Every terminal receives a cryptographic `device_install_id` and is stored in `devices` with its assigned `store_id`. Admins/Owners can rename devices (`Floor Tablet 2`, `Counter PC 1`) or **Revoke Device**, immediately preventing further sign-ins or sync requests from that terminal.
- **Offline Allocation Pools (`OfflineStockMode.allocated`):** In Allocated mode, Managers/Owners grant time-bounded device quotas (`offline_stock_allocations`) deducted cleanly from main pool without allowing cross-device oversell.
- **Synchronization Modes (`Local-Only` vs `Cloud-Synced`):**
  - **Local-Only:** Operates indefinitely without a remote sync endpoint.
  - **Cloud-Synced:** Uses durable local `sync_outbox`, idempotency keys (`idempotency_key`), exponential backoff retries (`attempt_count`, `next_retry_at`), optimistic expected-version checks, atomic server stock deduction, and conflict flagging (`sync_conflicts`) without silent Last-Write-Wins overwrites.
  - Any `SyncConflict` rejected by the server preserves the original local transaction marked cleanly (`Conflict` / `Rejected`) for administrator acknowledgement in **Settings -> Business & Stores / Sync Center**.

---

## 6. Financial Accounting Rules & Shift Audits

- **Decimal-Safe Integer-Paisa Math:** All currency uses integer paisa (`BDT * 100`) and `BigInt` half-up multiplication/rounding (`DecimalMoneyMath`), avoiding binary float drift (`19.99`, fractional weights `ScaledQty.scale = 10000`).
- **Historical Cost Accounting Invariance:** Every `sale_items` row locks `unit_cost_paisa` at checkout time from current store batch/MWAC valuation (`inventory_balances.avg_cost_paisa`). Subsequent purchases at higher/lower supplier costs update store MWAC going forward without ever rewriting prior sales COGS or P&L.
- **Cash Shift Reconciliation:** Every cash sale (clamped cleanly to net due after change via `remainingCashToApply`), cash due collection, drawer pay-in/pay-out, cash expense, and cash refund reconciles deterministically into shift `expected_cash_paisa` vs `counted_cash_paisa`.
