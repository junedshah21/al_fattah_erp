# Known limitations (SALES-DEV-1.0)

## Testing and hosting
- **Not run on apex.oracle.com.** Nothing of this release has been run on the hosted application (APEX 26.2.2).
  Every result comes from local instances: Oracle Database 23ai Free with APEX 26.2.0 and ORDS. That includes the
  replica of the hosted application (HOSTSIM, application 865858, in the INVENTORY-DEV-1.2 state), driven through SQL
  Workshop and the App Builder UI as the owner will. The hosted installation is the owner's, following
  INSTALLATION.md, and needs the owner's authorization.
- **INVENTORY-DEV-1.2 hosted acceptance is still outstanding:**
  - the A06 before/after preservation comparison of the Inventory installation;
  - the hosted functional acceptance of Inventory.

  INSTALLATION.md step 0 makes both a precondition of the Sales installation. Neither is reported as done here.
- **Legacy `SALES_*` tables.** Their real names and contents in the hosted schema are not known here. The replica
  used three synthetic stand-ins. S00 lists whatever `SALES_*` tables exist; Sales never reads, changes or reuses them.
- **Pages the crawl cannot reach.** The browser crawl opens 106 of the 118 Sales pages directly or through links.
  The other 12 open only from a document in a particular state:

  | Page | What it is |
  |---|---|
  | 20105 | customer document download |
  | 20305 | quote an enquiry |
  | 20315 | record customer acceptance |
  | 20503 | create pick list |
  | 20513, 20514 | package, package contents |
  | 20515 | proof of delivery |
  | 20516 | record e-way bill |
  | 20517 | create delivery |
  | 20612 | add note line |
  | 20702 | add return line |
  | 20705 | receive part of a return |

  The workflow test `t_sales_flow.js` opens them in their states.
- **Local test data.** The local development schema (LABAIK) holds the synthetic data of repeated test runs:
  - customers, quotations, orders, deliveries, invoices, returns and notes created by the flow test in the demo company
    AFSDEMO;
  - Inventory adjustments that topped up demo stock (for example ADJ-2026-00002 in AFSDEMO, warehouse WH-MUM);
  - the QA companies AFPQAN and AFPQAS with the Sales isolation fixture (`tests/e2e/sales_isolation_fixture.sql`);
  - one local data correction made during development: the first demo pick list was created before pick lists were
    numbered, and was given the number PCK-2026-00001 directly by SYS. The guard trigger AFD_SAL_ENGINE_G8 was
    disabled for that one statement and then re-enabled. This is not part of any release script. A fresh
    installation numbers every pick list through the PICK_LIST series (S80 checks this).

## Function (by design in this edition)
- **No payments, receipts or bank balances.**
  - Credit exposure is **provisional**: open orders + dispatched not invoiced + posted invoices − credit notes + debit
    notes. Every posted invoice counts as unpaid.
  - No receivable is shown as settled.
- **No Finance ledger.** Sales writes idempotent events (invoice posted, credit/debit note, return, cost of goods
  sold) to the shared integration outbox AFD_INTEGRATION_EVENTS for a future Finance module. No journal is posted.
- **E-invoice and e-way bill: readiness only.**
  - Sales prepares and validates the payloads, and the dispatch/generation steps are recorded.
  - No government API is called, and no IRN, acknowledgement or e-way bill number is generated or shown as
    registered.
- **AI assistant:** 12 read-only Sales tools are registered with status NOT_CONNECTED. No model is called, and no tool
  can change data.
- **No external email.** Follow-ups are recorded by people, and notifications appear in the application only.
- **Forecasts** show weighted pipeline (enquiries, open quotations) and order backlog, labelled "not revenue". Revenue
  reports use posted invoices and notes only.
- **Customer documents** are stored in the database, size-limited. Without DBMS_CRYPTO there is no content hashing
  for them.
- **Exchange rates.**
  - A customer whose currency has no exchange rate to the company currency is listed in the credit exposure page
    with a note.
  - Credit checks and documents for that customer are refused until the rate is added under Configuration →
    Exchange Rates.
- **Button visibility.** Create, Save and Remove buttons are offered to users who hold the needed capability in at
  least one of their companies. The database guards then check the capability for the record's own company, and
  refuse the write otherwise.

## Hosted application specifics
- **Stylesheet step side effect.** Saving `aferp-modules.css` in App Builder resets the application's checksum salt
  (APEX behaviour). Links with a checksum copied before that step stop working; pages opened from the menu are not
  affected.
- **Purchase page-level links (unchanged).** Purchase pages still link `css/aferp-modules#MIN#.css?v=pur1` from their
  own page attributes. Where that file is absent, the browser gets a 404 for it, but the module rules come from the
  application-level file. This is unchanged since INVENTORY-DEV-1.2.

## Fixed during the SALES-DEV-1.0 rehearsal
- **S99 left 8 tables behind:** customers and price lists reference each other, so no drop order existed. S99 now
  drops the foreign keys between Sales tables first. It also refuses if another table references Sales tables, and
  it can be run again after an interrupted run.
- **Credit exposure page (20407):** one customer without an exchange rate made the page fail for the whole company.
  The page now lists that customer with a note.
- **Write buttons:** Create, Save and Remove on Sales setup and pricing pages were shown to restricted
  representatives. The guards refused the writes, but the buttons should not have appeared. All 103 write buttons
  now carry the capability of the table's guard.
