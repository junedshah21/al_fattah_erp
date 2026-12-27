# Financial test results (ERP-DEV-2.0)

All results below were produced by the scripts named, on the stated instance, on 2026-12-26. Nothing here was run
on the hosted application (apex.oracle.com): **not hosted verified, not owner accepted, not certified**.

Instances: **local** = development schema WKSP_LABAIK (local Oracle 23ai Free, APEX 26.2.0); **replica** = disposable
schema WKSP_HOSTSIM2, a copy of the hosted state with Purchase, Inventory and Sales installed through the
release scripts.

## Installation

| Step | Local | Replica |
|---|---|---|
| F00 preflight | OK, 0 invalid objects | OK, 0 invalid objects |
| F05 baseline | recorded, 0 unrelated invalid | recorded, 0 unrelated invalid |
| F10 master extensions | 11 columns + 5 checks + 1 FK added; capability and class checks re-created as supersets | same |
| F20 tables | 26 created | 26 created |
| F30 shared AFD_CORE / AFD_AI + ledger-master triggers | gate OK | gate OK |
| F31 packages and views | 6 packages, 13 views, 17 guard triggers; gate OK | gate OK |
| F35 audit triggers | 50 enabled; gate OK | gate OK |
| F40 reference data | 48 roles, 6 document types, component | same |
| F50 source integration check | all columns and APIs present | same |
| F90 verify | `RESULT: Finance database layer verified.` | same |

The replica scripts are the release scripts with the schema name changed (they refuse to run in any schema other
than the one they are built for).

## Finance functional tests — F80

`src/database/finance/tests/F80_FUNCTIONAL_TESTS.sql` (everything rolled back).

| Instance | Result |
|---|---|
| local | `SUMMARY: 184 passed, 0 failed, 9 skipped` (re-run 2026-12-26 after the AFD_FIN_UI and bank-account currency changes) |
| replica | `SUMMARY: 253 passed, 0 failed, 17 skipped` |

Skips are honest: a check that needs a kind of source document the replayed company does not have (for example
"sales invoice receivables" in a company without Sales invoices) is reported SKIP, not PASS.

Part 1 (own fixtures, values worked out by hand):
- setup: inactive before activation; activation needs a go-live date and every role mapped; template adds 70+
  accounts once; go-live date immutable once active; 12 periods generated.
- manual journals: balanced journal posts and is numbered JV-; unbalanced refused; receivables, bank and header
  accounts refused in manual journals; viewer refused; direct update/delete/insert on ledger tables refused by the
  guards; role catalogue installer-only; reversal nets to zero; a journal is reversed once; trial balance zero.
- approval: journal waits; nothing posted while waiting; the preparer cannot approve; approved journal posts (2,500).
- vouchers and bank: receipt 5,000 (Dr bank / Cr AR, open item −5,000); supplier advance 2,000; subledgers equal
  control; statement +5,000 / −2,000 / −50 imported; statement not reaching its closing balance refused; auto match 2;
  reconciliation difference 0 with −50 bank charges shown as not in the books; matched voucher cannot be reversed.
- foreign currency: 100 USD received at 83 and refunded at 85 → both items settled, realised loss 200, USD bank ledger
  −200; second allocation refused.
- revaluation: open 100 USD advance at 84 → unrealised difference 100, reversal dated the next day; once per period.
- fixed assets: 120,000 over 60 months → 2,000 a month, once per period; disposal at 115,000 → loss 3,000; asset
  and accumulated depreciation cleared.
- closing: checklist of a quiet period has no blocking finding; closed period refuses journals; accountant cannot
  reopen; lock and reopen by the Finance administrator; year 2020 with rent 400 and income 1,000 closes profit 600 to
  retained earnings, P&L accounts zero, year closed, its periods cannot be reopened.
- recurring and accruals: recurring journal posted once when run twice; accrual reversed on its date.
- isolation: another company's user sees no journals or ledger lines, cannot create journals or read the bank
  reconciliation of the test company.

