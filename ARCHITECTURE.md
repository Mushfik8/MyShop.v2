# HishabFlow — System Architecture (`ARCHITECTURE.md`)

**Status:** Milestone 1 Draft (Pre-Implementation Architectural Review)  
**Primary Stack:** Flutter, Dart, Riverpod, Drift (`sqlite3` / `sqlite3mc`), PostgreSQL / Supabase-compatible Backend  
**Last Updated:** 2026-12-29  

---

## 1. Architectural Philosophy & Boundaries

HishabFlow follows a **Clean Modular Monolith (Hexagonal / Ports-and-Adapters)** architecture inside a single Flutter repository (or multi-package Dart workspace under `packages/` + `lib/`), ensuring:

1. **Zero UI-to-Database Leakage:** Flutter widgets never write SQL or call Supabase REST endpoints directly. All mutations execute through domain **Use Cases** that enforce RBAC, vertical business rules, and atomic local persistence.
2. **Local Database as Primary Operational Store:** On Windows, Android, and iOS, every screen reads reactively from local SQLite (via Drift streams). Cloud sync and backup run through dedicated ports/workers in the background or on explicit trigger.
3. **100% Shared Core Logic:** Business validation, currency math (integer paisa), stock reservation math, conflict detection, and RBAC permission evaluation reside in pure Dart (`core_domain`) with zero Flutter UI dependencies so they run identically in pure Dart unit tests and on all 3 platforms.
4. **Explicit Ports for Infrastructure:** Cloud backend (`CloudBackendPort`), backup storage (`BackupStoragePort`), authentication (`CloudAuthPort`), barcode capture (`ScannerPort`), and printing (`PrinterPort`) are abstracted so customers are never locked into a single vendor service.

---

## 2. Layered System Architecture

```mermaid
flowchart TB
    subgraph Presentation["Presentation Layer (Flutter + Riverpod + Design System)"]
        APP["app_shell (Router, Guard, Sync Banner)"]
        POS["feature_pos (Touch POS / Keyboard-Scanner POS)"]
        CAT["feature_catalog_inventory"]
        CRM["feature_parties_finance"]
        RPT["feature_reports_audit"]
        SET["feature_settings_backup"]
        AUTH["feature_auth_onboarding"]
    end

    subgraph Domain["Pure Dart Domain Layer"]
        DOM["core_domain (Entities, Use Cases, RBAC Policy, Stock & Tax Calculators, Conflict Rules)"]
        SEC["core_security (Hashing, License Verifier, Audit Hash Chain, Key Derivation)"]
    end

    subgraph Data["Data & Sync Layer"]
        LOC["data_local (Drift SQLite/sqlite3mc, DAOs, Durable Outbox, Local Allocation Ledger)"]
        SYN["data_sync (Sync Engine, Outbox Dispatcher, Delta Puller, Conflict Detector)"]
        BKP["data_backup (Snapshot Packer, Checksum/Encryption, Restore Guard)"]
    end

    subgraph PlatformAdapters["Platform & External Adapters (Ports)"]
        HW["platform_hardware (Camera Barcode / HID Wedge / PDF & ESC-POS Printer)"]
        CLD["CloudBackendPort (Supabase RPC / Custom PostgreSQL API)"]
        DRV["BackupStoragePort (Local FS / Google Drive API via Desktop+Mobile OAuth)"]
        OST["OS Secure Storage (Win CredMgr / Android Keystore / iOS Keychain)"]
    end

    APP --> POS & CAT & CRM & RPT & SET & AUTH
    POS & CAT & CRM & RPT & SET & AUTH --> DOM
    POS & CAT & SET --> HW
    DOM --> SEC
    DOM --> LOC
    SYN --> DOM & LOC & CLD
    BKP --> LOC & SEC & DRV
    SEC --> OST
```

---

## 3. Module Inventory & Dependency Map

### 3.1 Canonical Module Definitions

