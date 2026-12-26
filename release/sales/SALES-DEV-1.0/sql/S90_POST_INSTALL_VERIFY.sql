-- Post-install verification for the Sales & Distribution module (SALES-DEV-1.0). Read-only.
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
    select count(*) into l_have from user_tables where table_name in ('AFD_SAL_INSTALL_BASELINE','AFD_SAL_INSTALL_BASELINE_OBJ');
    if l_have = 2 then
      execute immediate q'[select count(*), max(baseline_kind), max(to_char(captured_at, 'YYYY-MM-DD HH24:MI:SS TZH:TZM')),
                                  max(invalid_count), max(release_label)
                             from AFD_SAL_INSTALL_BASELINE where baseline_code = 'SALES']'
        into l_have, l_kind, l_at, l_base, l_rel;
    else l_have := 0;
    end if;
    if l_have = 0 then
      stop(p_step || ': the invalid-object baseline is not recorded. Run S05_INVALID_OBJECT_BASELINE.sql first.');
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
      execute immediate q'[select count(*) from AFD_SAL_INSTALL_BASELINE_OBJ
                            where baseline_code = 'SALES' and object_type = :1 and object_name = :2]'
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
    open l_cur for q'[select b.object_type, b.object_name from AFD_SAL_INSTALL_BASELINE_OBJ b
                       where b.baseline_code = 'SALES'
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
  select count(*) into n from user_tables where table_name in ('AFD_SAL_SETTINGS','AFD_SAL_CUST_CATEGORIES','AFD_SAL_ORGS','AFD_SAL_TEAMS','AFD_SAL_REPS','AFD_SAL_TERRITORIES','AFD_SAL_TERRITORY_REPS','AFD_SAL_CHANNELS','AFD_SAL_PRICE_LISTS','AFD_SAL_CUSTOMERS','AFD_SAL_CUST_CONTACTS','AFD_SAL_CUST_ADDRESSES','AFD_SAL_CUST_DOCUMENTS','AFD_SAL_CUST_ASSIGNMENTS','AFD_SAL_ITEM_TAX','AFD_SAL_PRICE_LINES','AFD_SAL_PRICE_HISTORY','AFD_SAL_DISCOUNT_RULES','AFD_SAL_ENQUIRIES','AFD_SAL_ENQUIRY_LINES','AFD_SAL_FOLLOWUPS','AFD_SAL_QUOTES','AFD_SAL_QUOTE_LINES','AFD_SAL_CONTRACTS','AFD_SAL_CONTRACT_LINES','AFD_SAL_CONTRACT_SCHEDULES','AFD_SAL_ORDERS','AFD_SAL_ORDER_LINES','AFD_SAL_ORDER_SCHEDULES','AFD_SAL_ORDER_RESERVATIONS','AFD_SAL_ORDER_REVISIONS','AFD_SAL_CREDIT_POLICIES','AFD_SAL_CREDIT_REQUESTS','AFD_SAL_PICK_LISTS','AFD_SAL_PICK_LINES','AFD_SAL_DELIVERIES','AFD_SAL_DELIVERY_LINES','AFD_SAL_PACKAGES','AFD_SAL_PACKAGE_LINES','AFD_SAL_INV_LINKS','AFD_SAL_INVOICES','AFD_SAL_INVOICE_LINES','AFD_SAL_GST_REQUESTS','AFD_SAL_GST_LOG','AFD_SAL_RETURNS','AFD_SAL_RETURN_LINES','AFD_SAL_NOTES','AFD_SAL_NOTE_LINES','AFD_SAL_COMMISSION_RULES','AFD_SAL_COMMISSIONS','AFD_SAL_TARGETS','AFD_SAL_ADVANCES');
  line(n = 52, 'sales tables ' || n || ' of 52');
  select count(*) into n from user_constraints where table_name = 'AFD_SEC_USER_ACCESS' and constraint_name = 'AFD_SECACC_CAP_CK'
     and search_condition_vc like '%BILLING_CLERK%';
  line(n = 1, 'access capabilities include the Sales roles: ' || n);
  select count(*) into n from user_objects where object_type = 'PACKAGE BODY' and status = 'VALID' and object_name in ('AFD_SAL','AFD_SAL_PRICE','AFD_SAL_DOC','AFD_SAL_FUL','AFD_SAL_BILL','AFD_SAL_RET','AFD_SAL_COM','AFD_SAL_FIN','AFD_SAL_UI','AFD_SAL_PRINT','AFD_SAL_AI');
  line(n = 11, 'valid sales package bodies ' || n || ' of 11');
  select count(*) into n from user_objects where object_type = 'VIEW' and status = 'VALID' and object_name in ('AFD_SAL_MY_COMPANIES_V','AFD_SAL_REPS_V','AFD_SAL_CUSTOMERS_V','AFD_SAL_CREDIT_V','AFD_SAL_PRICE_LINES_V','AFD_SAL_ENQUIRIES_V','AFD_SAL_QUOTES_V','AFD_SAL_CONTRACTS_V','AFD_SAL_ORDERS_V','AFD_SAL_ORDER_LINES_V','AFD_SAL_BACKLOG_V','AFD_SAL_PICK_LISTS_V','AFD_SAL_DELIVERIES_V','AFD_SAL_INVOICES_V','AFD_SAL_RETURNS_V','AFD_SAL_NOTES_V','AFD_SAL_CREDIT_REQUESTS_V','AFD_SAL_REVENUE_V','AFD_SAL_GST_SUMMARY_V','AFD_SAL_EXPOSURE_AGEING_V','AFD_SAL_COMMISSIONS_V','AFD_SAL_TARGETS_V','AFD_SAL_GST_REQUESTS_V','AFD_SAL_APPROVALS_V','AFD_SAL_HISTORY_V');
  line(n = 25, 'valid sales views ' || n || ' of 25');
  select count(*) into n from user_triggers where status = 'ENABLED' and trigger_name in ('AFD_SAL_ENGINE_G1','AFD_SAL_ENGINE_G2','AFD_SAL_ENGINE_G3','AFD_SAL_ENGINE_G4','AFD_SAL_ENGINE_G5','AFD_SAL_ENGINE_G6','AFD_SAL_ENGINE_G7','AFD_SAL_ENGINE_G8','AFD_SAL_ENGINE_G9','AFD_SAL_ENGINE_G10','AFD_SAL_ENGINE_G11','AFD_SAL_ENGINE_G12','AFD_SAL_ENGINE_G13','AFD_SAL_SETTINGS_G','AFD_SAL_CUSTOMERS_G','AFD_SAL_CUST_CHILD_G1','AFD_SAL_CUST_CHILD_G2','AFD_SAL_CUST_CHILD_G3','AFD_SAL_CUST_CHILD_G4','AFD_SAL_PRICE_G1','AFD_SAL_PRICE_G2','AFD_SAL_PRICE_G3','AFD_SAL_PRICE_LINES_G','AFD_SAL_ENQUIRIES_G','AFD_SAL_ENQ_LINES_G','AFD_SAL_QUOTES_G','AFD_SAL_QUOTE_LINES_G','AFD_SAL_CONTRACTS_G','AFD_SAL_CONTRACT_LINES_G','AFD_SAL_CONTRACT_SCHED_G','AFD_SAL_ORDERS_G','AFD_SAL_ORDER_LINES_G','AFD_SAL_ORDER_SCHED_G','AFD_SAL_DELIVERIES_G','AFD_SAL_DELIVERY_LINES_G','AFD_SAL_PACKAGES_G','AFD_SAL_PACKAGE_LINES_G','AFD_SAL_INVOICES_G','AFD_SAL_INVOICE_LINES_G','AFD_SAL_NOTES_G','AFD_SAL_RETURNS_G','AFD_SAL_REPS_G','AFD_SAL_COMMISSION_RULES_G');
  line(n = 43, 'enabled sales guard triggers ' || n || ' of 43');
  select count(*) into n from user_triggers where status = 'ENABLED'
     and (trigger_name in (select table_name || '_BU' from user_tables where table_name in ('AFD_SAL_SETTINGS','AFD_SAL_CUST_CATEGORIES','AFD_SAL_ORGS','AFD_SAL_TEAMS','AFD_SAL_REPS','AFD_SAL_TERRITORIES','AFD_SAL_TERRITORY_REPS','AFD_SAL_CHANNELS','AFD_SAL_PRICE_LISTS','AFD_SAL_CUSTOMERS','AFD_SAL_CUST_CONTACTS','AFD_SAL_CUST_ADDRESSES','AFD_SAL_CUST_DOCUMENTS','AFD_SAL_CUST_ASSIGNMENTS','AFD_SAL_ITEM_TAX','AFD_SAL_PRICE_LINES','AFD_SAL_DISCOUNT_RULES','AFD_SAL_ENQUIRIES','AFD_SAL_ENQUIRY_LINES','AFD_SAL_FOLLOWUPS','AFD_SAL_QUOTES','AFD_SAL_QUOTE_LINES','AFD_SAL_CONTRACTS','AFD_SAL_CONTRACT_LINES','AFD_SAL_CONTRACT_SCHEDULES','AFD_SAL_ORDERS','AFD_SAL_ORDER_LINES','AFD_SAL_ORDER_SCHEDULES','AFD_SAL_CREDIT_POLICIES','AFD_SAL_CREDIT_REQUESTS','AFD_SAL_PICK_LISTS','AFD_SAL_PICK_LINES','AFD_SAL_DELIVERIES','AFD_SAL_DELIVERY_LINES','AFD_SAL_PACKAGES','AFD_SAL_PACKAGE_LINES','AFD_SAL_INVOICES','AFD_SAL_INVOICE_LINES','AFD_SAL_GST_REQUESTS','AFD_SAL_RETURNS','AFD_SAL_RETURN_LINES','AFD_SAL_NOTES','AFD_SAL_NOTE_LINES','AFD_SAL_COMMISSION_RULES','AFD_SAL_COMMISSIONS','AFD_SAL_TARGETS','AFD_SAL_ADVANCES'))
       or trigger_name in (select table_name || '_AUD' from user_tables where table_name in ('AFD_SAL_SETTINGS','AFD_SAL_CUST_CATEGORIES','AFD_SAL_ORGS','AFD_SAL_TEAMS','AFD_SAL_REPS','AFD_SAL_TERRITORIES','AFD_SAL_TERRITORY_REPS','AFD_SAL_CHANNELS','AFD_SAL_PRICE_LISTS','AFD_SAL_CUSTOMERS','AFD_SAL_CUST_CONTACTS','AFD_SAL_CUST_ADDRESSES','AFD_SAL_CUST_DOCUMENTS','AFD_SAL_CUST_ASSIGNMENTS','AFD_SAL_ITEM_TAX','AFD_SAL_PRICE_LINES','AFD_SAL_DISCOUNT_RULES','AFD_SAL_ENQUIRIES','AFD_SAL_ENQUIRY_LINES','AFD_SAL_FOLLOWUPS','AFD_SAL_QUOTES','AFD_SAL_QUOTE_LINES','AFD_SAL_CONTRACTS','AFD_SAL_CONTRACT_LINES','AFD_SAL_CONTRACT_SCHEDULES','AFD_SAL_ORDERS','AFD_SAL_ORDER_LINES','AFD_SAL_ORDER_SCHEDULES','AFD_SAL_CREDIT_POLICIES','AFD_SAL_CREDIT_REQUESTS','AFD_SAL_PICK_LISTS','AFD_SAL_PICK_LINES','AFD_SAL_DELIVERIES','AFD_SAL_DELIVERY_LINES','AFD_SAL_PACKAGES','AFD_SAL_PACKAGE_LINES','AFD_SAL_INVOICES','AFD_SAL_INVOICE_LINES','AFD_SAL_GST_REQUESTS','AFD_SAL_RETURNS','AFD_SAL_RETURN_LINES','AFD_SAL_NOTES','AFD_SAL_NOTE_LINES','AFD_SAL_COMMISSION_RULES','AFD_SAL_COMMISSIONS','AFD_SAL_TARGETS','AFD_SAL_ADVANCES')));
  line(n = 94, 'enabled sales audit triggers ' || n || ' of 94');
  select count(*) into n from user_objects where status = 'INVALID' and object_name like 'AFD\_%' escape '\';
  line(n = 0, 'invalid AFD objects: ' || n);
  for r in (select object_type, object_name from user_objects where status = 'INVALID' and object_name like 'AFD\_%' escape '\') loop
    dbms_output.put_line('      invalid ' || r.object_type || ' ' || r.object_name);
  end loop;
  invalid_gate('S90', true, l_gate);
  line(l_gate = 0, 'invalid-object gate: ' || l_gate || ' blocking object(s) (newly invalid, invalid ERP object, or needed by ERP objects)');
  select count(*) into n from AFD_CFG_DOCUMENT_TYPES where document_type in
    ('CUSTOMER','SALES_ENQUIRY','SALES_QUOTATION','SALES_CONTRACT','SALES_ORDER','CREDIT_REQUEST','PICK_LIST','DELIVERY_NOTE',
     'SALES_INVOICE','CREDIT_NOTE','SALES_DEBIT_NOTE','SALES_RETURN','SALES_ADVANCE');
  line(n = 13, 'sales document types: ' || n || ' of 13');
  select count(*) into n from AFD_AI_TOOLS where module_code = 'SALES' and access_mode = 'READ';
  line(n >= 12, 'AI assistant sales tools (read-only metadata): ' || n);
  select count(*) into n from AFD_AI_TOOLS where module_code = 'SALES' and access_mode <> 'READ';
  line(n = 0, 'AI tools able to change sales data: ' || n);
  line(AFD_AI.assistant_status = 'NOT_CONNECTED', 'AI assistant status: ' || AFD_AI.assistant_status || ' (no AI service connected)');
  select count(*) into n from AFD_SCHEMA_COMPONENTS where component_code in ('SALES','SALES_INVENTORY_LINK') and version_label = 'SALES-DEV-1.0';
  line(n = 2, 'component registration: ' || n);
  select count(*) into n from user_triggers where table_name like 'SALES\_%' escape '\'
     and trigger_name like 'AFD\_SAL\_%' escape '\';
  line(n = 0, 'Sales triggers on legacy SALES_* tables: ' || n || ' (legacy tables are never used)');
  select count(*) into n from AFD_SAL_SETTINGS;
  dbms_output.put_line('INFO  companies with sales settings: ' || n);
  select count(*) into n from AFD_SAL_ORDERS;
  dbms_output.put_line('INFO  sales orders: ' || n);
  select count(*) into n from AFD_INTEGRATION_EVENTS where source_module = 'SALES';
  dbms_output.put_line('INFO  Finance events written by Sales (outbox, not posted): ' || n);
  dbms_output.put_line(case when bad = 0 then 'RESULT: Sales database layer verified.' else 'RESULT: ' || bad || ' check(s) failed.' end);
end;
/
