-- OPTIONAL synthetic demonstration data for Inventory (fictional; development only).
-- Uses the synthetic Purchase demo company AFPDEMO (load P60_SYNTHETIC_DEMO_DATA.sql first) and walks real
-- documents through the Inventory APIs: opening stock, issue, transfer with partial receipt, damage movement,
-- reservation, a cycle count in progress and replenishment recommendations. Nothing is inserted into stock
-- tables directly: every quantity comes from a posted document.
-- Runs once: skipped when the Inventory demo is already present (opening stock with reference DEMO-OPENING).
-- Works in SQL Workshop > SQL Scripts and in SQL*Plus/SQLcl.
set serveroutput on size unlimited
declare
  n number; co number; br number; wh number; wh2 number; cc number;
  l_a01 number; l_a02 number; l_b01 number; l_d01 number;
  u_ea number; u_box number; u_kg number;
  i_paper number; i_steel number; i_glove number; i_seal number; i_cab number;
  b_acme number; g_cons number; g_spare number;
  d number; ln number; r number; k number;
  function unit(c varchar2) return number is x number; begin select unit_id into x from AFD_CFG_UNITS where unit_code = c; return x; end;
  procedure approve_all(p_doc_id number) is
    l_type varchar2(30);
  begin
    select doc_type into l_type from AFD_INV_DOCS where doc_id = p_doc_id;
    for t in (select task_id from AFD_APPROVAL_TASKS where module_code = 'INVENTORY' and doc_type = l_type and doc_id = p_doc_id
                 and status = 'PENDING' order by level_no) loop
      AFD_INV_DOC.approval_decide(t.task_id, 'APPROVE', 'Synthetic demo approval');
    end loop;
  end;
  procedure flow(p_doc_id number) is
  begin
    AFD_INV_DOC.submit(p_doc_id);
    approve_all(p_doc_id);
    AFD_INV_DOC.post(p_doc_id);
  end;
