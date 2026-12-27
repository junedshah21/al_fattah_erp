# Design system (ERP-DEV-2.0, phase B)

The application keeps the Oracle APEX Universal Theme and its native components. Phase B adds a layout system, a
navigation structure and a small set of interface behaviours on top of it. These additions are applied in the
generator, so all 503 pages follow the same rules. They use only native page items, regions, lists and one
shared stylesheet.

## Layout grid
Implemented in `tools/afgen/ui_layout.py` and applied to every page by `apexgen.write_page`.

Field widths use a column system based on the space the form actually has:

| Container width | One grid cell | Fields across |
|---|---|---|
| 1000 px or more (normal pages; regions are measured as their share of a 1200 px page) | 3 columns | 4 |
| 780–999 px (wide dialogs) | 4 columns | 3 |
| narrower (dialogs of 560–760 px) | 6 columns | 2 |

Each field gets one cell. These take two cells:
- notes (text areas);
- text longer than 200 characters;
- fields whose floating label would not fit in one cell.

Option lists and uploads take the whole row. Fields fill rows left to right in their existing order, and a field
that no longer fits starts the next row.

Filter, search and Ask buttons sit in the form body, right after the last field, instead of in the region
header.

Hidden items and regions that place items in explicit columns are not touched.

**Preservation.** `tools/ui/semantic_compare.py` compares every page with the baseline build:
- Only these grid properties may differ: `columnSpan`, `startNewRow`, `slot`, and a button's sequence.
- A breadcrumb trail added to a page header is also allowed.
- Declared, intended changes (`--changed`) are listed rather than failed:
  - page 0 gains the interface-behaviour region and an optional page-header extension slot (rendered only when
    `AFD_UI_EXT.header_enabled` is true; the standard body says no, so nothing is added to any page);
  - the dashboards 60000-60500 gain their charts and drill-downs;
  - the Help Centre 70000 gains its guide cards;
  - Supplier 30021: the Approve button is shown only for a supplier in onboarding (a defect fix).
- Every existing menu entry must keep its label, icon and target. A new menu entry must be a group of existing
  entries, or open a page that is new in this build (70002-70004).
- Every Navigation Bar entry must be unchanged; new entries are listed ("Help for this page").

Result for this build (baseline: the build of commit f2b4358):
```
navigation menu: 210 baseline entries kept; 17 group entries and 3 new-page entries added
navigation bar: 5 baseline entries kept unchanged; added: page-help
identical 245; layout-only changes 249; other differences 0; navigation problems 0
```

## Navigation
- **Menu groups.** Long module menus are grouped by function, for example Purchase › Receiving and quality.
  See `docs/ui/NAVIGATION_MAPPING.md`.
- **Highlighting.** A detail page highlights its menu entry, its group and its module.
- **Breadcrumbs.** Every full page below a module shows a breadcrumb trail.

## Themes
Light, Dark and System are unchanged:
- The choice is stored on the device (`AF.applyTheme`) and offered in the navigation bar.
- Dark mode has its own chart colours, validated against the dark surface (phase G).

## Motion
- Regions and the page header rise into place over 200 ms, staggered by at most 80 ms. Dialogs scale in over
  180 ms, and their backdrop fades in.
- Buttons, cards and menu rows ease their colour and shadow over 120 ms.
- Only `opacity` and `transform` are animated, so nothing reflows.
- With **prefers-reduced-motion: reduce** every animation is off. This is checked in `tests/e2e/t_ui.js`.

## Loading states
None of these delay anything; they only show while the browser is already waiting.

| State | Behaviour |
|---|---|
| Leaving or submitting a page | A 3 px progress bar runs at the top. It hides itself after 12 s, for example when the request was a file download. |
| A report or chart refreshing | The region is dimmed and shows a shimmer skeleton, and `aria-busy="true"` is set. Both are removed when the refresh ends. |
| Reduced motion | The progress bar and skeleton are static tints, not animations. |

These behaviours come from a static region on the global page (page 0, "Interface behaviour"), which also
covers dialogs. Its script binds to the native APEX events `apexbeforerefresh` and `apexafterrefresh`.

## Mobile and PWA
- Below 640 px:
  - fields stack one per row (the Universal Theme grid);
  - regions use 12 px padding and headings are smaller;
  - report toolbars wrap, and wide tables scroll inside their region;
  - the page itself never scrolls sideways (checked on six pages at 390 px).
- On touch devices, buttons and menu rows are at least 40 px high.
- The existing mobile bottom navigation, the installable PWA (development build) and the online/offline status
  are unchanged.
- No page data is stored offline.

## Charts
Native APEX charts (Oracle JET) use the validated palette `--af-viz-1` / `--af-viz-2`:

| Mode | Series colours | Surface |
|---|---|---|
| Light | #257de0 / #f47230 | #FFFFFF |
| Dark | #338ced / #e76624 | #101B2D |

The form follows the data: a line with markers for a value over months, a funnel in one hue for documents at the
stages of a process, horizontal bars (largest first) for rankings, and vertical bars in order for days past due. Every
chart has a table view beside it, every point and table label opens the documents behind it, and reduced motion
disables chart animation. See `docs/analytics/DASHBOARD_COVERAGE.md`.

## Files

| File | Contents |
|---|---|
| `tools/afgen/ui_layout.py` | Field sizing and packing |
| `tools/afgen/ui_nav.py` | Menu groups, current entries, breadcrumbs |
| `src/ui/css/aferp-modules.css` (and `.min`) | Motion, loading, mobile and chart rules (the "Design system" block) |
| `tools/afgen/build_free_development.py` | The page-0 interface-behaviour region |
| `tools/ui/semantic_compare.py` | Preservation check |
| `tools/ui/audit_report.py` | Generates `GLOBAL_UI_AUDIT.md` |
| `tools/ui/nav_report.py` | Generates `NAVIGATION_MAPPING.md` |
| `tests/e2e/t_ui.js` | Browser test |
