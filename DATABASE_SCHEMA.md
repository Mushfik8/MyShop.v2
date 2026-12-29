# HishabFlow — Database Schema Specification (`DATABASE_SCHEMA.md`)

**Status:** Milestone 1 Draft (Pre-Implementation Architectural Review)  
**Local Engine:** SQLite 3 via Drift (`package:drift` + `package:sqlite3` / `sqlite3mc`)  
**Cloud Engine:** PostgreSQL 15+ (Supabase or customer-controlled PostgreSQL)  
**Last Updated:** 2026-12-29  

---

## 1. Global Schema Conventions & Invariants

1. **Primary Keys (`TEXT` in SQLite, `UUID` in PostgreSQL):**
   - Every table uses **client-generated UUIDv7** (`id`) from day 1, even in pure Local-Only Mode (`CONF-007`). This guarantees conflict-free future enrollment into Multi-Device Cloud Sync with zero key rewriting.
2. **Multi-Tenant Scoping (`business_id`):**
   - Every tenant-owned table includes `business_id` (`NOT NULL`). All local DAO queries MUST filter explicitly by `business_id`, and all cloud tables MUST enforce PostgreSQL Row-Level Security (RLS) on `business_id`.
3. **Precision-Safe Numeric Types (Zero Floats for Money or Quantities):**
   - **Currency:** Stored as `INTEGER` (SQLite) / `BIGINT` (PostgreSQL) in **paisa** (`1 BDT = 100 paisa`, suffix `*_paisa`).
   - **Quantities:** Stored as `INTEGER` / `BIGINT` in **scaled ten-thousandths** (`1.0000 unit = 10000`, suffix `*_qty_scaled`), supporting `0.0001` precision (e.g., `0.250 kg`, `2.500 L`, `1` piece) without IEEE-754 floating-point drift.
   - **Percentages / Tax Rates:** Stored in basis points (`*_bps`, where `15.00% = 1500`).
4. **Timestamps & Ordering:**
   - Stored as UTC ISO-8601 `TEXT` (or epoch millis `INTEGER` in SQLite / `TIMESTAMPTZ` in PostgreSQL). Recommendation: **UTC epoch milliseconds (`INTEGER`/`BIGINT`)** locally for fast indexed sorting + `TIMESTAMPTZ` in PostgreSQL mapped via UTC epoch millis/ISO, avoiding timezone formatting bugs.
   - Cloud tables maintain a server-assigned monotonic `server_seq` (`BIGINT GENERATED ALWAYS AS IDENTITY` or sequence per business) for gapless cursor-based delta pulls.
5. **Immutability of Financial & Inventory Ledgers:**
   - Rows in `stock_movements`, `sales`, `sale_items`, `sale_payments`, `sale_returns`, `customer_ledger_entries`, `supplier_ledger_entries`, `expenses`, and `audit_logs` are **never updated in place or hard-deleted** once committed. Corrections occur strictly through compensating entries (`sale_returns`, `stock_adjustments`, reversing ledger entries).
6. **Soft Deletes (`deleted_at`):**
   - Mutable master tables (`products`, `product_variants`, `product_barcodes`, `customers`, `suppliers`, `stores`, `roles`) use `deleted_at` nullable timestamps so offline deletions propagate cleanly across devices.
7. **SQLite Pragmas (Required at Connection Open):**
   - `PRAGMA foreign_keys = ON;`
   - `PRAGMA journal_mode = WAL;`
   - `PRAGMA synchronous = NORMAL;` (or `FULL` during critical financial commits / backup checkpoints)
   - `PRAGMA busy_timeout = 5000;`
   - `PRAGMA key = '<device_db_key>';` (when `sqlite3mc` encryption is active per `UAD-009`).

---

## 2. Table Definitions

### 2.1 Tenancy, Ownership, Stores & Licensing

