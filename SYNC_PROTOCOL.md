# HishabFlow — Synchronization & Stock Consistency Protocol (`SYNC_PROTOCOL.md`)

**Status:** Milestone 1 Draft (Pre-Implementation Architectural Review)  
**Cross-References:** [ARCHITECTURE.md](./ARCHITECTURE.md), [DATABASE_SCHEMA.md](./DATABASE_SCHEMA.md), [PRODUCT_REQUIREMENTS.md](./PRODUCT_REQUIREMENTS.md)  
**Last Updated:** 2026-12-29  

---

## 1. Synchronization Principles & Guarantees

1. **Zero Silent Data Loss:** Every local mutation commits to domain tables AND `sync_outbox` inside a single SQLite `BEGIN IMMEDIATE` transaction before reporting success to the UI.
2. **Idempotent Delivery:** Every command carries a globally unique UUIDv7 `idempotency_key`. Replaying the same command across network drops, timeouts, or app restarts produces **exactly one** server mutation and returns the authoritative confirmation payload.
3. **Never Use LWW for Stock Quantities:** Stock quantities are computed strictly from immutable `stock_movements` and validated via server-side `SELECT ... FOR UPDATE` row locks. Conflicting stock deductions create explicit `sync_conflicts` records requiring Manager/Owner resolution.
4. **Honest Status Semantics:** Unconfirmed offline sales display `Pending Sync` (`pending_sync`). Only sales acknowledged by the authoritative cloud RPC transition to `Confirmed Cloud` (`confirmed_cloud`) with `cloud_confirmed_at`.
5. **Google Drive is NOT Live Sync:** Google Drive stores encrypted snapshot archives (`.hbfbak`) only. Multi-device live collaboration requires PostgreSQL/Supabase synchronization via `CloudBackendPort`.

---

## 2. Deployment Modes & Local-to-Cloud Upgrade Path

| Mode | Authoritative Stock Store | Sync Outbox Active? | Allowed Offline Checkout |
|---|---|---|---|
| **Local-Only Single Device** | Local SQLite (`local_only`) | Optional dormant log or suppressed (`sync_state = local_only`) | Full offline checkout (`local_only`) |
| **Cloud-Synced: Strict Stock Mode** | Cloud PostgreSQL (`online_atomic`) | Yes | Tracked-stock checkout blocked/parked offline (`UAD-002`); non-stock items allowed |
| **Cloud-Synced: Allocated Offline Stock Mode** | Cloud Pool + Per-Device Reserved Quota (`offline_stock_allocations`) | Yes | Deducts strictly from device's active local quota (`allocated_offline`, badge `pending_sync`) |

### 2.1 Zero-Loss Migration: Local-Only -> Cloud-Synced
Because every record uses client-generated **UUIDv7** primary keys (`CONF-007`):
1. Owner connects a customer-controlled Supabase/PostgreSQL endpoint and creates/binds `business_id` + `devices` record.
2. System creates a pre-migration local `.hbfbak` safety backup.
3. An atomic **Initial Bootstrap Push** uploads local master catalog, balances (`opening_balance` ledger), customers, suppliers, and historical sales in topological dependency order inside a single idempotent bootstrap batch (`bootstrap_epoch`).
4. `deployment_mode` transitions from `local_only` -> `cloud_synced`; subsequent devices pull from `server_seq = 0`.

---

## 3. Online Atomic Stock Validation (Multi-Device Mode)

When a terminal is online in multi-device mode (either `Strict` mode or `Allocated` mode selling from the unallocated store pool):

