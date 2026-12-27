-- purpose: Business Intelligence (ERP-DEV-2.0): read-only metrics, chart views and the Executive Dashboard tiles.
-- Every metric is defined in docs/analytics/METRIC_DEFINITIONS.md and reads the module's own tables. A metric of a
-- module is shown only for companies the user can see in that module (the module's *_MY_COMPANIES_V view), so the
-- dashboard never shows more than the module pages. Nothing here writes data.
create or replace package AFD_BI authid definer as
  -- Value of one metric in the company's base currency (counts are plain numbers); null when the user cannot see the
  -- module of that metric in that company, or when the metric does not apply (Finance metrics before activation).
  function metric(p_code in varchar2, p_company_id in number, p_as_of in date default null) return number;
  -- 'Y' when the user can see the module in the company.
  function can_see(p_module in varchar2, p_company_id in number) return varchar2;
  -- 'Y' when the user can see Finance in the company and Finance is active there.
  function finance_active(p_company_id in number) return varchar2;
  -- First day of the financial year containing the date (company calendar; calendar year when none is defined).
  function fy_start(p_company_id in number, p_as_of in date) return date;
  function kpis_html(p_company_id in number, p_modules in varchar2 default 'SALES,PURCHASE,INVENTORY,FINANCE') return clob;
  function catalog_html return clob;
  function overview_html(p_company_id in number) return clob;   -- Configuration overview (master data counts)
  -- SQL of one chart dataset (columns LABEL, VALUE and LINK, the drill-down URL); the company is the bind variable :<p_item>, used once. The chart
  -- series and the table view under the chart run the same text, so the two always agree.
  function dataset_sql(p_dataset in varchar2, p_item in varchar2) return varchar2;
  -- Drill-down URL of a chart point or table row (with the session checksum the target page requires); null
  -- outside an APEX session.
  function link(p_page in number, p_items in varchar2 default null, p_values in varchar2 default null) return varchar2;
  -- 'Y' for datasets that count documents (formatted as whole numbers, without a currency).
  function is_count(p_dataset in varchar2) return varchar2;
  -- Table view of one or more datasets with the same labels (e.g. income and expenses per month), in base currency.
  function table_html(p_datasets in varchar2, p_headers in varchar2, p_company_id in number, p_label_header in varchar2) return clob;
end AFD_BI;
/
create or replace view AFD_BI_COMPANIES_V as
select c.company_id, c.company_code, c.legal_name, c.base_currency,
       case when c.company_id in (select company_id from AFD_SAL_MY_COMPANIES_V) then 'Y' else 'N' end sales_flag,
       case when c.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V) then 'Y' else 'N' end purchase_flag,
       case when c.company_id in (select company_id from AFD_INV_MY_COMPANIES_V) then 'Y' else 'N' end inventory_flag,
       case when c.company_id in (select company_id from AFD_FIN_MY_COMPANIES_V) then 'Y' else 'N' end finance_flag
  from AFD_SAAS_COMPANIES c
 where c.company_id in (select company_id from AFD_SAL_MY_COMPANIES_V union select company_id from AFD_PUR_MY_COMPANIES_V
                        union select company_id from AFD_INV_MY_COMPANIES_V union select company_id from AFD_FIN_MY_COMPANIES_V)
/
-- Posted sales invoices per month (base currency).
create or replace view AFD_BI_SALES_MONTHLY_V as
select i.company_id, trunc(i.invoice_date, 'MM') month_start, to_char(trunc(i.invoice_date, 'MM'), 'Mon YYYY') month_label,
       sum(i.total_amount_base) invoiced_base, sum(i.taxable_amount * i.exchange_rate) taxable_base, count(*) invoice_count
  from AFD_SAL_INVOICES i
 where i.doc_status = 'POSTED' and i.company_id in (select company_id from AFD_SAL_MY_COMPANIES_V)
 group by i.company_id, trunc(i.invoice_date, 'MM')
/
create or replace view AFD_BI_TOP_CUSTOMERS_V as
select i.company_id, c.customer_id, c.legal_name customer_name, sum(i.total_amount_base) invoiced_base, count(*) invoice_count,
       max(i.invoice_date) last_invoice_date
  from AFD_SAL_INVOICES i join AFD_SAL_CUSTOMERS c on c.customer_id = i.customer_id
 where i.doc_status = 'POSTED' and i.invoice_date >= add_months(trunc(sysdate, 'MM'), -11)
   and i.company_id in (select company_id from AFD_SAL_MY_COMPANIES_V)
 group by i.company_id, c.customer_id, c.legal_name
