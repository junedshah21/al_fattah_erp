# Al Fattah ERP — Inventory & Warehouse Management, INVENTORY-DEV-1.2

This adds the Inventory module to the **existing** Application 165858 (workspace LABAIK, schema WKSP_LABAIK).
- **Prerequisites:** Configuration (Phase 01) and PURCHASE-DEV-1.1 must already be installed.
- **What it replaces:** nothing. The application is extended in place. Only page 2 (Modules) and the Navigation
  Menu are replaced with versions that include Inventory.

**Status:**
- Developed and tested on a local replica, including a full hosted simulation through SQL Workshop and the App
  Builder UI (see TEST_RESULTS.md).
- **Not yet installed on apex.oracle.com.** Follow INSTALLATION.md.

**Changes in 1.2** (APEX stage only; the database scripts are byte-identical to INVENTORY-DEV-1.1, so an
installation whose database steps are done continues at the APEX preflight; see APEX_PREFLIGHT_DIAGNOSIS.md):
- **Page check page by page.** The 1.1 preflight stopped on the hosted application with the page signature
  493424924757. The difference is page 9000 of the Configuration Development 1.1 build (header text), not an
  edit. A05 now compares each of the 213 pages, accepts exactly that documented earlier build, and stops on any
  other difference.
- **Read-only per-page diagnostic** `sql/A08_PAGE_DIAGNOSTIC_READ_ONLY.sql`, with the reference components.
- **Stylesheet.** Inventory pages use the module stylesheet loaded by the application-level CSS File URLs (the
  root-level `aferp-modules.css`, as on the hosted application) instead of their own link to `css/`; A05 checks
  that it is loaded and contains the Inventory rules.

**Changes in 1.1** (supersedes INVENTORY-DEV-1.0; the APEX files are unchanged):
- **Invalid objects of other applications are allowed.** I00 lists and classifies every invalid object. The new
  I05 records the pre-existing unrelated ones once. After every script, a gate stops on any newly invalid object,
  any invalid ERP (AFD_) object, or any ERP object that depends on an invalid object. The installation never
  compiles or changes objects of other applications.
- **Landed cost fix:** cost layers are matched to a Purchase receipt line by their stock movement, not by line id
  alone (see KNOWN_LIMITATIONS.md, "Fixed in INVENTORY-DEV-1.1").
- **I99 fix:** the empty-install rollback no longer stops halfway.

## What it contains
- **Masters:** stock settings on the existing items, brands, product groups, multiple barcodes, warehouse
  hierarchy (zones, aisles, racks, bins; receiving, quarantine, dispatch and transit areas), default item
  locations, warehouse users.
- **Stock engine:** ledger-based. Statuses: available, quarantine, rejected, damaged, blocked, expired, in
  transit. Free / reserved / allocated / expected quantities. Negative stock off by default, row locking and
  idempotent posting.
- **Costing:** moving average or FIFO per company; landed cost adjustments; batches with expiry and FEFO;
  serial numbers.
- **19 stock document types** with submit / approve / post / cancel / reverse, approval rules by type and value,
  and no self-approval unless allowed.
- **Purchase integration:** receipts, inspections, returns, reversals and landed costs move stock in the same
  transaction, exactly once. Historical receipts are brought in only by explicit, audited reconciliation.
- **Warehouse workbenches:** receiving, putaway, picking, transfers with dispatch and partial receipt, material
  requests, location contents. They work on mobile (390 px) and in dark mode, with scan by camera
  (BarcodeDetector) or keyboard.
- **Reservations API** for Sales and other modules. **Stock counts:** blind or guided, recounts, approved
  variances.
- **Replenishment:** recommendations that become *draft* requisitions or transfers. Inventory never creates a
  purchase order.
- **Reports:** valuation, ageing, slow / non-moving / dead stock, ABC, turnover, trends, expiry, occupancy,
  transfer performance, in transit, exceptions and reconciliation, audit. CSV/Excel export and printing.
- **Finance:** value events only. Nothing is posted to a ledger.
- **AI tools:** 12 read-only tools, not connected to any AI service.

| | Count |
|---|---|
| New tables | 23 |
| Columns added to shared masters | 29: 19 (items), 7 (locations), 3 (warehouses) |
| Packages | 9 |
| Views | 41 |
| Triggers | 21 guard + 28 audit + 1 integration |
| APEX pages added | 94 (40000–40950); application total 214 → 308 |
| Pages modified | 1 (page 2) |
| Navigation entries added | 41 (120 → 161) |

## Files
| Path | What |
|---|---|
| `INSTALLATION.md` | the 15-step hosted installation guide, with expected results and stop conditions |
| `TEST_RESULTS.md` | the actual test results |
| `APEX_PREFLIGHT_DIAGNOSIS.md` | why the 1.1 preflight stopped on the hosted application, with the evidence |
| `sql/I00 … I99` | database scripts: preflight, invalid-object baseline (I05), master extensions, tables, shared integration, packages and views, audit triggers, reference data, Purchase integration, demo data, tests, verification, empty-install rollback |
| `sql/A05`, `A06`, `A07`, `A08` | read-only APEX preflight, preservation snapshot, target component ids, per-page diagnostic; `A08_REFERENCE_COMPONENTS.txt` lists the components of the repository build |
| `apex/APEX_COMPONENT_RETARGET.html` | offline generator of the component file for your own workspace and application |
| `apex/generator/` | its inputs (genuine native component export of the reference application, reference A07 output) and the command-line version |
| `apex/IMPORT_FILES.txt` | files of the local (SQLcl) route |
| `static-files/` | `aferp-modules.css` and `.min.css` (root level, loaded by the application CSS File URLs) |
| `docs/` | ARCHITECTURE (with ERD), FLOWS, PAGE_INVENTORY, INTEGRATION, SECURITY, PRESERVATION, KPI_DEFINITIONS, KNOWN_LIMITATIONS |
| `tests/` | browser and database tests (local QA instances only) |
| `SHA256SUMS.txt` | SHA-256 of every file |
| `AL_FATTAH_INVENTORY_INVENTORY-DEV-1.2.zip` | everything above plus the full generated APEXlang application |

## Cost
No paid service is used or required: no paid Oracle option, AI, API, email or payment service. Everything runs on
the existing hosted workspace.
