# Performance results (ERP-DEV-2.0, phase B)

Measured locally on 2026-12-27 in the development runtime: Oracle Database 23ai, APEX 26.2 and ORDS on one container
(4 vCPU, Intel Xeon 2.10 GHz, 15 GB RAM), with headless Chromium on the same machine. Network latency is therefore
close to zero, so the figures show the server and browser work of the application, not the hosted service. They are
not a measurement of apex.oracle.com.

## Page load (Navigation Timing of the browser)

Source: `tests/e2e/t_ui.js`, step "page timings", written with `AF_UI_TIMINGS`. Each page is opened once after
sign-in, at 1440 × 1000, with motion enabled.

| Page | Server response (ms) | DOM ready (ms) | Load (ms) |
|---|---|---|---|
| 1 Home | 43 | 121 | 121 |
| 2 | 45 | 96 | 96 |
| 1000 Configuration | 46 | 96 | 96 |
| 20000 Sales | 43 | 89 | 90 |
| 30000 Purchase | 47 | 99 | 99 |
| 40000 Inventory | 47 | 99 | 99 |
| 50000 Finance | 45 | 91 | 91 |
| 60000 Executive dashboard | 48 | 101 | 102 |
| 70000 Help Centre | 43 | 103 | 103 |
| 30021 Supplier (form) | 54 | 106 | 106 |
| 50801 Trial balance (report with filter) | 45 | 100 | 100 |
| 20400 Sales orders (interactive report) | 45 | 98 | 98 |

Slowest load: 121 ms. Chart data and interactive report rows load asynchronously after the page is ready (Oracle JET
and APEX region refresh), so they are not included in the load figure. The BI browser test (`tests/e2e/t_bi.js`)
waits for every chart's SVG; a dashboard step (open the page, choose a company, show, wait for all charts, read the
tables) takes 2.3–3.7 s in that test, which includes the test's own waits.

## What the interface adds

| Item | Effect |
|---|---|
| Stylesheet `aferp-modules.min.css` | 14,277 bytes (3,889 gzip), up from 11,036 (2,975 gzip) at f2b4358 |
| Page-entry animation | 0.2 s fade and rise of regions; content is in place and usable from the first frame |
| Dialog animation | 0.2 s; none with reduced motion |
| Progress bar | Shown only while the browser is leaving the page (navigation or submit); hides itself after 12 s if the browser stays |
| Skeleton | Shown only while an APEX region refresh is running (between `apexbeforerefresh` and `apexafterrefresh`) |
| Script | About 1 KB inline on the global page; no timers and no waits |

No artificial delay is introduced anywhere: no timer holds content back, and the loading states are driven by the
browser's own navigation and APEX refresh events. With `prefers-reduced-motion: reduce`, every animation is off;
`t_ui.js` checks this on six pages at 390 px.

## Crawls after the layout change

Every page of each module opened in the browser by its crawl test, with APEX error and JavaScript error checks:

| Crawl | Result |
|---|---|
| `t_config_crawl.js` | 87 Configuration pages opened, 0 with problems, 0 JavaScript errors |
| `t_purchase_crawl.js` | 95 Purchase pages opened, 0 with problems |
| `t_inventory_crawl.js` | 94 Inventory pages opened, 0 with problems |
| `t_sales_crawl.js` | 106 of 118 Sales pages opened, 0 with problems, 12 not reached |
| `t_finance_crawl.js` | 62 of 67 Finance pages opened, 0 with problems, 5 not reached |

"Not reached" pages need a document in a particular state (for example a dialog opened from a posted document); the
counts are the same as before the layout change.

## Not measured
- The hosted service (apex.oracle.com is not reachable from the development runtime).
- Slow networks and low-end phones; the 390 px checks cover layout, not speed.
