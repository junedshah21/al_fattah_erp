# Inventory database architecture (INVENTORY-DEV-1.2)

Inventory is an additive module in schema `WKSP_LABAIK` of Application 165858. It reuses the shared masters
(companies, branches, users and roles, financial years, currencies, units, items, categories, warehouses, storage
locations, numbering, approvals, audit, print, attachments, AFD_CORE security and the AI catalog). It never
creates a second item, warehouse, unit or user master.

## Objects
| Kind | Count | Names |
|---|---|---|
| New tables | 23 | `AFD_INV_SETTINGS`, `AFD_INV_BRANDS`, `AFD_INV_PRODUCT_GROUPS`, `AFD_INV_ITEM_BARCODES`, `AFD_INV_ITEM_LOCATIONS`, `AFD_INV_WAREHOUSE_USERS`, `AFD_INV_BATCHES`, `AFD_INV_ITEM_WH`, `AFD_INV_BALANCES`, `AFD_INV_DOCS`, `AFD_INV_DOC_LINES`, `AFD_INV_LEDGER`, `AFD_INV_COST_LAYERS`, `AFD_INV_LAYER_USES`, `AFD_INV_SERIALS`, `AFD_INV_SERIAL_MOVES`, `AFD_INV_RESERVATIONS`, `AFD_INV_ALLOCATIONS`, `AFD_INV_COUNTS`, `AFD_INV_COUNT_LINES`, `AFD_INV_REPLENISHMENT`, `AFD_INV_EVENT_LOG`, `AFD_INV_SOURCE_LINKS` |
| Columns added to shared masters | 29 | guarded `ALTER TABLE … ADD`, with their check constraints and foreign keys. `AFD_ITEMS` (19): sku, stock_class, brand_id, product_group_id, sales_unit_id, serial_tracked, expiry_tracked, shelf_life_days, storage_requirement, min_stock_qty, max_stock_qty, reorder_level, reorder_qty, safety_stock_qty, lead_time_days, default_warehouse_id, picking_rule, variant_of_item_id, variant_attributes. `AFD_STORAGE_LOCATIONS` (7): parent_location_id, location_kind, location_role, stock_allowed, capacity_qty, allowed_storage, pick_sequence. `AFD_WAREHOUSES` (3): operating_status, capacity_qty, capacity_unit. All are nullable or defaulted; batch tracking reuses the existing `lot_controlled` column |
| Packages | 9 | `AFD_INV_STOCK` (posting engine, locking), `AFD_INV` (settings, capabilities, reservations, batches, serials, reconciliation), `AFD_INV_DOC` (document workflow), `AFD_INV_PUR` (Purchase integration), `AFD_INV_CNT` (counting), `AFD_INV_RPL` (replenishment), `AFD_INV_UI` (page helpers), `AFD_INV_PRINT` (printable documents), `AFD_INV_AI` (read-only AI tools) |
| Views | 41 | `AFD_INV_*_V`; every view is filtered by the user's companies (and warehouses when warehouse restriction is on) |
| Guard triggers | 21 | 14 on engine tables (direct DML refused), ledger append-only, documents/lines/settings/items/locations/warehouses business rules |
| Audit triggers | 28 | row audit of every `AFD_INV_*` table into `AFD_AUDIT_TRAIL`, plus access triggers |
| Integration trigger | 1 | `AFD_INV_PURCHASE_EVENTS` on `AFD_INTEGRATION_EVENTS` (Purchase → Inventory) |
| Reference data | | 19 document types with numbering, 12 read-only AI tools (status NOT_CONNECTED), component registration `INVENTORY-DEV-1.1` (the database layer's label; unchanged in 1.2, which changes only the APEX stage) |

Shared Purchase-phase packages extended in a reviewed, additive way (I30): `AFD_CORE` (module-aware capabilities,
approvals for module INVENTORY, `emit` for Finance events), `AFD_AI` (module filter), the access-grant guard
(`check_grant_change` per module) and the Purchase approval inbox view (module column). Purchase regression
(P80) runs after every change; see TEST_RESULTS.md.

## Stock model
- **Ledger is authoritative.** `AFD_INV_LEDGER` is append-only (update/delete refused). Every quantity in
  `AFD_INV_ITEM_WH` (item × warehouse position) and `AFD_INV_BALANCES` (item × warehouse × location × batch ×
  status) is the sum of ledger rows; `AFD_INV_RECON_V` and `AFD_INV.reconcile_json` prove it.
- **Statuses:** AVAILABLE, QUARANTINE, REJECTED, DAMAGED, BLOCKED, EXPIRED, IN_TRANSIT. Reserved and allocated
  quantities are kept on the balance rows; free = available − reserved. Expected = open purchase order quantity
  plus stock in transit to the warehouse.
- **Posting engine** (`AFD_INV_STOCK`): locks `AFD_INV_ITEM_WH` rows in a deterministic order (item, warehouse),
  checks availability, writes ledger, balances, cost layers and serial moves in one transaction. A failure in any
  line rolls back the whole document. Engine tables accept DML only while the engine's context is set.
- **Negative stock** is off by default (`AFD_INV_SETTINGS.allow_negative_stock = 'N'`).
- **Rounding:** quantity 6 decimals, unit cost 8, value 4; deterministic (ROUND half away from zero).
- **Idempotency:** every posting call carries a request key; a repeated key returns without posting twice. A
  Purchase receipt line can create at most one inventory receipt line (unique source link).

## Costing
- Company policy: `MOVING_AVERAGE` (default) or `FIFO` (cost layers and layer usage).
- The costing method and valuation currency are locked once stock has been posted (guard trigger).
- Back-dating is limited by `backdate_days` (default 7); closed financial years refuse posting.
- Landed cost allocated in Purchase becomes a `COST_ADJUSTMENT` of the receipt stock still on hand (value change
  without quantity); the share of stock already issued is sent to Finance as an `INVENTORY_COST_VARIANCE` event.
- **No financial postings.** A posted document that changes stock value emits an `INVENTORY_VALUE_CHANGE` event to
  FINANCE through `AFD_CORE.emit` (`AFD_INTEGRATION_EVENTS`, source INVENTORY). Finance is not installed; the
  events wait in the queue (page 40911 lists them).

## Entity relationships
```mermaid
erDiagram
  AFD_SAAS_COMPANIES ||--|| AFD_INV_SETTINGS : "policy"
  AFD_ITEMS ||--o{ AFD_INV_ITEM_BARCODES : "barcodes"
  AFD_INV_BRANDS ||--o{ AFD_INV_PRODUCT_GROUPS : "groups"
  AFD_ITEMS ||--o{ AFD_INV_ITEM_LOCATIONS : "default bins"
  AFD_WAREHOUSES ||--o{ AFD_STORAGE_LOCATIONS : "zones..bins"
  AFD_WAREHOUSES ||--o{ AFD_INV_WAREHOUSE_USERS : "access"
  AFD_ITEMS ||--o{ AFD_INV_ITEM_WH : "position"
  AFD_WAREHOUSES ||--o{ AFD_INV_ITEM_WH : "position"
  AFD_INV_ITEM_WH ||--o{ AFD_INV_BALANCES : "by location/batch/status"
  AFD_ITEMS ||--o{ AFD_INV_BATCHES : "batches"
  AFD_INV_BATCHES ||--o{ AFD_INV_BALANCES : ""
  AFD_STORAGE_LOCATIONS ||--o{ AFD_INV_BALANCES : ""
  AFD_INV_DOCS ||--o{ AFD_INV_DOC_LINES : "lines"
  AFD_INV_DOCS ||--o| AFD_INV_DOCS : "reversal of"
  AFD_INV_ITEM_WH ||--o{ AFD_INV_LEDGER : "movements"
  AFD_INV_LEDGER ||--o{ AFD_INV_COST_LAYERS : "FIFO layers"
  AFD_INV_COST_LAYERS ||--o{ AFD_INV_LAYER_USES : "consumed by"
  AFD_INV_SERIALS ||--o{ AFD_INV_SERIAL_MOVES : "history"
  AFD_INV_LEDGER ||--o{ AFD_INV_SERIAL_MOVES : ""
  AFD_INV_ITEM_WH ||--o{ AFD_INV_RESERVATIONS : "reserved"
  AFD_INV_RESERVATIONS ||--o{ AFD_INV_ALLOCATIONS : "allocated to balances"
  AFD_INV_COUNTS ||--o{ AFD_INV_COUNT_LINES : "count sheet"
  AFD_INV_COUNTS }o--o| AFD_INV_DOCS : "variance adjustment"
  AFD_INV_ITEM_WH ||--o{ AFD_INV_REPLENISHMENT : "recommendations"
  AFD_INTEGRATION_EVENTS ||--o| AFD_INV_EVENT_LOG : "processing"
  AFD_INV_DOCS ||--o{ AFD_INV_SOURCE_LINKS : "Purchase source lines"
```
Every `AFD_INV_*` table carries `company_id`; foreign keys to shared masters: items, warehouses, storage
locations, units, cost centres, projects, branches, categories, currencies and integration events.

## Installation scripts
| Script | Contents |
|---|---|
| I00 | read-only preflight; lists every invalid object of the schema and classifies it (unrelated, invalid ERP object, needed by ERP objects) |
| I05 | invalid-object baseline: records once, before any change, the pre-existing unrelated invalid objects in two installation control tables (AFD_INV_INSTALL_BASELINE, AFD_INV_INSTALL_BASELINE_OBJ); refuses while an ERP object is invalid or depends on an invalid object |
| I10 | guarded `ALTER TABLE … ADD` on shared masters |
| I20 | guarded `CREATE TABLE`/`INDEX` of the 23 tables |
| I30 | reviewed shared-package changes (module-aware AFD_CORE, AFD_AI, grant guard, approval inbox view, shared audit triggers) |
| I31 | Inventory specifications, views, guard triggers and bodies in dependency order |
| I35 | audit and access triggers |
| I40 | reference data (insert-if-missing) |
| I50 | Purchase integration trigger and company settings; no historical backfill |
| I60 | optional synthetic demo data through the APIs (company AFPDEMO) |
| I80 | functional tests, everything rolled back |
| I90 | read-only verification, including the invalid-object gate |
| I99 | removes Inventory objects (and the two baseline tables) only while they hold no data |

Every script is idempotent, checks that it runs in `WKSP_LABAIK`, and works in SQL Workshop → SQL Scripts.

**Invalid-object gate.** ERP objects are the schema's `AFD_` objects. Every script from I10 to I60 requires the
I05 baseline before it changes anything; I10 and I20 check it in every statement, because SQL Workshop continues
after an error. Every script ends by compiling invalid `AFD_` objects only, then runs the gate (also part of
I90 and A05). The gate stops when an object is invalid that is not in the baseline, an `AFD_` object is invalid, or
an `AFD_` object depends on an invalid object, directly or through other objects. Dependencies are followed through
USER_DEPENDENCIES, and a package or type body counts with its specification. Objects of other applications are only
read, never compiled or changed.
