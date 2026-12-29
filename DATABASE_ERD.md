# HishabFlow — Database Entity-Relationship Diagram (`DATABASE_ERD.md`)

**Status:** Milestone 1 Draft (Pre-Implementation Architectural Review)  
**Companion Document:** [DATABASE_SCHEMA.md](./DATABASE_SCHEMA.md)  
**Last Updated:** 2026-12-29  

---

## 1. Domain Overview & Ownership Hierarchy

```mermaid
erDiagram
    businesses ||--o{ stores : "owns 1..N"
    businesses ||--o{ roles : "defines"
    businesses ||--o{ staff_users : "employs"
    businesses ||--o{ license_entitlements : "licensed by"
    businesses ||--o{ products : "owns catalog"
    businesses ||--o{ customers : "owns"
    businesses ||--o{ suppliers : "owns"
    stores ||--o{ devices : "hosts terminals"
    stores ||--o{ inventory_balances : "holds stock"
    stores ||--o{ cash_shifts : "runs shifts"
    roles ||--o{ role_permissions : "grants"
    roles ||--o{ staff_users : "assigned to"
    staff_users ||--o{ staff_store_assignments : "scoped to stores"
    stores ||--o{ staff_store_assignments : "accessible by"
```

---

## 2. Catalog, Multi-Barcode & Vertical Extensions ERD

```mermaid
erDiagram
    categories ||--o{ products : "classifies"
    brands ||--o{ products : "brands"
    units ||--o{ products : "base unit"
    products ||--o{ product_variants : "has 1..N variants"
    units ||--o{ product_variants : "sale/pack unit"
    product_variants ||--o{ product_barcodes : "resolves 1..N aliases"
    product_variants ||--o{ product_batches : "tracks batches (Pharmacy)"
    product_variants ||--o{ product_serials : "tracks IMEI/Serial (Electronics)"
    stores ||--o{ product_batches : "stored at"
    stores ||--o{ product_serials : "located at"
```

---

## 3. Inventory Ledger, Atomic Balances & Offline Stock Allocation ERD

```mermaid
erDiagram
    stores ||--o{ inventory_balances : "maintains"
    product_variants ||--o{ inventory_balances : "balance for"
    product_batches ||--o{ inventory_balances : "optional batch"
    stores ||--o{ stock_movements : "records ledger"
    product_variants ||--o{ stock_movements : "moves"
    devices ||--o{ stock_movements : "originated on"
    stores ||--o{ offline_stock_allocations : "carves quota from"
    devices ||--o{ offline_stock_allocations : "reserved to terminal"
    product_variants ||--o{ offline_stock_allocations : "allocates SKU"
    stores ||--o{ stock_adjustments : "adjusts"
    stock_adjustments ||--o{ stock_adjustment_items : "contains lines"
    stores ||--o{ stock_transfers : "transfers from/to"
    stock_transfers ||--o{ stock_transfer_items : "contains lines"
```

---

## 4. POS Sales, Parties, Purchases & Expenses ERD

```mermaid
erDiagram
    stores ||--o{ sales : "records"
    devices ||--o{ sales : "created on"
    cash_shifts ||--o{ sales : "grouped in"
    staff_users ||--o{ sales : "cashier"
    customers ||--o{ sales : "buys (optional)"
    sales ||--o{ sale_items : "contains 1..N"
    product_variants ||--o{ sale_items : "sold variant"
    sales ||--o{ sale_payments : "settled via 1..N"
    sales ||--o{ sale_returns : "reversed by"
    sale_returns ||--o{ sale_return_items : "returns lines"
    customers ||--o{ customer_ledger_entries : "Baki / payments"
    suppliers ||--o{ purchases : "supplies"
    purchases ||--o{ purchase_items : "receives 1..N"
    suppliers ||--o{ supplier_ledger_entries : "payables"
    expense_categories ||--o{ expenses : "categorizes"
    stores ||--o{ expenses : "incurs"
    cash_shifts ||--o{ expenses : "paid from drawer (optional)"
```

---

## 5. Synchronization, Conflict, Audit & Backup ERD

```mermaid
erDiagram
    businesses ||--o{ sync_outbox : "queues mutations"
    devices ||--o{ sync_outbox : "local FIFO"
    businesses ||--o{ sync_checkpoints : "tracks server_seq"
    businesses ||--o{ sync_conflicts : "captures rejections"
    sync_outbox ||--o| sync_conflicts : "triggers on mismatch"
    businesses ||--o{ audit_logs : "hash-chained log"
    staff_users ||--o{ audit_logs : "actor"
    devices ||--o{ audit_logs : "device origin"
    businesses ||--o{ backup_history : "snapshots"
```

---

## 6. Cardinality & Foreign Key Integrity Rules

1. **Zero Orphan Child Records:** All child lines (`sale_items`, `sale_payments`, `purchase_items`, `role_permissions`) enforce `ON DELETE RESTRICT` (financial/audit) or `ON DELETE CASCADE` (temporary `held_carts` only).
2. **Variant-to-Inventory Consistency:** Every `product_variant` with `track_inventory = 1` initializes a zero-row in `inventory_balances` per store when first stocked or allocated, ensuring `SELECT ... FOR UPDATE` always has a deterministic row lock target on PostgreSQL.
3. **Device Binding:** Every `sale`, `stock_movement`, `audit_log`, and `sync_outbox` record links to `device_id`, preserving complete forensic traceability across Windows, Android, and iOS terminals.