begin
  select max(company_id) into co from AFD_SAAS_COMPANIES where company_code = 'AFPDEMO';
  if co is null then
    dbms_output.put_line('The synthetic Purchase demo company AFPDEMO is not present: run P60_SYNTHETIC_DEMO_DATA.sql first. Nothing loaded.');
    return;
  end if;
  select count(*) into n from AFD_INV_DOCS where company_id = co and reference_no = 'DEMO-OPENING';
  if n > 0 then dbms_output.put_line('Synthetic Inventory demo already present; nothing loaded.'); return; end if;
  AFD_CORE.set_test_user('AFERP_DEV_OWNER');

  AFD_INV.ensure_settings(co);
  -- Single-account development edition: the one owner account must be able to approve its own demo documents.
  update AFD_INV_SETTINGS set self_approval = 'Y', near_expiry_days = 45 where company_id = co;
  select max(branch_id) into br from AFD_SAAS_BRANCHES where company_id = co and branch_code = 'HQ';
  select max(cost_center_id) into cc from AFD_COST_CENTERS where company_id = co and cost_center_code = 'CC-OPS';
  select warehouse_id into wh from AFD_WAREHOUSES where company_id = co and warehouse_code = 'WH-MAIN';
  insert into AFD_WAREHOUSES (company_id, branch_id, warehouse_code, warehouse_name, warehouse_type, country_code, city_name, capacity_qty, capacity_unit)
  values (co, br, 'WH-BR2', 'Branch store (synthetic)', 'STANDARD', 'AE', 'Sharjah', 5000, 'units') returning warehouse_id into wh2;
  update AFD_WAREHOUSES set capacity_qty = 20000, capacity_unit = 'units' where warehouse_id = wh;
  AFD_INV.prepare_warehouse(wh);
  AFD_INV.prepare_warehouse(wh2);
  select location_id into l_a01 from AFD_STORAGE_LOCATIONS where warehouse_id = wh and location_code = 'A-01';
  insert into AFD_STORAGE_LOCATIONS (company_id, warehouse_id, location_code, location_name, location_kind, location_role, pick_sequence)
  values (co, wh, 'A-02', 'Aisle A bin 02', 'BIN', 'STORAGE', 20) returning location_id into l_a02;
  insert into AFD_STORAGE_LOCATIONS (company_id, warehouse_id, location_code, location_name, location_kind, location_role, pick_sequence, allowed_storage)
  values (co, wh, 'B-01', 'Cold room bin 01', 'BIN', 'STORAGE', 30, 'CHILLED') returning location_id into l_b01;
  insert into AFD_STORAGE_LOCATIONS (company_id, warehouse_id, location_code, location_name, location_kind, location_role, pick_sequence)
  values (co, wh2, 'S-01', 'Shelf 01', 'SHELF', 'STORAGE', 10) returning location_id into l_d01;

  u_ea := unit('EA'); u_box := unit('BOX'); u_kg := unit('KG');
  insert into AFD_INV_BRANDS (company_id, brand_code, brand_name) values (co, 'ACME', 'Acme Industrial (fictional)') returning brand_id into b_acme;
  insert into AFD_INV_PRODUCT_GROUPS (company_id, group_code, group_name) values (co, 'CONS', 'Consumables') returning product_group_id into g_cons;
  insert into AFD_INV_PRODUCT_GROUPS (company_id, group_code, group_name) values (co, 'SPARE', 'Maintenance spares') returning product_group_id into g_spare;
  select item_id into i_paper from AFD_ITEMS where company_id = co and item_code = 'OF-PAPER-A4';
  select item_id into i_steel from AFD_ITEMS where company_id = co and item_code = 'RM-STL-304';
  update AFD_ITEMS set sku = 'PAP-A4-80', stock_class = 'CONSUMABLE', product_group_id = g_cons, reorder_level = 150, reorder_qty = 200,
         safety_stock_qty = 40, min_stock_qty = 100, max_stock_qty = 600, lead_time_days = 7, default_warehouse_id = wh
   where item_id = i_paper;
  update AFD_ITEMS set sku = 'STL-304-2MM', stock_class = 'RAW_MATERIAL', reorder_level = 1000, safety_stock_qty = 500, lead_time_days = 60
   where item_id = i_steel;
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id, sku, stock_class, brand_id, product_group_id,
                         lot_controlled, expiry_tracked, shelf_life_days, storage_requirement, reorder_level, safety_stock_qty, lead_time_days)
  values (co, 'CN-GLOVE-NIT', 'Nitrile gloves, box of 100 (synthetic)', 'STOCK', u_ea, 'GLV-NIT-M', 'CONSUMABLE', b_acme, g_cons,
          'Y', 'Y', 730, 'AMBIENT', 60, 20, 10) returning item_id into i_glove;
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id, sku, stock_class, brand_id, product_group_id,
                         serial_tracked, storage_requirement, reorder_level, lead_time_days)
  values (co, 'SP-PUMP-SEAL', 'Pump mechanical seal kit (synthetic)', 'STOCK', u_ea, 'SEAL-MK2', 'SPARE_PART', b_acme, g_spare,
          'Y', 'SECURE', 2, 21) returning item_id into i_seal;
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id, sku, stock_class, max_stock_qty, default_warehouse_id)
  values (co, 'FG-CAB-01', 'Steel storage cabinet (synthetic)', 'STOCK', u_ea, 'CAB-01', 'FINISHED_GOOD', 50, wh) returning item_id into i_cab;
  insert into AFD_INV_ITEM_BARCODES (company_id, item_id, barcode, barcode_type, is_primary) values (co, i_paper, '2990000000017', 'EAN13', 'Y');
  insert into AFD_INV_ITEM_BARCODES (company_id, item_id, barcode, barcode_type, unit_id) values (co, i_paper, 'PAP-A4-BOX', 'CODE128', u_box);
  insert into AFD_INV_ITEM_BARCODES (company_id, item_id, barcode, barcode_type, is_primary) values (co, i_glove, '2990000000024', 'EAN13', 'Y');
  insert into AFD_INV_ITEM_BARCODES (company_id, item_id, barcode, barcode_type, is_primary) values (co, i_cab, '2990000000031', 'EAN13', 'Y');
  insert into AFD_INV_ITEM_LOCATIONS (company_id, item_id, warehouse_id, location_id, is_default, max_qty) values (co, i_paper, wh, l_a01, 'Y', 800);
  insert into AFD_INV_ITEM_LOCATIONS (company_id, item_id, warehouse_id, location_id, is_default) values (co, i_glove, wh, l_a02, 'Y');
  insert into AFD_INV_ITEM_LOCATIONS (company_id, item_id, warehouse_id, location_id, is_default) values (co, i_cab, wh, l_a02, 'Y');
  insert into AFD_INV_ITEM_LOCATIONS (company_id, item_id, warehouse_id, location_id, is_default) values (co, i_paper, wh2, l_d01, 'Y');

  -- Opening stock (needs approval by company policy).
  d := AFD_INV_DOC.create_doc(co, 'OPENING_STOCK', wh, p_reference => 'DEMO-OPENING', p_remarks => 'Synthetic opening balances');
  ln := AFD_INV_DOC.add_line(d, i_paper, 240, u_ea, p_to_location_id => l_a01, p_unit_cost => 4.2);
  ln := AFD_INV_DOC.add_line(d, i_glove, 100, u_ea, p_to_location_id => l_a02, p_batch_no => 'GL-2611', p_unit_cost => 18.5,
                             p_expiry_date => trunc(sysdate) + 400, p_mfg_date => trunc(sysdate) - 30);
  ln := AFD_INV_DOC.add_line(d, i_glove, 30, u_ea, p_to_location_id => l_a02, p_batch_no => 'GL-2512', p_unit_cost => 17.9,
                             p_expiry_date => trunc(sysdate) + 20, p_mfg_date => trunc(sysdate) - 700);
  ln := AFD_INV_DOC.add_line(d, i_seal, 3, u_ea, p_to_location_id => l_a01, p_unit_cost => 640, p_serials => 'SEAL-D-0001,SEAL-D-0002,SEAL-D-0003');
  ln := AFD_INV_DOC.add_line(d, i_cab, 12, u_ea, p_to_location_id => l_a02, p_unit_cost => 385);
  ln := AFD_INV_DOC.add_line(d, i_steel, 800, u_kg, p_to_location_id => l_a01, p_batch_no => 'HT-77812', p_unit_cost => 15.2);
  flow(d);

  -- Material issue to operations (no approval by default).
  d := AFD_INV_DOC.create_doc(co, 'MATERIAL_ISSUE', wh, p_purpose => 'CONSUMPTION', p_reference => 'DEMO-ISSUE-OPS');
  update AFD_INV_DOCS set cost_center_id = cc where doc_id = d;
  ln := AFD_INV_DOC.add_line(d, i_paper, 6, u_box);
  ln := AFD_INV_DOC.add_line(d, i_glove, 10, u_ea);
  flow(d);

  -- Transfer to the branch store: dispatched, partially received.
  d := AFD_INV_DOC.create_doc(co, 'STOCK_TRANSFER', wh, wh2, p_purpose => 'REPLENISHMENT', p_reference => 'DEMO-TRANSFER');
  ln := AFD_INV_DOC.add_line(d, i_paper, 80, u_ea);
  flow(d);
  AFD_INV_DOC.receive_transfer(d, ln, 50, l_d01, 'DEMO-TRANSFER-RECEIVE-1');

  -- Damaged stock moved to the damaged area.
  d := AFD_INV_DOC.create_doc(co, 'DAMAGE_MOVEMENT', wh, p_reason_code => 'WATER', p_reference => 'DEMO-DAMAGE');
  ln := AFD_INV_DOC.add_line(d, i_cab, 1, u_ea, p_reason => 'Dented door found during inspection (synthetic)');
  flow(d);

  -- Draft adjustment waiting for submission.
  d := AFD_INV_DOC.create_doc(co, 'STOCK_ADJUSTMENT', wh, p_reason_code => 'FOUND', p_reference => 'DEMO-ADJ-DRAFT',
                              p_remarks => 'Draft left for the reviewer (synthetic)');
  ln := AFD_INV_DOC.add_line(d, i_paper, 5, u_ea, p_to_location_id => l_a01, p_unit_cost => 4.2, p_reason => 'Found during housekeeping');

  -- Reservation for a future sales order, allocated to locations.
  r := AFD_INV.reserve(p_item_id => i_cab, p_warehouse_id => wh, p_qty => 4, p_source_ref => 'Future sales order DEMO-SO-001 (synthetic)',
                       p_request_key => 'DEMO-RES-CAB-1');
  AFD_INV.allocate(r);

  -- Cycle count of bin A-02 in progress (snapshot mode, so the demo warehouse keeps working).
  k := AFD_INV_CNT.start_count(co, wh, 'LOCATION', p_location_id => l_a02, p_mode => 'SNAPSHOT', p_blind => 'Y',
                               p_assigned_to => 'AFERP_DEV_OWNER', p_remarks => 'Synthetic cycle count');
  for x in (select count_line_id, snapshot_qty from AFD_INV_COUNT_LINES where count_id = k order by count_line_id fetch first 1 rows only) loop
    AFD_INV_CNT.enter_count(x.count_line_id, x.snapshot_qty - 1);
  end loop;

  -- Replenishment recommendations from the reorder settings.
  n := AFD_INV_RPL.calculate(co);
  commit;
  AFD_CORE.set_test_user(null);
  dbms_output.put_line('Synthetic Inventory demo loaded for AFPDEMO (company_id ' || co || '); ' || n || ' replenishment recommendation(s).');
exception
  when others then
    rollback;
    AFD_CORE.set_test_user(null);
    raise;
end;
/
