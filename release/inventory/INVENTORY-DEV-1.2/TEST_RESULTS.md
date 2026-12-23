# INVENTORY-DEV-1.2 — test results

Every result below was produced by running the named test; nothing is estimated or copied from a plan.

INVENTORY-DEV-1.2 changes only the APEX stage:
- the A05 page check, now page by page;
- the new per-page diagnostic A08;
- the Inventory pages' stylesheet link, removed in favour of the application-level CSS File URLs.

Its database scripts are byte-identical to INVENTORY-DEV-1.1. Section A has the 1.2 runs. Section 0 has the 1.1
runs. Sections 1 to 5 are the INVENTORY-DEV-1.0 runs. All are from 2026-12-23.

**Environment.** All runs used a **local replica**: Oracle Database 23ai Free, APEX 26.2.0 and ORDS in one
container. Hosted conditions were simulated with:
- separate workspaces and schemas;
- **SQL Workshop → SQL Scripts** in the browser (`tests/e2e/sqlworkshop.js`) for every hosted script;
- the **App Builder UI** (`tests/e2e/t_appbuilder_import.js`) for every import.

**Not executed on apex.oracle.com (APEX 26.2.2).** That run is the owner's, following INSTALLATION.md.

## A. INVENTORY-DEV-1.2: APEX preflight and stylesheet (2026-12-23)
The diagnosis and its evidence are in `docs/APEX_PREFLIGHT_DIAGNOSIS.md`.

### A.1 Reproducing the hosted A05 result
| Check | Result |
|---|---|
| Configuration Development 1.1 build (commit c49104a), built and imported into a throwaway local application | 112 Configuration and platform pages, signature **261605851242** (= hosted); compared page by page with the current build, only page 9000 differs (Header region) |
| Text change alone (page 9000, `DEVICE SETTINGS` → `DEFERRED`) | page hash changes by exactly 1362691867 (= hosted difference) |
| A08 comparison of the Development 1.1 build with the current build, all ten component kinds | identical on all pages except 2 (excluded; it differs in every build) and 9000 (regions only) |
| Hosted-like replica (HOSTSIM, application 865858, restored to its pre-Inventory state) | Page 9000 has the Development 1.1 text. Root-level `aferp-modules.css` was uploaded through App Builder, and APEX generated `aferp-modules.min.css` at **7,739 bytes**, as hosted. No `css/aferp-modules` files. The application CSS File URLs load `#APP_FILES#aferp-modules#MIN#.css`. 214 pages, none with LAST_UPDATED_ON, navigation 120 |
| INVENTORY-DEV-1.1 A05 on the replica | `INFO  … (except page 2): 213, signature 493424924757 (repository: 213, 492062232890)`, `STOP  Configuration/platform/Purchase pages differ …`, `RESULT: 1 blocking difference(s)`: the hosted output |

### A.2 New A05 and A08 on the hosted-like replica, before the import
| Check | Result |
|---|---|
| A05 (SQL*Plus) | `INFO  page 9000 (App settings): Configuration Development 1.1 build (commit c49104a) …`; Configuration 112, signature 261605851242 (repository 260243159375; with the documented earlier build 261605851242); Purchase 101, 231819073515 (= repository); `OK    … match the repository build, page by page (1 page(s) of a documented earlier build …)`; navigation, page 2, templates, database layer, invalid-object gate OK; `aferp-modules.css is identical to static-files/aferp-modules.css of this release (8875 bytes)`; `OK    module stylesheet …`; `RESULT: ready for the Inventory APEX import.` |
| A08 (SQL*Plus) | `SUMMARY\|pages 214\|match 212\|match an earlier build 2\|differ 0\|missing 0\|not in the repository build 0\|Inventory pages not installed yet 94\|edited in App Builder (LAST_UPDATED_ON set) 0`, i.e. page 9000 (Development 1.1) and page 2 (PURCHASE-DEV-1.1) are earlier builds |

