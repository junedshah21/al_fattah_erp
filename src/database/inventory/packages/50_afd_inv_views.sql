-- Inventory reporting views. Every view is filtered to the companies the current user may view in Inventory and,
-- where the company restricts warehouse access, to the warehouses the user is assigned to. Reports, exports, AJAX
-- lookups and the AI read-only tools all read these views, never the base tables.

create or replace view AFD_INV_MY_COMPANIES_V as
select c.company_id, c.company_code, nvl(c.trading_name, c.legal_name) company_name, c.base_currency,
       AFD_INV.has_cap_y(c.company_id, 'ADMIN') is_admin,
       AFD_INV.has_cap_y(c.company_id, 'RECEIVER') is_operator,
       AFD_INV.has_cap_y(c.company_id, 'APPROVER') is_approver,
       AFD_INV.has_cap_y(c.company_id, 'INSPECTOR') is_inspector,
       AFD_INV.has_cap_y(c.company_id, 'REQUESTER') is_requester
  from AFD_SAAS_COMPANIES c
 where c.status = 'ACTIVE'
   and c.company_id in (select to_number(column_value) from table(apex_string.split(AFD_CORE.company_ids_csv('VIEWER', 'INVENTORY'), ',')))
/
create or replace view AFD_INV_MY_WAREHOUSES_V as
select w.warehouse_id, w.company_id, w.branch_id, w.warehouse_code, w.warehouse_name, w.warehouse_code || ' - ' || w.warehouse_name warehouse_label,
       w.warehouse_type, w.operating_status, w.status, w.capacity_qty, w.capacity_unit, w.city_name, w.country_code,
       AFD_INV.wh_access_y(w.warehouse_id, 'OPERATE') can_operate
  from AFD_WAREHOUSES w
 where w.warehouse_id in (select to_number(column_value) from table(apex_string.split(AFD_INV.warehouse_ids_csv('VIEW'), ',')))
/
create or replace view AFD_INV_LOCATIONS_V as
select l.location_id, l.company_id, l.warehouse_id, w.warehouse_code, l.location_code, l.location_name, l.location_kind, l.location_role,
       l.parent_location_id, p.location_code parent_code, l.stock_allowed, l.capacity_qty, l.allowed_storage, l.pick_sequence, l.status,
       w.warehouse_code || '/' || l.location_code location_label,
       (select nvl(sum(b.qty_on_hand), 0) from AFD_INV_BALANCES b where b.location_id = l.location_id and b.stock_status <> 'IN_TRANSIT') qty_on_hand,
       case when l.capacity_qty > 0 then round(100 * (select nvl(sum(b.qty_on_hand), 0) from AFD_INV_BALANCES b
                                                       where b.location_id = l.location_id and b.stock_status <> 'IN_TRANSIT') / l.capacity_qty, 1) end occupancy_pct
  from AFD_STORAGE_LOCATIONS l
  join AFD_INV_MY_WAREHOUSES_V w on w.warehouse_id = l.warehouse_id
  left join AFD_STORAGE_LOCATIONS p on p.location_id = l.parent_location_id
/
create or replace view AFD_INV_ITEMS_V as
select i.item_id, i.company_id, i.item_code, i.item_name, i.sku, i.item_type, i.stock_class, i.category_id, c.category_name,
       pc.category_name parent_category_name, i.brand_id, b.brand_name, i.product_group_id, g.group_name product_group,
       i.base_unit_id, u.unit_code base_unit, i.purchase_unit_id, pu.unit_code purchase_unit, i.sales_unit_id, su.unit_code sales_unit,
       i.lot_controlled batch_tracked, i.serial_tracked, i.expiry_tracked, i.shelf_life_days, i.storage_requirement,
       i.min_stock_qty, i.max_stock_qty, i.reorder_level, i.reorder_qty, i.safety_stock_qty, i.lead_time_days, i.default_warehouse_id,
       i.picking_rule, i.variant_of_item_id, v.item_code variant_of_code, i.variant_attributes, i.inspection_required, i.status,
       i.item_code || ' - ' || i.item_name item_label,
       (select listagg(x.barcode, ', ') within group (order by x.is_primary desc, x.barcode) from AFD_INV_ITEM_BARCODES x
         where x.item_id = i.item_id and x.status = 'ACTIVE') barcodes
  from AFD_ITEMS i
  join AFD_CFG_UNITS u on u.unit_id = i.base_unit_id
  left join AFD_CFG_UNITS pu on pu.unit_id = i.purchase_unit_id
  left join AFD_CFG_UNITS su on su.unit_id = i.sales_unit_id
  left join AFD_ITEM_CATEGORIES c on c.category_id = i.category_id
  left join AFD_ITEM_CATEGORIES pc on pc.category_id = c.parent_category_id
  left join AFD_INV_BRANDS b on b.brand_id = i.brand_id
  left join AFD_INV_PRODUCT_GROUPS g on g.product_group_id = i.product_group_id
  left join AFD_ITEMS v on v.item_id = i.variant_of_item_id
 where i.company_id in (select company_id from AFD_INV_MY_COMPANIES_V)
/
-- Expected incoming stock: open purchase order quantities (from Purchase) and stock in transit to the warehouse.
create or replace view AFD_INV_EXPECTED_V as
select pl.company_id, pl.item_id, coalesce(pl.warehouse_id, h.ship_to_warehouse_id) warehouse_id, 'PURCHASE_ORDER' source_type,
       h.po_no source_no, h.po_id source_id, nvl(pl.need_by_date, h.po_date) expected_date,
       AFD_INV.to_base(pl.company_id, pl.item_id, pl.unit_id, greatest(pl.quantity - pl.received_qty, 0)) expected_qty
  from AFD_PUR_ORDER_LINES pl
  join AFD_PUR_ORDERS h on h.po_id = pl.po_id
  join AFD_ITEMS i on i.item_id = pl.item_id
 where h.doc_status in ('ISSUED','AMENDMENT','AMEND_SUBMITTED') and pl.line_status = 'OPEN' and i.item_type = 'STOCK'
   and pl.quantity > pl.received_qty
   and pl.company_id in (select company_id from AFD_INV_MY_COMPANIES_V)
union all
select d.company_id, l.item_id, d.to_warehouse_id, 'TRANSFER', d.doc_no, d.doc_id, d.doc_date, abs(l.qty_base) - l.received_qty
  from AFD_INV_DOCS d join AFD_INV_DOC_LINES l on l.doc_id = d.doc_id
 where d.doc_type = 'STOCK_TRANSFER' and d.doc_status in ('DISPATCHED','PARTIALLY_RECEIVED') and abs(l.qty_base) > l.received_qty
   and d.company_id in (select company_id from AFD_INV_MY_COMPANIES_V)
