# Incremental APEX component import for hosted applications (all modules)

Use this route to add a module's pages to an **existing** application on apex.oracle.com (or any APEX
instance that you can reach only through App Builder and SQL Workshop) without replacing the application.
It applies to Purchase now and to later modules such as Inventory, Sales and Finance.

## Why it is needed
- App Builder imports a component file only if it is a native APEX export with a **literal** header:
  `p_default_workspace_id`, `p_default_application_id` and `p_default_owner`.
  - The PURCHASE-DEV-1.0 file was built from the APEXlang compiler output, which uses expressions there.
  - App Builder showed *Imported File Workspace ID / Application / Version* blank.
  - APEX 26.2.0 continued anyway; apex.oracle.com (26.2.2) refuses the file: *"File is not a valid Oracle APEX
    component import file."*
- In a native export, page components and shared components are referred to by **internal id**, and these ids
  differ from instance to instance:
  - **Workspace id in the header.** It must be the target workspace's id. Otherwise APEX re-offsets every id,
    the navigation menu is not matched, and the import fails with `WWV_FLOW_LISTS_UK` (tested).
  - **Navigation menu, page group, authorization schemes.** These must carry the target application's ids.
    Otherwise a second "Navigation Menu" would be created.
  - **Ids of components the file creates** (pages, regions, items, list entries…). These are primary keys
    across the whole instance, so they are moved to a fresh random range: an offset in [10^11, 10^12), the
    same convention as `apex_application_install.generate_offset`. Without this, importing into another
    application of the same instance fails with `WWV_FLOW_LIST_ITEMS_PK` (tested).
  - **Universal Theme template ids** (`p_step_template=>…`, `p_plug_template=>…`). These are constants of the
    APEX-provided theme, and APEX writes them as plain literals. The generator still checks each one against
    the target's template list and maps by name if the ids ever differ.
- Page import also has a copy rule. A page export can be imported only into its source application or a copy
  of it (`PAGE_IMPORT_TARGET_NOT_COPY`). The application imported from the module ZIP is its own source, so
  the header must name that application and its workspace.

Nothing here edits component definitions. The generated file is the reference export with ids replaced.

## Files
| File | Purpose |
|---|---|
| `src/apex/purchase/A07_TARGET_COMPONENT_IDS_READ_ONLY.sql` | Read-only. Prints the target's workspace and application ids, lists, page groups, authorization schemes, build options, LOVs, theme templates, pages, and the regions, items and buttons of pages listed in `c_detail_pages`. Runs in SQL Workshop. |
| `export_reference_components.sh` | Exports the module pages, the extra pages and the lists from the **local reference** application with SQLcl `apex export-components`. Writes `reference_f<app>.sql` and `reference_a07.txt`. |
| `apex_retarget.js` | The generator. It is a library and also a Node CLI: `generate`, `html`, `check`. |
| `retarget_page.html` | Page template for the offline generator (`apex_retarget.js html`). |
| `test_apex_retarget.js` | Unit tests on a synthetic export. Needs no database or network. |

## Building a module release (developer, local instance)
1. Install the module into the local reference application (APEXlang/SQLcl route) and test it there.
2. Export the module's components from the reference application:
   `export_reference_components.sh <out> <schema> <pwfile> <connect> <app> <first page> <last page> "<extra pages>" "<list static ids>"`.
   For Purchase this is `… 165858 30000 30999 "2" "navigation-menu"`.
3. Build the offline generator:
   `node apex_retarget.js html --template <out>/reference_f165858.sql --source <out>/reference_a07.txt --owned 30000-30999 --title "<module> <version>" --out APEX_COMPONENT_RETARGET.html`.
4. Test the generator: run A07 in a local workspace that holds an App Builder import of the base application,
   generate the file, import it through App Builder (`tests/e2e/t_appbuilder_import.js`), compare A06 before and
   after, and run the module's browser tests.
5. Ship the HTML, A07 and the generator folder in the release.

## Installing (owner, hosted)
1. SQL Workshop → SQL Scripts: run `A07_TARGET_COMPONENT_IDS_READ_ONLY.sql` (read only). Copy the output from `AFTARGET|1` to `END|…`.
2. Open `APEX_COMPONENT_RETARGET.html` in a browser on your computer. It works offline and uploads nothing.
   Paste the A07 output and click **Check and generate**, then download the file.
3. App Builder → Import → *Application, Page or Component Export* → the downloaded file. Check that
   *Imported File Workspace ID* shows your workspace id, and that the target application is the right one.
   Then replace the components.

The generator refuses to write a file in each of these cases (nothing is changed then):
- the target lacks a shared component or theme template that the pages need;
- the paste is incomplete;
- the target runs an older APEX release;
- an existing page outside the module's page range would be replaced without its content being listed;
- a navigation entry, region, item or button that exists only in the target would be lost.

## Page ranges reserved per module
| Module | Pages |
|---|---|
| Configuration and platform | below 30000 |
| Purchase | 30000–30999 |
| Later modules | Each takes its own range. Pass it with `--owned`. Never reuse a range. |
