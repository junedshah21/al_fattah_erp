# SALES-DEV-1.0 — test results

Every result below was actually executed. **Nothing was run on apex.oracle.com**: the hosted application 165858
has not been changed, and hosted verification is the owner's (INSTALLATION.md). Two kinds of local instance were
used:

| Instance | What it is |
|---|---|
| **Local development** | Oracle Database 23ai Free, APEX 26.2.0, ORDS; application 165858 in workspace LABAIK (schema WKSP_LABAIK), built from the repository; QA copy 965858 for the two-user tests |
| **Replica of the hosted application (HOSTSIM)** | application 865858 in workspace HOSTSIM (schema WKSP_HOSTSIM), same instance. Put into the exact INVENTORY-DEV-1.2 hosted state: 308 pages, page 9000 in its Development 1.1 build, root-level stylesheet 8,875 bytes, navigation 161 entries, the 12 unrelated invalid objects of the hosted schema, and 3 synthetic legacy tables SALES_CUSTOMERS, SALES_ORDERS and SALES_ORDER_LINES. Driven like the owner will: SQL Workshop (script upload and run) and the App Builder UI (static file and component import) |

The hosted instance runs APEX 26.2.2, the local one 26.2.0. The component file uses the export format version
2026.04.07 of both.

## 1. Database

| Test | Instance | Result |
|---|---|---|
| S80 functional tests (W1–W10 workflows, pricing, GST, customer lifecycle, representative and company isolation, tamper protection, direct package calls, print, AI tools, escaping, e-invoice and e-way bill readiness) | local; replica (SQL*Plus, after the browser tests) | `SUMMARY: 161 passed, 0 failed (all test data rolled back)` on both |
| S80, earlier version with 153 checks (before the 8 e-way bill checks; the package code is unchanged since) | replica, via SQL Workshop during the rehearsal | `SUMMARY: 153 passed, 0 failed` |
| S90 verification | local, replica | `RESULT: Sales database layer verified.`: 52/52 tables, 11/11 package bodies, 25/25 views, 43/43 guard triggers, 94/94 audit triggers, 13/13 document types, 12 AI tools (0 writable, NOT_CONNECTED), 2 component registrations, 0 triggers on legacy tables |
| Concurrency (`tests/db/sal_concurrency.sh`, real parallel sessions): competing dispatches, double dispatch, double invoicing, double posting, competing quotation conversions, failure part way through a dispatch, reconciliation | replica schema HOSTSIM2 (disposable) | `SUMMARY: 10 passed, 0 failed` |
| Page SQL check (`tests/db/check_page_sql.py`): every SQL and PL/SQL fragment of the 118 Sales pages parsed against the schema | local | 708 fragments, 0 failed |
| Purchase P80 after Sales | local; replica | `173 passed, 0 failed`; `173 passed, 0 failed` |
| Inventory I80 after Sales | local; replica | `187 passed, 0 failed`; `187 passed, 0 failed` |
| Inventory I90 after Sales | local; replica | `RESULT: Inventory database layer verified.` |

## 2. Installation rehearsal on the replica (SQL Workshop and App Builder)

| Step | Result |
|---|---|
| Backup | APEX export of 865858 and a Data Pump export of the schema before Sales |
| Inventory A08 baseline | 307 match, 1 earlier build (page 9000), 0 differ |
| Deliberate failure: S10 not retargeted to the schema | refused (`Wrong parsing schema` and the baseline refusal); 0 tables created; nothing changed |
| Deliberate failure: S10 before S05 | `ORA-20004 … Run S05_INVALID_OBJECT_BASELINE.sql first` (×3) and gate `ORA-20005`; nothing changed |
| First installation S00–S55 | passed. It exposed two S99 defects (see "Defects found and fixed"); after the fixes S99 removed every Sales object |
| Restore from the Data Pump export, then a fresh installation | A06 identical to the snapshot before the first installation; the same 12 invalid objects |
| S00 … S60 via SQL Workshop (statements 2, 4, 6, 92, 8, 94, 98, 4, 2, 2, 4) | every script Complete, With Errors 0, every gate OK. S00 listed the 3 legacy tables; S05 recorded 12 objects; S60 `Synthetic Sales demo loaded for AFSDEMO: 5 orders.` |
| Second run of S05 … S60 | all passed; every row count identical; S60 `already present; nothing loaded.` |
| S99 with data present | refused with ORA-20003; nothing changed |
| A05 before the stylesheet step | single STOP: module stylesheet lacks the Sales rules |
| Stylesheet replaced in App Builder (Static Application Files, root level) | 10,305 bytes; APEX generated the .min file (9,041 bytes) |
| A05 after the stylesheet step | `RESULT: ready for the Sales APEX import.` |
| A07 via SQL Workshop | passed; output pasted into the offline page |
| Offline retarget page (`APEX_COMPONENT_RETARGET.html`, browser test `t_retarget_html.js`) | 4/4 checks: 12 templates present with the same ids; 118 new pages and page 2 replaced (its 2 regions kept); navigation 161 → 182 (21 added, 0 removed); 179 references rewritten; 2,859 components created |
| App Builder import of the generated file | `Application components successfully imported.` |
| After the import | 426 pages (118 Sales, 0 edited); navigation 182; A05 `Sales pages already present: 118 (upgrade)`, ready; A08 `pages 426, match 425, match an earlier build 1 (page 9000), differ 0` |
| A06 before / after | see PRESERVATION.md: only page 2, the navigation, the file version of the stylesheet step, and added rows differ |
| Row-level comparison with the pre-installation copy (123 tables) | existing rows changed or removed: **0** in every table; 88 tables identical; 35 with rows added only |
| Negative check of the page gate (throwaway copy 765861 of the pre-Sales application; one region changed on page 1000 and one on page 40000) | A05 `STOP page 1000 (Configuration) differs …`, `STOP page 40000 (Inventory) differs …`, `RESULT: 2 blocking difference(s). Do not import`; A08 names both pages with `DIFFERS\|SIG,REG`. The copy was then removed |
| Local SQLcl route (`apex import` with the files of IMPORT_FILES.txt, absolute paths) on throwaway copy 765860 | Import successful; 426 pages; navigation 182; A08 425 + 1 earlier; A05 ready. The copy was then removed |

