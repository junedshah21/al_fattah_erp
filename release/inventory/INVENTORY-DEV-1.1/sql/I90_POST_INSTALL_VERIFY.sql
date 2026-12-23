-- Post-install verification for the Inventory module (INVENTORY-DEV-1.1). Read-only.
set serveroutput on size unlimited
declare
  n number; bad pls_integer := 0; l_gate pls_integer;
  procedure line(p_ok boolean, p_text varchar2) is
  begin
    dbms_output.put_line(case when p_ok then 'OK    ' else 'ERROR ' end || p_text);
    if not p_ok then bad := bad + 1; end if;
  end;
  -- Invalid-object gate: p_stops counts blocking objects. Reads only; the baseline tables are read dynamically.
  procedure invalid_gate(p_step varchar2, p_list boolean, p_stops out pls_integer) is
    l_have number := 0; l_base number; l_kind varchar2(30); l_at varchar2(40); l_rel varchar2(30); l_in number;
    l_inv pls_integer := 0; l_known pls_integer := 0; l_cur sys_refcursor; l_t varchar2(30); l_nm varchar2(128);
    procedure stop(p_text varchar2) is begin dbms_output.put_line('STOP  ' || p_text); p_stops := p_stops + 1; end;
  begin
    p_stops := 0;
    select count(*) into l_have from user_tables where table_name in ('AFD_INV_INSTALL_BASELINE','AFD_INV_INSTALL_BASELINE_OBJ');
    if l_have = 2 then
      execute immediate q'[select count(*), max(baseline_kind), max(to_char(captured_at, 'YYYY-MM-DD HH24:MI:SS TZH:TZM')),
                                  max(invalid_count), max(release_label)
                             from AFD_INV_INSTALL_BASELINE where baseline_code = 'INVENTORY']'
        into l_have, l_kind, l_at, l_base, l_rel;
    else l_have := 0;
    end if;
    if l_have = 0 then
      stop(p_step || ': the invalid-object baseline is not recorded. Run I05_INVALID_OBJECT_BASELINE.sql first.');
      return;
    end if;
    for r in (with need as (
      select distinct d.referenced_type rtype, d.referenced_name rname
        from user_dependencies d
       where d.referenced_owner = sys_context('USERENV','CURRENT_SCHEMA')
       start with d.name like 'AFD\_%' escape '\'
       connect by nocycle prior d.referenced_name = d.name and prior d.referenced_type = d.type
              and prior d.referenced_owner = sys_context('USERENV','CURRENT_SCHEMA'))
    select o.object_type, o.object_name, to_char(o.last_ddl_time, 'YYYY-MM-DD HH24:MI') ddl,
           case when o.object_name like 'AFD\_%' escape '\' then 'Y' else 'N' end is_erp,
           case when exists (select 1 from need where need.rname = o.object_name
                              and (need.rtype = o.object_type or need.rtype || ' BODY' = o.object_type)) then 'Y' else 'N' end erp_needs,
           case when exists (select 1 from user_dependencies d where d.name = o.object_name and d.type = o.object_type
                              and d.referenced_owner = sys_context('USERENV','CURRENT_SCHEMA')
                              and d.referenced_name like 'AFD\_%' escape '\') then 'Y' else 'N' end refs_erp,
           (select count(*) from user_errors e where e.name = o.object_name and e.type = o.object_type) errs,
           ora_hash(o.object_type || ':' || o.object_name) h
      from user_objects o
     where o.status = 'INVALID'
     order by o.object_type, o.object_name) loop
      l_inv := l_inv + 1;
      execute immediate q'[select count(*) from AFD_INV_INSTALL_BASELINE_OBJ
                            where baseline_code = 'INVENTORY' and object_type = :1 and object_name = :2]'
        into l_in using r.object_type, r.object_name;
      if r.is_erp = 'Y' then
        stop('invalid ERP object ' || r.object_type || ' ' || r.object_name || ' (' || r.errs || ' error(s))');
      elsif r.erp_needs = 'Y' then
        stop('ERP objects depend on the invalid object ' || r.object_type || ' ' || r.object_name
             || case when l_in > 0 then ' (in the baseline, but ERP objects need it)' end);
      elsif l_in = 0 then
        stop('newly invalid object (not in the baseline): ' || r.object_type || ' ' || r.object_name || ' (' || r.errs || ' error(s))'
             || case when r.refs_erp = 'Y' then '. It uses ERP objects: if it became invalid because they changed, compile it in SQL Workshop > '
                  || 'Object Browser (its code is not changed), then run this script again' end);
      else
        l_known := l_known + 1;
        if p_list then
          dbms_output.put_line('OK    pre-existing unrelated invalid object (baseline): ' || r.object_type || ' ' || r.object_name
                               || case when r.refs_erp = 'Y' then ' [it uses ERP objects; left unchanged]' end);
        end if;
      end if;
    end loop;
    open l_cur for q'[select b.object_type, b.object_name from AFD_INV_INSTALL_BASELINE_OBJ b
                       where b.baseline_code = 'INVENTORY'
                         and not exists (select 1 from user_objects o where o.object_type = b.object_type
                                            and o.object_name = b.object_name and o.status = 'INVALID')
                       order by 1, 2]';
    loop
      fetch l_cur into l_t, l_nm;
      exit when l_cur%notfound;
      dbms_output.put_line('INFO  baseline object no longer invalid (compiled or removed by its owner): ' || l_t || ' ' || l_nm);
    end loop;
    close l_cur;
    dbms_output.put_line('GATE  ' || p_step || ': ' || case when p_stops = 0 then 'OK' else 'STOP' end || ' - invalid objects now: ' || l_inv
      || '; in the baseline: ' || l_known || ' of ' || l_base || ' (recorded ' || l_at || ', ' || l_kind || ', ' || l_rel || ')'
      || case when p_stops > 0 then '; blocking: ' || p_stops end);
  end;
