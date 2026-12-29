# HishabFlow — Product Requirements Document (`PRODUCT_REQUIREMENTS.md`)

**Status:** Milestone 1 Draft (Pre-Implementation Architectural Review)  
**Target Platforms:** Windows Desktop, Android (Phone & Tablet), iOS (iPhone & iPad)  
**Target Market:** Retail businesses in Bangladesh  
**Last Updated:** 2026-12-29  

---

## 1. Product Vision & Commercial Positioning

HishabFlow is a production-grade, commercial retail management and Point-of-Sale (POS) platform built for businesses in Bangladesh. It delivers complete operational capability on a single device with zero internet dependency, while supporting multi-device, multi-store operations backed by customer-controlled cloud infrastructure.

### 1.1 Core Commercial Principles
1. **Customer Data Ownership:** Customers own their business database and backups. HishabFlow is not a mandatory vendor-hosted SaaS platform. The software vendor has zero automatic access to customer records.
2. **Equal First-Class Platform Parity:** Windows, Android, and iOS run the exact same business domain logic, validation, RBAC rules, and data model. Mobile is not a companion viewer; Windows is not a stripped-down admin tool.
3. **Zero Silent Data Loss or Silent Overselling:** Financial and inventory transactions are append-only/ledger-backed, queued durably when offline, and never merged via last-write-wins (LWW) on stock quantities.
4. **Commercial Licensing Without Lock-In:** Software licensing/entitlement verification must function offline using cryptographically verifiable entitlements without blocking access to customer-owned data exports.

---

## 2. Supported Retail Verticals & Multi-Category Configuration

A business selects **one or more** retail categories during onboarding and may toggle category capabilities in settings:

| Vertical Category | Key Operational Capabilities Enabled |
|---|---|
| **Grocery & General Store** | Fractional weight/volume quantities (`kg`, `g`, `L`), loose bulk-to-pack conversion, fast non-barcoded quick-pick grid, customer due (*Baki*) ledger, expiry warnings |
| **Pharmacy** | Batch/lot tracking, mandatory expiry date capture & FEFO (First-Expired-First-Out) hints, strip/box/piece unit conversion, generic/salt search, prescription/doctor reference note |
| **Super Shop** | High-throughput scanner POS, multi-barcode aliases, multiple price tiers/promotions, multi-register concurrent checkout, shelf/aisle tags, cashier shift reconciliation |
| **Electronics Shop** | Unique IMEI / Serial Number tracking per unit sold, warranty duration & claim tracking, high-value discount approvals, supplier return/RMA tracking |
| **Clothing & Apparel** | Size/Color variant matrix, seasonal collections, exchange/return credit notes, barcode tag printing |
| **Other Retail** | Clean baseline catalog, custom UoMs, configurable tax/discount rules, general service/non-stock items |

---

## 3. Functional Requirements Catalogue

Every requirement below carries a unique ID (`REQ-*`) mapped directly to acceptance criteria in [ACCEPTANCE_CRITERIA.md](./ACCEPTANCE_CRITERIA.md) and test cases in [TEST_STRATEGY.md](./TEST_STRATEGY.md).

### 3.1 Business, Store & Ownership (`REQ-BUS`)
| ID | Requirement | Priority |
|---|---|---|
| `REQ-BUS-001` | A customer can create and own one or more independent Businesses, each completely isolated by `business_id` across stores, staff, catalog, inventory, parties, sales, purchases, expenses, and settings. | Must |
| `REQ-BUS-002` | A business can select multiple vertical categories simultaneously (e.g., Grocery + Pharmacy) and toggle vertical feature modules without recreating the business. | Must |
| `REQ-BUS-003` | Each business supports 1..N Stores/Branches (`stores`) and 1..N bound POS terminals/devices (`devices`) with unique device identities. | Must |
| `REQ-BUS-004` | Businesses can start in **Local-Only Mode** (no cloud account required) and later opt into **Cloud-Synced Multi-Device Mode** without migrating IDs or losing historical records. | Must |
| `REQ-BUS-005` | Business ownership transfer / primary owner designation is explicitly audited and restricted exclusively to the current Business Owner. | Must |