/
-- Stock position per item and warehouse.
create or replace view AFD_INV_STOCK_V as
select w.company_id, w.item_id, w.warehouse_id, wh.warehouse_code, wh.warehouse_name, wh.branch_id, i.item_code, i.item_name, i.sku,
       i.category_id, i.category_name, i.brand_name, i.stock_class, i.base_unit, i.batch_tracked, i.serial_tracked,
       w.available_qty, w.quarantine_qty, w.rejected_qty, w.damaged_qty, w.blocked_qty, w.expired_qty, w.in_transit_qty,
       w.available_qty + w.quarantine_qty + w.rejected_qty + w.damaged_qty + w.blocked_qty + w.expired_qty on_hand_qty,
       w.reserved_qty, w.allocated_qty, AFD_INV.free_qty(w.item_id, w.warehouse_id) free_qty,
       nvl((select sum(e.expected_qty) from AFD_INV_EXPECTED_V e where e.item_id = w.item_id and e.warehouse_id = w.warehouse_id), 0) expected_qty,
       w.stock_value, w.avg_cost, c.base_currency, w.last_receipt_at, w.last_issue_at,
       i.reorder_level, i.safety_stock_qty, i.min_stock_qty, i.max_stock_qty,
       case when w.available_qty <= 0 then 'OUT_OF_STOCK'
            when i.safety_stock_qty is not null and w.available_qty - w.reserved_qty <= i.safety_stock_qty then 'BELOW_SAFETY'
            when i.reorder_level is not null and w.available_qty - w.reserved_qty <= i.reorder_level then 'BELOW_REORDER'
            when i.max_stock_qty is not null and w.available_qty > i.max_stock_qty then 'OVERSTOCK'
            else 'OK' end stock_alert
  from AFD_INV_ITEM_WH w
  join AFD_INV_MY_WAREHOUSES_V wh on wh.warehouse_id = w.warehouse_id
  join AFD_INV_ITEMS_V i on i.item_id = w.item_id
  join AFD_INV_MY_COMPANIES_V c on c.company_id = w.company_id
/
create or replace view AFD_INV_BALANCES_V as
select b.balance_id, b.company_id, b.warehouse_id, w.warehouse_code, b.location_id, l.location_code, l.location_role, b.item_id,
       i.item_code, i.item_name, i.base_unit, b.batch_id, t.batch_no, t.expiry_date, t.batch_status, b.stock_status, b.qty_on_hand,
       b.allocated_qty, b.qty_on_hand - b.allocated_qty unallocated_qty, b.updated_at,
       case when t.expiry_date < trunc(sysdate) then 'EXPIRED'
            when t.expiry_date < trunc(sysdate) + (select s.near_expiry_days from AFD_INV_SETTINGS s where s.company_id = b.company_id) then 'NEAR_EXPIRY'
            when t.expiry_date is not null then 'OK' end expiry_state
  from AFD_INV_BALANCES b
  join AFD_INV_MY_WAREHOUSES_V w on w.warehouse_id = b.warehouse_id
  join AFD_STORAGE_LOCATIONS l on l.location_id = b.location_id
  join AFD_INV_ITEMS_V i on i.item_id = b.item_id
  left join AFD_INV_BATCHES t on t.batch_id = b.batch_id
 where b.qty_on_hand <> 0 or b.allocated_qty <> 0
/
create or replace view AFD_INV_LEDGER_V as
select g.movement_id, g.company_id, g.branch_id, g.warehouse_id, w.warehouse_code, g.location_id, l.location_code, g.item_id, i.item_code,
       i.item_name, g.batch_id, t.batch_no, g.stock_status, g.movement_type, g.qty_base, case when g.qty_base > 0 then g.qty_base end qty_in,
       case when g.qty_base < 0 then -g.qty_base end qty_out, u.unit_code, g.doc_qty, g.unit_cost, g.value_base, g.currency_code,
       g.doc_type, g.doc_id, g.doc_no, g.doc_line_id, g.source_module, g.source_doc_type, g.source_doc_id, g.source_line_id, g.reversal_of,
       g.posting_key, g.posting_date, g.posted_at, g.posted_by,
       (select listagg(s.serial_no, ', ') within group (order by s.serial_no) from AFD_INV_SERIAL_MOVES m join AFD_INV_SERIALS s on s.serial_id = m.serial_id
         where m.movement_id = g.movement_id) serial_numbers,
       sum(g.qty_base) over (partition by g.item_id, g.warehouse_id order by g.movement_id) running_qty,
       sum(g.value_base) over (partition by g.item_id, g.warehouse_id order by g.movement_id) running_value
  from AFD_INV_LEDGER g
  join AFD_INV_MY_WAREHOUSES_V w on w.warehouse_id = g.warehouse_id
  join AFD_STORAGE_LOCATIONS l on l.location_id = g.location_id
  join AFD_ITEMS i on i.item_id = g.item_id
  join AFD_CFG_UNITS u on u.unit_id = g.unit_id
  left join AFD_INV_BATCHES t on t.batch_id = g.batch_id
/
create or replace view AFD_INV_DOCS_V as
select d.doc_id, d.company_id, d.branch_id, d.doc_type, initcap(replace(replace(d.doc_type, 'INV_', ''), '_', ' ')) doc_label, d.doc_no,
       d.doc_date, d.doc_status, d.warehouse_id, w.warehouse_code, d.to_warehouse_id, tw.warehouse_code to_warehouse_code, d.purpose,
       d.reason_code, d.reference_no, d.cost_center_id, d.project_id, d.supplier_id, d.requested_by, d.source_module, d.source_doc_type,
       d.source_doc_id, d.source_doc_no, d.reversal_of_doc_id, r.doc_no reversal_of_no, d.approval_required, d.total_value,
       c.base_currency, d.posted_at, d.posted_by, d.remarks, d.created_by, d.created_at, d.updated_by, d.updated_at, d.row_version,
       (select count(*) from AFD_INV_DOC_LINES l where l.doc_id = d.doc_id) line_count,
       (select nvl(sum(abs(l.quantity)), 0) from AFD_INV_DOC_LINES l where l.doc_id = d.doc_id) total_qty,
       (select max(x.doc_no) from AFD_INV_DOCS x where x.reversal_of_doc_id = d.doc_id and x.doc_status <> 'CANCELLED') reversed_by_no
  from AFD_INV_DOCS d
  join AFD_INV_MY_COMPANIES_V c on c.company_id = d.company_id
  left join AFD_WAREHOUSES w on w.warehouse_id = d.warehouse_id
  left join AFD_WAREHOUSES tw on tw.warehouse_id = d.to_warehouse_id
  left join AFD_INV_DOCS r on r.doc_id = d.reversal_of_doc_id
 where (d.warehouse_id is null or d.warehouse_id in (select warehouse_id from AFD_INV_MY_WAREHOUSES_V)
        or d.to_warehouse_id in (select warehouse_id from AFD_INV_MY_WAREHOUSES_V))
