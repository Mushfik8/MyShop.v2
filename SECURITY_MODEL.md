# HishabFlow — Security, Isolation & Licensing Model (`SECURITY_MODEL.md`)

**Status:** Milestone 1 Draft (Pre-Implementation Architectural Review)  
**Cross-References:** [ARCHITECTURE.md](./ARCHITECTURE.md), [DATABASE_SCHEMA.md](./DATABASE_SCHEMA.md), [ROLE_PERMISSION_MATRIX.md](./ROLE_PERMISSION_MATRIX.md)  
**Last Updated:** 2026-12-29  

---

## 1. Threat Model & Security Objectives

HishabFlow protects high-value retail financial data, supplier pricing margins, customer credit ledgers, and multi-tenant business records across potentially shared POS counters and untrusted networks.

### Primary Threats Mitigated
1. **Cross-Tenant Data Exposure:** One retail customer reading/modifying another customer's catalog, sales, or profit data in a shared cloud backend or multi-business device.
2. **Insider Privilege Escalation (Cashier Tampering):** Cashiers inspecting purchase costs/business-wide margins, altering product prices, deleting/voiding completed sales silently, or adjusting stock balances without authorization.
3. **Device Theft / Local File Extraction:** Copying raw `.sqlite` or backup files off a Windows counter PC or mobile device.
4. **Credential / Token Hijacking:** Extracting cloud API refresh tokens, Google Drive tokens, or local password hashes.
5. **Backup Tampering or Stale Restore Rollback:** Corrupted/forged backup archives or silently overwriting newer synced state.

---

## 2. Customer Data Ownership & Multi-Tenant Isolation

### 2.1 Zero Mandatory Vendor Access
- Customers run in **Local-Only Mode** (zero external network connections) OR connect their **own** Supabase/PostgreSQL instance (`UAD-001`).
- No hidden telemetry, analytics, or vendor-privileged admin backdoor roles are provisioned in customer schemas.

### 2.2 Local Isolation
- Every query in `data_local` DAOs mandates an explicit `business_id` scope bound to the active `SessionContext` (`core_domain`).
- Switching businesses unloads active Riverpod session/repository providers and clears in-memory caches (`ProviderContainer` invalidation).

### 2.3 Cloud PostgreSQL Isolation (RLS + Server Authorization)
- **Every** table on PostgreSQL enables `ALTER TABLE ... ENABLE ROW LEVEL SECURITY` and `FORCE ROW LEVEL SECURITY`.
- Client requests authenticate as a user (`auth.uid()`); access is granted **only** when `cloud_business_members` confirms active membership for that `business_id`.
- Sensitive financial RPCs (`rpc_commit_sale_atomic`, `rpc_adjust_stock_atomic`, `rpc_get_profit_report`) perform explicit server-side permission checks against `roles` + `role_permissions` inside `SECURITY DEFINER` functions with strict `SET search_path = public, pg_temp`.
- Cashiers do NOT hold direct SQL `SELECT` permission on `purchases`, `purchase_items`, or cost columns (`cost_price_paisa`, `avg_cost_paisa`, `cogs_total_paisa`).

---

## 3. Local Data-at-Rest Protection & OS Key Storage

