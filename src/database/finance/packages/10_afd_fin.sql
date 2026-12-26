-- Al Fattah ERP — Finance & Accounting: core services (engine guard, settings, access, periods, account resolution,
-- chart of accounts template). Every ledger write goes through the AFD_FIN* packages; the guard triggers of
-- 95_afd_fin_guards.sql refuse direct writes to journals, lines, open items, allocations and the event log.
create or replace package AFD_FIN authid definer as
  c_module constant varchar2(30) := 'FINANCE';

  procedure enter;
  procedure leave;
  function  engine_active return boolean;

  ---------------------------------------------------------------- settings and access
  procedure ensure_settings(p_company_id in number);
  function  settings(p_company_id in number) return AFD_FIN_SETTINGS%rowtype;
  function  has_cap(p_company_id in number, p_capability in varchar2) return boolean;
  function  has_cap_y(p_company_id in number, p_capability in varchar2) return varchar2;
  procedure assert_cap(p_company_id in number, p_capability in varchar2);
  -- p_caps: comma separated; any one suffices (ADMIN always does).
  procedure assert_any(p_company_id in number, p_caps in varchar2);
  function  company_ids_csv(p_capability in varchar2 default 'VIEWER') return varchar2;
  function  base_currency(p_company_id in number) return varchar2;
  function  round_base(p_company_id in number, p_amount in number) return number;

  ---------------------------------------------------------------- periods
  -- Creates the twelve monthly periods of a financial year when they do not exist yet (Configuration table
  -- AFD_CFG_ACCOUNTING_PERIODS; rows are only added, never changed).
  procedure generate_periods(p_fy_id in number);
  -- The period of a date (periods of its financial year are generated when missing). Raises when no financial
  -- year covers the date.
  function  period_id(p_company_id in number, p_date in date) return number;
  function  period_status(p_period_id in number) return varchar2;
  -- Raises unless the period of the date is OPEN.
  procedure assert_open(p_company_id in number, p_date in date);

  ---------------------------------------------------------------- accounts
  function  account_ok(p_company_id in number, p_account_ref_id in number) return boolean;
  -- Account of a role: the most specific active posting profile (party, tax code, warehouse, item category) valid on
  -- the date. With p_item_category_id, an inventory or expense account set on the item category master is used
  -- before the company-wide profile. Raises (with the role name) when nothing is mapped and p_required is true.
  function  account(p_company_id in number, p_role in varchar2, p_date in date default trunc(sysdate),
                    p_item_category_id in number default null, p_warehouse_id in number default null,
                    p_tax_id in number default null, p_party_type in varchar2 default null, p_party_id in number default null,
                    p_required in boolean default true) return number;
  function  account_code(p_account_ref_id in number) return varchar2;
  function  account_label(p_account_ref_id in number) return varchar2;
  -- Required roles without an active company-wide posting profile (comma separated; null when complete).
  function  missing_roles(p_company_id in number) return varchar2;

  ---------------------------------------------------------------- setup
  -- Adds the synthetic Indian chart of accounts template (accounts whose code already exists are kept as they are)
  -- and maps every role that has no company-wide profile yet. Returns the number of accounts added.
  function  apply_coa_template(p_company_id in number) return number;
  procedure save_settings(p_company_id in number, p_go_live_date in date, p_journal_approval in varchar2,
                          p_journal_approval_amount in number, p_voucher_approval in varchar2, p_voucher_approval_amount in number,
                          p_self_approval in varchar2, p_rounding_tolerance in number, p_budget_control in varchar2,
                          p_match_days in number);
  -- SETUP -> ACTIVE: needs a go-live date, generated periods for it and every required role mapped.
  procedure activate(p_company_id in number);
  procedure suspend(p_company_id in number, p_reason in varchar2);
  procedure set_profile(p_company_id in number, p_role in varchar2, p_account_ref_id in number,
                        p_item_category_id in number default null, p_warehouse_id in number default null,
                        p_tax_id in number default null, p_party_type in varchar2 default null, p_party_id in number default null,
                        p_effective_from in date default null);
  procedure hist(p_company_id in number, p_doc_type in varchar2, p_doc_id in number, p_doc_no in varchar2, p_action in varchar2,
                 p_from in varchar2 default null, p_to in varchar2 default null, p_remarks in varchar2 default null);