### 3.2 Catalog & Barcode Management (`REQ-CAT`)
| ID | Requirement | Priority |
|---|---|---|
| `REQ-CAT-001` | Authorized users can manage products, variants (size/color/pack), units of measure (UoM with base conversion factors), categories, brands, and tax profiles. | Must |
| `REQ-CAT-002` | Each product/variant supports **multiple barcode aliases** (`product_barcodes`), including manufacturer EAN-13/UPC-A/Code128, internal custom SKUs, and QR codes. | Must |
| `REQ-CAT-003` | Barcode scanning MUST resolve strictly against HishabFlow's local product database (never relying on external web scraping or assuming barcode payload contains a product name). Unmatched scans offer a permission-gated "Create/Link Barcode" prompt. | Must |
| `REQ-CAT-004` | Pharmacy-enabled businesses track `batch_number` and `expiry_date` per stock lot; Electronics-enabled businesses track unique `serial_number` / `imei` per unit. | Must |
| `REQ-CAT-005` | Product master data (cost price, base selling price, tax, barcodes, active status) cannot be modified by Cashiers. | Must |
| `REQ-CAT-006` | Catalog search supports instant lookup by barcode, SKU, product name, generic name (pharmacy), and brand offline across ≥ 50,000 SKUs with sub-100ms local indexed query latency. | Should |

### 3.3 Inventory & Multi-User Stock Consistency (`REQ-INV`)
| ID | Requirement | Priority |
|---|---|---|
| `REQ-INV-001` | All stock changes are recorded as **immutable append-only ledger entries** (`stock_movements`); `inventory_balances` is derived/verified against movement totals. | Must |
| `REQ-INV-002` | When online in multi-device mode, every sale/transfer/adjustment affecting tracked inventory executes inside an **atomic server database transaction** validating sufficient stock before commit (zero overselling). | Must |
| `REQ-INV-003` | Businesses in multi-device mode configure an explicit offline stock policy per store: **Strict Stock Mode** or **Allocated Offline Stock Mode**. | Must |
| `REQ-INV-004` | **Strict Stock Mode:** Offline devices cannot finalize stock-deducting sales that require authoritative shared stock confirmation (see Conflict `CONF-001` & Decision `UAD-002` for pending-lock vs hard-block behavior). | Must |
| `REQ-INV-005` | **Allocated Offline Stock Mode:** Online managers/owners allocate discrete stock quotas (`offline_stock_allocations`) to specific devices/registers. Offline sales deduct atomically from the device's local allocated quota only; exceeding quota is blocked unless manager-approved or reallocated online. | Must |
| `REQ-INV-006` | Inter-store stock transfers, manual stock adjustments (damage, theft, expiry write-off, count variance), and stocktakes require mandatory reason codes and authorized roles. | Must |
| `REQ-INV-007` | System surfaces low-stock alerts, near-expiry alerts (configurable threshold days), and negative/conflict stock states clearly without silently overwriting quantities. | Must |