/
create or replace view AFD_INV_DOC_LINES_V as
select l.line_id, l.doc_id, l.company_id, l.line_no, l.item_id, i.item_code, i.item_name, l.unit_id, u.unit_code, l.quantity, l.qty_base,
       l.from_location_id, fl.location_code from_location, l.to_location_id, tl.location_code to_location, l.batch_id,
       nvl(l.batch_no, t.batch_no) batch_no, l.supplier_batch_no, l.mfg_date, l.expiry_date, l.to_batch_no, l.from_status, l.to_status,
       l.unit_cost, l.line_value, l.serial_numbers, l.counted_qty, l.received_qty, greatest(abs(nvl(l.qty_base, l.quantity)) - l.received_qty, 0) open_transit_qty,
       l.reservation_id, l.source_line_id, l.basis_qty, l.reason, l.row_version, i.lot_controlled batch_tracked, i.serial_tracked, i.expiry_tracked
  from AFD_INV_DOC_LINES l
  join AFD_INV_DOCS_V d on d.doc_id = l.doc_id
  join AFD_ITEMS i on i.item_id = l.item_id
  join AFD_CFG_UNITS u on u.unit_id = l.unit_id
  left join AFD_STORAGE_LOCATIONS fl on fl.location_id = l.from_location_id
  left join AFD_STORAGE_LOCATIONS tl on tl.location_id = l.to_location_id
  left join AFD_INV_BATCHES t on t.batch_id = l.batch_id
/
create or replace view AFD_INV_BATCHES_V as
select t.batch_id, t.company_id, t.item_id, i.item_code, i.item_name, t.batch_no, t.supplier_batch_no, t.supplier_id, t.mfg_date,
       t.receipt_date, t.expiry_date, t.expiry_date - trunc(sysdate) days_to_expiry, t.batch_status, t.status_reason, t.source_doc_type,
       t.source_doc_no,
       (select nvl(sum(b.qty_on_hand), 0) from AFD_INV_BALANCES b where b.batch_id = t.batch_id and b.stock_status <> 'IN_TRANSIT') qty_on_hand,
       (select nvl(sum(b.qty_on_hand), 0) from AFD_INV_BALANCES b where b.batch_id = t.batch_id and b.stock_status = 'AVAILABLE') available_qty,
       case when t.expiry_date < trunc(sysdate) then 'EXPIRED'
            when t.expiry_date < trunc(sysdate) + (select s.near_expiry_days from AFD_INV_SETTINGS s where s.company_id = t.company_id) then 'NEAR_EXPIRY'
            when t.expiry_date is not null then 'OK' else 'NO_EXPIRY' end expiry_state,
       t.created_at
  from AFD_INV_BATCHES t
  join AFD_ITEMS i on i.item_id = t.item_id
 where t.company_id in (select company_id from AFD_INV_MY_COMPANIES_V)
/
create or replace view AFD_INV_NEAR_EXPIRY_V as
select b.company_id, b.warehouse_id, b.warehouse_code, b.location_code, b.item_id, b.item_code, b.item_name, b.batch_id, b.batch_no,
       b.expiry_date, b.expiry_date - trunc(sysdate) days_to_expiry, b.stock_status, b.qty_on_hand, b.expiry_state,
       round(b.qty_on_hand * (select w.avg_cost from AFD_INV_ITEM_WH w where w.item_id = b.item_id and w.warehouse_id = b.warehouse_id), 4) est_value
  from AFD_INV_BALANCES_V b
 where b.expiry_state in ('EXPIRED','NEAR_EXPIRY') and b.qty_on_hand > 0 and b.stock_status in ('AVAILABLE','QUARANTINE','BLOCKED','EXPIRED')
/
create or replace view AFD_INV_SERIALS_V as
select s.serial_id, s.company_id, s.item_id, i.item_code, i.item_name, s.serial_no, s.batch_id, t.batch_no, s.warehouse_id, w.warehouse_code,
       s.location_id, l.location_code, s.stock_status, s.serial_status, s.supplier_id, s.warranty_start, s.warranty_end,
       case when s.warranty_end >= trunc(sysdate) then 'IN_WARRANTY' when s.warranty_end is not null then 'EXPIRED' end warranty_state,
       s.last_movement_id, g.doc_no last_doc_no, g.movement_type last_movement, g.posted_at last_moved_at,
       (select max(a.reservation_id) from AFD_INV_ALLOCATIONS a where a.serial_id = s.serial_id and a.alloc_status = 'OPEN') reservation_id
  from AFD_INV_SERIALS s
  join AFD_ITEMS i on i.item_id = s.item_id
  left join AFD_INV_BATCHES t on t.batch_id = s.batch_id
  left join AFD_WAREHOUSES w on w.warehouse_id = s.warehouse_id
  left join AFD_STORAGE_LOCATIONS l on l.location_id = s.location_id
  left join AFD_INV_LEDGER g on g.movement_id = s.last_movement_id
 where s.company_id in (select company_id from AFD_INV_MY_COMPANIES_V)
   and (s.warehouse_id is null or s.warehouse_id in (select warehouse_id from AFD_INV_MY_WAREHOUSES_V))
/
create or replace view AFD_INV_SERIAL_HISTORY_V as
select m.serial_id, s.serial_no, s.item_id, g.movement_id, g.posted_at, g.posting_date, g.movement_type, g.doc_type, g.doc_id, g.doc_no,
       g.warehouse_id, w.warehouse_code, l.location_code, g.stock_status, g.qty_base, g.posted_by, g.company_id
  from AFD_INV_SERIAL_MOVES m
  join AFD_INV_SERIALS s on s.serial_id = m.serial_id
  join AFD_INV_LEDGER g on g.movement_id = m.movement_id
  join AFD_WAREHOUSES w on w.warehouse_id = g.warehouse_id
  join AFD_STORAGE_LOCATIONS l on l.location_id = g.location_id
 where g.company_id in (select company_id from AFD_INV_MY_COMPANIES_V)