#### `businesses`
| Column | SQLite Type | PostgreSQL Type | Constraints & Notes |
|---|---|---|---|
| `id` | `TEXT PK` | `UUID PK` | Client-generated UUIDv7 |
| `name` | `TEXT NOT NULL` | `TEXT NOT NULL` | Registered shop/company name |
| `legal_name` | `TEXT` | `TEXT` | Optional legal/Mushak name |
| `categories_json` | `TEXT NOT NULL` | `JSONB NOT NULL` | Multi-select verticals: `["grocery","pharmacy",...]` |
| `currency_code` | `TEXT NOT NULL DEFAULT 'BDT'` | `TEXT NOT NULL DEFAULT 'BDT'` | Default `BDT` |
| `bin_vat_number` | `TEXT` | `TEXT` | Optional Bangladesh BIN/VAT registration |
| `owner_user_id` | `TEXT NOT NULL` | `UUID NOT NULL` | Authoritative Business Owner FK -> `staff_users.id` |
| `deployment_mode` | `TEXT NOT NULL` | `TEXT NOT NULL` | `local_only` \| `cloud_synced` |
| `cloud_provider_type` | `TEXT` | `TEXT` | `supabase` \| `custom_postgres` \| `null` |
| `cloud_endpoint_url` | `TEXT` | `TEXT` | Stored locally only for client connection |
| `created_at` | `INTEGER NOT NULL` | `BIGINT NOT NULL` | UTC epoch ms |
| `updated_at` | `INTEGER NOT NULL` | `BIGINT NOT NULL` | UTC epoch ms |

#### `stores`
| Column | Type (SQLite / PG) | Constraints & Notes |
|---|---|---|
| `id` | `TEXT / UUID PK` | Store/branch UUIDv7 |
| `business_id` | `TEXT / UUID NOT NULL FK` | -> `businesses.id` |
| `name` | `TEXT NOT NULL` | Branch display name |
| `code` | `TEXT NOT NULL` | Short branch code (`DHK-01`); `UNIQUE(business_id, code)` |
| `address` | `TEXT` | Street/market address |
| `phone` | `TEXT` | Branch contact phone |
| `offline_stock_mode` | `TEXT NOT NULL DEFAULT 'strict'` | `strict` \| `allocated` (`REQ-INV-003`) |
| `is_default` | `INTEGER / BOOLEAN NOT NULL DEFAULT 0` | Default store flag |
| `is_active` | `INTEGER / BOOLEAN NOT NULL DEFAULT 1` | Soft disable branch |
| `created_at`, `updated_at`, `deleted_at` | `INTEGER / BIGINT` | Audit timestamps |

#### `devices` (Terminals / Registers)
| Column | Type (SQLite / PG) | Constraints & Notes |
|---|---|---|
| `id` | `TEXT / UUID PK` | Hardware/installation bound UUIDv7 |
| `business_id` | `TEXT / UUID NOT NULL FK` | -> `businesses.id` |
| `store_id` | `TEXT / UUID NOT NULL FK` | Active assigned `stores.id` |
| `device_name` | `TEXT NOT NULL` | e.g., `"Counter-1 Windows"` |
| `platform` | `TEXT NOT NULL` | `windows` \| `android` \| `ios` |
| `device_fingerprint_hash` | `TEXT NOT NULL` | SHA-256 of platform install ID |
| `last_seen_at` | `INTEGER / BIGINT` | Last heartbeat |
| `is_revoked` | `INTEGER / BOOLEAN NOT NULL DEFAULT 0` | Revoked devices blocked from sync |
| `created_at`, `updated_at` | `INTEGER / BIGINT` | Audit timestamps |

#### `business_settings`
Key-value / structured settings scoped by `(business_id, store_id NULLABLE, setting_key)` with `value_json`, `updated_at`, `updated_by`. Covers receipt headers/footers, cash rounding toggle, scanner Enter/Tab suffix config, low-stock threshold defaults, expiry alert window days.

#### `license_entitlements` (Local + Optional Verification Record)
| Column | Type | Notes |
|---|---|---|
| `id` | `TEXT PK` | License UUID |
| `business_id` | `TEXT NOT NULL FK` | Bound business (or `*` for unbound local key before setup) |
| `tier` | `TEXT NOT NULL` | `trial` \| `single_device` \| `multi_store` \| `enterprise` |
| `max_stores` | `INTEGER NOT NULL` | Enforced cap |
| `max_devices` | `INTEGER NOT NULL` | Enforced cap |
| `issued_at` | `INTEGER NOT NULL` | UTC epoch ms |
| `expires_at` | `INTEGER` | Nullable for perpetual base license |
| `grace_until` | `INTEGER` | Post-expiry grace window |
| `signed_payload` | `TEXT NOT NULL` | Canonical JSON payload |
| `signature_ed25519` | `TEXT NOT NULL` | Verified locally via embedded Ed25519 public key |
| `verified_at` | `INTEGER NOT NULL` | Last local verification timestamp |

