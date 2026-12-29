# HishabFlow — Responsive Design System & UI Architecture (`RESPONSIVE_DESIGN_SYSTEM.md`)

**Status:** Milestone 1 Draft (Pre-Implementation Architectural Review)  
**Cross-References:** [PRODUCT_REQUIREMENTS.md](./PRODUCT_REQUIREMENTS.md), [PLATFORM_COMPATIBILITY.md](./PLATFORM_COMPATIBILITY.md)  
**Last Updated:** 2026-12-29  

---

## 1. Visual Identity & Design Principles

HishabFlow is designed directly in Flutter (`design_system` module) with **no Figma runtime or external design tool dependency**. Its visual language is **professional, restrained, high-contrast, and speed-optimized for retail operations**.

### 1.1 Hard Visual Constraints (Prohibited Patterns)
- **NO** AI-themed illustrations or AI-generated decorative imagery.
- **NO** decorative background textures/patterns that reduce text legibility.
- **NO** excessive gradients or glassmorphism blur effects.
- **NO** unnecessary/ambient animations (functional transitions only: ≤ 150ms, respecting `MediaQuery.disableAnimations`).
- **NO** horizontal overflow on any supported viewport (`RenderFlex overflowed` is treated as a build-blocking defect).

---

## 2. Color Tokens & Contrast Compliance

### 2.1 Mandated Core Palette
| Token Name | Hex | Role & Usage |
|---|---|---|
| `primaryBlue` | `#1769D2` | Primary CTAs, active navigation highlight, focus rings, key numeric accents |
| `surfaceWhite` | `#FFFFFF` | Cards, POS cart panel, data tables, dialogs, top bars |
| `canvasGray` | `#F1F3F5` | Application background canvas, table alternating hover/header tint, subtle separators |
| `textDark` | `#252D3A` | Primary body copy, table cell values, headings, SKU names |
| `textMuted` | `#77808F` | Secondary labels, captions, timestamps, table column headers, inactive icons |
| `semanticSuccess` | `#219653` | Synced confirmation badge, paid status, positive stock delta |
| `semanticWarning` | `#F2994A` | Pending offline sync badge, low-stock warning, near-expiry notice |
| `semanticError` | `#D64545` | Sync conflict alert, insufficient stock block, void/overdue debt, validation errors |

### 2.2 Derived Surface & Border Tokens (Restrained Light Theme)
- `borderSubtle`: `#DDE2E8` (1px hairline cards & table dividers — preferred over heavy drop shadows)
- `primaryTint`: `#EBF3FD` (active sidebar/rail pill fill & selected table row tint)
- `successTint`: `#EAF7EF`, `warningTint`: `#FEF4E8`, `errorTint`: `#FCECEC` (low-chroma status badge backgrounds paired with dark/semantic text for WCAG AA ≥ 4.5:1 contrast)

---

## 3. Typography, Spacing & Iconography

### 3.1 Typography Scale
- **Font Family:** `Inter` (Latin/digits with `tabularFigures` enabled on **all** prices, stock quantities, and ledger columns so numbers align vertically!) + `NotoSansBengali` fallback (`UAD-006`) for Bangla retail product names/invoices.
- **Scale:**
  - `displayTotal`: `24sp` Bold (`tabularFigures`) — POS Grand Total / Dashboard KPIs
  - `pageTitle`: `20sp` SemiBold — Screen header
  - `sectionHeader`: `16sp` SemiBold — Card/pane header
  - `bodyPrimary`: `14sp` Regular/Medium — Table rows, form labels
  - `bodyCompact`: `13sp` Regular — Dense desktop POS line items
  - `captionMeta`: `12sp` Regular/Medium — Status pills, sync timestamps, SKU subtext

### 3.2 Spacing & Touch Ergonomics
- Base `4dp` grid (`4, 8, 12, 16, 24, 32`).
- **Touch targets (Mobile/Tablet):** Minimum `48x48dp` interactive hit area (`44dp` minimum height on dense buttons).
- **Desktop interactive controls:** `36–40dp` crisp button/input height with visible `2px` `#1769D2` keyboard focus ring.
- **Iconography:** `lucide_icons_flutter` (consistent `1.75–2.0px` outline stroke weight, `forceCompileTimeTreeShaking()` enabled).

---

