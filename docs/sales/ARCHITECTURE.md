# Sales & Distribution Management — architecture (SALES-DEV-1.0)

Sales extends the existing Application 165858 (workspace LABAIK, schema WKSP_LABAIK) in place. It adds AFD_SAL_*
objects, Sales pages 20000–29999, navigation entries and the Sales card on page 2 (Modules). It reuses the
Configuration, Purchase and Inventory foundations that are already installed. Nothing else is replaced.

## 1. What was reviewed before designing (and what is reused)

| Existing part | Reviewed object | How Sales uses it |
|---|---|---|
| Companies, branches, departments | AFD_SAAS_COMPANIES, AFD_SAAS_BRANCHES, AFD_SAAS_DEPARTMENTS | Every Sales row has `company_id`; documents carry `branch_id`; sales teams reference departments |
| Access control | AFD_SEC_USER_ACCESS (grants per user, company, module, capability), AFD_CORE.has_access / assert_access / check_row_access, AFD_SEC_USER_ACCESS_GUARD | Module code `SALES`; six new capability values (§6) added to the grant check constraint (superset) |
| Approvals | AFD_CORE.approval_start / approval_act / can_approve, AFD_APPROVAL_TASKS, AFD_CFG_APPROVAL_WORKFLOWS / LEVELS / LIMITS | All Sales approvals; workflows per document type, limits by role, segregation of duties and the self-approval rule |
| Numbering and history | AFD_CORE.next_doc_no, AFD_CFG_DOCUMENT_SEQUENCES, AFD_DOC_COUNTERS, AFD_CORE.history, AFD_DOC_HISTORY | Every Sales document number and every status change |
| Notifications, request keys | AFD_CORE.notify, AFD_CORE.claim_request (AFD_REQUEST_KEYS) | Approval requests; double-submit protection |
| Integration outbox | AFD_CORE.emit, AFD_INTEGRATION_EVENTS (idempotency key, status) | Finance events (§8); no parallel ledger |
| Currency, units, tax | AFD_CORE.base_currency / fx_rate / round_amt / convert_qty / tax_rate, AFD_CFG_CURRENCIES, AFD_CFG_EXCHANGE_RATES, AFD_CFG_UNITS, AFD_ITEM_UOM_CONVERSIONS, AFD_CFG_TAX_CODES, AFD_PAYMENT_TERMS, AFD_INCOTERMS | Prices, conversion to base currency, unit conversion to the item base unit, GST/VAT rates, terms |
| Item and warehouse masters | AFD_ITEMS (with the Inventory extension: stock class, serial/expiry tracking, picking rule, sales unit), AFD_ITEM_CATEGORIES, AFD_WAREHOUSES, AFD_STORAGE_LOCATIONS, AFD_INV_BRANDS, AFD_INV_PRODUCT_GROUPS | Sold items, product analysis; Sales-only item attributes (HSN/SAC, cess, minimum selling price) are kept in AFD_SAL_ITEM_TAX, so AFD_ITEMS is not altered |
| Inventory engine | AFD_INV (reserve, allocate, release, cancel_reservation, free_qty, availability_json, unit_cost), AFD_INV_DOC (pick_reservation, issue_reservation, create_doc, add_line, submit, post, reverse), AFD_INV_LEDGER | All stock effects. Sales never writes an AFD_INV_* table |
| Print engine | AFD_PRINT (t_doc, render, templates in AFD_CFG_DOCUMENT_TEMPLATES) | Quotation, order confirmation, pick and packing lists, delivery challan, invoices, notes, return |
| AI registry | AFD_AI (catalog, invoke; status NOT_CONNECTED), AFD_AI_TOOLS | Ten read-only Sales tools through a new provider AFD_SAL_AI |
| Installer | tools/afgen/inventory_install.py (guarded DDL, invalid-object baseline and gate), A05–A08 and the offline component generator of INVENTORY-DEV-1.2 | Same structure: S00–S99 database scripts and A05–A08 APEX scripts |
| UI | apexgen / apxw / purchase_pages helpers, application stylesheet `aferp-modules.css` (application-level CSS File URLs), PWA | Same helpers. The module stylesheet `aferp-modules.css` (root level, loaded by the application CSS File URLs) keeps every INVENTORY-DEV-1.2 rule and adds 18 lines of Sales rules (credit badges, compact tables); the PWA settings of the application apply to the Sales pages unchanged |