---

### 2.2 Identity, RBAC & Audit

#### `roles` & `role_permissions`
- `roles`: `id`, `business_id`, `code` (`owner`, `admin`, `manager`, `cashier`, or custom slug), `name`, `is_system` (`1` for built-in 4 roles; prevents deletion), `max_discount_bps` (`INTEGER`, optional cashier cap), `created_at`, `updated_at`, `deleted_at`.
- `role_permissions`: `id`, `business_id`, `role_id` (FK -> `roles.id`), `permission_key` (`TEXT`, e.g., `pos.sale.create`, `inventory.adjust`), `UNIQUE(role_id, permission_key)`.

#### `staff_users` & `staff_store_assignments`
- `staff_users`: `id`, `business_id`, `full_name`, `username`, `phone`, `email`, `cloud_auth_uid` (nullable external auth UUID), `password_hash` (Argon2id/PBKDF2 local hash), `pin_hash` (nullable fast POS switch PIN hash), `pin_failed_attempts`, `pin_locked_until`, `role_id` (FK -> `roles.id`), `is_active`, `created_at`, `updated_at`, `deleted_at`.
  - Unique constraints: `UNIQUE(business_id, username)` where `deleted_at IS NULL`.
- `staff_store_assignments`: `id`, `business_id`, `staff_user_id`, `store_id`, `can_access_all_stores` flag or explicit store links; `UNIQUE(staff_user_id, store_id)`.

#### `cloud_business_members` *(Cloud PostgreSQL Only)*
Maps Supabase/PostgreSQL authenticated user `auth_uid` -> `(business_id, staff_user_id, role_code, is_active)` used strictly inside PostgreSQL RLS policies and RPC authorization checks.

#### `audit_logs` *(Append-Only)*
| Column | Type | Notes |
|---|---|---|
| `id` | `TEXT / UUID PK` | UUIDv7 |
| `business_id` | `TEXT / UUID NOT NULL` | Tenant ID |
| `store_id` | `TEXT / UUID` | Store context if applicable |
| `device_id` | `TEXT / UUID NOT NULL` | Originating terminal |
| `actor_user_id` | `TEXT / UUID NOT NULL` | Staff user performing action |
| `action_code` | `TEXT NOT NULL` | e.g., `SALE_VOIDED`, `STOCK_ADJUSTED`, `ROLE_CHANGED`, `CONFLICT_RESOLVED`, `BACKUP_RESTORED` |
| `entity_type` | `TEXT NOT NULL` | Table/aggregate name |
| `entity_id` | `TEXT NOT NULL` | Target record UUID |
| `before_json` | `TEXT / JSONB` | Previous redacted state (never stores raw passwords/tokens) |
| `after_json` | `TEXT / JSONB` | New redacted state |
| `reason` | `TEXT` | Mandatory for voids, discounts above threshold, stock adjustments |
| `prev_hash` | `TEXT NOT NULL` | Hash of previous audit row on this device (tamper detection) |
| `entry_hash` | `TEXT NOT NULL` | SHA-256 of canonical row + `prev_hash` |
| `created_at` | `INTEGER / BIGINT NOT NULL` | UTC epoch ms |

---

### 2.3 Catalog, Variants, Barcodes, Batches & Serials

#### `categories`, `brands`, `units`
- `categories`: `id`, `business_id`, `parent_id` (self-FK), `name`, `sort_order`, `created_at`, `updated_at`, `deleted_at`.
- `brands`: `id`, `business_id`, `name`, `created_at`, `updated_at`, `deleted_at`.
- `units`: `id`, `business_id`, `name` (`Piece`, `Kg`, `Gram`, `Litre`, `Strip`, `Box`), `symbol` (`pcs`, `kg`, `strip`), `is_fractional` (`0|1`), `base_unit_id` (nullable FK), `conversion_factor_scaled` (`INTEGER`, e.g., `1 Box = 10 Strips = 100 pcs`).

