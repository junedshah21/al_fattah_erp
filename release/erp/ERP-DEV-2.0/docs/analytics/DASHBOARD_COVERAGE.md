# Dashboard coverage (ERP-DEV-2.0)

All dashboards are pages of Application 165858 (no separate application). Navigation: **Analytics** (after Finance).
Every page has a company picker that lists only companies where the user can see the module. Every chart has a
table view of the same data beside it, and every chart point and table label opens the documents or report behind
it (drill-down).

| Page | Title | Key figures | Charts | Drill-down reports (cards) |
|---|---|---|---|---|
| 60000 | Executive dashboard | Every module the user can see, grouped by module (up to 15) | Sales trend (line); Income and expenses (line, Finance active); Purchase trend (line); Stock received and issued (line) | Module analytics, configuration overview, metric definitions |
| 60100 | Sales analytics | 5 Sales figures | Invoiced per month (line); Sales pipeline (funnel: enquiries → quotations → orders → deliveries → invoices); Top customers (ranked bars) | Sales reports, Customer 360, orders, invoices |
| 60200 | Purchase analytics | 4 Purchase figures | Ordered per month (line); Procure-to-pay pipeline (funnel: requisitions → orders → receipts → invoices); Top suppliers (ranked bars) | Purchase reports, orders, invoice exceptions, requisitions |
| 60300 | Inventory analytics | 2 Inventory figures | Stock received and issued per month (line, 2 series); Stock value by warehouse (ranked bars); by category (ranked bars) | Inventory reports, valuation, stock ledger, replenishment |
| 60400 | Finance analytics | 4 Finance figures | Income and expenses per month (line, 2 series); Receivables by days past due (bars); Payables by days past due (bars) | Financial reports, profit and loss, balance sheet, receivables and payables |
| 60500 | Configuration overview | — | Master data counts per company (branches, warehouses, items, customers, suppliers, tax codes, cost centres, ledger accounts, financial years) | Configuration, companies, financial years, approval rules |
| 60900 | Metric definitions | — | The catalogue of `docs/analytics/METRIC_DEFINITIONS.md` | — |

The Finance workspace home (50000) keeps its own key figures, with links to Finance work queues.

## Chart forms
| Data | Form | Why |
|---|---|---|
| A value over the last 12 months | Line with markers | Change over time; months in calendar order on one axis |
| Documents at each stage of a process | Funnel | Stages of one process, read top to bottom |
| Customers, suppliers, warehouses, categories | Horizontal bars, largest first | Comparing magnitudes; long names stay readable |
| Days past due | Vertical bars in bucket order | An ordered category, read left to right |
| Master data counts | Table | Exact numbers matter more than shape |

## Design rules applied
- Native APEX chart regions (Oracle JET); one value axis per chart (no dual axes).
- Series colours are categorical slots 1 and 2: `#257de0` / `#f47230` in the light theme and `#338ced` / `#e76624` in
  the dark theme (CSS variables `--af-viz-1`, `--af-viz-2`).
  - Both pairs pass the palette validator: lightness band, chroma floor, colour-vision separation (ΔE ≥ 26) and the
    normal-vision floor.
  - Light orange is below 3:1 contrast on white, so every chart has a table view of the same data.
- A funnel uses one hue for all stages (the stages are one quantity, not categories).
- Lines are 2 px with 8 px markers.
- A single series has no legend (the region title names it); two series have a legend.
- Reduced motion: with `prefers-reduced-motion: reduce`, charts are drawn without animation.
- Key figures show their definition as a tooltip and open the module analytics for the same company.

## Verification
- `src/database/analytics/tests/B80_BI_METRIC_TESTS.sql`: every metric, dataset, funnel stage, stock movement and
  ageing bucket recomputed independently.
- `tests/e2e/t_bi.js`: table totals equal the database, axis months in calendar order, lines, funnel slices and bars
  drawn (bar ratios equal value ratios), drill-down from a table label, a chart bar and a month.

Results are in `docs/finance/FINANCIAL_TEST_RESULTS.md`.

## Not included
- Date-range selection (fixed last-12-months windows).
- Statutory reports, which stay in Finance (tax summary 50809).