### A.3 Negative tests (replica, each change reverted, then the replica re-imported to restore it exactly)
| Change | A05 | A08 |
|---|---|---|
| N1 Configuration page 1000, Header text edited | `STOP  page 1000 (Configuration) differs from the repository build (signature 2532332899, repository 286911757)`, 1 blocking difference | `PAGE\|1000\|DIFFERS\|SIG,REG`, the edited region listed with its text `<h1>Configuration (edited)</h1>` |
| N2 page 9000 edited to a third text | `STOP  page 9000 (App settings) differs … (… repository 2254101711, earlier build 3616793578)` | `DIFFERS\|SIG,REG`, both expectations printed |
| N3 application CSS File URLs without aferp-modules | `STOP  module stylesheet: the application CSS File URLs do not load aferp-modules …` | `UI\|CSS\|` shows only the base stylesheet |
| N4 `aferp-modules.min.css` without the Inventory rules | `STOP  module stylesheet: the aferp-modules file … lacks the Inventory rules …` | `FILE\|aferp-modules.min.css\|31\|…` |
| After reverting | `RESULT: ready …` | `RESULT: every page matches …` |

LAST_UPDATED_ON stayed set on pages 1000 and 9000 after N1 and N2. The replica was therefore re-imported and
the root-level stylesheet uploaded again. A05 and A08 then gave output identical to A.2.

