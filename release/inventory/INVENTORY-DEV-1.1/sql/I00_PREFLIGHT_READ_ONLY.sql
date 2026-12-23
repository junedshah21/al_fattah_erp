-- Read-only preflight for the Inventory module (INVENTORY-DEV-1.1). Changes nothing.
set serveroutput on size unlimited
declare
  n number; missing varchar2(4000);
begin
  dbms_output.put_line('Schema: ' || sys_context('USERENV','CURRENT_SCHEMA'));
  for r in (select version_no from apex_release) loop dbms_output.put_line('APEX release: ' || r.version_no); end loop;
  if sys_context('USERENV','CURRENT_SCHEMA') <> 'WKSP_LABAIK' then dbms_output.put_line('STOP: run these scripts as WKSP_LABAIK.'); end if;
  for r in (select column_value t from table(sys.odcivarchar2list('AFD_SAAS_COMPANIES','AFD_SAAS_BRANCHES','AFD_SAAS_DEPARTMENTS','AFD_SAAS_ROLES','AFD_CFG_COUNTRIES','AFD_CFG_CURRENCIES','AFD_CFG_UNITS','AFD_CFG_TAX_CODES','AFD_CFG_EXCHANGE_RATES','AFD_CFG_FINANCIAL_YEARS','AFD_CFG_APPROVAL_WORKFLOWS','AFD_CFG_APPROVAL_LEVELS','AFD_CFG_APPROVAL_LIMITS','AFD_CFG_DOCUMENT_SEQUENCES','AFD_CFG_DOCUMENT_TYPES','AFD_CFG_BANKS','AFD_CFG_DOCUMENT_TEMPLATES','AFD_ITEMS','AFD_ITEM_CATEGORIES','AFD_WAREHOUSES','AFD_STORAGE_LOCATIONS','AFD_ITEM_UOM_CONVERSIONS','AFD_INTEGRATION_EVENTS','AFD_APPROVAL_TASKS','AFD_DOC_HISTORY','AFD_SEC_USER_ACCESS','AFD_AUDIT_TRAIL','AFD_PUR_RECEIPTS','AFD_PUR_RECEIPT_LINES','AFD_PUR_ORDERS','AFD_PUR_ORDER_LINES','AFD_PUR_REQUISITIONS','AFD_PUR_REQ_LINES','AFD_PUR_LC_ALLOCATIONS','AFD_AI_TOOLS','AFD_SCHEMA_COMPONENTS'))) loop
    select count(*) into n from user_tables where table_name = r.t;
    if n = 0 then missing := missing || r.t || ' '; end if;
  end loop;
  if missing is null then dbms_output.put_line('OK: Configuration and Purchase tables present.');
  else dbms_output.put_line('STOP: missing tables (install Configuration and Purchase first): ' || missing); end if;
  missing := null;
  for r in (select column_value t from table(sys.odcivarchar2list('AFD_CORE','AFD_PRINT','AFD_AI','AFD_PUR','AFD_PUR_RCV','AFD_PUR_UI'))) loop
    select count(*) into n from user_objects where object_name = r.t and object_type = 'PACKAGE BODY' and status = 'VALID';
    if n = 0 then missing := missing || r.t || ' '; end if;
  end loop;
  if missing is null then dbms_output.put_line('OK: Purchase packages present and valid.');
  else dbms_output.put_line('STOP: missing or invalid packages: ' || missing); end if;
  for r in (select component_code, version_label from AFD_SCHEMA_COMPONENTS order by installed_at) loop
    dbms_output.put_line('Installed component: ' || r.component_code || ' ' || r.version_label);
  end loop;
  select count(*) into n from user_objects where object_name like 'AFD\_INV\_%' escape '\'
     and object_name not like 'AFD\_INV\_INSTALL\_%' escape '\';
  dbms_output.put_line('Existing Inventory objects: ' || n || case when n > 0 then ' (re-run keeps them; only missing objects are created)' end);
  select count(*) into n from user_objects where status = 'INVALID';
  dbms_output.put_line('Invalid objects in schema before install: ' || n);
  select count(*) into n from AFD_INTEGRATION_EVENTS where target_module = 'INVENTORY';
  dbms_output.put_line('Purchase events addressed to Inventory so far: ' || n || ' (they stay HISTORICAL; reconcile explicitly)');
  for r in (select (select count(*) from AFD_ITEMS) items, (select count(*) from AFD_WAREHOUSES) whs,
                   (select count(*) from AFD_STORAGE_LOCATIONS) locs from dual) loop
    dbms_output.put_line('Items: ' || r.items || ', warehouses: ' || r.whs || ', locations: ' || r.locs);
  end loop;
end;
/
declare
  l_n pls_integer := 0; l_unrel pls_integer := 0; l_erp pls_integer := 0; l_need pls_integer := 0; l_fp number := 0;
begin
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
    l_n := l_n + 1;
    l_fp := l_fp + r.h;
    if r.is_erp = 'Y' then
      l_erp := l_erp + 1;
      dbms_output.put_line('STOP  invalid ERP object: ' || r.object_type || ' ' || r.object_name || ' (' || r.errs || ' error(s))');
    elsif r.erp_needs = 'Y' then
      l_need := l_need + 1;
      dbms_output.put_line('STOP  ERP objects depend on the invalid object ' || r.object_type || ' ' || r.object_name);
    else
      l_unrel := l_unrel + 1;
      dbms_output.put_line('INFO  unrelated invalid object: ' || r.object_type || ' ' || r.object_name || ' (' || r.errs
                           || ' error(s), last DDL ' || r.ddl || ')' || case when r.refs_erp = 'Y' then ' [it uses ERP objects]' end);
    end if;
  end loop;
  dbms_output.put_line('Invalid objects: ' || l_n || ' (unrelated: ' || l_unrel || '; invalid ERP objects: ' || l_erp
                       || '; needed by ERP objects: ' || l_need || '); list fingerprint ' || l_fp);
  dbms_output.put_line(case when l_erp + l_need = 0
    then 'OK: no invalid ERP object and no ERP dependency on an invalid object. I05 records the ' || l_unrel
         || ' unrelated object(s) above as the baseline; the installation leaves them unchanged.'
    else 'STOP: ' || (l_erp + l_need) || ' invalid object(s) affect the ERP. Do not run I05 or I10; send this output.' end);
end;
/