begin
  select count(*) into n from user_tables where table_name in ('AFD_INV_SETTINGS','AFD_INV_BRANDS','AFD_INV_PRODUCT_GROUPS','AFD_INV_ITEM_BARCODES','AFD_INV_ITEM_LOCATIONS','AFD_INV_WAREHOUSE_USERS','AFD_INV_BATCHES','AFD_INV_ITEM_WH','AFD_INV_BALANCES','AFD_INV_DOCS','AFD_INV_DOC_LINES','AFD_INV_LEDGER','AFD_INV_COST_LAYERS','AFD_INV_LAYER_USES','AFD_INV_SERIALS','AFD_INV_SERIAL_MOVES','AFD_INV_RESERVATIONS','AFD_INV_ALLOCATIONS','AFD_INV_COUNTS','AFD_INV_COUNT_LINES','AFD_INV_REPLENISHMENT','AFD_INV_EVENT_LOG','AFD_INV_SOURCE_LINKS');
  line(n = 23, 'inventory tables ' || n || ' of 23');
  select count(*) into n from user_tab_columns where table_name = 'AFD_ITEMS' and column_name in
    ('SKU','STOCK_CLASS','SERIAL_TRACKED','EXPIRY_TRACKED','REORDER_LEVEL','SAFETY_STOCK_QTY','PICKING_RULE');
  line(n = 7, 'item master extensions ' || n || ' of 7');
  select count(*) into n from user_tab_columns where table_name = 'AFD_STORAGE_LOCATIONS' and column_name in ('LOCATION_ROLE','LOCATION_KIND','PARENT_LOCATION_ID');
  line(n = 3, 'location hierarchy extensions ' || n || ' of 3');
  select count(*) into n from user_objects where object_type = 'PACKAGE BODY' and status = 'VALID' and object_name in ('AFD_INV_STOCK','AFD_INV','AFD_INV_DOC','AFD_INV_PUR','AFD_INV_CNT','AFD_INV_RPL','AFD_INV_UI','AFD_INV_PRINT','AFD_INV_AI');
  line(n = 9, 'valid inventory package bodies ' || n || ' of 9');
  select count(*) into n from user_objects where object_type = 'VIEW' and status = 'VALID' and object_name in ('AFD_INV_MY_COMPANIES_V','AFD_INV_MY_WAREHOUSES_V','AFD_INV_LOCATIONS_V','AFD_INV_ITEMS_V','AFD_INV_EXPECTED_V','AFD_INV_STOCK_V','AFD_INV_BALANCES_V','AFD_INV_LEDGER_V','AFD_INV_DOCS_V','AFD_INV_DOC_LINES_V','AFD_INV_BATCHES_V','AFD_INV_NEAR_EXPIRY_V','AFD_INV_SERIALS_V','AFD_INV_SERIAL_HISTORY_V','AFD_INV_RESERVATIONS_V','AFD_INV_ALLOCATIONS_V','AFD_INV_REORDER_V','AFD_INV_REPLENISHMENT_V','AFD_INV_COUNTS_V','AFD_INV_COUNT_LINES_V','AFD_INV_APPROVAL_INBOX_V','AFD_INV_APPROVAL_HISTORY_V','AFD_INV_HISTORY_V','AFD_INV_NOTIFICATIONS_V','AFD_INV_EVENTS_V','AFD_INV_PUR_RECON_V','AFD_INV_RECEIPT_RECON_V','AFD_INV_RECON_V','AFD_INV_NEGATIVE_V','AFD_INV_VALUATION_V','AFD_INV_AGEING_V','AFD_INV_MOVEMENT_CLASS_V','AFD_INV_ABC_V','AFD_INV_TURNOVER_V','AFD_INV_TRENDS_V','AFD_INV_TRANSFERS_V','AFD_INV_OCCUPANCY_V','AFD_INV_PUTAWAY_V','AFD_INV_PENDING_V','AFD_INV_MATERIAL_REQ_V','AFD_INV_KPI_V');
  line(n = 41, 'valid inventory views ' || n || ' of 41');
  select count(*) into n from user_triggers where status = 'ENABLED' and trigger_name in ('AFD_INV_STOCK_TABLES_G1','AFD_INV_STOCK_TABLES_G2','AFD_INV_LEDGER_G','AFD_INV_STOCK_TABLES_G3','AFD_INV_STOCK_TABLES_G4','AFD_INV_STOCK_TABLES_G5','AFD_INV_STOCK_TABLES_G6','AFD_INV_STOCK_TABLES_G7','AFD_INV_STOCK_TABLES_G8','AFD_INV_STOCK_TABLES_G9','AFD_INV_STOCK_TABLES_G10','AFD_INV_STOCK_TABLES_G11','AFD_INV_STOCK_TABLES_G12','AFD_INV_STOCK_TABLES_G13','AFD_INV_STOCK_TABLES_G14','AFD_INV_DOCS_G','AFD_INV_DOC_LINES_G','AFD_INV_SETTINGS_G','AFD_INV_ITEMS_G','AFD_INV_LOCATIONS_G','AFD_INV_WAREHOUSES_G');
  line(n = 21, 'enabled inventory guard triggers ' || n || ' of 21');
  select count(*) into n from user_triggers where status = 'ENABLED'
     and (trigger_name in (select table_name || '_BU' from user_tables where table_name in ('AFD_INV_SETTINGS','AFD_INV_BRANDS','AFD_INV_PRODUCT_GROUPS','AFD_INV_ITEM_BARCODES','AFD_INV_ITEM_LOCATIONS','AFD_INV_WAREHOUSE_USERS','AFD_INV_BATCHES','AFD_INV_DOCS','AFD_INV_DOC_LINES','AFD_INV_SERIALS','AFD_INV_RESERVATIONS','AFD_INV_COUNTS','AFD_INV_COUNT_LINES','AFD_INV_REPLENISHMENT'))
       or trigger_name in (select table_name || '_AUD' from user_tables where table_name in ('AFD_INV_SETTINGS','AFD_INV_BRANDS','AFD_INV_PRODUCT_GROUPS','AFD_INV_ITEM_BARCODES','AFD_INV_ITEM_LOCATIONS','AFD_INV_WAREHOUSE_USERS','AFD_INV_BATCHES','AFD_INV_DOCS','AFD_INV_DOC_LINES','AFD_INV_SERIALS','AFD_INV_RESERVATIONS','AFD_INV_COUNTS','AFD_INV_COUNT_LINES','AFD_INV_REPLENISHMENT')));
  line(n = 28, 'enabled inventory audit triggers ' || n || ' of 28');
  select count(*) into n from user_triggers where trigger_name = 'AFD_INV_PURCHASE_EVENTS' and status = 'ENABLED';
  line(n = 1, 'Purchase integration trigger enabled: ' || n);
  select count(*) into n from user_objects where status = 'INVALID' and object_name like 'AFD\_%' escape '\';
  line(n = 0, 'invalid AFD objects: ' || n);
  for r in (select object_type, object_name from user_objects where status = 'INVALID' and object_name like 'AFD\_%' escape '\') loop
    dbms_output.put_line('      invalid ' || r.object_type || ' ' || r.object_name);
  end loop;
  invalid_gate('I90', true, l_gate);
  line(l_gate = 0, 'invalid-object gate: ' || l_gate || ' blocking object(s) (newly invalid, invalid ERP object, or needed by ERP objects)');
  select count(*) into n from AFD_CFG_DOCUMENT_TYPES where module_code = 'INVENTORY';
  line(n >= 19, 'inventory document types: ' || n);
  select count(*) into n from AFD_AI_TOOLS where module_code = 'INVENTORY' and access_mode = 'READ';
  line(n >= 12, 'AI assistant inventory tools (read-only metadata): ' || n);
  select count(*) into n from AFD_AI_TOOLS where module_code = 'INVENTORY' and access_mode <> 'READ';
  line(n = 0, 'AI tools able to change stock: ' || n);
  line(AFD_AI.assistant_status = 'NOT_CONNECTED', 'AI assistant status: ' || AFD_AI.assistant_status || ' (no AI service connected)');
  select count(*) into n from AFD_SCHEMA_COMPONENTS where component_code in ('INVENTORY','INVENTORY_PURCHASE_LINK');
  line(n >= 2, 'component registration: ' || n);
  select count(*) into n from AFD_INV_SETTINGS;
  dbms_output.put_line('INFO  companies with inventory settings: ' || n);
  select count(*) into n from AFD_INV_LEDGER;
  dbms_output.put_line('INFO  stock movements: ' || n);
  dbms_output.put_line(case when bad = 0 then 'RESULT: Inventory database layer verified.' else 'RESULT: ' || bad || ' check(s) failed.' end);
end;
/