## 4. Responsive Breakpoint Tiers & Adaptive Navigation

HishabFlow adapts across **all 5 required screen classes** rather than scaling desktop UI down:

| Tier | Width Range | Typical Devices | Navigation Pattern | Layout Strategy |
|---|---|---|---|---|
| **1. Small Phone** | `< 380dp` | Budget Android (`320–375dp`), iPhone SE | Bottom `NavigationBar` (4 core tabs + "More" sheet) | Single-column stack; tables transform into structured summary cards; sticky bottom action bar |
| **2. Large Phone** | `380dp – 599dp` | Modern Android phones, iPhones | Bottom `NavigationBar` | Single-column with 2-up KPI tiles & full-width action sheets |
| **3. Tablet** | `600dp – 1023dp` | Android tablets, iPad / iPad Mini | Adaptive `NavigationRail` (`72dp`) + collapsible drawer | 2-pane master-detail (Catalog Grid left + Cart/Inspector right) |
| **4. Small Desktop Window** | `1024dp – 1365dp` | Resized Windows POS window, 13" laptops | Collapsible Sidebar (`72dp` collapsed / `220dp` expanded) | 2-pane keyboard POS (`60%` line-item grid / `40%` tender & customer panel) |
| **5. Large Desktop Monitor** | `>= 1366dp` | 1080p/1440p Windows counter monitors | Expanded Sidebar (`240dp`, toggleable collapse) | Multi-column workspace with pinned right cart/payment inspector & dense sortable tables (`maxContentWidth` guards for ultra-wide readability) |

---

## 5. Dual POS Experience Architecture (`REQ-POS-001`)

### 5.1 Touch POS (Phones & Tablets)
- **Scan & Tap Flow:** Persistent top search + prominent camera-scan button (`mobile_scanner`).
- **Category Filter Strip:** Horizontal scrollable chips (non-overflowing).
- **Quick-Pick Grid:** 2 columns on phones, 3–4 columns on tablets; displays stock badge (`Allocated: X` or `On Hand: Y`) and unit price.
- **Cart Presentation:**
  - *Phones:* Persistent bottom summary dock (`N items · ৳ Total` -> taps open full-height draggable/modal Cart & Checkout Sheet).
  - *Tablets:* Always-visible right-hand Cart Pane (`340–400dp`).
- **Tender Entry:** Large custom numeric pad with quick BDT denomination buttons (`৳100`, `৳500`, `৳1000`, `Exact`).

### 5.2 Keyboard & HID Scanner POS (Windows Desktop / Keyboard-Attached Tablets)
- **Global Barcode Focus Resilience:** Dedicated `HardwareKeyboard` / scanner buffer captures rapid HID bursts ending in `Enter` or `Tab` (`REQ-POS-002`) without forcing cashiers to click the search box after every item, while yielding cleanly when modals/notes fields are explicitly focused.
- **High-Density Cart Grid:** Keyboard-navigable line items (Up/Down arrow selection, `+`/`-` qty adjustment, `Del` line remove, `F2` quantity, `F3` discount, `F4` customer select, `F8` hold cart, `F9` switch tender/bKash/cash, `F12` complete & print).
- **Zero-Mouse Checkout:** A trained cashier can scan 20 items, enter cash received, print receipt, and reset for the next customer entirely via scanner + keyboard.

---

## 6. Reusable Widget Library (`design_system`)

1. `HishabScaffold`: Adaptive shell hosting Bottom Bar / Rail / Collapsible Sidebar + Top Sync Status Pill + Active Store/Cashier Switcher.
2. `HishabSyncBadge`: Honest status indicator (`Local Only`, `Synced 2m ago`, `Pending: 3`, `Conflict: 1`) using exact semantic colors.
3. `HishabDataTable<T>`: Desktop/tablet sortable paginated table with sticky header and automatic compact card-list transformer below `600dp` (eliminates horizontal scroll overflow!).
4. `HishabMoneyText`: Formats integer `paisa` cleanly (`৳1,250.00` or configured rounding) using tabular numerals.
5. `HishabPinDialog`: Fast 4–6 digit PIN switcher / Manager Override approval dialog.
6. `HishabBannerAlert`: Non-blocking warning/error banner for offline strict-mode locks, low allocated stock, or unresolved sync conflicts.
