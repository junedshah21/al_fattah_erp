# ERP-DEV-2.0 — actual test results

Every result below was produced on local instances (Oracle Database 23ai Free, APEX 26.2, ORDS). Nothing was run on
apex.oracle.com, and the hosted application was not modified.

| Instance | What it is |
|---|---|
| Development | workspace LABAIK, Application 165858, the development build (506 pages) |
| Replica | workspace HOSTSIM, Application 865858. It holds the **SALES-DEV-1.0 state of the hosted application** (426 pages, Sales demo company AFSDEMO, Purchase demo company AFPDEMO, 12 planted unrelated invalid objects). It is upgraded with exactly the owner's route: SQL Workshop (in a browser) and App Builder. |

Status labels used in the final report: implemented, locally tested, hosted-simulation tested (replica), hosted
verified (not yet: the owner runs INSTALLATION.md), owner accepted (not yet).

## 1. Baseline verification of the replica (read only, before any change)

| Check | Result |
|---|---|
| Page count by module | Configuration/platform 113, Sales 118, Purchase 101, Inventory 94: **426** |
| Database | 1,022 AFD objects; 0 Finance objects; 240 Sales objects; 0 invalid AFD objects |
| SALES-DEV-1.0 A08 (the Sales release's own diagnostic) | `SUMMARY|pages 426|match 425|match an earlier build 1|differ 0|missing 0|not in the repository build 0|Sales pages not installed yet 0|edited in App Builder (LAST_UPDATED_ON set) 0` (page 9000 is the documented Configuration 1.1 build) |
| ERP-DEV-2.0 A05 before the database scripts | all 426 pages checked page by page: `404 with the same signature in both releases; 21 in the SALES-DEV-1.0 version; 1 of a documented earlier build`; navigation 182 / 5. The 4 STOP lines say exactly what is still missing at that point: the Finance packages, the F05 baseline and the stylesheet. |
| ERP-DEV-2.0 A08 before | `SUMMARY|pages 426|match 402|match an earlier build 24|differ 0|missing 0|…|ERP-DEV-2.0 pages not installed yet 80|…` |
| Backups before the first installation | APEX export of 865858 (6.6 MB); Data Pump export of the schema; a copy of every table (180) for the row-level comparison |

## 2. Installation rehearsal on the replica (SQL Workshop and App Builder, in a browser)

### First rehearsal
- Every database script was Complete with 0 errors, and the APEX import succeeded.
- The row-level comparison found that F10 filled the new ledger columns with **two** UPDATE statements, so each of the
  4 existing accounts was stamped and audited twice.
- F10 was changed to one statement.
- The replica was then restored and the whole route repeated.

### Restore between the rehearsals
1. Data Pump import of the pre-installation export.
2. The application export was imported again.
3. The 12 legacy objects were back as the only invalid objects.
4. The SALES-DEV-1.0 A06 was identical to the snapshot taken before the first rehearsal.
5. The row-level comparison showed every table identical to the pre-installation copy.

### Second rehearsal (final scripts)

| Step | Result |
|---|---|
| A06 before (SQL Workshop) | 641 lines, `END|snapshot complete` (36 s) |
| F00 preflight | Complete, 0 errors; the 12 legacy objects listed as unrelated |
| Negative: F10 not retargeted to the schema | refused: `ORA-20001: Wrong parsing schema.` and `ORA-20004 … baseline is not recorded`; nothing changed (1,264 objects, 11 account columns, no baseline tables) |
| Negative: F10 before F05 | refused: `ORA-20004 F10: the invalid-object baseline is not recorded.` (×4) and gate `ORA-20005`; nothing changed |
| F05, F10, F20, F30, F31, F35, F40, F50, F90 | every script Complete, With Errors 0 (statements 4, 7, 47, 12, 68, 54, 4, 2, 1); every gate `OK - invalid objects now: 12; in the baseline: 12 of 12`; F10 `existing accounts given an account type and normal balance from their class: 4`; F50 `RESULT: the source interface read by Finance is present. Nothing was posted.`; F90 `RESULT: Finance database layer verified.` with `companies with Finance active: 0`, `posted journals: 0`. Total time 1 min 48 s. |
| Second run of F05 … F90 | all Complete, 0 errors; F10 updated **0** accounts; the baseline was kept; F90 verified |
| A05 before the stylesheet | single STOP: the stylesheet lacks the rules of this release |
| Stylesheet replaced in App Builder (root level) | 18,431 bytes; APEX generated the .min file (15,782 bytes) |
| A05 after the stylesheet | `RESULT: ready for the ERP-DEV-2.0 APEX import.` |
| A07 via SQL Workshop | 3,768 lines (11 DETAIL lines) |
| Offline generator page (`t_retarget_html.js`) | 4/4:<br>• incomplete paste refused<br>• file generated<br>• sha256 shown equals the file<br>• 0 network requests, 0 page errors<br>Report: 13 templates present with the same ids; 290 pages in the file: 80 new, 210 replaced, each `all kept by name`; Navigation Bar 5 → 6 (1 added, 0 removed); Navigation Menu 182 → 230 (48 added, 0 removed); 393 references rewritten; 6,734 components created |
| App Builder import of the generated file (4.1 MB) | `Application components successfully imported.` (33 s) |
| After the import | 506 pages; A08 `SUMMARY|pages 506|match 504|match an earlier build 2|differ 0|missing 0|not in the repository build 0|ERP-DEV-2.0 pages not installed yet 0|edited in App Builder (LAST_UPDATED_ON set) 0` (page 9000 and the documented App Builder page-0 template); A05 `ready`, `80 (re-run after the import, or an upgrade)`, `21 already in this release's version`; F90 verified |

**Found during the first rehearsal: page 0.**
- App Builder gives the global page the theme's default page template, because the native component export names
  none. The reference build has none.
- The global page is never shown by itself, so this has no visible effect.
- A08 now accepts exactly that value, with its reason (it differs in the PAGE attributes only). The generator refuses
  any other difference.

## 3. Preservation evidence (second rehearsal)

**A06 before / after** (641 lines each). Lines that differ:
- `APEX_APPLICATIONS`: only `FILES_VERSION`, raised by the stylesheet step;
- `APEX_APPLICATION_LISTS` and `APEX_APPLICATION_LIST_ENTRIES` (187 → 236 entries);
- `PAGE|0` and `PAGE|8010` … `PAGE|8200` (21 pages: the global page and the breadcrumbs of the platform pages);
- `DATA|AFD_ACCOUNT_REFS` (4 → 4), `AFD_AUDIT_TRAIL` (2,002 → 2,006), `AFD_CFG_DOCUMENT_TYPES` (52 → 58) and
  `AFD_SCHEMA_COMPONENTS` (7 → 8).

Every other line is identical: the 405 other PAGE lines, including all 118 Sales pages, and every other table.

**Row-level comparison with the pre-installation copy** (180 tables):
- 176 tables identical.
- `AFD_AUDIT_TRAIL`, `AFD_CFG_DOCUMENT_TYPES` and `AFD_SCHEMA_COMPONENTS`: rows added only.
- `AFD_ACCOUNT_REFS`, 4 rows: the only pre-existing columns that changed are `UPDATED_BY`, `UPDATED_AT` and
  `ROW_VERSION` (1 → 2), set by the row trigger. 4 audit entries were recorded. Code, name, class, status, company
  and creation stamps are unchanged, and the new ledger columns are filled from the class.

## 4. Database tests

Replica rows were run after the upgrade, as the replica schema. Development rows were run on LABAIK.

| Suite | Replica 865858 | Development 165858 |
|---|---|---|
| P80 Purchase | `SUMMARY: 173 passed, 0 failed (all test data rolled back)` | see FINANCIAL_TEST_RESULTS.md |
| I80 Inventory | `SUMMARY: 187 passed, 0 failed (all test data rolled back)` (the earlier replica discrepancy came from INVENTORY-DEV-1.0 package bodies on a stale replica schema; this replica carries the current bodies) | see FINANCIAL_TEST_RESULTS.md |
| S80 Sales | `SUMMARY: 161 passed, 0 failed (all test data rolled back)` | see FINANCIAL_TEST_RESULTS.md |
| F80 Finance | `SUMMARY: 138 passed, 0 failed, 3 skipped (all test data rolled back)`. Skipped: no Sales COGS events or Sales invoices in company 1 and no supplier invoices in company 2 of this replica. | see FINANCIAL_TEST_RESULTS.md |
| B80 Business Intelligence | `B80 SUMMARY: 70 passed, 0 failed` | see FINANCIAL_TEST_RESULTS.md |
| H80 Assistant | `H80 SUMMARY: 59 passed, 0 failed` (the test's application id set to 865858; with 165858 the one check that counts help links against that application fails on the replica, as expected) | H80 59/0 |
| H82 Page guides | `H82 SUMMARY: 101 passed, 0 failed` (application id set to 865858) | H82 101/0 |
| apex_retarget.js unit tests | 12 passed, 0 failed (new: detail list over several lines) | — |

## 5. Browser tests on the upgraded replica (Playwright, Chromium)

| Test | Result |
|---|---|
| Finance flow (`t_finance_flow.js`, new fixture company) | `SUMMARY: 25 passed, 0 failed`, including page 50502 (a warning waived with a reason; an empty reason refused) |
| Finance crawl | `62 of 67 Finance pages opened, 0 with problems, 5 not reached`. All 5 are record and dialog pages that the flow opens: 50012, 50103, 50502, 50603 and 50604. |
| Finance flow again, after the test-helper correction below (new fixture company) | `SUMMARY: 25 passed, 0 failed` |
| Business Intelligence (`t_bi.js`: Sales and Executive for AFSDEMO, Purchase/Inventory/Configuration for AFPDEMO, Finance and Executive for the Finance fixture) | `SUMMARY: 13 passed, 0 failed`. Every monthly table has 12 rows, and every table total equals the database figure (expected values from `bi_expect.sql` taken just before the run). Drill-downs open Customer 360 and the Profit and loss of the chosen month. Dark-theme chart colours. |
| Help Centre and assistant (`t_help.js`) | `SUMMARY: 18 passed, 0 failed` |
| Global interface (`t_ui.js`) | `SUMMARY: 20 passed, 0 failed`:<br>• functional menu groups, active entry, breadcrumbs<br>• compact page and dialog forms<br>• page-entry motion, report skeleton, navigation progress bar (hidden until the browser leaves the page)<br>• dark theme<br>• 390 px phone layout of 30021, 50801, 20400, 40200, 60000 and 70100<br>• page timings<br>• no JavaScript errors |
| Configuration crawl | `87 Configuration pages opened, 0 with problems, 0 JavaScript errors` |
| Purchase crawl | `97 Purchase pages opened, 0 with problems` |
| Inventory crawl | `93 Inventory pages opened, 0 with problems` |
| Sales crawl | `106 of 118 Sales pages opened, 0 with problems, 12 not reached` (the same 12 record pages as at SALES-DEV-1.0; the Sales flow opens them) |
| Sales flow | first run 16/2, see below; after the correction `SUMMARY: 25 passed, 0 failed` |
| Purchase flow | first run 1/1, see below; after the correction `SUMMARY: 24 passed, 0 failed; JS errors 0` |
| Inventory flow | first run 8/1 (step 9 skipped: it needs the goods receipt of the Purchase flow); after the correction `SUMMARY: 10 passed, 0 failed` |

**Found by the first flow runs: a calendar covering dialog buttons.** Fixed in the tests.
- What failed: the Sales step "Record proof of delivery" and the Purchase step "Add line" stopped because the dialog's
  button did nothing.
- Cause:
  - the test helper presses Tab after typing a value;
  - in the new compact dialog layouts, Tab can land in a date field whose calendar opens on focus (standard APEX
    date picker);
  - APEX draws that calendar in the top window, over the dialog's button bar, so the mouse click went to the calendar.

  This was found by locating the element under the click point: a calendar cell of the dialog's own date field.
- Not a server or data defect. A programmatic click submitted the dialog normally, and pages 20515 and 30032 behave
  as before.
- Fix: the shared helper now closes an open calendar with Escape, as a person does, before going on. The Finance
  flow already did this.
- What a user sees: someone who tabs into such a date field sees the calendar and closes it or picks a date. This is
  the same APEX behaviour as before; the compact layout only changes where the calendar appears.

## 6. Company isolation (two users, two companies; local QA copy 965858 built from this release)
The two-user tests need a QA copy that admits two synthetic accounts (`make_qa_multiuser_copy.py`). It was rebuilt
from the ERP-DEV-2.0 build (506 pages) and imported locally as 965858.

| Test | Result |
|---|---|
| `t_purchase_isolation.js` | `SUMMARY: 17 passed, 0 failed` |
| `t_inventory_isolation.js` | `SUMMARY: 28 passed, 0 failed` |
| `t_sales_isolation.js` | `SUMMARY: 40 passed, 0 failed` |
| Finance isolation (F80 section 10, replica and development) | another company's user gets no statement figures, no journals, no ledger lines and no bank reconciliation (ORA-20100) |

## 7. Finance concurrency on the upgraded replica (real parallel sessions)
`tests/db/fin_concurrency.sh affdb WKSP_HOSTSIM <password file>`: `SUMMARY: 9 passed, 0 failed`. It left the
fixture company T_FINCONC_* in the replica, which is a test schema.
- 20 events processed by two sessions: each posted once.
- A failing handler leaves no journal.
- The same voucher, allocation, recurring journal and depreciation run by two sessions take effect once.
- Afterwards every journal balances, the trial balance is zero, and the subledgers equal their control accounts.

## 8. Restricted pages and help
H82 checks that Help documents every page except pages protected by their own authorization scheme. A protected
page gets no guide, no A to Z entry and no search link. This build has no such page (`INFO pages protected by their
own authorization scheme: 0`, H82 101/0 on development).

## 9. Not tested / limits
- **apex.oracle.com:** nothing was run there. The owner's run of INSTALLATION.md is the hosted verification.
- **Browsers:** other browsers than Chromium, and screen readers.
- **Statutory content:** tax and statutory outputs have had no professional review. Nothing is filed and no
  e-invoice or e-way bill number is generated (payloads only).
- **Real payments and banking:** none. Bank statements are imported from synthetic files.
- **Replica fidelity:** the replica is built from the SALES-DEV-1.0 package and the demo data, not from a copy of the
  hosted data. The owner's A08 and A05 before the upgrade show whether the hosted pages match (step 3 of
  INSTALLATION.md).
