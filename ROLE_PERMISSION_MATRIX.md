# HishabFlow — Role & Permission Matrix (`ROLE_PERMISSION_MATRIX.md`)

**Status:** Milestone 1 Draft (Pre-Implementation Architectural Review)  
**Cross-References:** [SECURITY_MODEL.md](./SECURITY_MODEL.md), [PRODUCT_REQUIREMENTS.md](./PRODUCT_REQUIREMENTS.md)  
**Last Updated:** 2026-12-29  

---

## 1. Enforcement Architecture

Permissions are **capability-based (`permission_key`)**, NEVER hardcoded solely as UI visibility checks:
1. **UI Layer:** Hides/disables unauthorized navigation items, columns (e.g., Cost/Margin), and buttons.
2. **Domain Use-Case Layer:** Every Use Case asserts `session.hasPermission(key)` before reading sensitive projections or opening a write transaction; throws `PermissionDeniedException` (logged to `audit_logs` on sensitive violations).
3. **Data / Cloud RPC Layer:** Local DAO projections omit cost/profit columns for restricted queries, and PostgreSQL RPCs validate caller role capabilities server-side.

### Built-in System Roles (`is_system = true`)
- **Business Owner (`owner`):** Unconditional full authority across business ownership, licensing, staff/roles, financials, backups, and cloud settings. Cannot be deleted or stripped of `owner.*` rights.
- **Admin (`admin`):** Full operational & configuration authority across all stores, staff (except modifying `owner` account or transferring business ownership), catalog, inventory, reports, and backups.
- **Manager (`manager`):** Store-level operational authority (catalog updates, stock adjustments/transfers, offline allocations, purchases, supplier payments, shift reconciliation, store reports, conflict resolution, void/return approval).
- **Cashier (`cashier`):** Strictly scoped POS counter operations.
- **Custom Roles (`custom`):** Cloned from any base template (`manager` or `cashier` recommended) with toggleable permission keys; **hard guardrail:** custom roles cannot grant `business.ownership.transfer` and UI clearly highlights high-risk financial/inventory permissions.

---

## 2. Granular Permission Matrix

Legend: **Y** = Allowed by default | **C** = Allowed with constraints (documented in notes) | **—** = Strictly Denied

