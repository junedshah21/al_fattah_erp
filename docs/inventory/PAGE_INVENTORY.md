# Inventory page inventory (INVENTORY-DEV-1.2)

Read from the APEX dictionary of Application 165858 after the import: **94 Inventory pages, 40000–40950**.
With them the application has **308 pages**: 214 before (113 Configuration/platform, 101 Purchase) and 94 Inventory.

**Pages modified outside 40000–49999:** only **page 2 (Modules)**, which gets an *Inventory* card next to Purchase.
Its two regions keep their names.

**Shared component modified:** the **Navigation Menu** list. It gets one *Inventory* entry with 40 entries below it,
41 in all, which takes the menu from 120 to 161 entries. No other shared component is created or changed.
The Inventory pages use the existing page group *Workspace*, theme templates and list.

**Access control:** no Inventory page carries an APEX authorization scheme. Access is checked in the database on
every query and action (see SECURITY.md), and URLs with record ids are checksum-protected (session state
protection).

Every page was opened by the crawl test (`t_inventory_crawl.js`) with 0 problems: 93 pages directly; page 40003
(Approval decision) opens only from an approval and is covered by the flow test.

Column key:
- **Mode:** Normal page or Modal Dialog.
- **Content:** main region types.
- **Buttons / Processes:** counts.

## 40000–40099: Home, scanning, approvals and work queues (6 pages)

| Page | Name | Mode | Content | Buttons | Processes |
|---|---|---|---|---|---|
| 40000 | Inventory | Normal | Static Content | 0 | 0 |
| 40001 | Scan and find | Normal | Static Content | 1 | 1 |
| 40002 | Approval inbox | Normal | Interactive Report, Static Content | 0 | 0 |
| 40003 | Approval decision | Modal Dialog | Static Content | 3 | 4 |
| 40004 | Pending work | Normal | Interactive Report, Static Content | 0 | 0 |
| 40005 | Inventory notifications | Normal | Interactive Report, Static Content | 1 | 1 |

## 40100–40199: Setup (items, brands, groups, barcodes, warehouses, locations, access, settings, AI readiness) (22 pages)

| Page | Name | Mode | Content | Buttons | Processes |
|---|---|---|---|---|---|
| 40100 | Inventory setup | Normal | Static Content | 0 | 0 |
| 40101 | Items | Normal | Interactive Report, Static Content | 1 | 0 |
| 40102 | Item | Modal Dialog | Form, Static Content | 3 | 3 |
| 40103 | Brands | Normal | Interactive Report, Static Content | 1 | 0 |
| 40104 | Brand | Modal Dialog | Form, Static Content | 3 | 3 |
| 40105 | Product groups | Normal | Interactive Report, Static Content | 1 | 0 |
| 40106 | Product group | Modal Dialog | Form, Static Content | 3 | 3 |
| 40107 | Item barcodes | Normal | Interactive Report, Static Content | 1 | 0 |
| 40108 | Item barcode | Modal Dialog | Form, Static Content | 3 | 3 |
| 40109 | Warehouses | Normal | Interactive Report, Static Content | 1 | 0 |
| 40110 | Warehouse | Modal Dialog | Form, Static Content | 4 | 5 |
| 40111 | Locations | Normal | Interactive Report, Static Content | 1 | 0 |
| 40112 | Location | Modal Dialog | Form, Static Content | 3 | 3 |
| 40113 | Item locations | Normal | Interactive Report, Static Content | 1 | 0 |
| 40114 | Item location | Modal Dialog | Form, Static Content | 4 | 3 |
| 40115 | Warehouse users | Normal | Interactive Report, Static Content | 1 | 0 |
| 40116 | Warehouse user | Modal Dialog | Form, Static Content | 3 | 4 |
| 40117 | Inventory access | Normal | Interactive Report, Static Content | 1 | 0 |
| 40118 | Inventory access | Modal Dialog | Form, Static Content | 3 | 5 |
| 40119 | Inventory settings | Normal | Interactive Report, Static Content | 1 | 1 |
| 40120 | Inventory settings | Modal Dialog | Form, Static Content | 3 | 3 |
| 40121 | Inventory AI readiness | Normal | Interactive Report, Static Content | 1 | 1 |

## 40200–40299: Stock enquiry (availability, ledger, batches, serials, expected, valuation) (10 pages)

