-- Post-install verification for the Finance & Accounting module (ERP-DEV-2.0). Read-only.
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
    select count(*) into l_have from user_tables where table_name in ('AFD_FIN_INSTALL_BASELINE','AFD_FIN_INSTALL_BASELINE_OBJ');
    if l_have = 2 then
      execute immediate q'[select count(*), max(baseline_kind), max(to_char(captured_at, 'YYYY-MM-DD HH24:MI:SS TZH:TZM')),
                                  max(invalid_count), max(release_label)
                             from AFD_FIN_INSTALL_BASELINE where baseline_code = 'FINANCE']'
        into l_have, l_kind, l_at, l_base, l_rel;
    else l_have := 0;
    end if;
    if l_have = 0 then
      stop(p_step || ': the invalid-object baseline is not recorded. Run F05_INVALID_OBJECT_BASELINE.sql first.');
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
      execute immediate q'[select count(*) from AFD_FIN_INSTALL_BASELINE_OBJ
                            where baseline_code = 'FINANCE' and object_type = :1 and object_name = :2]'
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
    open l_cur for q'[select b.object_type, b.object_name from AFD_FIN_INSTALL_BASELINE_OBJ b
                       where b.baseline_code = 'FINANCE'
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
  select count(*) into n from user_tables where table_name in ('AFD_FIN_SETTINGS','AFD_FIN_ROLE_CATALOG','AFD_FIN_POSTING_PROFILES','AFD_FIN_JOURNALS','AFD_FIN_JOURNAL_LINES','AFD_FIN_EVENT_LOG','AFD_FIN_OPEN_ITEMS','AFD_FIN_GRNI_LEDGER','AFD_FIN_BANK_ACCOUNTS','AFD_FIN_VOUCHERS','AFD_FIN_ALLOCATIONS','AFD_FIN_BANK_STATEMENTS','AFD_FIN_BANK_STMT_LINES','AFD_FIN_TAX_RULES','AFD_FIN_WHT_SECTIONS','AFD_FIN_BUDGET_LINES','AFD_FIN_BUDGET_REVISIONS','AFD_FIN_ASSET_CATEGORIES','AFD_FIN_ASSETS','AFD_FIN_DEPRECIATION','AFD_FIN_CLOSE_CHECKS','AFD_FIN_PERIOD_ACTIONS','AFD_FIN_RECURRING','AFD_FIN_RECURRING_LINES','AFD_FIN_REVALUATIONS','AFD_FIN_IC_LINKS');
  line(n = 26, 'finance tables ' || n || ' of 26');
  select count(*) into n from user_constraints where table_name = 'AFD_SEC_USER_ACCESS' and constraint_name = 'AFD_SECACC_CAP_CK'
     and search_condition_vc like '%FIN_CONTROLLER%';
  line(n = 1, 'access capabilities include the Finance roles: ' || n);
  select count(*) into n from user_tab_columns where table_name = 'AFD_ACCOUNT_REFS'
     and column_name in ('PARENT_ID','ACCOUNT_TYPE','NORMAL_BALANCE','POSTING_FLAG','CONTROL_TYPE','ALLOW_MANUAL');
  line(n = 6, 'chart of accounts columns: ' || n || ' of 6');
  select count(*) into n from user_objects where object_type = 'PACKAGE BODY' and status = 'VALID' and object_name in ('AFD_FIN','AFD_FIN_GL','AFD_FIN_APAR','AFD_FIN_ENG','AFD_FIN_BANK','AFD_FIN_CLOSE','AFD_FIN_UI','AFD_BI','AFD_ASSIST','AFD_HELP','AFD_UI_EXT');
  line(n = 11, 'valid finance package bodies ' || n || ' of 11');
  select count(*) into n from user_objects where object_type = 'VIEW' and status = 'VALID' and object_name in ('AFD_FIN_MY_COMPANIES_V','AFD_FIN_ACCOUNTS_V','AFD_FIN_LEDGER_V','AFD_FIN_PERIOD_BALANCES_V','AFD_FIN_JOURNALS_V','AFD_FIN_OPEN_ITEMS_V','AFD_FIN_ALLOCATIONS_V','AFD_FIN_EVENT_MONITOR_V','AFD_FIN_GRNI_V','AFD_FIN_VOUCHERS_V','AFD_FIN_BANK_LINES_V','AFD_FIN_TAX_LEDGER_V','AFD_FIN_BUDGET_V','AFD_FIN_APPROVALS_V','AFD_FIN_HISTORY_V','AFD_FIN_PERIODS_V','AFD_BI_COMPANIES_V','AFD_BI_SALES_MONTHLY_V','AFD_BI_TOP_CUSTOMERS_V','AFD_BI_PURCHASE_MONTHLY_V','AFD_BI_TOP_SUPPLIERS_V','AFD_BI_STOCK_V','AFD_BI_STOCK_MONTHLY_V','AFD_BI_AGEING_V','AFD_BI_FINANCE_MONTHLY_V');
  line(n = 25, 'valid finance views ' || n || ' of 25');
  select count(*) into n from user_triggers where status = 'ENABLED' and trigger_name in ('AFD_FIN_ENGINE_G1','AFD_FIN_ENGINE_G2','AFD_FIN_ENGINE_G3','AFD_FIN_ENGINE_G4','AFD_FIN_ENGINE_G5','AFD_FIN_ENGINE_G6','AFD_FIN_ENGINE_G7','AFD_FIN_ENGINE_G8','AFD_FIN_ENGINE_G9','AFD_FIN_ENGINE_G10','AFD_FIN_ENGINE_G11','AFD_FIN_ENGINE_G12','AFD_FIN_ENGINE_G13','AFD_FIN_ENGINE_G14','AFD_FIN_ENGINE_G15','AFD_FIN_ENGINE_G16','AFD_FIN_ENGINE_G17');
  line(n = 17, 'enabled finance guard triggers ' || n || ' of 17');
  select count(*) into n from user_triggers where status = 'ENABLED'
     and (trigger_name in (select table_name || '_BU' from user_tables where table_name in ('AFD_FIN_SETTINGS','AFD_FIN_POSTING_PROFILES','AFD_FIN_JOURNALS','AFD_FIN_JOURNAL_LINES','AFD_FIN_EVENT_LOG','AFD_FIN_OPEN_ITEMS','AFD_FIN_GRNI_LEDGER','AFD_FIN_BANK_ACCOUNTS','AFD_FIN_VOUCHERS','AFD_FIN_ALLOCATIONS','AFD_FIN_BANK_STATEMENTS','AFD_FIN_BANK_STMT_LINES','AFD_FIN_TAX_RULES','AFD_FIN_WHT_SECTIONS','AFD_FIN_BUDGET_LINES','AFD_FIN_BUDGET_REVISIONS','AFD_FIN_ASSET_CATEGORIES','AFD_FIN_ASSETS','AFD_FIN_DEPRECIATION','AFD_FIN_CLOSE_CHECKS','AFD_FIN_PERIOD_ACTIONS','AFD_FIN_RECURRING','AFD_FIN_RECURRING_LINES','AFD_FIN_REVALUATIONS','AFD_FIN_IC_LINKS'))
       or trigger_name in (select table_name || '_AUD' from user_tables where table_name in ('AFD_FIN_SETTINGS','AFD_FIN_POSTING_PROFILES','AFD_FIN_JOURNALS','AFD_FIN_JOURNAL_LINES','AFD_FIN_EVENT_LOG','AFD_FIN_OPEN_ITEMS','AFD_FIN_GRNI_LEDGER','AFD_FIN_BANK_ACCOUNTS','AFD_FIN_VOUCHERS','AFD_FIN_ALLOCATIONS','AFD_FIN_BANK_STATEMENTS','AFD_FIN_BANK_STMT_LINES','AFD_FIN_TAX_RULES','AFD_FIN_WHT_SECTIONS','AFD_FIN_BUDGET_LINES','AFD_FIN_BUDGET_REVISIONS','AFD_FIN_ASSET_CATEGORIES','AFD_FIN_ASSETS','AFD_FIN_DEPRECIATION','AFD_FIN_CLOSE_CHECKS','AFD_FIN_PERIOD_ACTIONS','AFD_FIN_RECURRING','AFD_FIN_RECURRING_LINES','AFD_FIN_REVALUATIONS','AFD_FIN_IC_LINKS')));
  line(n = 50, 'enabled finance audit triggers ' || n || ' of 50');
  select count(*) into n from user_source where type = 'TRIGGER' and name in ('AFD_ACCOUNT_REFS_AUD','AFD_COST_CENTERS_AUD','AFD_PROJECTS_AUD','AFD_BUDGETS_AUD')
     and upper(text) like '%CHECK_LEDGER_MASTER_ACCESS%';
  line(n = 4, 'ledger-master triggers with Finance access: ' || n || ' of 4 (re-run F30 after a Purchase P35 re-run)');
  select count(*) into n from user_objects where status = 'INVALID' and object_name like 'AFD\_%' escape '\';
  line(n = 0, 'invalid AFD objects: ' || n);
  for r in (select object_type, object_name from user_objects where status = 'INVALID' and object_name like 'AFD\_%' escape '\') loop
    dbms_output.put_line('      invalid ' || r.object_type || ' ' || r.object_name);
  end loop;
  invalid_gate('F90', true, l_gate);
  line(l_gate = 0, 'invalid-object gate: ' || l_gate || ' blocking object(s) (newly invalid, invalid ERP object, or needed by ERP objects)');
  select count(*) into n from AFD_FIN_ROLE_CATALOG;
  line(n >= 45, 'account role catalogue: ' || n);
  select count(*) into n from AFD_CFG_DOCUMENT_TYPES where document_type in ('JOURNAL','FIN_PAYMENT','FIN_RECEIPT','FIN_CONTRA','PETTY_CASH','FIXED_ASSET');
  line(n = 6, 'finance document types: ' || n || ' of 6');
  select count(*) into n from AFD_SCHEMA_COMPONENTS where component_code = 'FINANCE' and version_label = 'ERP-DEV-2.0';
  line(n = 1, 'component registration: ' || n);
  select count(*) into n from AFD_FIN_SETTINGS where finance_status = 'ACTIVE';
  dbms_output.put_line('INFO  companies with Finance active: ' || n || ' (activation is a separate, owner-authorised step)');
  select count(*) into n from AFD_FIN_JOURNALS where doc_status = 'POSTED';
  dbms_output.put_line('INFO  posted journals: ' || n);
  select count(*) into n from AFD_FIN_EVENT_LOG where fin_status = 'HISTORICAL';
  dbms_output.put_line('INFO  historical events awaiting review (never posted automatically): ' || n);
  dbms_output.put_line(case when bad = 0 then 'RESULT: Finance database layer verified.' else 'RESULT: ' || bad || ' check(s) failed.' end);
end;
/