/
-- Purchase orders committed (approved or issued, including later closed or amended ones) per month of the order date.
create or replace view AFD_BI_PURCHASE_MONTHLY_V as
select o.company_id, trunc(o.po_date, 'MM') month_start, to_char(trunc(o.po_date, 'MM'), 'Mon YYYY') month_label,
       sum(o.total_amount_base) ordered_base, count(*) po_count
  from AFD_PUR_ORDERS o
 where o.doc_status in ('APPROVED','ISSUED','AMENDMENT','AMEND_SUBMITTED','CLOSED')
   and o.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)
 group by o.company_id, trunc(o.po_date, 'MM')
/
create or replace view AFD_BI_TOP_SUPPLIERS_V as
select o.company_id, s.supplier_id, s.legal_name supplier_name, sum(o.total_amount_base) ordered_base, count(*) po_count,
       max(o.po_date) last_po_date
  from AFD_PUR_ORDERS o join AFD_PUR_SUPPLIERS s on s.supplier_id = o.supplier_id
 where o.doc_status in ('APPROVED','ISSUED','AMENDMENT','AMEND_SUBMITTED','CLOSED') and o.po_date >= add_months(trunc(sysdate, 'MM'), -11)
   and o.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)
 group by o.company_id, s.supplier_id, s.legal_name
/
create or replace view AFD_BI_STOCK_V as
select v.company_id, v.warehouse_id, v.warehouse_code, v.category_name, sum(v.stock_value) stock_value, sum(v.on_hand_qty) on_hand_qty,
       count(distinct case when v.on_hand_qty > 0 then v.item_id end) items_in_stock
  from AFD_INV_VALUATION_V v
 where v.company_id in (select company_id from AFD_INV_MY_COMPANIES_V)
 group by v.company_id, v.warehouse_id, v.warehouse_code, v.category_name
/
-- Stock received and issued per month at the Inventory costing (base currency). Movements inside the company
-- (moves, transfers, transit, status changes) and opening stock are left out; reversals count in their direction.
create or replace view AFD_BI_STOCK_MONTHLY_V as
select l.company_id, trunc(l.posting_date, 'MM') month_start,
       sum(case when l.value_base > 0 then l.value_base else 0 end) in_base,
       sum(case when l.value_base < 0 then -l.value_base else 0 end) out_base
  from AFD_INV_LEDGER l
 where l.movement_type not in ('OPENING','MOVE_IN','MOVE_OUT','TRANSFER_IN','TRANSFER_OUT','TRANSIT_IN','TRANSIT_OUT','STATUS_IN','STATUS_OUT')
   and l.company_id in (select company_id from AFD_INV_MY_COMPANIES_V)
 group by l.company_id, trunc(l.posting_date, 'MM')
/
-- Open receivables (CUSTOMER) and payables (SUPPLIER) by days past due today, Finance-active companies; the sum of all
-- buckets equals FIN_RECEIVABLES / FIN_PAYABLES.
create or replace view AFD_BI_AGEING_V as
select o.company_id, o.party_type,
       case when o.due_date is null or o.due_date >= trunc(sysdate) then 1
            when trunc(sysdate) - o.due_date <= 30 then 2
            when trunc(sysdate) - o.due_date <= 60 then 3
            when trunc(sysdate) - o.due_date <= 90 then 4 else 5 end bucket,
       sum(o.open_amount_base) open_base, count(*) item_count
  from AFD_FIN_OPEN_ITEMS o
 where o.item_status in ('OPEN','PARTIAL')
   and o.company_id in (select company_id from AFD_FIN_MY_COMPANIES_V where finance_status = 'ACTIVE')
 group by o.company_id, o.party_type,
       case when o.due_date is null or o.due_date >= trunc(sysdate) then 1
            when trunc(sysdate) - o.due_date <= 30 then 2
            when trunc(sysdate) - o.due_date <= 60 then 3
            when trunc(sysdate) - o.due_date <= 90 then 4 else 5 end