#### `products`
| Column | Type | Notes |
|---|---|---|
| `id` | `TEXT / UUID PK` | UUIDv7 |
| `business_id` | `TEXT / UUID NOT NULL` | Tenant ID |
| `category_id` | `TEXT / UUID FK` | -> `categories.id` |
| `brand_id` | `TEXT / UUID FK` | -> `brands.id` |
| `base_unit_id` | `TEXT / UUID NOT NULL FK` | -> `units.id` |
| `name` | `TEXT NOT NULL` | Product display name |
| `generic_name` | `TEXT` | Pharmacy generic/chemical name |
| `vertical_type` | `TEXT NOT NULL` | `general` \| `pharmacy` \| `electronics` \| `clothing` \| `grocery` |
| `track_inventory` | `INTEGER / BOOLEAN NOT NULL DEFAULT 1` | `0` for non-stock services |
| `track_batch_expiry` | `INTEGER / BOOLEAN NOT NULL DEFAULT 0` | Enabled for Pharmacy/perishables |
| `track_serial_imei` | `INTEGER / BOOLEAN NOT NULL DEFAULT 0` | Enabled for Electronics |
| `tax_rate_bps` | `INTEGER NOT NULL DEFAULT 0` | e.g., `500` = `5.00%` |
| `is_tax_inclusive` | `INTEGER / BOOLEAN NOT NULL DEFAULT 1` | Inclusive vs exclusive tax |
| `low_stock_threshold_scaled` | `INTEGER / BIGINT NOT NULL DEFAULT 0` | Alert trigger |
| `is_active` | `INTEGER / BOOLEAN NOT NULL DEFAULT 1` | Active in POS |
| `created_at`, `updated_at`, `deleted_at` | `INTEGER / BIGINT` | Audit timestamps |

#### `product_variants`
Supports both simple single-variant products (1 default variant per product) and size/color/pack variants (Clothing, Pharmacy strip vs box, Grocery 500g vs 1kg pack):
- `id`, `business_id`, `product_id` (FK -> `products.id`), `sku` (`UNIQUE(business_id, sku)` where `deleted_at IS NULL`), `variant_name` (e.g., `"Default"`, `"L / Black"`, `"Box of 10 Strips"`), `attributes_json` (`{"size":"L","color":"Black"}`), `unit_id` (FK -> `units.id`), `base_unit_multiplier_scaled` (default `10000` = `1.0`), `cost_price_paisa` (moving weighted average or default cost — **hidden from Cashiers**), `selling_price_paisa`, `wholesale_price_paisa`, `mrp_paisa`, `is_active`, `created_at`, `updated_at`, `deleted_at`.

#### `product_barcodes` *(Multiple Barcode Aliases per Variant — `REQ-CAT-002`)*
- `id`, `business_id`, `variant_id` (FK -> `product_variants.id`), `barcode_value` (`TEXT NOT NULL`), `barcode_type` (`ean13` | `upc` | `code128` | `qr` | `internal` | `alias`), `is_primary` (`0|1`), `created_at`, `deleted_at`.
- Constraint: `UNIQUE(business_id, barcode_value)` where `deleted_at IS NULL` (prevents ambiguous duplicate barcodes within one business while preserving isolation across businesses).

#### `product_batches` & `product_serials`
- `product_batches`: `id`, `business_id`, `store_id`, `variant_id`, `batch_number` (`NOT NULL`), `expiry_date` (UTC epoch ms, nullable for non-expiring), `cost_price_paisa`, `selling_price_paisa` (optional batch MRP override), `created_at`. `UNIQUE(business_id, store_id, variant_id, batch_number)`.
- `product_serials`: `id`, `business_id`, `store_id`, `variant_id`, `serial_imei` (`NOT NULL`), `status` (`in_stock` | `allocated` | `sold` | `returned` | `damaged`), `warranty_months`, `purchase_item_id`, `sale_item_id`, `created_at`, `updated_at`. `UNIQUE(business_id, serial_imei)`.

---

### 2.4 Inventory Balances, Immutable Ledger & Offline Stock Allocation