### 3.4 Point of Sale & Invoicing (`REQ-POS`)
| ID | Requirement | Priority |
|---|---|---|
| `REQ-POS-001` | Separate, workflow-optimized POS UIs: **Touch POS** (mobile/tablet thumb-friendly grid, quick categories, swipe/sheet cart) and **Keyboard/Scanner POS** (Windows/desktop dense data grid, keyboard shortcuts `F1..F12`, continuous HID scanner capture without stealing focus unexpectedly). | Must |
| `REQ-POS-002` | Windows HID USB/Bluetooth barcode scanners work reliably with configurable prefix/suffix termination (`Enter`, `Tab`, or custom terminator) plus manual barcode entry fallback. | Must |
| `REQ-POS-003` | Mobile devices (Android & iOS) support built-in camera scanning for EAN-13, EAN-8, UPC-A, UPC-E, Code128, Code39, and QR codes. | Must |
| `REQ-POS-004` | POS supports item/cart discounts (bounded by role maximums), VAT/tax calculation, hold/park & resume cart, and split multi-tender payments (Cash, Card, Mobile Financial Services like bKash/Nagad/Rocket, and Customer Credit/Due). | Must |
| `REQ-POS-005` | Sales support returns, partial refunds, voids, and exchanges via compensating ledger records (never hard-deleting committed sales). | Must |
| `REQ-POS-006` | Every completed sale generates a structured invoice/receipt record supporting PDF export (A4 / 58mm / 80mm) and thermal/system printing. | Must |
| `REQ-POS-007` | Every sale displays and records its sync confirmation badge (`Local-Only`, `Pending Sync`, `Confirmed Cloud`, `Conflict / Needs Review`). Unconfirmed offline sales are NEVER labeled as confirmed cloud sales. | Must |
| `REQ-POS-008` | Cash drawer/shift lifecycle (opening float, cash-in/out, expected vs counted closing cash, variance report) is tracked per register/shift. | Must |

### 3.5 Customers, Suppliers, Purchases & Expenses (`REQ-CRM`)
| ID | Requirement | Priority |
|---|---|---|
| `REQ-CRM-001` | Customer directory tracks phone, address, credit limit, and immutable **Due (*Baki*) ledger** with partial/bulk payment collection and receipt generation. | Must |
| `REQ-CRM-002` | Supplier directory tracks purchases, Goods Received Notes (GRN), batch/expiry capture on intake, supplier due ledger, and supplier payments. | Must |
| `REQ-CRM-003` | Purchase cost prices are protected from Cashier visibility and editing. | Must |
| `REQ-CRM-004` | Expense management records categorized operational expenses (rent, utilities, salaries, transport, maintenance) linked to store and optional cash shift. | Must |

### 3.6 Reports & Audit (`REQ-RPT`)
| ID | Requirement | Priority |
|---|---|---|
| `REQ-RPT-001` | Generate offline-capable operational reports from local data: Daily Sales Summary, Item/Category Velocity, Stock Valuation, Low Stock & Expiry, Due Aging (Customer & Supplier), Expense Summary, Cash Shift Variance, and Gross/Net Profit. | Must |
| `REQ-RPT-002` | Business-wide profit, margin, and purchase cost columns are strictly hidden and API/query-gated away from Cashier roles. | Must |
| `REQ-RPT-003` | Immutable Audit Log records all security, pricing, stock adjustment, permission, void/refund, backup/restore, and conflict-resolution events with actor, device, timestamp, and before/after diff. | Must |
| `REQ-RPT-004` | Reports export cleanly to PDF and CSV without horizontal clipping or missing totals. | Must |

### 3.7 Synchronization & Resilience (`REQ-SYN`)
| ID | Requirement | Priority |
|---|---|---|
| `REQ-SYN-001` | Every committed local transaction writes atomically to domain tables AND `sync_outbox` inside the same SQLite transaction. | Must |
| `REQ-SYN-002` | Outbox entries use client-generated UUIDv7 transaction IDs and idempotency keys; network interruptions or retries never duplicate sales, payments, or stock deductions. | Must |
| `REQ-SYN-003` | Background & manual sync workers handle exponential backoff retries, ordered dependency flushing (catalog before sales), and delta pull checkpoints. | Must |
| `REQ-SYN-004` | Conflicting inventory or entity edits trigger explicit `sync_conflicts` records surfaced in a Conflict Resolution Center; stock conflicts NEVER silently overwrite via LWW. | Must |
| `REQ-SYN-005` | Persistent UI status indicator displays: connection mode (`Local-Only` / `Online` / `Offline`), last successful sync timestamp, pending outbox transaction count, and unresolved conflict count. | Must |
| `REQ-SYN-006` | Multi-device users can connect to a customer-controlled Supabase/PostgreSQL backend without vendor lock-in. | Must |

