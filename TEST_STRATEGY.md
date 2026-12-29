# HishabFlow — Quality Assurance & Test Strategy (`TEST_STRATEGY.md`)

**Status:** Milestone 1 Draft (Pre-Implementation Architectural Review)  
**Cross-References:** [PRODUCT_REQUIREMENTS.md](./PRODUCT_REQUIREMENTS.md), [ACCEPTANCE_CRITERIA.md](./ACCEPTANCE_CRITERIA.md)  
**Last Updated:** 2026-12-29  

---

## 1. Quality Philosophy & Release Gates

No phase is declared complete until **all six verification gates** pass after the final edit:
1. `dart format --output=none --set-exit-if-changed .` (zero unformatted files).
2. `flutter analyze` (zero errors, zero warnings; strict lint rules forbidding empty `catch` blocks and prohibited module imports).
3. **Pure Dart & Domain Unit Tests** (`core_domain`, `core_security`) — 100% pass, ≥ 90% branch coverage on financial, tax, stock allocation, RBAC, and conflict logic.
4. **Local Database & Sync Engine Tests** (real SQLite via `drift` native tests + deterministic mock/local PostgreSQL harness) — verifying migrations, atomicity, outbox durability, and idempotency.
5. **Cloud Concurrency & RLS Integration Tests** (against real PostgreSQL/Supabase instance) — testing simultaneous checkouts, oversell prevention, and cross-tenant isolation.
6. **Responsive Widget & Platform Integration Tests** across all 5 screen sizes (`320x568`, `412x915`, `800x1280`, `1024x768`, `1920x1080`) with zero `RenderFlex` overflow exceptions.

---

## 2. Test Layers & Environments

| Layer | Scope | Execution Environment | Key Failure Modes Tested |
|---|---|---|---|
| **L1: Domain Unit** | Money math (`paisa`), scaled qty, RBAC matrix, license Ed25519 verification, conflict rules | Pure `dart test` (Windows & CI) | Rounding drift, Cashier privilege escalation, expired/forged license tokens |
| **L2: SQLite / Drift DAO** | `BEGIN IMMEDIATE` outbox atomicity, `sqlite3mc` encryption key reject/accept, schema migrations, FTS5 50k SKU query speed | `flutter test` w/ native `sqlite3` | Corrupted partial commits, wrong DB key failing cleanly, migration data loss |
| **L3: PostgreSQL Concurrency & RLS** | `rpc_commit_sale_atomic`, parallel checkout race conditions, `offline_stock_allocations` epoch lock, RLS tenant isolation | Local Docker PostgreSQL / Supabase test project | Two devices selling last 1 unit simultaneously; Tenant A reading Tenant B; Cashier reading `cost_price_paisa` |
| **L4: Widget & Responsive Golden/Layout** | Touch POS vs Keyboard/Scanner POS, HID scanner timing buffer, adaptive nav bar/rail/sidebar, zero overflow | `flutter test` across 5 viewport `MediaQuery` profiles | `RenderFlex overflow`, clipped tables on `320dp`, scanner capturing keys while modal open |
| **L5: End-to-End Integration** | Full checkout -> PDF/ESC-POS byte output -> offline queue -> reconnect sync -> `.hbfbak` backup & restore | Windows desktop runner + Android Emulator (`Medium_Phone_API_37.0`) + macOS/iOS CI | Real crash recovery mid-sync, Drive backup upload/restore roundtrip |

### Demo & Fixture Isolation Policy
- Test fixtures and retail demo catalogs live strictly under `test/` or explicit `dev_tools/` seed utilities gated by compile-time / explicit debug-only flags. Production builds contain **zero** pre-seeded fake sales, fake customers, or hardcoded backdoor credentials.

---

## 3. Traceable Requirement-to-Test Matrix

**Rule:** No `REQ-*` ID may be marked complete without executing and passing its mapped Test Cases (`TC-*`) and linked Acceptance Criteria (`AC-*`).

