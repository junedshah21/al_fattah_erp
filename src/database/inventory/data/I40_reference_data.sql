-- Global reference data for Inventory. Inserts only rows that are missing; never updates or deletes existing rows.
begin
  for r in (
    select 'OPENING_STOCK' t, 'Opening Stock' n, 'Y' f from dual union all
    select 'INV_GOODS_RECEIPT', 'Inventory Goods Receipt (from Purchase)', 'Y' from dual union all
    select 'MATERIAL_RECEIPT', 'Material Receipt', 'Y' from dual union all
    select 'MATERIAL_ISSUE', 'Material Issue / Material Request', 'Y' from dual union all
    select 'MATERIAL_RETURN', 'Material Return to Store', 'Y' from dual union all
    select 'STOCK_TRANSFER', 'Stock Transfer', 'N' from dual union all
    select 'INTERNAL_MOVE', 'Internal Move / Putaway / Picking', 'N' from dual union all
    select 'STOCK_ADJUSTMENT', 'Stock Adjustment', 'Y' from dual union all
    select 'STOCK_WRITE_OFF', 'Stock Write-off', 'Y' from dual union all
    select 'DAMAGE_MOVEMENT', 'Damaged Stock Movement', 'N' from dual union all
    select 'EXPIRY_MOVEMENT', 'Expired Stock Movement', 'N' from dual union all
    select 'STOCK_RECLASSIFICATION', 'Stock Reclassification', 'Y' from dual union all
    select 'SUPPLIER_RETURN', 'Return to Supplier (stock)', 'Y' from dual union all
    select 'QUALITY_RELEASE', 'Quality Release / Rejection', 'N' from dual union all
    select 'COUNT_ADJUSTMENT', 'Count Variance Adjustment', 'Y' from dual union all
    select 'COST_ADJUSTMENT', 'Inventory Cost Adjustment', 'Y' from dual union all
    select 'STOCK_REVERSAL', 'Inventory Reversal', 'Y' from dual union all
    select 'STOCK_COUNT', 'Physical / Cycle Count', 'N' from dual union all
    select 'STOCK_RESERVATION', 'Stock Reservation', 'N' from dual) loop
    insert into AFD_CFG_DOCUMENT_TYPES (document_type, type_name, module_code, is_financial)
    select r.t, r.n, 'INVENTORY', r.f from dual
     where not exists (select 1 from AFD_CFG_DOCUMENT_TYPES where document_type = r.t);
  end loop;
  -- AI assistant tool catalog (metadata only; read-only tools; no AI provider is connected; no tool changes stock).
  for r in (
    select 'INV_STOCK_AVAILABILITY' c, 'Stock availability' n, 'VIEWER' cap,
           'On-hand, available, reserved, free, quarantine, in-transit and expected quantity of an item by warehouse.' d,
           '{"type":"object","required":["item_id"],"properties":{"item_id":{"type":"integer"},"warehouse_id":{"type":"integer"}},"additionalProperties":false}' j from dual union all
    select 'INV_WAREHOUSE_OVERVIEW', 'Warehouse overview', 'VIEWER',
           'Stock value, locations, occupancy and open work (putaway, transfers, counts) per warehouse.',
           '{"type":"object","properties":{"warehouse_id":{"type":"integer"}},"additionalProperties":false}' from dual union all
    select 'INV_LOW_STOCK', 'Low stock', 'VIEWER',
           'Items at or below their reorder level or safety stock, and out-of-stock items.',
           '{"type":"object","properties":{"warehouse_id":{"type":"integer"}},"additionalProperties":false}' from dual union all
    select 'INV_REORDER_RECOMMENDATIONS', 'Reorder recommendations', 'VIEWER',
           'Open replenishment recommendations with suggested quantities (read only; nothing is ordered).',
           '{"type":"object","properties":{},"additionalProperties":false}' from dual union all
    select 'INV_VALUATION_SUMMARY', 'Valuation summary', 'VIEWER',
           'Stock value in the base currency by warehouse and category, with the costing method.',
           '{"type":"object","properties":{},"additionalProperties":false}' from dual union all
    select 'INV_NEAR_EXPIRY', 'Near-expiry and expired batches', 'VIEWER',
           'Batches expiring within N days (1 to 365) or already expired, with quantities.',
           '{"type":"object","properties":{"days":{"type":"integer","minimum":1,"maximum":365}},"additionalProperties":false}' from dual union all
    select 'INV_SLOW_MOVING', 'Slow-moving stock', 'VIEWER',
           'Slow-moving, non-moving and dead stock by days since the last movement.',
           '{"type":"object","properties":{},"additionalProperties":false}' from dual union all
    select 'INV_MOVEMENT_HISTORY', 'Movement history', 'VIEWER',
           'The latest stock movements of an item (up to 100), newest first.',
           '{"type":"object","required":["item_id"],"properties":{"item_id":{"type":"integer"},"limit":{"type":"integer","minimum":1,"maximum":100}},"additionalProperties":false}' from dual union all
    select 'INV_BATCH_TRACE', 'Batch traceability', 'VIEWER',
           'Receipt source, movements and current locations of one batch.',
           '{"type":"object","required":["batch_id"],"properties":{"batch_id":{"type":"integer"}},"additionalProperties":false}' from dual union all
    select 'INV_SERIAL_TRACE', 'Serial traceability', 'VIEWER',
           'Status, location, warranty and movement history of one serial number.',
           '{"type":"object","required":["serial_no"],"properties":{"serial_no":{"type":"string","maxLength":80}},"additionalProperties":false}' from dual union all
    select 'INV_PENDING_TRANSFERS', 'Pending transfers', 'VIEWER',
           'Transfers dispatched and not yet fully received, with quantities in transit.',
           '{"type":"object","properties":{},"additionalProperties":false}' from dual union all
    select 'INV_EXCEPTIONS', 'Inventory exceptions', 'VIEWER',
           'Negative balances, reconciliation differences, integration events waiting, expired available stock.',
           '{"type":"object","properties":{},"additionalProperties":false}' from dual) loop
    insert into AFD_AI_TOOLS (tool_code, module_code, tool_name, description, access_mode, required_capability, input_schema, status)
    select r.c, 'INVENTORY', r.n, r.d, 'READ', r.cap, r.j, 'ENABLED' from dual
     where not exists (select 1 from AFD_AI_TOOLS where tool_code = r.c);
  end loop;
  merge into AFD_SCHEMA_COMPONENTS t using (select 'INVENTORY' c, 'INVENTORY-DEV-1.1' v from dual) s
     on (t.component_code = s.c and t.version_label = s.v)
   when not matched then insert (component_code, version_label, notes)
        values (s.c, s.v, 'Inventory & Warehouse Management development edition: AFD_INV objects and master extensions.');
  commit;
end;
/