The hosted schema also contains old SALES_* tables of another application. Sales does not read, change or reuse
them. Its objects all start with `AFD_SAL_`.

## 2. Changes to shared objects (reviewed, backward compatible)

| Object | Change | Why |
|---|---|---|
| AFD_SEC_USER_ACCESS check constraint AFD_SECACC_CAP_CK | Re-created as a superset: the existing ten values plus SALES_REP, CUSTOMER_MANAGER, PRICING_MANAGER, CREDIT_CONTROLLER, DISPATCHER, BILLING_CLERK | Sales capabilities; every existing grant stays valid |
| AFD_CORE (package) | `module_setting` reads AFD_SAL_SETTINGS for module SALES; `check_master_access` also accepts a Sales administrator; `default_prefix` gains the Sales prefixes | Sales self-approval and approval fallback; shared masters editable by the administrator of any installed module; readable default numbers |
| AFD_AI (package) | Provider AFD_SAL_AI for module SALES | Read-only Sales assistant tools |
| AFD_CFG_DOCUMENT_TYPES | Sales document types inserted when missing (existing SALES_ORDER, SALES_QUOTATION, SALES_INVOICE, CREDIT_NOTE, DELIVERY_NOTE are reused, not duplicated) | Numbering and approval routing |

Purchase and Inventory behaviour is unchanged. The Purchase (P80) and Inventory (I80) tests are run again after
the change to prove it.

## 3. Database objects