/
-- Revenue and expenses per month from posted journals (year-end closing journals excluded), Finance-active companies.
create or replace view AFD_BI_FINANCE_MONTHLY_V as
select l.company_id, trunc(l.journal_date, 'MM') month_start, to_char(trunc(l.journal_date, 'MM'), 'Mon YYYY') month_label,
       sum(case when a.account_type in ('REVENUE','OTHER_INCOME') then l.credit_base - l.debit_base else 0 end) income_base,
       sum(case when a.account_type in ('COGS','EXPENSE','OTHER_EXPENSE') then l.debit_base - l.credit_base else 0 end) expense_base
  from AFD_FIN_LEDGER_V l join AFD_ACCOUNT_REFS a on a.account_ref_id = l.account_ref_id
 where l.journal_type <> 'CLOSING' and a.account_type in ('REVENUE','OTHER_INCOME','COGS','EXPENSE','OTHER_EXPENSE')
   and l.company_id in (select company_id from AFD_FIN_MY_COMPANIES_V where finance_status = 'ACTIVE')
 group by l.company_id, trunc(l.journal_date, 'MM')
/
create or replace package body AFD_BI as

  ---------------------------------------------------------------- metric catalogue (docs/analytics/METRIC_DEFINITIONS.md)
  type t_def is record (code varchar2(30), module varchar2(12), label varchar2(80), kind varchar2(6), page number, definition varchar2(600));
  type t_defs is table of t_def;

  function defs return t_defs is
    l t_defs := t_defs();
    procedure add(c varchar2, m varchar2, lbl varchar2, k varchar2, pg number, def varchar2) is
    begin l.extend; l(l.count).code := c; l(l.count).module := m; l(l.count).label := lbl; l(l.count).kind := k;
          l(l.count).page := pg; l(l.count).definition := def; end;
  begin
    add('SAL_INVOICED_MTD', 'SALES', 'Invoiced this month', 'AMOUNT', 60100,
        'Total (incl. tax) of posted sales invoices dated from the 1st of the month to today, in base currency. Credit notes are not deducted.');
    add('SAL_INVOICED_FYTD', 'SALES', 'Invoiced this financial year', 'AMOUNT', 60100,
        'Total of posted sales invoices from the start of the financial year to today, in base currency.');
    add('SAL_OPEN_ORDERS', 'SALES', 'Confirmed orders not fully dispatched', 'AMOUNT', 60100,
        'Full value of sales orders in status Confirmed or Partially dispatched, in base currency.');
    add('SAL_ORDERS_TO_APPROVE', 'SALES', 'Sales orders waiting for approval', 'COUNT', 60100, 'Sales orders in status Submitted.');
    add('SAL_INVOICES_OPEN', 'SALES', 'Invoiced amount not yet settled', 'AMOUNT', 60100,
        'Open invoiced amount of posted sales invoices (as tracked by Sales), in base currency.');
    add('PUR_ORDERED_MTD', 'PURCHASE', 'Ordered this month', 'AMOUNT', 60200,
        'Total of purchase orders approved or issued (including later amended or closed) dated this month, in base currency.');
    add('PUR_OPEN_ORDERS', 'PURCHASE', 'Open purchase orders', 'AMOUNT', 60200,
        'Total of purchase orders in status Approved, Issued or under amendment, in base currency.');
    add('PUR_REQS_TO_APPROVE', 'PURCHASE', 'Requisitions waiting for approval', 'COUNT', 60200, 'Purchase requisitions in status Submitted.');
    add('PUR_INVOICE_EXCEPTIONS', 'PURCHASE', 'Supplier invoices with exceptions', 'COUNT', 60200,
        'Supplier invoices in status Exception or On hold (matching differences to resolve).');
    add('INV_STOCK_VALUE', 'INVENTORY', 'Stock value', 'AMOUNT', 60300,
        'Value of stock on hand and in transit at the Inventory costing of each item, in base currency.');
    add('INV_ITEMS_IN_STOCK', 'INVENTORY', 'Items in stock', 'COUNT', 60300, 'Distinct items with a positive quantity on hand.');
    add('FIN_CASH', 'FINANCE', 'Cash and bank', 'AMOUNT', 60400,
        'Ledger balance of the bank and cash accounts at today (posted journals). Only when Finance is active.');
    add('FIN_RECEIVABLES', 'FINANCE', 'Receivables open', 'AMOUNT', 60400,
        'Open customer items in the Finance subledger: positive = owed by customers; receipts on account reduce it (rule V3).');
    add('FIN_PAYABLES', 'FINANCE', 'Payables open', 'AMOUNT', 60400,
        'Open supplier items in the Finance subledger: positive = owed to suppliers; advances paid reduce it (rule V3).');
    add('FIN_PROFIT_FYTD', 'FINANCE', 'Profit this financial year', 'AMOUNT', 60400,
        'Revenue and other income less cost of sales and expenses of posted journals from the start of the financial year, year-end closing journals excluded.');
    return l;
  end;


  function can_see(p_module in varchar2, p_company_id in number) return varchar2 is
    n pls_integer;
  begin
    if p_company_id is null then return 'N'; end if;
    case upper(p_module)
      when 'SALES' then select count(*) into n from AFD_SAL_MY_COMPANIES_V where company_id = p_company_id;
      when 'PURCHASE' then select count(*) into n from AFD_PUR_MY_COMPANIES_V where company_id = p_company_id;
      when 'INVENTORY' then select count(*) into n from AFD_INV_MY_COMPANIES_V where company_id = p_company_id;
      when 'FINANCE' then select count(*) into n from AFD_FIN_MY_COMPANIES_V where company_id = p_company_id;
      else n := 0;
    end case;
    return case when n > 0 then 'Y' else 'N' end;
  end;

  function finance_active(p_company_id in number) return varchar2 is
    s varchar2(30);
  begin
    select max(finance_status) into s from AFD_FIN_MY_COMPANIES_V where company_id = p_company_id;
    return case when s = 'ACTIVE' then 'Y' else 'N' end;
  end;

  function fy_start(p_company_id in number, p_as_of in date) return date is
    d date;
  begin
    select max(start_date) into d from AFD_CFG_FINANCIAL_YEARS
     where company_id = p_company_id and trunc(p_as_of) between start_date and end_date;
    return nvl(d, trunc(p_as_of, 'YYYY'));
  end;

  function module_of(p_code in varchar2) return varchar2 is
  begin
    return case substr(p_code, 1, 3) when 'SAL' then 'SALES' when 'PUR' then 'PURCHASE' when 'INV' then 'INVENTORY' when 'FIN' then 'FINANCE' end;
  end;

  function metric(p_code in varchar2, p_company_id in number, p_as_of in date default null) return number is
    d date := trunc(nvl(p_as_of, sysdate)); m date; y date; r number; l_status varchar2(30);
  begin
    if module_of(p_code) is null or can_see(module_of(p_code), p_company_id) = 'N' then return null; end if;
    m := trunc(d, 'MM'); y := fy_start(p_company_id, d);
    case p_code
      when 'SAL_INVOICED_MTD' then
        select nvl(sum(total_amount_base), 0) into r from AFD_SAL_INVOICES
         where company_id = p_company_id and doc_status = 'POSTED' and invoice_date between m and d;
      when 'SAL_INVOICED_FYTD' then
        select nvl(sum(total_amount_base), 0) into r from AFD_SAL_INVOICES
         where company_id = p_company_id and doc_status = 'POSTED' and invoice_date between y and d;
      when 'SAL_OPEN_ORDERS' then
        select nvl(sum(total_amount_base), 0) into r from AFD_SAL_ORDERS
         where company_id = p_company_id and doc_status in ('CONFIRMED','PARTIALLY_DISPATCHED');
      when 'SAL_ORDERS_TO_APPROVE' then
        select count(*) into r from AFD_SAL_ORDERS where company_id = p_company_id and doc_status = 'SUBMITTED';
      when 'SAL_INVOICES_OPEN' then
        select nvl(sum(open_invoiced_amount * exchange_rate), 0) into r from AFD_SAL_INVOICES_V
         where company_id = p_company_id and doc_status = 'POSTED';
      when 'PUR_ORDERED_MTD' then
        select nvl(sum(total_amount_base), 0) into r from AFD_PUR_ORDERS
         where company_id = p_company_id and doc_status in ('APPROVED','ISSUED','AMENDMENT','AMEND_SUBMITTED','CLOSED') and po_date between m and d;
      when 'PUR_OPEN_ORDERS' then
        select nvl(sum(total_amount_base), 0) into r from AFD_PUR_ORDERS
         where company_id = p_company_id and doc_status in ('APPROVED','ISSUED','AMENDMENT','AMEND_SUBMITTED');
      when 'PUR_REQS_TO_APPROVE' then
        select count(*) into r from AFD_PUR_REQUISITIONS where company_id = p_company_id and doc_status = 'SUBMITTED';
      when 'PUR_INVOICE_EXCEPTIONS' then
        select count(*) into r from AFD_PUR_INVOICES where company_id = p_company_id and doc_status in ('EXCEPTION','ON_HOLD');
      when 'INV_STOCK_VALUE' then
        select nvl(sum(stock_value), 0) into r from AFD_INV_VALUATION_V where company_id = p_company_id;
      when 'INV_ITEMS_IN_STOCK' then
        select count(distinct item_id) into r from AFD_INV_VALUATION_V where company_id = p_company_id and on_hand_qty > 0;
      else
        -- Finance metrics apply once Finance is active in the company.
        select max(finance_status) into l_status from AFD_FIN_MY_COMPANIES_V where company_id = p_company_id;
        if nvl(l_status, 'SETUP') <> 'ACTIVE' then return null; end if;
        case p_code
          when 'FIN_CASH' then r := AFD_FIN_UI.cash_balance(p_company_id, d);
          when 'FIN_RECEIVABLES' then
            select nvl(sum(open_amount_base), 0) into r from AFD_FIN_OPEN_ITEMS
             where company_id = p_company_id and party_type = 'CUSTOMER' and item_status in ('OPEN','PARTIAL');
          when 'FIN_PAYABLES' then
            select nvl(sum(open_amount_base), 0) into r from AFD_FIN_OPEN_ITEMS
             where company_id = p_company_id and party_type = 'SUPPLIER' and item_status in ('OPEN','PARTIAL');
          when 'FIN_PROFIT_FYTD' then r := AFD_FIN_UI.pl_net(p_company_id, y, d);
          else return null;
        end case;
    end case;
    return r;
  end;

  function fmt(p_value in number, p_kind in varchar2, p_currency in varchar2) return varchar2 is
  begin
    if p_value is null then return '-'; end if;
    return case when p_kind = 'COUNT' then to_char(p_value, 'FM999G999G990')
                else p_currency || ' ' || to_char(p_value, 'FM999G999G999G990D00') end;
  end;

  function kpis_html(p_company_id in number, p_modules in varchar2 default 'SALES,PURCHASE,INVENTORY,FINANCE') return clob is
    l clob; l_cur varchar2(3); l_mod varchar2(12); v number; d t_defs := defs; l_any boolean := false; l_fin varchar2(30);
  begin
    if p_company_id is null then return '<p class="af-muted">Choose a company.</p>'; end if;
    select max(base_currency) into l_cur from AFD_BI_COMPANIES_V where company_id = p_company_id;
    if l_cur is null then return '<p class="af-muted">This company is not available to you.</p>'; end if;
    for i in 1 .. d.count loop
      if instr(',' || p_modules || ',', ',' || d(i).module || ',') > 0 and can_see(d(i).module, p_company_id) = 'Y' then
        if l_mod is null or l_mod <> d(i).module then
          l := l || case when l_mod is not null then '</div></section>' end
                 || '<section class="af-bi-group"><h2>' || initcap(d(i).module) || '</h2><div class="af-kpis">';
          l_mod := d(i).module;
          if d(i).module = 'FINANCE' then
            select max(finance_status) into l_fin from AFD_FIN_MY_COMPANIES_V where company_id = p_company_id;
            if nvl(l_fin, 'SETUP') <> 'ACTIVE' then
              l := l || '<p class="af-muted">Finance is not active in this company yet; ledger figures appear after activation.</p>';
            end if;
          end if;
        end if;
        v := metric(d(i).code, p_company_id);
        if v is not null or d(i).module <> 'FINANCE' then
          l_any := true;
          l := l || '<a class="af-kpi" href="' || apex_escape.html_attribute(apex_page.get_url(p_page => d(i).page, p_items => 'P' || d(i).page || '_COMPANY_ID',
                                                                                                   p_values => p_company_id))
                 || '" title="' || apex_escape.html_attribute(d(i).definition) || '"><div><span class="af-kpi__label">' || apex_escape.html(d(i).label)
                 || '</span><strong class="af-kpi__value">' || apex_escape.html(fmt(v, d(i).kind, l_cur)) || '</strong></div></a>';
        end if;
      end if;
    end loop;
    if l_mod is not null then l := l || '</div></section>'; end if;
    return case when l_any or l_mod is not null then l else '<p class="af-muted">You have no access to these modules in this company.</p>' end;
  end;

  function catalog_html return clob is
    l clob := '<table class="af-fin-table"><thead><tr><th>Module</th><th>Metric</th><th>Code</th><th>Definition</th></tr></thead><tbody>';
    d t_defs := defs;
  begin
    for i in 1 .. d.count loop
      l := l || '<tr><td>' || initcap(d(i).module) || '</td><td>' || apex_escape.html(d(i).label) || '</td><td><code>' || d(i).code
             || '</code></td><td>' || apex_escape.html(d(i).definition) || '</td></tr>';
    end loop;
    return l || '</tbody></table>';
  end;

  function overview_html(p_company_id in number) return clob is
    l clob; n number; k pls_integer;
    procedure row_(p_label varchar2, p_sql varchar2) is
    begin
      execute immediate p_sql into n using p_company_id;
      l := l || '<tr><td>' || p_label || '</td><td class="af-num">' || to_char(n, 'FM999G999G990') || '</td></tr>';
    exception when others then null;   -- a master that this installation does not have is left out
    end;
  begin
    select count(*) into k from AFD_BI_COMPANIES_V where company_id = p_company_id;
    if k = 0 then
      return '<p class="af-muted">Choose a company.</p>';
    end if;
    l := '<table class="af-fin-table"><thead><tr><th>Master data</th><th class="af-num">Records</th></tr></thead><tbody>';
    row_('Branches', 'select count(*) from AFD_SAAS_BRANCHES where company_id = :1');
    row_('Warehouses', 'select count(*) from AFD_WAREHOUSES where company_id = :1');
    row_('Items', 'select count(*) from AFD_ITEMS where company_id = :1');
    row_('Item categories', 'select count(*) from AFD_ITEM_CATEGORIES where company_id = :1');
    row_('Customers', 'select count(*) from AFD_SAL_CUSTOMERS where company_id = :1');
    row_('Suppliers', 'select count(*) from AFD_PUR_SUPPLIERS where company_id = :1');
    row_('Tax codes', 'select count(*) from AFD_CFG_TAX_CODES where company_id = :1');
    row_('Cost centres', 'select count(*) from AFD_COST_CENTERS where company_id = :1');
    row_('Ledger accounts', 'select count(*) from AFD_ACCOUNT_REFS where company_id = :1');
    row_('Financial years', 'select count(*) from AFD_CFG_FINANCIAL_YEARS where company_id = :1');
    return l || '</tbody></table>';
  end;


  function link(p_page in number, p_items in varchar2 default null, p_values in varchar2 default null) return varchar2 is
  begin
    if v('APP_SESSION') is null then return null; end if;
    return apex_page.get_url(p_page => p_page, p_items => p_items, p_values => p_values);
  exception when others then return null;
  end;

  function is_count(p_dataset in varchar2) return varchar2 is
  begin
    return case when upper(p_dataset) in ('SALES_FUNNEL', 'PURCHASE_FUNNEL') then 'Y' else 'N' end;
  end;

  function dataset_sql(p_dataset in varchar2, p_item in varchar2) return varchar2 is
    b varchar2(140) := ':' || dbms_assert.simple_sql_name(p_item);
    m constant varchar2(300) := 'with m as (select add_months(trunc(sysdate, ''MM''), 1 - level) month_start from dual connect by level <= 12) ';
    -- one month of a monthly dataset opens the Profit and loss of that month (Finance) or the module's list
    fin_link constant varchar2(400) := 'AFD_BI.link(50803, ''P50803_COMPANY_ID,P50803_DATE_FROM,P50803_DATE_TO'', s.company_id || '','' '
      || '|| to_char(m.month_start, ''YYYY-MM-DD'') || '','' || to_char(last_day(m.month_start), ''YYYY-MM-DD''))';
    -- the twelve months that end with this month, for the funnels
    since constant varchar2(60) := 'add_months(trunc(sysdate, ''MM''), -11)';
    function stage(p_ord number, p_label varchar2, p_page number, p_from varchar2, p_date varchar2, p_where varchar2,
                   p_my varchar2) return varchar2 is
    begin
      return 'select ' || p_ord || ' ord, ''' || p_label || ''' label, (select count(*) from ' || p_from || ' x where x.company_id = '
        || 'p.co and x.company_id in (select company_id from ' || p_my || ') and x.' || p_date || ' >= ' || since
        || ' and ' || p_where || ') value, AFD_BI.link(' || p_page || ') link from p';
    end;
    function ageing(p_party varchar2) return varchar2 is
    begin
      return 'with p as (select ' || b || ' co from dual), k as (select 1 bucket, ''Not yet due'' label from dual union all select 2, ''1-30 days'' from dual union all '
        || 'select 3, ''31-60 days'' from dual union all select 4, ''61-90 days'' from dual union all select 5, ''Over 90 days'' from dual) '
        || 'select k.label, nvl(a.open_base, 0) value, AFD_BI.link(' || case p_party when 'CUSTOMER' then '50806, ''P50806_COMPANY_ID''' else '50807, ''P50807_COMPANY_ID''' end
        || ', to_char(p.co)) link from k cross join p left join AFD_BI_AGEING_V a on a.bucket = k.bucket and a.party_type = ''' || p_party
        || ''' and a.company_id = p.co order by k.bucket';
    end;
  begin
    return case upper(p_dataset)
      when 'SALES_MONTHLY' then m || 'select to_char(m.month_start, ''Mon YYYY'') label, nvl(s.invoiced_base, 0) value, AFD_BI.link(20600) link from m '
        || 'left join AFD_BI_SALES_MONTHLY_V s on s.month_start = m.month_start and s.company_id = ' || b || ' order by m.month_start'
      when 'PURCHASE_MONTHLY' then m || 'select to_char(m.month_start, ''Mon YYYY'') label, nvl(s.ordered_base, 0) value, AFD_BI.link(30050) link from m '
        || 'left join AFD_BI_PURCHASE_MONTHLY_V s on s.month_start = m.month_start and s.company_id = ' || b || ' order by m.month_start'
      when 'FIN_INCOME' then m || 'select to_char(m.month_start, ''Mon YYYY'') label, nvl(s.income_base, 0) value, ' || fin_link || ' link from m '
        || 'left join AFD_BI_FINANCE_MONTHLY_V s on s.month_start = m.month_start and s.company_id = ' || b || ' order by m.month_start'
      when 'FIN_EXPENSE' then m || 'select to_char(m.month_start, ''Mon YYYY'') label, nvl(s.expense_base, 0) value, ' || fin_link || ' link from m '
        || 'left join AFD_BI_FINANCE_MONTHLY_V s on s.month_start = m.month_start and s.company_id = ' || b || ' order by m.month_start'
      when 'STOCK_IN' then m || 'select to_char(m.month_start, ''Mon YYYY'') label, nvl(s.in_base, 0) value, AFD_BI.link(40203) link from m '
        || 'left join AFD_BI_STOCK_MONTHLY_V s on s.month_start = m.month_start and s.company_id = ' || b || ' order by m.month_start'
      when 'STOCK_OUT' then m || 'select to_char(m.month_start, ''Mon YYYY'') label, nvl(s.out_base, 0) value, AFD_BI.link(40203) link from m '
        || 'left join AFD_BI_STOCK_MONTHLY_V s on s.month_start = m.month_start and s.company_id = ' || b || ' order by m.month_start'
      when 'TOP_CUSTOMERS' then 'select customer_name label, invoiced_base value, AFD_BI.link(20001, ''P20001_COMPANY_ID,P20001_CUSTOMER_ID'', '
        || 'company_id || '','' || customer_id) link from AFD_BI_TOP_CUSTOMERS_V where company_id = ' || b
        || ' order by invoiced_base desc, customer_name fetch first 10 rows only'
      when 'TOP_SUPPLIERS' then 'select supplier_name label, ordered_base value, AFD_BI.link(30021, ''P30021_SUPPLIER_ID'', to_char(supplier_id)) link '
        || 'from AFD_BI_TOP_SUPPLIERS_V where company_id = ' || b
        || ' order by ordered_base desc, supplier_name fetch first 10 rows only'
      when 'STOCK_BY_WAREHOUSE' then 'select warehouse_code label, sum(stock_value) value, AFD_BI.link(40210, ''P40210_WAREHOUSE_ID'', to_char(warehouse_id)) link '
        || 'from AFD_BI_STOCK_V where company_id = ' || b
        || ' group by warehouse_code, warehouse_id order by 2 desc, 1 fetch first 10 rows only'
      when 'STOCK_BY_CATEGORY' then 'select category_name label, sum(stock_value) value, AFD_BI.link(40210) link from AFD_BI_STOCK_V where company_id = ' || b
        || ' group by category_name order by 2 desc, 1 fetch first 10 rows only'
      when 'SALES_FUNNEL' then 'with p as (select ' || b || ' co from dual) select label, value, link from ('
        || stage(1, 'Enquiries', 20300, 'AFD_SAL_ENQUIRIES', 'enquiry_date', 'x.doc_status not in (''CANCELLED'')', 'AFD_SAL_MY_COMPANIES_V') || ' union all '
        || stage(2, 'Quotations sent', 20310, 'AFD_SAL_QUOTES', 'quote_date', 'x.doc_status not in (''DRAFT'',''SUBMITTED'',''CANCELLED'',''REJECTED'')', 'AFD_SAL_MY_COMPANIES_V') || ' union all '
        || stage(3, 'Orders confirmed', 20400, 'AFD_SAL_ORDERS', 'order_date', 'x.doc_status not in (''DRAFT'',''SUBMITTED'',''CANCELLED'',''REJECTED'')', 'AFD_SAL_MY_COMPANIES_V') || ' union all '
        || stage(4, 'Deliveries dispatched', 20510, 'AFD_SAL_DELIVERIES', 'delivery_date', 'x.doc_status in (''DISPATCHED'',''DELIVERED'')', 'AFD_SAL_MY_COMPANIES_V') || ' union all '
        || stage(5, 'Invoices posted', 20600, 'AFD_SAL_INVOICES', 'invoice_date', 'x.doc_status = ''POSTED''', 'AFD_SAL_MY_COMPANIES_V')
        || ') order by ord'
      when 'PURCHASE_FUNNEL' then 'with p as (select ' || b || ' co from dual) select label, value, link from ('
        || stage(1, 'Requisitions approved', 30030, 'AFD_PUR_REQUISITIONS', 'req_date', 'x.doc_status in (''APPROVED'',''ORDERED'',''PARTIALLY_ORDERED'',''CLOSED'')', 'AFD_PUR_MY_COMPANIES_V') || ' union all '
        || stage(2, 'Orders committed', 30050, 'AFD_PUR_ORDERS', 'po_date', 'x.doc_status in (''APPROVED'',''ISSUED'',''AMENDMENT'',''AMEND_SUBMITTED'',''CLOSED'')', 'AFD_PUR_MY_COMPANIES_V') || ' union all '
        || stage(3, 'Receipts posted', 30070, 'AFD_PUR_RECEIPTS', 'receipt_date', 'x.doc_status = ''POSTED''', 'AFD_PUR_MY_COMPANIES_V') || ' union all '
        || stage(4, 'Invoices matched', 30080, 'AFD_PUR_INVOICES', 'invoice_date', 'x.doc_status not in (''DRAFT'',''CANCELLED'',''REJECTED'',''EXCEPTION'')', 'AFD_PUR_MY_COMPANIES_V')
        || ') order by ord'
      when 'FIN_AR_AGEING' then ageing('CUSTOMER')
      when 'FIN_AP_AGEING' then ageing('SUPPLIER')
    end;
  end;

  function table_html(p_datasets in varchar2, p_headers in varchar2, p_company_id in number, p_label_header in varchar2) return clob is
    type t_num is table of number index by pls_integer;
    type t_txt is table of varchar2(400) index by pls_integer;
    type t_cols is table of t_num index by pls_integer;
    l_sets apex_t_varchar2 := apex_string.split(p_datasets, ',');
    l_heads apex_t_varchar2 := apex_string.split(p_headers, ',');
    labels t_txt; links t_txt; cols t_cols; c sys_refcursor; lbl varchar2(400); val number; lnk varchar2(4000); n pls_integer;
    l clob; l_cur varchar2(3); l_count boolean := is_count(l_sets(1)) = 'Y';
  begin
    select max(base_currency) into l_cur from AFD_BI_COMPANIES_V where company_id = p_company_id;
    if l_cur is null then return null; end if;
    for k in 1 .. l_sets.count loop
      n := 0;
      open c for dataset_sql(l_sets(k), 'COMPANY') using p_company_id;
      loop
        fetch c into lbl, val, lnk; exit when c%notfound;
        n := n + 1; labels(n) := lbl; cols(k)(n) := val;
        if k = 1 then links(n) := lnk; end if;
      end loop;
      close c;
    end loop;
    if labels.count = 0 then return '<p class="af-muted">No data yet.</p>'; end if;
    l := '<table class="af-fin-table af-bi-table"><thead><tr><th scope="col">' || apex_escape.html(p_label_header) || '</th>';
    for k in 1 .. l_heads.count loop
      l := l || '<th scope="col" class="af-num">' || apex_escape.html(l_heads(k)) || case when not l_count then ' (' || l_cur || ')' end || '</th>';
    end loop;
    l := l || '</tr></thead><tbody>';
    for r in 1 .. labels.count loop
      l := l || '<tr><th scope="row">' || case when links.exists(r) and links(r) is not null
        then '<a href="' || apex_escape.html_attribute(links(r)) || '">' || apex_escape.html(labels(r)) || '</a>'
        else apex_escape.html(labels(r)) end || '</th>';
      for k in 1 .. l_sets.count loop
        l := l || '<td class="af-num">' || case when cols.exists(k) and cols(k).exists(r)
                                                 then to_char(cols(k)(r), case when l_count then 'FM999G999G990' else 'FM999G999G999G990D00' end) end || '</td>';
      end loop;
      l := l || '</tr>';
    end loop;
    return l || '</tbody></table>';
  end;

end AFD_BI;
/