## 3. Browser tests (Playwright, Chromium)

| Test | Local development 165858 | Replica 865858 (after the rehearsal installation) |
|---|---|---|
| `t_sales_flow.js`: customer to credit note, enquiry, contract release, pick list, credit request segregation, debit note, forecast vs revenue, CSV export, mobile 390 px in dark colour scheme | 25 passed, 0 failed | 25 passed, 0 failed |
| `t_sales_crawl.js`: every Sales page reachable from the menu and links; error regions, ORA/PLS text, JS errors, stylesheet with the Sales rules | 106 of 118 opened, 0 with problems, 12 not reached | 106 of 118 opened, 0 with problems, 12 not reached; stylesheet with the Sales and Inventory rules on every load |
| `t_sales_isolation.js`: two synthetic users in two companies, one a restricted representative; 40 checks: no other company's data on any list, report or setup page; representative restriction; company select lists; another company's records refused by link and print URL; tampered select-list value refused; no setup, pricing or credit access for a representative; no self-approval | 40 passed, 0 failed (QA copy 965858) | not run (it needs the QA multi-user copy) |
| `t_inventory_crawl.js` | 94 Inventory pages opened, 0 with problems | 93 opened, 0 with problems. Page 40003 (approval decision dialog) opens only from a pending Inventory approval; the replica had 0 pending Inventory approvals (local: 2) |
| `t_purchase_crawl.js` | 95 Purchase pages opened, 0 with problems | 97 Purchase pages opened, 0 with problems (2 more than locally: dialogs 30047 and 30049, linked from evaluation data present only on the replica) |
| `t_purchase_flow.js` | 24 passed, 0 failed; 0 JS errors | 24 passed, 0 failed; 0 JS errors |
| `t_inventory_flow.js` | 10 passed, 0 failed | 10 passed, 0 failed |
| `t_purchase_isolation.js` / `t_inventory_isolation.js` | 17 passed, 0 failed / 28 passed, 0 failed (QA copy 965858) | not run |
| `t_config_crawl.js`: every non-modal Configuration and platform page below 20000 | 87 pages opened, 0 with problems, 0 JS errors | 87 pages opened, 0 with problems, 0 JS errors |

**The 12 Sales pages the crawl cannot reach** are dialogs and pages opened only from a document in a particular
state: 20105, 20305, 20315, 20503, 20513–20517, 20612, 20702, 20705. `t_sales_flow.js` opens 20305, 20315, 20503,
20513, 20514, 20515, 20517, 20612 and 20702 in their workflow. Of the other three:
- 20516 (record e-way bill) calls `AFD_SAL_BILL.ewaybill_record`, and 20705 (receive part of a return) calls
  `AFD_SAL_RET.return_receive`. S80 tests both procedures, but neither page was opened by a browser test;
- 20105 (customer document download) was not opened by a browser test either.

The local results of the Purchase, Inventory and Configuration browser tests come from the regression run after
the Sales build. The Sales crawl was repeated after the fix of page 20407 (see below).

## 4. Preservation (local development application)
- **Inventory A08 of INVENTORY-DEV-1.2, on the application with Sales:** the 307 Configuration, Purchase and
  Inventory pages match; only page 2 differs; the 118 Sales pages are reported as not in that build.
- **Sales A05:** ready. **Sales A08:** 426 of 426 match.

## 5. Defects found and fixed during this testing
| Defect | Found by | Fix |
|---|---|---|
| Create button of page 20202 shown to a restricted representative (the guard refused the write) | two-user browser test | every Create, Save and Remove button (103) is shown only to users with the capability of the table's guard |
| Credit exposure page 20407 failed for the whole company when one customer's currency had no exchange rate | Sales crawl | the page lists that customer with a note; the credit check itself still refuses (S80 checks both) |
| S99 left 8 tables (customers ↔ price lists foreign-key cycle) | replica rehearsal | S99 drops the foreign keys between Sales tables first |
| S99 could not compile after an interrupted run (static delete from a dropped table) | replica rehearsal | dynamic delete; S99 runs again cleanly |
| S80 check "Finance events written once" failed on the replica (160 passed, 1 failed): it counted outbox events of any module whose document id equalled the test invoice id, and acknowledged Purchase events with the same number existed there. A defect of the test, not of Sales | S80 on the replica after the browser tests | the check counts only the events of that Sales invoice (module SALES, type SALES_INVOICE); 161 passed, 0 failed on both instances |
| The e-way bill recording procedure had no automated test | review of the unreached pages | 8 S80 checks: validation failure without vehicle or distance, no recording before a valid payload, malformed number, future date, direct write refused, manual recording, delivery locked afterwards |

## 6. Test data
- **Replica:** the local replica keeps the rehearsal state: Sales installed, demo company AFSDEMO, and the browser
  test data. The disposable schema HOSTSIM2 keeps the committed concurrency fixture company T_SALCONC_*.
- **Local development schema:** it keeps synthetic data of repeated test runs (see KNOWN_LIMITATIONS.md, "Local test
  data").
- **Nothing real:** no real customer, person, GSTIN holder or payment is used anywhere. GSTINs are synthetic with a
  valid check character.