#### `inventory_balances` *(Materialized Authoritative Stock)*
| Column | Type | Notes |
|---|---|---|
| `id` | `TEXT / UUID PK` | UUIDv7 |
| `business_id` | `TEXT / UUID NOT NULL` | Tenant ID |
| `store_id` | `TEXT / UUID NOT NULL FK` | -> `stores.id` |
| `variant_id` | `TEXT / UUID NOT NULL FK` | -> `product_variants.id` |
| `batch_id` | `TEXT / UUID` | Nullable FK -> `product_batches.id` |
| `on_hand_qty_scaled` | `INTEGER / BIGINT NOT NULL DEFAULT 0` | Physical stock in base units (`>= 0` enforced by `CHECK` unless explicit negative-override policy, default `CHECK (on_hand_qty_scaled >= 0)`) |
| `allocated_offline_qty_scaled` | `INTEGER / BIGINT NOT NULL DEFAULT 0` | Sum of active offline device quotas carved out of `on_hand_qty_scaled`; `CHECK (allocated_offline_qty_scaled >= 0 AND allocated_offline_qty_scaled <= on_hand_qty_scaled)` |
| `avg_cost_paisa` | `INTEGER / BIGINT NOT NULL DEFAULT 0` | Moving Weighted Average Cost in paisa |
| `version` | `INTEGER / BIGINT NOT NULL DEFAULT 1` | Optimistic / transactional version bump |
| `updated_at` | `INTEGER / BIGINT NOT NULL` | UTC epoch ms |

- Unique index: `UNIQUE(business_id, store_id, variant_id, COALESCE(batch_id, '00000000-0000-0000-0000-000000000000'))`.
- **Available Online Pool** = `on_hand_qty_scaled - allocated_offline_qty_scaled`. Online terminals cannot consume stock already reserved in an offline terminal's active allocation bucket!

#### `stock_movements` *(Immutable Append-Only Ledger)*
- `id`, `business_id`, `store_id`, `device_id`, `variant_id`, `batch_id` (nullable), `movement_type` (`opening` | `purchase_in` | `sale_out` | `sale_return_in` | `sale_void_in` | `adjustment_in` | `adjustment_out` | `transfer_out` | `transfer_in` | `offline_alloc_reserve` | `offline_alloc_release`), `qty_delta_scaled` (signed integer; negative for outward, positive for inward), `unit_cost_paisa` (COGS/intake cost at movement time), `reference_type` (`sale` | `purchase` | `adjustment` | `transfer` | `allocation`), `reference_id` (UUID), `actor_user_id`, `idempotency_key` (`UNIQUE(business_id, idempotency_key)`), `created_at`.

#### `offline_stock_allocations` *(Per-Device Offline Quotas — `REQ-INV-005`)*
| Column | Type | Notes |
|---|---|---|
| `id` | `TEXT / UUID PK` | UUIDv7 |
| `business_id` | `TEXT / UUID NOT NULL` | Tenant ID |
| `store_id` | `TEXT / UUID NOT NULL FK` | -> `stores.id` |
| `device_id` | `TEXT / UUID NOT NULL FK` | Bound device receiving offline quota |
| `variant_id` | `TEXT / UUID NOT NULL FK` | -> `product_variants.id` |
| `batch_id` | `TEXT / UUID` | Optional specific batch |
| `allocation_epoch_id` | `TEXT / UUID NOT NULL` | Bumped on grant/reclaim; offline sales must cite matching epoch |
| `allocated_qty_scaled` | `INTEGER / BIGINT NOT NULL` | Total quota granted in current epoch |
| `consumed_qty_scaled` | `INTEGER / BIGINT NOT NULL DEFAULT 0` | Deducted locally during offline sales (`CHECK (consumed_qty_scaled <= allocated_qty_scaled)`) |
| `status` | `TEXT NOT NULL` | `active` \| `reclaimed` \| `settled` |
| `granted_by_user_id` | `TEXT / UUID NOT NULL` | Manager/Owner who allocated |
| `expires_at` | `INTEGER / BIGINT` | Optional informational target return time |
| `created_at`, `updated_at` | `INTEGER / BIGINT` | Audit timestamps |