/
create or replace view AFD_INV_RESERVATIONS_V as
select r.reservation_id, r.company_id, r.reservation_no, r.item_id, i.item_code, i.item_name, r.warehouse_id, w.warehouse_code, r.batch_id,
       t.batch_no, r.reserved_qty, r.allocated_qty, r.consumed_qty, r.released_qty, r.reserved_qty - r.consumed_qty - r.released_qty open_qty,
       r.res_status, r.source_module, r.source_doc_type, r.source_doc_id, r.source_line_id, r.source_ref, r.request_key, r.expires_at,
       case when r.res_status = 'ACTIVE' and r.expires_at < systimestamp then 'Y' else 'N' end is_due, r.remarks, r.created_by, r.created_at,
       (select count(*) from AFD_INV_ALLOCATIONS a where a.reservation_id = r.reservation_id and a.alloc_status = 'OPEN' and a.picked = 'Y') picked_lines
  from AFD_INV_RESERVATIONS r
  join AFD_INV_MY_WAREHOUSES_V w on w.warehouse_id = r.warehouse_id
  join AFD_ITEMS i on i.item_id = r.item_id
  left join AFD_INV_BATCHES t on t.batch_id = r.batch_id
/
create or replace view AFD_INV_ALLOCATIONS_V as
select a.allocation_id, a.reservation_id, r.reservation_no, a.company_id, a.location_id, l.location_code, a.batch_id, t.batch_no,
       a.serial_id, s.serial_no, a.qty, a.picked, a.alloc_status, a.created_at
  from AFD_INV_ALLOCATIONS a
  join AFD_INV_RESERVATIONS_V r on r.reservation_id = a.reservation_id
  join AFD_STORAGE_LOCATIONS l on l.location_id = a.location_id
  left join AFD_INV_BATCHES t on t.batch_id = a.batch_id
  left join AFD_INV_SERIALS s on s.serial_id = a.serial_id
/
create or replace view AFD_INV_REORDER_V as
select w.company_id, w.item_id, w.warehouse_id, i.item_code, i.item_name, wh.warehouse_code,
       AFD_INV.free_qty(w.item_id, w.warehouse_id) free_qty, w.reserved_qty, w.in_transit_qty,
       nvl((select sum(e.expected_qty) from AFD_INV_EXPECTED_V e where e.item_id = w.item_id and e.warehouse_id = w.warehouse_id
              and e.source_type = 'PURCHASE_ORDER'), 0) on_order_qty,
       i.reorder_level, i.reorder_qty, i.safety_stock_qty, i.min_stock_qty, i.max_stock_qty, i.lead_time_days,
       case when w.available_qty - w.reserved_qty <= 0 and w.in_transit_qty = 0 then 'OUT_OF_STOCK'
            when i.safety_stock_qty is not null and AFD_INV.free_qty(w.item_id, w.warehouse_id) + w.in_transit_qty
                 + nvl((select sum(e.expected_qty) from AFD_INV_EXPECTED_V e where e.item_id = w.item_id and e.warehouse_id = w.warehouse_id
                          and e.source_type = 'PURCHASE_ORDER'), 0) <= i.safety_stock_qty then 'BELOW_SAFETY'
            when coalesce(i.reorder_level, i.min_stock_qty) is not null and AFD_INV.free_qty(w.item_id, w.warehouse_id) + w.in_transit_qty
                 + nvl((select sum(e.expected_qty) from AFD_INV_EXPECTED_V e where e.item_id = w.item_id and e.warehouse_id = w.warehouse_id
                          and e.source_type = 'PURCHASE_ORDER'), 0) <= coalesce(i.reorder_level, i.min_stock_qty) then 'BELOW_REORDER'
            when i.max_stock_qty is not null and w.available_qty > i.max_stock_qty then 'OVERSTOCK'
            else 'OK' end alert_level,
       -- Order up to the maximum (or reorder level + reorder quantity), net of free, in-transit and on-order stock.
       greatest(round(coalesce(i.max_stock_qty, nvl(i.reorder_level, 0) + nvl(i.reorder_qty, 0), nvl(i.safety_stock_qty, 0) * 2, 1)
                - AFD_INV.free_qty(w.item_id, w.warehouse_id) - w.in_transit_qty
                - nvl((select sum(e.expected_qty) from AFD_INV_EXPECTED_V e where e.item_id = w.item_id and e.warehouse_id = w.warehouse_id
                         and e.source_type = 'PURCHASE_ORDER'), 0), 6), nvl(i.reorder_qty, 0), 1) suggested_qty
  from AFD_INV_ITEM_WH w
  join AFD_ITEMS i on i.item_id = w.item_id
  join AFD_INV_MY_WAREHOUSES_V wh on wh.warehouse_id = w.warehouse_id
 where i.item_type = 'STOCK' and i.status = 'ACTIVE'
   and (i.reorder_level is not null or i.safety_stock_qty is not null or i.min_stock_qty is not null or i.max_stock_qty is not null)
/
create or replace view AFD_INV_REPLENISHMENT_V as
select r.rec_id, r.company_id, r.item_id, i.item_code, i.item_name, r.warehouse_id, w.warehouse_code, r.calc_at, r.rec_type, r.alert_level,
       r.available_qty, r.on_order_qty, r.in_transit_qty, r.reserved_qty, r.reorder_level, r.safety_stock_qty, r.max_stock_qty, r.suggested_qty,
       r.source_warehouse_id, sw.warehouse_code source_warehouse_code, r.rec_status, r.req_id, q.req_no, r.transfer_doc_id, t.doc_no transfer_no,
       r.decided_by, r.decided_at, r.remarks
  from AFD_INV_REPLENISHMENT r
  join AFD_INV_MY_WAREHOUSES_V w on w.warehouse_id = r.warehouse_id
  join AFD_ITEMS i on i.item_id = r.item_id
  left join AFD_WAREHOUSES sw on sw.warehouse_id = r.source_warehouse_id
  left join AFD_PUR_REQUISITIONS q on q.req_id = r.req_id
  left join AFD_INV_DOCS t on t.doc_id = r.transfer_doc_id
