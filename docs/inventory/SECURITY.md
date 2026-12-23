# Inventory security (INVENTORY-DEV-1.1)

Inventory uses the existing security model. There is no separate user list, role table or login:
- **Who you are:** the APEX login of Application 165858.
- **What you may do:** `AFD_SEC_USER_ACCESS` (Configuration → Company & Branch Access / Inventory access page
  40117), with module code `INVENTORY`.

Every check runs **in the database**, so a hand-made URL, a modified page or a direct call cannot bypass it.

## Capabilities (module INVENTORY, per company)
| Capability | Allows |
|---|---|
| VIEWER | read Inventory data of the company (every granted user has it) |
| REQUESTER | create, submit and cancel material issues (requests) and material returns |
| RECEIVER | create, edit, submit and post stock documents; receive, put away, pick, transfer, count, reserve |
| INSPECTOR | quality releases |
| APPROVER | approve or reject submitted documents, count variances and replenishment recommendations |
| ADMIN | everything above, plus settings, masters, warehouse users, access grants and historical reconciliation |

Checks are made by `AFD_CORE.has_access(company, capability, 'INVENTORY')` and by the `AFD_INV.assert_cap` /
`assert_wh` calls at the start of every API.

## Warehouse access
- **Restriction setting:** when `AFD_INV_SETTINGS.restrict_warehouse_access = 'Y'`, a user works only in
  warehouses listed for them in `AFD_INV_WAREHOUSE_USERS`.
- **Access levels:** VIEW, OPERATE or MANAGE.
- **Enforcement:** views filter by the user's warehouses, and every posting checks `assert_wh(…, 'OPERATE')`.

## Company and branch isolation
- **Views:** every `AFD_INV_*_V` view is filtered by `AFD_INV_MY_COMPANIES_V` (the companies the user is granted).
- **APIs:** they check the company of the record, not a company passed in by the page.
- **Records:** a record can never move to another company (guard triggers).
- **Tested:** `t_inventory_isolation.js`, with two real users on two companies, passed 28/28. It checks lists,
  detail pages, barcodes, document actions, hand-made URLs, and grants made by a user to themselves.

## Approvals
- **Separation of duties:** the person who submitted a document cannot approve it ("Segregation of duties: you
  cannot approve a document you submitted.").
- **One level per person:** a user who approved one level of a document cannot approve another level of it.
- **Self-approval:** allowed only when the company setting `self_approval = 'Y'` **and** no other active
  approver or administrator exists for Inventory in that company. This uses the shared
  `AFD_CORE.self_approval_effective(…, 'INVENTORY')`.
- **When approval is required** (company settings):
  - opening stock, issues, transfers, adjustments, write-offs, count variances and reversals, each switchable;
  - any document at or above the high-value threshold. Goods receipts, quality releases and supplier returns
    follow the Purchase decisions instead.
- **Inbox:** approvals appear in the shared approval inbox (module column) and on page 40002.

## Integrity controls
- **Guard triggers (21):**
  - the engine tables (ledger, balances, positions, layers, serials, reservations, allocations) accept changes
    only from the posting engine;
  - the ledger is append-only;
  - posted documents cannot be edited;
  - documents are cancelled or reversed, never deleted;
  - the costing method and valuation currency lock after the first posting;
  - item tracking flags lock after the first movement.
- **Negative stock:** refused by default (`allow_negative_stock = 'N'`).
- **Concurrency:**
  - `AFD_INV_ITEM_WH` rows are locked in a fixed order;
  - request keys make every posting idempotent;
  - concurrency tests: 8 passed, 0 failed.
- **Audit:** 28 audit triggers write every insert, update and cancellation to the shared `AFD_AUDIT_TRAIL` (page
  40913). Document history is recorded in `AFD_DOC_HISTORY`.

## AI tools
- **What exists:** 12 read-only tools (metadata in `AFD_AI_TOOLS`, code in package `AFD_INV_AI`).
- **Status:** NOT_CONNECTED. No AI service is connected and none is paid for.
- **Access:** each tool checks the same capabilities as the pages and returns only the user's companies.
- **Limits:** no tool can change stock (I90 checks "AI tools able to change stock: 0").

## Secrets and personal data
- **Credentials:** none in the scripts, pages or tests. Test scripts read passwords from local files outside the
  repository.
- **Demo data:** fictional, on company AFPDEMO only.

## Known security limitation of the development edition
`AFERP_DEV_OWNER` (the single development owner) administers every company. This is the shared rule of the
development edition, unchanged by Inventory. A production edition must remove it.