| Module | Path Target (Planned) | Responsibility | Allowed Dependencies |
|---|---|---|---|
| `core_domain` | `packages/core_domain` (or `lib/core/domain`) | Pure Dart models, value objects (`MoneyPaisa`, `ScaledQty`), vertical capability flags, RBAC evaluator, atomic stock policy rules, conflict rules, port interfaces | Dart stdlib, `uuid`, `meta`, `collection` only (**NO Flutter/IO/Drift/HTTP**) |
| `core_security` | `lib/core/security` | Argon2id/PBKDF2 password/PIN hashing, Ed25519 offline license verifier, SHA-256 audit hash chaining, AES-GCM backup encryption, `SecureVaultPort` | `core_domain`, crypto primitives, `flutter_secure_storage` adapter |
| `design_system` | `lib/core/design_system` | Theme tokens, color palette, typography, spacing, Lucide outline icon mappings, adaptive navigation shell, standard table/card/status widgets | Flutter SDK, `lucide_icons_flutter` |
| `data_local` | `lib/data/local` | Drift schema, migrations, DAOs, SQLite3MC key setup, transactional outbox writer, offline allocation reservation store | `core_domain`, `core_security`, `drift`, `sqlite3` |
| `data_sync` | `lib/data/sync` | Connectivity listener, outbox batch pusher (idempotent), delta puller, conflict classifier, `CloudBackendPort` + Supabase/PostgreSQL adapter | `core_domain`, `data_local`, `core_security`, `supabase_flutter` / HTTP client |
| `data_backup` | `lib/data/backup` | `.hbfbak` encrypted snapshot creator/restorer, manifest validator, Google OAuth + Drive backup adapter | `core_domain`, `core_security`, `data_local`, `googleapis`, `google_sign_in` / Desktop OAuth |
| `platform_hardware` | `lib/platform/hardware` | Camera barcode (`mobile_scanner`), Windows HID keyboard-wedge recognizer, PDF invoice generator (`pdf`), thermal ESC/POS & system printing (`printing` / thermal driver) | `core_domain`, platform plugins |
| `feature_auth_onboarding` | `lib/features/auth` | Business wizard, vertical selector, store/device registration, license activation, staff login & fast cashier PIN switch | `core_domain`, `core_security`, `data_local`, `design_system` |
| `feature_catalog_inventory` | `lib/features/inventory` | Products, variants, multi-barcodes, batches/serials, stock ledger, transfers, adjustments, offline stock allocation console, purchases/GRN | `core_domain`, `data_local`, `data_sync`, `platform_hardware`, `design_system` |
| `feature_pos` | `lib/features/pos` | Dual POS modes (Touch & Keyboard/Scanner), cart/holds, split payment, strict/allocated offline checks, receipts, cash shifts | `core_domain`, `data_local`, `data_sync`, `platform_hardware`, `design_system` |
| `feature_parties_finance` | `lib/features/parties` | Customers (*Baki* ledger + collections), Suppliers (GRN/payable ledger), Expenses | `core_domain`, `data_local`, `design_system` |
| `feature_reports_audit` | `lib/features/reports` | Profit-gated reports, export PDF/CSV, immutable audit log viewer, sync conflict resolution center | `core_domain`, `data_local`, `data_sync`, `platform_hardware`, `design_system` |
| `feature_settings_backup` | `lib/features/settings` | Store/register config, custom role permission editor, cloud backend setup, backup/restore UI, hardware settings | `core_domain`, `core_security`, `data_local`, `data_sync`, `data_backup`, `platform_hardware`, `design_system` |
| `app_shell` | `lib/app` | Riverpod root container, adaptive router, RBAC route guards, global sync & license status bar, error boundary | All feature modules, `design_system`, `data_sync`, `core_security` |

### 3.2 Strict Dependency Rules (DAG — Acyclic Enforcement)

```mermaid
flowchart LR
    CORE[core_domain]
    SEC[core_security] --> CORE
    DS[design_system]
    DL[data_local] --> CORE
    DL --> SEC
    HW[platform_hardware] --> CORE
    SYN[data_sync] --> CORE
    SYN --> DL
    SYN --> SEC
    BKP[data_backup] --> CORE
    BKP --> DL
    BKP --> SEC
    F_AUTH[feature_auth_onboarding] --> CORE & SEC & DL & DS
    F_INV[feature_catalog_inventory] --> CORE & DL & SYN & HW & DS
    F_POS[feature_pos] --> CORE & DL & SYN & HW & DS
    F_FIN[feature_parties_finance] --> CORE & DL & DS
    F_RPT[feature_reports_audit] --> CORE & DL & SYN & HW & DS
    F_SET[feature_settings_backup] --> CORE & SEC & DL & SYN & BKP & HW & DS
    SHELL[app_shell] --> F_AUTH & F_POS & F_INV & F_FIN & F_RPT & F_SET & SYN & DS
```