```mermaid
sequenceDiagram
    autonumber
    participant UI as POS Screen
    participant DOM as CompleteSaleUseCase
    participant LOC as Local SQLite (Drift)
    participant CLD as Cloud PostgreSQL RPC

    UI->>DOM: Submit Sale (items, payments, idempotency_key)
    DOM->>DOM: Verify RBAC & License & Totals
    DOM->>CLD: rpc_commit_sale_atomic(payload)
    alt Cloud Confirms Stock & Commits
        CLD-->>DOM: 200 OK {confirmed_sale, server_seq, new_balances}
        DOM->>LOC: BEGIN IMMEDIATE -> Write sales(confirmed_cloud), movements, balances -> COMMIT
        DOM-->>UI: Show Receipt [Confirmed Cloud]
    else Insufficient Shared Stock
        CLD-->>DOM: 409 STOCK_SHORTFALL {sku_shortfalls[]}
        DOM-->>UI: Abort Sale & Display Exact Shortfall (Zero Local Deduction)
    else Network Timeout / Offline
        alt Strict Stock Mode
            DOM-->>UI: Block Finalization / Offer "Park Held Cart" (UAD-002)
        else Allocated Offline Stock Mode
            DOM->>LOC: Check & Deduct Local Device Allocation Quota
            alt Quota Sufficient
                LOC-->>DOM: COMMIT sales(pending_sync) + sync_outbox(pending)
                DOM-->>UI: Show Receipt [Pending Sync - Allocated]
            else Device Quota Exhausted
                DOM-->>UI: Block Sale (Show Remaining Device Quota = X)
            end
        end
    end
```

---

## 4. Allocated Offline Stock Mode Lifecycle

### 4.1 Pool Partitioning Invariant
At any moment on PostgreSQL for `(store_id, variant_id, batch_id)`:
$$\text{on\_hand\_qty} = \text{available\_online\_pool} + \sum_{d \in \text{active\_allocations}} (\text{allocated\_qty}_d - \text{consumed\_qty}_d)$$
- Online terminals can sell at most `available_online_pool`.
- Device $d$ when offline can sell at most `allocated_qty_d - consumed_qty_d` using its active `allocation_epoch_id`.

### 4.2 Allocation Lifecycle States
1. **Grant Allocation (Online Manager/Owner):**
   - Calls `rpc_allocate_offline_stock(store_id, device_id, items[])`.
   - PostgreSQL locks `inventory_balances`, verifies `available_online_pool >= qty`, increments `allocated_offline_qty_scaled`, creates/updates `offline_stock_allocations` with a new `allocation_epoch_id`, logs `offline_alloc_reserve` movement.
   - Target device pulls the updated allocation before going offline (e.g., field sales van, counter preparing for ISP outage).
2. **Offline Consumption (Device Offline):**
   - POS deducts atomically from local `offline_stock_allocations.consumed_qty_scaled` and records `sales` citing `allocation_epoch_id` (`sync_state = pending_sync`).
3. **Settlement on Reconnect:**
   - Outbox pushes `COMMIT_ALLOCATED_SALE` to `rpc_commit_sale_atomic`.
   - Server verifies `allocation_epoch_id` matches the active allocation and `consumed_qty_scaled` stays within `allocated_qty_scaled`.
   - Server deducts `on_hand_qty_scaled` and `allocated_offline_qty_scaled` simultaneously, marks sale `confirmed_cloud`, and settles quota.
4. **Forced Reclaim (Lost/Damaged Device Scenario — `UAD-003`):**
   - If a device breaks or goes permanently offline, an online Manager/Owner runs **Force Reclaim Allocation**.
   - Server marks the allocation `reclaimed`, rotates `allocation_epoch_id`, returns unconsumed quota to `available_online_pool`, and logs `audit_logs`.
   - If that old device later comes back online and tries to push an offline sale from the invalidated epoch, the server **rejects the sale into `sync_conflicts` (`ALLOCATION_EPOCH_MISMATCH`)** rather than silently dropping or overselling stock!

---

## 5. Outbox Ordering, Dependency Flushing & Delta Pull