Part 2 (replay of every company's existing business events, inside the rolled-back transaction):
- go-live after the events → all HISTORICAL, nothing posted; preview keeps nothing; historical preview counts them;
  an accountant cannot post a historical event; a controller posts one, once.
- then every event replayed: no event failed or left pending; every journal balances; lines equal journal totals;
  at most one journal per event; no journal from requisitions, orders or quotations; receivables and payables
  subledgers equal their control accounts; **inventory accounts equal the stock ledger** (within 0.01 per document);
  **GRNI subledger equals the GRNI account**; **cost of sales posted once** (COGS account = Sales dispatch cost −
  return receipts); sales invoice receivables equal the invoice base totals; supplier invoice payables equal
  total × rate; processing again posts nothing; a posted event cannot be processed again; source events acknowledged;
  payment requests remain draft vouchers (nothing paid).

Worked example (local company 25, supplier invoice PINV-2026-00036, 90 units at 3.40 EUR, rate 4, order price
3.00 EUR):

| Line | Expected (by hand) | Posted |
|---|---|---|
| Dr GRNI (clears the receipt valued 90 × 3.00 × 4) | 1,080.00 | 1,080.00 |
| Dr input tax 15.30 EUR × 4 | 61.20 | 61.20 |
| Dr price variance 90 × 0.40 × 4 | 144.00 | 144.00 |
| Cr payables 321.30 EUR × 4 | 1,285.20 | 1,285.20 |

Replay totals (local, development data): company 25 — 114 journals, debits = credits = 586,384.32, inventory
accounts 31,508.58 against stock ledger 31,508.5846, GRNI 20,090 = GRNI subledger 20,090; company 290 — 31 journals,
COGS 479,559.98 = dispatch cost 510,260 − return receipts 30,700.0001 (rounded per document), receivables
744,937 = open items.

## Concurrency — real parallel sessions

`tests/db/fin_concurrency.sh affdb WKSP_HOSTSIM2 <password file>` (replica; leaves fixture company T_FINCONC_*):
`SUMMARY: 9 passed, 0 failed`.

1. 20 pending events processed by two sessions at once: 20 journals, none twice; commission 21,000 = 100 × (1 + … + 20).
2. A failing handler leaves the event FAILED and no journal.
3. The same voucher posted by two sessions: one journal, one open item.
4. The same allocation by two sessions: one allocation, both items settled.
5. The same recurring journal by two sessions: one journal.
6. Depreciation by two sessions: one charge per asset, total 600.
7. Integrity afterwards: every journal balances, trial balance zero, subledgers equal control accounts.

## Regression of the other modules after the shared AFD_CORE change

| Suite | Local | Replica |
|---|---|---|
| Purchase P80 | `173 passed, 0 failed` | `166 passed, 0 failed` |
| Inventory I80 | `187 passed, 0 failed` | `185 passed, 2 failed` — see below |
| Sales S80 | `161 passed, 0 failed` | `161 passed, 0 failed` |

The two replica I80 failures ("landed cost capitalised on the receipt line's own remaining stock only", "native stock
with the same line id keeps its cost") are **pre-existing and unrelated to Finance**: the replica WKSP_HOSTSIM2 still
has the INVENTORY-DEV-1.0 bodies of AFD_INV_PUR, AFD_INV_STOCK and AFD_INV_UI (source differs from the repository),
while the landed-cost overlap fix shipped in INVENTORY-DEV-1.2; AFD_CORE is identical in both schemas. On the first
replica run the check before them ("overlap staged") also failed because the receipt-line id sequence was inside the
range of committed Inventory line ids; it passes from the second run on.

## Browser tests (local App 165858, 2026-12-26)

Run against the locally imported application with Playwright (Chromium). Every run uses a fresh synthetic company,
created by `tests/e2e/finance_browser_fixture.sql`.

| Test | Result |
|---|---|
| `tests/e2e/t_finance_flow.js` | `SUMMARY: 24 passed, 0 failed` |
| `tests/e2e/t_finance_crawl.js` (read-only) | `SUMMARY: 62 of 67 Finance pages opened, 0 with problems, 5 not reached` |

**What the flow covers**
- Setup and activation; bank account; manual journal; receipt and supplier advance; open items.
- Trial balance (checked against hand-worked values); closing checklist; integration monitor.
- Recurring template run twice: 1 journal posted, then 0.
- Draft journal: an unbalanced submit is refused, then the line is removed.
- Customer refund: settled against the receipt, then the settlement is undone (the item reopens at −5,000).
- Fixed asset: category, asset, capitalisation (monthly depreciation 1,000), disposal.
- Journal approval: the submitter cannot approve their own journal.
- A closing finding with status OK cannot be waived.
- Suspend Finance and activate it again.

**Crawl coverage**
- Of the 5 pages the crawl does not reach, 4 are opened by the flow: 50012, 50103, 50603, 50604.
- Page 50502 (Waive a closing finding) is covered by the flow since 2026-12-27 (see below).

## Finance flow re-run after the global UI and help changes (local, 2026-12-27)

`tests/e2e/t_finance_flow.js` with a fresh fixture company: `SUMMARY: 25 passed, 0 failed`.
- New step: **closing finding dialog: a warning is waived with a reason (page 50502)**. The checklist is run again,
  the BANK_RECONCILIATION warning is opened in page 50502, an empty reason is refused (the dialog stays open with
  its message), then the warning is waived with a reason; the checklist row shows WAIVED and the reason. Result:
  `BANK_RECONCILIATION waived (of 1 warning(s)); empty reason refused`. All 67 Finance pages are now reached by
  the crawl or the flow.
- Test fix, not an application change: after the compact layout, Tab from a journal's description focuses the
  optional reversal date, and the standard APEX date picker opens on focus over the Create button. The flow now
  closes the calendar with Escape before it clicks Create (what a keyboard user does).

## Business Intelligence tests (local, 2026-12-26)

| Test | Result |
|---|---|
| `src/database/analytics/tests/B80_BI_METRIC_TESTS.sql` (read-only) | `B80 SUMMARY: 306 passed, 0 failed` over 15 companies |
| `tests/e2e/t_bi.js` with `tests/e2e/bi_expect.sql` | `SUMMARY: 10 passed, 0 failed` |

**B80** recomputes every metric independently from the module tables. It also checks:
- the current month of each chart equals the month-to-date metric;
- the 12-month totals equal the source documents;
- the stock charts add up to the stock value;
- the Finance table view equals its datasets;
- isolation: an unknown user sees no company, metric, tile or table;
- only a simple item name is accepted in the dataset SQL.

Companies with data used: AFSDEMO (posted sales 772,431.00; stock 475,840.00), AFPDEMO (open purchase orders
321,300.00; stock 31,508.58) and a Finance QA company.

**t_bi.js** opens all 7 pages. On each it checks:
- no APEX or JavaScript error;
- key-figure tiles are present;
- every chart draws an SVG;
- monthly tables have 12 rows, and the axis months match the table's calendar order;
- every table total equals the database;
- bars use the validated series colour, and the ratio of the two longest bars equals the ratio of their values (for
  example 2.012 for the top two customers);
- the dark theme switches to the dark colour steps.

**Defect found and fixed:** with two series, the chart re-sorted the months alphabetically (Apr, Aug, Dec, …), so the
bars no longer lined up with the table. Gap filling, which caused the re-sort, is now switched off, and the test asserts
the month order.

## Business Intelligence tests after the dashboard upgrade (local, 2026-12-27)

The dashboards gained trend lines, a sales funnel, a procure-to-pay funnel, stock received and issued per month,
receivables and payables ageing, and drill-down from every chart point and table label.

| Test | Result |
|---|---|
| `src/database/analytics/tests/B80_BI_METRIC_TESTS.sql` (read-only) | `B80 SUMMARY: 600 passed, 0 failed` |
| `tests/e2e/t_bi.js` with `tests/e2e/bi_expect.sql` | `SUMMARY: 13 passed, 0 failed` |

New B80 checks (per company):
- each funnel stage equals a document count recomputed from the module tables (5 Sales stages, 4 Purchase stages);
- stock received and issued: 12 months, totals equal to the stock ledger without internal movements;
- ageing: 5 buckets starting with "Not yet due", adding up to the receivables and payables figures;
- the drill-down link is empty outside an APEX session.

t_bi.js, actual figures from the run:

| Page | Company | Checked |
|---|---|---|
| 60100 | AFSDEMO | line 12 months, total 772,431.00 = database; funnel 5 stages, 59 documents = database, 5 slices drawn; top customers 8 rows = database, bar ratio 2.012 = value ratio |
| 60200 | AFPDEMO | line total 321,300.00 = database; funnel 4 stages, 180 documents = database; top suppliers bar ratio 14.924 = value ratio |
| 60300 | AFPDEMO | stock movement line total 10,234.42 = database; warehouses and categories 31,508.58 = database |
| 60400 | Finance QA company | income/expense line total 1,700.00 = database; receivables buckets −4,000.00 and payables buckets −2,000.00 = database (credit items in the QA data) |
| 60000 | AFSDEMO, Finance QA | sales, purchase and stock lines drawn; income/expense line 12 months in calendar order (axis labels wrapped on two lines are read joined) |

Drill-down, in the browser:
- the top customer in the table opens Customer 360 for that customer;
- the longest bar of the top customers chart opens Customer 360;
- the last month of the income table opens Profit and loss for 1 to 31 December 2026.

## Help Centre and assistant tests (local, 2026-12-26)

| Test | Result |
|---|---|
| `src/database/assistant/tests/H80_ASSIST_TESTS.sql` | `H80 SUMMARY: 59 passed, 0 failed` |
| `tests/e2e/t_help.js` | `SUMMARY: 11 passed, 0 failed` |

**H80** checks:
- classification of 19 questions;
- determinism: the same answer twice;
- figures equal AFD_BI;
- reports answer with a table and their source;
- change requests are declined, and 10 business tables are unchanged (row count and row versions);
- tool calls are logged on the PREVIEW channel without the question;
- the ASSISTANT (language-model) channel is still refused;
- HTML in questions and searches is escaped;
- every article opens a page of App 165858, and every module has articles;
- a user without access gets no figure and no report.

**t_help.js** checks:
- topics for all modules;
- search, then the article, then its page opens;
- the status text;
- a figure answer (INR 772,431.00 = SAL_INVOICED_FYTD of AFSDEMO);
- a report answer;
- a how-to answer;
- a declined change request;
- an HTML injection attempt: escaped, no dialog;
- example links;
- no JavaScript errors.

**Defect found during development:** "What are our receivables?" was answered as a how-to question. Only
how/where/why questions now go to help.

## Page guides, workflows, A to Z and glossary tests (local, 2026-12-27)

| Test | Result |
|---|---|
| `src/database/assistant/tests/H82_PAGE_GUIDE_TESTS.sql` | `H82 SUMMARY: 101 passed, 0 failed`; `505 guides built; average 23-24 ms; slowest 120-140 ms (page 20401)` |
| `src/database/assistant/tests/H80_ASSIST_TESTS.sql` (rerun) | `H80 SUMMARY: 59 passed, 0 failed` |
| `tests/e2e/t_help.js` (7 steps added) | `SUMMARY: 18 passed, 0 failed` |
| `tests/e2e/t_ui.js` (rerun) | `SUMMARY: 20 passed, 0 failed` |
| `tests/e2e/t_purchase_crawl.js` (rerun) | `95 Purchase pages opened, 0 with problems` |
| `tests/e2e/t_config_crawl.js` (rerun) | `87 Configuration pages opened, 0 with problems, 0 JavaScript errors` |
| `tools/ui/semantic_compare.py` against f2b4358 | `other differences 0; navigation problems 0` (see docs/ui/DESIGN_SYSTEM.md) |
| GATE F31 after compiling `AFD_HELP` | `invalid objects now: 0` |

**H82** checks:
- every one of the 505 guides builds, and for every page the guide agrees with the dictionary: one row per visible
  field, the required fields marked, one entry per button, a purpose and a troubleshooting section;
- the Supplier guide in detail: opened from Suppliers; prerequisites before fields; Legal name required; the status
  values; Approve only for a supplier in onboarding; the confirmation text; the segregation-of-duties message quoted
  from `AFD_PUR`; payment terms as a prerequisite;
- no `<script` in any guide; an unknown page and page 0 give a prompt;
- six workflows; every step's page exists; one guide link per step;
- at least 50 glossary terms; the A to Z lists every page once; an invalid letter shows the summary;
- search finds "Supplier invoice"; nonsense finds nothing; the Help Centre search shows articles and page guides;
- the assistant answers "what is a three-way match" from the glossary, still answers "what is the cash balance" as a
  figure, and adds page guides to a how-to answer;
- `AFD_HELP` contains no write, dynamic SQL, network call, commit or rollback.

**t_help.js** adds:
- "Help for this page" on Sales orders opens the guide of 20400 with its sections;
- the Company dialog guide (1021): 20 fields, 5 required; its "where it opens from" link opens the guide of Legal
  Entities / Companies, whose "Open the page" opens the page;
- page values typed into the URL (`abc`, a script tag, `99999999`) show a prompt, never an error or markup;
- A to Z: all 26 letters open, and 504 page entries = 504 pages (all pages except page 0 and the login page);
- workflows: 6, with 69 steps, one guide link per step; the first step of each opens its page;
- the glossary answer in the assistant;
- a guide on a 390 px phone has no sideways scrolling.

**Defects found by these tests and fixed:**
1. The guide of every page with a button that has no condition failed (ORA-06502): the condition gave a null loop
   bound. Fixed.
2. Fields with a shared list of values were explained only as "Choose from the list", and their prerequisites were
   missing (for example Company needs the countries and currencies). Fixed: shared lists are resolved; 2 of 1,536
   fields remain generic.
3. **Application defect:** the Supplier page showed Approve for a blocked supplier, but `AFD_PUR.supplier_approve`
   accepts only a supplier in onboarding, so the click always failed. Fixed: Approve is shown only in onboarding;
   a blocked supplier keeps its Unblock button. Found by comparing the guide's "applies to" text with the package
   message.

## Replica upgraded with release ERP-DEV-2.0 (2026-12-27)
The replica HOSTSIM 865858 at the SALES-DEV-1.0 state (426 pages) was upgraded with the release, by the owner's
route. Full evidence: `docs/release/ERP-DEV-2.0/TEST_RESULTS.md`.

| Suite | Result |
|---|---|
| F80 | 138 passed, 0 failed, 3 skipped. The skipped checks need document kinds this replica's companies do not have. |
| B80 | 70/0 |
| H80 | 59/0 |
| H82 | 101/0 |
| P80 / I80 / S80 | 173/0, 187/0, 161/0 |
| Concurrency | 9/0 |
| Finance flow | 25/0, twice, with new fixture companies |
| Finance crawl | 62 of 67, 0 problems; the 5 others are opened by the flow |
| BI | 13/0 |

## Defects found and fixed during these tests
1. Default bank account lookup raised no-data-found when a company had no bank account (`having count(*) = 1` returns
   no row): payment requests failed. Fixed.
2. Sales return receipts carry no source module in Inventory and were credited to consumption instead of COGS. Fixed
   (rule R5).
3. Period-end system journals were refused as "future dated". Fixed (rule G5).
4. A draft journal could be created in a closed period. Fixed: refused at creation.
5. The historical preview mixed an aggregate with scalar subqueries (ORA-00937). Fixed.
6. Commission of the running month was dated at the month end (future) and failed. Fixed: dated at the approval date
   while the month runs.
7. Settings with an empty approval amount failed (NOT NULL). Fixed: empty means 0.