| Permission Key | Capability Description | Owner | Admin | Manager | Cashier |
|---|---|---|---|---|---|
| **Business, Stores & Licensing** | | | | | |
| `business.ownership.transfer` | Transfer Business Owner role / delete business | Y | — | — | — |
| `business.settings.manage` | Edit business profile, categories, VAT/BIN, currency rules | Y | Y | — | — |
| `store.manage` | Create/edit/archive stores & registers/devices | Y | Y | — | — |
| `license.manage` | Activate/inspect software license entitlements | Y | Y | — | — |
| **Staff & Roles** | | | | | |
| `staff.view` | View staff directory & store assignments | Y | Y | C (assigned store) | — |
| `staff.manage` | Create/deactivate staff, reset passwords/PINs | Y | Y (except Owner) | — | — |
| `role.manage` | Create/edit custom roles & permissions | Y | Y | — | — |
| **Catalog & Pricing** | | | | | |
| `catalog.view_sell` | Search/view products, variants, barcodes, selling prices | Y | Y | Y | Y |
| `catalog.view_cost` | View purchase cost price, moving avg cost, profit margins | Y | Y | Y | **—** |
| `catalog.manage` | Create/edit/delete products, variants, barcodes, selling prices | Y | Y | Y | **—** |
| `catalog.quick_barcode_link` | Link unknown scanned barcode during POS | Y | Y | Y | **—** |
| **Inventory & Offline Stock** | | | | | |
| `inventory.view_stock` | View current on-hand stock & expiry alerts | Y | Y | Y | C (sellable stock only) |
| `inventory.adjust` | Create stock adjustments (damage, expired, count variance) | Y | Y | Y | **—** |
| `inventory.transfer` | Dispatch/receive inter-store stock transfers | Y | Y | Y | **—** |
| `inventory.offline_allocate` | Grant or force-reclaim device offline stock quotas | Y | Y | Y | **—** |
| **POS & Sales** | | | | | |
| `pos.sale.create` | Scan, cart, checkout, issue receipt/invoice | Y | Y | Y | Y |
| `pos.sale.hold_resume` | Park/hold and resume carts | Y | Y | Y | Y |
| `pos.discount.apply` | Apply manual line/cart discount | Y | Y | C (up to role cap) | C (0% or capped `max_discount_bps`) |
| `pos.price.override` | Override item selling price at checkout | Y | Y | Y | **—** |
| `pos.sale.return_void` | Process sale return, refund, or void | Y | Y | Y | **—** (requires Manager PIN override) |
| `pos.shift.manage` | Open/close own cash shift & count drawer | Y | Y | Y | Y (own shift; variance hidden or flagged) |
| `pos.shift.view_all` | Inspect all cashiers' shifts & cash variances | Y | Y | Y | — |
| **Customers, Suppliers & Expenses** | | | | | |
| `customer.view_create` | Search/add customer & apply credit sale | Y | Y | Y | C (within credit limit) |
| `customer.due_collect` | Record customer *Baki* due payment | Y | Y | Y | Y |
| `customer.ledger_adjust` | Manual write-off / adjust customer balance | Y | Y | Y | — |
| `supplier.manage` | Create/edit suppliers & record supplier payments | Y | Y | Y | **—** |
| `purchase.view_create` | View purchase bills/GRNs, unit costs & create intake | Y | Y | Y | **—** |
| `expense.create` | Record operational expense | Y | Y | Y | C (shift petty-cash only if enabled; default **—**) |
| `expense.manage` | View all store/business expenses & delete/reverse | Y | Y | Y | **—** |
| **Reports, Audit, Sync & Backup** | | | | | |
| `report.shift_own` | View own current shift sales summary (no cost/profit) | Y | Y | Y | Y |
| `report.sales_operational` | View store sales/tax/category summaries (no cost/profit) | Y | Y | Y | **—** |
| `report.profit_margin` | View business-wide profit, COGS, margin & valuation | Y | Y | C (store-only if granted) | **—** |
| `audit.view` | Inspect tamper-evident `audit_logs` | Y | Y | C (own store) | **—** |
| `sync.configure` | Connect/change cloud backend URL & device binding | Y | Y | — | — |
| `sync.resolve_conflict` | Resolve `sync_conflicts` records | Y | Y | Y | **—** |
| `backup.create_restore` | Export/import `.hbfbak` local & Google Drive backups | Y | Y (create; restore Owner-only recommended) | — | — |

---

## 3. Non-Negotiable Cashier Security Guardrails (`REQ-SEC-001`, `REQ-RPT-002`)

Explicit verification rules derived from Section 8 of the Master Instruction — Cashiers MUST NEVER be able to:
1. Modify product master data (`catalog.manage` denied).
2. View or modify purchase bills or purchase/average cost prices (`catalog.view_cost`, `purchase.view_create` denied).
3. Adjust stock without Manager/Admin/Owner authorization (`inventory.adjust`, `inventory.offline_allocate` denied).
4. View business-wide profit, COGS, gross margin, or inventory cost valuation (`report.profit_margin` denied across UI, Drift queries, exports, and cloud RPCs).
5. Manage staff accounts, custom roles, or permissions (`staff.manage`, `role.manage` denied).
6. Access cloud sync endpoints, backup/restore, or sensitive business settings (`business.settings.manage`, `sync.configure`, `backup.create_restore` denied).

### Manager Override Protocol (At the POS Counter)
When a Cashier needs a restricted action mid-checkout (e.g., voiding a mistaken bill, issuing a return, or exceeding `max_discount_bps`):
- POS prompts an **inline Supervisor PIN / Password Approval** modal.
- Only the specific single action executes; the Cashier's session is **NOT** permanently elevated.
- `audit_logs` records both `cashier_user_id` (terminal session) and `approved_by_user_id` (supervisor) plus mandatory reason.