**Forbidden Dependencies (Verified in Static Analysis / Custom Lint Checks):**
- `core_domain` MUST NOT import `package:flutter/*`, `package:drift/*`, `dart:io`, or any network/UI package.
- Feature modules MUST NOT import each other directly; cross-feature navigation or shared state flows through `app_shell` routes or `core_domain` contracts.
- Presentation widgets MUST NOT directly import `sqlite3`, `supabase_flutter`, or raw HTTP clients.

---

## 4. Core Architectural Flows

### 4.1 Business, Store & Device Ownership Topology
- **Business (`business_id`)**: Root tenant boundary. Owns categories, products, customers, suppliers, staff, roles, settings, and licensing entitlements.
- **Store (`store_id`)**: Physical or logical retail branch belonging to one Business. Holds independent `inventory_balances`, `stock_movements`, `sales`, `purchases`, `expenses`, and `offline_stock_policy` (`strict` | `allocated`).
- **Device / Register (`device_id`)**: Bound physical terminal (e.g., Counter-1 Windows PC, Manager iPad, Floor Android Phone) belonging to one Business and assigned to an active Store. Holds its own `offline_stock_allocations`, `device_seq` counter, and `sync_checkpoints`.

### 4.2 Local-First Commit + Outbox Write Pattern
Every mutating use case (e.g., `CompleteSaleUseCase`, `AdjustStockUseCase`, `ReceivePurchaseUseCase`):
1. Verifies caller `StaffSession` & `Permission` in `core_domain`.
2. Checks license capability (write allowed vs read-only grace expired).
3. Executes inside a **single SQLite `transaction` (`BEGIN IMMEDIATE`)**:
   - Validates invariants (e.g., strict online lock or local allocated quota remaining).
   - Writes domain rows (`sales`, `sale_items`, `sale_payments`, `stock_movements`, updates `inventory_balances` / `offline_stock_allocations`).
   - Appends immutable `audit_logs` record with hash chain.
   - If cloud sync is enabled (or always for future upgrade readiness — see `UAD`), inserts serialized command payload into `sync_outbox` with a fresh UUIDv7 `idempotency_key` and `status = pending`.
4. Only after SQLite `COMMIT` succeeds does the UI mark the sale complete (`sync_state = local_only` or `pending_sync`) and trigger receipt printing / background sync dispatch.

### 4.3 Online Atomic Validation vs Offline Allocation
- **Online Multi-Device Checkout (`strict` or `allocated` when online):**
  - Before finalizing a multi-device cloud-linked sale in `strict` mode (or unallocated store pool), the app invokes `CloudBackendPort.commitSaleAtomic(...)` (PostgreSQL `SERIALIZABLE` / `SELECT ... FOR UPDATE` row-level locking on `inventory_balances`).
  - If server confirms, local SQLite records `sales` with `sync_state = confirmed_cloud` and updates local cache atomically.
  - If server rejects due to insufficient stock, local SQLite records zero deduction and returns exact per-SKU shortfall to the cashier UI.
- **Offline Checkout (`allocated` mode):**
  - Deducts strictly from `offline_stock_allocations` assigned to `(store_id, device_id, variant_id, batch_id)`.
  - Writes `sales` with `sync_state = pending_sync` and marks receipt/UI badge **"Pending Cloud Confirmation"**.
  - On reconnect, `data_sync` pushes the outbox command referencing `allocation_epoch_id`; the server validates against the device's reserved bucket atomically and promotes the sale to `confirmed_cloud` (or flags a conflict if admin forcibly reclaimed/expired the allocation).