### 5.1 Topological Push Order
The background/manual `SyncDispatcher` processes `sync_outbox` (`status = pending`, ordered by `local_seq ASC`) respecting dependency tiers so foreign keys never fail remotely:
1. **Tier 1 (Master Setup):** Stores, Roles, Staff, Categories, Brands, Units, Products, Variants, Barcodes.
2. **Tier 2 (Stock Intake & Parties):** Customers, Suppliers, Purchases/GRNs, Stock Transfers (receive), Stock Adjustments.
3. **Tier 3 (POS Execution & Ledgers):** Cash Shifts, Sales (`COMMIT_SALE`), Sale Payments, Sale Returns, Customer/Supplier Payments, Expenses.

- **Head-of-Line Blocking Prevention:** If a specific `sale` hits a `CONFLICT` (`409`), it moves to `status = conflict` and creates a `sync_conflicts` record, allowing independent subsequent outbox entries (for unrelated SKUs/customers) to continue syncing without stalling the whole store!
- **Timeout Recovery (`in_flight` Ambiguity):** If a request times out after hitting the server, `SyncDispatcher` safely retries with the exact same `idempotency_key`; the server detects the existing key and returns `idempotent_replay: true` (`200 OK`).

### 5.2 Exponential Backoff Schedule
| Attempt | Delay (+ 0–20% Jitter) |
|---|---|
| 1 (immediate reconnect) | `0s` |
| 2 | `5s` |
| 3 | `15s` |
| 4 | `45s` |
| 5 | `2m` |
| 6+ | `5m` (capped; triggers visual "Sync Delayed" warning) |

### 5.3 Delta Pull Cursor
- After pushing eligible outbox items, the sync client calls `rpc_sync_pull_delta(business_id, device_id, since_server_seq, limit)`.
- Server returns ordered deltas with `max_server_seq`. Client applies deltas inside one local SQLite transaction and advances `sync_checkpoints.last_pulled_server_seq` atomically.

---

## 6. Conflict Detection & Resolution Matrix

| Conflict Type | Trigger Condition | Automatic Action | Human Resolution Options |
|---|---|---|---|
| `STOCK_SHORTFALL` | Synced adjustment/sale exceeds server stock | Reject server deduction; mark local sale `conflict`; notify Manager/Owner | (1) Post compensating purchase/stocktake correction + re-confirm sale; (2) Convert missing lines to refund/void |
| `ALLOCATION_EPOCH_MISMATCH` | Device syncs offline allocated sale after Manager force-reclaimed quota | Quarantine sale in `sync_conflicts`; preserve full invoice/payment record locally | Manager reviews physical cash/goods and executes compensating stock adjustment or return |
| `SERIAL_ALREADY_SOLD` | Two offline devices somehow attempted to sell same `serial_imei` | Second sale rejected to `sync_conflicts` | Manager verifies physical IMEI and issues exchange/correction |
| `CATALOG_VERSION_DIVERGENCE` | Two managers edited same product price/name offline | Server flags field-level divergence on non-stock metadata | Side-by-side diff UI; Manager picks Left / Right / Merge (logged in `audit_logs`) |
| `BARCODE_COLLISION` | Two devices offline assigned same `barcode_value` to different SKUs | Second barcode insert rejected to `sync_conflicts` | Manager reassigns or links correct variant |

---

## 7. Sync Visibility & UI Contract (`REQ-SYN-005`)

Every main screen shell exposes a compact, persistent **Sync Status Pill** (tappable to open the **Sync & Conflict Center**):
- **Status States:** `Local-Only` (gray/neutral), `Synced` (green `#219653` + relative timestamp e.g. `2m ago`), `Syncing...` (blue `#1769D2`), `Offline — N Pending` (amber `#F2994A`), `M Conflicts Need Review` (red `#D64545`).
- **Receipt & Sale List Badges:**
  - `Local Only` (single-device local business)
  - `Pending Cloud Sync` (offline allocated sale awaiting server ack)
  - `Confirmed` (acknowledged by cloud RPC with `cloud_confirmed_at`)
  - `Sync Conflict` (flagged for Manager review — never shown as Confirmed)
