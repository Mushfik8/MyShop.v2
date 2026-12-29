# HishabFlow User Manual (`USER_MANUAL.md`)

**Version:** `1.0.0+1`  
**Platforms:** Windows Desktop (x64), Android (7.0+), iOS / iPadOS (15.0+)  
**Languages:** English & Bangla (`বাংলা` top-bar quick toggle)

---

## 1. First-Time Setup & Signing In

### Business Onboarding (Owner)
On a fresh installation with no local database business, HishabFlow opens the offline setup wizard:
1. Select one or more business categories (e.g., *Grocery*, *Pharmacy*, *Electronics*, *Clothing*, *Super Shop*).
2. Enter your **Business Name**, **Owner Full Name**, **Username**, **Password** (min 6 characters), and optional **4–6 Digit Fast POS PIN**.
3. Store name, address, phone, and email are optional in local-only mode (`Main Store` / `MAIN-01` is provisioned automatically if omitted).
4. Optional: link a Google account if using cloud-synced mode (`Local-Only` works permanently without internet).

### Daily Staff Login & Fast PIN Switch
- **Password Sign-In:** Select your Business and Staff account, then enter your password.
- **Fast Staff PIN:** Cashiers/Managers can sign in with their 4–6 digit numeric PIN. After `5` consecutive failed PIN attempts, progressive lockout protection engages (`30s` -> `2m` -> `10m`).
- **Lock / Switch Staff:** Available in the left sidebar (desktop/tablet) or **More** sheet (phones) at any time without closing open tabs.

---

## 2. Role Workspaces & Navigation

- **Phone (`< 600dp`):** Bottom `NavigationBar` (`Dashboard`, `POS`, `Inventory`, `More`). Tap **More** for `Parties`, `Reports`, `Settings`, Store Switcher, and `Lock / Switch Staff`.
- **Tablet (`600–1023dp`):** Expandable left `NavigationRail`.
- **Windows Desktop (`>= 1024dp`):** Collapsible left sidebar + top bar with active store selector, sync status badge, `English / বাংলা` switcher, and signed-in staff pill.

---

## 3. Point of Sale (POS) Operations

### Desktop Keyboard Shortcuts
| Shortcut | Action |
| :--- | :--- |
| `F1` | Focus product search bar |
| `F2` | Add Manual Item (unlisted item with custom rate/quantity) |
| `F3` | Select or change Customer for current cart |
| `F4` | Edit cart discount (fixed amount or percentage) and VAT rate |
| `F5` | Hold / Park current cart cleanly without deducting stock |
| `F6` | Open Held / Parked Carts tab |
| `F8` | Complete Quick Cash Sale immediately |
| `F9` | Open Split Payment & Customer Due (Baki) checkout dialog |
| `F12` | Open Barcode Scanner / Manual entry modal |

### Normal Checkout Flow
1. Tap or scan a barcode (`EAN-13`, `EAN-8`, `UPC-A`, `UPC-E`, `Code128`, `Code39`, `QR`) to add items to the cart.
2. Adjust quantities directly with `- / +` buttons or tap the quantity pill to open the touch numpad (supports decimals for `kg`, `litre`, etc.).
3. Press **`F8` (Quick Cash)** for full cash payment, or **`F9` (Pay / Split Payment)** to:
   - Accept **Cash**, **bKash**, **Nagad**, **Rocket**, **Card**, or **Bank Transfer** (single or multiple split tenders with optional transaction reference).
   - Enable partial payment / **Customer Due (Baki)** for a selected customer (respecting configured `creditLimitPaisa`).
4. Confirm sale: HishabFlow writes the transaction, stock deduction, customer ledger entry, shift drawer delta, hash-chained audit entry, and durable sync outbox entry inside one atomic SQLite transaction before displaying the receipt.

### Held / Parked Carts
- Press `F5` (or **Hold Cart**) to save a waiting customer's basket under a custom label without deducting stock.
- Switch to **Held** (`F6`) and tap **Resume** or **Delete** when ready.

