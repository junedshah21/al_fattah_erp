# Purchase Management — test results

These are the actual results of the final regression run on 2026-12-18 (13:35–13:43 UTC). The P80 rerun is described below.
All tests ran on a **local replica**: Oracle Database 23ai Free (FREEPDB1), APEX 26.2 and ORDS, Chromium with Playwright 1.63 and Node 22. Application 165858 sits in workspace LABAIK with schema WKSP_LABAIK, built from this branch.
**Nothing here was executed on the hosted workspace.** Hosted installation and acceptance are still owner steps (see PURCHASE_INSTALLATION.md).

## Summary

| Suite | How it is run | Result |
|---|---|---|
| P80 PL/SQL functional tests | `sql/P80_FUNCTIONAL_TESTS.sql` as the schema owner (all data rolled back) | **116 passed, 0 failed** |
| P90 post-install verification | `sql/P90_POST_INSTALL_VERIFY.sql` | **RESULT: Purchase database layer verified** |
| APEX validation | `apex validate` (SQLcl) on the generated application | **Validation successful** |
| Browser workflow | `node tests/t_purchase_flow.js` | **24 passed, 0 failed, 0 JavaScript errors** |
| Browser security | `node tests/t_purchase_security.js` | **7 passed, 0 failed** |
| UI regression, mobile, PWA | `node tests/t_purchase_ui.js` | **7 passed, 0 failed** |
| Page crawl | `node tests/t_purchase_crawl.js` | **94 Purchase pages opened, 0 with problems** |
| Configuration preservation | page signature of all pages below 30000 before and after installation | **113 of 113 identical** |
| APEX preflight (A05) on 165858 after installation | `sql/A05_APEX_PREFLIGHT_READ_ONLY.sql` | **RESULT: ready for the Purchase APEX import** |

### P80 rerun
In the final run, P80 first reported 115 passed and 1 failed. The failing check was "GRNI accrual event pending in Finance". It counted integration events by document id only.
The browser tests had already created payment requests whose ids equal receipt ids (ids 69 and 70 existed both as GOODS_RECEIPT and as PAYMENT_REQUEST), so the count was 2.
This was a defect in the test, not the product. The query now also filters on document type and event type. On rerun: **116 passed, 0 failed**.

## P90 checks
tables 65 of 65 · valid package bodies 6 of 6 · valid views 23 of 23 · enabled guard triggers 20 of 20 ·
enabled audit triggers 100 of 100 · invalid AFD objects 0 · purchase document types 15 (11 added, 4 already in Configuration) ·
Incoterms codes 11 · component registration 1.

## P80 coverage (116 checks)
Supplier onboarding · requisitions, budget and approvals · purchase order creation and approval ·
receipts, inspection and returns · landed cost · invoices and matching · supplier advances ·
amendments and cancellation · RFQ, evaluation and award · contracts and releases · weighted RFP evaluation ·
cancellation and reversal · integration, audit and history · row-level company authorization (users of another
company cannot read or act on documents).

## Browser workflow (t_purchase_flow.js)
These are the synthetic company AFPDEMO records created in the final run. Every step goes through the real pages and dialogs.

