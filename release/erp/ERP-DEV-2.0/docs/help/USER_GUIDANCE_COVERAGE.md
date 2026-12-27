# User guidance coverage (ERP-DEV-2.0, phases H and H2)

Help is provided in the application by:
- the Help Centre (page 70000): search, topics by module, and cards for the pages below;
- help articles (page 70001): 35 task articles with steps and a button that opens the page;
- page guides (page 70002): a guide for every page of the application, also opened from the navigation bar link
  "Help for this page", which passes the current page;
- the A to Z index (page 70003): glossary terms, articles and every page guide by letter;
- workflows (page 70004): the order of work in each module, step by step, each step linking to its page and guide;
- the deterministic Assistant (page 70100).

Sources:
- the articles are reviewed source data in `AFD_ASSIST` (`src/database/assistant/packages/10_afd_assist.sql`);
- page guides, glossary, workflows and the A to Z index come from `AFD_HELP`
  (`src/database/assistant/packages/20_afd_help.sql`).

The existing Configuration pages Getting Started (1530), Tutorial Videos (1540), Knowledge Base (1550) and AI Assistant
Settings (1560) are kept unchanged.

## How page guides are built

A guide is built when it is opened, from the application's own definition in the APEX dictionary views:
pages, regions, items, lists of values, buttons, processes and branches, plus the messages in the PL/SQL of the
packages that the page calls. It is therefore never out of date with the page, and a new page has a guide at once.
No guide text is stored and nothing is written: `AFD_HELP` is read-only, and the H82 test checks its source for
writes, dynamic SQL and network calls.

| Section | What it says | Built from |
|---|---|---|
| Header | module, menu path (or the page it opens from), page number, whether it opens as a dialog, purpose, "Open the page" | the page, its Header region, the Navigation Menu |
| Where it opens from | the pages with a button, report link or card that opens this page | buttons, report and column links, region sources |
| Before you start | module enabled and access granted; Finance activated; the master data each list needs, with a link to the page that maintains it | the module of the page; the source tables of the lists of values (about 80 mapped to a plain phrase and a page) |
| Fields | per region: label, required or optional, and how to fill it (list values, length, date format, automatic numbers, read-only values) | items, lists of values (inline and shared), format masks, help text |
| Lists and charts | the reports, grids and charts on the page | regions |
| Actions | each button: what it does, when it is shown (new record, saved record, the statuses it applies to), confirmation text | buttons, their conditions, processes and branches |
| Next steps | the pages the page leads to | buttons and branches |
| Checks made when you save or act | the messages the business rules give, quoted from the packages | `AFD_CORE.fail` and `raise_application_error` calls in the packages the page's processes call |
| Troubleshooting | the problems a user can meet on that page and what to do | the page's fields, module, buttons and type |
| Related help | the task articles that concern the page | `AFD_ASSIST` |

## Coverage by module (measured on Application 165858, 2026-12-27)

All 505 pages have a guide (page 0, the global page, is not a screen). "Fields" counts the visible fields documented;
"generic" counts fields whose explanation is only "Choose from the list".

| Module | Pages | Dialogs | With purpose | With "where it opens from" | With "before you start" | Fields | Required | With lists and charts | Actions | With checks quoted | With next steps | Generic |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Configuration | 89 | 24 | 89 | 24 | 21 | 219 | 112 | 30 | 96 | 0 | 24 | 0 |
| Sales | 118 | 42 | 118 | 98 | 118 | 480 | 143 | 52 | 272 | 35 | 56 | 0 |
| Purchase | 101 | 39 | 101 | 79 | 101 | 444 | 165 | 52 | 261 | 36 | 49 | 0 |
| Inventory | 94 | 18 | 94 | 53 | 94 | 200 | 60 | 67 | 125 | 16 | 54 | 2 |
| Finance | 67 | 24 | 67 | 52 | 67 | 181 | 87 | 31 | 114 | 27 | 30 | 0 |
| Analytics | 7 | 0 | 7 | 0 | 0 | 6 | 0 | 5 | 6 | 0 | 0 | 0 |
| Help | 6 | 0 | 6 | 0 | 0 | 4 | 1 | 0 | 3 | 0 | 0 | 0 |
| Platform administration (8000-8200) | 21 | 0 | 21 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| Account (home, login) | 2 | 0 | 2 | 0 | 0 | 2 | 2 | 0 | 1 | 0 | 0 | 0 |
| **Total** | **505** | **147** | **505** | **306** | **401** | **1,536** | **570** | **237** | **878** | **114** | **213** | **2** |

Notes:
- Configuration pages give the master-data prerequisites of their lists (for example Company needs the countries and
  currencies), but not module access, because Configuration has no module switch. Its checks are made in
  `AFD_CORE` and page validations, which the guide does not quote.
- Platform administration pages are previews for the platform owner; their guides give the purpose, the menu path
  and troubleshooting only.
- 7 fields are explained as "Choose from the lines of the document", which is what they are.

## Workflows

| Module | Steps |
|---|---|
| Configuration | 14 |
| Purchase | 14 |
| Sales | 13 |
| Inventory | 12 |
| Finance | 12 |
| Analytics | 4 |

Each step names a page, says what to do there and links to the page and its guide. The H82 test checks that every
step's page exists.

## Glossary and A to Z

55 glossary terms (for example three-way match, landed cost, open item, accounting period, putaway), each with a plain
definition and the page where it is used. The A to Z page lists, for each letter, the glossary terms, the articles and
the page guides; the t_help browser test opens all 26 letters and checks that the 504 pages listed (all pages except
page 0 and the login page) each appear exactly once.

## Not covered

- Tutorial videos and translated help.
- Field help written by hand for each field: guides explain fields from their definition, and a field's own help text
  is shown where the page has one.
- Checks made by page validations and by `AFD_CORE` (Configuration) are not quoted; the troubleshooting section covers
  required fields and access.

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
| How to do something | the best-matching help article, followed by up to three matching page guides; when no article matches, the matching page guides | "how do I post a journal" |
| What a term means | the glossary of `AFD_HELP` | "what is a three-way match" |
| A request to change data | declined; the matching help article shows where the user can do it themselves | "approve all purchase orders" |
| Anything else | "I do not guess", with examples | — |

How the assistant behaves:
- It is deterministic: fixed rules and fixed catalogues, so the same question and data always give the same answer.
- Every answer names its source.
- The question text is not stored.
- No language model is called: `AFD_AI.assistant_status` stays NOT_CONNECTED, and `AFD_AI.invoke` refuses the
  ASSISTANT channel while nothing is connected.
- It answers only for companies the user can see.

Tests: `src/database/assistant/tests/H80_ASSIST_TESTS.sql`, `src/database/assistant/tests/H82_PAGE_GUIDE_TESTS.sql`
and `tests/e2e/t_help.js`. Results are in
`docs/finance/FINANCIAL_TEST_RESULTS.md`.
