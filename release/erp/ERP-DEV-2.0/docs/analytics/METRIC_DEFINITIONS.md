# Metric definitions (ERP-DEV-2.0, phase G)

Every figure on the analytics pages (60000–60999) comes from the read-only package `AFD_BI`
(`src/database/analytics/packages/10_afd_bi.sql`). The same catalogue is shown in the application on page 60900.
Nothing in `AFD_BI` writes data.

## General rules

| Rule | Meaning |
|---|---|
| Base currency | Amounts are in the company's base currency: the stored `*_base` columns, or amount × exchange rate. |
| Access | A metric of a module is computed only for companies the user can see **in that module** (`AFD_SAL_MY_COMPANIES_V`, `AFD_PUR_MY_COMPANIES_V`, `AFD_INV_MY_COMPANIES_V`, `AFD_FIN_MY_COMPANIES_V`). Otherwise the metric is empty and its tile is not shown. The dashboard never shows more than the module pages do. |
| Finance | Finance metrics apply only once Finance is **active** in the company. Before that, the dashboard says so and shows no ledger figures. |
| "Today" | The database date (`sysdate`). Month-to-date = from the 1st of the current month to today. |
| Financial year | The company's financial year containing today (`AFD_CFG_FINANCIAL_YEARS`); the calendar year when none is defined. |
| Signs | Open items follow accounting rule V3: customer items are positive when the customer owes; supplier items are positive when the company owes. A negative balance means an advance or credit. |

## Metrics

| Code | Label | Definition | Source |
|---|---|---|---|
| SAL_INVOICED_MTD | Invoiced this month | Total including tax of **posted** sales invoices dated this month. Credit notes are not deducted. | `AFD_SAL_INVOICES.total_amount_base`, `doc_status = 'POSTED'` |
| SAL_INVOICED_FYTD | Invoiced this financial year | As above, from the start of the financial year. | same |
| SAL_OPEN_ORDERS | Confirmed orders not fully dispatched | Full value of sales orders in status Confirmed or Partially dispatched. | `AFD_SAL_ORDERS.total_amount_base` |
| SAL_ORDERS_TO_APPROVE | Sales orders waiting for approval | Count of sales orders in status Submitted. | `AFD_SAL_ORDERS` |
| SAL_INVOICES_OPEN | Invoiced amount not yet settled | Open invoiced amount of posted invoices as tracked by Sales, × exchange rate. | `AFD_SAL_INVOICES_V.open_invoiced_amount` |
| PUR_ORDERED_MTD | Ordered this month | Total of purchase orders dated this month that were approved or issued (including those later amended or closed). | `AFD_PUR_ORDERS.total_amount_base`, status in APPROVED, ISSUED, AMENDMENT, AMEND_SUBMITTED, CLOSED |
| PUR_OPEN_ORDERS | Open purchase orders | Total of purchase orders in status Approved, Issued or under amendment. | `AFD_PUR_ORDERS` |
| PUR_REQS_TO_APPROVE | Requisitions waiting for approval | Count of purchase requisitions in status Submitted. | `AFD_PUR_REQUISITIONS` |
| PUR_INVOICE_EXCEPTIONS | Supplier invoices with exceptions | Count of supplier invoices in status Exception or On hold. | `AFD_PUR_INVOICES` |
| INV_STOCK_VALUE | Stock value | Value of stock on hand and in transit at the Inventory costing of each item (Finance does not re-value stock). | `AFD_INV_VALUATION_V.stock_value` |
| INV_ITEMS_IN_STOCK | Items in stock | Distinct items with a positive quantity on hand. | `AFD_INV_VALUATION_V` |
| FIN_CASH | Cash and bank | Ledger balance at today of accounts with control type BANK or CASH (or cash-flow category CASH), posted journals only. | `AFD_FIN_LEDGER_V` |
| FIN_RECEIVABLES | Receivables open | Sum of open customer items (status Open or Partial). | `AFD_FIN_OPEN_ITEMS.open_amount_base` |
| FIN_PAYABLES | Payables open | Sum of open supplier items (status Open or Partial). | same |
| FIN_PROFIT_FYTD | Profit this financial year | Revenue and other income less cost of sales and expenses, from posted journals since the start of the financial year; year-end closing journals excluded. | `AFD_FIN_UI.pl_net` |

