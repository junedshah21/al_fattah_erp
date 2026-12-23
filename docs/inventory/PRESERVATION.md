# Preservation of Application 165858 and its data (INVENTORY-DEV-1.2)

## Rules followed
- **The application stays.** Application 165858 is never deleted, replaced or reinstalled.
- **Import method:** the Inventory pages are added with **App Builder → Import → Replace Application Components**,
  using a component file that contains only:
  - the 94 Inventory pages (40000–40950);
  - page 2 (Modules), with its regions kept by name;
  - the Navigation Menu list.
- **No destructive SQL:** the installation scripts I10–I60 execute no DROP, TRUNCATE or DELETE (checked by
  searching the files).
  - The Inventory package code contains five DELETEs. They run only when a user changes a draft Inventory
    document, and remove that draft's own lines and source links.
  - I99 is the one script that removes anything. It is used only on request, and removes Inventory objects only
    while they hold no data.
- **Objects of other applications are left alone (1.1):** the schema may contain invalid objects that do not
  belong to the ERP. I05 records them once, before any change. The scripts never compile, change or drop them;
  they compile invalid `AFD_` objects only. After every script, the invalid-object gate accepts only those recorded
  objects. It stops on a newly invalid object, an invalid `AFD_` object, or an `AFD_` object that depends on an
  invalid object. In the HOSTSIM4 clean room the 12 seeded objects kept their status, last DDL time and error
  count through the whole installation (TEST_RESULTS.md, section 0).
- **Additive database changes only:**
  - new `AFD_INV_*` objects;
  - new nullable or defaulted columns on three shared masters;
  - insert-if-missing reference rows;
  - reviewed replacements of shared packages (module-aware, backward compatible; Purchase regression P80
    passes after them).
- **No duplicate masters:** existing document types STOCK_TRANSFER and STOCK_ADJUSTMENT are reused as they
  are, and no second item, warehouse or unit table is created.

## How preservation is checked
| Check | Tool | Where it runs |
|---|---|---|
| Configuration/Purchase pages unchanged before import | A05 (signature of each of the 213 pages outside 40000–49999 except page 2, one documented earlier build of page 9000 accepted; navigation entry count, page 2 edit check); A08 per-component detail | hosted, read only |
| Every page, shared component and table fingerprinted before and after | A06 (35 APEX, 214 PAGE, 97 DATA lines) | hosted, read only |
| No existing row changed | `tests/preservation/clean_room_row_compare.sql` (row-by-row on the pre-existing columns) | local replica (needs a DBA account) |

## Results
### Hosted simulation HOSTSIM (SQL Workshop + App Builder UI, local replica of apex.oracle.com)
**Before and after the App Builder import**, A06 differed in:
- `PAGE|2`;
- `APEX_APPLICATION_LISTS` and `APEX_APPLICATION_LIST_ENTRIES` (120 → 161 navigation entries);
- `APEX_APPLICATIONS` (import details);
- the snapshot time.

All 213 other PAGE lines and all other APEX lines were identical. That run's snapshots had no DATA lines, because
of a defect in A06, found and fixed in this release; see TEST_RESULTS.md.

The other checks on HOSTSIM:

| Check | Result |
|---|---|
| Re-import of the same file (fixed A06, 346 lines including 97 DATA) | identical before and after: the import is idempotent and changes no data |
| Deliberately broken component file (error inside page 2, after its removal step) | App Builder refused it with the PL/SQL error; A06 identical before and after, page 2 intact, 308 pages: the failed import rolled back completely |
| Final file, imported after the page-text correction | APEX and PAGE lines identical to the previous state. DATA lines differed only by documents created through the UI in the Purchase and Inventory browser flows run between the two snapshots. |

### Clean room (HOSTSIM3: Phase 01 baseline + PURCHASE-DEV-1.1 with demo data → Inventory I10–I50)
Comparing all 97 tables before and after:
- **existing rows changed or removed: 0 in every table**;
- **93 tables** identical;
- **AFD_ITEMS, AFD_STORAGE_LOCATIONS, AFD_WAREHOUSES:** identical on all pre-existing columns (only new columns
  added);
- **rows added:**
  - `AFD_AI_TOOLS` +12 (Inventory AI tools, NOT_CONNECTED);
  - `AFD_CFG_DOCUMENT_TYPES` +17 (STOCK_TRANSFER and STOCK_ADJUSTMENT already existed and are reused);
  - `AFD_SCHEMA_COMPONENTS` +2 (INVENTORY, INVENTORY_PURCHASE_LINK);
  - `AFD_AUDIT_TRAIL` +1 (insert of the company's Inventory settings).
- **Purchase events from before the install:** unchanged (still PENDING); no stock was created for them.

### Local development application 165858
A06 before the APEX import (after the database install) compared with after it:
- differed in `APEX_APPLICATION_LISTS`, `APEX_APPLICATION_LIST_ENTRIES` (125 → 166 entries over both lists) and
  `PAGE|2`;
- everything else identical.

Regression on the Configuration and Purchase pages after the import:
- Purchase crawl: 95 pages, 0 problems;
- Configuration pages: 87 opened, 0 problems, 0 JS errors;
- Purchase browser flow: 24 of 24.