### 3.8 Backup & Restoration (`REQ-BKP`)
| ID | Requirement | Priority |
|---|---|---|
| `REQ-BKP-001` | Users can create verifiable, encrypted local snapshot backups (`.hbfbak`) containing the SQLite database snapshot, schema version, business metadata, and SHA-256 checksum manifest. | Must |
| `REQ-BKP-002` | Users can optionally connect Google Sign-In to upload/download `.hbfbak` snapshots to their **own Google Drive** (`appDataFolder` or dedicated `HishabFlow Backups` folder). | Must |
| `REQ-BKP-003` | UI and documentation explicitly clarify that Google Drive is a **backup/restore snapshot destination only**, not a live multi-device synchronization database. | Must |
| `REQ-BKP-004` | Restore validates signature/checksum, schema compatibility, and target business identity, creates a pre-restore safety backup first, and warns clearly if restoring an older snapshot over un-synced local transactions. | Must |

### 3.9 Security, RBAC & Licensing (`REQ-SEC`)
| ID | Requirement | Priority |
|---|---|---|
| `REQ-SEC-001` | Role-based access control supports `Business Owner`, `Admin`, `Manager`, `Cashier`, and `Custom` roles enforced in UI, domain use cases, local queries, and cloud RLS/RPCs. | Must |
| `REQ-SEC-002` | Strong multi-tenant isolation ensures zero cross-business leakage locally (scoped queries / per-business DB or strict `business_id` guards) and remotely (PostgreSQL Row-Level Security + membership checks). | Must |
| `REQ-SEC-003` | Secrets, refresh tokens, DB keys, and license tokens are stored exclusively via OS-backed secure storage (Windows Credential Manager, Android Keystore, iOS Keychain). | Must |
| `REQ-SEC-004` | Staff authentication works offline (hashed passwords + optional fast Cashier PIN with rate-limiting/lockout) and maps to cloud identities when sync is enabled. | Must |
| `REQ-SEC-005` | Commercial software licensing verifies signed offline entitlements locally without needing continuous vendor server contact and never deletes/locks out customer raw data export. | Must |
| `REQ-SEC-006` | No empty catch blocks, silent error suppression, or production exposure of debug/seed fixtures. | Must |

### 3.10 Cross-Platform & Responsive Design (`REQ-PLT`)
| ID | Requirement | Priority |
|---|---|---|
| `REQ-PLT-001` | Windows produces a genuine installable desktop package and distributable installer (MSI/MSIX or signed Inno Setup EXE). | Must |
| `REQ-PLT-002` | Android produces signed APK/AAB distributables supporting phones and tablets. | Must |
| `REQ-PLT-003` | iOS produces release-configured IPA/Xcode archive supporting iPhone and iPad. | Must |
| `REQ-PLT-004` | UI implements HishabFlow's restrained design system (`#1769D2` primary, `#FFFFFF` surface, `#F1F3F5` canvas, Lucide outline icons) across 5 viewport tiers with zero horizontal overflow. | Must |
| `REQ-PLT-005` | Adaptive navigation uses bottom navigation on phones, adaptive rail/drawer on tablets, and a collapsible sidebar on desktop. | Must |

---

## 4. Identified Conflicting Requirements & Resolutions

Analysis of the Master Project Instruction surfaced **8 structural requirement tensions** that must be governed explicitly so later phases do not create subtle bugs or security holes:

