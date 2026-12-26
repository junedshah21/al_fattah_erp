# Dashboard coverage (ERP-DEV-2.0, phase G)

All dashboards are pages of Application 165858 (no separate application). Navigation: **Analytics** (after Finance).
Every page has a company picker that lists only companies where the user can see the module.

| Page | Title | Content | Charts (each with a table view) |
|---|---|---|---|
| 60000 | Executive dashboard | Key figures of every module the user can see, grouped by module; cards to the module analytics | Invoiced per month (Sales access); Income and expenses per month (Finance active) |
| 60100 | Sales analytics | Sales key figures | Invoiced per month; Top customers |
| 60200 | Purchase analytics | Purchase key figures | Ordered per month; Top suppliers |
| 60300 | Inventory analytics | Inventory key figures | Stock value by warehouse; by category |
| 60400 | Finance analytics | Finance key figures | Income and expenses per month |
| 60500 | Configuration overview | Master data counts per company (branches, warehouses, items, customers, suppliers, tax codes, cost centres, ledger accounts, financial years) | — |
| 60900 | Metric definitions | The catalogue of `docs/analytics/METRIC_DEFINITIONS.md` | — |

The Finance workspace home (50000) keeps its own key figures, with links to Finance work queues.

## Design rules applied
- Native APEX chart regions (Oracle JET), bar charts only, one value axis (no dual axes).
- Series colours are categorical slots 1 and 2: `#257de0` / `#f47230` in the light theme and `#338ced` / `#e76624` in
  the dark theme (CSS variables `--af-viz-1`, `--af-viz-2`).
  - Both pairs pass the palette validator: lightness band, chroma floor, colour-vision separation (ΔE ≥ 26) and the
    normal-vision floor.
  - Light orange is below 3:1 contrast on white, so every chart has a table view of the same data.
- A single series has no legend (the region title names it); two series have a legend.
- Reduced motion: with `prefers-reduced-motion: reduce`, charts are drawn without animation.
- Key figures show their definition as a tooltip and open the module analytics for the same company.

## Not included (planned or out of scope)
- Interactive drill-down from a bar to documents (the module pages and Finance reports provide drill-down).
- Date-range selection (fixed last-12-months windows).
- Statutory reports, which stay in Finance (tax summary 50809).