/
create or replace view AFD_INV_COUNTS_V as
select c.count_id, c.company_id, c.count_no, c.warehouse_id, w.warehouse_code, c.count_type, c.count_mode, c.blind_count, c.location_id,
       l.location_code, c.category_id, cat.category_name, c.item_id, i.item_code, c.assigned_to, c.count_status, c.snapshot_at,
       c.adjustment_doc_id, d.doc_no adjustment_no, d.doc_status adjustment_status, c.remarks, c.created_by, c.created_at,
       (select count(*) from AFD_INV_COUNT_LINES x where x.count_id = c.count_id) line_count,
       (select count(*) from AFD_INV_COUNT_LINES x where x.count_id = c.count_id and x.counted_qty is not null) counted_lines,
       (select count(*) from AFD_INV_COUNT_LINES x where x.count_id = c.count_id and nvl(x.recount_qty, x.counted_qty) <> x.snapshot_qty) variance_lines,
       (select nvl(sum((nvl(x.recount_qty, x.counted_qty) - x.snapshot_qty) * x.unit_cost), 0) from AFD_INV_COUNT_LINES x
         where x.count_id = c.count_id and x.counted_qty is not null) variance_value
  from AFD_INV_COUNTS c
  join AFD_INV_MY_WAREHOUSES_V w on w.warehouse_id = c.warehouse_id
  left join AFD_STORAGE_LOCATIONS l on l.location_id = c.location_id
  left join AFD_ITEM_CATEGORIES cat on cat.category_id = c.category_id
  left join AFD_ITEMS i on i.item_id = c.item_id
  left join AFD_INV_DOCS d on d.doc_id = c.adjustment_doc_id
/
-- Count sheet. The snapshot quantity is hidden for blind counts until the count is submitted.
create or replace view AFD_INV_COUNT_LINES_V as
select x.count_line_id, x.count_id, x.company_id, x.location_id, l.location_code, x.item_id, i.item_code, i.item_name, u.unit_code,
       x.batch_id, t.batch_no, case when c.blind_count = 'Y' and c.count_status = 'IN_PROGRESS' then null else x.snapshot_qty end snapshot_qty,
       x.counted_qty, x.recount_qty, nvl(x.recount_qty, x.counted_qty) final_qty,
       case when c.blind_count = 'Y' and c.count_status = 'IN_PROGRESS' then null else nvl(x.recount_qty, x.counted_qty) - x.snapshot_qty end variance_qty,
       case when c.blind_count = 'Y' and c.count_status = 'IN_PROGRESS' then null
            else round((nvl(x.recount_qty, x.counted_qty) - x.snapshot_qty) * x.unit_cost, 4) end variance_value,
       x.unit_cost, x.counted_by, x.counted_at, x.line_status, c.count_status, c.blind_count, x.row_version
  from AFD_INV_COUNT_LINES x
  join AFD_INV_COUNTS_V c on c.count_id = x.count_id
  join AFD_STORAGE_LOCATIONS l on l.location_id = x.location_id
  join AFD_ITEMS i on i.item_id = x.item_id
  join AFD_CFG_UNITS u on u.unit_id = i.base_unit_id
  left join AFD_INV_BATCHES t on t.batch_id = x.batch_id
/
create or replace view AFD_INV_APPROVAL_INBOX_V as
select t.task_id, t.company_id, t.module_code, t.doc_type, t.doc_id, t.doc_no, t.cycle_no, t.level_no, t.level_name,
       t.amount, t.currency_code, t.requested_by, t.created_at, t.due_at, t.status,
       initcap(replace(replace(t.doc_type, 'INV_', ''), '_', ' ')) doc_label,
       AFD_CORE.can_approve(t.task_id) can_act,
       case when t.due_at < systimestamp then 'Y' else 'N' end overdue, d.warehouse_code, d.doc_date
  from AFD_APPROVAL_TASKS t
  join AFD_INV_DOCS_V d on d.doc_id = t.doc_id and d.doc_type = t.doc_type
 where t.status = 'PENDING' and t.module_code = 'INVENTORY'
/
create or replace view AFD_INV_APPROVAL_HISTORY_V as
select t.task_id, t.company_id, t.doc_type, t.doc_id, t.doc_no, t.level_no, t.level_name, t.status, t.amount, t.currency_code,
       t.requested_by, t.acted_by, t.acted_at, t.comments, t.created_at
  from AFD_APPROVAL_TASKS t
 where t.module_code = 'INVENTORY' and t.company_id in (select company_id from AFD_INV_MY_COMPANIES_V)
/
create or replace view AFD_INV_HISTORY_V as
select h.* from AFD_DOC_HISTORY h
 where h.module_code = 'INVENTORY' and h.company_id in (select company_id from AFD_INV_MY_COMPANIES_V)
/
create or replace view AFD_INV_NOTIFICATIONS_V as
select n.* from AFD_NOTIFICATIONS n
 where n.category = 'INVENTORY' and n.company_id in (select company_id from AFD_INV_MY_COMPANIES_V)
   and (n.user_name = AFD_CORE.app_user or (n.user_name is null and AFD_CORE.has_access_y(n.company_id, n.capability, 'INVENTORY') = 'Y'))
/
create or replace view AFD_INV_EVENTS_V as
select e.event_id, e.company_id, e.source_module, e.event_type, e.source_doc_type, e.source_doc_id, e.source_doc_no, e.status event_status,
       e.created_at, e.created_by, g.proc_status, g.proc_mode, g.message, g.inv_doc_id, d.doc_no inv_doc_no, d.doc_status inv_doc_status,
       g.attempts, g.processed_by, g.processed_at
  from AFD_INTEGRATION_EVENTS e
  left join AFD_INV_EVENT_LOG g on g.event_id = e.event_id
  left join AFD_INV_DOCS d on d.doc_id = g.inv_doc_id
 where e.target_module = 'INVENTORY' and e.company_id in (select company_id from AFD_INV_MY_COMPANIES_V)
/
-- Posted Purchase goods receipts with stock lines that never entered Inventory (historical reconciliation).
create or replace view AFD_INV_PUR_RECON_V as
select r.company_id, r.receipt_id, r.receipt_no, r.receipt_date, r.warehouse_id, count(*) lines, sum(rl.received_qty) qty
  from AFD_PUR_RECEIPTS r
  join AFD_PUR_RECEIPT_LINES rl on rl.receipt_id = r.receipt_id
  join AFD_PUR_ORDER_LINES pl on pl.po_line_id = rl.po_line_id
  join AFD_ITEMS i on i.item_id = pl.item_id
 where r.doc_status = 'POSTED' and r.receipt_type = 'GOODS' and rl.line_status <> 'CANCELLED' and i.item_type = 'STOCK'
   and not exists (select 1 from AFD_INV_SOURCE_LINKS k where k.source_module = 'PURCHASE' and k.source_type = 'GOODS_RECEIPT_LINE'
                      and k.source_line_id = rl.receipt_line_id)
   and r.company_id in (select company_id from AFD_INV_MY_COMPANIES_V)
 group by r.company_id, r.receipt_id, r.receipt_no, r.receipt_date, r.warehouse_id
