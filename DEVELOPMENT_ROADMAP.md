# HishabFlow — Phased Development Roadmap (`DEVELOPMENT_ROADMAP.md`)

**Status:** Milestone 1 Draft (Pre-Implementation Architectural Review)  
**Rule:** Never generate uncontrolled bulk code. Every phase requires explicit pre-flight review and passes all 6 verification gates before starting the next phase.  
**Last Updated:** 2026-12-29  

---

## Phase Overview

```mermaid
flowchart LR
    P0["Phase 0: Env Setup & ADR Sign-Off"] --> P1["Phase 1: Core Skeleton & Native Spike"]
    P1 --> P2["Phase 2: Tenancy, Auth, RBAC & Licensing"]
    P2 --> P3["Phase 3: Catalog, Multi-Barcode, Inventory & Purchases"]
    P3 --> P4["Phase 4: Dual POS, Printing, Parties & Expenses"]
    P4 --> P5["Phase 5: Cloud PostgreSQL Sync, Atomic Stock & Conflicts"]
    P5 --> P6["Phase 6: Reports, Audit Viewer & Backup/Drive Restore"]
    P6 --> P7["Phase 7: Hardening, 50k Perf & Platform Installers"]
```

---

## Phase 0 — Environment Remediation & Architectural Sign-Off *(Current Gate)*
- **Prerequisites:**
  - Stakeholder review and resolution of `UAD-001` through `UAD-014` in [ARCHITECTURE.md](./ARCHITECTURE.md).
  - Install missing local toolchains documented in [PLATFORM_COMPATIBILITY.md](./PLATFORM_COMPATIBILITY.md):
    1. Stable Flutter & Dart SDK on `PATH`.
    2. Visual Studio Build Tools / Visual Studio with **Desktop development with C++** + **C++ ATL**.
    3. Docker Desktop + PostgreSQL / Supabase CLI (for local cloud concurrency/RLS verification).
    4. Inno Setup 6 (`iscc`) / `msix` tooling for Windows installer packaging.
    5. Verify Android Studio JBR (OpenJDK 25) vs Gradle/AGP compatibility or configure JDK 17/21 alongside it.
    6. Provision macOS runner / CI access for iOS builds.
- **Exit Gate:** `flutter doctor -v` clean for Windows and Android targets; all 14 `UAD-*` decisions approved.

---

## Phase 1 — Project Scaffold, Design System & Native Platform Spike
- **Modules:** `core_domain`, `design_system`, `data_local` (initial skeleton), `app_shell`
- **Deliverables:**
  1. Initialize Flutter project + strict `analysis_options.yaml` (linting against empty `catch` blocks and forbidden imports).
  2. Resolve and pin compatible pub.dev packages (`drift`, `sqlite3`, `flutter_riverpod`, `flutter_secure_storage`, `lucide_icons_flutter`, `pdf`, `printing`, `mobile_scanner`, etc.).
  3. **Native Spike Verification:** Confirm `drift` + `sqlite3` (`sqlite3mc` if `UAD-009` = Option A) and `flutter_secure_storage` compile and run cleanly on Windows Desktop and Android Emulator (`Medium_Phone_API_37.0`) + iOS CI check.
  4. Implement `design_system` tokens (`#1769D2`, typography, tabular numbers, Lucide icons) and adaptive `HishabScaffold` (BottomNav / NavRail / Collapsible Sidebar).
- **Exit Gate:** Format, analyze, unit tests, and 5-viewport adaptive shell widget tests pass with zero overflow.

---

## Phase 2 — Tenancy, Business Setup, Staff Auth, RBAC & Licensing
- **Modules:** `core_security`, `data_local` (tenancy/RBAC tables), `feature_auth_onboarding`
- **Deliverables:**
  1. Business creation wizard (multi-category selection, stores, device registration, Local-Only start).
  2. Staff authentication (Argon2id/PBKDF2 local login + fast Cashier PIN switcher + lockout).
  3. Complete `ROLE_PERMISSION_MATRIX.md` enforcement in domain Use Cases, DAOs, and UI guards, plus custom role editor and Supervisor PIN Override dialog.
  4. Tamper-evident hash-chained `audit_logs` writer & verifier.
  5. Ed25519 offline license entitlement verifier + read/export preservation tests.
- **Exit Gate:** Unit + Drift tests pass for every role restriction (`TC-SEC-001`, `TC-SEC-003`..`005`, `TC-BUS-001`..`003`, `TC-BUS-005`).

---

## Phase 3 — Catalog, Multi-Barcode, Inventory Ledger, Suppliers & Purchases
- **Modules:** `data_local` (catalog/inventory/parties), `platform_hardware` (scanner abstraction), `feature_catalog_inventory`, `feature_parties_finance` (Suppliers)
- **Deliverables:**
  1. Products, variants, UoMs, multi-barcode aliases (`product_barcodes`), FTS5 indexed search.
  2. Vertical extensions: Pharmacy batches/expiry (FEFO ordering) & Electronics IMEI/serial intake; Clothing size/color attributes.
  3. Immutable `stock_movements` + `inventory_balances` (WAC costing), stock adjustments with reason codes, inter-store stock transfers.
  4. Suppliers, Purchase intake/GRN, and Supplier payable ledger.
  5. Local-only **Strict** vs **Allocated Offline Stock** reservation structures prepared.