| Conflict ID | Conflicting Directives | Analysis & Architectural Resolution |
|---|---|---|
| `CONF-001` | **Unrestricted Offline Selling** (Sec 3) vs. **Zero Overselling in Multi-Device Strict Stock Mode** (Sec 4) | In *Local-Only Single-Device* mode, local SQLite is the sole authority so sales always commit offline. In *Cloud-Synced Multi-Device* mode under **Strict Stock Mode**, an offline terminal cannot verify stock held by concurrent terminals; therefore Strict Stock Mode **must** prevent finalizing stock-deducting sales offline (either blocking completion or holding as unconfirmed `pending_lock` — see `UAD-002`). Unrestricted offline checkout for tracked items is served by **Allocated Offline Stock Mode** (`REQ-INV-005`). |
| `CONF-002` | **Backend Flexibility ("Supabase or compatible customer-controlled backend")** (Sec 1, 9) vs. **Atomic Stock Validation & Strong RLS** (Sec 4, 5) | Generic client-side REST inserts cannot enforce atomic multi-row stock checks under concurrency. The cloud contract **must** require PostgreSQL transactional RPC endpoints (`rpc_commit_sale_atomic`, etc.) behind a `CloudBackendPort` abstraction, rather than direct client-side table mutations. |
| `CONF-003` | **Google Sign-In Integration** (Sec 9) vs. **Windows Desktop Equal Parity** (Sec 2) | Official `google_sign_in` does not support Windows desktop natively. Windows requires a separate Desktop OAuth 2.0 + PKCE loopback browser flow (`GoogleAuthPort` platform implementation) using a Google Cloud *Desktop* OAuth client ID. |
| `CONF-004` | **Commercial Software Licensing** (Sec 1) vs. **Zero Mandatory Vendor SaaS & Customer Data Ownership** (Sec 1, 3, 5) | Online-only DRM contradicts offline-first and customer ownership. Licensing must rely on **asymmetric offline-verifiable signed entitlement files/tokens** (Ed25519) verified locally, with offline grace and read/export access preserved even if a license expires. |
| `CONF-005` | **Shared Terminal Fast Cashier Switching** (Retail UX) vs. **Least-Privilege & Individual Audit Attribution** (Sec 5, 8) | Re-authenticating full cloud sessions or re-keying local DB encryption per customer queue hurts POS speed. Resolution: encrypted local SQLite opens with a device-bound business storage key while individual staff unlock sessions via PIN/password, cleanly attributing every sale/audit row to `staff_user_id`. |
| `CONF-006` | **Google Drive Optional Backup** (Sec 3, 9) vs. **Multi-Device Sync Integrity** (Sec 3, 4) | Restoring a Drive backup onto a second active synced device can regress checkpoints or resurrect duplicate outbox rows. Resolution: every backup embeds `device_id`, `business_id`, and `sync_epoch`; restoring to a cloud-linked business requires re-registering as a fresh device ID and reconciling against cloud state rather than replaying stale outbox items blindly. |
| `CONF-007` | **Starting Local-Only & Upgrading to Multi-Device Cloud Later** (Sec 3, 5) vs. **Conflict-Free Multi-Device Primary Keys** | Auto-increment integer IDs created offline on Device A and Device B collide immediately when cloud sync is enabled. Resolution: **All** local tables must use client-generated UUIDv7 primary keys from day 1, even in pure local-only mode. |
| `CONF-008` | **Minimal Dependencies** (Sec 9) vs. **Broad Cross-Platform Hardware Capabilities** (PDF, Thermal ESC/POS, Camera Barcode, Desktop OAuth, SQLite Encryption, Lucide Icons) (Sec 2, 6, 7, 9) | Rather than bloated framework wrappers (e.g., all-in-one sync ORMs), dependencies are strictly scoped to proven foundational packages behind thin internal interfaces (`CloudBackendPort`, `PrinterPort`, `ScannerPort`, `BackupStoragePort`), isolating platform differences and avoiding vendor lock-in. |

---

## 5. Out-of-Scope / Non-Goals for v1 (Unless Explicitly Added)

- E-commerce storefront / public customer ordering website.
- Mandatory vendor-hosted cloud database or vendor telemetry/analytics over customer business records.
- Hardware cash-drawer/scale drivers requiring proprietary undocumented Windows kernel drivers (standard ESC/POS cash drawer kick and standard HID/PDF printers are in scope).
- Multi-country payroll or double-entry general ledger accounting software beyond retail sales/purchases/expenses/parties/profit & tax reporting (unless specified via `UAD-005`).