### A.4 Owner path on the replica: A06, A07, offline generator, App Builder import
| Step | Result |
|---|---|
| A06 before | 349 lines, `END\|snapshot complete` |
| A07 | 447 lines, `AFTARGET\|1` … `END\|447` |
| New reference export (SQLcl export-components of the rebuilt local 165858) | identical to INVENTORY-DEV-1.1 except the 94 removed page-level stylesheet links (`p_css_file_urls`), 15 branch ids that APEX regenerates on every import, and the export date; reference A07 identical |
| `APEX_COMPONENT_RETARGET.html` of the release (`tests/e2e/t_retarget_html.js`, with the replica's A07) | 4 passed, 0 failed. Incomplete paste refused without a file. Component file 1,189,843 bytes, with 0 `p_css_file_urls`. Its sha256 equals the one shown on the page. 0 network requests, 0 page errors. Report: `Theme templates used: 11, all present in the target with the same ids`; `Pages: 95 in the file; 94 new (40000 .. 40950); 1 replaced` (page 2, 2 regions kept); `List "Navigation Menu": … (120 entries now, 161 after import; 41 added, 0 removed)` |
| App Builder import (`tests/e2e/t_appbuilder_import.js`) | "Import Application Components", header workspace/application/version read, confirmation names 865858 only, `Application components successfully imported.` (15 s) |
| After the import | 308 pages, 0 with LAST_UPDATED_ON. Navigation 161. The application CSS File URLs and the root-level files are unchanged (8,875 / 7,739 bytes) |
| A05 after (SQL*Plus, and SQL Workshop → SQL Scripts: Complete, 1 statement, With Errors 0, same content) | `Inventory pages already present: 94 (upgrade)`, all checks OK, page 9000 INFO as before, `RESULT: ready for the Inventory APEX import.` |
| A08 after (SQL*Plus, and SQL Workshop: Complete, 1 statement, With Errors 0, same content) | `SUMMARY\|pages 308\|match 307\|match an earlier build 1\|differ 0\|missing 0\|…\|Inventory pages not installed yet 0\|edited … 0`. All 94 Inventory pages and the new page 2 match the repository build after the App Builder import. |
| A06 before/after (349 lines each) | only `SNAPSHOT`, `PAGE\|2`, `APEX\|APEX_APPLICATION_LISTS` and `APEX\|APEX_APPLICATION_LIST_ENTRIES` (125 → 166) differ; every Configuration and Purchase page line and every DATA line is identical |

### A.5 Browser tests on the replica after the import
| Test | Result |
|---|---|
| `t_inventory_crawl.js`, extended in 1.2: every stylesheet request must succeed, and the module stylesheet must be applied with its Inventory rule on every page | 93 Inventory pages, 0 problems. `INFO module stylesheet with the Inventory rules: files/static/aferp-modules.min.css (209 page loads)`: the root-level file, through the application CSS File URLs |
| `t_purchase_flow.js` | 24 passed, 0 failed, 0 JS errors |
| `t_inventory_flow.js` | 10 passed, 0 failed |
| Purchase pages (probe) | their page-level link `css/aferp-modules.min.css?v=pur1` gets 404 (`net::ERR_ABORTED`), but the module rules are applied from the root-level file. Unchanged Purchase behaviour, see the diagnosis, section 4 |

Some sign-in attempts after the replica was re-imported timed out (`#P9999_USERNAME` not reached). Cause: the shared sign-in
helper filled the form as soon as the HTML was parsed, before APEX had bound the Sign in button. The helpers now
wait for the page load (`purlib.js`, `t_inventory_crawl.js`, `t_purchase_crawl.js`). All results above are from
runs after that change.

### A.6 Local main application 165858 (repository build, rebuilt)
| Check | Result |
|---|---|
| Rebuild | Inventory pages, page 2, navigation, application.apx with theme.apx, static files. The application CSS File URLs now include `#APP_FILES#aferp-modules#MIN#.css`; root-level and `css/` copies of the module stylesheet; 0 Inventory pages with a page-level stylesheet link |
| A05 | all OK, page check without any earlier build; `RESULT: ready …` |
| A08 | `match 308`, 0 differ |
| I90 | `RESULT: Inventory database layer verified.` (gate OK) |
| `t_purchase_flow.js` / `t_inventory_flow.js` | 24/0 (0 JS errors) / 10/0 |
| `t_inventory_crawl.js` / `t_purchase_crawl.js` | 94 Inventory pages, 0 problems (module stylesheet from the root-level file on every page) / 95 Purchase pages, 0 problems |

Found while rebuilding: importing `application.apx` alone, without `theme.apx`, left the user interface without its
theme. The sign-in page then failed with "Error processing request". Importing both together fixed it.
`apex/IMPORT_FILES.txt` lists them together. This concerns the local SQLcl route only. The hosted route imports
no application attributes.

### A.7 Release files
| Check | Result |
|---|---|
| Database scripts I00–I99 | generated and compared by the packager: 13 scripts byte-identical to INVENTORY-DEV-1.1 |
| A05 and A08 expected values | generated by `tools/afgen/inventory_apex_expect.py` from the reference outputs. The packager checks that A08 covers all 308 generated pages and that A05's 213 page signatures equal A08's |
| A05, A08 and the generator page in the release | identical to the files tested above (apart from the application id set for the replica) |
| A06, A07, `aferp-modules.css` | byte-identical to INVENTORY-DEV-1.1 (the stylesheet now at `static-files/aferp-modules.css`, root level) |
| Generator unit tests (`tools/apex-retarget/test_apex_retarget.js`) | 11 passed, 0 failed |

## 0. INVENTORY-DEV-1.1: invalid-object baseline and gate (2026-12-23)
Test fixture: 12 invalid objects that do not belong to the ERP, created in the schema before the installation.
They cover these types: 3 views, 1 of them on AFD_ITEMS; 2 procedures; 2 functions; a package whose body is
invalid; a package whose specification and body are invalid; a trigger; a type. One valid unrelated view was
added as well.

### 0.1 Clean room HOSTSIM4 (Phase 01 + PURCHASE-DEV-1.1 with demo data + the 12 objects), SQL*Plus
| Check | Result |
|---|---|
| I10 run before I05 | refused: `ORA-20004 I10: the invalid-object baseline is not recorded`; nothing changed (no new column on AFD_ITEMS) |
| I00 | lists the 12 objects as `INFO  unrelated invalid object`, the view on AFD_ITEMS marked `[it uses ERP objects]`; `Invalid objects: 12 (unrelated: 12; invalid ERP objects: 0; needed by ERP objects: 0); list fingerprint 25525889912` |
| I05 while a test ERP procedure called an unrelated valid procedure that calls the invalid package body | refused: `STOP  ERP objects depend on the invalid object PACKAGE BODY XK_LEGACY_UTIL`, `ORA-20006 Baseline not recorded`; 0 rows recorded (indirect dependency found) |
| I05 after removing the two test procedures | `Baseline recorded: 12 …; list fingerprint 25525889912` (same as I00), `BEFORE_INSTALL` |
| I10, I20, I30, I31, I35, I40, I50, I60 | 0 errors each; every gate `OK - invalid objects now: 12; in the baseline: 12 of 12` |
| I90 | gate OK; `RESULT: Inventory database layer verified.` |
| I80 / P80 | 183 passed, 0 failed / 166 passed, 0 failed. After the landed-cost fix (0.4), the extended I80 gives 187/0 here; on the old code it gives 185/2 |
| The 12 objects after the installation | same status (INVALID), same last DDL time and same error count as recorded: none was compiled or changed; the valid unrelated view is still valid |
| A06 before/after, DATA lines | differences only in the documented tables: AFD_AI_TOOLS, AFD_AUDIT_TRAIL, AFD_CFG_DOCUMENT_TYPES, AFD_ITEMS, AFD_SCHEMA_COMPONENTS, AFD_STORAGE_LOCATIONS, AFD_WAREHOUSES; the fixture's own table unchanged |
| Newly invalid unrelated view after the baseline | I35 re-run: `STOP  newly invalid object (not in the baseline)`, `ORA-20005`; I90 `ERROR invalid-object gate`; I05 re-run compares and stops (baseline unchanged) |
| Newly invalid unrelated view on AFD_ITEMS | `STOP  newly invalid object …` with the instruction to compile it in Object Browser |
| Invalid ERP object (test procedure AFD_ZZ_TEST_BROKEN) | I90: `ERROR invalid AFD objects: 1` and `STOP  invalid ERP object`; 2 checks failed |
| ERP object depending on a baseline object (test procedure calling the package with the invalid body) | I50 re-run: `STOP  ERP objects depend on the invalid object PACKAGE BODY XK_LEGACY_UTIL (in the baseline, but ERP objects need it)`, `ORA-20005` |
| Valid unrelated view on AFD_APPROVAL_INBOX_V, then I30 re-run (re-creates that view) | the view stayed valid; gate OK |
| After removing the test objects | I90 gate OK, `RESULT: Inventory database layer verified.`; I05 re-run `GATE  I05: OK` |

### 0.2 Hosted simulation HOSTSIM, application 865858, SQL Workshop (the same 12 objects added)
| Check | Result |
|---|---|
| I10 before I05 | 49 statements: 47 with errors (46 `ORA-20004` refusals, 1 gate `ORA-20005`); the 2 that ran are the schema check and the AFD-only recompile; no ALTER executed |
| I00 | 2/2 statements; 12 unrelated, 0 ERP, 0 needed by ERP; fingerprint 25525889912 |
| I05 | 4/4; 12 recorded, fingerprint 25525889912, `EXISTING_INSTALL` (Inventory 1.0 already present in this copy) |
| I10, I20, I30, I31, I35, I40, I50 | 49/49, 54/54, 15/15, 84/84, 32/32, 4/4, 6/6 statements, With Errors 0; every gate OK 12 of 12 |
| I90 | gate OK; `RESULT: Inventory database layer verified.` |
| A05 | `GATE  A05: OK`, `OK    invalid-object gate …`, `RESULT: ready for the Inventory APEX import.` |
| After the landed-cost fix | I31 84/84, I80 **187 passed, 0 failed**, P80 **166 passed, 0 failed**, I90 verified, A05 ready (all SQL Workshop) |
| Browser | `t_purchase_flow.js` 24 passed, 0 failed, 0 JavaScript errors; `t_inventory_flow.js` 10 passed, 0 failed (step 9 included); `t_inventory_crawl.js` 93 pages, 0 problems |

### 0.3 Rollback and reinstall: HOSTSIM5 (Phase 01 + Purchase without demo data + the 12 objects)
| Check | Result |
|---|---|
| I05 … I50, I90 | 0 errors; gates OK 12 of 12 |
| I99 as in 1.0 | failed: `ORA-04098 trigger AFD_INV_SETTINGS_AUD is invalid` (packages dropped before the triggers that call them) |
| I99 fixed (drops the Inventory tables' own triggers first) | `Inventory database objects removed.`: 0 AFD_INV objects (baseline tables included), 0 invalid AFD objects, the 12 objects untouched, Purchase valid; I00 afterwards: same fingerprint 25525889912 |
| Reinstall I05 … I90 | new baseline `BEFORE_INSTALL`; gates OK; verified |
| I80 after reinstall | **182 passed, 1 failed**: `landed cost added to the stock value of the receipt [504.5438 + 46.75]`, which exposed the defect in 0.4. After the fix: 183/0, then 187/0 with the extended suite |
| Concurrency `tests/db/inv_concurrency.sh` | **8 passed, 0 failed** |

### 0.4 Landed cost with overlapping Purchase and Inventory line ids (defect found and fixed)
After the rollback and reinstall, the Inventory line-id sequence restarted low. The Purchase receipt line ids are
low too in a schema without Purchase demo data. A landed cost looked up cost layers by line id alone, so it
also counted a native Inventory layer that had the same id: it capitalised 24.5438 instead of 46.75. The fix in
`AFD_INV_PUR.landed` and in the revaluation of `AFD_INV_STOCK` accepts a layer only when its ledger movement came
from Purchase with that receipt line. The new I80 section "Landed cost with overlapping Purchase and Inventory
line ids" stages the overlap on purpose: it gives a native receipt line the id of a receipt line, then issues 1
unit and allocates a landed cost of 12.

| Code | Result of the new section |
|---|---|
| INVENTORY-DEV-1.0 packages (HOSTSIM4 before I31 of 1.1) | FAIL `11 added, expected 6 (1 of 2 on hand)`; FAIL the native layer was revalued; suite 185/2 |
| INVENTORY-DEV-1.1 packages | 4 of 4 PASS; suite **187 passed, 0 failed** |

### 0.5 Local main application 165858 (WKSP_LABAIK, 0 invalid objects)
| Check | Result |
|---|---|
| I00, I05 | 0 invalid objects; baseline of 0 recorded (`EXISTING_INSTALL`) |
| I10 … I50, I90 | 0 errors, every gate OK, verified |
| I80 / P80 | **187 passed, 0 failed** / **173 passed, 0 failed** |
| Browser | `t_purchase_flow.js` 24/0 (0 JavaScript errors), `t_inventory_flow.js` 10/0, `t_inventory_crawl.js` 94 pages, 0 problems |

Earlier in this session, two browser runs failed at sign-in. ORDS had stopped at the session's two-hour
background limit, and the first run after the restart timed out during warm-up. Both runs were repeated
after the restart; the results above are the repeated runs.

### 0.6 Release files
| Check | Result |
|---|---|
| `t_retarget_html.js` on the 1.1 generator page | **4 passed, 0 failed** (offline, all network blocked) |
| Generator unit tests | **11 passed, 0 failed** |
| Release SQL = tested scripts | byte-identical (I00 … I99, A05) |
| APEX inputs, CSS, A06, A07 compared with INVENTORY-DEV-1.0 | byte-identical |
| DROP / TRUNCATE / DELETE in I05 … I60 | none; the package code has the same 5 DELETEs as 1.0, on draft lines only |

## 1. Development: local main application 165858 (workspace LABAIK)
| Test | Result |
|---|---|
| Database scripts I10–I60 (SQL*Plus) | 0 errors; I90 `RESULT: Inventory database layer verified.` |
| I80 functional tests (all rolled back) | **183 passed, 0 failed** |
| Purchase regression P80 after Inventory (SQL*Plus) | **173 passed, 0 failed** (re-run after the last change: 173/0) |
| APEX import (SQLcl, Inventory pages + page 2 + navigation + static files) | Import successful; **308 pages** (94 Inventory, 101 Purchase); navigation 161 entries |
| Inventory crawl `t_inventory_crawl.js` | **93 pages opened, 0 problems** (40003 is reached only from an approval and is covered by the flow) |
| Inventory browser flow `t_inventory_flow.js` | **10 passed, 0 failed** |
| Purchase crawl after Inventory | 95 pages, 0 problems |
| Configuration pages after Inventory | 87 opened, 0 problems, 0 JavaScript errors |
| Purchase browser flow `t_purchase_flow.js` | **24 passed, 0 failed**, 0 JavaScript errors |
| Ledger reconciliation (AFPDEMO, AFPQAN, AFPQAS) | reconciled: true for all three |
| Screenshots (40000, 40201 dark at 390 px, 40914) | checked visually, layout correct |
| Generator unit tests `tools/apex-retarget/test_apex_retarget.js` | **11 passed, 0 failed** |

The flow test covers these steps:

| Step | What it covers |
|---|---|
| 1 | adjustment with approval |
| 2 | material issue with print and reversal |
| 3 | transfer with partial receipt (4 then 6) |
| 4 | item count with variance approval |
| 5 | reservation allocate and release |
| 6 | scan by barcode |
| 7 | CSV export |
| 8 | 7 pages at 390 px in dark mode, camera control present |
| 9 | Purchase receipt waiting for a batch, completed and posted in Inventory |

### Multi-user isolation (QA copy 965858)
`t_inventory_isolation.js` uses two real users on two companies (AFPQAN, AFPQAS) and runs **28 checks: 28
passed, 0 failed**. It covers lists, details, barcodes, actions, hand-made URLs and self-granted access.

### Concurrency (HOSTSIM2 schema)
`tests/db/inv_concurrency.sh` uses real parallel database sessions: **8 passed, 0 failed**. Its four scenarios:
1. two sessions each issue 7 of 10 in stock: exactly one succeeds, and stock never goes negative;
2. two sessions post the same document: it is posted once;
3. two documents lock the same items in opposite line order: no deadlock, both post;
4. a posting fails half way: nothing of it remains.

## 2. Local acceptance: SQL Workshop install (HOSTSIM2 workspace)
| Test | Result |
|---|---|
| I10–I50, I90 in SQL Workshop | every script Complete, With Errors 0; I90 verified |
| I80 in SQL Workshop | 183 passed, 0 failed |
| P80 in SQL Workshop | 166 passed, 0 failed (the 7 application-session checks need SQL*Plus; see section 5) |

## 3. Hosted simulation: workspace HOSTSIM, application 865858 (alias AL-FATTAH-DEV, 214 pages)
Application 865858 was imported through App Builder as a copy of the hosted application: Configuration and
PURCHASE-DEV-1.1, 214 pages, 120 navigation entries. The guide's steps were followed in order on 2026-12-23.

| Step | File / tool | Result |
|---|---|---|
| 1 Safety export | App Builder export | `f865858.sql`, 3.86 MB |
| 2 Preflight | I00 (SQL Workshop) | OK; Purchase present; 0 Inventory objects; 0 invalid; 8 Purchase events stay HISTORICAL |
| 3 Before snapshot | A06 | 214 PAGE lines, END present (DATA lines missing: defect, see section 5) |
| 4 Database scripts | I10 46/46, I20 51/51, I30 13/13, I31 82/82, I35 30/30, I40 2/2 statements | all Complete, **With Errors 0** |
| 5 Purchase integration | I50 4/4 | Complete, With Errors 0 |
| 6 Demo data | I60 2/2 | Complete, With Errors 0; demo loaded for AFPDEMO |
| 7 Verification | I90 | `RESULT: Inventory database layer verified.` (23/23 tables, 9/9 bodies, 41/41 views, 21/21 + 28/28 triggers, 19 document types, 12 AI tools, 0 able to change stock, NOT_CONNECTED) |
| 7 Extra | I80 in SQL Workshop | **183 passed, 0 failed** |
| 7 Extra | P80 in SQL Workshop | **166 passed, 0 failed** (after the fix in section 5) |
| 8 Static files | `t_appbuilder_static_css.js` (replace mode, App Builder editor) | both files replaced; SHA-256 of the stored files equals the release files (8,875 and 7,044 bytes) |
| 9 APEX preflight | A05 | `RESULT: ready for the Inventory APEX import.` (101 Purchase pages; 213 pages, signature 492062232890 = repository; 120 navigation entries, not edited; page 2 not edited) |
| 9 Target ids | A07 | complete output with END line |
| 10 Offline generation | `t_retarget_html.js` (HTML opened from disk, all network blocked) | **4 passed, 0 failed**: incomplete paste refused without a file; file generated; page sha256 = downloaded file; 0 network requests, 0 page errors. Report: 95 pages (94 new, page 2 replaced with regions kept), navigation 120 → 161, 173 references rewritten, 2,244 ids offset |
| 11 App Builder import | `t_appbuilder_import.js` | header read (workspace id, application 865858, version 2026.04.07); `Application components successfully imported.` (11 s) |
| 12 Page count | dictionary | **308 pages** (94 Inventory, 101 Purchase); navigation **161** |
| 13 After comparison | A06 | changed only: PAGE 2, navigation list and entries, application header, snapshot time. All other 213 PAGE lines and all other APEX lines identical |
| Re-import of the same file | A06 before/after (346 lines incl. 97 DATA) | **identical**: idempotent, no data change |
| Failed import | deliberately broken file (error inside page 2 after its removal step) | App Builder refused it (PLS-00302); A06 **identical**, page 2 intact, 308 pages: rolled back completely |
| 14 Inventory testing | `t_inventory_crawl.js` | **93 pages, 0 problems** (before and after the final file) |
| 14 Inventory testing | `t_inventory_flow.js` | **10 passed, 0 failed** |
| 15 Purchase-to-Inventory | `t_purchase_flow.js` | **24 passed, 0 failed**, 0 JavaScript errors |
| 15 Purchase-to-Inventory | `t_inventory_flow.js` step 9 | IGR-2026-00001 created from the Purchase receipt, completed with a batch and posted |
| After all flows | reconciliation, objects | company 1 reconciled: true (all differences 0); invalid objects 0; integration events DONE 3, NOT_APPLICABLE 3 |
| Final file (after the page-text correction in section 5) | generate → import → A06 → crawl | 4/4, import PASS, APEX and PAGE lines unchanged, crawl 93/0 |
| Released generator = tested file | release `apex/APEX_COMPONENT_RETARGET.html` (4/4) and `apex/generator/apex_retarget.js` with the same A07 | byte-identical to the imported file when given the same random id offset (614677132421); the release SQL scripts are byte-identical to the scripts run in these tests |

## 4. Clean-room data preservation (schema HOSTSIM3)
Sequence: new schema → Phase 01 baseline (01, 02, 03) → PURCHASE-DEV-1.1 (P00–P40, P60 demo, P90 verified) →
copy of all 97 tables → Inventory I00, I10–I50, I90 → row-by-row comparison
(`tests/preservation/clean_room_row_compare.sql`).

| Check | Result |
|---|---|
| Every script | 0 error lines; P90 and I90 verified |
| Existing rows changed or removed | **0 in all 97 tables** |
| Tables identical | 93 (AFD_ITEMS, AFD_STORAGE_LOCATIONS, AFD_WAREHOUSES identical on all pre-existing columns) |
| Rows added | AFD_AI_TOOLS +12, AFD_CFG_DOCUMENT_TYPES +17, AFD_SCHEMA_COMPONENTS +2, AFD_AUDIT_TRAIL +1 |
| Purchase events from before the install | unchanged (PENDING); no stock created |

## 5. Problems found by these tests and fixed in this release
| Found by | Problem | Fix | Re-test |
|---|---|---|---|
| P80 in SQL Workshop (HOSTSIM) | suite aborted after 165 checks: `ORA-20987 Access to session state is disabled`; SQL Workshop already runs inside an APEX session, so the test's own application session was refused | the application-session section is skipped when already inside an APEX session (reported as INFO) | SQL Workshop 166/0; SQL*Plus 173/0 (section still runs) |
| HOSTSIM A06 | no DATA lines in SQL Workshop: `USER` is APEX_PUBLIC_USER there, not the schema, so no table matched | uses `current_schema`; stops with an error if no table was fingerprinted (Inventory and Purchase copies) | 97 DATA lines in SQL Workshop |
| `t_appbuilder_static_css.js` | could only upload new files; Inventory has to replace the Purchase-era files | replace mode (`AF_AB_REPLACE=yes`) | both files replaced, SHA-256 equal |
| Review of pages 40800 and 40802 | said a historical receipt is "posted to stock now"; the code creates a **draft** receipt | texts corrected; reference export regenerated (only those three texts differ) | crawl 93/0 on HOSTSIM with the final file |
| Earlier, flow and crawl development (see commit history) | page conditions using subqueries, grid layout on 40301, a time-zone display item on 40120 | fixed before these runs | crawl 93/0 |

During development, a defect in the count test (not the application) created count 41 and adjustment
CVA-2026-00001 (−10) in the local demo company. The posting was correctly refused by the allocated-stock rule.
Both were cancelled through the API with a reason, leaving an audit trail.
