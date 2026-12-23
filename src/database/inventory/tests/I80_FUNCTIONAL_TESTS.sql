-- Inventory functional test suite (PL/SQL, runs inside the database).
-- Creates its own fixtures (companies T_INVTEST, T_INVFIFO, T_INVOUT and test users TI_*), exercises the Inventory
-- and Purchase APIs as different users, and ROLLS BACK everything at the end: no data is kept.
-- Output: one line per check (PASS/FAIL) and a summary line. Nothing here commits.
-- Safe to run on a development schema only; it refuses to run if T_INVTEST already exists.
set serveroutput on size unlimited
declare
  g_pass pls_integer := 0; g_fail pls_integer := 0; g_section varchar2(100);
  co number; co2 number; co3 number; br number; br3 number; fy number;
  wh1 number; wh2 number; wh_o number; wh3 number; l1 number; l2 number; l3 number; l21 number; l31 number;
  u_ea number; u_box number;
  i_a number; i_b number; i_s number; i_f number; i_p number; i_q number; i_svc number; i_o number;
  s1 number; po number; pol number; pol2 number; grn number; grn2 number; rl number; rl2 number; ret number; lc number;
  d number; d2 number; d3 number; ln number; r1 number; r2 number; c1 number; rec number; req number; x number;
  n number; m number; v varchar2(4000); c clob; t number; l_before number;
  i_lc number; po3 number; pol3 number; grn3 number; rl3 number; lc3 number; dn3 number; di3 number; rem3 number; in3 number;
  v0 number; c0 number; tries pls_integer;

  procedure section(p varchar2) is begin g_section := p; dbms_output.put_line('-- ' || p); end;
  procedure chk(p_name varchar2, p_ok boolean, p_info varchar2 default null) is
  begin
    if p_ok then g_pass := g_pass + 1; dbms_output.put_line('PASS ' || p_name);
    else g_fail := g_fail + 1; dbms_output.put_line('FAIL ' || p_name || case when p_info is not null then ' [' || substr(p_info, 1, 300) || ']' end); end if;
  end;
  procedure as_user(u varchar2) is begin AFD_CORE.set_test_user(u); end;
  procedure grant_cap(u varchar2, p_co number, cap varchar2, p_mod varchar2 default 'INVENTORY') is
  begin insert into AFD_SEC_USER_ACCESS (user_name, company_id, module_code, capability) values (u, p_co, p_mod, cap); end;
  function num(p_sql varchar2) return number is r number; begin execute immediate p_sql into r; return r; end;
  function str(p_sql varchar2) return varchar2 is r varchar2(4000); begin execute immediate p_sql into r; return r; end;
  function dstat(p_id number) return varchar2 is r varchar2(30); begin select doc_status into r from AFD_INV_DOCS where doc_id = p_id; return r; end;
  -- Stock position of an item in a warehouse (from the engine's item-warehouse row).
  function onhand(p_item number, p_wh number) return number is r number;
  begin select nvl(sum(qty_on_hand), 0) into r from AFD_INV_BALANCES where item_id = p_item and warehouse_id = p_wh; return r; end;
  function avail(p_item number, p_wh number, p_status varchar2 default 'AVAILABLE') return number is r number;
  begin select nvl(sum(qty_on_hand), 0) into r from AFD_INV_BALANCES where item_id = p_item and warehouse_id = p_wh and stock_status = p_status; return r; end;
  function wval(p_item number, p_wh number) return number is r number;
  begin select nvl(max(stock_value), 0) into r from AFD_INV_ITEM_WH where item_id = p_item and warehouse_id = p_wh; return r; end;
  function ledger_val(p_item number, p_wh number) return number is r number;
  begin select nvl(sum(value_base), 0) into r from AFD_INV_LEDGER where item_id = p_item and warehouse_id = p_wh; return r; end;
  function task(p_doc_type varchar2, p_doc_id number) return number is r number;
  begin
    select min(task_id) into r from AFD_APPROVAL_TASKS where doc_type = p_doc_type and doc_id = p_doc_id and status = 'PENDING';
    return r;
  end;
  procedure approve_doc(p_doc_id number, u varchar2 default 'TI_APP') is
    l_type varchar2(30);
  begin
    select doc_type into l_type from AFD_INV_DOCS where doc_id = p_doc_id;
    as_user(u); AFD_INV_DOC.approval_decide(task(l_type, p_doc_id), 'APPROVE', 'Test approval');
  end;
  -- Create, submit (and approve when the policy requires it) and post a document as the given operator.
  procedure flow(p_doc_id number, u varchar2 default 'TI_OP') is
  begin
    as_user(u); AFD_INV_DOC.submit(p_doc_id);
    if dstat(p_doc_id) = 'SUBMITTED' then approve_doc(p_doc_id); end if;
    as_user(u); AFD_INV_DOC.post(p_doc_id);
  end;
  function recon_ok(p_co number) return boolean is r number;
  begin
    select count(*) into r from AFD_INV_RECON_V where company_id = p_co
       and (position_qty <> ledger_qty or position_qty <> balance_qty or abs(position_value - ledger_value) > 0.0001
            or (costing_method = 'FIFO' and (abs(position_value - layer_value) > 0.0001 or position_qty <> layer_qty)));
    return r = 0;
  end;
  function recon_info(p_co number) return varchar2 is r varchar2(4000);
  begin
    select listagg(item_code || '@' || warehouse_code || ' pos ' || position_qty || '/' || position_value || ' led ' || ledger_qty || '/' || ledger_value
                   || ' bal ' || balance_qty || ' lay ' || layer_qty || '/' || layer_value, '; ') within group (order by item_code)
      into r from AFD_INV_RECON_V where company_id = p_co
       and (position_qty <> ledger_qty or position_qty <> balance_qty or abs(position_value - ledger_value) > 0.0001
            or (costing_method = 'FIFO' and (abs(position_value - layer_value) > 0.0001 or position_qty <> layer_qty)));
    return r;
  end;
begin
  select count(*) into n from AFD_SAAS_COMPANIES where company_code in ('T_INVTEST', 'T_INVFIFO', 'T_INVOUT');
  if n > 0 then raise_application_error(-20000, 'Test companies already exist; refusing to run.'); end if;
  select count(*) into l_before from AFD_INV_LEDGER;
  savepoint suite_start;

  ---------------------------------------------------------------- fixtures (as owner)
  as_user('AFERP_DEV_OWNER');
  insert into AFD_SAAS_COMPANIES (company_code, legal_name, country_code, base_currency, fy_start_month)
  values ('T_INVTEST', 'Inventory test company', 'AE', 'AED', 1) returning company_id into co;
  insert into AFD_SAAS_COMPANIES (company_code, legal_name, country_code, base_currency, fy_start_month)
  values ('T_INVOUT', 'Inventory isolation company', 'IN', 'INR', 4) returning company_id into co2;
  insert into AFD_SAAS_COMPANIES (company_code, legal_name, country_code, base_currency, fy_start_month)
  values ('T_INVFIFO', 'Inventory FIFO company', 'AE', 'AED', 1) returning company_id into co3;
  insert into AFD_SAAS_BRANCHES (company_id, branch_code, branch_name, branch_type, country_code, is_head_office)
  values (co, 'TI-HQ', 'Test HQ', 'OFFICE', 'AE', 'Y') returning branch_id into br;
  insert into AFD_SAAS_BRANCHES (company_id, branch_code, branch_name, branch_type, country_code, is_head_office)
  values (co3, 'TF-HQ', 'FIFO HQ', 'OFFICE', 'AE', 'Y') returning branch_id into br3;
  insert into AFD_CFG_FINANCIAL_YEARS (company_id, fy_code, fy_name, start_date, end_date, status)
  values (co, 'TI' || to_char(sysdate, 'YYYY'), 'Test FY', trunc(sysdate, 'YYYY'), add_months(trunc(sysdate, 'YYYY'), 12) - 1, 'OPEN') returning fy_id into fy;
  insert into AFD_CFG_FINANCIAL_YEARS (company_id, fy_code, fy_name, start_date, end_date, status)
  values (co3, 'TF' || to_char(sysdate, 'YYYY'), 'FIFO FY', trunc(sysdate, 'YYYY'), add_months(trunc(sysdate, 'YYYY'), 12) - 1, 'OPEN');
  AFD_INV.ensure_settings(co); AFD_INV.ensure_settings(co2); AFD_INV.ensure_settings(co3);
  AFD_PUR.ensure_settings(co);
  update AFD_PUR_SETTINGS set self_approval = 'N', approval_fallback = 'SINGLE', over_receipt_pct = 10, qty_tolerance_pct = 0 where company_id = co;
  update AFD_INV_SETTINGS set costing_method = 'FIFO' where company_id = co3;
  select unit_id into u_ea from AFD_CFG_UNITS where unit_code = 'EA';
  select unit_id into u_box from AFD_CFG_UNITS where unit_code = 'BOX';
  insert into AFD_WAREHOUSES (company_id, branch_id, warehouse_code, warehouse_name) values (co, br, 'TI-W1', 'Main store') returning warehouse_id into wh1;
  insert into AFD_WAREHOUSES (company_id, branch_id, warehouse_code, warehouse_name) values (co, br, 'TI-W2', 'Branch store') returning warehouse_id into wh2;
  insert into AFD_WAREHOUSES (company_id, warehouse_code, warehouse_name) values (co2, 'TO-W1', 'Other company store') returning warehouse_id into wh_o;
  insert into AFD_WAREHOUSES (company_id, branch_id, warehouse_code, warehouse_name) values (co3, br3, 'TF-W1', 'FIFO store') returning warehouse_id into wh3;
  insert into AFD_STORAGE_LOCATIONS (company_id, warehouse_id, location_code, location_name, location_kind) values (co, wh1, 'TI-B1', 'Bin 1', 'BIN') returning location_id into l1;
  insert into AFD_STORAGE_LOCATIONS (company_id, warehouse_id, location_code, location_name, location_kind) values (co, wh1, 'TI-B2', 'Bin 2', 'BIN') returning location_id into l2;
  insert into AFD_STORAGE_LOCATIONS (company_id, warehouse_id, location_code, location_name, location_kind) values (co, wh1, 'TI-B3', 'Bin 3', 'BIN') returning location_id into l3;
  insert into AFD_STORAGE_LOCATIONS (company_id, warehouse_id, location_code, location_name, location_kind) values (co, wh2, 'TI-W2B1', 'W2 bin', 'BIN') returning location_id into l21;
  insert into AFD_STORAGE_LOCATIONS (company_id, warehouse_id, location_code, location_name, location_kind) values (co3, wh3, 'TF-B1', 'FIFO bin', 'BIN') returning location_id into l31;
  AFD_INV.prepare_warehouse(wh1); AFD_INV.prepare_warehouse(wh2); AFD_INV.prepare_warehouse(wh3);
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id, reorder_level, reorder_qty, safety_stock_qty, max_stock_qty)
  values (co, 'TI-A', 'Plain stock item', 'STOCK', u_ea, 50, 100, 20, 500) returning item_id into i_a;
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id, lot_controlled, expiry_tracked)
  values (co, 'TI-B', 'Batch item with expiry', 'STOCK', u_ea, 'Y', 'Y') returning item_id into i_b;
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id, serial_tracked)
  values (co, 'TI-S', 'Serial item', 'STOCK', u_ea, 'Y') returning item_id into i_s;
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id)
  values (co3, 'TF-A', 'FIFO item', 'STOCK', u_ea) returning item_id into i_f;
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id)
  values (co, 'TI-P', 'Purchased item', 'STOCK', u_ea) returning item_id into i_p;
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id, inspection_required)
  values (co, 'TI-Q', 'Inspected purchased item', 'STOCK', u_ea, 'Y') returning item_id into i_q;
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id)
  values (co, 'TI-SVC', 'Service', 'SERVICE', u_ea) returning item_id into i_svc;
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id)
  values (co2, 'TO-A', 'Other company item', 'STOCK', u_ea) returning item_id into i_o;
  insert into AFD_ITEM_UOM_CONVERSIONS (company_id, item_id, from_unit_id, to_unit_id, factor) values (co, i_a, u_box, u_ea, 12);
  insert into AFD_INV_ITEM_BARCODES (company_id, item_id, barcode, unit_id) values (co, i_a, 'TI0000000001', u_ea);
  -- Inventory users
  grant_cap('TI_ADM', co, 'ADMIN'); grant_cap('TI_ADM', co3, 'ADMIN');
  grant_cap('TI_OP', co, 'RECEIVER'); grant_cap('TI_OP', co3, 'RECEIVER');
  grant_cap('TI_REQ', co, 'REQUESTER');
  grant_cap('TI_APP', co, 'APPROVER'); grant_cap('TI_APP', co3, 'APPROVER');
  grant_cap('TI_SELF', co, 'RECEIVER'); grant_cap('TI_SELF', co, 'APPROVER');
  grant_cap('TI_INS', co, 'INSPECTOR');
  grant_cap('TI_VIEW', co, 'VIEWER');
  grant_cap('TI_W1', co, 'RECEIVER');
  grant_cap('TI_OUT', co2, 'ADMIN');
  -- Purchase users of the same company (integration)
  grant_cap('TI_SUP', co, 'SUPPLIER_MANAGER', 'PURCHASE'); grant_cap('TI_BUY', co, 'BUYER', 'PURCHASE');
  grant_cap('TI_PAPP', co, 'APPROVER', 'PURCHASE'); grant_cap('TI_RCV', co, 'RECEIVER', 'PURCHASE');
  grant_cap('TI_RCV', co, 'INSPECTOR', 'PURCHASE'); grant_cap('TI_OP', co, 'REQUESTER', 'PURCHASE');
  grant_cap('TI_PADM', co, 'ADMIN', 'PURCHASE');

  ---------------------------------------------------------------- setup and masters
  section('Settings, masters and warehouse structure');
  chk('inventory settings default to moving average without negative stock',
      str('select costing_method || ''/'' || allow_negative_stock from AFD_INV_SETTINGS where company_id = ' || co) = 'MOVING_AVERAGE/N');
  chk('warehouse prepared with receiving, quarantine, rejected, damaged, dispatch and transit areas',
      num('select count(distinct location_role) from AFD_STORAGE_LOCATIONS where warehouse_id = ' || wh1
          || ' and location_role in (''RECEIVING'',''QUARANTINE'',''REJECTED'',''DAMAGED'',''DISPATCH'',''TRANSIT'')') = 6);
  begin savepoint t; update AFD_INV_SETTINGS set allow_negative_stock = 'Y' where company_id = co;
    chk('negative stock needs a documented policy', false);
  exception when others then rollback to t; chk('negative stock needs a documented policy', sqlcode = -2290, sqlerrm); end;
  as_user('TI_OP');
  begin savepoint t; insert into AFD_INV_BRANDS (company_id, brand_code, brand_name) values (co, 'TB', 'Test brand');
    chk('operator cannot maintain brands (ADMIN)', false);
  exception when others then rollback to t; chk('operator cannot maintain brands (ADMIN)', sqlcode = -20100, sqlerrm); end;
  as_user('TI_ADM');
  insert into AFD_INV_BRANDS (company_id, brand_code, brand_name) values (co, 'TB', 'Test brand') returning brand_id into x;
  update AFD_ITEMS set brand_id = x, sku = 'SKU-TI-A' where item_id = i_a;
  chk('inventory admin maintains shared item master (brand, SKU)', str('select sku from AFD_ITEMS where item_id = ' || i_a) = 'SKU-TI-A');
  chk('scan lookup finds an item by barcode', json_value(AFD_INV_UI.scan_lookup('TI0000000001'), '$.kind') = 'ITEM');
  chk('scan lookup finds an item by SKU', json_value(AFD_INV_UI.scan_lookup('SKU-TI-A'), '$.id' returning number) = i_a);
  as_user('TI_OUT');
  chk('other-company user cannot look up this company''s barcode', json_value(AFD_INV_UI.scan_lookup('TI0000000001'), '$.kind') = 'NONE');

  ---------------------------------------------------------------- opening stock and approvals
  section('Opening stock, numbering and approvals');
  as_user('TI_ADM');
  d := AFD_INV_DOC.create_doc(co, 'OPENING_STOCK', wh1, p_remarks => 'Opening');
  chk('document numbered with the Opening stock prefix', str('select doc_no from AFD_INV_DOCS where doc_id = ' || d) like 'OS-%',
      str('select doc_no from AFD_INV_DOCS where doc_id = ' || d));
  ln := AFD_INV_DOC.add_line(d, i_a, 100, u_ea, p_to_location_id => l1, p_unit_cost => 10);
  begin savepoint t; AFD_INV_DOC.post(d); chk('opening stock cannot post before approval', false);
  exception when others then rollback to t; chk('opening stock cannot post before approval', sqlcode = -20000, sqlerrm); end;
  AFD_INV_DOC.submit(d);
  chk('opening stock submitted for approval', dstat(d) = 'SUBMITTED');
  begin savepoint t; update AFD_INV_DOC_LINES set quantity = 1 where line_id = ln; chk('submitted document lines are locked', false);
  exception when others then rollback to t; chk('submitted document lines are locked', sqlcode in (-20100, -20120, -20000), sqlerrm); end;
  as_user('TI_OP');
  begin savepoint t; AFD_INV_DOC.approval_decide(task('OPENING_STOCK', d), 'APPROVE', 'x'); chk('operator without APPROVER cannot approve', false);
  exception when others then rollback to t; chk('operator without APPROVER cannot approve', sqlcode = -20100, sqlerrm); end;
  as_user('TI_APP');
  begin savepoint t; AFD_INV_DOC.approval_decide(task('OPENING_STOCK', d), 'REJECT', null); chk('rejection needs a reason', false);
  exception when others then rollback to t; chk('rejection needs a reason', sqlcode = -20000, sqlerrm); end;
  AFD_INV_DOC.approval_decide(task('OPENING_STOCK', d), 'APPROVE', 'ok');
  chk('opening stock approved', dstat(d) = 'APPROVED');
  chk('Purchase approval inbox does not list Inventory approvals',
      num('select count(*) from AFD_APPROVAL_INBOX_V where doc_type = ''OPENING_STOCK''') = 0);
  as_user('TI_ADM'); AFD_INV_DOC.post(d, 'TI-KEY-OS1');
  chk('opening stock posted', dstat(d) = 'POSTED');
  chk('on-hand 100 after opening', onhand(i_a, wh1) = 100, onhand(i_a, wh1));
  chk('stock value 1,000 after opening', wval(i_a, wh1) = 1000, wval(i_a, wh1));
  chk('one ledger movement with source document, user and time',
      num('select count(*) from AFD_INV_LEDGER where doc_id = ' || d || ' and posted_by = ''TI_ADM'' and posted_at is not null and doc_no is not null') = 1);
  begin savepoint t; AFD_INV_DOC.post(d); chk('posted document cannot be posted twice', false);
  exception when others then rollback to t; chk('posted document cannot be posted twice', sqlcode = -20000, sqlerrm); end;
  begin savepoint t; AFD_CORE.claim_request('TI-KEY-OS1', 'INV_POST'); chk('duplicate request key rejected', false);
  exception when others then rollback to t; chk('duplicate request key rejected', sqlcode = -20101, sqlerrm); end;
  chk('Finance value-change event created (not posted to any ledger)',
      num('select count(*) from AFD_INTEGRATION_EVENTS where target_module = ''FINANCE'' and event_type = ''INVENTORY_VALUE_CHANGE'' and source_doc_id = ' || d
          || ' and status = ''PENDING''') = 1);

  -- self-approval is blocked by default
  as_user('TI_SELF');
  d2 := AFD_INV_DOC.create_doc(co, 'STOCK_ADJUSTMENT', wh1, p_reason_code => 'FOUND');
  ln := AFD_INV_DOC.add_line(d2, i_a, 1, u_ea, p_to_location_id => l1);
  AFD_INV_DOC.submit(d2);
  begin savepoint t; AFD_INV_DOC.approval_decide(task('STOCK_ADJUSTMENT', d2), 'APPROVE', 'self'); chk('self-approval blocked', false);
  exception when others then rollback to t; chk('self-approval blocked', sqlcode = -20100, sqlerrm); end;
  AFD_INV_DOC.cancel(d2, 'Test only');
  chk('submitted document cancelled and its approval withdrawn', dstat(d2) = 'CANCELLED'
      and num('select count(*) from AFD_APPROVAL_TASKS where doc_type = ''STOCK_ADJUSTMENT'' and doc_id = ' || d2 || ' and status = ''PENDING''') = 0);

  ---------------------------------------------------------------- engine integrity
  section('Ledger and balance integrity');
  as_user('TI_ADM');
  begin savepoint t; update AFD_INV_BALANCES set qty_on_hand = 999 where item_id = i_a; chk('balances cannot be updated directly', false);
  exception when others then rollback to t; chk('balances cannot be updated directly', sqlcode = -20100, sqlerrm); end;
  begin savepoint t; update AFD_INV_LEDGER set qty_base = 1 where item_id = i_a; chk('ledger cannot be updated', false);
  exception when others then rollback to t; chk('ledger cannot be updated', sqlcode = -20100, sqlerrm); end;
  begin savepoint t; delete from AFD_INV_LEDGER where item_id = i_a; chk('ledger cannot be deleted', false);
  exception when others then rollback to t; chk('ledger cannot be deleted', sqlcode = -20100, sqlerrm); end;
  begin savepoint t; update AFD_INV_ITEM_WH set stock_value = 1 where item_id = i_a; chk('valuation cannot be changed directly', false);
  exception when others then rollback to t; chk('valuation cannot be changed directly', sqlcode = -20100, sqlerrm); end;
  begin savepoint t; update AFD_INV_DOCS set doc_status = 'POSTED' where doc_id = d2; chk('document status cannot be set directly', false);
  exception when others then rollback to t; chk('document status cannot be set directly', sqlcode in (-20100, -20120), sqlerrm); end;
  begin savepoint t;
    execute immediate 'declare l number; begin l := AFD_INV_STOCK.free_qty_x; end;';
    chk('stock engine package cannot be called directly', false);
  exception when others then rollback to t; chk('stock engine package cannot be called directly', sqlcode = -6550, sqlerrm); end;
  begin savepoint t;
    execute immediate 'begin AFD_INV_DOC.post_system(:1); end;' using d;
    chk('system posting entry point cannot be called directly', false);
  exception when others then rollback to t; chk('system posting entry point cannot be called directly', sqlcode in (-6550, -6552, -6553, -904), sqlerrm); end;
  begin savepoint t; update AFD_INV_SETTINGS set costing_method = 'FIFO' where company_id = co;
    chk('costing method fixed after the first movement', false);
  exception when others then rollback to t; chk('costing method fixed after the first movement', sqlcode in (-20000, -20100, -20120), sqlerrm); end;
  begin savepoint t; update AFD_ITEMS set lot_controlled = 'Y' where item_id = i_a; chk('item tracking fixed after movements', false);
  exception when others then rollback to t; chk('item tracking fixed after movements', sqlcode in (-20000, -20100, -20120), sqlerrm); end;
  chk('ledger, balances, positions and cost layers reconcile', recon_ok(co), recon_info(co));

  ---------------------------------------------------------------- receipts, issues, moving average
  section('Receipts, issues and moving-average cost');
  as_user('TI_OP');
  d := AFD_INV_DOC.create_doc(co, 'MATERIAL_RECEIPT', wh1);
  ln := AFD_INV_DOC.add_line(d, i_a, 50, u_ea, p_to_location_id => l1, p_unit_cost => 13);
  flow(d);
  chk('receipt posted without approval (policy)', dstat(d) = 'POSTED');
  chk('moving average cost (1000 + 650) / 150 = 11', AFD_INV.unit_cost(i_a, wh1) = 11, AFD_INV.unit_cost(i_a, wh1));
  d := AFD_INV_DOC.create_doc(co, 'MATERIAL_RECEIPT', wh1);
  ln := AFD_INV_DOC.add_line(d, i_a, 2, u_box, p_to_location_id => l2, p_unit_cost => 132);   -- 2 boxes x 12 = 24 EA at 11/EA
  flow(d);
  chk('unit conversion: 2 BOX received as 24 EA', onhand(i_a, wh1) = 174, onhand(i_a, wh1));
  chk('cost per base unit kept at 11', AFD_INV.unit_cost(i_a, wh1) = 11, AFD_INV.unit_cost(i_a, wh1));
  as_user('TI_REQ');
  d := AFD_INV_DOC.create_doc(co, 'MATERIAL_ISSUE', wh1, p_purpose => 'CONSUMPTION');
  ln := AFD_INV_DOC.add_line(d, i_a, 30, u_ea);
  AFD_INV_DOC.submit(d);
  begin savepoint t; AFD_INV_DOC.post(d); chk('requester cannot post an issue', false);
  exception when others then rollback to t; chk('requester cannot post an issue', sqlcode = -20100, sqlerrm); end;
  as_user('TI_OP'); AFD_INV_DOC.post(d);
  chk('issue posted at average cost (30 x 11 = 330)', num('select -sum(value_base) from AFD_INV_LEDGER where doc_id = ' || d) = 330,
      num('select -sum(value_base) from AFD_INV_LEDGER where doc_id = ' || d));
  chk('on-hand 144 after issue', onhand(i_a, wh1) = 144, onhand(i_a, wh1));
  d := AFD_INV_DOC.create_doc(co, 'MATERIAL_ISSUE', wh1, p_purpose => 'CONSUMPTION');
  ln := AFD_INV_DOC.add_line(d, i_a, 1000, u_ea);
  AFD_INV_DOC.submit(d);
  begin savepoint t; AFD_INV_DOC.post(d); chk('negative stock prevented', false);
  exception when others then rollback to t; chk('negative stock prevented', sqlcode = -20000 and onhand(i_a, wh1) = 144, sqlerrm); end;
  AFD_INV_DOC.cancel(d, 'Too much');
  -- atomic multi-line posting: second line fails, first line must not remain
  d := AFD_INV_DOC.create_doc(co, 'MATERIAL_ISSUE', wh1, p_purpose => 'CONSUMPTION');
  ln := AFD_INV_DOC.add_line(d, i_a, 10, u_ea);
  ln := AFD_INV_DOC.add_line(d, i_a, 500, u_ea);
  AFD_INV_DOC.submit(d);
  select count(*) into n from AFD_INV_LEDGER where item_id = i_a;
  begin savepoint t; AFD_INV_DOC.post(d); chk('failed posting leaves nothing behind', false);
  exception when others then rollback to t;
    chk('failed posting leaves nothing behind', num('select count(*) from AFD_INV_LEDGER where item_id = ' || i_a) = n
        and onhand(i_a, wh1) = 144 and dstat(d) = 'APPROVED', sqlerrm); end;
  AFD_INV_DOC.reopen(d);
  delete from AFD_INV_DOC_LINES where doc_id = d and quantity = 500;
  AFD_INV_DOC.submit(d); AFD_INV_DOC.post(d);
  chk('corrected document posts', dstat(d) = 'POSTED' and onhand(i_a, wh1) = 134, onhand(i_a, wh1));
  chk('stock still reconciles', recon_ok(co), recon_info(co));

  ---------------------------------------------------------------- returns, moves, status changes
  section('Returns, internal moves, damage, write-off and adjustments');
  as_user('TI_REQ');
  d := AFD_INV_DOC.create_doc(co, 'MATERIAL_RETURN', wh1, p_purpose => 'CONSUMPTION');
  ln := AFD_INV_DOC.add_line(d, i_a, 4, u_ea, p_to_location_id => l1);
  AFD_INV_DOC.submit(d); as_user('TI_OP'); AFD_INV_DOC.post(d);
  chk('material return adds stock at current cost', onhand(i_a, wh1) = 138 and AFD_INV.unit_cost(i_a, wh1) = 11, onhand(i_a, wh1));
  d := AFD_INV_DOC.create_doc(co, 'INTERNAL_MOVE', wh1, p_purpose => 'PUTAWAY');
  ln := AFD_INV_DOC.add_line(d, i_a, 20, u_ea, p_from_location_id => l1, p_to_location_id => l3);
  flow(d);
  chk('internal move changes location, not value',
      num('select sum(qty_on_hand) from AFD_INV_BALANCES where item_id = ' || i_a || ' and location_id = ' || l3) = 20 and wval(i_a, wh1) = 138 * 11);
  d := AFD_INV_DOC.create_doc(co, 'DAMAGE_MOVEMENT', wh1);
  ln := AFD_INV_DOC.add_line(d, i_a, 3, u_ea, p_from_location_id => l3, p_reason => 'Dropped');
  flow(d);
  chk('damaged stock moved to damaged status', avail(i_a, wh1, 'DAMAGED') = 3 and onhand(i_a, wh1) = 138, avail(i_a, wh1, 'DAMAGED'));
  d := AFD_INV_DOC.create_doc(co, 'STOCK_WRITE_OFF', wh1, p_reason_code => 'DAMAGED');
  ln := AFD_INV_DOC.add_line(d, i_a, 3, u_ea, p_from_status => 'DAMAGED', p_reason => 'Scrap');
  AFD_INV_DOC.submit(d);
  chk('write-off needs approval', dstat(d) = 'SUBMITTED');
  approve_doc(d); as_user('TI_OP'); AFD_INV_DOC.post(d);
  chk('write-off removes damaged stock and value', avail(i_a, wh1, 'DAMAGED') = 0 and onhand(i_a, wh1) = 135 and wval(i_a, wh1) = 135 * 11,
      onhand(i_a, wh1) || '/' || wval(i_a, wh1));
  d := AFD_INV_DOC.create_doc(co, 'STOCK_ADJUSTMENT', wh1, p_reason_code => 'CORRECTION');
  ln := AFD_INV_DOC.add_line(d, i_a, -5, u_ea, p_from_location_id => l2);
  ln := AFD_INV_DOC.add_line(d, i_a, 2, u_ea, p_to_location_id => l2);
  flow(d);
  chk('adjustment in and out posted after approval', dstat(d) = 'POSTED' and onhand(i_a, wh1) = 132, onhand(i_a, wh1));
  as_user('TI_ADM');
  d := AFD_INV_DOC.create_doc(co, 'COST_ADJUSTMENT', wh1, p_reason_code => 'REVALUE');
  ln := AFD_INV_DOC.add_line(d, i_a, 1, u_ea, p_line_value => 132);
  flow(d, 'TI_ADM');
  chk('cost adjustment revalues stock (+132 -> cost 12)', AFD_INV.unit_cost(i_a, wh1) = 12 and onhand(i_a, wh1) = 132, AFD_INV.unit_cost(i_a, wh1));
  chk('stock still reconciles after revaluation', recon_ok(co), recon_info(co));

  ---------------------------------------------------------------- reversal
  section('Reversal');
  as_user('TI_OP');
  d := AFD_INV_DOC.create_doc(co, 'MATERIAL_ISSUE', wh1, p_purpose => 'MAINTENANCE');
  ln := AFD_INV_DOC.add_line(d, i_a, 12, u_ea);
  flow(d);
  chk('issue at the revalued cost (12 x 12 = 144)', num('select -sum(value_base) from AFD_INV_LEDGER where doc_id = ' || d) = 144);
  d2 := AFD_INV_DOC.reverse(d, 'Issued by mistake');
  chk('reversal document created as draft', dstat(d2) = 'DRAFT');
  begin savepoint t; x := AFD_INV_DOC.reverse(d, 'again'); chk('second reversal refused', false);
  exception when others then rollback to t; chk('second reversal refused', sqlcode = -20101, sqlerrm); end;
  flow(d2);
  chk('reversal restores quantity and value exactly', onhand(i_a, wh1) = 132 and wval(i_a, wh1) = 132 * 12, onhand(i_a, wh1) || '/' || wval(i_a, wh1));
  chk('original shows its reversal', str('select reversed_by_no from AFD_INV_DOCS_V where doc_id = ' || d) is not null);
  begin savepoint t; x := AFD_INV_DOC.reverse(d2, 'reverse reversal'); chk('a reversal cannot be reversed', false);
  exception when others then rollback to t; chk('a reversal cannot be reversed', sqlcode = -20000, sqlerrm); end;

  ---------------------------------------------------------------- transfers
  section('Transfers with in-transit stock');
  d := AFD_INV_DOC.create_doc(co, 'STOCK_TRANSFER', wh1, wh2);
  ln := AFD_INV_DOC.add_line(d, i_a, 20, u_ea, p_from_location_id => l1);
  flow(d);
  chk('transfer dispatched', dstat(d) = 'DISPATCHED');
  chk('source reduced and destination shows in transit', onhand(i_a, wh1) = 112 and avail(i_a, wh2, 'IN_TRANSIT') = 20
      and avail(i_a, wh2) = 0, onhand(i_a, wh1) || '/' || avail(i_a, wh2, 'IN_TRANSIT'));
  chk('in-transit value carried at source cost', wval(i_a, wh2) = 240, wval(i_a, wh2));
  AFD_INV_DOC.receive_transfer(d, ln, 5, l21);
  chk('partial transfer receipt', dstat(d) = 'PARTIALLY_RECEIVED' and avail(i_a, wh2) = 5 and avail(i_a, wh2, 'IN_TRANSIT') = 15);
  begin savepoint t; AFD_INV_DOC.receive_transfer(d, ln, 16, l21); chk('cannot receive more than in transit', false);
  exception when others then rollback to t; chk('cannot receive more than in transit', sqlcode = -20000, sqlerrm); end;
  AFD_INV_DOC.receive_transfer(d, null, null, l21);
  chk('transfer fully received', dstat(d) = 'RECEIVED' and avail(i_a, wh2) = 20 and avail(i_a, wh2, 'IN_TRANSIT') = 0 and wval(i_a, wh2) = 240);
  chk('transfer performance view records dispatch and receipt',
      num('select count(*) from AFD_INV_TRANSFERS_V where doc_id = ' || d || ' and qty_sent = 20 and qty_received = 20') = 1);
  chk('stock reconciles across warehouses', recon_ok(co), recon_info(co));

  ---------------------------------------------------------------- batches and expiry
  section('Batches, FEFO and expiry');
  d := AFD_INV_DOC.create_doc(co, 'MATERIAL_RECEIPT', wh1);
  begin savepoint t; ln := AFD_INV_DOC.add_line(d, i_b, 5, u_ea, p_to_location_id => l1, p_unit_cost => 2);
    chk('batch-tracked item needs a batch', AFD_INV_DOC.check_doc(d) like '%batch%', AFD_INV_DOC.check_doc(d)); rollback to t;
  exception when others then rollback to t; chk('batch-tracked item needs a batch', sqlcode = -20000, sqlerrm); end;
  ln := AFD_INV_DOC.add_line(d, i_b, 10, u_ea, p_to_location_id => l1, p_unit_cost => 2, p_batch_no => 'TB-LATE', p_expiry_date => trunc(sysdate) + 200);
  ln := AFD_INV_DOC.add_line(d, i_b, 10, u_ea, p_to_location_id => l2, p_unit_cost => 2, p_batch_no => 'TB-SOON', p_expiry_date => trunc(sysdate) + 10);
  flow(d);
  chk('two batches received', num('select count(*) from AFD_INV_BATCHES where item_id = ' || i_b) = 2);
  chk('near-expiry batch listed', num('select count(*) from AFD_INV_NEAR_EXPIRY_V where item_id = ' || i_b || ' and batch_no = ''TB-SOON''') = 1);
  d := AFD_INV_DOC.create_doc(co, 'MATERIAL_ISSUE', wh1, p_purpose => 'PRODUCTION');
  ln := AFD_INV_DOC.add_line(d, i_b, 4, u_ea);
  flow(d);
  chk('FEFO picks the batch expiring first',
      num('select count(*) from AFD_INV_LEDGER g join AFD_INV_BATCHES b on b.batch_id = g.batch_id where g.doc_id = ' || d
          || ' and b.batch_no = ''TB-SOON''') = 1
      and num('select count(*) from AFD_INV_LEDGER where doc_id = ' || d) = 1);
  select batch_id into x from AFD_INV_BATCHES where item_id = i_b and batch_no = 'TB-SOON';
  as_user('TI_OP');
  begin savepoint t; AFD_INV.batch_status(x, 'QUARANTINE', 'Suspect'); chk('batch quarantine needs INSPECTOR', false);
  exception when others then rollback to t; chk('batch quarantine needs INSPECTOR', sqlcode = -20100, sqlerrm); end;
  as_user('TI_INS'); AFD_INV.batch_status(x, 'QUARANTINE', 'Supplier alert');
  as_user('TI_OP');
  d := AFD_INV_DOC.create_doc(co, 'MATERIAL_ISSUE', wh1, p_purpose => 'PRODUCTION');
  ln := AFD_INV_DOC.add_line(d, i_b, 1, u_ea, p_batch_no => 'TB-SOON');
  AFD_INV_DOC.submit(d);
  begin savepoint t; AFD_INV_DOC.post(d); chk('quarantined batch cannot be issued', false);
  exception when others then rollback to t; chk('quarantined batch cannot be issued', sqlcode = -20000, sqlerrm); end;
  AFD_INV_DOC.cancel(d, 'Batch on hold');
  d := AFD_INV_DOC.create_doc(co, 'MATERIAL_ISSUE', wh1, p_purpose => 'PRODUCTION');
  ln := AFD_INV_DOC.add_line(d, i_b, 2, u_ea);
  flow(d);
  chk('automatic picking skips the quarantined batch',
      num('select count(*) from AFD_INV_LEDGER g join AFD_INV_BATCHES b on b.batch_id = g.batch_id where g.doc_id = ' || d
          || ' and b.batch_no = ''TB-LATE''') = 1);
  as_user('TI_INS'); AFD_INV.batch_status(x, 'RECALLED', 'Recall notice');
  chk('recalled batch traced to its receipt and movements', num('select count(*) from AFD_INV_LEDGER_V where batch_id = ' || x) >= 2
      and str('select source_doc_no from AFD_INV_BATCHES_V where batch_id = ' || x) is not null);
  as_user('TI_OP');
  d := AFD_INV_DOC.create_doc(co, 'STOCK_RECLASSIFICATION', wh1);
  ln := AFD_INV_DOC.add_line(d, i_b, 3, u_ea, p_batch_no => 'TB-LATE', p_to_batch_no => 'TB-LATE-B', p_reason => 'Split batch');
  flow(d);
  chk('batch split by reclassification', num('select sum(qty_on_hand) from AFD_INV_BALANCES b join AFD_INV_BATCHES t on t.batch_id = b.batch_id where t.batch_no = ''TB-LATE-B''') = 3);
  chk('batch stock reconciles', recon_ok(co), recon_info(co));

  ---------------------------------------------------------------- serials
  section('Serial numbers');
  d := AFD_INV_DOC.create_doc(co, 'MATERIAL_RECEIPT', wh1);
  ln := AFD_INV_DOC.add_line(d, i_s, 3, u_ea, p_to_location_id => l1, p_unit_cost => 500, p_serials => 'TSN-1, TSN-2');
  x := AFD_INV_DOC.add_line(d, i_s, 1, u_ea, p_to_location_id => l1, p_unit_cost => 500, p_serials => 'TSN-9');
  chk('serial count must match the quantity', AFD_INV_DOC.check_doc(d) like '%serial number(s) needed%', AFD_INV_DOC.check_doc(d));
  update AFD_INV_DOC_LINES set serial_numbers = 'TSN-1' || chr(10) || 'TSN-2' || chr(10) || 'TSN-3' where line_id = ln;
  flow(d);
  chk('serials registered in stock', num('select count(*) from AFD_INV_SERIALS where item_id = ' || i_s || ' and serial_status = ''IN_STOCK''') = 4);
  d := AFD_INV_DOC.create_doc(co, 'MATERIAL_RECEIPT', wh1);
  ln := AFD_INV_DOC.add_line(d, i_s, 1, u_ea, p_to_location_id => l1, p_unit_cost => 500, p_serials => 'TSN-2');
  AFD_INV_DOC.submit(d);
  begin savepoint t; AFD_INV_DOC.post(d); chk('a serial in stock cannot be received again', false);
  exception when others then rollback to t; chk('a serial in stock cannot be received again', sqlcode in (-20000, -20101), sqlerrm); end;
  AFD_INV_DOC.cancel(d, 'Duplicate');
  d := AFD_INV_DOC.create_doc(co, 'MATERIAL_ISSUE', wh1, p_purpose => 'PROJECT');
  ln := AFD_INV_DOC.add_line(d, i_s, 1, u_ea, p_serials => 'TSN-2');
  flow(d);
  chk('issued serial marked issued', str('select serial_status from AFD_INV_SERIALS where serial_no = ''TSN-2'' and item_id = ' || i_s) = 'ISSUED');
  d := AFD_INV_DOC.create_doc(co, 'MATERIAL_ISSUE', wh1, p_purpose => 'PROJECT');
  ln := AFD_INV_DOC.add_line(d, i_s, 1, u_ea, p_serials => 'TSN-2');
  AFD_INV_DOC.submit(d);
  begin savepoint t; AFD_INV_DOC.post(d); chk('an issued serial cannot be issued again', false);
  exception when others then rollback to t; chk('an issued serial cannot be issued again', sqlcode in (-20000, -20101), sqlerrm); end;
  AFD_INV_DOC.cancel(d, 'Already issued');
  d := AFD_INV_DOC.create_doc(co, 'STOCK_TRANSFER', wh1, wh2);
  ln := AFD_INV_DOC.add_line(d, i_s, 1, u_ea, p_serials => 'TSN-1');
  flow(d);
  chk('serial in transit to the destination', str('select serial_status || ''/'' || warehouse_id from AFD_INV_SERIALS where serial_no = ''TSN-1'' and item_id = ' || i_s)
      = 'IN_TRANSIT/' || wh2);
  AFD_INV_DOC.receive_transfer(d, null, null, l21);
  chk('serial received at the destination, never in two places',
      str('select serial_status || ''/'' || location_id from AFD_INV_SERIALS where serial_no = ''TSN-1'' and item_id = ' || i_s) = 'IN_STOCK/' || l21);
  chk('serial history lists every movement', num('select count(*) from AFD_INV_SERIAL_HISTORY_V where serial_no = ''TSN-1'' and item_id = ' || i_s) >= 4);
  chk('serial quantities match serial records',
      onhand(i_s, wh1) + onhand(i_s, wh2) = num('select count(*) from AFD_INV_SERIALS where item_id = ' || i_s || ' and serial_status = ''IN_STOCK'''));

  ---------------------------------------------------------------- FIFO
  section('FIFO costing');
  as_user('TI_ADM');
  d := AFD_INV_DOC.create_doc(co3, 'MATERIAL_RECEIPT', wh3);
  ln := AFD_INV_DOC.add_line(d, i_f, 10, u_ea, p_to_location_id => l31, p_unit_cost => 5);
  flow(d);
  d := AFD_INV_DOC.create_doc(co3, 'MATERIAL_RECEIPT', wh3);
  ln := AFD_INV_DOC.add_line(d, i_f, 10, u_ea, p_to_location_id => l31, p_unit_cost => 7);
  flow(d);
  d := AFD_INV_DOC.create_doc(co3, 'MATERIAL_ISSUE', wh3, p_purpose => 'CONSUMPTION');
  ln := AFD_INV_DOC.add_line(d, i_f, 15, u_ea);
  flow(d);
  chk('FIFO issue consumes the oldest layer first (10 x 5 + 5 x 7 = 85)',
      num('select -sum(value_base) from AFD_INV_LEDGER where doc_id = ' || d) = 85, num('select -sum(value_base) from AFD_INV_LEDGER where doc_id = ' || d));
  chk('remaining FIFO value 5 x 7 = 35', wval(i_f, wh3) = 35, wval(i_f, wh3));
  chk('FIFO layers consumed in order', num('select count(*) from AFD_INV_COST_LAYERS where item_id = ' || i_f || ' and qty_remaining = 0') = 1);
  d2 := AFD_INV_DOC.reverse(d, 'Test reversal');
  flow(d2);
  chk('FIFO reversal restores the consumed layers', wval(i_f, wh3) = 120 and onhand(i_f, wh3) = 20, wval(i_f, wh3));
  chk('FIFO company reconciles', recon_ok(co3), recon_info(co3));

  ---------------------------------------------------------------- reservations
  section('Reservations, allocation, picking and dispatch');
  as_user('TI_REQ');
  n := AFD_INV.free_qty(i_a, wh1);
  r1 := AFD_INV.reserve(i_a, wh1, 10, p_source_ref => 'Future sales order', p_request_key => 'TI-RES-1');
  chk('reservation reduces free quantity', AFD_INV.free_qty(i_a, wh1) = n - 10, AFD_INV.free_qty(i_a, wh1));
  chk('reservation request is idempotent', AFD_INV.reserve(i_a, wh1, 10, p_source_ref => 'Future sales order', p_request_key => 'TI-RES-1') = r1);
  begin savepoint t; x := AFD_INV.reserve(i_a, wh1, 100000); chk('cannot reserve more than free stock', false);
  exception when others then rollback to t; chk('cannot reserve more than free stock', sqlcode = -20000, sqlerrm); end;
  as_user('TI_OP');
  d := AFD_INV_DOC.create_doc(co, 'MATERIAL_ISSUE', wh1, p_purpose => 'CONSUMPTION');
  ln := AFD_INV_DOC.add_line(d, i_a, AFD_INV.free_qty(i_a, wh1) + 1, u_ea);
  AFD_INV_DOC.submit(d);
  begin savepoint t; AFD_INV_DOC.post(d); chk('reserved stock protected from other issues', false);
  exception when others then rollback to t; chk('reserved stock protected from other issues', sqlcode = -20000, sqlerrm); end;
  AFD_INV_DOC.cancel(d, 'Reserved');
  AFD_INV.allocate(r1);
  chk('reservation allocated to bins', num('select allocated_qty from AFD_INV_RESERVATIONS where reservation_id = ' || r1) = 10);
  d := AFD_INV_DOC.pick_reservation(r1);
  chk('picked to the dispatch area', num('select sum(b.qty_on_hand) from AFD_INV_BALANCES b join AFD_STORAGE_LOCATIONS l on l.location_id = b.location_id'
      || ' where b.item_id = ' || i_a || ' and b.warehouse_id = ' || wh1 || ' and l.location_role = ''DISPATCH''') = 10);
  d := AFD_INV_DOC.issue_reservation(r1, 6, 'Partial dispatch', 'TI-ISS-R1');
  chk('partial issue against reservation', num('select consumed_qty from AFD_INV_RESERVATIONS where reservation_id = ' || r1) = 6
      and str('select res_status from AFD_INV_RESERVATIONS where reservation_id = ' || r1) = 'ACTIVE');
  chk('repeated reservation issue with the same request key returns the same document, no second posting',
      AFD_INV_DOC.issue_reservation(r1, 6, 'dup', 'TI-ISS-R1') = d
      and num('select consumed_qty from AFD_INV_RESERVATIONS where reservation_id = ' || r1) = 6);
  AFD_INV.release(r1, null, 'Customer reduced quantity');
  chk('remaining reservation released', str('select res_status from AFD_INV_RESERVATIONS where reservation_id = ' || r1) in ('RELEASED','CONSUMED')
      and num('select nvl(sum(reserved_qty), 0) from AFD_INV_ITEM_WH where item_id = ' || i_a || ' and warehouse_id = ' || wh1) = 0);
  chk('stock reconciles after reservations', recon_ok(co), recon_info(co));

  ---------------------------------------------------------------- counting
  section('Stock counting and variance');
  as_user('TI_OP');
  c1 := AFD_INV_CNT.start_count(co, wh1, 'LOCATION', p_location_id => l2, p_mode => 'FREEZE', p_blind => 'Y');
  chk('count snapshot taken', num('select count(*) from AFD_INV_COUNT_LINES where count_id = ' || c1) > 0);
  chk('blind count hides book quantity', num('select count(*) from AFD_INV_COUNT_LINES_V where count_id = ' || c1 || ' and snapshot_qty is not null') = 0);
  d := AFD_INV_DOC.create_doc(co, 'MATERIAL_ISSUE', wh1, p_purpose => 'CONSUMPTION');
  ln := AFD_INV_DOC.add_line(d, i_a, 1, u_ea, p_from_location_id => l2);
  AFD_INV_DOC.submit(d);
  begin savepoint t; AFD_INV_DOC.post(d); chk('frozen location blocks movements during the count', false);
  exception when others then rollback to t; chk('frozen location blocks movements during the count', sqlcode = -20000, sqlerrm); end;
  AFD_INV_DOC.cancel(d, 'Count in progress');
  for l in (select count_line_id, snapshot_qty, item_id from AFD_INV_COUNT_LINES where count_id = c1) loop
    AFD_INV_CNT.enter_count(l.count_line_id, case when l.item_id = i_a then l.snapshot_qty - 2 else l.snapshot_qty end);
  end loop;
  AFD_INV_CNT.submit(c1);
  chk('variance calculated', num('select variance_lines from AFD_INV_COUNTS_V where count_id = ' || c1) = 1);
  d := AFD_INV_CNT.post_count(c1);
  chk('variance adjustment awaits approval', dstat(d) = 'SUBMITTED');
  begin savepoint t; x := AFD_INV_CNT.post_count(c1); chk('variance cannot be posted twice', false);
  exception when others then rollback to t; chk('variance cannot be posted twice', sqlcode in (-20000, -20101), sqlerrm); end;
  n := onhand(i_a, wh1);
  approve_doc(d); as_user('TI_OP'); AFD_INV_DOC.post(d);
  chk('variance posted and count closed', dstat(d) = 'POSTED' and onhand(i_a, wh1) = n - 2
      and str('select count_status from AFD_INV_COUNTS where count_id = ' || c1) = 'POSTED', onhand(i_a, wh1));
  chk('stock reconciles after the count', recon_ok(co), recon_info(co));

  ---------------------------------------------------------------- replenishment
  section('Replenishment');
  as_user('TI_ADM');
  update AFD_ITEMS set max_stock_qty = null, reorder_level = 40, reorder_qty = 10, safety_stock_qty = 5 where item_id = i_a;
  as_user('TI_OP');
  n := AFD_INV_RPL.calculate(co, wh2);
  chk('reorder recommendation for the branch store (below reorder level 40)',
      num('select count(*) from AFD_INV_REPLENISHMENT where item_id = ' || i_a || ' and warehouse_id = ' || wh2 || ' and rec_status = ''NEW''') = 1, n);
  select rec_id into rec from AFD_INV_REPLENISHMENT where item_id = i_a and warehouse_id = wh2 and rec_status = 'NEW';
  chk('recommendation proposes a transfer from the stocked warehouse',
      str('select rec_type || ''/'' || source_warehouse_id from AFD_INV_REPLENISHMENT where rec_id = ' || rec) = 'TRANSFER/' || wh1);
  begin savepoint t; AFD_INV_RPL.decide(rec, 'APPROVE'); chk('operator cannot approve a recommendation', false);
  exception when others then rollback to t; chk('operator cannot approve a recommendation', sqlcode = -20100, sqlerrm); end;
  as_user('TI_APP'); AFD_INV_RPL.decide(rec, 'APPROVE', 'ok');
  as_user('TI_OP'); d := AFD_INV_RPL.to_transfer(rec);
  chk('approved recommendation became a draft transfer', dstat(d) = 'DRAFT'
      and str('select rec_status from AFD_INV_REPLENISHMENT where rec_id = ' || rec) = 'CONVERTED');
  AFD_INV_DOC.cancel(d, 'Test');
  begin savepoint t; update AFD_INV_SETTINGS set restrict_warehouse_access = 'Y' where company_id = co;
    chk('operator cannot change inventory settings', false);
  exception when others then rollback to t; chk('operator cannot change inventory settings', sqlcode = -20100, sqlerrm); end;
  as_user('TI_ADM'); update AFD_ITEMS set reorder_level = 500, reorder_qty = 100 where item_id = i_a;
  as_user('TI_OP'); n := AFD_INV_RPL.calculate(co, wh1);
  select max(rec_id) into rec from AFD_INV_REPLENISHMENT where item_id = i_a and warehouse_id = wh1 and rec_status = 'NEW' and rec_type = 'PURCHASE';
  chk('purchase recommendation when no warehouse can supply', rec is not null);
  as_user('TI_APP'); AFD_INV_RPL.decide(rec, 'APPROVE', 'ok');
  select count(*) into m from AFD_PUR_ORDERS where company_id = co;
  as_user('TI_OP'); req := AFD_INV_RPL.to_requisition(co, to_char(rec));
  chk('recommendation became a draft Purchase requisition', str('select doc_status from AFD_PUR_REQUISITIONS where req_id = ' || req) = 'DRAFT'
      and num('select count(*) from AFD_PUR_REQ_LINES where req_id = ' || req || ' and item_id = ' || i_a) = 1);
  chk('no purchase order is created automatically', num('select count(*) from AFD_PUR_ORDERS where company_id = ' || co) = m);
  as_user('TI_ADM'); update AFD_ITEMS set reorder_level = 50 where item_id = i_a;

  ---------------------------------------------------------------- Purchase integration
  section('Purchase to Inventory integration');
  as_user('TI_SUP');
  insert into AFD_PUR_SUPPLIERS (company_id, legal_name, supplier_type, country_code, tax_registration_no, currency_code)
  values (co, 'Inventory Test Supplier', 'GOODS', 'AE', 'TI-TRN-1', 'AED') returning supplier_id into s1;
  AFD_PUR.supplier_start_onboarding(s1);
  for k in (select check_id from AFD_PUR_ONBOARDING_CHECKS where supplier_id = s1 and is_mandatory = 'Y') loop
    AFD_PUR.supplier_verify_check(k.check_id, 'VERIFIED', 'T-REF', null, 'ok');
  end loop;
  AFD_PUR.supplier_approve(s1);
  as_user('TI_BUY');
  insert into AFD_PUR_ORDERS (company_id, branch_id, supplier_id, currency_code, ship_to_warehouse_id) values (co, br, s1, 'AED', wh1) returning po_id into po;
  insert into AFD_PUR_ORDER_LINES (po_id, company_id, line_no, item_id, description, unit_id, quantity, unit_price, warehouse_id)
  values (po, co, 10, i_p, 'Purchased', u_ea, 100, 8, wh1) returning po_line_id into pol;
  insert into AFD_PUR_ORDER_LINES (po_id, company_id, line_no, item_id, description, unit_id, quantity, unit_price, warehouse_id, inspection_required)
  values (po, co, 20, i_q, 'Inspected', u_ea, 20, 50, wh1, 'Y') returning po_line_id into pol2;
  insert into AFD_PUR_ORDER_LINES (po_id, company_id, line_no, item_id, description, unit_id, quantity, unit_price, warehouse_id)
  values (po, co, 30, i_svc, 'Installation', u_ea, 1, 300, wh1);
  AFD_PUR.po_recalc(po); AFD_PUR.po_submit(po);
  as_user('TI_PAPP'); AFD_PUR.approval_decide(task('PURCHASE_ORDER', po), 'APPROVE', 'ok');
  as_user('TI_BUY'); AFD_PUR.po_issue(po);
  as_user('TI_OP');
  chk('issued PO shows as expected stock', num('select nvl(sum(expected_qty), 0) from AFD_INV_EXPECTED_V where item_id = ' || i_p) = 100);
  as_user('TI_RCV');
  grn := AFD_PUR_RCV.receipt_from_po(po, trunc(sysdate), 'TI-DN-1', 'N');
  update AFD_PUR_RECEIPT_LINES set received_qty = case po_line_id when pol then 60 when pol2 then 20 else 1 end where receipt_id = grn;
  AFD_PUR_RCV.receipt_post(grn);
  select receipt_line_id into rl from AFD_PUR_RECEIPT_LINES where receipt_id = grn and po_line_id = pol;
  select receipt_line_id into rl2 from AFD_PUR_RECEIPT_LINES where receipt_id = grn and po_line_id = pol2;
  chk('goods receipt posted stock automatically', onhand(i_p, wh1) = 60 and wval(i_p, wh1) = 480, onhand(i_p, wh1) || '/' || wval(i_p, wh1));
  chk('inspected goods held in quarantine', avail(i_q, wh1, 'QUARANTINE') = 20 and avail(i_q, wh1) = 0);
  chk('service line creates no stock', num('select count(*) from AFD_INV_LEDGER where item_id = ' || i_svc) = 0);
  chk('one inventory receipt linked to the Purchase receipt',
      num('select count(*) from AFD_INV_DOCS where source_module = ''PURCHASE'' and source_doc_id = ' || grn || ' and doc_type = ''INV_GOODS_RECEIPT''') = 1);
  chk('integration event acknowledged', str('select status from AFD_INTEGRATION_EVENTS where event_type = ''GOODS_RECEIVED'' and source_doc_id = ' || grn
      || ' and target_module = ''INVENTORY''') = 'ACKNOWLEDGED');
  select event_id into x from AFD_INTEGRATION_EVENTS where event_type = 'GOODS_RECEIVED' and source_doc_id = grn and target_module = 'INVENTORY';
  as_user('TI_OP');
  begin savepoint t; AFD_INV_PUR.retry_event(x); chk('a processed event cannot be processed again', false);
  exception when others then rollback to t; chk('a processed event cannot be processed again', sqlcode = -20000, sqlerrm); end;
  chk('no double posting from the receipt', onhand(i_p, wh1) = 60
      and num('select count(*) from AFD_INV_DOCS where source_module = ''PURCHASE'' and source_doc_id = ' || grn) = 1);
  as_user('TI_OP');
  begin savepoint t; x := AFD_INV_DOC.reverse(str('select doc_id from AFD_INV_DOCS where source_doc_id = ' || grn || ' and source_module = ''PURCHASE''')
                                                , 'try');
    chk('Purchase-created receipts are reversed in Purchase only', false);
  exception when others then rollback to t; chk('Purchase-created receipts are reversed in Purchase only', sqlcode = -20000, sqlerrm); end;
  as_user('TI_RCV'); AFD_PUR_RCV.inspect(rl2, 16, 4, 'Scratched', 'RETURN_TO_SUPPLIER');
  chk('quality decision releases accepted and rejects the rest', avail(i_q, wh1) = 16 and avail(i_q, wh1, 'REJECTED') = 4
      and avail(i_q, wh1, 'QUARANTINE') = 0, avail(i_q, wh1) || '/' || avail(i_q, wh1, 'REJECTED'));
  ret := AFD_PUR_RCV.return_from_receipt(grn, 'Quality rejection');
  AFD_PUR_RCV.return_line(ret, rl2, 4); AFD_PUR_RCV.return_post(ret);
  chk('supplier return takes the rejected stock out', avail(i_q, wh1, 'REJECTED') = 0 and onhand(i_q, wh1) = 16 and wval(i_q, wh1) = 800,
      onhand(i_q, wh1) || '/' || wval(i_q, wh1));
  insert into AFD_PUR_LANDED_COSTS (company_id, receipt_id, charge_type, currency_code, exchange_rate, amount, allocation_basis)
  values (co, grn, 'FREIGHT', 'AED', 1, 60, 'QUANTITY') returning landed_cost_id into lc;
  AFD_PUR_RCV.landed_cost_allocate(lc);
  n := num('select nvl(sum(allocated_base), 0) from AFD_PUR_LC_ALLOCATIONS where landed_cost_id = ' || lc || ' and receipt_line_id = ' || rl);
  chk('landed cost added to the stock value of the receipt', wval(i_p, wh1) = 480 + n, wval(i_p, wh1) || ' + ' || n);
  chk('landed cost Finance event raised', num('select count(*) from AFD_INTEGRATION_EVENTS where target_module = ''FINANCE'' and source_module = ''INVENTORY'''
      || ' and event_type in (''INVENTORY_VALUE_CHANGE'',''INVENTORY_COST_VARIANCE'') and company_id = ' || co) > 1);
  -- inventory failure blocks the Purchase action atomically: issue the purchased stock first, then try to return it
  as_user('TI_OP');
  d := AFD_INV_DOC.create_doc(co, 'MATERIAL_ISSUE', wh1, p_purpose => 'CONSUMPTION');
  ln := AFD_INV_DOC.add_line(d, i_p, 60, u_ea);
  flow(d);
  as_user('TI_RCV');
  ret := AFD_PUR_RCV.return_from_receipt(grn, 'Late return');
  AFD_PUR_RCV.return_line(ret, rl, 10);
  begin savepoint t; AFD_PUR_RCV.return_post(ret); chk('return of stock that was already issued is refused', false);
  exception when others then rollback to t;
    chk('return of stock that was already issued is refused', sqlcode = -20000
        and str('select doc_status from AFD_PUR_RETURNS where return_id = ' || ret) = 'DRAFT', sqlerrm); end;
  -- reversal of a receipt without later activity
  grn2 := AFD_PUR_RCV.receipt_from_po(po, trunc(sysdate), 'TI-DN-2', 'N');
  delete from AFD_PUR_RECEIPT_LINES where receipt_id = grn2 and po_line_id <> pol;
  update AFD_PUR_RECEIPT_LINES set received_qty = 10 where receipt_id = grn2;
  AFD_PUR_RCV.receipt_post(grn2);
  chk('second partial receipt added stock', onhand(i_p, wh1) = 10, onhand(i_p, wh1));
  AFD_PUR_RCV.receipt_cancel(grn2, 'Received against the wrong order');
  chk('cancelled Purchase receipt reversed in Inventory', onhand(i_p, wh1) = 0 and wval(i_p, wh1) = 0, onhand(i_p, wh1) || '/' || wval(i_p, wh1));
  -- historical and manual integration
  as_user('TI_ADM'); update AFD_INV_SETTINGS set purchase_integration = 'OFF' where company_id = co;
  as_user('TI_RCV');
  grn2 := AFD_PUR_RCV.receipt_from_po(po, trunc(sysdate), 'TI-DN-3', 'N');
  delete from AFD_PUR_RECEIPT_LINES where receipt_id = grn2 and po_line_id <> pol;
  update AFD_PUR_RECEIPT_LINES set received_qty = 5 where receipt_id = grn2;
  AFD_PUR_RCV.receipt_post(grn2);
  chk('with integration off the receipt is recorded as historical, no stock', onhand(i_p, wh1) = 0
      and str('select max(proc_status) from AFD_INV_EVENT_LOG where event_id in (select event_id from AFD_INTEGRATION_EVENTS where source_doc_id = '
              || grn2 || ' and event_type = ''GOODS_RECEIVED'')') = 'HISTORICAL');
  as_user('TI_ADM');
  chk('reconciliation preview lists the historical receipt', dbms_lob.instr(AFD_INV_PUR.reconcile_preview(co), '"receipt_id":' || grn2) > 0,
      dbms_lob.substr(AFD_INV_PUR.reconcile_preview(co), 300, 1));
  begin savepoint t; x := AFD_INV_PUR.reconcile_apply(co, grn2, null); chk('reconciliation needs a reason', false);
  exception when others then rollback to t; chk('reconciliation needs a reason', sqlcode = -20000, sqlerrm); end;
  d := AFD_INV_PUR.reconcile_apply(co, grn2, 'Receipt booked while integration was off');
  chk('reconciliation creates a draft receipt for review (no silent posting)', dstat(d) = 'DRAFT' and onhand(i_p, wh1) = 0);
  begin savepoint t; x := AFD_INV_PUR.reconcile_apply(co, grn2, 'again'); chk('reconciliation is idempotent', false);
  exception when others then rollback to t; chk('reconciliation is idempotent', sqlcode in (-20000, -20101), sqlerrm); end;
  as_user('TI_OP'); AFD_INV_DOC.submit(d); AFD_INV_DOC.post(d);
  chk('reconciled receipt posted on review', onhand(i_p, wh1) = 5, onhand(i_p, wh1));
  as_user('TI_ADM'); update AFD_INV_SETTINGS set purchase_integration = 'AUTO' where company_id = co;
  chk('Purchase receipt reconciliation shows no open difference for integrated receipts',
      num('select count(*) from AFD_INV_RECEIPT_RECON_V where receipt_id = ' || grn || ' and recon_state <> ''MATCHED''') = 0,
      str('select listagg(item_code || '':'' || recon_state, '','') within group (order by 1) from AFD_INV_RECEIPT_RECON_V where receipt_id = ' || grn));
  chk('stock reconciles after Purchase integration', recon_ok(co), recon_info(co));
  -- Purchase receipt lines and Inventory document lines have separate id sequences, so a receipt line id can equal the id
  -- of a native Inventory line in the same warehouse. A landed cost must revalue only the receipt line's own cost layers.
  section('Landed cost with overlapping Purchase and Inventory line ids');
  as_user('TI_ADM');
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id)
  values (co, 'TI-LC', 'Landed cost overlap item', 'STOCK', u_ea) returning item_id into i_lc;
  as_user('TI_BUY');
  insert into AFD_PUR_ORDERS (company_id, branch_id, supplier_id, currency_code, ship_to_warehouse_id) values (co, br, s1, 'AED', wh1) returning po_id into po3;
  insert into AFD_PUR_ORDER_LINES (po_id, company_id, line_no, item_id, description, unit_id, quantity, unit_price, warehouse_id)
  values (po3, co, 10, i_lc, 'Overlap', u_ea, 10, 10, wh1) returning po_line_id into pol3;
  AFD_PUR.po_recalc(po3); AFD_PUR.po_submit(po3);
  as_user('TI_PAPP'); AFD_PUR.approval_decide(task('PURCHASE_ORDER', po3), 'APPROVE', 'ok');
  as_user('TI_BUY'); AFD_PUR.po_issue(po3);
  as_user('TI_RCV');
  rl3 := null; tries := 0;
  while rl3 is null and tries < 5 loop
    tries := tries + 1;
    grn3 := AFD_PUR_RCV.receipt_from_po(po3, trunc(sysdate), 'TI-DN-LC' || tries, 'N');
    update AFD_PUR_RECEIPT_LINES set received_qty = 2 where receipt_id = grn3;
    AFD_PUR_RCV.receipt_post(grn3);
    select receipt_line_id into x from AFD_PUR_RECEIPT_LINES where receipt_id = grn3;
    if num('select count(*) from AFD_INV_DOC_LINES where line_id = ' || x) = 0 then rl3 := x; end if;
  end loop;
  chk('overlap staged: a native Inventory line gets the id of the receipt line', rl3 is not null, tries || ' receipt(s)');
  if rl3 is not null then
    as_user('TI_OP');
    dn3 := AFD_INV_DOC.create_doc(co, 'MATERIAL_RECEIPT', wh1, p_remarks => 'Native receipt, line id equal to a receipt line id');
    insert into AFD_INV_DOC_LINES (line_id, doc_id, company_id, line_no, item_id, unit_id, quantity, unit_cost)
    values (rl3, dn3, co, 10, i_lc, u_ea, 10, 20);
    flow(dn3);
    di3 := AFD_INV_DOC.create_doc(co, 'MATERIAL_ISSUE', wh1, p_purpose => 'CONSUMPTION');
    ln := AFD_INV_DOC.add_line(di3, i_lc, 1, u_ea);
    flow(di3);
    select nvl(sum(c.qty_remaining), 0), nvl(sum(c.qty_in), 0) into rem3, in3
      from AFD_INV_COST_LAYERS c join AFD_INV_LEDGER g on g.movement_id = c.movement_id
     where c.item_id = i_lc and c.warehouse_id = wh1 and g.source_module = 'PURCHASE' and g.source_line_id = rl3;
    select max(c.unit_cost) into c0 from AFD_INV_COST_LAYERS c join AFD_INV_LEDGER g on g.movement_id = c.movement_id
     where g.doc_id = dn3 and g.doc_line_id = rl3;
    v0 := wval(i_lc, wh1);
    as_user('TI_RCV');
    insert into AFD_PUR_LANDED_COSTS (company_id, receipt_id, charge_type, currency_code, exchange_rate, amount, allocation_basis)
    values (co, grn3, 'FREIGHT', 'AED', 1, 12, 'QUANTITY') returning landed_cost_id into lc3;
    AFD_PUR_RCV.landed_cost_allocate(lc3);
    chk('landed cost capitalised on the receipt line''s own remaining stock only',
        in3 > 0 and wval(i_lc, wh1) - v0 = round(12 * rem3 / in3, 4),
        (wval(i_lc, wh1) - v0) || ' added, expected ' || round(12 * rem3 / nullif(in3, 0), 4) || ' (' || rem3 || ' of ' || in3 || ' on hand)');
    chk('native stock with the same line id keeps its cost',
        num('select max(c.unit_cost) from AFD_INV_COST_LAYERS c join AFD_INV_LEDGER g on g.movement_id = c.movement_id where g.doc_id = '
            || dn3 || ' and g.doc_line_id = ' || rl3) = c0, c0);
    chk('stock reconciles after the overlapping landed cost', recon_ok(co), recon_info(co));
  end if;

  ---------------------------------------------------------------- security
  section('Company and warehouse security');
  as_user('TI_OUT');
  chk('other-company user sees no documents', num('select count(*) from AFD_INV_DOCS_V where company_id = ' || co) = 0);
  chk('other-company user sees no stock', num('select count(*) from AFD_INV_STOCK_V where company_id = ' || co) = 0);
  chk('other-company user sees no ledger', num('select count(*) from AFD_INV_LEDGER_V where company_id = ' || co) = 0);
  begin savepoint t; x := AFD_INV_DOC.create_doc(co, 'MATERIAL_RECEIPT', wh1); chk('other-company user cannot create documents', false);
  exception when others then rollback to t; chk('other-company user cannot create documents', sqlcode = -20100, sqlerrm); end;
  begin savepoint t; AFD_INV_DOC.post(d); chk('other-company user cannot post documents', false);
  exception when others then rollback to t; chk('other-company user cannot post documents', sqlcode = -20100, sqlerrm); end;
  begin savepoint t; x := AFD_INV_DOC.create_doc(co2, 'MATERIAL_RECEIPT', wh1); chk('company id from the client cannot point at another company''s warehouse', false);
  exception when others then rollback to t; chk('company id from the client cannot point at another company''s warehouse', sqlcode in (-20000, -20100, -2291), sqlerrm); end;
  begin savepoint t;
    x := AFD_INV_DOC.create_doc(co2, 'MATERIAL_RECEIPT', wh_o);
    ln := AFD_INV_DOC.add_line(x, i_a, 1, u_ea, p_unit_cost => 1);
    chk('another company''s item cannot be used', false);
  exception when others then rollback to t; chk('another company''s item cannot be used', sqlcode in (-20000, -20100, -2291), sqlerrm); end;
  begin savepoint t; x := AFD_INV.reserve(i_a, wh1, 1); chk('other-company user cannot reserve', false);
  exception when others then rollback to t; chk('other-company user cannot reserve', sqlcode = -20100, sqlerrm); end;
  chk('print refuses documents of other companies', AFD_INV_PRINT.page_html('MATERIAL_ISSUE', d) like '%not found%');
  as_user('TI_VIEW');
  begin savepoint t; x := AFD_INV_DOC.create_doc(co, 'MATERIAL_RECEIPT', wh1); chk('viewer cannot create documents', false);
  exception when others then rollback to t; chk('viewer cannot create documents', sqlcode = -20100, sqlerrm); end;
  chk('viewer sees stock', num('select count(*) from AFD_INV_STOCK_V where company_id = ' || co) > 0);
  as_user('TI_ADM');
  update AFD_INV_SETTINGS set restrict_warehouse_access = 'Y' where company_id = co;
  insert into AFD_INV_WAREHOUSE_USERS (company_id, warehouse_id, user_name, access_level) values (co, wh1, 'TI_W1', 'OPERATE');
  as_user('TI_W1');
  x := AFD_INV_DOC.create_doc(co, 'MATERIAL_RECEIPT', wh1);
  chk('warehouse user works in an assigned warehouse', x is not null);
  begin savepoint t; x := AFD_INV_DOC.create_doc(co, 'MATERIAL_RECEIPT', wh2); chk('warehouse user refused in another warehouse', false);
  exception when others then rollback to t; chk('warehouse user refused in another warehouse', sqlcode = -20100, sqlerrm); end;
  chk('restricted user sees only assigned warehouses', num('select count(*) from AFD_INV_STOCK_V where warehouse_id = ' || wh2) = 0
      and num('select count(*) from AFD_INV_STOCK_V where warehouse_id = ' || wh1) > 0);
  as_user('TI_ADM'); update AFD_INV_SETTINGS set restrict_warehouse_access = 'N' where company_id = co;

  ---------------------------------------------------------------- print, AI, reports
  section('Print, AI read-only tools and reports');
  as_user('TI_OP');
  select max(doc_id) into d from AFD_INV_DOCS where company_id = co and doc_type = 'STOCK_TRANSFER' and doc_status = 'RECEIVED';
  c := AFD_INV_PRINT.page_html('STOCK_TRANSFER', d);
  chk('transfer note prints with its number', dbms_lob.instr(c, str('select doc_no from AFD_INV_DOCS where doc_id = ' || d)) > 0);
  chk('dispatch note and transfer receipt print', AFD_INV_PRINT.page_html('DISPATCH_NOTE', d) like '%Dispatch note%'
      and AFD_INV_PRINT.page_html('TRANSFER_RECEIPT', d) like '%Transfer receipt%');
  chk('count sheet and variance report print', AFD_INV_PRINT.page_html('STOCK_COUNT', c1) like '%Count sheet%'
      and AFD_INV_PRINT.page_html('COUNT_VARIANCE', c1) like '%variance%');
  chk('valuation report prints', AFD_INV_PRINT.page_html('STOCK_VALUATION', wh1) like '%Stock valuation%');
  select batch_id into x from AFD_INV_BATCHES where item_id = i_b and batch_no = 'TB-LATE';
  chk('batch trace prints', AFD_INV_PRINT.page_html('BATCH_TRACE', x) like '%TB-LATE%');
  select count(*) into n from AFD_INV_LEDGER;
  for tl in (select tool_code, case tool_code when 'INV_STOCK_AVAILABILITY' then '{"item_id":' || i_a || '}'
                                             when 'INV_MOVEMENT_HISTORY' then '{"item_id":' || i_a || ',"limit":5}'
                                             when 'INV_BATCH_TRACE' then '{"batch_id":' || x || '}'
                                             when 'INV_SERIAL_TRACE' then '{"serial_no":"TSN-1"}'
                                             when 'INV_NEAR_EXPIRY' then '{"days":60}' else '{}' end args
              from AFD_AI_TOOLS where module_code = 'INVENTORY' order by tool_code) loop
    begin
      c := AFD_INV_AI.run(tl.tool_code, co, tl.args, 20);
      chk('AI tool ' || tl.tool_code || ' returns JSON rows', json_exists(c, '$[*]') or dbms_lob.substr(c, 2, 1) = '[]', dbms_lob.substr(c, 200, 1));
    exception when others then chk('AI tool ' || tl.tool_code || ' returns JSON rows', false, sqlerrm); end;
  end loop;
  chk('AI tools changed no stock', num('select count(*) from AFD_INV_LEDGER') = n);
  chk('AI tools are read-only and no AI service is connected', AFD_AI.assistant_status = 'NOT_CONNECTED'
      and num('select count(*) from AFD_AI_TOOLS where module_code = ''INVENTORY'' and access_mode <> ''READ''') = 0);
  begin c := AFD_INV_AI.run('INV_STOCK_AVAILABILITY', co, '{"item_id":1,"sql":"x"}', 5); chk('AI tool refuses unknown arguments', false);
  exception when others then chk('AI tool refuses unknown arguments', sqlcode = -20000, sqlerrm); end;
  as_user('TI_OUT');
  begin c := AFD_INV_AI.run('INV_VALUATION_SUMMARY', co, '{}', 5); chk('AI tool refuses another company', false);
  exception when others then chk('AI tool refuses another company', sqlcode = -20100, sqlerrm); end;
  as_user('TI_OP');
  chk('reports return data: valuation, ageing, movement class, ABC, turnover, trends, KPIs',
      num('select count(*) from AFD_INV_VALUATION_V where company_id = ' || co) > 0
      and num('select count(*) from AFD_INV_AGEING_V where company_id = ' || co) > 0
      and num('select count(*) from AFD_INV_MOVEMENT_CLASS_V where company_id = ' || co) > 0
      and num('select count(*) from AFD_INV_ABC_V where company_id = ' || co) > 0
      and num('select count(*) from AFD_INV_TURNOVER_V where company_id = ' || co) > 0
      and num('select count(*) from AFD_INV_TRENDS_V where company_id = ' || co) > 0
      and num('select count(*) from AFD_INV_KPI_V where company_id = ' || co) = 1);
  chk('dashboard renders', dbms_lob.instr(AFD_INV_UI.dashboard_html, 'Stock value') > 0);
  chk('reconciliation summary reports no differences', json_value(AFD_INV.reconcile_json(co), '$.reconciled') = 'true',
      dbms_lob.substr(AFD_INV.reconcile_json(co), 400, 1));
  chk('no negative balances', num('select count(*) from AFD_INV_BALANCES where qty_on_hand < 0 and company_id in (' || co || ',' || co3 || ')') = 0);

  ---------------------------------------------------------------- installer context
  section('Test-user context');
  AFD_CORE.set_test_user(null);
  chk('test user cleared at the end of the suite', AFD_CORE.is_installer);
  rollback to suite_start;
  rollback;
  chk('everything rolled back', num('select count(*) from AFD_INV_LEDGER') = l_before);
  dbms_output.put_line('SUMMARY: ' || g_pass || ' passed, ' || g_fail || ' failed (all test data rolled back)');
exception when others then
  dbms_output.put_line('ABORTED in section [' || g_section || ']: ' || sqlerrm);
  dbms_output.put_line(dbms_utility.format_error_backtrace);
  AFD_CORE.set_test_user(null);
  rollback;
  dbms_output.put_line('SUMMARY: ' || g_pass || ' passed, ' || g_fail || ' failed, suite ABORTED');
end;
/