### Cash Shifts & Drawer Management
1. Open the **Cash Shift** tab -> **Open Cash Shift** and enter your starting drawer float.
2. Use **Cash In** / **Cash Out** (`Pay In` / `Pay Out` with mandatory reason) for petty cash additions or drawer payouts.
3. Click **Close Shift** and enter the counted physical drawer cash; HishabFlow computes exact `expectedCashPaisa` and records any overage/shortage `variancePaisa`.

### Sales Returns, Voids & Supervisor Override
- Open POS **Sales** history -> **Return / Void** on an invoice.
- Enter mandatory reason and select returned quantities/conditions (`Restockable` vs `Damaged`) or full void.
- If the active Cashier lacks refund/void or discount-override permissions, HishabFlow opens the **Supervisor Authorization Required** modal for an inline Manager/Owner PIN override (`SUPERVISOR_OVERRIDE_USED` audit record).

---

## 4. Receipt Printing & PDF Export

After every completed sale (or from Sales history -> **Receipt**), the Invoice modal provides:
1. **Format Toggle:** Switch between **80mm Thermal**, **58mm Thermal**, and **A4 Tax Invoice**.
2. **System Print (OS Spooler / AirPrint):** Prints full Bangla (`NotoSansBengali`) & English (`Inter`) formatted PDF invoices to your Windows Print Spooler, Android Print Service, or iOS AirPrint printer.
3. **Export / Share PDF:** Saves `.pdf` to disk (Windows/macOS/Android Files) or invokes the native OS share sheet.
4. **LAN Thermal ESC/POS (Port `9100`):** Enter your thermal printer's local IP address and TCP port (`9100`), toggle optional **Kick Cash Drawer (`ESC p`)**, and tap print to transmit raw 32-col (58mm) or 48-col (80mm) ESC/POS commands with paper cut (`GS V`) directly over local Wi-Fi/Ethernet.

---

## 5. Barcode Scanner Operation

- **USB & Bluetooth HID Scanners (Windows / Android / iOS):** Works globally inside **POS** and **Inventory** workspaces whenever keyboard focus is in the screen (burst inter-keystroke detection `<= 80ms` terminated by `Enter` or `Tab`, configurable via `HidScannerConfig`). No per-driver SDK setup is required.
- **Built-in Camera Scanner (Android & iOS):** Tap the Scan button (`F12` / barcode icon) to launch the live camera scanner (`MobileScanner` supporting `EAN-13`, `EAN-8`, `UPC-A`, `UPC-E`, `Code128`, `Code39`, `QR`) with torch toggle and manual typing fallback.

---

## 6. Offline Modes (`Strict` vs `Allocated`)

- **Strict Stock Mode:** Requires live connectivity / sufficient verified store stock before checkout. Offline checkouts are blocked cleanly (`Strict Stock Offline Policy`) with one-click option to Park Cart until connectivity resumes.
- **Allocated Offline Mode:** Allows offline sales against pre-allocated per-device stock quotas (`offline_stock_allocations`). Offline sales display clearly as **Pending Sync** on receipts and Sales lists until uploaded and confirmed by the sync server without silent last-write-wins overwrites.

---

## 7. Inventory, Purchasing, Parties & Expenses

- **Inventory:** Create/edit products with multi-variants, multiple barcode mappings, custom unit conversions (e.g., `1 Box = 12 Pcs`), pharmacy batch numbers & expiry dates, store-to-store transfers, stock adjustments (with mandatory reason), CSV/Excel (`.xlsx`) import/export, and low-stock/expiry alerts.
- **Parties & Finance (`Manager` / `Owner`):** Manage Customers & Due Collections (`Collect Due`, Customer Ledger), Suppliers & Payables, Purchase Orders / GRNs (automatically updating Moving Weighted Average Cost without mutating historical sales COGS), Purchase Returns, Operating Expenses (optionally deducted from the active cash drawer), and Payment History.
- **Reports:** View store-level and consolidated P&L (Gross Revenue, Returns, Net Revenue, Historical COGS, Gross Profit, Operating Expenses, Damage/Audit Write-offs, Net Profit), Sales & Purchase reports, Product Performance (best & slow movers), Expense breakdown, Payment Reconciliation, Low-Stock & Expiry, Stock Discrepancies, and Staff Activity Logs.