#### `stock_adjustments`, `stock_adjustment_items`, `stock_transfers`, `stock_transfer_items`
- `stock_adjustments`: `id`, `business_id`, `store_id`, `adjustment_number`, `reason_code` (`damage` | `expired` | `theft_loss` | `count_correction` | `opening_balance`), `notes`, `approved_by_user_id`, `created_by_user_id`, `sync_state`, `created_at`.
- `stock_transfers`: `id`, `business_id`, `from_store_id`, `to_store_id`, `transfer_number`, `status` (`pending_dispatch` | `in_transit` | `received` | `cancelled`), `created_by_user_id`, `received_by_user_id`, `created_at`, `received_at`.

---

### 2.5 Parties, Sales, Purchases, Shifts & Expenses

#### `customers` & `customer_ledger_entries`
- `customers`: `id`, `business_id`, `name`, `phone`, `email`, `address`, `credit_limit_paisa`, `current_balance_paisa` (cached receivable balance; derived from `customer_ledger_entries`), `notes`, `created_at`, `updated_at`, `deleted_at`.
- `customer_ledger_entries`: `id`, `business_id`, `store_id`, `customer_id`, `entry_type` (`credit_sale` | `due_payment` | `sale_return_credit` | `opening_due` | `manual_adjustment`), `amount_paisa` (signed), `reference_type`, `reference_id`, `payment_method`, `actor_user_id`, `idempotency_key`, `created_at`.

#### `suppliers` & `supplier_ledger_entries`
- `suppliers`: `id`, `business_id`, `name`, `contact_person`, `phone`, `address`, `tax_id`, `current_payable_paisa`, `created_at`, `updated_at`, `deleted_at`.
- `supplier_ledger_entries`: `id`, `business_id`, `store_id`, `supplier_id`, `entry_type` (`purchase_credit` | `supplier_payment` | `purchase_return` | `opening_payable`), `amount_paisa`, `reference_id`, `payment_method`, `actor_user_id`, `idempotency_key`, `created_at`.

#### `cash_shifts`
- `id`, `business_id`, `store_id`, `device_id`, `opened_by_user_id`, `closed_by_user_id`, `opening_cash_paisa`, `expected_cash_paisa`, `counted_cash_paisa`, `variance_paisa`, `status` (`open` | `closed`), `opened_at`, `closed_at`, `notes`.

#### `sales`, `sale_items`, `sale_payments`, `sale_returns`, `sale_return_items`, `held_carts`
- `sales`:
  - `id` (`UUIDv7 PK`), `business_id`, `store_id`, `device_id`, `shift_id`, `cashier_user_id`, `customer_id` (nullable for walk-in), `invoice_number` (device-prefixed unique e.g., `S1-D2-20261229-00042`), `status` (`completed` | `voided` | `partially_returned` | `fully_returned`), `stock_mode_used` (`local_only` | `online_atomic` | `allocated_offline`), `sync_state` (`local_only` | `pending_sync` | `confirmed_cloud` | `conflict` | `rejected`), `allocation_epoch_id` (nullable, set when sold offline under allocated mode), `subtotal_paisa`, `discount_paisa`, `tax_paisa`, `rounding_paisa`, `total_paisa`, `paid_paisa`, `due_paisa`, `cogs_total_paisa` (COGS snapshot for fast accurate profit reporting — hidden from Cashiers), `idempotency_key` (`UNIQUE(business_id, idempotency_key)`), `sold_at`, `cloud_confirmed_at`.
- `sale_items`:
  - `id`, `business_id`, `sale_id`, `variant_id`, `batch_id` (nullable), `serial_id` (nullable), `product_name_snapshot`, `variant_name_snapshot`, `qty_scaled`, `unit_multiplier_scaled`, `unit_price_paisa`, `unit_cost_paisa` (hidden from Cashier!), `discount_paisa`, `tax_paisa`, `line_total_paisa`.
- `sale_payments`:
  - `id`, `business_id`, `sale_id`, `payment_method` (`cash` | `card` | `bkash` | `nagad` | `rocket` | `bank_transfer` | `customer_due`), `amount_paisa`, `transaction_ref` (MFS/POS slip ref), `received_at`.
- `sale_returns` & `sale_return_items`:
  - Compensating return documents referencing original `sale_id` & `sale_item_id`, tracking `restock_qty_scaled` vs `damaged_qty_scaled`, refund method, and `approved_by_user_id`.