| Page | Name | Mode | Content | Buttons | Processes |
|---|---|---|---|---|---|
| 40200 | Stock availability | Normal | Interactive Report, Static Content | 0 | 0 |
| 40201 | Item availability | Normal | Interactive Report, Static Content | 0 | 0 |
| 40202 | Stock by location | Normal | Interactive Report, Static Content | 0 | 0 |
| 40203 | Stock ledger | Normal | Interactive Report, Static Content | 0 | 0 |
| 40204 | Batches | Normal | Interactive Report, Static Content | 0 | 0 |
| 40205 | Batch | Normal | Interactive Report, Static Content | 3 | 3 |
| 40206 | Serial numbers | Normal | Interactive Report, Static Content | 0 | 0 |
| 40207 | Serial number | Normal | Interactive Report, Static Content | 1 | 2 |
| 40208 | Expected incoming | Normal | Interactive Report, Static Content | 0 | 0 |
| 40210 | Stock valuation | Normal | Interactive Report, Static Content | 1 | 0 |

## 40300–40399: Stock documents (all document types, lines, receiving a transfer) (20 pages)

| Page | Name | Mode | Content | Buttons | Processes |
|---|---|---|---|---|---|
| 40300 | Stock documents | Normal | Interactive Report, Static Content | 1 | 0 |
| 40301 | Stock document | Normal | Form, Interactive Report, Static Content | 13 | 10 |
| 40302 | Document line | Modal Dialog | Form, Static Content | 4 | 5 |
| 40303 | New stock document | Normal | Static Content | 1 | 2 |
| 40304 | Receive transfer | Modal Dialog | Static Content | 2 | 3 |
| 40310 | Opening stock | Normal | Interactive Report, Static Content | 1 | 0 |
| 40311 | Material receipts | Normal | Interactive Report, Static Content | 1 | 0 |
| 40312 | Goods receipts from Purchase | Normal | Interactive Report, Static Content | 0 | 0 |
| 40313 | Material issues | Normal | Interactive Report, Static Content | 1 | 0 |
| 40314 | Material returns | Normal | Interactive Report, Static Content | 1 | 0 |
| 40315 | Stock transfers | Normal | Interactive Report, Static Content | 1 | 0 |
| 40316 | Internal moves | Normal | Interactive Report, Static Content | 1 | 0 |
| 40317 | Stock adjustments | Normal | Interactive Report, Static Content | 1 | 0 |
| 40318 | Write-offs | Normal | Interactive Report, Static Content | 1 | 0 |
| 40319 | Damage and expiry movements | Normal | Interactive Report, Static Content | 1 | 0 |
| 40320 | Reclassifications | Normal | Interactive Report, Static Content | 1 | 0 |
| 40321 | Supplier returns | Normal | Interactive Report, Static Content | 1 | 0 |
| 40322 | Quality releases | Normal | Interactive Report, Static Content | 0 | 0 |
| 40323 | Cost adjustments | Normal | Interactive Report, Static Content | 1 | 0 |
| 40324 | Reversals | Normal | Interactive Report, Static Content | 0 | 0 |

## 40400–40499: Warehouse workbenches (receiving, putaway, picking, transfers, dispatch, material requests) (7 pages)

| Page | Name | Mode | Content | Buttons | Processes |
|---|---|---|---|---|---|
| 40400 | Receiving | Normal | Interactive Report, Static Content | 0 | 0 |
| 40401 | Putaway | Normal | Interactive Report, Static Content | 1 | 0 |
| 40402 | Picking | Normal | Interactive Report, Static Content | 0 | 0 |
| 40403 | Transfers | Normal | Interactive Report, Static Content | 1 | 0 |
| 40404 | Dispatch preparation | Normal | Interactive Report, Static Content | 0 | 0 |
| 40405 | Material requests | Normal | Interactive Report, Static Content | 1 | 0 |
| 40406 | Location contents | Normal | Interactive Report, Static Content | 0 | 0 |

## 40500–40599: Reservations (3 pages)

| Page | Name | Mode | Content | Buttons | Processes |
|---|---|---|---|---|---|
| 40500 | Reservations | Normal | Interactive Report, Static Content | 2 | 1 |
| 40501 | New reservation | Normal | Static Content | 1 | 2 |
| 40502 | Reservation | Normal | Interactive Report, Static Content | 5 | 6 |

## 40600–40699: Stock counting (5 pages)

| Page | Name | Mode | Content | Buttons | Processes |
|---|---|---|---|---|---|
| 40600 | Stock counts | Normal | Interactive Report, Static Content | 1 | 0 |
| 40601 | New stock count | Normal | Static Content | 1 | 2 |
| 40602 | Stock count | Normal | Interactive Report, Static Content | 7 | 4 |
| 40603 | Enter count | Modal Dialog | Static Content | 2 | 2 |
| 40604 | Add found item | Modal Dialog | Static Content | 2 | 2 |

## 40700–40799: Replenishment (2 pages)

| Page | Name | Mode | Content | Buttons | Processes |
|---|---|---|---|---|---|
| 40700 | Replenishment | Normal | Interactive Report, Static Content | 2 | 3 |
| 40701 | Recommendation | Modal Dialog | Static Content | 5 | 5 |