- **Exit Gate:** Ledger invariants (`SUM(stock_movements) == on_hand_qty_scaled`), Cashier cost-hiding verification (`TC-CAT-005`, `TC-CRM-003`), and 50k SKU query latency benchmark (`TC-CAT-006`).

---

## Phase 4 — Dual POS Experience, Invoicing, Thermal Printing, Customers & Expenses
- **Modules:** `platform_hardware` (PDF + ESC/POS), `feature_pos`, `feature_parties_finance` (Customers & Expenses)
- **Deliverables:**
  1. **Touch POS** (phones & tablets) and **Keyboard/HID Scanner POS** (Windows desktop with `F1..F12` shortcuts and Enter/Tab suffix capture).
  2. Camera barcode/QR scan integration (`mobile_scanner`) on Android/iOS + strict local DB lookup + permission-gated unknown barcode linking.
  3. Cart hold/resume, bounded discounts, VAT calculation, multi-tender payments (Cash, Card, bKash/Nagad/Rocket, Customer *Baki* Due).
  4. Sale returns, voids, and exchanges via compensating ledger entries + Manager PIN override.
  5. Cash shifts (open/close/variance), Customer *Baki* due collection, and Expenses.
  6. Invoice PDF generator (A4, 80mm, 58mm) + system printing & ESC/POS thermal driver (`PrinterPort`).
- **Exit Gate:** Full local end-to-end POS checkout, return, shift close, and responsive 5-screen tests pass (`TC-POS-001`..`008`, `TC-PLT-004`..`005`).

---

## Phase 5 — Multi-Device Cloud Sync, Atomic Stock RPCs & Conflict Center
- **Modules:** `data_sync`, PostgreSQL / Supabase migrations + RLS + RPCs
- **Deliverables:**
  1. PostgreSQL DDL, strict `FORCE ROW LEVEL SECURITY` tenant policies, `cloud_business_members`, and transactional RPCs (`rpc_commit_sale_atomic`, `rpc_allocate_offline_stock`, `rpc_reclaim_offline_stock`, `rpc_sync_pull_delta`).
  2. Durable `sync_outbox` topological dispatcher, exponential backoff, idempotent replay, and delta pull checkpoints.
  3. **Strict Stock Mode** vs **Allocated Offline Stock Mode** multi-device enforcement + Force Reclaim epoch invalidation.
  4. Local-Only -> Cloud-Synced zero-loss upgrade wizard (`TC-BUS-004`).
  5. Global Sync Status Pill & Conflict Resolution Center UI (`TC-SYN-004`..`005`).
- **Exit Gate:** Parallel multi-client oversell race tests, RLS cross-tenant penetration tests, and offline-allocation epoch mismatch conflict tests pass (`TC-INV-002`..`005`, `TC-SYN-001`..`006`, `TC-SEC-002`).

---

## Phase 6 — Reports, Audit Viewer, Local Backup & Google Drive Restore
- **Modules:** `data_backup`, `feature_reports_audit`, `feature_settings_backup`
- **Deliverables:**
  1. Operational & financial reports (Sales, Tax, Stock Valuation, Expiry, Due Aging, Expenses, Profit/COGS strictly RBAC-gated) + PDF/CSV export.
  2. Audit Log viewer & hash-chain integrity checker.
  3. Encrypted `.hbfbak` snapshot builder (`VACUUM INTO` + SHA-256 + AES-256-GCM + Recovery Key) and Restore verification wizard (pre-restore safety copy + cloud epoch guard).
  4. Optional Google Sign-In + Google Drive backup upload/download (`GoogleAuthPort` mobile + Desktop PKCE loopback) clearly labeled *"Snapshot Backup Only — Not Live Sync"*.
- **Exit Gate:** Backup/restore roundtrips across devices, corrupt archive rejection, Cashier profit denial, and Drive labeling checks (`TC-BKP-001`..`004`, `TC-RPT-001`..`004`).

---

## Phase 7 — Release Hardening, Installer Packaging & Cross-Platform QA
- **Deliverables:**
  1. Full regression across Windows, Android (phone + tablet), and iOS/iPadOS (via macOS CI).
  2. Windows Inno Setup `.exe` / `.msix` signed installer tested on clean Windows VM.
  3. Signed Android `.aab` & `.apk` tested on physical/emulated phone & tablet (including `allowBackup=false` key persistence check).
  4. iOS release archive / TestFlight build verification.
  5. Operator documentation: deployment guide for BYO Supabase/PostgreSQL, backup/restore manual, and hardware setup guide.
- **Exit Gate:** 100% of `AC-*` items in [ACCEPTANCE_CRITERIA.md](./ACCEPTANCE_CRITERIA.md) verified passing after final commit.