- `held_carts`:
  - Temporary parked POS carts (`id`, `business_id`, `store_id`, `device_id`, `cashier_user_id`, `cart_json`, `label`, `created_at`, `updated_at`) — local device state (optionally synced per store if desired, never deducts stock until converted to a Sale).

#### `purchases`, `purchase_items`, `purchase_payments`, `expense_categories`, `expenses`
- `purchases`: `id`, `business_id`, `store_id`, `supplier_id`, `purchase_number`, `status` (`received` | `partial_paid` | `paid` | `cancelled`), `subtotal_paisa`, `discount_paisa`, `tax_paisa`, `total_paisa`, `paid_paisa`, `due_paisa`, `received_by_user_id`, `sync_state`, `purchased_at`.
- `purchase_items`: `id`, `business_id`, `purchase_id`, `variant_id`, `batch_number`, `expiry_date`, `serial_list_json`, `qty_scaled`, `unit_cost_paisa`, `line_total_paisa`.
- `expense_categories` & `expenses`: `id`, `business_id`, `store_id`, `shift_id` (nullable), `category_id`, `title`, `amount_paisa`, `payment_method`, `paid_from_cash_drawer` (`0|1`), `receipt_note`, `recorded_by_user_id`, `incurred_at`, `sync_state`.

---

### 2.6 Synchronization, Conflict & Backup Infrastructure Tables

#### `sync_outbox` *(Local SQLite Only)*
| Column | Type | Notes |
|---|---|---|
| `id` | `TEXT PK` | Outbox UUIDv7 |
| `business_id` | `TEXT NOT NULL` | Tenant ID |
| `device_id` | `TEXT NOT NULL` | Originating device |
| `local_seq` | `INTEGER NOT NULL` | Monotonic per-device sequence (`AUTOINCREMENT` or atomic counter) |
| `operation_type` | `TEXT NOT NULL` | `UPSERT_PRODUCT`, `COMMIT_SALE`, `ALLOCATE_STOCK`, `ADJUST_STOCK`, `RECEIVE_PURCHASE`, `RECORD_EXPENSE`, `CUSTOMER_PAYMENT`, etc. |
| `entity_type` | `TEXT NOT NULL` | Primary entity table |
| `entity_id` | `TEXT NOT NULL` | Primary entity UUID |
| `idempotency_key` | `TEXT NOT NULL UNIQUE` | Prevents duplicate execution on cloud retry |
| `payload_json` | `TEXT NOT NULL` | Canonical immutable command payload |
| `status` | `TEXT NOT NULL` | `pending` \| `in_flight` \| `acked` \| `conflict` \| `failed_permanent` |
| `attempt_count` | `INTEGER NOT NULL DEFAULT 0` | Retry count |
| `next_retry_at` | `INTEGER NOT NULL` | Backoff timestamp |
| `last_error` | `TEXT` | Diagnostic message |
| `created_at`, `acked_at` | `INTEGER` | Timestamps |

#### `sync_checkpoints` *(Local SQLite Only)*
Tracks `last_pulled_server_seq` (`INTEGER NOT NULL DEFAULT 0`) and `last_successful_sync_at` per `(business_id, stream_name)`.

#### `sync_conflicts` *(Local + Cloud)*
| Column | Type | Notes |
|---|---|---|
| `id` | `TEXT / UUID PK` | UUIDv7 |
| `business_id` | `TEXT / UUID NOT NULL` | Tenant ID |
| `store_id` | `TEXT / UUID` | Store ID |
| `device_id` | `TEXT / UUID NOT NULL` | Device whose operation conflicted |
| `outbox_id` | `TEXT / UUID` | Local outbox reference |
| `conflict_type` | `TEXT NOT NULL` | `STOCK_SHORTFALL` \| `ALLOCATION_EPOCH_MISMATCH` \| `SERIAL_ALREADY_SOLD` \| `CATALOG_VERSION_DIVERGENCE` \| `BARCODE_COLLISION` |
| `entity_type` | `TEXT NOT NULL` | `sale` / `product_variant` / `inventory_balance` |
| `entity_id` | `TEXT NOT NULL` | Entity UUID |
| `local_payload_json` | `TEXT / JSONB NOT NULL` | What local device tried to commit |
| `server_state_json` | `TEXT / JSONB NOT NULL` | Authoritative server snapshot at rejection |
| `resolution_status` | `TEXT NOT NULL DEFAULT 'unresolved'` | `unresolved` \| `resolved_accepted_server` \| `resolved_compensating_adjustment` \| `resolved_merged` |
| `resolved_by_user_id` | `TEXT / UUID` | Manager/Owner resolving conflict |
| `resolution_notes` | `TEXT` | Mandatory audit explanation |
| `created_at`, `resolved_at` | `INTEGER / BIGINT` | Timestamps |

