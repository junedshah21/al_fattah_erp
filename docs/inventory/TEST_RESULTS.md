# INVENTORY-DEV-1.0 — test results

Every result below was produced by running the named test; nothing is estimated or copied from a plan.

**Environment.** All runs used a **local replica**: Oracle Database 23ai Free, APEX 26.2.0 and ORDS in one
container. Hosted conditions were simulated with:
- separate workspaces and schemas;
- **SQL Workshop → SQL Scripts** in the browser (`tests/e2e/sqlworkshop.js`) for every hosted script;
- the **App Builder UI** (`tests/e2e/t_appbuilder_import.js`) for every import.

**Not executed on apex.oracle.com (APEX 26.2.2).** That run is the owner's, following INSTALLATION.md.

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
