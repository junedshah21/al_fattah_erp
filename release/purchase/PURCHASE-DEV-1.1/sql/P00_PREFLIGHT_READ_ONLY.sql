-- Read-only preflight for the Purchase module. Changes nothing.
set serveroutput on size unlimited
declare
  n number; missing varchar2(4000);
begin
  dbms_output.put_line('Schema: ' || sys_context('USERENV','CURRENT_SCHEMA'));
  dbms_output.put_line('Database release: ' || dbms_db_version.version || '.' || dbms_db_version.release);
  if dbms_db_version.version < 19 then dbms_output.put_line('STOP: Oracle Database 19c or later is required.'); end if;
  for r in (select version_no from apex_release) loop dbms_output.put_line('APEX release: ' || r.version_no); end loop;
  if sys_context('USERENV','CURRENT_SCHEMA') <> 'WKSP_LABAIK' then
    dbms_output.put_line('STOP: run these scripts as WKSP_LABAIK.');
  end if;
  for r in (select column_value t from table(sys.odcivarchar2list('AFD_SAAS_COMPANIES','AFD_SAAS_BRANCHES','AFD_SAAS_DEPARTMENTS','AFD_SAAS_ROLES','AFD_CFG_COUNTRIES','AFD_CFG_CURRENCIES','AFD_CFG_UNITS','AFD_CFG_TAX_CODES','AFD_CFG_EXCHANGE_RATES','AFD_CFG_FINANCIAL_YEARS','AFD_CFG_APPROVAL_WORKFLOWS','AFD_CFG_APPROVAL_LEVELS','AFD_CFG_APPROVAL_LIMITS','AFD_CFG_DOCUMENT_SEQUENCES','AFD_CFG_DOCUMENT_TYPES','AFD_CFG_BANKS','AFD_CFG_DOCUMENT_TEMPLATES'))) loop
    select count(*) into n from user_tables where table_name = r.t;
    if n = 0 then missing := missing || r.t || ' '; end if;
  end loop;
  if missing is null then dbms_output.put_line('OK: Configuration dependencies present.');
  else dbms_output.put_line('STOP: missing Configuration tables: ' || missing); end if;
  select count(*) into n from user_objects where object_name like 'AFD\_PUR\_%' escape '\';
  dbms_output.put_line('Existing Purchase objects: ' || n || case when n > 0 then ' (re-run keeps them; only missing objects are created)' end);
  select count(*) into n from user_objects where status = 'INVALID';
  dbms_output.put_line('Invalid objects in schema before install: ' || n);
  for r in (select (select count(*) from AFD_SAAS_COMPANIES) companies,
                   (select count(*) from AFD_CFG_CURRENCIES) currencies,
                   (select count(*) from AFD_CFG_UNITS) units from dual) loop
    dbms_output.put_line('Companies: ' || r.companies || ', currencies: ' || r.currencies || ', units: ' || r.units);
  end loop;
end;
/
