-- B80: Business Intelligence metric reconciliation tests (ERP-DEV-2.0, phase G). Read-only; changes nothing.
-- For every company the test user can see, each metric of AFD_BI is recomputed independently from the module tables
-- (definitions: docs/analytics/METRIC_DEFINITIONS.md) and compared; the chart datasets are reconciled with the metrics
-- and with the ledger; the table view of a chart is compared with its dataset; a user without access sees nothing.
-- Prints PASS / FAIL lines and a summary. Run in the application schema.
set serveroutput on size unlimited feedback off
declare
  n_pass pls_integer := 0; n_fail pls_integer := 0;
  d date := trunc(sysdate); m date := trunc(sysdate, 'MM'); y date; v number; e number; t clob; k pls_integer; s varchar2(30);
  c sys_refcursor; lbl varchar2(400); val number; tot number;
  procedure ok(p_name varchar2, p_cond boolean, p_detail varchar2 default null) is
  begin
    if p_cond then n_pass := n_pass + 1;
    else n_fail := n_fail + 1; dbms_output.put_line('FAIL ' || p_name || case when p_detail is not null then ' :: ' || p_detail end);
    end if;
  end;
  function same(a number, b number) return boolean is begin return (a is null and b is null) or abs(a - b) < 0.005; end;
  function cnt(p_sql varchar2, p_co number) return number is r number; begin execute immediate p_sql into r using p_co; return r; end;
