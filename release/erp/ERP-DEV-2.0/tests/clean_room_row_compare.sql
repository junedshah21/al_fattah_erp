-- Al Fattah ERP — clean-room row preservation check (LOCAL REPLICA ONLY; needs a DBA account).
-- Proves that a module's database scripts change no existing row. Not part of the hosted installation:
-- apex.oracle.com gives no DBA account, and A06 (row-count and content fingerprints) is the hosted check.
-- Procedure used for INVENTORY-DEV-1.0 (see docs/inventory/TEST_RESULTS.md):
--   1. new schema; Phase 01 baseline; PURCHASE-DEV-1.1 P10-P40 and P60 demo data
--   2. as DBA: copy every table of the schema into schema PRESNAP3 (part 1 below)
--   3. run the module's database scripts as the schema
--   4. as DBA: part 2 below. For each table it compares the rows on the columns that existed before.
--      "existing rows changed or removed" must be 0 for every table.
-- Set the two names below. Uses only SQL and PL/SQL built-ins (no DBMS_CRYPTO).
set serveroutput on size unlimited
define src = WKSP_HOSTSIM3
define snap = PRESNAP3

-- Part 1 (before): copy every table
declare n number := 0;
begin
  select count(*) into n from dba_users where username = '&snap';
  if n = 0 then execute immediate 'create user &snap no authentication default tablespace USERS quota unlimited on USERS'; end if;
  n := 0;
  for t in (select table_name from dba_tables where owner = '&src' and table_name not like 'DR$%' and nvl(temporary,'N') = 'N' and iot_type is null order by 1) loop
    execute immediate 'create table &snap."' || t.table_name || '" as select * from &src."' || t.table_name || '"';
    n := n + 1;
  end loop;
  dbms_output.put_line('copied tables: ' || n);
end;
/

-- Part 2 (after): compare
declare
  l_cols varchar2(32767); l_gone number; l_new number; l_b number; l_a number; t_same number := 0;
begin
  for t in (select table_name from dba_tables where owner = '&snap' order by 1) loop
    l_cols := null;
    for c in (select b.column_name, b.data_type from dba_tab_columns b join dba_tab_columns a
                on a.owner = '&src' and a.table_name = b.table_name and a.column_name = b.column_name
               where b.owner = '&snap' and b.table_name = t.table_name and b.data_type not in ('BLOB','LONG','LONG RAW','BFILE') order by b.column_id) loop
      l_cols := l_cols || case when l_cols is not null then ',' end ||
        case when c.data_type in ('CLOB','NCLOB') then 'dbms_lob.getlength("' || c.column_name || '"),dbms_lob.substr("' || c.column_name || '",2000,1)'
             when c.data_type = 'JSON' then 'json_serialize("' || c.column_name || '")' else '"' || c.column_name || '"' end;
    end loop;
    execute immediate 'select count(*) from (select ' || l_cols || ' from &snap."' || t.table_name || '" minus select ' || l_cols || ' from &src."' || t.table_name || '")' into l_gone;
    execute immediate 'select count(*) from (select ' || l_cols || ' from &src."' || t.table_name || '" minus select ' || l_cols || ' from &snap."' || t.table_name || '")' into l_new;
    execute immediate 'select count(*) from &snap."' || t.table_name || '"' into l_b;
    execute immediate 'select count(*) from &src."' || t.table_name || '"' into l_a;
    if l_gone + l_new = 0 and l_a = l_b then t_same := t_same + 1;
    else dbms_output.put_line(rpad(t.table_name, 28) || ' rows ' || l_b || ' -> ' || l_a || '; existing rows changed or removed: ' || l_gone || '; rows added: ' || l_new);
    end if;
  end loop;
  dbms_output.put_line('tables with identical rows (pre-existing columns): ' || t_same);
end;
/
