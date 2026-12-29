# HishabFlow — Acceptance Criteria & Verification Gate (`ACCEPTANCE_CRITERIA.md`)

**Status:** Milestone 1 Draft (Pre-Implementation Architectural Review)  
**Rule:** Every requirement in [PRODUCT_REQUIREMENTS.md](./PRODUCT_REQUIREMENTS.md) has a corresponding `AC-*` definition below and mapped test cases in [TEST_STRATEGY.md](./TEST_STRATEGY.md). **No requirement may be marked complete until its acceptance test passes on target platforms after the final edit.**  
**Last Updated:** 2026-12-29  

---

## 1. Business, Store & Ownership (`AC-BUS`)

- **`AC-BUS-001` (`REQ-BUS-001`):** Given Business A and Business B exist on the same device and/or cloud backend, when querying products, sales, customers, or reports under Business A's session (locally or via cloud token), zero records belonging to Business B are returned or modifiable.
- **`AC-BUS-002` (`REQ-BUS-002`):** Given a user creates a business selecting both `Grocery` and `Pharmacy`, both fractional quantities (`kg`) and batch/expiry tracking fields are immediately configurable without recreating the business; toggling `Electronics` adds IMEI/serial support cleanly.
- **`AC-BUS-003` (`REQ-BUS-003`):** A single business supports creating ≥ 2 Stores and binding distinct Windows/Android/iOS `devices` to specific stores with independent store stock balances.
- **`AC-BUS-004` (`REQ-BUS-004`):** A business operated offline in `Local-Only` mode for ≥ 50 sales, purchases, and customer payments connects to a fresh customer PostgreSQL/Supabase backend; all historical records upload cleanly preserving UUIDv7 IDs, invoice totals, and stock balances without duplicates.
- **`AC-BUS-005` (`REQ-BUS-005`):** Only an authenticated `Business Owner` can execute ownership transfer; Admin/Manager/Cashier attempts fail with `PermissionDeniedException`, and successful transfer writes a hash-chained `audit_logs` record.

---

## 2. Catalog & Barcodes (`AC-CAT`)

- **`AC-CAT-001` (`REQ-CAT-001`):** Creating a product with multiple variants (`Box` = `10 Strips`, `Strip` = `10 pcs`) and tax rules accurately converts outward sales into base-unit `stock_movements`.
- **`AC-CAT-002` (`REQ-CAT-002`):** Assigning 3 barcode aliases (EAN-13, Code128, QR) to one variant causes scanning any of the 3 to add the exact same variant to the POS cart; duplicate barcode assignment within the same business is rejected.
- **`AC-CAT-003` (`REQ-CAT-003`):** Scanning an unknown barcode offline queries strictly local `product_barcodes`, makes zero external internet lookups, shows "Product not found", and offers quick-create/link ONLY if the user holds `catalog.quick_barcode_link`.
- **`AC-CAT-004` (`REQ-CAT-004`):** Pharmacy batches enforce `batch_number` + `expiry_date` and prioritize nearest expiry (FEFO hint); Electronics serials prevent selling an already-`sold` IMEI/serial twice.
- **`AC-CAT-005` (`REQ-CAT-005`):** Attempting to edit product name, selling price, cost price, or tax as a `Cashier` is blocked in UI, Domain UseCase, and Cloud RPC.
- **`AC-CAT-006` (`REQ-CAT-006`):** Local search across 50,000 seeded SKUs by barcode or partial name completes in `< 100ms` (median) on Windows and mid-tier Android test devices.

---

## 3. Inventory & Multi-User Stock Consistency (`AC-INV`)

- **`AC-INV-001` (`REQ-INV-001`):** Across 100 mixed purchases, sales, returns, transfers, and adjustments, `SUM(stock_movements.qty_delta_scaled)` strictly equals `inventory_balances.on_hand_qty_scaled` for every `(store_id, variant_id, batch_id)`.
- **`AC-INV-002` (`REQ-INV-002`):** Given 1 unit remaining on cloud stock, two concurrent online checkout calls (`Device A` and `Device B`) execute against PostgreSQL simultaneously; **exactly one succeeds** and the second receives a structured `STOCK_SHORTFALL` rejection with zero negative stock.
- **`AC-INV-003` (`REQ-INV-003`):** Store settings persist and replicate `offline_stock_mode` (`strict` vs `allocated`), and POS displays the active policy clearly.
- **`AC-INV-004` (`REQ-INV-004`):** In `Strict Stock Mode` while network is disconnected, finalizing a sale containing a tracked-stock item is blocked (with park/hold cart option per `UAD-002`), whereas non-stock service items follow policy cleanly.
- **`AC-INV-005` (`REQ-INV-005`):** In `Allocated Offline Stock Mode`, a device granted `10` units offline completes sales totaling `10` units (`sync_state = pending_sync`), is blocked from selling the 11th unit offline, and cannot have its allocated `10` units oversold by an online device (`available_online_pool` excludes them).
- **`AC-INV-006` (`REQ-INV-006`):** Inter-store transfers decrement source stock only on dispatch/receive transition as designed and prevent Cashier execution; stock adjustments require reason code + authorized role.
- **`AC-INV-007` (`REQ-INV-007`):** Items below `low_stock_threshold_scaled` or within expiry threshold appear accurately in Inventory Alerts and Dashboard warnings.

