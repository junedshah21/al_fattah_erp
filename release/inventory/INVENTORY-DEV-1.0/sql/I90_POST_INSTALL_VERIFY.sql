-- Post-install verification for the Inventory module (INVENTORY-DEV-1.0). Read-only.
set serveroutput on size unlimited
declare
  n number; bad pls_integer := 0;
  procedure line(p_ok boolean, p_text varchar2) is
  begin
    dbms_output.put_line(case when p_ok then 'OK    ' else 'ERROR ' end || p_text);
    if not p_ok then bad := bad + 1; end if;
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