| Requirement ID | Domain Summary | Test Case ID(s) | Test Layer(s) | Target Platforms | Acceptance ID |
|---|---|---|---|---|---|
| `REQ-BUS-001` | Multi-business tenant isolation locally & remotely | `TC-BUS-001`, `TC-SEC-002` | L2, L3 | Win, And, iOS | `AC-BUS-001` |
| `REQ-BUS-002` | Multi-category selection & dynamic vertical toggles | `TC-BUS-002` | L1, L4 | Win, And, iOS | `AC-BUS-002` |
| `REQ-BUS-003` | Multi-store & multi-device binding | `TC-BUS-003` | L2, L3 | Win, And, iOS | `AC-BUS-003` |
| `REQ-BUS-004` | Local-Only -> Cloud-Synced zero-loss upgrade | `TC-BUS-004` | L2, L3, L5 | Win, And, iOS | `AC-BUS-004` |
| `REQ-BUS-005` | Owner-only ownership transfer w/ audit | `TC-BUS-005` | L1, L3 | Win, And, iOS | `AC-BUS-005` |
| `REQ-CAT-001` | Products, variants, UoM conversion, tax profiles | `TC-CAT-001` | L1, L2 | Win, And, iOS | `AC-CAT-001` |
| `REQ-CAT-002` | Multiple barcode aliases per product variant | `TC-CAT-002` | L2, L4 | Win, And, iOS | `AC-CAT-002` |
| `REQ-CAT-003` | Strict local DB barcode resolution & unknown prompt | `TC-CAT-003` | L2, L4 | Win, And, iOS | `AC-CAT-003` |
| `REQ-CAT-004` | Pharmacy batch/expiry & Electronics IMEI/serial | `TC-CAT-004` | L1, L2, L3 | Win, And, iOS | `AC-CAT-004` |
| `REQ-CAT-005` | Cashier blocked from modifying product master | `TC-CAT-005` | L1, L3, L4 | Win, And, iOS | `AC-CAT-005` |
| `REQ-CAT-006` | <100ms search across 50,000 SKUs offline | `TC-CAT-006` | L2 (Perf) | Win, And, iOS | `AC-CAT-006` |
| `REQ-INV-001` | Append-only `stock_movements` matches `inventory_balances` | `TC-INV-001` | L2, L3 | Win, And, iOS | `AC-INV-001` |
| `REQ-INV-002` | Concurrent online sales prevent overselling atomically | `TC-INV-002` | L3 (Race) | Cloud/All | `AC-INV-002` |
| `REQ-INV-003` | Configurable `strict` vs `allocated` offline policy | `TC-INV-003` | L1, L2, L3 | Win, And, iOS | `AC-INV-003` |
| `REQ-INV-004` | Strict Stock Mode blocks/parks offline tracked sale | `TC-INV-004` | L1, L4, L5 | Win, And, iOS | `AC-INV-004` |
| `REQ-INV-005` | Allocated Offline Mode deducts device quota; blocks excess | `TC-INV-005` | L2, L3, L5 | Win, And, iOS | `AC-INV-005` |
| `REQ-INV-006` | Stock transfers & reason-coded adjustments | `TC-INV-006` | L2, L3 | Win, And, iOS | `AC-INV-006` |
| `REQ-INV-007` | Low-stock, expiry & conflict alerts surfaced cleanly | `TC-INV-007` | L2, L4 | Win, And, iOS | `AC-INV-007` |
| `REQ-POS-001` | Separate Touch POS vs Keyboard/Scanner POS | `TC-POS-001` | L4, L5 | Win, And, iOS | `AC-POS-001` |
| `REQ-POS-002` | Windows HID barcode Enter/Tab suffix + manual entry | `TC-POS-002` | L4, L5 | Windows | `AC-POS-002` |
| `REQ-POS-003` | Mobile camera barcode & QR scan | `TC-POS-003` | L5 | And, iOS | `AC-POS-003` |
| `REQ-POS-004` | Bounded discounts, VAT, hold/resume, split tender + MFS/Due | `TC-POS-004` | L1, L2, L4 | Win, And, iOS | `AC-POS-004` |
| `REQ-POS-005` | Compensating returns, voids & exchanges (no hard delete) | `TC-POS-005` | L1, L2, L3 | Win, And, iOS | `AC-POS-005` |
| `REQ-POS-006` | Invoice PDF (A4/58/80mm) & thermal print output | `TC-POS-006` | L2, L5 | Win, And, iOS | `AC-POS-006` |
| `REQ-POS-007` | Honest sync state badge (`Pending` vs `Confirmed`) | `TC-POS-007` | L3, L4 | Win, And, iOS | `AC-POS-007` |
| `REQ-POS-008` | Cash shift open/close & drawer variance | `TC-POS-008` | L1, L2, L4 | Win, And, iOS | `AC-POS-008` |
| `REQ-CRM-001` | Customer *Baki* due ledger & collections | `TC-CRM-001` | L1, L2, L3 | Win, And, iOS | `AC-CRM-001` |
| `REQ-CRM-002` | Suppliers, Purchases/GRN, batch intake & payable ledger | `TC-CRM-002` | L1, L2, L3 | Win, And, iOS | `AC-CRM-002` |
| `REQ-CRM-003` | Purchase costs hidden & blocked from Cashiers | `TC-CRM-003` | L1, L3, L4 | Win, And, iOS | `AC-CRM-003` |
| `REQ-CRM-004` | Categorized expenses & shift cash link | `TC-CRM-004` | L2, L4 | Win, And, iOS | `AC-CRM-004` |
| `REQ-RPT-001` | Offline Sales, Stock, Aging, Expense & Profit reports | `TC-RPT-001` | L1, L2 | Win, And, iOS | `AC-RPT-001` |
| `REQ-RPT-002` | Profit/Margin/COGS denied to Cashier in UI, DAO & RPC | `TC-RPT-002` | L1, L2, L3, L4 | Win, And, iOS | `AC-RPT-002` |
| `REQ-RPT-003` | Hash-chained immutable `audit_logs` integrity check | `TC-RPT-003` | L1, L2 | Win, And, iOS | `AC-RPT-003` |
| `REQ-RPT-004` | PDF & CSV report exports clean without truncation | `TC-RPT-004` | L2, L5 | Win, And, iOS | `AC-RPT-004` |
| `REQ-SYN-001` | Atomic domain + `sync_outbox` SQLite commit | `TC-SYN-001` | L2 | Win, And, iOS | `AC-SYN-001` |
| `REQ-SYN-002` | Idempotent replay on timeout/retry (zero duplicate sales) | `TC-SYN-002` | L3, L5 | Win, And, iOS | `AC-SYN-002` |
| `REQ-SYN-003` | Ordered batch push, backoff & delta pull checkpoints | `TC-SYN-003` | L2, L3 | Win, And, iOS | `AC-SYN-003` |
| `REQ-SYN-004` | Explicit `sync_conflicts` generation (no LWW stock merge) | `TC-SYN-004` | L3, L4, L5 | Win, And, iOS | `AC-SYN-004` |
| `REQ-SYN-005` | Sync pill shows mode, pending count, last sync, conflicts | `TC-SYN-005` | L4 | Win, And, iOS | `AC-SYN-005` |
| `REQ-SYN-006` | Connect to customer-controlled Supabase/PostgreSQL | `TC-SYN-006` | L3, L5 | Win, And, iOS | `AC-SYN-006` |
| `REQ-BKP-001` | Encrypted local `.hbfbak` snapshot w/ SHA-256 verification | `TC-BKP-001` | L2, L5 | Win, And, iOS | `AC-BKP-001` |
| `REQ-BKP-002` | Optional Google Drive upload/download backup | `TC-BKP-002` | L5 | Win, And, iOS | `AC-BKP-002` |
| `REQ-BKP-003` | Clear UI warning: Drive is backup only, not live sync | `TC-BKP-003` | L4 | Win, And, iOS | `AC-BKP-003` |
| `REQ-BKP-004` | Restore guard: checksum, schema check, pre-restore safety copy | `TC-BKP-004` | L2, L5 | Win, And, iOS | `AC-BKP-004` |
| `REQ-SEC-001` | RBAC enforced across UI, UseCases, DAOs & Cloud RPCs | `TC-SEC-001` | L1, L2, L3, L4 | Win, And, iOS | `AC-SEC-001` |
| `REQ-SEC-002` | PostgreSQL RLS blocks cross-tenant queries | `TC-SEC-002` | L3 | Cloud | `AC-SEC-002` |
| `REQ-SEC-003` | Keys/tokens stored strictly in OS secure vault + encrypted DB | `TC-SEC-003` | L2, L5 | Win, And, iOS | `AC-SEC-003` |
| `REQ-SEC-004` | Offline password/PIN hashing & brute-force lockout | `TC-SEC-004` | L1, L2 | Win, And, iOS | `AC-SEC-004` |
| `REQ-SEC-005` | Offline Ed25519 license check preserves read/export on expiry | `TC-SEC-005` | L1, L4 | Win, And, iOS | `AC-SEC-005` |
| `REQ-SEC-006` | Static analysis passes with zero empty catches/prod seeds | `TC-SEC-006` | CI Lint | All | `AC-SEC-006` |
| `REQ-PLT-001` | Installable Windows desktop build + distributable installer | `TC-PLT-001` | L5 / Release | Windows | `AC-PLT-001` |
| `REQ-PLT-002` | Distributable signed Android APK/AAB (phone + tablet) | `TC-PLT-002` | L5 / Release | Android | `AC-PLT-002` |
| `REQ-PLT-003` | Release-configured iOS/iPadOS IPA / Xcode archive | `TC-PLT-003` | L5 / Release | iOS | `AC-PLT-003` |
| `REQ-PLT-004` | Exact palette + zero overflow across all 5 screen sizes | `TC-PLT-004` | L4 | Win, And, iOS | `AC-PLT-004` |
| `REQ-PLT-005` | Adaptive BottomNav / NavRail / Collapsible Sidebar | `TC-PLT-005` | L4 | Win, And, iOS | `AC-PLT-005` |
