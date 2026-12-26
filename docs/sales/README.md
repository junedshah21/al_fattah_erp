# Al Fattah ERP — Sales & Distribution Management, SALES-DEV-1.0

This adds the Sales & Distribution module to the **existing** Application 165858 (workspace LABAIK, schema
WKSP_LABAIK).
- **Prerequisites:** Configuration (Phase 01), PURCHASE-DEV-1.1 and INVENTORY-DEV-1.2 must already be installed,
  **and the outstanding INVENTORY-DEV-1.2 hosted acceptance must be completed first** (INSTALLATION.md step 0).
- **What it replaces:** nothing. The application is extended in place. Three things get versions that add Sales
  and keep everything else:
  - page 2 (Modules);
  - the Navigation Menu;
  - the root-level module stylesheet `aferp-modules.css`.

**Status:**
- Developed and tested on local instances, including a full rehearsal on a replica of the hosted application.
  The replica was in the exact INVENTORY-DEV-1.2 state, and the rehearsal went through SQL Workshop and the App
  Builder UI. See TEST_RESULTS.md.
- **Not installed on apex.oracle.com.** The hosted application has not been changed. The owner installs with
  INSTALLATION.md.

## What it contains
- **Customers:**
  - domestic, export and SEZ customers, with GSTIN (check character validated) and PAN;
  - credit limit and days, risk class;
  - contacts, billing and shipping addresses (state = place of supply), documents;
  - approval lifecycle, hold and release, assignment history;
  - restriction of representatives to their own customers.
- **Sales organisation:** organisations, teams, representatives and partners (agents, brokers, dealers,
  distributors), territories, channels.
- **Pricing:**
  - price lists (standard, group, customer, promotional; per currency; dated; quantity breaks; minimum price);
  - price history, discount rules (the best rule applies; rules do not stack);
  - item tax data (HSN/SAC, GST rate, cess, minimum price).
- **Documents:**
  - enquiries with follow-ups;
  - quotations: revisions, approval, customer acceptance, partial conversion, and no conversion beyond the quoted
    quantity;
  - contracts and blanket orders: releases capped by quantity and value;
  - sales orders: approval, credit check, stock reservation, backorders, close.
- **Credit management:**
  - provisional exposure: open orders + dispatched not invoiced + posted invoices − credit notes + debit notes;
  - holds, override requests decided by a credit controller (never by the requester);
  - no receivable is ever shown as settled.
- **Fulfilment through the existing Inventory APIs:**
  - reservations, pick lists, packing, deliveries;
  - dispatch issues stock exactly once, and overselling is refused;
  - proof of delivery, reversal before invoicing.
- **Billing:**
  - GST tax invoices: CGST + SGST within the state, IGST between states, export and SEZ under LUT zero-rated, cess,
    HSN/SAC, line-wise rounding, round-off;
  - no invoicing beyond the dispatched quantity;
  - credit and debit notes; cancellation.
- **Returns:** authorisation, receipt into quarantine, inspection, credit note, with no excess return or credit.
- **E-invoice and e-way bill readiness:** validated development payloads, and manual recording of numbers obtained
  outside the system. No government API is called, and no IRN or e-way bill number is generated.
- **Commission and targets:** commission rules and approval (no self-approval); targets; a forecast that keeps
  pipeline and backlog apart from revenue.
- **Finance events:** idempotent events in the shared outbox. Nothing is posted to a ledger.
- **Reports and output:** revenue, GST summary, exposure ageing, sales register, margin by item, dispatch register, returns analysis, backlog; CSV/Excel export; printing
  through the shared print templates.
- **AI tools:** 12 read-only tools, status NOT_CONNECTED. No model is called.

| | Count |
|---|---|
| New tables | 52 + 2 installation control tables |
| Packages | 11 (AFD_SAL, _PRICE, _DOC, _FUL, _BILL, _RET, _COM, _FIN, _UI, _PRINT, _AI) |
| Views | 25 |
| Triggers | 43 guard + 94 audit/row-version |
| Shared objects changed | 5, all additive (OBJECT_INVENTORY.md, "Changes to shared objects") |
| APEX pages added | 118 (20000–20990); application total 308 → 426 |
| Pages replaced | 1 (page 2) |
| Navigation entries added | 21 (161 → 182) |
| Stylesheet | `aferp-modules.css`: every INVENTORY-DEV-1.2 line kept, 18 lines of Sales rules added |

## Files
| Path | What |
|---|---|
| `INSTALLATION.md` | the hosted installation guide (steps 0–13), with expected results and stop conditions |
| `TEST_RESULTS.md` | the actual test results, local and replica |
| `docs/ARCHITECTURE.md` | design, shared changes, lifecycles, pricing and tax, security, integrations |
| `docs/OBJECT_INVENTORY.md`, `docs/PAGE_INVENTORY.md` | every database object and every page (generated from the sources) |
| `docs/PRESERVATION.md`, `docs/ROLLBACK.md`, `docs/KNOWN_LIMITATIONS.md` | what is preserved and how it is proved; going back; limitations |
| `sql/S00 … S99` | database scripts: preflight, invalid-object baseline (S05), master extensions, tables, shared integration, packages and views, audit triggers, reference data, Inventory integration check, Finance events check, demo data, tests, verification, empty-install rollback |
| `sql/A05`, `A06`, `A07`, `A08` | read-only APEX preflight, preservation snapshot, target component ids, per-page diagnostic; `A08_REFERENCE_COMPONENTS.txt` lists the components of the repository build |
| `apex/APEX_COMPONENT_RETARGET.html` | offline generator of the component file for your own workspace and application |
| `apex/generator/` | its inputs (the genuine native component export of the reference application and the reference A07 output) and the command-line version |
| `apex/IMPORT_FILES.txt` | the files of the local (SQLcl) route |
| `static-files/` | `aferp-modules.css` and `.min.css` (root level, loaded by the application CSS File URLs) |
| `tests/` | browser and database test scripts (local QA instances only) |
| `SHA256SUMS.txt` | SHA-256 of every file |

No file contains a password, key or real personal data. All demo data is synthetic.