begin
  AFD_CORE.set_test_user('AFERP_DEV_OWNER');
  for co in (select company_id, company_code, sales_flag, purchase_flag, inventory_flag, finance_flag from AFD_BI_COMPANIES_V) loop
    y := AFD_BI.fy_start(co.company_id, d);
    dbms_output.put_line('INFO ' || co.company_code || ' modules S/P/I/F=' || co.sales_flag || co.purchase_flag || co.inventory_flag || co.finance_flag
      || ' sales FYTD=' || AFD_BI.metric('SAL_INVOICED_FYTD', co.company_id) || ' open POs=' || AFD_BI.metric('PUR_OPEN_ORDERS', co.company_id)
      || ' stock=' || AFD_BI.metric('INV_STOCK_VALUE', co.company_id) || ' cash=' || AFD_BI.metric('FIN_CASH', co.company_id)
      || ' profit FYTD=' || AFD_BI.metric('FIN_PROFIT_FYTD', co.company_id));
    -- Sales
    if co.sales_flag = 'Y' then
      select nvl(sum(total_amount_base), 0) into e from AFD_SAL_INVOICES where company_id = co.company_id and doc_status = 'POSTED' and invoice_date between m and d;
      ok(co.company_code || ' SAL_INVOICED_MTD', same(AFD_BI.metric('SAL_INVOICED_MTD', co.company_id), e));
      select nvl(sum(total_amount_base), 0) into e from AFD_SAL_INVOICES where company_id = co.company_id and doc_status = 'POSTED' and invoice_date between y and d;
      ok(co.company_code || ' SAL_INVOICED_FYTD', same(AFD_BI.metric('SAL_INVOICED_FYTD', co.company_id), e));
      select nvl(sum(total_amount_base), 0) into e from AFD_SAL_ORDERS where company_id = co.company_id and doc_status in ('CONFIRMED','PARTIALLY_DISPATCHED');
      ok(co.company_code || ' SAL_OPEN_ORDERS', same(AFD_BI.metric('SAL_OPEN_ORDERS', co.company_id), e));
      select count(*) into e from AFD_SAL_ORDERS where company_id = co.company_id and doc_status = 'SUBMITTED';
      ok(co.company_code || ' SAL_ORDERS_TO_APPROVE', same(AFD_BI.metric('SAL_ORDERS_TO_APPROVE', co.company_id), e));
      -- the 12-month chart: the current month's bar equals the month-to-date metric; the total equals the posted invoices of the 12 months
      tot := 0; k := 0;
      open c for AFD_BI.dataset_sql('SALES_MONTHLY', 'X') using co.company_id;
      loop fetch c into lbl, val; exit when c%notfound; k := k + 1; tot := tot + val;
        if lbl = to_char(m, 'Mon YYYY') then ok(co.company_code || ' sales chart current month = MTD', same(val, AFD_BI.metric('SAL_INVOICED_MTD', co.company_id))); end if;
      end loop; close c;
      ok(co.company_code || ' sales chart has 12 months', k = 12, k);
      select nvl(sum(total_amount_base), 0) into e from AFD_SAL_INVOICES
       where company_id = co.company_id and doc_status = 'POSTED' and invoice_date >= add_months(m, -11) and invoice_date < add_months(m, 1);
      ok(co.company_code || ' sales chart total', same(tot, e), tot || ' vs ' || e);
    else
      ok(co.company_code || ' no Sales metric without Sales access', AFD_BI.metric('SAL_INVOICED_MTD', co.company_id) is null);
    end if;
    -- Purchase
    if co.purchase_flag = 'Y' then
      select nvl(sum(total_amount_base), 0) into e from AFD_PUR_ORDERS where company_id = co.company_id
         and doc_status in ('APPROVED','ISSUED','AMENDMENT','AMEND_SUBMITTED') ;
      ok(co.company_code || ' PUR_OPEN_ORDERS', same(AFD_BI.metric('PUR_OPEN_ORDERS', co.company_id), e));
      select count(*) into e from AFD_PUR_REQUISITIONS where company_id = co.company_id and doc_status = 'SUBMITTED';
      ok(co.company_code || ' PUR_REQS_TO_APPROVE', same(AFD_BI.metric('PUR_REQS_TO_APPROVE', co.company_id), e));
      select count(*) into e from AFD_PUR_INVOICES where company_id = co.company_id and doc_status in ('EXCEPTION','ON_HOLD');
      ok(co.company_code || ' PUR_INVOICE_EXCEPTIONS', same(AFD_BI.metric('PUR_INVOICE_EXCEPTIONS', co.company_id), e));
      tot := 0;
      open c for AFD_BI.dataset_sql('PURCHASE_MONTHLY', 'X') using co.company_id;
      loop fetch c into lbl, val; exit when c%notfound; tot := tot + val;
        if lbl = to_char(m, 'Mon YYYY') then ok(co.company_code || ' purchase chart current month = MTD', same(val, AFD_BI.metric('PUR_ORDERED_MTD', co.company_id))); end if;
      end loop; close c;
      select nvl(sum(total_amount_base), 0) into e from AFD_PUR_ORDERS where company_id = co.company_id
         and doc_status in ('APPROVED','ISSUED','AMENDMENT','AMEND_SUBMITTED','CLOSED') and po_date >= add_months(m, -11) and po_date < add_months(m, 1);
      ok(co.company_code || ' purchase chart total', same(tot, e), tot || ' vs ' || e);
    end if;
    -- Inventory: the warehouse and category charts add up to the stock value (when ten or fewer bars)
    if co.inventory_flag = 'Y' then
      select nvl(sum(stock_value), 0), count(distinct case when on_hand_qty > 0 then item_id end) into e, k from AFD_INV_VALUATION_V where company_id = co.company_id;
      ok(co.company_code || ' INV_STOCK_VALUE', same(AFD_BI.metric('INV_STOCK_VALUE', co.company_id), e));
      ok(co.company_code || ' INV_ITEMS_IN_STOCK', same(AFD_BI.metric('INV_ITEMS_IN_STOCK', co.company_id), k));
      for ds in (select column_value code from table(apex_t_varchar2('STOCK_BY_WAREHOUSE', 'STOCK_BY_CATEGORY'))) loop
        tot := 0; k := 0;
        open c for AFD_BI.dataset_sql(ds.code, 'X') using co.company_id;
        loop fetch c into lbl, val; exit when c%notfound; tot := tot + val; k := k + 1; end loop; close c;
        if k < 10 then ok(co.company_code || ' ' || ds.code || ' adds up to the stock value', same(tot, e), tot || ' vs ' || e); end if;
      end loop;
    end if;
    -- Finance (active companies only)
    s := null;
    if co.finance_flag = 'Y' then select max(finance_status) into s from AFD_FIN_MY_COMPANIES_V where company_id = co.company_id; end if;
    if nvl(s, 'X') = 'ACTIVE' then
      select nvl(sum(l.debit_base - l.credit_base), 0) into e from AFD_FIN_LEDGER_V l join AFD_ACCOUNT_REFS a on a.account_ref_id = l.account_ref_id
       where l.company_id = co.company_id and (a.control_type in ('BANK','CASH') or a.cash_flow_category = 'CASH') and l.journal_date <= d;
      ok(co.company_code || ' FIN_CASH = ledger of bank and cash accounts', same(AFD_BI.metric('FIN_CASH', co.company_id), e), AFD_BI.metric('FIN_CASH', co.company_id) || ' vs ' || e);
      select nvl(sum(open_amount_base), 0) into e from AFD_FIN_OPEN_ITEMS where company_id = co.company_id and party_type = 'CUSTOMER' and item_status in ('OPEN','PARTIAL');
      ok(co.company_code || ' FIN_RECEIVABLES', same(AFD_BI.metric('FIN_RECEIVABLES', co.company_id), e));
      select nvl(sum(open_amount_base), 0) into e from AFD_FIN_OPEN_ITEMS where company_id = co.company_id and party_type = 'SUPPLIER' and item_status in ('OPEN','PARTIAL');
      ok(co.company_code || ' FIN_PAYABLES (V3: positive = owed)', same(AFD_BI.metric('FIN_PAYABLES', co.company_id), e));
      -- profit of the year = income less expenses of the monthly chart within the year (closing journals excluded)
      select nvl(sum(income_base - expense_base), 0) into e from AFD_BI_FINANCE_MONTHLY_V where company_id = co.company_id and month_start between trunc(y, 'MM') and m;
      ok(co.company_code || ' FIN_PROFIT_FYTD = monthly chart within the year', same(AFD_BI.metric('FIN_PROFIT_FYTD', co.company_id), e)
         or y <> trunc(y, 'MM'), AFD_BI.metric('FIN_PROFIT_FYTD', co.company_id) || ' vs ' || e);
      -- the table view of the income/expense chart shows the same numbers as the datasets
      t := AFD_BI.table_html('FIN_INCOME,FIN_EXPENSE', 'Income,Expenses', co.company_id, 'Month');
      tot := 0;
      for ds in (select column_value code from table(apex_t_varchar2('FIN_INCOME', 'FIN_EXPENSE'))) loop
        open c for AFD_BI.dataset_sql(ds.code, 'X') using co.company_id;
        loop fetch c into lbl, val; exit when c%notfound; tot := tot + val; end loop; close c;
      end loop;
      e := 0;
      for r in (select to_number(replace(regexp_substr(t, '<td class="af-num">([^<]*)</td>', 1, level, null, 1), ','), '999999999999990.00') x
                  from dual connect by level <= regexp_count(t, '<td class="af-num">')) loop
        e := e + nvl(r.x, 0);
      end loop;
      ok(co.company_code || ' finance table = datasets', same(tot, e), tot || ' vs ' || e);
    elsif co.finance_flag = 'Y' then
      ok(co.company_code || ' no Finance metric before activation', AFD_BI.metric('FIN_CASH', co.company_id) is null);
    end if;
  end loop;
  -- isolation: an unknown user sees no company and no metric
  select min(company_id) into k from AFD_SAAS_COMPANIES;
  AFD_CORE.set_test_user('AF_BI_NOBODY');
  select count(*) into v from AFD_BI_COMPANIES_V;
  ok('isolation: unknown user sees no company', v = 0, v);
  ok('isolation: unknown user gets no metric', AFD_BI.metric('SAL_INVOICED_MTD', k) is null and AFD_BI.metric('INV_STOCK_VALUE', k) is null);
  ok('isolation: unknown user gets no key figures', AFD_BI.kpis_html(k) like '%not available%');
  ok('isolation: unknown user gets no table view', AFD_BI.table_html('SALES_MONTHLY', 'Invoiced', k, 'Month') is null);
  AFD_CORE.set_test_user('AFERP_DEV_OWNER');
  -- dataset SQL only accepts a simple item name
  begin
    t := AFD_BI.dataset_sql('SALES_MONTHLY', 'X or 1=1');
    ok('dataset item name is checked', false);
  exception when others then ok('dataset item name is checked', true);
  end;
  ok('unknown dataset gives no SQL', AFD_BI.dataset_sql('NOPE', 'X') is null);
  ok('metric catalogue lists 15 metrics', regexp_count(AFD_BI.catalog_html, '<tr><td>') = 15);
  dbms_output.put_line('B80 SUMMARY: ' || n_pass || ' passed, ' || n_fail || ' failed');
end;
/
