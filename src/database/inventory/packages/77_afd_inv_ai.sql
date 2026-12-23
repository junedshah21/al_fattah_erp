-- Inventory read-only tools for the AI assistant interface (AFD_AI). Called only through AFD_AI.invoke, which has
-- already checked the tool's capability. Every query reads the Inventory views (the caller's companies and
-- warehouses) and is limited to the requested company. No tool changes stock, reservations or documents.
create or replace package AFD_INV_AI authid definer as
  function run(p_tool in varchar2, p_company_id in number, p_args in clob, p_max in pls_integer) return clob;
end AFD_INV_AI;
/
create or replace package body AFD_INV_AI as

  function arg_num(p_args in clob, p_name in varchar2) return number is
  begin
    return json_value(p_args, '$."' || p_name || '"' returning number null on error);
  end;

  function arg_str(p_args in clob, p_name in varchar2) return varchar2 is
  begin
    return json_value(p_args, '$."' || p_name || '"' returning varchar2(80) null on error);
  end;

  procedure only_keys(p_args in clob, p_allowed in varchar2) is
    k json_key_list := json_object_t.parse(p_args).get_keys;
  begin
    for i in 1 .. k.count loop
      if instr(',' || p_allowed || ',', ',' || k(i) || ',') = 0 then
        raise_application_error(-20000, 'Unknown argument: ' || substr(k(i), 1, 40) || '.');
      end if;
    end loop;
  end;

  function req(p_args in clob, p_name in varchar2) return number is
    l number := arg_num(p_args, p_name);
  begin
    if l is null then raise_application_error(-20000, p_name || ' is required.'); end if;
    return l;
  end;

  function nz(l in clob) return clob is begin return nvl(l, to_clob('[]')); end;

  function run(p_tool in varchar2, p_company_id in number, p_args in clob, p_max in pls_integer) return clob is
    l clob; l_wh number; l_n number; l_lim number; l_sn varchar2(80);
  begin
    if not AFD_INV.has_cap(p_company_id, 'VIEWER') then
      raise_application_error(-20100, 'You do not have Inventory access to this company.');
    end if;
    case p_tool
    when 'INV_STOCK_AVAILABILITY' then
      only_keys(p_args, 'item_id,warehouse_id'); l_n := req(p_args, 'item_id'); l_wh := arg_num(p_args, 'warehouse_id');
      select json_arrayagg(json_object('warehouse' value warehouse_code, 'item' value item_code, 'on_hand' value on_hand_qty,
                'available' value available_qty, 'reserved' value reserved_qty, 'free' value free_qty, 'quarantine' value quarantine_qty,
                'in_transit' value in_transit_qty, 'expected' value expected_qty, 'unit' value base_unit) order by warehouse_code returning clob)
        into l from (select * from AFD_INV_STOCK_V where company_id = p_company_id and item_id = l_n
                        and (l_wh is null or warehouse_id = l_wh) order by warehouse_code) where rownum <= p_max;
    when 'INV_WAREHOUSE_OVERVIEW' then
      only_keys(p_args, 'warehouse_id'); l_wh := arg_num(p_args, 'warehouse_id');
      select json_arrayagg(json_object('warehouse' value warehouse_code, 'name' value warehouse_name, 'stock_value' value stock_value,
                'locations' value locations, 'occupied_locations' value occupied_locations, 'capacity_pct' value capacity_pct,
                'quantity' value qty_on_hand) order by warehouse_code returning clob)
        into l from (select * from AFD_INV_OCCUPANCY_V where company_id = p_company_id and (l_wh is null or warehouse_id = l_wh)
                      order by warehouse_code) where rownum <= p_max;
    when 'INV_LOW_STOCK' then
      only_keys(p_args, 'warehouse_id'); l_wh := arg_num(p_args, 'warehouse_id');
      select json_arrayagg(json_object('warehouse' value warehouse_code, 'item' value item_code, 'name' value item_name,
                'free' value free_qty, 'reorder_level' value reorder_level, 'safety_stock' value safety_stock_qty,
                'alert' value stock_alert) order by stock_alert, item_code returning clob)
        into l from (select * from AFD_INV_STOCK_V where company_id = p_company_id and (l_wh is null or warehouse_id = l_wh)
                        and stock_alert in ('OUT_OF_STOCK','BELOW_SAFETY','BELOW_REORDER') order by stock_alert, item_code) where rownum <= p_max;
    when 'INV_REORDER_RECOMMENDATIONS' then
      only_keys(p_args, null);
      select json_arrayagg(json_object('item' value item_code, 'warehouse' value warehouse_code, 'type' value rec_type,
                'alert' value alert_level, 'suggested_qty' value suggested_qty, 'source_warehouse' value source_warehouse_code,
                'status' value rec_status) order by item_code returning clob)
        into l from (select * from AFD_INV_REPLENISHMENT_V where company_id = p_company_id and rec_status in ('NEW','APPROVED') order by item_code)
       where rownum <= p_max;
    when 'INV_VALUATION_SUMMARY' then
      only_keys(p_args, null);
      select json_arrayagg(json_object('warehouse' value warehouse_code, 'category' value category_name, 'value' value v,
                'currency' value cur, 'costing_method' value cm) order by warehouse_code, category_name returning clob)
        into l from (select warehouse_code, category_name, sum(stock_value) v, max(base_currency) cur, max(costing_method) cm
                       from AFD_INV_VALUATION_V where company_id = p_company_id group by warehouse_code, category_name
                      order by warehouse_code, category_name) where rownum <= p_max;
    when 'INV_NEAR_EXPIRY' then
      only_keys(p_args, 'days'); l_n := nvl(arg_num(p_args, 'days'), 30);
      if l_n not between 1 and 365 then raise_application_error(-20000, 'days must be between 1 and 365.'); end if;
      select json_arrayagg(json_object('item' value item_code, 'batch' value batch_no, 'warehouse' value warehouse_code,
                'location' value location_code, 'expiry_date' value to_char(expiry_date, 'YYYY-MM-DD'), 'days_to_expiry' value to_number(days_to_expiry),
                'quantity' value qty_on_hand, 'stock_status' value stock_status) order by expiry_date returning clob)
        into l from (select * from AFD_INV_NEAR_EXPIRY_V where company_id = p_company_id and days_to_expiry <= l_n order by expiry_date)
       where rownum <= p_max;
    when 'INV_SLOW_MOVING' then
      only_keys(p_args, null);
      select json_arrayagg(json_object('item' value item_code, 'warehouse' value warehouse_code, 'quantity' value on_hand_qty,
                'value' value stock_value, 'idle_days' value idle_days, 'class' value movement_class) order by idle_days desc returning clob)
        into l from (select * from AFD_INV_MOVEMENT_CLASS_V where company_id = p_company_id and movement_class <> 'MOVING'
                      order by idle_days desc nulls first) where rownum <= p_max;
    when 'INV_MOVEMENT_HISTORY' then
      only_keys(p_args, 'item_id,limit'); l_n := req(p_args, 'item_id'); l_lim := least(p_max, nvl(arg_num(p_args, 'limit'), 100), 100);
      select json_arrayagg(json_object('date' value to_char(posting_date, 'YYYY-MM-DD'), 'doc' value doc_no, 'movement' value movement_type,
                'warehouse' value warehouse_code, 'location' value location_code, 'status' value stock_status, 'quantity' value qty_base,
                'value' value value_base) order by movement_id desc returning clob)
        into l from (select * from AFD_INV_LEDGER_V where company_id = p_company_id and item_id = l_n order by movement_id desc)
       where rownum <= l_lim;
    when 'INV_BATCH_TRACE' then
      only_keys(p_args, 'batch_id'); l_n := req(p_args, 'batch_id');
      select json_arrayagg(json_object('date' value to_char(posting_date, 'YYYY-MM-DD'), 'doc' value doc_no, 'source' value source_doc_type,
                'movement' value movement_type, 'warehouse' value warehouse_code, 'location' value location_code,
                'status' value stock_status, 'quantity' value qty_base) order by movement_id returning clob)
        into l from (select * from AFD_INV_LEDGER_V where company_id = p_company_id and batch_id = l_n order by movement_id)
       where rownum <= p_max;
    when 'INV_SERIAL_TRACE' then
      only_keys(p_args, 'serial_no');
      l_sn := arg_str(p_args, 'serial_no');
      if l_sn is null then raise_application_error(-20000, 'serial_no is required.'); end if;
      select json_arrayagg(json_object('serial' value h.serial_no, 'date' value to_char(h.posting_date, 'YYYY-MM-DD'), 'doc' value h.doc_no,
                'movement' value h.movement_type, 'warehouse' value h.warehouse_code, 'location' value h.location_code,
                'status' value h.stock_status, 'current_status' value s.serial_status,
                'warranty_end' value to_char(s.warranty_end, 'YYYY-MM-DD')) order by h.movement_id returning clob)
        into l from (select * from AFD_INV_SERIAL_HISTORY_V where company_id = p_company_id and serial_no = l_sn
                      order by movement_id) h
        join AFD_INV_SERIALS_V s on s.serial_id = h.serial_id
       where rownum <= p_max;
    when 'INV_PENDING_TRANSFERS' then
      only_keys(p_args, null);
      select json_arrayagg(json_object('transfer' value doc_no, 'date' value to_char(doc_date, 'YYYY-MM-DD'), 'from' value warehouse_code,
                'to' value to_warehouse_code, 'status' value doc_status, 'sent' value qty_sent, 'received' value qty_received) order by doc_date returning clob)
        into l from (select * from AFD_INV_TRANSFERS_V where company_id = p_company_id and doc_status in ('DISPATCHED','PARTIALLY_RECEIVED')
                      order by doc_date) where rownum <= p_max;
    when 'INV_EXCEPTIONS' then
      only_keys(p_args, null);
      select json_arrayagg(json_object('kind' value k, 'reference' value r, 'detail' value d) returning clob)
        into l from (
          select * from (
            select 'NEGATIVE_BALANCE' k, item_code || ' @ ' || warehouse_code || '/' || location_code r, to_char(qty_on_hand) d
              from AFD_INV_NEGATIVE_V where company_id = p_company_id
            union all
            select 'RECONCILIATION_DIFFERENCE', item_code || ' @ ' || warehouse_code,
                   'position ' || position_qty || ', ledger ' || ledger_qty || ', balances ' || balance_qty
              from AFD_INV_RECON_V where company_id = p_company_id
               and (position_qty <> ledger_qty or position_qty <> balance_qty or abs(position_value - ledger_value) > 0.01)
            union all
            select 'INTEGRATION_' || proc_status, event_type || ' ' || source_doc_no, substr(message, 1, 200)
              from AFD_INV_EVENTS_V where company_id = p_company_id and proc_status in ('WAITING','FAILED')
            union all
            select 'EXPIRED_AVAILABLE', item_code || ' batch ' || batch_no, to_char(qty_on_hand)
              from AFD_INV_NEAR_EXPIRY_V where company_id = p_company_id and expiry_state = 'EXPIRED' and stock_status = 'AVAILABLE')
          where rownum <= p_max);
    else
      raise_application_error(-20000, 'Unknown Inventory tool.');
    end case;
    return nz(l);
  end;
end AFD_INV_AI;
/