### 3.1 Encrypted SQLite (`sqlite3mc` — `UAD-009`)
- Local SQLite database files are encrypted at rest via `SQLite3MultipleCiphers` (`sqlite3mc`) configured through Dart `package:sqlite3` build hooks (`PRAGMA key`).
- **Database Key Management (`CONF-005`):**
  - On business creation/device setup, `core_security` generates a cryptographically random 256-bit `local_db_key` via `Random.secure()`.
  - `local_db_key` is stored exclusively inside OS hardware/credential storage (`flutter_secure_storage`):
    - **Windows:** Windows Credential Manager + AES-GCM encrypted `.secure` payload.
    - **Android:** Android Keystore (RSA OAEP / AES-GCM, `minSdk >= 23`). **Mandatory:** Exclude `flutter_secure_storage` preferences and local SQLite files from Android `android:allowBackup` (`fullBackupContent` / `dataExtractionRules`) so Android OS cloud backup never desynchronizes Keystore keys!
    - **iOS:** Apple Keychain Services (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`).

### 3.2 Secrets Never Stored in Plaintext
- Cloud refresh tokens, Google OAuth tokens, and DB keys NEVER reside in `SharedPreferences`, SQLite domain tables, logs, or crash reports.

---

## 4. Authentication, Fast Cashier Switching & Session Security

| Auth Context | Mechanism | Safeguards |
|---|---|---|
| **Local-Only Staff Login** | Username + Password (`Argon2id` or `PBKDF2-HMAC-SHA256` with per-user 16-byte random salt, ≥ 100k iterations) | Constant-time hash comparison; exponential lockout after 5 failed attempts (`30s`, `2m`, `10m`) |
| **Fast POS Cashier Switch** | 4–6 digit staff PIN (`pin_hash`, per-user salted hash) | Dedicated shift-switch modal; 5 wrong PINs locks PIN entry and forces full password/Manager override; every switch logged in `audit_logs` |
| **Cloud Sync Auth** | Customer Supabase/PostgreSQL JWT auth (`email/password` or OAuth) | Short-lived JWT + secure-stored refresh token; device revocation (`devices.is_revoked = true`) blocks token sync immediately |
| **Google Drive Backup Auth** | `OAuth 2.0 + PKCE` (`drive.appdata` or `drive.file` least-privilege scope ONLY — never full `drive` read/write across user's unrelated files!) | Separate Desktop loopback client (Windows) and Android/iOS OAuth clients (`CONF-003`) |

---

## 5. Immutable Hash-Chained Audit Trail (`REQ-RPT-003`)

Every security-critical and financially material event appends a row to `audit_logs`:
- Covered actions: Login/Failed Lockout, Role/Permission Edits, Product Cost/Price Changes, Stock Adjustments/Transfers, Offline Allocation Grant/Reclaim, Sale Voids/Returns, Discounts above Cashier threshold, Conflict Resolutions, Cloud Connect/Disconnect, Backup Creation/Restore, License Activation.
- **Tamper Evidence:** Each audit record computes `entry_hash = SHA256(prev_hash || business_id || device_id || actor_user_id || action_code || entity_id || after_json || created_at)`. An audit integrity verifier tool checks chain continuity per device and flags missing/edited rows.
- **Log Redaction:** Secrets (`password_hash`, `pin_hash`, tokens, OAuth secrets) are stripped before writing `before_json`/`after_json` or console diagnostics.

---

## 6. Backup Encryption & Restore Integrity (`REQ-BKP-001..004`)

1. **Snapshot Format (`.hbfbak`):**
   - Step 1: Execute SQLite `VACUUM INTO '<temp_snapshot.sqlite>'` inside an isolated read-consistent transaction so WAL frames are safely consolidated without corrupting live writes.
   - Step 2: Generate `manifest.json` (`format_version`, `schema_version`, `business_id`, `business_name`, `source_device_id`, `last_pulled_server_seq`, `pending_outbox_count`, `created_at`, `db_sha256`).
   - Step 3: Encrypt payload using **AES-256-GCM** with key derived via **Argon2id / PBKDF2** from user backup passphrase + random 16-byte salt (and display/export a 256-bit Recovery Key per `UAD-013`).
2. **Restore Verification Gates:**
   - Verify AEAD auth tag and `db_sha256` before touching the live database.
   - Check `schema_version` (apply forward migrations if backup is from an older HishabFlow version; block downgrade if backup schema > app schema).
   - **Pre-Restore Safety Snapshot:** Automatically write an emergency local rollback copy of the current DB before swapping files.
   - **Cloud Conflict Warning (`CONF-006`):** If restoring onto a cloud-linked business, warn explicitly if local un-synced `sync_outbox` items exist, assign a fresh `device_id` on restore, and re-pull authoritative cloud deltas so stale state never overwrites newer cloud transactions.

---

## 7. Commercial Software Licensing Architecture (`UAD-004`)

1. **Offline-Verifiable Signed Entitlement:**
   - License token contains canonical JSON claims signed with the vendor's **Ed25519** private key; the client verifies the signature offline using an embedded Ed25519 public key.
   - Claims: `license_id`, `tier`, `business_id` (bound after activation), `max_stores`, `max_devices`, `features[]`, `issued_at`, `expires_at` (optional), `grace_days`.
2. **Customer Data Safety Guarantee:**
   - Even if a subscription/maintenance term expires past `grace_days`:
     - **Blocked:** Adding new stores/devices beyond free/base tier, creating new cloud-synced commercial operations (exact restriction governed by `UAD-004`).
     - **NEVER Blocked:** Viewing historical sales/inventory/reports, exporting PDF/CSV records, or creating/downloading local & Google Drive backups of customer-owned data.
3. **Anti-Clock-Tampering Guard:**
   - Store monotonic `highest_seen_utc` locally (`audit_logs` / secure storage); detect backward system clock rollback (`now < highest_seen_utc - 24h`) and warn/flag without falsely locking legitimate offline businesses.
