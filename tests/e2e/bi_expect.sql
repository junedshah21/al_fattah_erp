-- Expected table totals for tests/e2e/t_bi.js (read-only). Prints one line per table: BI_EXPECT "<key>":<total>
-- (the caller joins them into a JSON object; short lines survive any SQL*Plus line width).
-- Replace the placeholders __SALES_CO__, __PURCHASE_CO__ and __FINANCE_CO__ with company codes before running.
set serveroutput on feedback off
declare
  function total(p_sets varchar2, p_code varchar2) return number is
    c sys_refcursor; lbl varchar2(400); val number; lnk varchar2(4000); t number := 0; co number;
  begin
    select company_id into co from AFD_SAAS_COMPANIES where company_code = p_code;
    for s in (select column_value ds from table(apex_string.split(p_sets, ','))) loop
      open c for AFD_BI.dataset_sql(s.ds, 'X') using co;
      loop fetch c into lbl, val, lnk; exit when c%notfound; t := t + round(val, 2); end loop;
      close c;
    end loop;
    return t;
  end;
  procedure add(p_key varchar2, p_sets varchar2, p_code varchar2) is
  begin
    dbms_output.put_line('BI_EXPECT "' || p_key || '":' || to_char(total(p_sets, p_code), 'TM9', 'nls_numeric_characters=.,'));
  end;
begin
  AFD_CORE.set_test_user('AFERP_DEV_OWNER');
  add('60100:__SALES_CO__:monthly', 'SALES_MONTHLY', '__SALES_CO__');
  add('60100:__SALES_CO__:customers', 'TOP_CUSTOMERS', '__SALES_CO__');
  add('60200:__PURCHASE_CO__:monthly', 'PURCHASE_MONTHLY', '__PURCHASE_CO__');
  add('60200:__PURCHASE_CO__:suppliers', 'TOP_SUPPLIERS', '__PURCHASE_CO__');
  add('60300:__PURCHASE_CO__:warehouses', 'STOCK_BY_WAREHOUSE', '__PURCHASE_CO__');
  add('60300:__PURCHASE_CO__:categories', 'STOCK_BY_CATEGORY', '__PURCHASE_CO__');
  add('60400:__FINANCE_CO__:monthly', 'FIN_INCOME,FIN_EXPENSE', '__FINANCE_CO__');
  add('60000:__FINANCE_CO__:finance', 'FIN_INCOME,FIN_EXPENSE', '__FINANCE_CO__');
  add('60100:__SALES_CO__:funnel', 'SALES_FUNNEL', '__SALES_CO__');
  add('60200:__PURCHASE_CO__:funnel', 'PURCHASE_FUNNEL', '__PURCHASE_CO__');
  add('60300:__PURCHASE_CO__:movement', 'STOCK_IN,STOCK_OUT', '__PURCHASE_CO__');
  add('60400:__FINANCE_CO__:receivables', 'FIN_AR_AGEING', '__FINANCE_CO__');
  add('60400:__FINANCE_CO__:payables', 'FIN_AP_AGEING', '__FINANCE_CO__');
end;
/