/
-- Purchase receipt reconciliation: Purchase quantities per receipt line against stock brought in by Inventory.
create or replace view AFD_INV_RECEIPT_RECON_V as
-- Purchase goods receipt lines against the stock they produced: MATCHED when the received and returned base quantities
-- agree, DIFFERENCE when they do not, NOT_IN_STOCK when no stock document exists (e.g. received before the integration).
select x.*,
       case when x.receipt_status = 'CANCELLED' then case when x.inv_received_base = 0 then 'REVERSED' else 'DIFFERENCE' end
            when x.inv_doc_id is null then 'NOT_IN_STOCK'
            when x.pur_received_base = x.inv_received_base and x.pur_returned_base = x.inv_returned_base then 'MATCHED'
            else 'DIFFERENCE' end recon_state
  from (
select r.company_id, r.receipt_id, r.receipt_no, r.receipt_date, r.doc_status receipt_status, rl.receipt_line_id, i.item_id, i.item_code, i.item_name,
       AFD_INV.to_base(r.company_id, i.item_id, pl.unit_id, rl.received_qty) pur_received_base,
       AFD_INV.to_base(r.company_id, i.item_id, pl.unit_id, rl.returned_qty) pur_returned_base,
       nvl((select sum(g.qty_base) from AFD_INV_LEDGER g where g.source_line_id = rl.receipt_line_id and g.source_module = 'PURCHASE'
              and g.company_id = r.company_id and g.movement_type in ('RECEIPT')), 0)
       + nvl((select sum(g.qty_base) from AFD_INV_LEDGER g where g.source_line_id = rl.receipt_line_id and g.source_module = 'PURCHASE'
              and g.company_id = r.company_id and g.movement_type = 'REVERSAL' and g.doc_type = 'STOCK_REVERSAL' and g.qty_base < 0), 0) inv_received_base,
       -nvl((select sum(g.qty_base) from AFD_INV_LEDGER g where g.source_line_id = rl.receipt_line_id and g.company_id = r.company_id
              and g.movement_type = 'RETURN_OUT'), 0) inv_returned_base,
       (select max(k.doc_id) from AFD_INV_SOURCE_LINKS k where k.source_type = 'GOODS_RECEIPT_LINE' and k.source_line_id = rl.receipt_line_id) inv_doc_id
  from AFD_PUR_RECEIPTS r
  join AFD_PUR_RECEIPT_LINES rl on rl.receipt_id = r.receipt_id
  join AFD_PUR_ORDER_LINES pl on pl.po_line_id = rl.po_line_id
  join AFD_ITEMS i on i.item_id = pl.item_id
 where r.receipt_type = 'GOODS' and r.doc_status in ('POSTED','CANCELLED') and i.item_type = 'STOCK'
   and r.company_id in (select company_id from AFD_INV_MY_COMPANIES_V)) x
/
-- Ledger to balance reconciliation per item and warehouse (zero differences expected).
create or replace view AFD_INV_RECON_V as
select w.company_id, w.item_id, w.warehouse_id, w.item_code, w.item_name, w.warehouse_code,
       w.on_hand_qty + w.in_transit_qty position_qty,
       (select nvl(sum(g.qty_base), 0) from AFD_INV_LEDGER g where g.item_id = w.item_id and g.warehouse_id = w.warehouse_id) ledger_qty,
       (select nvl(sum(b.qty_on_hand), 0) from AFD_INV_BALANCES b where b.item_id = w.item_id and b.warehouse_id = w.warehouse_id) balance_qty,
       w.stock_value position_value,
       (select nvl(sum(g.value_base), 0) from AFD_INV_LEDGER g where g.item_id = w.item_id and g.warehouse_id = w.warehouse_id) ledger_value,
       (select nvl(sum(c.value_remaining), 0) from AFD_INV_COST_LAYERS c where c.item_id = w.item_id and c.warehouse_id = w.warehouse_id) layer_value,
       (select nvl(sum(c.qty_remaining), 0) from AFD_INV_COST_LAYERS c where c.item_id = w.item_id and c.warehouse_id = w.warehouse_id) layer_qty,
       (select s.costing_method from AFD_INV_SETTINGS s where s.company_id = w.company_id) costing_method
  from AFD_INV_STOCK_V w
/
create or replace view AFD_INV_NEGATIVE_V as
select b.* from AFD_INV_BALANCES_V b where b.qty_on_hand < 0
/
-- Valuation by warehouse, category and item.
create or replace view AFD_INV_VALUATION_V as
select s.company_id, s.warehouse_id, s.warehouse_code, s.category_id, nvl(s.category_name, '(No category)') category_name, s.item_id,
       s.item_code, s.item_name, s.on_hand_qty, s.in_transit_qty, s.stock_value, s.avg_cost, s.base_currency,
       (select c.costing_method from AFD_INV_SETTINGS c where c.company_id = s.company_id) costing_method
  from AFD_INV_STOCK_V s
 where s.on_hand_qty + s.in_transit_qty <> 0 or s.stock_value <> 0
/
-- Ageing of remaining receipt layers.
create or replace view AFD_INV_AGEING_V as
select c.company_id, c.warehouse_id, w.warehouse_code, c.item_id, i.item_code, i.item_name,
       sum(case when trunc(sysdate) - c.layer_date <= 30 then c.qty_remaining else 0 end) qty_0_30,
       sum(case when trunc(sysdate) - c.layer_date between 31 and 60 then c.qty_remaining else 0 end) qty_31_60,
       sum(case when trunc(sysdate) - c.layer_date between 61 and 90 then c.qty_remaining else 0 end) qty_61_90,
       sum(case when trunc(sysdate) - c.layer_date between 91 and 180 then c.qty_remaining else 0 end) qty_91_180,
       sum(case when trunc(sysdate) - c.layer_date > 180 then c.qty_remaining else 0 end) qty_over_180,
       sum(c.qty_remaining) qty_total, sum(c.value_remaining) value_total,
       round(sum(c.qty_remaining * (trunc(sysdate) - c.layer_date)) / nullif(sum(c.qty_remaining), 0), 1) avg_age_days
  from AFD_INV_COST_LAYERS c
  join AFD_INV_MY_WAREHOUSES_V w on w.warehouse_id = c.warehouse_id
  join AFD_ITEMS i on i.item_id = c.item_id
 where c.qty_remaining > 0
 group by c.company_id, c.warehouse_id, w.warehouse_code, c.item_id, i.item_code, i.item_name