| # | Step | Result |
|---|---|---|
| 1 | sign in | pass |
| 2 | create requisition with a line (dialog) and submit | PR-2026-00041 SUBMITTED |
| 3 | approve requisition from the inbox (dialog) | APPROVED; budget RESERVED |
| 4 | sourcing workbench creates a purchase order | PO-2026-00035, total 12,442.50 |
| 5 | submit, approve and issue the order | ISSUED; timeline shows the approval |
| 6 | print the order | printable document rendered |
| 7 | receive against the order and post the receipt | GRN-2026-00023 POSTED |
| 8 | register supplier invoice against the order | PINV-2026-00018, total 12,442.50 |
| 9 | duplicate supplier invoice number is refused | "Duplicate invoice: supplier invoice … is already recorded for this supplier." |
| 10 | run matching, submit and approve the invoice | MATCHED; POSTING_PENDING |
| 11 | payment request to Finance (no payment executed) | PAY-2026-00021 SENT_TO_FINANCE; integration event PENDING |
| 12 | requisition for sourcing by RFQ | PR-2026-00042 |
| 13 | create RFQ from the workbench and invite suppliers (dialog) | RFQ-2026-00011, weighted 30/70, 1 technical criterion, issued to 2 suppliers |
| 14 | record two quotations with prices and technical scores (dialogs) | Alpha 28.50 (score 5/10), Gamma 26.75 (score 9/10) |
| 15 | close, evaluate, compare, award and finalize | lowest = Gamma; AWARDED |
| 16 | create purchase order from the award | PO-2026-00036 (DRAFT), total 1,070 |
| 17 | split delivery schedule (dialog); over-scheduling refused | deliveries 25 + 15; 41st unit refused |
| 18 | order for inspected goods, approve and issue | PO-2026-00037 |
| 19 | receive and inspect with rejection (dialog) | GRN-2026-00024: 90 accepted, 10 rejected |
| 20 | return rejected goods and raise a debit note | PRT-2026-00010 POSTED; debit note PDN-2026-00010, total 31.50 |
| 21 | advance above the payment-terms limit is refused | ADV-2026-00016 stays DRAFT ("would exceed 0% …") |
| 22 | supplier advance requested from Finance; confirmation recorded (dialog; no payment made) | ADV-2026-00017 → PAY-2026-00022; PAID 50 EUR |
| 23 | invoice price variance raises an exception that is resolved (dialogs) | PINV-2026-00019: 1 exception raised and resolved; MATCHED (overridden) |
| 24 | apply the paid advance and request the balance from Finance | advance 50 applied; payment request for 271.30 |

"PAID" in step 22 only records a confirmation entered by a user. No payment is executed and no ledger entry is posted.

## Security (t_purchase_security.js)
1. Seven Purchase page and dialog URLs opened without a session go to sign-in or are refused.
2. Protected items cannot be set through the URL (refused on 30051, 30031, 30081 and 30131).
3. A checksummed link changed to another record id is refused.
4. User text is escaped. A script payload in a requisition purpose renders as text on 5 views (requisition form, requisition list, Purchase workspace, document history, audit trail). A positive control proves the detector works. The probe requisition (PR-2026-00044) was then cancelled.
5. Pages send `X-Frame-Options: DENY`.
6. Signing out ends the session; the old session URL returns to sign-in.

Row-level company isolation between two tenants is tested at database level in P80. It is not tested with two browser users.

## UI regression, mobile and PWA (t_purchase_ui.js)
17 representative pages × {desktop 1440 px, phone (iPhone 13 emulation)} × {light, dark}. Each was checked for no errors, no horizontal overflow, the module stylesheet loaded, and minimum WCAG contrast.

| Variant | Minimum contrast: heading / text / links |
|---|---|
| desktop and phone, light | 16.24 / 7.80 / 4.59 |
| desktop and phone, dark | 15.95 / 9.36 / 8.80 |

The thresholds are 3 for headings and 4.5 for text and links. Further checks:
- On phone, the navigation menu opens and lists Purchase.
- The order print view renders in print media.
- The PWA manifest is "Al Fattah ERP — Development", with display standalone, 3 icons and 1 service worker registration.

## Page coverage
The crawl opened 94 Purchase pages through menus and links, to depth 3, and found no problems.
Seven pages the crawl does not reach are opened by the workflow test: 30045, 30047, 30048, 30049, 30053, 30074 and 30093.
All 100 pages in the 30000 range were therefore opened at least once.

## Not tested
- Anything on the hosted workspace: installation, import and acceptance.
- Importing through App Builder's partial import. The only route verified is SQLcl `apex import -files`.
- The browser download of interactive-report exports (CSV/PDF).
- Two-tenant isolation with two browser users (covered at database level only).
- Load, performance, penetration and formal accessibility audits.

## Reproduce
```
python3 tools/afgen/purchase_install.py <out>        # SQL scripts P00..P99
python3 tools/afgen/build_free_development.py <out>  # APEXlang application
cd tests/e2e && AF_TEST_SECRETS=<dir with credentials> node t_purchase_flow.js
```
Credentials come from files outside the repository. None are stored in it.
