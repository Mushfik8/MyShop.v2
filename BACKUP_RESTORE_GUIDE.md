# HishabFlow Encrypted Backup & Restore Guide (`BACKUP_RESTORE_GUIDE.md`)

**Version:** `1.0.0+1`  
**Archive Format:** `HBFBAK1` (`.hbfbak`) · Encrypted Local Business Archive  

---

## 1. Data Ownership Guarantee
HishabFlow enforces an offline **Customer Data Ownership Guarantee** ([tenancy_auth_repository.dart](file:///c:/Users/mushf/OneDrive/Desktop/pppppppp/lib/data/local/repositories/tenancy_auth_repository.dart), [license_verifier.dart](file:///c:/Users/mushf/OneDrive/Desktop/pppppppp/lib/core/security/license_verifier.dart)):
- Reading reports and exporting encrypted `.hbfbak` backups **never stop working** if a trial or commercial `.hbflic` license enters grace period or expires (`expiredReadOnly`).
- Backups contain only business records owned by the active `business_id` (`46` tables in parent-to-child foreign-key topological order). Sibling businesses in multi-tenant databases are excluded on export and left untouched on restore.

---

## 2. Cryptographic Format & Portability Modes

Every `.hbfbak` archive uses:
1. **Payload Hashing:** `SHA-256` digest computed over canonical inner JSON (`formatVersion`, `schemaVersion`, `businessId`, `rowCounts`, `tables`) before encryption.
2. **Symmetric Encryption:** `AES-256-GCM` authenticated cipher with `12`-byte random CSPRNG nonce (`nonceB64`) and authentication tag (`macB64`).
3. **Key Derivation (`PBKDF2-HMAC-SHA256`, `10,000` iterations, `16`-byte salt):**
   - **Passphrase Mode (`passphrase_pbkdf2` — RECOMMENDED for Disaster Recovery & Upgrade Migrations):** User-entered backup passphrase encrypts the archive so it **can be restored onto any replacement Windows, Android, or iOS device** after OS reinstall or hardware replacement.
   - **Device-Vault Mode (`device_vault`):** Leaving passphrase blank derives the key from the local hardware/OS secure vault key (`flutter_secure_storage`). Convenient for fast same-device restore, but **cannot be decrypted on a new PC/phone if OS secure storage was wiped**.

> **IMPORTANT:** Always use a **Passphrase-Protected Backup** (`passphrase_pbkdf2`) before OS upgrades, device replacements, uninstallations, or factory resets.

---

## 3. Creating an Encrypted Backup

1. Sign in as **Owner** (or custom role holding `backup.create_restore`; Cashiers and default Managers cannot export or restore backups).
2. Open **Settings -> License** (`Backup & License` section).
3. Click **Export Backup (.hbfbak)**.
4. Enter a strong passphrase (leave blank only for same-device vault backups) and click **Choose Destination & Export**.
5. Save `hishabflow_backup_YYYYMMDD_HHMMSS.hbfbak` to an offline USB drive, secondary PC, or encrypted storage folder.

During export:
- `BackupRestoreRepository` executes `PRAGMA wal_checkpoint(PASSIVE);` prior to opening the read transaction so pending WAL disk frames are flushed into the snapshot cleanly.
- Export appends a hash-chained `BACKUP_CREATED` event to `audit_logs`.

---

## 4. Verifying & Restoring a Backup

### Atomic Guarantees & Pre-Restore Checks
Before deleting or modifying any live business row, `BackupRestoreRepository.restoreBackupFromJson` verifies:
1. Valid `HBFBAK1` JSON envelope and `AES-256-GCM` authentication tag (tampered ciphertext or wrong passphrase fails immediately before database writes).
2. `SHA-256` payload digest match and exact per-table `rowCounts` parity.
3. Compatible schema version (`1 <= schemaVersion <= current AppDatabase.schemaVersion`, currently `v6`).
4. Matching `businessId` (cross-business overwrites are rejected unless explicitly overridden programmatically with `allowDifferentBusiness: true`).
5. **Single SQLite Transaction with `PRAGMA foreign_keys = ON`:** If any row violates a foreign key or table constraint during insertion, SQLite rolls back the entire transaction atomically so live business records are preserved uncorrupted.

### UI Restore Procedure
1. Sign in to the target business as **Owner** (`backup.create_restore`).
2. Navigate to **Settings -> License**.
3. Click **Verify & Restore Backup** and select the `.hbfbak` file.
4. Enter the encryption passphrase (or leave blank if created in device-vault mode) and click **Verify & Restore Now**.
5. After completion, a `BACKUP_RESTORED` event is appended to `audit_logs` and all dashboards, inventory, historical COGS, P&L statements, customer dues, and supplier payables reflect the restored snapshot.

---

## 5. Recommended Backup Cadence for Retail Operations

- **Daily Shift Close:** Export a passphrase-protected `.hbfbak` copy to external USB/secondary media after closing the evening cash shift.
- **Before App Upgrades / Migrations:** Export a fresh passphrase backup prior to installing a newer APK, Windows installer, or iOS update so recovery is guaranteed even in power-loss scenarios during SQLite schema upgrade (`v1..v6`).
- **Periodic Restore Drill:** Quarterly test restoring the latest `.hbfbak` onto a clean test install to verify passphrase recall and archive readability.