end AFD_FIN;
/
create or replace package body AFD_FIN as
  g_depth pls_integer := 0;

  procedure enter is begin g_depth := g_depth + 1; end;
  procedure leave is begin g_depth := greatest(g_depth - 1, 0); end;
  function engine_active return boolean is begin return g_depth > 0; end;

  procedure hist(p_company_id in number, p_doc_type in varchar2, p_doc_id in number, p_doc_no in varchar2, p_action in varchar2,
                 p_from in varchar2 default null, p_to in varchar2 default null, p_remarks in varchar2 default null) is
  begin
    AFD_CORE.history(p_company_id, p_doc_type, p_doc_id, p_doc_no, p_action, p_from, p_to, p_remarks, c_module);
  end;

  procedure ensure_settings(p_company_id in number) is
    l_cur varchar2(3); n pls_integer;
  begin
    select count(*) into n from AFD_FIN_SETTINGS where company_id = p_company_id;
    if n > 0 then return; end if;
    select max(base_currency) into l_cur from AFD_SAAS_COMPANIES where company_id = p_company_id;
    if l_cur is null then AFD_CORE.fail('Set the company base currency under Configuration before using Finance.'); end if;
    enter;
    begin
      insert into AFD_FIN_SETTINGS (company_id, base_currency) values (p_company_id, l_cur);
    exception when dup_val_on_index then null;
              when others then leave; raise;
    end;
    leave;
  end;

  function settings(p_company_id in number) return AFD_FIN_SETTINGS%rowtype is
    s AFD_FIN_SETTINGS%rowtype;
  begin
    ensure_settings(p_company_id);
    select * into s from AFD_FIN_SETTINGS where company_id = p_company_id;
    return s;
  end;

  function has_cap(p_company_id in number, p_capability in varchar2) return boolean is
  begin
    return AFD_CORE.has_access(p_company_id, p_capability, c_module);
  end;

  function has_cap_y(p_company_id in number, p_capability in varchar2) return varchar2 is
  begin
    return case when has_cap(p_company_id, p_capability) then 'Y' else 'N' end;
  end;

  procedure assert_cap(p_company_id in number, p_capability in varchar2) is
  begin
    AFD_CORE.assert_access(p_company_id, p_capability, c_module);
  end;

  procedure assert_any(p_company_id in number, p_caps in varchar2) is
  begin
    AFD_CORE.assert_any(p_company_id, p_caps, c_module);
  end;

  function company_ids_csv(p_capability in varchar2 default 'VIEWER') return varchar2 is
  begin
    return AFD_CORE.company_ids_csv(p_capability, c_module);
  end;

  function base_currency(p_company_id in number) return varchar2 is
  begin
    return AFD_CORE.base_currency(p_company_id);
  end;

  function round_base(p_company_id in number, p_amount in number) return number is
  begin
    return AFD_CORE.round_amt(p_amount, base_currency(p_company_id));
  end;

  ---------------------------------------------------------------- periods
  procedure generate_periods(p_fy_id in number) is
    y AFD_CFG_FINANCIAL_YEARS%rowtype; d date; k pls_integer := 0; n pls_integer;
  begin
    select * into y from AFD_CFG_FINANCIAL_YEARS where fy_id = p_fy_id;
    select count(*) into n from AFD_CFG_ACCOUNTING_PERIODS where fy_id = y.fy_id;
    if n > 0 then return; end if;
    d := y.start_date;
    while d <= y.end_date loop
      k := k + 1;
      insert into AFD_CFG_ACCOUNTING_PERIODS (company_id, fy_id, period_no, period_name, start_date, end_date, status)
      values (y.company_id, y.fy_id, k, to_char(d, 'Mon YYYY', 'nls_date_language=english'), d,
              least(last_day(d), y.end_date), 'OPEN');
      d := last_day(d) + 1;
      exit when k >= 99;
    end loop;
  exception when no_data_found then AFD_CORE.fail('Financial year not found.');
  end;

  function period_id(p_company_id in number, p_date in date) return number is
    l number; l_fy number;
  begin
    select max(period_id) into l from AFD_CFG_ACCOUNTING_PERIODS
     where company_id = p_company_id and trunc(p_date) between start_date and end_date;
    if l is not null then return l; end if;
    select max(fy_id) into l_fy from AFD_CFG_FINANCIAL_YEARS
     where company_id = p_company_id and trunc(p_date) between start_date and end_date;
    if l_fy is null then
      AFD_CORE.fail('No financial year covers ' || to_char(p_date, 'YYYY-MM-DD') || '. Add it under Configuration > Financial Years.');
    end if;
    generate_periods(l_fy);
    select max(period_id) into l from AFD_CFG_ACCOUNTING_PERIODS
     where company_id = p_company_id and trunc(p_date) between start_date and end_date;
    if l is null then AFD_CORE.fail('No accounting period covers ' || to_char(p_date, 'YYYY-MM-DD') || '.'); end if;
    return l;
  end;

  function period_status(p_period_id in number) return varchar2 is
    l varchar2(10);
  begin
    select status into l from AFD_CFG_ACCOUNTING_PERIODS where period_id = p_period_id;
    return l;
  exception when no_data_found then return null;
  end;

  procedure assert_open(p_company_id in number, p_date in date) is
    l_id number := period_id(p_company_id, p_date); l_name varchar2(60); l_st varchar2(10);
  begin
    select period_name, status into l_name, l_st from AFD_CFG_ACCOUNTING_PERIODS where period_id = l_id;
    if l_st <> 'OPEN' then
      AFD_CORE.fail('The accounting period ' || l_name || ' is ' || lower(l_st) || '. Post into an open period or ask the financial controller to reopen it.');
    end if;
  end;

  ---------------------------------------------------------------- accounts
  function account_ok(p_company_id in number, p_account_ref_id in number) return boolean is
    n pls_integer;
  begin
    select count(*) into n from AFD_ACCOUNT_REFS
     where account_ref_id = p_account_ref_id and company_id = p_company_id and status = 'ACTIVE' and posting_flag = 'Y';
    return n = 1;
  end;

  function account(p_company_id in number, p_role in varchar2, p_date in date default trunc(sysdate),
                   p_item_category_id in number default null, p_warehouse_id in number default null,
                   p_tax_id in number default null, p_party_type in varchar2 default null, p_party_id in number default null,
                   p_required in boolean default true) return number is
    l number; l_name varchar2(120);
  begin
    -- 1. a profile for the party, tax code or warehouse (most specific first)
    select max(account_ref_id) keep (dense_rank first order by
             case when party_id is not null then 0 else 1 end, case when tax_id is not null then 0 else 1 end,
             case when warehouse_id is not null then 0 else 1 end, case when item_category_id is not null then 0 else 1 end,
             effective_from desc)
      into l from AFD_FIN_POSTING_PROFILES
     where company_id = p_company_id and role_code = p_role and status = 'ACTIVE'
       and trunc(nvl(p_date, sysdate)) >= effective_from and (effective_to is null or trunc(nvl(p_date, sysdate)) <= effective_to)
       and (party_id is null or (party_type = p_party_type and party_id = p_party_id))
       and (tax_id is null or tax_id = p_tax_id)
       and (warehouse_id is null or warehouse_id = p_warehouse_id)
       and (item_category_id is null or item_category_id = p_item_category_id)
       and coalesce(party_id, tax_id, warehouse_id) is not null;
    -- 2. the account on the item category master (Purchase / Inventory configuration)
    if l is null and p_item_category_id is not null and p_role in ('INVENTORY','PURCHASE_EXPENSE','STOCK_CONSUMPTION') then
      select case when p_role = 'INVENTORY' then max(inventory_account_id) else max(expense_account_id) end
        into l from AFD_ITEM_CATEGORIES where category_id = p_item_category_id and company_id = p_company_id;
      if l is not null and not account_ok(p_company_id, l) then l := null; end if;
    end if;
    -- 3. a category profile, then the company-wide profile
    if l is null then
      select max(account_ref_id) keep (dense_rank first order by case when item_category_id is not null then 0 else 1 end, effective_from desc)
        into l from AFD_FIN_POSTING_PROFILES
       where company_id = p_company_id and role_code = p_role and status = 'ACTIVE'
         and trunc(nvl(p_date, sysdate)) >= effective_from and (effective_to is null or trunc(nvl(p_date, sysdate)) <= effective_to)
         and party_id is null and tax_id is null and warehouse_id is null
         and (item_category_id is null or item_category_id = p_item_category_id);
    end if;
    if l is null and p_required then
      select max(role_name) into l_name from AFD_FIN_ROLE_CATALOG where role_code = p_role;
      AFD_CORE.fail('No account is mapped to "' || nvl(l_name, p_role) || '" (' || p_role
                    || '). Map it under Finance > Setup > Posting Profiles.');
    end if;
    if l is not null and not account_ok(p_company_id, l) then
      AFD_CORE.fail('The account mapped to ' || p_role || ' (' || account_code(l) || ') is inactive or not a posting account.');
    end if;
    return l;
  end;

  function account_code(p_account_ref_id in number) return varchar2 is
    l varchar2(60);
  begin
    select account_code into l from AFD_ACCOUNT_REFS where account_ref_id = p_account_ref_id;
    return l;
  exception when no_data_found then return null;
  end;

  function account_label(p_account_ref_id in number) return varchar2 is
    l varchar2(400);
  begin
    select account_code || ' ' || account_name into l from AFD_ACCOUNT_REFS where account_ref_id = p_account_ref_id;
    return l;
  exception when no_data_found then return null;
  end;

  function missing_roles(p_company_id in number) return varchar2 is
    l varchar2(4000);
  begin
    select listagg(r.role_code, ', ') within group (order by r.role_code) into l
      from AFD_FIN_ROLE_CATALOG r
     where r.required_flag = 'Y'
       and not exists (select 1 from AFD_FIN_POSTING_PROFILES p
                        where p.company_id = p_company_id and p.role_code = r.role_code and p.status = 'ACTIVE'
                          and p.party_id is null and p.tax_id is null and p.warehouse_id is null and p.item_category_id is null);
    return l;
  end;

  ---------------------------------------------------------------- setup
  function apply_coa_template(p_company_id in number) return number is
    type t_acc is record (code varchar2(10), name varchar2(120), parent varchar2(10), cls varchar2(20), typ varchar2(20),
                          post varchar2(1), ctl varchar2(12), cf varchar2(12), contra varchar2(1), manual varchar2(1), role varchar2(200));
    type t_list is table of t_acc;
    a t_list := t_list();
    l_added pls_integer := 0; l_id number; l_parent number; n pls_integer;
    procedure add(p_code varchar2, p_name varchar2, p_parent varchar2, p_cls varchar2, p_typ varchar2, p_post varchar2,
                  p_ctl varchar2 default 'NONE', p_cf varchar2 default null, p_contra varchar2 default 'N',
                  p_manual varchar2 default 'Y', p_role varchar2 default null) is
    begin
      a.extend; a(a.count).code := p_code; a(a.count).name := p_name; a(a.count).parent := p_parent; a(a.count).cls := p_cls;
      a(a.count).typ := p_typ; a(a.count).post := p_post; a(a.count).ctl := p_ctl; a(a.count).cf := p_cf;
      a(a.count).contra := p_contra; a(a.count).manual := p_manual; a(a.count).role := p_role;
    end;
  begin
    assert_any(p_company_id, 'FIN_CONTROLLER');
    ensure_settings(p_company_id);
    -- Synthetic template for an Indian trading company (GST). Account names and structure are illustrative and must be
    -- reviewed by the company's accountant before real use.
    add('1000', 'Assets', null, 'GENERAL', 'ASSET', 'N');
    add('1100', 'Cash and bank', '1000', 'GENERAL', 'ASSET', 'N');
    add('1110', 'Cash on hand', '1100', 'CASH', 'ASSET', 'Y', 'CASH', 'CASH', 'N', 'N');
    add('1120', 'Petty cash', '1100', 'CASH', 'ASSET', 'Y', 'CASH', 'CASH', 'N', 'N');
    add('1150', 'Bank - current account', '1100', 'BANK', 'ASSET', 'Y', 'BANK', 'CASH', 'N', 'N');
    add('1200', 'Trade receivables', '1000', 'RECEIVABLE', 'ASSET', 'Y', 'AR', 'OPERATING', 'N', 'N', 'AR_CONTROL');
    add('1250', 'TDS receivable', '1000', 'TAX_INPUT', 'ASSET', 'Y', 'TAX', 'OPERATING', 'N', 'Y', 'TDS_RECEIVABLE');
    add('1290', 'Provision for doubtful debts', '1000', 'PROVISION', 'ASSET', 'Y', 'NONE', 'OPERATING', 'Y', 'Y', 'BAD_DEBT_PROVISION');
    add('1300', 'Inventory', '1000', 'INVENTORY', 'ASSET', 'Y', 'INVENTORY', 'OPERATING', 'N', 'N', 'INVENTORY');
    add('1310', 'Inventory in transit', '1000', 'INVENTORY', 'ASSET', 'Y', 'INVENTORY', 'OPERATING', 'N', 'N', 'INVENTORY_IN_TRANSIT');
    add('1400', 'Input tax credit', '1000', 'GENERAL', 'ASSET', 'N');
    add('1405', 'Input tax recoverable', '1400', 'TAX_INPUT', 'ASSET', 'Y', 'TAX', 'OPERATING', 'N', 'Y', 'INPUT_TAX');
    add('1410', 'Input CGST', '1400', 'TAX_INPUT', 'ASSET', 'Y', 'TAX', 'OPERATING', 'N', 'Y', 'INPUT_CGST');
    add('1420', 'Input SGST / UTGST', '1400', 'TAX_INPUT', 'ASSET', 'Y', 'TAX', 'OPERATING', 'N', 'Y', 'INPUT_SGST');
    add('1430', 'Input IGST', '1400', 'TAX_INPUT', 'ASSET', 'Y', 'TAX', 'OPERATING', 'N', 'Y', 'INPUT_IGST');
    add('1440', 'Input cess', '1400', 'TAX_INPUT', 'ASSET', 'Y', 'TAX', 'OPERATING', 'N', 'Y', 'INPUT_CESS');
    add('1450', 'Input VAT', '1400', 'TAX_INPUT', 'ASSET', 'Y', 'TAX', 'OPERATING', 'N', 'Y', 'INPUT_VAT');
    add('1500', 'Advances to suppliers', '1000', 'ADVANCE', 'ASSET', 'Y', 'ADVANCE', 'OPERATING', 'N', 'N', 'SUPPLIER_ADVANCE');
    add('1600', 'Prepaid expenses', '1000', 'ASSET', 'ASSET', 'Y', 'NONE', 'OPERATING');
    add('1700', 'Property, plant and equipment', '1000', 'GENERAL', 'ASSET', 'N');
    add('1710', 'Plant and machinery', '1700', 'ASSET', 'ASSET', 'Y', 'NONE', 'INVESTING');
    add('1720', 'Furniture and fixtures', '1700', 'ASSET', 'ASSET', 'Y', 'NONE', 'INVESTING');
    add('1730', 'Computers', '1700', 'ASSET', 'ASSET', 'Y', 'NONE', 'INVESTING');
    add('1790', 'Accumulated depreciation', '1700', 'ACCUM_DEP', 'ASSET', 'Y', 'NONE', 'INVESTING', 'Y', 'N');
    add('1800', 'Intercompany receivable', '1000', 'ASSET', 'ASSET', 'Y', 'NONE', 'OPERATING', 'N', 'Y', 'IC_DUE_FROM');
    add('2000', 'Liabilities', null, 'GENERAL', 'LIABILITY', 'N');
    add('2100', 'Trade payables', '2000', 'AP', 'LIABILITY', 'Y', 'AP', 'OPERATING', 'N', 'N', 'AP_CONTROL');
    add('2150', 'Goods received not invoiced', '2000', 'GRNI', 'LIABILITY', 'Y', 'GRNI', 'OPERATING', 'N', 'N', 'GRNI');
    add('2160', 'Stock receipt clearing', '2000', 'LIABILITY', 'LIABILITY', 'Y', 'NONE', 'OPERATING', 'N', 'Y', 'STOCK_RECEIPT_CLEARING');
    add('2170', 'Landed cost clearing', '2000', 'LIABILITY', 'LIABILITY', 'Y', 'NONE', 'OPERATING', 'N', 'Y', 'LANDED_COST_CLEARING');
    add('2200', 'Output tax', '2000', 'GENERAL', 'LIABILITY', 'N');
    add('2210', 'Output CGST', '2200', 'TAX_OUTPUT', 'LIABILITY', 'Y', 'TAX', 'OPERATING', 'N', 'Y', 'OUTPUT_CGST');
    add('2220', 'Output SGST / UTGST', '2200', 'TAX_OUTPUT', 'LIABILITY', 'Y', 'TAX', 'OPERATING', 'N', 'Y', 'OUTPUT_SGST');
    add('2230', 'Output IGST', '2200', 'TAX_OUTPUT', 'LIABILITY', 'Y', 'TAX', 'OPERATING', 'N', 'Y', 'OUTPUT_IGST');
    add('2240', 'Output cess', '2200', 'TAX_OUTPUT', 'LIABILITY', 'Y', 'TAX', 'OPERATING', 'N', 'Y', 'OUTPUT_CESS');
    add('2250', 'Output VAT', '2200', 'TAX_OUTPUT', 'LIABILITY', 'Y', 'TAX', 'OPERATING', 'N', 'Y', 'OUTPUT_VAT');
    add('2260', 'GST payable under reverse charge', '2200', 'TAX_OUTPUT', 'LIABILITY', 'Y', 'TAX', 'OPERATING', 'N', 'Y', 'RCM_PAYABLE');
    add('2300', 'TDS payable', '2000', 'LIABILITY', 'LIABILITY', 'Y', 'TAX', 'OPERATING', 'N', 'Y', 'TDS_PAYABLE');
    add('2310', 'TCS payable', '2000', 'LIABILITY', 'LIABILITY', 'Y', 'TAX', 'OPERATING', 'N', 'Y', 'TCS_PAYABLE');
    add('2400', 'Advances from customers', '2000', 'LIABILITY', 'LIABILITY', 'Y', 'ADVANCE', 'OPERATING', 'N', 'N', 'CUSTOMER_ADVANCE');
    add('2500', 'Commission payable', '2000', 'LIABILITY', 'LIABILITY', 'Y', 'NONE', 'OPERATING', 'N', 'Y', 'COMMISSION_PAYABLE');
    add('2600', 'Accrued expenses', '2000', 'LIABILITY', 'LIABILITY', 'Y', 'NONE', 'OPERATING');
    add('2800', 'Intercompany payable', '2000', 'LIABILITY', 'LIABILITY', 'Y', 'NONE', 'OPERATING', 'N', 'Y', 'IC_DUE_TO');
    add('3000', 'Equity', null, 'GENERAL', 'EQUITY', 'N');
    add('3100', 'Share capital', '3000', 'EQUITY', 'EQUITY', 'Y', 'NONE', 'FINANCING');
    add('3200', 'Retained earnings', '3000', 'EQUITY', 'EQUITY', 'Y', 'RETAINED', 'FINANCING', 'N', 'N', 'RETAINED_EARNINGS');
    add('3300', 'Opening balance equity', '3000', 'EQUITY', 'EQUITY', 'Y', 'NONE', 'FINANCING', 'N', 'Y', 'OPENING_BALANCE_EQUITY');
    add('4000', 'Revenue', null, 'GENERAL', 'REVENUE', 'N');
    add('4100', 'Sales revenue', '4000', 'REVENUE', 'REVENUE', 'Y', 'NONE', 'OPERATING', 'N', 'Y', 'SALES_REVENUE');
    add('4150', 'Sales returns and allowances', '4000', 'REVENUE', 'REVENUE', 'Y', 'NONE', 'OPERATING', 'Y', 'Y', 'SALES_RETURNS');
    add('4200', 'Other sales income (charges recovered)', '4000', 'REVENUE', 'REVENUE', 'Y', 'NONE', 'OPERATING', 'N', 'Y', 'SALES_CHARGES');
    add('4900', 'Other income', null, 'GENERAL', 'OTHER_INCOME', 'N');
    add('4910', 'Exchange gain (realised)', '4900', 'OTHER_INCOME', 'OTHER_INCOME', 'Y', 'NONE', 'OPERATING', 'N', 'Y', 'FX_GAIN');
    add('5000', 'Cost of sales', null, 'GENERAL', 'COGS', 'N');
    add('5010', 'Cost of goods sold', '5000', 'COGS', 'COGS', 'Y', 'NONE', 'OPERATING', 'N', 'Y', 'COGS');
    add('5020', 'Purchase price and exchange variance', '5000', 'PRICE_VARIANCE', 'COGS', 'Y', 'NONE', 'OPERATING', 'N', 'Y', 'PRICE_VARIANCE');
    add('5030', 'Stock adjustments and write-offs', '5000', 'COGS', 'COGS', 'Y', 'NONE', 'OPERATING', 'N', 'Y', 'STOCK_ADJUSTMENT');
    add('5040', 'Freight inward', '5000', 'FREIGHT', 'COGS', 'Y', 'NONE', 'OPERATING', 'N', 'Y', 'FREIGHT_IN');
    add('5050', 'Non-recoverable purchase tax', '5000', 'COGS', 'COGS', 'Y', 'NONE', 'OPERATING', 'N', 'Y', 'NON_RECOVERABLE_TAX');
    add('6000', 'Operating expenses', null, 'GENERAL', 'EXPENSE', 'N');
    add('6100', 'Consumption of stores', '6000', 'EXPENSE', 'EXPENSE', 'Y', 'NONE', 'OPERATING', 'N', 'Y', 'STOCK_CONSUMPTION');
    add('6200', 'Salaries and wages', '6000', 'EXPENSE', 'EXPENSE', 'Y', 'NONE', 'OPERATING');
    add('6300', 'Rent', '6000', 'EXPENSE', 'EXPENSE', 'Y', 'NONE', 'OPERATING');
    add('6400', 'Sales commission', '6000', 'EXPENSE', 'EXPENSE', 'Y', 'NONE', 'OPERATING', 'N', 'Y', 'COMMISSION_EXPENSE');
    add('6500', 'Depreciation', '6000', 'EXPENSE', 'EXPENSE', 'Y', 'NONE', 'OPERATING');
    add('6600', 'Bad debts', '6000', 'EXPENSE', 'EXPENSE', 'Y', 'NONE', 'OPERATING', 'N', 'Y', 'BAD_DEBT_EXPENSE');
    add('6700', 'Bank charges', '6000', 'EXPENSE', 'EXPENSE', 'Y', 'NONE', 'OPERATING', 'N', 'Y', 'BANK_CHARGES');
    add('6900', 'General expenses', '6000', 'EXPENSE', 'EXPENSE', 'Y', 'NONE', 'OPERATING', 'N', 'Y', 'PURCHASE_EXPENSE');
    add('7900', 'Other expenses', null, 'GENERAL', 'OTHER_EXPENSE', 'N');
    add('7910', 'Exchange loss (realised)', '7900', 'OTHER_EXPENSE', 'OTHER_EXPENSE', 'Y', 'NONE', 'OPERATING', 'N', 'Y', 'FX_LOSS');
    add('7920', 'Unrealised exchange difference', '7900', 'OTHER_EXPENSE', 'OTHER_EXPENSE', 'Y', 'NONE', 'OPERATING', 'N', 'Y', 'FX_UNREALISED');
    add('7930', 'Gain or loss on disposal of assets', '7900', 'OTHER_EXPENSE', 'OTHER_EXPENSE', 'Y', 'NONE', 'INVESTING', 'N', 'Y', 'ASSET_DISPOSAL');
    add('7990', 'Rounding differences', '7900', 'OTHER_EXPENSE', 'OTHER_EXPENSE', 'Y', 'NONE', 'OPERATING', 'N', 'Y', 'ROUNDING');
    for i in 1 .. a.count loop
      select max(account_ref_id) into l_id from AFD_ACCOUNT_REFS where company_id = p_company_id and account_code = a(i).code;
      if l_id is null then
        select max(account_ref_id) into l_parent from AFD_ACCOUNT_REFS where company_id = p_company_id and account_code = a(i).parent;
        insert into AFD_ACCOUNT_REFS (company_id, account_code, account_name, account_class, status, parent_id, account_type,
                                      normal_balance, posting_flag, control_type, cash_flow_category, contra_flag, allow_manual)
        values (p_company_id, a(i).code, a(i).name, a(i).cls, 'ACTIVE', l_parent, a(i).typ,
                case when a(i).typ in ('ASSET','COGS','EXPENSE','OTHER_EXPENSE') then case a(i).contra when 'Y' then 'C' else 'D' end
                     else case a(i).contra when 'Y' then 'D' else 'C' end end,
                a(i).post, a(i).ctl, a(i).cf, a(i).contra, a(i).manual)
        returning account_ref_id into l_id;
        l_added := l_added + 1;
      end if;
      if a(i).role is not null then
        for r in (select trim(regexp_substr(a(i).role, '[^,]+', 1, level)) role_code from dual
                   connect by regexp_substr(a(i).role, '[^,]+', 1, level) is not null) loop
          select count(*) into n from AFD_FIN_POSTING_PROFILES
           where company_id = p_company_id and role_code = r.role_code and status = 'ACTIVE'
             and party_id is null and tax_id is null and warehouse_id is null and item_category_id is null;
          if n = 0 and account_ok(p_company_id, l_id) then
            insert into AFD_FIN_POSTING_PROFILES (company_id, role_code, account_ref_id) values (p_company_id, r.role_code, l_id);
          end if;
        end loop;
      end if;
    end loop;
    hist(p_company_id, 'FIN_SETUP', p_company_id, 'COA', 'COA_TEMPLATE', null, null, l_added || ' account(s) added');
    return l_added;
  end;

  procedure save_settings(p_company_id in number, p_go_live_date in date, p_journal_approval in varchar2,
                          p_journal_approval_amount in number, p_voucher_approval in varchar2, p_voucher_approval_amount in number,
                          p_self_approval in varchar2, p_rounding_tolerance in number, p_budget_control in varchar2,
                          p_match_days in number) is
    s AFD_FIN_SETTINGS%rowtype;
  begin
    assert_any(p_company_id, 'FIN_CONTROLLER');
    s := settings(p_company_id);
    if s.finance_status = 'ACTIVE' and AFD_CORE.differs(s.go_live_date, p_go_live_date) then
      AFD_CORE.fail('The go-live date cannot change once Finance is active.');
    end if;
    enter;
    begin
      update AFD_FIN_SETTINGS
         set go_live_date = p_go_live_date, journal_approval = nvl(p_journal_approval, journal_approval),
             journal_approval_amount = nvl(p_journal_approval_amount, 0),
             voucher_approval = nvl(p_voucher_approval, voucher_approval), voucher_approval_amount = nvl(p_voucher_approval_amount, 0),
             self_approval = nvl(p_self_approval, self_approval), rounding_tolerance = nvl(p_rounding_tolerance, rounding_tolerance),
             budget_control = nvl(p_budget_control, budget_control), match_days = nvl(p_match_days, match_days)
       where company_id = p_company_id;
    exception when others then leave; raise;
    end;
    leave;
  end;

  procedure activate(p_company_id in number) is
    s AFD_FIN_SETTINGS%rowtype; l_missing varchar2(4000); l_per number;
  begin
    assert_any(p_company_id, 'FIN_CONTROLLER');
    s := settings(p_company_id);
    if s.finance_status = 'ACTIVE' then return; end if;
    if s.go_live_date is null then AFD_CORE.fail('Enter the go-live date first.'); end if;
    l_missing := missing_roles(p_company_id);
    if l_missing is not null then
      AFD_CORE.fail('Map these account roles before activation: ' || l_missing || '. The chart of accounts template maps all of them.');
    end if;
    l_per := period_id(p_company_id, s.go_live_date);
    enter;
    begin
      update AFD_FIN_SETTINGS set finance_status = 'ACTIVE' where company_id = p_company_id;
    exception when others then leave; raise;
    end;
    leave;
    hist(p_company_id, 'FIN_SETUP', p_company_id, 'FINANCE', 'ACTIVATED', s.finance_status, 'ACTIVE',
         'Go-live ' || to_char(s.go_live_date, 'YYYY-MM-DD') || '; events before this date are historical and are never posted automatically.');
  end;

  procedure suspend(p_company_id in number, p_reason in varchar2) is
    s AFD_FIN_SETTINGS%rowtype;
  begin
    assert_any(p_company_id, 'FIN_CONTROLLER');
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason.'); end if;
    s := settings(p_company_id);
    enter;
    begin
      update AFD_FIN_SETTINGS set finance_status = 'SUSPENDED' where company_id = p_company_id;
    exception when others then leave; raise;
    end;
    leave;
    hist(p_company_id, 'FIN_SETUP', p_company_id, 'FINANCE', 'SUSPENDED', s.finance_status, 'SUSPENDED', p_reason);
  end;

  procedure set_profile(p_company_id in number, p_role in varchar2, p_account_ref_id in number,
                        p_item_category_id in number default null, p_warehouse_id in number default null,
                        p_tax_id in number default null, p_party_type in varchar2 default null, p_party_id in number default null,
                        p_effective_from in date default null) is
    l_from date := nvl(p_effective_from, date '2000-01-01');
  begin
    assert_any(p_company_id, 'FIN_CONTROLLER');
    if not account_ok(p_company_id, p_account_ref_id) then
      AFD_CORE.fail('Choose an active posting account of this company.');
    end if;
    -- a profile is never edited in place: the previous one ends the day before the new one starts
    update AFD_FIN_POSTING_PROFILES
       set effective_to = case when effective_from < l_from then l_from - 1 else effective_to end,
           status = case when effective_from >= l_from then 'INACTIVE' else status end
     where company_id = p_company_id and role_code = p_role and status = 'ACTIVE'
       and decode(item_category_id, p_item_category_id, 1) = 1 and decode(warehouse_id, p_warehouse_id, 1) = 1
       and decode(tax_id, p_tax_id, 1) = 1 and decode(party_type, p_party_type, 1) = 1 and decode(party_id, p_party_id, 1) = 1
       and (effective_to is null or effective_to >= l_from);
    insert into AFD_FIN_POSTING_PROFILES (company_id, role_code, account_ref_id, item_category_id, warehouse_id, tax_id,
                                          party_type, party_id, effective_from)
    values (p_company_id, p_role, p_account_ref_id, p_item_category_id, p_warehouse_id, p_tax_id, p_party_type, p_party_id, l_from);
  end;
end AFD_FIN;
/
