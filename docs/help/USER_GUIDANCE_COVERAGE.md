# User guidance coverage (ERP-DEV-2.0, phase H)

Help is provided in the application by:
- the Help Centre (page 70000): search, and topics by module;
- help articles (page 70001): steps, plus a button that opens the page;
- the deterministic Assistant (page 70100).

The articles are reviewed source data in `AFD_ASSIST` (`src/database/assistant/packages/10_afd_assist.sql`).
This document is generated from that source.

The existing Configuration pages Getting Started (1530), Tutorial Videos (1540), Knowledge Base (1550) and AI Assistant
Settings (1560) are kept unchanged.

## Coverage by module

| Module | Pages in the module | Help articles | Pages opened directly by an article |
|---|---|---|---|
| Configuration | 87 | 4 | 4 |
| Sales | 118 | 6 | 6 |
| Purchase | 101 | 5 | 5 |
| Inventory | 94 | 5 | 5 |
| Finance | 67 | 12 | 12 |
| Analytics | 7 | 2 | 2 |
| Help | 3 | 1 | 1 |

Articles describe tasks (for example "Enter a manual journal"), not single screens. A task's article opens its main
page, and the related pages of the task are named in its steps.

Not covered yet:
- one article per screen;
- field-level help text;
- tutorial videos;
- translated help.

The H80 test checks that every article opens a page that exists in Application 165858.

## Articles

| Module | Code | Title | Opens page |
|---|---|---|---|
| Configuration | `CFG_COMPANY` | Companies and branches | 1020 Legal Entities / Companies |
| Configuration | `CFG_USERS` | Users, roles and company access | 1130 User Management |
| Configuration | `CFG_YEARS` | Financial years and accounting periods | 1250 Financial Years |
| Configuration | `CFG_APPROVALS` | Approval workflows | 1190 Approval Workflows |
| Sales | `SAL_CUSTOMER` | Add a customer | 20107 New customer |
| Sales | `SAL_ORDER` | From enquiry to sales order | 20400 Sales orders |
| Sales | `SAL_DISPATCH` | Pick, deliver and dispatch | 20510 Deliveries |
| Sales | `SAL_INVOICE` | Sales invoices | 20600 Sales invoices |
| Sales | `SAL_RETURN` | Sales returns and credit notes | 20700 Sales returns |
| Sales | `SAL_PRICING` | Prices and discounts | 20200 Pricing |
| Purchase | `PUR_SUPPLIER` | Add a supplier | 30020 Suppliers |
| Purchase | `PUR_REQUISITION` | Raise a purchase requisition | 30030 Requisitions |
| Purchase | `PUR_ORDER` | Purchase orders | 30050 Purchase orders |
| Purchase | `PUR_RECEIPT` | Receive goods against an order | 30069 Receive against order |
| Purchase | `PUR_INVOICE` | Register and match a supplier invoice | 30092 Register supplier invoice |
| Inventory | `INV_AVAILABILITY` | Check stock availability | 40200 Stock availability |
| Inventory | `INV_DOCUMENTS` | Receipts, issues, transfers and adjustments | 40303 New stock document |
| Inventory | `INV_COUNT` | Stock counts | 40600 Stock counts |
| Inventory | `INV_REPLENISH` | Replenishment and reorder | 40700 Replenishment |
| Inventory | `INV_VALUATION` | Stock valuation | 40210 Stock valuation |
| Finance | `FIN_SETUP` | Set up and activate Finance | 50010 Finance setup |
| Finance | `FIN_JOURNAL` | Enter a manual journal | 50100 Journals |
| Finance | `FIN_RECURRING` | Recurring journals | 50070 Recurring journals |
| Finance | `FIN_VOUCHER` | Payments and receipts | 50200 Payments and receipts |
| Finance | `FIN_SETTLE` | Settle open items | 50210 Receivables and payables |
| Finance | `FIN_BANK` | Bank statements and reconciliation | 50310 Bank reconciliation |
| Finance | `FIN_INTEGRATION` | How other modules post to Finance | 50400 Integration monitor |
| Finance | `FIN_CLOSE` | Close a period | 50500 Period close |
| Finance | `FIN_ASSETS` | Fixed assets | 50600 Fixed assets |
| Finance | `FIN_REPORTS` | Financial reports | 50800 Financial reports |
| Finance | `FIN_TAX` | Tax rules (GST, withholding) | 50055 Tax rules |
| Finance | `FIN_APPROVALS` | Finance approvals | 50050 Finance approval inbox |
| Analytics | `BI_DASHBOARD` | Executive dashboard | 60000 Executive dashboard |
| Analytics | `BI_METRICS` | How figures are calculated | 60900 Metric definitions |
| Help | `HELP_ASSISTANT` | What the assistant can do | 70100 Assistant |

## The assistant

| Question type | Answered from | Example |
|---|---|---|
| A figure | `AFD_BI.metric` (definitions on page 60900) | "cash balance", "stock value", "sales this year" |
| A list or report | read-only tools of `AFD_AI_TOOLS`, run by `AFD_AI.invoke` on the PREVIEW channel, which checks the user's capability in the company and logs the call without its inputs | "top customers", "pending approvals", "low stock" |
| How to do something | the best-matching help article | "how do I post a journal" |
| A request to change data | declined; the matching help article shows where the user can do it themselves | "approve all purchase orders" |
| Anything else | "I do not guess", with examples | — |

How the assistant behaves:
- It is deterministic: fixed rules and fixed catalogues, so the same question and data always give the same answer.
- Every answer names its source.
- The question text is not stored.
- No language model is called: `AFD_AI.assistant_status` stays NOT_CONNECTED, and `AFD_AI.invoke` refuses the
  ASSISTANT channel while nothing is connected.
- It answers only for companies the user can see.

Tests: `src/database/assistant/tests/H80_ASSIST_TESTS.sql` and `tests/e2e/t_help.js`. Results are in
`docs/finance/FINANCIAL_TEST_RESULTS.md`.