/
-- Slow-moving, non-moving and dead stock by days since the last issue (or receipt when never issued).
create or replace view AFD_INV_MOVEMENT_CLASS_V as
select s.company_id, s.warehouse_id, s.warehouse_code, s.item_id, s.item_code, s.item_name, s.on_hand_qty, s.stock_value,
       cast(s.last_issue_at as date) last_issue_date, cast(s.last_receipt_at as date) last_receipt_date,
       trunc(sysdate) - trunc(cast(coalesce(s.last_issue_at, s.last_receipt_at) as date)) idle_days,
       case when trunc(sysdate) - trunc(cast(coalesce(s.last_issue_at, s.last_receipt_at) as date)) >= 2 * st.non_moving_days then 'DEAD'
            when trunc(sysdate) - trunc(cast(coalesce(s.last_issue_at, s.last_receipt_at) as date)) >= st.non_moving_days then 'NON_MOVING'
            when trunc(sysdate) - trunc(cast(coalesce(s.last_issue_at, s.last_receipt_at) as date)) >= st.slow_moving_days then 'SLOW_MOVING'
            else 'MOVING' end movement_class
  from AFD_INV_STOCK_V s
  join AFD_INV_SETTINGS st on st.company_id = s.company_id
 where s.on_hand_qty > 0
/
-- ABC classification by issue value of the last 365 days (A: top 80 %, B: next 15 %, C: rest).
create or replace view AFD_INV_ABC_V as
select company_id, item_id, item_code, item_name, issue_value, cum_pct,
       case when cum_pct <= 80 then 'A' when cum_pct <= 95 then 'B' else 'C' end abc_class
  from (select x.*, round(100 * sum(issue_value) over (partition by company_id order by issue_value desc, item_id rows unbounded preceding)
                          / nullif(sum(issue_value) over (partition by company_id), 0), 2) cum_pct
          from (select g.company_id, g.item_id, i.item_code, i.item_name, -sum(g.value_base) issue_value
                  from AFD_INV_LEDGER g join AFD_ITEMS i on i.item_id = g.item_id
                 where g.movement_type in ('ISSUE','WRITE_OFF','RETURN_OUT') and g.posting_date > trunc(sysdate) - 365
                   and g.warehouse_id in (select warehouse_id from AFD_INV_MY_WAREHOUSES_V)
                 group by g.company_id, g.item_id, i.item_code, i.item_name) x)
/
-- Turnover over the last 365 days: issue value / current stock value; days of cover from average daily issues.
create or replace view AFD_INV_TURNOVER_V as
select s.company_id, s.item_id, s.item_code, s.item_name, sum(s.stock_value) stock_value, sum(s.on_hand_qty) on_hand_qty,
       nvl(max(x.issue_value), 0) issue_value_365, nvl(max(x.issue_qty), 0) issue_qty_365,
       round(nvl(max(x.issue_value), 0) / nullif(sum(s.stock_value), 0), 2) turnover_ratio,
       round(sum(s.on_hand_qty) / nullif(nvl(max(x.issue_qty), 0) / 365, 0), 1) days_of_cover
  from AFD_INV_STOCK_V s
  left join (select g.item_id, -sum(g.value_base) issue_value, -sum(g.qty_base) issue_qty from AFD_INV_LEDGER g
              where g.movement_type = 'ISSUE' and g.posting_date > trunc(sysdate) - 365 group by g.item_id) x on x.item_id = s.item_id
 group by s.company_id, s.item_id, s.item_code, s.item_name
/
-- Monthly inbound / outbound trends (quantity and value).
create or replace view AFD_INV_TRENDS_V as
select g.company_id, g.warehouse_id, g.warehouse_code, trunc(g.posting_date, 'MM') period_start, to_char(g.posting_date, 'YYYY-MM') period,
       sum(case when g.qty_base > 0 and g.movement_type in ('OPENING','RECEIPT','RETURN_IN','ADJUST_IN') then g.value_base else 0 end) inbound_value,
       -sum(case when g.qty_base < 0 and g.movement_type in ('ISSUE','RETURN_OUT','ADJUST_OUT','WRITE_OFF') then g.value_base else 0 end) outbound_value,
       sum(case when g.movement_type in ('OPENING','RECEIPT','RETURN_IN','ADJUST_IN') then g.qty_base else 0 end) inbound_qty,
       -sum(case when g.movement_type in ('ISSUE','RETURN_OUT','ADJUST_OUT','WRITE_OFF') then g.qty_base else 0 end) outbound_qty,
       count(*) movements
  from AFD_INV_LEDGER_V g
 group by g.company_id, g.warehouse_id, g.warehouse_code, trunc(g.posting_date, 'MM'), to_char(g.posting_date, 'YYYY-MM')
/
create or replace view AFD_INV_TRANSFERS_V as
select d.doc_id, d.company_id, d.doc_no, d.doc_date, d.doc_status, d.warehouse_id, d.warehouse_code, d.to_warehouse_id, d.to_warehouse_code,
       d.total_value, d.posted_at dispatched_at,
       (select max(h.performed_at) from AFD_DOC_HISTORY h where h.doc_type = 'STOCK_TRANSFER' and h.doc_id = d.doc_id and h.to_status = 'RECEIVED') received_at,
       round((cast((select max(h.performed_at) from AFD_DOC_HISTORY h where h.doc_type = 'STOCK_TRANSFER' and h.doc_id = d.doc_id
                     and h.to_status = 'RECEIVED') as date) - cast(d.posted_at as date)) * 24, 1) lead_time_hours,
       (select nvl(sum(abs(l.qty_base)), 0) from AFD_INV_DOC_LINES l where l.doc_id = d.doc_id) qty_sent,
       (select nvl(sum(l.received_qty), 0) from AFD_INV_DOC_LINES l where l.doc_id = d.doc_id) qty_received
  from AFD_INV_DOCS_V d
 where d.doc_type = 'STOCK_TRANSFER'