### 4.4 Software Licensing Architecture
- **Commercial Principle:** Customers pay for software licenses, NOT per-transaction vendor lock-in. Customer business data remains exportable regardless of subscription/license state.
- **Signed Offline Entitlement Token (`.hbflic` or activation code):**
  - Signed with vendor **Ed25519** private key; app embeds the Ed25519 public key.
  - Claims: `license_id`, `customer_name`, `business_id` (or `max_businesses`), `tier` (`single_device` | `multi_store` | `enterprise`), `max_stores`, `max_devices`, `issued_at`, `expires_at` (or perpetual + support end date), `offline_grace_days`.
  - **Verification:** Runs 100% offline. If expired beyond grace, POS/admin creation features enter restricted mode while **read, reporting, audit view, and backup/CSV/PDF export remain 100% accessible** so customers are never held hostage.

---

## 5. Unresolved Architectural Decisions Register (`UAD-001` .. `UAD-014`)

Per Section 11 of the Master Instruction, **no silent assumptions** are locked into code before review. The following architectural decisions require explicit stakeholder sign-off before Phase 2 implementation:

| ID | Topic | Options | Recommended Default | Impacted Docs / Modules |
|---|---|---|---|---|
| `UAD-001` | **Cloud Backend Provisioning Model** | **A:** Customer-provided Supabase / self-hosted PostgreSQL URL + Anon Key.<br>**B:** Optional vendor-hosted multi-tenant cloud alongside BYO backend.<br>**C:** Self-hosted Docker Compose PostgreSQL + PostgREST/RPC bundle only. | **Option A + C** (single PostgreSQL/Supabase migration script + optional BYO credentials, zero mandatory vendor SaaS). | `SYNC_PROTOCOL.md`, `SECURITY_MODEL.md`, `data_sync` |
| `UAD-002` | **Strict Stock Mode Offline Checkout Behavior** | **A:** Hard-block finalizing tracked-stock sales offline (allow service/non-stock items or parking as unconfirmed `held_cart`).<br>**B:** Allow "Provisional Offline Order" without receipt until online lock succeeds. | **Option A** (park cart offline; block finalized sale receipt for tracked SKUs so no false sale/receipt exists). | `PRODUCT_REQUIREMENTS.md`, `SYNC_PROTOCOL.md`, `feature_pos` |
| `UAD-003` | **Offline Allocation Reclaim & Lost Device Policy** | **A:** Only Owner/Admin online can force-reclaim an offline device's allocation (invalidating its `allocation_epoch_id`; any later late sync lands in `sync_conflicts`).<br>**B:** Auto-expire allocations after `N` hours offline. | **Option A** (explicit epoch invalidation + conflict flagging; never silently expire active shift stock). | `SYNC_PROTOCOL.md`, `DATABASE_SCHEMA.md`, `feature_catalog_inventory` |
| `UAD-004` | **Commercial Licensing Tiering & Renewal Model** | **A:** Perpetual license per major version + optional annual update/sync key.<br>**B:** Annual/monthly license file with 30-day offline grace.<br>**C:** No license enforcement gate in v1 codebase (external distribution only). | **Option A/B via Ed25519 signed token** with explicit `max_stores`/`max_devices` & perpetual read/export guarantee. | `SECURITY_MODEL.md`, `ARCHITECTURE.md`, `core_security` |
| `UAD-005` | **Bangladesh VAT / NBR (Mushak) Compliance Scope** | **A:** Configurable per-item VAT % (inclusive/exclusive) + BIN/Mushak number header on standard receipts.<br>**B:** Full NBR Mushak-6.3 / Mushak-6.10 tax invoice formatting + SD (Supplementary Duty). | **Option A** in v1 core, with extensible tax lines for Option B if pharmacy/super-shop tax mandates apply. | `DATABASE_SCHEMA.md`, `PRODUCT_REQUIREMENTS.md`, `feature_pos` |
| `UAD-006` | **Localization & Bangla Script Support in v1** | **A:** English + Bangla (`bn_BD`) UI + Bangla Unicode fonts in PDF invoices + Bangla rasterization for ESC/POS thermal printers from v1.<br>**B:** English UI in v1 with full `ARB` i18n scaffolding and Bangla in v1.1. | **Option A** for UI + PDF Unicode font embedding (`NotoSansBengali`); evaluate ESC/POS rasterization in Phase 4. | `RESPONSIVE_DESIGN_SYSTEM.md`, `PLATFORM_COMPATIBILITY.md` |
| `UAD-007` | **BDT Currency & Cash Rounding Policy** | **A:** Store all amounts in `paisa` (integer `1/100 BDT`); display rounded Taka or `.00` configurable per business, with optional "Cash Round to Nearest 1 BDT" adjustment line.<br>**B:** Whole Taka integer everywhere. | **Option A** (`paisa` integer storage + configurable cash rounding line for BDT). | `DATABASE_SCHEMA.md`, `core_domain` |
| `UAD-008` | **Vertical Schema Scope in v1** | **A:** Implement full schema for Pharmacy batch/expiry, Electronics IMEI/serial, and Clothing variants in Phase 2.<br>**B:** Core retail first, vertical modules phased sequentially in Roadmap. | **Option A** in schema (`DATABASE_SCHEMA.md`) so zero destructive migrations are needed later; UI rolled out cleanly by phase. | `DATABASE_SCHEMA.md`, `DEVELOPMENT_ROADMAP.md` |
| `UAD-009` | **Local SQLite Encryption Default** | **A:** Always encrypt local SQLite at rest via `sqlite3mc` (`PRAGMA key` from OS secure storage).<br>**B:** Optional DB encryption toggle + encrypted backups (avoids native build complexity if needed). | **Option A** (`sqlite3mc` via Dart build hooks) verified in Phase 1 spike on Windows/Android/iOS. | `SECURITY_MODEL.md`, `PLATFORM_COMPATIBILITY.md`, `data_local` |
| `UAD-010` | **v1 Printer Hardware Matrix** | **A:** System PDF print (`printing`) + 58mm/80mm ESC/POS over Network TCP & USB/BLE.<br>**B:** Add ZPL/TSPL dedicated barcode label printers in v1. | **Option A** for v1 receipts + A4 PDF barcode sticker sheets; dedicated ZPL/TSPL as Phase 5+ enhancement. | `PLATFORM_COMPATIBILITY.md`, `platform_hardware` |
| `UAD-011` | **Inventory Costing & COGS Method** | **A:** Moving Weighted Average Cost (WAC) per store+variant (or per batch when batch-tracked).<br>**B:** Strict FIFO queue valuation.<br>**C:** Last Purchase Cost (not GAAP-accurate for margin reports). | **Option A** (Moving Weighted Average Cost for general SKUs; exact lot cost for batch/serial tracked items). | `DATABASE_SCHEMA.md`, `PRODUCT_REQUIREMENTS.md`, `feature_reports_audit` |
| `UAD-012` | **Cloud Sync Transport & Realtime Strategy** | **A:** PostgreSQL RPCs over Supabase PostgREST + periodic/manual pull + optional Supabase Realtime wake-up notification (triggering delta pull).<br>**B:** Pure polling + manual sync only. | **Option A** (Realtime acts strictly as a *wakeup hint* to pull deltas; correctness never depends on WebSocket delivery). | `SYNC_PROTOCOL.md`, `data_sync` |
| `UAD-013` | **Backup Passphrase Loss & Key Recovery** | **A:** User-chosen backup password + mandatory printed/saved 24-word/hex recovery key.<br>**B:** Key derived from Owner account + warning that lost password cannot decrypt local backups. | **Option A** (explicit user password + downloadable recovery key confirmation). | `SECURITY_MODEL.md`, `data_backup` |
| `UAD-014` | **Minimum OS Versions & Packaging Targets** | **A:** Windows 10 21H2+ (64-bit, Inno Setup EXE + optional MSIX), Android API 24+ (Android 7.0+, or API 23+), iOS 15.0+.<br>**B:** Higher baseline (Windows 11, Android API 26, iOS 16). | **Option A** (Windows 10+, Android API 24+ — note `flutter_secure_storage` requires ≥ API 23 — and iOS 15.0+ / current Flutter baseline). | `PLATFORM_COMPATIBILITY.md` |