#### `backup_history` *(Local SQLite Only)*
Tracks `id`, `business_id`, `destination` (`local_file` | `google_drive`), `file_name`, `remote_file_id`, `sha256_checksum`, `schema_version`, `last_sync_seq_at_backup`, `size_bytes`, `created_by_user_id`, `created_at`.

---

## 3. PostgreSQL Multi-Tenant RLS & Atomic Validation Functions

### 3.1 Row-Level Security (RLS) Policy Template
Applied to **every** tenant table on PostgreSQL / Supabase:
```sql
ALTER TABLE sales ENABLE ROW LEVEL SECURITY;

CREATE POLICY tenant_isolation_sales ON sales
  USING (
    EXISTS (
      SELECT 1 FROM cloud_business_members m
      WHERE m.business_id = sales.business_id
        AND m.cloud_auth_uid = auth.uid()
        AND m.is_active = TRUE
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM cloud_business_members m
      WHERE m.business_id = sales.business_id
        AND m.cloud_auth_uid = auth.uid()
        AND m.is_active = TRUE
    )
  );
```
Additional column/RPC-level restriction ensures **Cashier** role members cannot query `cost_price_paisa`, `avg_cost_paisa`, `cogs_total_paisa`, or `purchases` directly (exposed via restricted views or server-side RPCs enforcing role checks).

### 3.2 Atomic Stock RPC Contract
- `rpc_commit_sale_atomic(p_payload JSONB)`:
  1. Verifies caller membership & active permission (`pos.sale.create`) for `(business_id, store_id, device_id)`.
  2. Checks `(business_id, idempotency_key)` in `sales` — if already exists, returns existing confirmed receipt (`idempotent_replay = true`).
  3. Acquires deterministic row locks (`ORDER BY variant_id, batch_id`) via `SELECT ... FROM inventory_balances FOR UPDATE`.
  4. If `stock_mode = 'allocated_offline'`, locks `offline_stock_allocations`, checks `allocation_epoch_id` matches and `consumed_qty_scaled + sale_qty <= allocated_qty_scaled`. Otherwise rejects explicitly with `ALLOCATION_EPOCH_MISMATCH` or `ALLOCATION_EXCEEDED` (creating a `sync_conflicts` record rather than failing silently).
  5. If `stock_mode = 'online_atomic'`, checks `(on_hand_qty_scaled - allocated_offline_qty_scaled) >= sale_qty`. If insufficient, rolls back entire transaction and returns structured per-line shortfall.
  6. Inserts `sales`, `sale_items`, `sale_payments`, `stock_movements`, updates `inventory_balances` / `offline_stock_allocations` / `customers.current_balance_paisa`, logs `audit_logs`, bumps `server_seq`, and returns authoritative confirmation.

---

## 4. Critical Indexing Strategy

- `idx_barcodes_lookup`: `(business_id, barcode_value)` on `product_barcodes` where `deleted_at IS NULL` -> sub-millisecond POS scan lookup.
- `idx_products_search`: `(business_id, is_active, name)` + trigram/FTS5 index (SQLite FTS5 virtual table / PostgreSQL `pg_trgm`) for 50k+ SKU prefix/substring search.
- `idx_inventory_store_variant`: `(business_id, store_id, variant_id, batch_id)`.
- `idx_sales_store_date`: `(business_id, store_id, sold_at DESC)`.
- `idx_outbox_pending`: `(business_id, status, next_retry_at, local_seq)` on `sync_outbox`.
- `idx_audit_chain`: `(business_id, device_id, created_at DESC)` on `audit_logs`.
