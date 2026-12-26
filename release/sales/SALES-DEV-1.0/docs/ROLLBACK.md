# SALES-DEV-1.0 — going back

Sales is additive. Going back never requires deleting the application, reinstalling the database or removing
Configuration, Purchase or Inventory data.

## What can stay
The Sales database objects and pages only act for users with a Sales grant for a company (Sales setup → Sales
access):
- a user without such a grant sees none of that company's Sales data;
- the packages refuse such a user's actions on its documents.

S80 tests this: "another company's administrator sees no orders, customers or invoices of this company" and "cannot
act on an order". Leaving the objects and pages installed is therefore safe.

## Database: `sql/S99_ROLLBACK_EMPTY_INSTALL.sql`
- **When it removes anything:** only while **every** AFD_SAL_* table is empty. The per-company settings row is
  removed with the objects.
- **What it removes:**
  - the Sales triggers, views and packages;
  - the foreign keys between Sales tables (customers and price lists reference each other, so they go first);
  - the Sales tables, then the two baseline tables of S05;
  - the 12 Sales AI tools and the 2 component registrations.
- **What it keeps:** the S10 capability superset, the Sales document types and the module-aware AFD_CORE/AFD_AI
  (S30). They are backward compatible and do nothing without Sales.
- **What it never touches:** Configuration, Purchase, Inventory or legacy `SALES_*` tables, or any object of another
  application.
- **When it refuses:**
  - any Sales table holds data: `ORA-20003 Rollback refused: these tables hold data: …`;
  - a table outside Sales references a Sales table: `ORA-20003 Rollback refused: table … references Sales tables.
    Nothing was changed.`
- **Interrupted run:** the script can be run again after an interrupted run.

Tested on the replica of the hosted schema (SQL Workshop):
- on an empty installation: `Sales database objects removed.`, 0 Sales objects left, and the 12 unrelated invalid
  objects unchanged;
- after an interrupted run: same result;
- with the demo data present: refused with ORA-20003; every row count was identical before and after.

Sales documents are business records. Removing them is a deliberate data decision for the owner, after an
export. No script of this release deletes them.

## APEX
- **Normal case:** leave the 118 Sales pages, page 2 and the navigation as they are.
- **Pages damaged:** if a Configuration, Purchase or Inventory page was damaged (A08 reports `DIFFERS`), the step 1
  safety export restores the whole application. That is a full application replacement: do it only together with
  the developer. It also restores page 2, the navigation and the static files of that moment.
- **Stylesheet:** the new `aferp-modules.css` contains every Inventory rule unchanged. Putting the INVENTORY-DEV-1.2
  file back is possible, but it only removes the Sales styling.