/
-- Warehouse occupancy by location capacity.
create or replace view AFD_INV_OCCUPANCY_V as
select w.company_id, w.warehouse_id, w.warehouse_code, w.warehouse_name, w.capacity_qty,
       (select count(*) from AFD_STORAGE_LOCATIONS l where l.warehouse_id = w.warehouse_id and l.status = 'ACTIVE' and l.stock_allowed = 'Y') locations,
       (select count(distinct b.location_id) from AFD_INV_BALANCES b where b.warehouse_id = w.warehouse_id and b.qty_on_hand > 0
           and b.stock_status <> 'IN_TRANSIT') occupied_locations,
       (select nvl(sum(b.qty_on_hand), 0) from AFD_INV_BALANCES b where b.warehouse_id = w.warehouse_id and b.stock_status <> 'IN_TRANSIT') qty_on_hand,
       case when w.capacity_qty > 0 then round(100 * (select nvl(sum(b.qty_on_hand), 0) from AFD_INV_BALANCES b
                                                        where b.warehouse_id = w.warehouse_id and b.stock_status <> 'IN_TRANSIT') / w.capacity_qty, 1) end capacity_pct,
       (select nvl(sum(x.stock_value), 0) from AFD_INV_ITEM_WH x where x.warehouse_id = w.warehouse_id) stock_value
  from AFD_INV_MY_WAREHOUSES_V w
/
-- Stock to put away (posted receipts still in receiving areas) and transfers to receive.
create or replace view AFD_INV_PUTAWAY_V as
select b.company_id, b.warehouse_id, b.warehouse_code, b.location_id, b.location_code, b.item_id, b.item_code, b.item_name, b.batch_no,
       b.stock_status, b.qty_on_hand, b.unallocated_qty,
       (select l.location_code from AFD_INV_ITEM_LOCATIONS il join AFD_STORAGE_LOCATIONS l on l.location_id = il.location_id
         where il.item_id = b.item_id and il.warehouse_id = b.warehouse_id and il.is_default = 'Y') default_bin,
       (select max(g.doc_id) keep (dense_rank last order by g.movement_id) from AFD_INV_LEDGER g
         where g.location_id = b.location_id and g.item_id = b.item_id and g.qty_base > 0
           and g.doc_type in ('INV_GOODS_RECEIPT','MATERIAL_RECEIPT','QUALITY_RELEASE','OPENING_STOCK','MATERIAL_RETURN')) last_receipt_doc_id
  from AFD_INV_BALANCES_V b
 where b.location_role in ('RECEIVING','STAGING') and b.qty_on_hand > 0
/
create or replace view AFD_INV_PENDING_V as
select d.company_id, d.doc_id, d.doc_type, d.doc_label, d.doc_no, d.doc_date, d.doc_status, d.warehouse_code, d.to_warehouse_code,
       d.source_doc_no, d.total_value, d.requested_by,
       case when d.doc_type = 'STOCK_TRANSFER' and d.doc_status in ('DISPATCHED','PARTIALLY_RECEIVED') then 'RECEIVE'
            when d.doc_status = 'APPROVED' then 'POST' when d.doc_status = 'SUBMITTED' then 'APPROVE'
            when d.doc_status in ('DRAFT','REJECTED') then 'COMPLETE' end next_action
  from AFD_INV_DOCS_V d
 where d.doc_status in ('DRAFT','SUBMITTED','APPROVED','REJECTED','DISPATCHED','PARTIALLY_RECEIVED')
/
-- Material requests: issue documents raised by requesters and their progress.
create or replace view AFD_INV_MATERIAL_REQ_V as
select d.doc_id, d.company_id, d.doc_no, d.doc_date, d.doc_status, d.warehouse_code, d.purpose, d.requested_by, d.cost_center_id,
       d.project_id, d.total_value, d.line_count, d.total_qty, d.posted_at, d.remarks
  from AFD_INV_DOCS_V d
 where d.doc_type = 'MATERIAL_ISSUE'
/
-- Dashboard KPIs per company (definitions in docs/inventory/KPI_DEFINITIONS.md).
create or replace view AFD_INV_KPI_V as
select c.company_id, c.company_name, c.base_currency,
       (select nvl(sum(s.stock_value), 0) from AFD_INV_STOCK_V s where s.company_id = c.company_id) stock_value,
       (select count(*) from AFD_INV_STOCK_V s where s.company_id = c.company_id and s.on_hand_qty > 0) items_in_stock,
       (select count(*) from AFD_INV_STOCK_V s where s.company_id = c.company_id and s.stock_alert in ('BELOW_REORDER','BELOW_SAFETY')) low_stock,
       (select count(*) from AFD_INV_STOCK_V s where s.company_id = c.company_id and s.stock_alert = 'OUT_OF_STOCK') out_of_stock,
       (select count(*) from AFD_INV_STOCK_V s where s.company_id = c.company_id and s.stock_alert = 'OVERSTOCK') overstock,
       (select count(*) from AFD_INV_NEAR_EXPIRY_V n where n.company_id = c.company_id and n.expiry_state = 'NEAR_EXPIRY') near_expiry,
       (select count(*) from AFD_INV_NEAR_EXPIRY_V n where n.company_id = c.company_id and n.expiry_state = 'EXPIRED') expired,
       (select nvl(sum(s.quarantine_qty), 0) from AFD_INV_STOCK_V s where s.company_id = c.company_id) quarantine_qty,
       (select nvl(sum(s.reserved_qty), 0) from AFD_INV_STOCK_V s where s.company_id = c.company_id) reserved_qty,
       (select nvl(sum(s.in_transit_qty), 0) from AFD_INV_STOCK_V s where s.company_id = c.company_id) in_transit_qty,
       (select count(*) from AFD_INV_PENDING_V p where p.company_id = c.company_id and p.next_action = 'RECEIVE') transfers_to_receive,
       (select count(*) from AFD_INV_PUTAWAY_V p where p.company_id = c.company_id) putaway_lines,
       (select count(*) from AFD_INV_APPROVAL_INBOX_V a where a.company_id = c.company_id and a.can_act = 'Y') my_approvals,
       (select count(*) from AFD_INV_EVENTS_V e where e.company_id = c.company_id and e.proc_status in ('WAITING','FAILED')) integration_waiting,
       (select count(*) from AFD_INV_NEGATIVE_V n where n.company_id = c.company_id) negative_balances,
       (select count(*) from AFD_INV_COUNTS_V k where k.company_id = c.company_id and k.count_status in ('IN_PROGRESS','SUBMITTED','RECOUNT')) open_counts,
       (select count(*) from AFD_INV_REPLENISHMENT_V r where r.company_id = c.company_id and r.rec_status in ('NEW','APPROVED')) open_recommendations
  from AFD_INV_MY_COMPANIES_V c
/
