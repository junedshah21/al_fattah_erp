# Preservation of Application 165858 and its data (SALES-DEV-1.0)

## Rules followed
- **Application:** Application 165858 is extended, never replaced. No separate Sales application exists.
- **Pages:**
  - the import adds the 118 Sales pages (20000–20990);
  - it replaces only page 2 (Modules) and the Navigation Menu;
  - the 307 other pages, including page 9000 in its Development 1.1 build, are not in the component file and do not
    change.
- **Application settings:** application attributes, authentication, authorization schemes, the theme and the
  application CSS/JS File URLs are not imported.
- **Static files:** the only changed static file is the root-level `aferp-modules.css`. Its new content keeps every
  line of the INVENTORY-DEV-1.2 file (the packager checks this) and adds 18 lines of Sales rules.
- **Database:**
  - no table, column or row of Configuration, Purchase or Inventory is dropped, truncated or updated;
  - the shared changes are additive: a capability superset, module-aware AFD_CORE/AFD_AI, and inserted reference
    rows. They are listed in ARCHITECTURE.md section 2 and OBJECT_INVENTORY.md;
  - legacy `SALES_*` tables are listed by S00 and never read, changed or reused;
  - no object of another application is compiled, changed or dropped. The invalid-object gate records the unrelated
    invalid objects (S05) and stops only on new or ERP-related ones.
- **Interfaces:** Inventory is called only through its existing APIs (checked by S50). There is no second ledger:
  stock is never stored in Sales tables.

## How preservation is checked
| Check | What it proves | Where |
|---|---|---|
| A05 (read only) | every page outside 20000–29999 except page 2 equals the repository build, page by page (page 9000: the documented earlier build); navigation and page 2 not edited; module stylesheet | hosted, before and after |
| A08 (read only) | the same per page, for ten component kinds, with the differing components named | hosted, before and after |
| A06 (read only) | fingerprints of application settings, shared components, every page outside 20000–29999 and every table except AFD_SAL_* | hosted, before and after |
| Row-level comparison (`tests/preservation/clean_room_row_compare.sql`) | no existing row changed or removed, table by table, on the columns that existed before | local replica only (needs a DBA account) |
| Purchase P80, Inventory I80/I90, browser crawls and flows of Purchase, Inventory and Configuration | the existing modules still work | replica and local |

## Results

### Replica of the hosted application (HOSTSIM, application 865858; SQL Workshop and App Builder UI)
**Starting state:**
- restored exactly from a Data Pump export taken in the INVENTORY-DEV-1.2 state. After the restore, A06 was identical
  to the snapshot taken before it, and the same 12 unrelated invalid objects were present;
- 308 pages, navigation 161 entries, page 9000 Development 1.1 build, root-level stylesheet 8,875 / 7,739 bytes;
- Inventory A08: 307 matching pages and 1 earlier build;
- three synthetic legacy tables, SALES_CUSTOMERS, SALES_ORDERS and SALES_ORDER_LINES, were added to model the hosted
  schema's legacy `SALES_*` tables.

| Check | Result |
|---|---|
| A08 after the import | `SUMMARY\|pages 426\|match 425\|match an earlier build 1\|differ 0\|missing 0\|…\|edited in App Builder (LAST_UPDATED_ON set) 0` |
| A05 after the import | `Sales pages already present: 118 (upgrade)`, all checks OK, page 9000 INFO, `RESULT: ready …` |
| A06 before / after (471 lines each) | differing lines: `SNAPSHOT`, `APEX\|APEX_APPLICATIONS` (file version raised by the stylesheet step), `APEX\|APEX_APPLICATION_LISTS`, `APEX\|APEX_APPLICATION_LIST_ENTRIES` (166 → 187), `PAGE\|2`, and 35 `DATA` lines, each with rows added only (S40 reference data and the S60 demo). All 307 other `PAGE` lines and the three legacy `SALES_*` lines are identical |
| Row-level comparison against the pre-installation copy (123 tables) | **existing rows changed or removed: 0 in every table**; 88 tables identical; 35 tables with rows added only |
| Purchase P80 / Inventory I80 / Inventory I90 after Sales | 173 passed, 0 failed / 187 passed, 0 failed / `RESULT: Inventory database layer verified.` |
| Unrelated invalid objects | the same 12 before and after; never compiled or changed |

**APEX side effect observed in the stylesheet step:** saving a static file in App Builder raises the application's file
version and resets its checksum salt. The application export shows it as `p_files_version` and
`p_checksum_salt_last_reset_dt`. The same happened on a local copy (965858) when only the static file was saved,
so it is APEX's behaviour for that action. The component import itself changed neither value.

### Local development application 165858
- **A05:** all checks OK, page check without any earlier build: `RESULT: ready for the Sales APEX import.`
- **A08:** `match 426`, 0 differ.
- **Inventory A08 of INVENTORY-DEV-1.2** on the same application: the 307 Configuration, Purchase and Inventory pages
  match; only page 2 differs, and the 118 Sales pages are reported as not in that build. This proves the Sales build
  changes no page outside its range except page 2.