---

## 4. POS, Hardware & Invoicing (`AC-POS`)

- **`AC-POS-001` (`REQ-POS-001`):** Phone/Tablet breakpoints render Touch POS (thumb-zone cart bar/sheet + tile grid + numpad); Desktop renders Keyboard/Scanner POS (line-item grid + `F1..F12` shortcuts) operable end-to-end without mouse clicks.
- **`AC-POS-002` (`REQ-POS-002`):** On Windows, simulated/real HID rapid keystrokes ending with configured `Enter` or `Tab` suffix add matching SKUs to cart accurately, and manual barcode entry yields identical lookup results.
- **`AC-POS-003` (`REQ-POS-003`):** On Android and iOS, camera scanner decodes EAN-13, Code128, and QR codes and adds matched items once without duplicate rapid-fire double scans unless configured.
- **`AC-POS-004` (`REQ-POS-004`):** Checkout accurately computes inclusive/exclusive VAT, enforces Cashier `max_discount_bps`, holds/resumes carts, and records split payments (e.g., Cash + bKash + Customer Due) whose sum reconciles to invoice total.
- **`AC-POS-005` (`REQ-POS-005`):** Voiding or returning a sale creates a compensating `sale_returns` + `stock_movements` entry and preserves the original `sales` record untouched; Cashier attempt without Manager PIN override fails.
- **`AC-POS-006` (`REQ-POS-006`):** Generating invoice PDFs (A4, 80mm, 58mm) and ESC/POS thermal commands completes offline with accurate totals, store header, line items, and payment breakdown.
- **`AC-POS-007` (`REQ-POS-007`):** Offline allocated sales display `Pending Cloud Sync` on screen and printed receipts; only server-acknowledged sales display `Confirmed Cloud`.
- **`AC-POS-008` (`REQ-POS-008`):** Opening a shift, selling cash/non-cash, recording drawer pay-in/out, and closing shift computes exact `expected_cash_paisa` and `variance_paisa`.

---

## 5. Parties, Purchases & Expenses (`AC-CRM`)

- **`AC-CRM-001` (`REQ-CRM-001`):** Credit sales increase customer *Baki* balance; partial due collections reduce balance monotonically via `customer_ledger_entries` and respect credit limit warnings/locks.
- **`AC-CRM-002` (`REQ-CRM-002`):** Receiving a Purchase/GRN increases `inventory_balances`, updates Moving Weighted Average Cost (`avg_cost_paisa`), creates batches/serials, and posts supplier payable ledger entries.
- **`AC-CRM-003` (`REQ-CRM-003`):** Under a `Cashier` session, purchase bills, supplier payable ledgers, and item `cost_price_paisa` / `avg_cost_paisa` return zero sensitive fields in UI, DAOs, and exports.
- **`AC-CRM-004` (`REQ-CRM-004`):** Recording an expense deducts from cash shift expected cash ONLY when `paid_from_cash_drawer = true` and flows accurately into expense/net-profit reports.

---

## 6. Reports & Audit (`AC-RPT`)

- **`AC-RPT-001` (`REQ-RPT-001`):** All core operational and profit reports render offline from local SQLite and match algebraic sums of underlying `sales`, `sale_returns`, `cogs_total_paisa`, and `expenses`.
- **`AC-RPT-002` (`REQ-RPT-002`):** `Cashier` attempting to navigate to or invoke Profit/Margin/Valuation reports receives access denied and sees zero profit metrics anywhere in UI or PDF/CSV exports.
- **`AC-RPT-003` (`REQ-RPT-003`):** Tampering with 1 row in `audit_logs` directly in SQLite causes the Audit Hash-Chain Verifier to detect and report the exact broken sequence index.
- **`AC-RPT-004` (`REQ-RPT-004`):** PDF and CSV exports produce valid, well-formed files on Windows, Android, and iOS with zero column truncation.

---

## 7. Synchronization & Resilience (`AC-SYN`)

- **`AC-SYN-001` (`REQ-SYN-001`):** Simulating a crash/error mid-transaction never leaves a `sales` row without its matching `sync_outbox` & `stock_movements` rows (and vice versa).
- **`AC-SYN-002` (`REQ-SYN-002`):** Re-sending the exact same `COMMIT_SALE` outbox payload 3 times (simulating network timeouts after server commit) produces exactly **1** sale row, **1** stock deduction, and **3** idempotent acks.
- **`AC-SYN-003` (`REQ-SYN-003`):** Offline creation of a new Product + Purchase + Sale flushes in dependency order (`Tier 1 -> Tier 2 -> Tier 3`), survives temporary offline drops with backoff, and updates `sync_checkpoints`.
- **`AC-SYN-004` (`REQ-SYN-004`):** Force-reclaiming a device's offline allocation while offline and then syncing its offline sale creates an explicit `sync_conflicts` record (`ALLOCATION_EPOCH_MISMATCH`), alerts the Manager, and never silently deletes or LWW-merges stock.
- **`AC-SYN-005` (`REQ-SYN-005`):** Global Sync Pill accurately reflects live state transitions (`Local-Only` -> `Offline: N Pending` -> `Syncing` -> `Synced <timestamp>` -> `M Conflicts`).
- **`AC-SYN-006` (`REQ-SYN-006`):** Freshly provisioned customer Supabase/PostgreSQL database running supplied SQL migrations works end-to-end with zero vendor-hosted services.