## 40800–40899: Purchase integration and historical reconciliation (3 pages)

| Page | Name | Mode | Content | Buttons | Processes |
|---|---|---|---|---|---|
| 40800 | Purchase integration | Normal | Interactive Report, Static Content | 2 | 2 |
| 40801 | Integration event | Modal Dialog | Static Content | 2 | 2 |
| 40802 | Bring a receipt into stock | Modal Dialog | Static Content | 2 | 2 |

## 40900–40999: Reports, analytics, audit and print (16 pages)

| Page | Name | Mode | Content | Buttons | Processes |
|---|---|---|---|---|---|
| 40900 | Inventory reports | Normal | Static Content | 0 | 0 |
| 40901 | Stock ageing | Normal | Interactive Report, Static Content | 0 | 0 |
| 40902 | Slow, non-moving and dead stock | Normal | Interactive Report, Static Content | 0 | 0 |
| 40903 | ABC analysis | Normal | Interactive Report, Static Content | 0 | 0 |
| 40904 | Stock turnover | Normal | Interactive Report, Static Content | 0 | 0 |
| 40905 | Inventory trends | Normal | Interactive Report, Static Content | 0 | 0 |
| 40906 | Expiry | Normal | Interactive Report, Static Content | 1 | 0 |
| 40907 | Exceptions and reconciliation | Normal | Interactive Report, Static Content | 0 | 1 |
| 40908 | Warehouse occupancy | Normal | Interactive Report, Static Content | 0 | 0 |
| 40909 | Transfer performance | Normal | Interactive Report, Static Content | 0 | 0 |
| 40910 | Stock in transit | Normal | Interactive Report, Static Content | 0 | 0 |
| 40911 | Finance value events | Normal | Interactive Report, Static Content | 0 | 0 |
| 40912 | Inventory document history | Normal | Interactive Report, Static Content | 0 | 0 |
| 40913 | Inventory audit trail | Normal | Interactive Report, Static Content | 0 | 0 |
| 40914 | Inventory KPI definitions | Normal | Static Content | 0 | 0 |
| 40950 | Inventory print | Normal | Static Content | 1 | 0 |

## Navigation Menu entries added (41)

| Seq | Parent | Entry | Page |
|---|---|---|---|
| 260 | (top level) | Inventory | 40000 |
| 10 | Inventory | Inventory home | 40000 |
| 12 | Inventory | Scan and find | 40001 |
| 14 | Inventory | Approval inbox | 40002 |
| 16 | Inventory | Pending work | 40004 |
| 18 | Inventory | Notifications | 40005 |
| 20 | Inventory | Stock availability | 40200 |
| 30 | Inventory | Stock documents | 40300 |
| 40 | Inventory | Receiving | 40400 |
| 41 | Inventory | Putaway | 40401 |
| 42 | Inventory | Picking | 40402 |
| 43 | Inventory | Transfers | 40403 |
| 44 | Inventory | Dispatch preparation | 40404 |
| 45 | Inventory | Material requests | 40405 |
| 50 | Inventory | Reservations | 40500 |
| 60 | Inventory | Stock counts | 40600 |
| 70 | Inventory | Replenishment | 40700 |
| 80 | Inventory | Purchase integration | 40800 |
| 90 | Inventory | Inventory setup | 40100 |
| 95 | Inventory | Reports and analytics | 40900 |
| 21 | Stock availability | Stock by location | 40202 |
| 22 | Stock availability | Stock ledger | 40203 |
| 23 | Stock availability | Expected incoming | 40208 |
| 24 | Stock availability | Stock valuation | 40210 |
| 25 | Stock availability | Batches and expiry | 40204 |
| 26 | Stock availability | Serial numbers | 40206 |
| 10 | Stock documents | Opening stock | 40310 |
| 11 | Stock documents | Material receipts | 40311 |
| 12 | Stock documents | Goods receipts from Purchase | 40312 |
| 13 | Stock documents | Material issues | 40313 |
| 14 | Stock documents | Material returns | 40314 |
| 15 | Stock documents | Stock transfers | 40315 |
| 16 | Stock documents | Internal moves | 40316 |
| 17 | Stock documents | Stock adjustments | 40317 |
| 18 | Stock documents | Write-offs | 40318 |
| 19 | Stock documents | Damage and expiry movements | 40319 |
| 20 | Stock documents | Reclassifications | 40320 |
| 21 | Stock documents | Supplier returns | 40321 |
| 22 | Stock documents | Quality releases | 40322 |
| 23 | Stock documents | Cost adjustments | 40323 |
| 24 | Stock documents | Reversals | 40324 |