## Chart datasets

Each chart's series and the table view beside it run the same SQL (`AFD_BI.dataset_sql`), so they always agree.
Monthly datasets always return the last 12 calendar months, including months with no activity (shown as 0).

| Dataset | Content |
|---|---|
| SALES_MONTHLY | Posted sales invoices per month of the invoice date (`AFD_BI_SALES_MONTHLY_V`). |
| PURCHASE_MONTHLY | Committed purchase orders per month of the order date (`AFD_BI_PURCHASE_MONTHLY_V`). |
| FIN_INCOME, FIN_EXPENSE | Per month of the journal date: account types REVENUE and OTHER_INCOME (credit − debit), and COGS, EXPENSE and OTHER_EXPENSE (debit − credit); closing journals excluded (`AFD_BI_FINANCE_MONTHLY_V`). |
| TOP_CUSTOMERS, TOP_SUPPLIERS | The 10 largest customers by posted invoices, and suppliers by committed orders, over the last 12 months. |
| STOCK_BY_WAREHOUSE, STOCK_BY_CATEGORY | Stock value by warehouse and by item category (top 10). |
| STOCK_IN, STOCK_OUT | Stock received and issued per month: the value of stock ledger movements in and out (`AFD_BI_STOCK_MONTHLY_V`). Opening stock and movements inside the company (bin moves, transfers, transit and status changes) are excluded. |
| SALES_FUNNEL | Sales documents dated in the last 12 months at each stage: enquiries (not cancelled); quotations sent (not draft, submitted, cancelled or rejected); orders confirmed (the same rule); deliveries dispatched or delivered; posted invoices. The stages count documents, not conversions: an order made without a quotation is counted under orders only. |
| PURCHASE_FUNNEL | Purchase documents dated in the last 12 months: requisitions approved (approved, ordered, partially ordered, closed); orders committed (approved, issued, amendment, closed); posted receipts; supplier invoices matched (not draft, cancelled, rejected or in exception). |
| FIN_AR_AGEING, FIN_AP_AGEING | Open receivables and payables (open and partly settled items, `AFD_BI_AGEING_V`) in five buckets of days past the due date: not yet due, 1–30, 31–60, 61–90 and over 90. Credit items reduce their bucket. |

Every dataset also returns a drill-down link (column LINK, built with `apex_page.get_url` so it carries the session
checksum): a month opens the documents or report of that month, a customer opens Customer 360, a supplier its
record, a warehouse the stock valuation, a funnel stage its document list and an ageing bucket the ageing report.
Outside an APEX session the link is empty.

## Reconciliation

`src/database/analytics/tests/B80_BI_METRIC_TESTS.sql` recomputes every metric independently from the module tables
for every company the test user can see. It also checks that:
- the current month of each monthly chart equals the month-to-date metric;
- the 12-month totals equal the source documents;
- the stock charts add up to the stock value;
- the Finance table view equals its datasets;
- each funnel stage equals a count of documents recomputed from the module tables;
- stock received and issued per month equal the stock ledger without internal movements;
- the ageing buckets add up to the receivables and payables figures, starting with "Not yet due";
- the drill-down link is empty outside an APEX session;
- a user without access sees nothing.

`tests/e2e/t_bi.js` checks in the browser that each table total equals the database, that months are in calendar
order, that lines, funnel slices and bars are drawn (bar lengths in the same ratio as the values), and that
a table label, a chart bar and a month open the right record or period. Results are in `docs/finance/FINANCIAL_TEST_RESULTS.md`.