All Sales tables have company scope (`company_id`, foreign keys to company-scoped masters through
`(id, company_id)` pairs), audit columns and `row_version`. Quantities use `number(20,6)`, prices
`number(22,6)`, money `number(22,4)` (rounded to the currency's minor units), rates `number(24,10)`.

| Area | Tables |
|---|---|
| Settings | AFD_SAL_SETTINGS |
| Customers | AFD_SAL_CUST_CATEGORIES (categories and groups), AFD_SAL_CUSTOMERS, AFD_SAL_CUST_CONTACTS, AFD_SAL_CUST_ADDRESSES, AFD_SAL_CUST_DOCUMENTS (BLOB, size-limited), AFD_SAL_CUST_ASSIGNMENTS |
| Organization | AFD_SAL_ORGS, AFD_SAL_TEAMS, AFD_SAL_REPS (employees, agents, brokers, dealers, distributors), AFD_SAL_TERRITORIES (hierarchy), AFD_SAL_TERRITORY_REPS, AFD_SAL_CHANNELS |
| Item tax data | AFD_SAL_ITEM_TAX (HSN/SAC, GST tax code, cess, minimum selling price, sellable flag) |
| Pricing | AFD_SAL_PRICE_LISTS, AFD_SAL_PRICE_LINES, AFD_SAL_PRICE_HISTORY, AFD_SAL_DISCOUNT_RULES |
| Pre-sales | AFD_SAL_ENQUIRIES, AFD_SAL_ENQUIRY_LINES, AFD_SAL_FOLLOWUPS, AFD_SAL_QUOTES, AFD_SAL_QUOTE_LINES |
| Contracts | AFD_SAL_CONTRACTS, AFD_SAL_CONTRACT_LINES, AFD_SAL_CONTRACT_SCHEDULES |
| Orders | AFD_SAL_ORDERS, AFD_SAL_ORDER_LINES, AFD_SAL_ORDER_SCHEDULES, AFD_SAL_ORDER_RESERVATIONS, AFD_SAL_ORDER_REVISIONS |
| Credit | AFD_SAL_CREDIT_POLICIES, AFD_SAL_CREDIT_REQUESTS |
| Fulfilment | AFD_SAL_PICK_LISTS, AFD_SAL_PICK_LINES, AFD_SAL_PACKAGES, AFD_SAL_PACKAGE_LINES, AFD_SAL_DELIVERIES, AFD_SAL_DELIVERY_LINES, AFD_SAL_INV_LINKS |
| Billing | AFD_SAL_INVOICES, AFD_SAL_INVOICE_LINES, AFD_SAL_GST_REQUESTS, AFD_SAL_GST_LOG |
| Returns and notes | AFD_SAL_RETURNS, AFD_SAL_RETURN_LINES, AFD_SAL_NOTES, AFD_SAL_NOTE_LINES |
| Commission and targets | AFD_SAL_COMMISSION_RULES, AFD_SAL_COMMISSIONS, AFD_SAL_TARGETS |
| Finance readiness | AFD_SAL_ADVANCES (customer advance references only) |
| Installation control | AFD_SAL_INSTALL_BASELINE, AFD_SAL_INSTALL_BASELINE_OBJ |

The object inventory with every column's purpose is in `docs/sales/OBJECT_INVENTORY.md`, generated from the DDL.

### Packages

| Package | Responsibility |
|---|---|
| AFD_SAL | Settings, Sales access checks (capabilities, rep restriction, customer access), engine flag, helpers, customers (approval, hold/release, credit limit changes), credit exposure and credit check |
| AFD_SAL_PRICE | Price resolution (priority rules), discount rules, minimum price and discount limits, tax calculation (GST CGST/SGST/IGST/cess, VAT), rounding, GSTIN/PAN validation |
| AFD_SAL_DOC | Enquiries, quotations (revisions, acceptance, conversion), contracts (amendments, releases), orders (submit, approve, confirm, amend, cancel, close), approvals, totals recalculation |
| AFD_SAL_FUL | Reservations through AFD_INV, backorder allocation, reservation reconciliation, pick lists, packing, deliveries, dispatch through AFD_INV_DOC.issue_reservation, proof of delivery, reversal |
| AFD_SAL_BILL | Invoices from dispatches and services, posting, cancellation, credit/debit notes, e-invoice and e-way bill payload preparation |
| AFD_SAL_RET | Return authorization, warehouse receipt (MATERIAL_RETURN into quarantine), inspection (QUALITY_RELEASE), replacement orders, closure |
| AFD_SAL_COM | Commission calculation, adjustments and approval; targets, achievement and pipeline |
| AFD_SAL_FIN | Finance integration events: idempotency keys, payload, re-queue of rejected events |
| AFD_SAL_UI, AFD_SAL_PRINT, AFD_SAL_AI | APEX helpers, printable documents, read-only assistant tools |

Views (`AFD_SAL_*_V`) give every page and report its rows, already limited to the companies (and, for restricted
sales representatives, the customers) the user may see.

## 4. Document lifecycles

| Document | Statuses | Notes |
|---|---|---|
| Customer | DRAFT → PENDING_APPROVAL → ACTIVE ⇄ ON_HOLD; BLOCKED; INACTIVE | Only ACTIVE customers can receive quotations converted to orders, orders, deliveries and invoices |
| Enquiry | OPEN → QUOTED / LOST / CANCELLED | Probability and expected value feed the pipeline (shown separately from confirmed revenue) |
| Quotation | DRAFT → SUBMITTED → APPROVED → ACCEPTED → PARTIALLY_ORDERED → ORDERED; REJECTED, CUSTOMER_REJECTED, EXPIRED, CANCELLED, SUPERSEDED (by a revision) | Conversion locks the quotation lines and refuses more than the open quantity |
| Contract / blanket agreement | DRAFT → SUBMITTED → ACTIVE → CLOSED / EXPIRED / CANCELLED; AMENDMENT (revision) | Release orders use the contract price and refuse more than the contract quantity or value |
| Sales order | DRAFT → SUBMITTED → APPROVED → CONFIRMED → PARTIALLY_DISPATCHED → DISPATCHED → CLOSED; AMENDMENT; CANCELLED | Credit check and reservation at confirmation; amendment cannot reduce a line below what is dispatched |
| Pick list | OPEN → PARTIALLY_PICKED → PICKED → CLOSED / CANCELLED | Picks move allocated stock to the dispatch area through AFD_INV_DOC.pick_reservation |
| Delivery | DRAFT → AUTHORIZED → PACKED → DISPATCHED → DELIVERED; CANCELLED; REVERSAL_PENDING → REVERSED | Dispatch posts the stock issue exactly once per line |
| Invoice | DRAFT → SUBMITTED → APPROVED → POSTED; CANCELLED | Number allocated at posting (no gaps from deleted drafts); cancellation only before any credit note or return |
| Return | DRAFT → SUBMITTED → APPROVED → PARTIALLY_RECEIVED → RECEIVED → INSPECTED → CLOSED; CANCELLED | |
| Credit / debit note | DRAFT → SUBMITTED → APPROVED → POSTED; CANCELLED | |
| Commission entry | CALCULATED → APPROVED; CANCELLED | Payment is a Finance responsibility |

Every transition is a package procedure that locks the document (`select … for update`), checks `row_version`
where a form value is used, checks the capability, writes AFD_DOC_HISTORY and refuses an invalid transition.
Guard triggers refuse status, number, total and quantity-tracking changes made outside the packages.

## 5. Pricing, tax and rounding

**Price resolution** (`AFD_SAL_PRICE.resolve`): only ACTIVE price lists in the document currency whose dates cover
the document date are considered. The order of priority is:
1. a price list for the customer;
2. a price list for the customer's group;
3. an active promotional list;
4. the customer's assigned list;
5. the standard list.

Within the same level, the lower `priority` number wins. Within a list, the quantity break with the highest
`min_qty` not above the line quantity (in the price line's unit) wins. The chosen list, line and price are copied
to the document line (`price_list_id`, `price_source`, `list_price`), so later price-list changes do not alter
existing documents. Discount rules (customer, group, item, category; percentage, by quantity or amount tier) add
the best applicable rule discount. Manual prices are allowed and marked `MANUAL`.

**Approval triggers on a line:**
- discount above the rep's limit (`max_rep_discount_pct`) or above the price line's `max_discount_pct`;
- net unit price below the item's minimum selling price.

**Tax (`AFD_SAL_PRICE.line_tax`).** The regime is set per company:
- **GST_IN:**
  - same supplier and place-of-supply state: CGST and SGST, half the rate each;
  - different states: IGST;
  - export or SEZ under bond/LUT: zero-rated;
  - export or SEZ with payment: IGST;
  - cess is a percentage of the taxable value;
  - the supplier state comes from the settings' GSTIN, the place of supply from the ship-to address.
- **VAT:** one rate.
- **NONE:** no tax.

**Rounding:**
- **Prices:** for tax-inclusive price lists, the taxable value is the gross amount divided by 1 + rate.
- **Lines:** each line amount and each tax component is rounded half-up to the currency's minor units (2 for INR,
  AED, USD).
- **Document totals:** the sum of the rounded line values.
- **Invoice round-off:** optional, to the nearest whole unit (setting `invoice_round_off`). It is shown on its own
  line.
- **Base currency:** values are converted with the document exchange rate and rounded once.

## 6. Security

**Capabilities (module SALES)**, granted in AFD_SEC_USER_ACCESS through the existing grant page and guard:

| Capability | Allows |
|---|---|
| VIEWER | Read Sales data of the company |
| SALES_REP | Enquiries, quotations, orders, contract releases, return requests |
| CUSTOMER_MANAGER | Customers, contacts, addresses, documents |
| PRICING_MANAGER | Price lists, discount rules, item tax data, commission rules |
| APPROVER | Sales approvals (within approval limits) |
| CREDIT_CONTROLLER | Credit limits, holds and releases, credit override decisions |
| DISPATCHER | Pick lists, packing, deliveries, proof of delivery, return receipts |
| BILLING_CLERK | Invoices, credit and debit notes, e-invoice and e-way bill preparation |
| ADMIN | All of the above, plus settings, organization, territories, targets |

**Stock steps need Inventory grants too.** The Inventory engine keeps its own checks:
- reserving needs Inventory REQUESTER or RECEIVER;
- picking, dispatch and return receipts need Inventory RECEIVER and warehouse OPERATE access;
- inspection of returns needs Inventory INSPECTOR.

Sales never bypasses these checks.

**Other controls:**
- **Restricted representatives.** When `restrict_rep_access = 'Y'`, a user who is only a SALES_REP sees and works
  only on the customers assigned to them (through AFD_SAL_REPS.user_name).
- **Server-side enforcement.** Package APIs check every action. Row triggers check direct writes from forms, and
  guard triggers protect status and tracking columns. APEX session state protection and native CSRF tokens apply
  to all pages.
- **Escaping.** Report columns are escaped by default; dynamic HTML uses `apex_escape`.
- **No SQL injection.** No SQL is built from user input; dynamic SQL uses bind variables only.
- **Approvals.** The self-approval rule is the shared one: allowed only when the company setting allows it AND
  nobody else holds the capability. Credit overrides need CREDIT_CONTROLLER, and the requester can never decide
  them.

## 7. Inventory integration

| Sales step | Inventory call | Effect |
|---|---|---|
| Order confirmation, manual reserve, backorder allocation | `AFD_INV.reserve(..., p_source_module => 'SALES', p_source_doc_type => 'SALES_ORDER', p_source_line_id => <AFD_SAL_ORDER_RESERVATIONS id>, p_partial => 'Y' when backorders are allowed, p_request_key => …)` | Reservation under the item-warehouse lock: overselling is impossible, concurrent orders queue on the lock |
| Release, cancellation, expiry clean-up | `AFD_INV.release`, `AFD_INV.cancel_reservation` | Free quantity restored |
| Picking | `AFD_INV.allocate(reservation, picked qty)` then `AFD_INV_DOC.pick_reservation` | FEFO/FIFO allocation by the item's picking rule, batches and serial units, moved to the dispatch area |
| Dispatch | `AFD_INV_DOC.issue_reservation(reservation, qty, request key 'SAL-DLV-<line>-<res>')` | One posted MATERIAL_ISSUE per reservation and delivery line; the request key and AFD_SAL_INV_LINKS (unique per line and kind) make it exactly-once; cost of goods sold is read from the ledger value of that issue |
| Dispatch reversal | `AFD_INV_DOC.reverse` then `submit`/`post` (Inventory approval if configured) | REVERSAL_PENDING until the reversal is posted |
| Return receipt | `AFD_INV_DOC.create_doc('MATERIAL_RETURN')`, `add_line` (to QUARANTINE at the original issue unit cost), `submit`, `post` | Stock back in quarantine, valued at the cost it left with |
| Return inspection | `AFD_INV_DOC.create_doc('QUALITY_RELEASE')` lines QUARANTINE → AVAILABLE (restock), DAMAGED or REJECTED | Restocking and quarantine integration |

Quantities on Sales lines are in the line's unit. The base quantity (`qty_base`) is converted with
`AFD_CORE.convert_qty`, and Inventory is always called in base units. The stock ledger is only Inventory's. Sales
keeps the links (AFD_SAL_INV_LINKS, AFD_SAL_ORDER_RESERVATIONS) for traceability and reconciliation
(`AFD_SAL_FUL.reconcile_json`).

## 8. Finance integration readiness

**No ledger, receivable, receipt allocation, bank or settlement records exist.** Finance is not installed. Credit
exposure is a documented provisional Sales figure:

  open confirmed orders + dispatched-not-invoiced + posted invoices − posted credit notes + posted debit notes

It counts every posted invoice as unpaid, because no receipts exist yet.

**Events.** AFD_SAL_FIN emits through `AFD_CORE.emit` to target module FINANCE (status PENDING until a future
Finance module acknowledges). Each event has an idempotency key such as `SAL:INV:POST:<invoice id>`. A re-queue of a
REJECTED event adds a new key suffix and keeps the history. The events are:

| Event | Contents |
|---|---|
| SALES_INVOICE_POSTED | Revenue, tax by component, customer, due date |
| SALES_INVOICE_REVERSED | |
| SALES_COGS | Cost of goods sold from the Inventory ledger |
| SALES_CREDIT_NOTE_POSTED, SALES_DEBIT_NOTE_POSTED, and their reversals | |
| SALES_RETURN_RECEIVED | |
| CUSTOMER_ADVANCE_REFERENCE | |
| COMMISSION_LIABILITY | |

## 9. GST e-invoice and e-way bill readiness

**What exists:**
- **Validation:** configurable GSTIN validation (format, state code and check character) and PAN format checks.
- **Payload preparation:** e-invoice payloads follow the published JSON structure (version recorded in the
  payload). E-way bill payloads are prepared for movements above the configured threshold.
- **Request tracking:** AFD_SAL_GST_REQUESTS holds each payload with status PREPARED or VALIDATION_FAILED, and
  AFD_SAL_GST_LOG keeps the error history.

**What is not done:**
- **No government API is called.** No IRN, acknowledgement or e-way bill number is generated.
- **Reference fields** are filled only by manual entry of a reference obtained outside this system. They are
  marked `MANUALLY_RECORDED`, with format checks.
- **Legal status.** Development payloads are not legally registered invoices. Statutory rules must be verified by
  a qualified person before commercial use.

## 10. APEX pages

Sales pages are 20000–29999, native APEX components built with the shared generator helpers. The final list is in
`docs/sales/PAGE_INVENTORY.md`. The installation imports only:
- the Sales pages;
- page 2 (Modules), with its Sales card now linked;
- the Navigation Menu, with the Sales entries added.

No application attributes, theme, authentication or CSS/JS File URLs are imported. The root-level static file
`aferp-modules.css` gets new content: every INVENTORY-DEV-1.2 line unchanged, plus 18 lines of Sales rules (the
packager refuses a stylesheet that drops an Inventory line). The owner replaces it in App Builder before the import
(INSTALLATION.md step 7).