---

## 8. Backup & Restoration (`AC-BKP`)

- **`AC-BKP-001` (`REQ-BKP-001`):** Exporting a `.hbfbak` file produces an encrypted archive unreadable without password/recovery key and contains verified SHA-256 manifest.
- **`AC-BKP-002` (`REQ-BKP-002`):** Connecting Google Sign-In on both Windows (loopback OAuth) and Android/iOS uploads and retrieves `.hbfbak` snapshots cleanly from the customer's own Google Drive.
- **`AC-BKP-003` (`REQ-BKP-003`):** Backup settings screen visibly states Google Drive is a snapshot backup destination and NOT multi-device live synchronization.
- **`AC-BKP-004` (`REQ-BKP-004`):** Restoring a tampered/corrupted `.hbfbak` fails cleanly without touching the live database; restoring a valid backup creates a pre-restore safety snapshot first and warns when un-synced outbox items or cloud epoch mismatches exist.

---

## 9. Security, RBAC & Licensing (`AC-SEC`)

- **`AC-SEC-001` (`REQ-SEC-001`):** Every restricted permission in `ROLE_PERMISSION_MATRIX.md` is rejected across UI, UseCase, DAO, and Cloud RPC layers for unauthorized roles.
- **`AC-SEC-002` (`REQ-SEC-002`):** Authenticated JWT from Tenant A attempting direct PostgREST `SELECT`/`INSERT`/`UPDATE` or RPC calls targeting Tenant B's `business_id` receives 0 rows / authorization error under PostgreSQL RLS.
- **`AC-SEC-003` (`REQ-SEC-003`):** Raw database files inspected on disk with standard `sqlite3` CLI cannot be opened without the `sqlite3mc` key stored in OS secure vault (`UAD-009`), and zero plaintext secrets appear in logs or preferences.
- **`AC-SEC-004` (`REQ-SEC-004`):** 5 consecutive wrong Cashier PIN entries lock PIN switching and require full password or Manager override; audit log records all failures.
- **`AC-SEC-005` (`REQ-SEC-005`):** Tampered Ed25519 license tokens fail verification; expired licenses past grace restrict licensed creation limits while keeping full data viewing, reporting, and `.hbfbak`/CSV/PDF exports functional offline.
- **`AC-SEC-006` (`REQ-SEC-006`):** `dart format --output=none --set-exit-if-changed .` and `flutter analyze` pass with zero errors/warnings, zero empty `catch` blocks, and zero production fixture leaks.

---

## 10. Cross-Platform & Responsive (`AC-PLT`)

- **`AC-PLT-001` (`REQ-PLT-001`):** Windows build compiles cleanly and packaged installer installs/launches/uninstalls cleanly on a fresh Windows 10/11 machine.
- **`AC-PLT-002` (`REQ-PLT-002`):** Signed Android release APK/AAB installs and completes core POS, camera scan, and backup flows on both phone and tablet emulators/devices.
- **`AC-PLT-003` (`REQ-PLT-003`):** iOS release build configuration succeeds via Xcode/macOS CI with valid `Info.plist` permissions and iPhone/iPad adaptive layouts.
- **`AC-PLT-004` (`REQ-PLT-004`):** Automated layout suite executes across `320x568`, `412x915`, `800x1280`, `1024x768`, and `1920x1080` across all main screens with zero `RenderFlex overflow` exceptions and verified color palette adherence.
- **`AC-PLT-005` (`REQ-PLT-005`):** Navigation adapts automatically from BottomNav (`<600dp`) -> `NavigationRail` (`600–1023dp`) -> Collapsible Sidebar (`>=1024dp`).

---

## 11. Milestone 1 Planning Sign-Off Checklist

- [x] All 13 Milestone 1 architecture & planning documents produced
- [x] Development environment inspected read-only and toolchain gaps recorded
- [x] 8 conflicting requirements identified and resolved (`CONF-001`..`CONF-008`)
- [x] 14 unresolved architectural decisions documented (`UAD-001`..`UAD-014`)
- [x] Traceable requirement-to-test matrix completed (`55` `REQ-*` -> `TC-*` -> `AC-*`)
- [ ] **Stakeholder Architectural Review & `UAD-001`..`UAD-014` Sign-Off** *(Waiting before Phase 0/1 implementation)*
