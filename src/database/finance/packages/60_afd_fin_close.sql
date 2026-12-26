-- Al Fattah ERP — Finance: period closing (checklist, close, lock, reopen), year-end close to retained earnings,
-- foreign currency revaluation of open items, and the fixed asset foundation (capitalisation, depreciation, disposal).
create or replace package AFD_FIN_CLOSE authid definer as
  -- Runs the closing checklist of a period and stores the results. Returns the number of blocking findings.
  function  run_checks(p_period_id in number) return number;
  procedure waive_check(p_close_check_id in number, p_reason in varchar2);
  procedure close_period(p_period_id in number, p_reason in varchar2 default null);
  procedure lock_period(p_period_id in number, p_reason in varchar2 default null);
  procedure reopen_period(p_period_id in number, p_reason in varchar2);
  -- Posts the closing journal (profit and loss accounts to retained earnings) on the last day of the financial year,
  -- closes the last period and marks the year closed. Every other period of the year must be closed or locked.
  function  year_close(p_fy_id in number, p_reason in varchar2) return number;
  -- Unrealised exchange differences of open foreign currency items at the period end (reversed the next day).
  function  revalue(p_period_id in number) return number;
  -- Subledger integrity: control account lines minus open items of a party type (0 when consistent).
  function  subledger_diff(p_company_id in number, p_party_type in varchar2) return number;

  function  asset_create(p_company_id in number, p_name in varchar2, p_asset_category_id in number, p_acquisition_date in date,
                         p_cost in number, p_residual in number default null, p_life_months in number default null,
                         p_cost_center_id in number default null, p_branch_id in number default null) return number;
  -- p_source_account_id: the account credited (e.g. capital work in progress). Null when the cost is already in the
  -- asset account (bought through a supplier invoice coded to it): the asset is then registered without a journal.
  procedure asset_capitalise(p_asset_id in number, p_date in date, p_source_account_id in number default null);
  -- Depreciation of every capitalised asset of the company for one period (once per asset and period).
  function  depreciation_run(p_company_id in number, p_period_id in number) return number;
  procedure asset_dispose(p_asset_id in number, p_date in date, p_proceeds in number, p_proceeds_account_id in number);
  function  monthly_depreciation(p_asset_id in number) return number;
end AFD_FIN_CLOSE;
/
create or replace package body AFD_FIN_CLOSE as
  function per(p_id in number, p_lock in boolean default false) return AFD_CFG_ACCOUNTING_PERIODS%rowtype is
    p AFD_CFG_ACCOUNTING_PERIODS%rowtype;
  begin
    if p_lock then select * into p from AFD_CFG_ACCOUNTING_PERIODS where period_id = p_id for update;
    else select * into p from AFD_CFG_ACCOUNTING_PERIODS where period_id = p_id; end if;
    return p;
  exception when no_data_found then AFD_CORE.fail('Accounting period not found.');
  end;

  procedure put_check(p AFD_CFG_ACCOUNTING_PERIODS%rowtype, p_code in varchar2, p_result in varchar2, p_detail in varchar2) is
  begin
    AFD_FIN.enter;
    begin
      merge into AFD_FIN_CLOSE_CHECKS c using (select p.period_id pid, p_code code from dual) x
         on (c.period_id = x.pid and c.check_code = x.code)
       when matched then update set check_result = case when c.check_result = 'WAIVED' and p_result <> 'OK' then 'WAIVED' else p_result end,
                                    detail = substr(p_detail, 1, 1000), checked_by = AFD_CORE.app_user, checked_at = systimestamp
       when not matched then insert (company_id, period_id, check_code, check_result, detail, checked_by, checked_at)
                             values (p.company_id, p.period_id, p_code, p_result, substr(p_detail, 1, 1000), AFD_CORE.app_user, systimestamp);
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
  end;

  function subledger_diff(p_company_id in number, p_party_type in varchar2) return number is
    l_gl number; l_sub number;
  begin
    select nvl(sum(l.debit_base - l.credit_base), 0) into l_gl
      from AFD_FIN_JOURNAL_LINES l join AFD_FIN_JOURNALS j on j.journal_id = l.journal_id
     where j.company_id = p_company_id and j.doc_status in ('POSTED','REVERSED') and l.open_item_id is not null and l.party_type = p_party_type;
    select nvl(sum(open_amount_base), 0) into l_sub from AFD_FIN_OPEN_ITEMS
     where company_id = p_company_id and party_type = p_party_type and item_status <> 'CANCELLED';
    return case p_party_type when 'CUSTOMER' then l_gl - l_sub else -l_gl - l_sub end;
  end;

  function run_checks(p_period_id in number) return number is
    p AFD_CFG_ACCOUNTING_PERIODS%rowtype := per(p_period_id); n number; d number; d2 number; l_block pls_integer := 0;
  begin
    AFD_FIN.assert_any(p.company_id, 'ACCOUNTANT,FIN_CONTROLLER');
    select count(*) into n from AFD_FIN_JOURNALS where company_id = p.company_id and period_id = p.period_id
       and doc_status in ('DRAFT','SUBMITTED','APPROVED');
    put_check(p, 'UNPOSTED_JOURNALS', case when n = 0 then 'OK' else 'BLOCKING' end, n || ' unposted journal(s) dated in the period.');
    select count(*) into n from AFD_FIN_EVENT_LOG l join AFD_INTEGRATION_EVENTS x on x.event_id = l.event_id
     where l.company_id = p.company_id and l.fin_status in ('PENDING','FAILED') and trunc(x.created_at) <= p.end_date;
    put_check(p, 'PENDING_EVENTS', case when n = 0 then 'OK' else 'BLOCKING' end, n || ' business event(s) not yet posted (pending or failed).');
    select count(*) into n from AFD_FIN_VOUCHERS where company_id = p.company_id and voucher_date <= p.end_date
       and doc_status in ('DRAFT','SUBMITTED','APPROVED');
    put_check(p, 'OPEN_VOUCHERS', case when n = 0 then 'OK' else 'WARNING' end, n || ' voucher(s) not posted.');
    select nvl(sum(l.debit_base), 0) - nvl(sum(l.credit_base), 0) into d
      from AFD_FIN_JOURNAL_LINES l join AFD_FIN_JOURNALS j on j.journal_id = l.journal_id
     where j.company_id = p.company_id and j.period_id = p.period_id and j.doc_status in ('POSTED','REVERSED');
    put_check(p, 'TRIAL_BALANCE', case when d = 0 then 'OK' else 'BLOCKING' end, 'Debits minus credits of the period: ' || d);
    d := subledger_diff(p.company_id, 'CUSTOMER');
    put_check(p, 'AR_SUBLEDGER', case when d = 0 then 'OK' else 'BLOCKING' end, 'Receivable control lines minus open customer items: ' || d);
    d := subledger_diff(p.company_id, 'SUPPLIER');
    put_check(p, 'AP_SUBLEDGER', case when d = 0 then 'OK' else 'BLOCKING' end, 'Payable control lines minus open supplier items: ' || d);
    select count(*) into n from AFD_FIN_BANK_STMT_LINES s where s.company_id = p.company_id and s.match_status = 'UNMATCHED' and s.txn_date <= p.end_date;
    put_check(p, 'BANK_RECONCILIATION', case when n = 0 then 'OK' else 'WARNING' end, n || ' bank statement line(s) not matched.');
    select count(*) into n from (select po_line_id from AFD_FIN_GRNI_LEDGER where company_id = p.company_id and entry_date <= p.end_date
                                  group by po_line_id having sum(value_base) <> 0 and min(entry_date) < p.end_date - 90);
    put_check(p, 'GRNI_AGEING', case when n = 0 then 'OK' else 'WARNING' end, n || ' order line(s) with a GRNI balance older than 90 days.');
    -- inventory ledger accounts against the stock ledger (differs until every historical stock event is posted)
    select nvl(sum(l.debit_base - l.credit_base), 0) into d
      from AFD_FIN_JOURNAL_LINES l join AFD_FIN_JOURNALS j on j.journal_id = l.journal_id
     where j.company_id = p.company_id and j.doc_status in ('POSTED','REVERSED') and j.journal_date <= p.end_date and l.role_code = 'INVENTORY';
    select nvl(sum(value_base), 0) into d2 from AFD_INV_LEDGER where company_id = p.company_id and posting_date <= p.end_date;
    put_check(p, 'INVENTORY_RECONCILIATION', case when abs(d - d2) <= AFD_FIN.settings(p.company_id).rounding_tolerance then 'OK' else 'WARNING' end,
              'Inventory accounts ' || d || ' / stock ledger ' || round(d2, 4) || ' (historical stock events posted only after review).');
    select count(*) into n from AFD_FIN_ASSETS a where a.company_id = p.company_id and a.asset_status = 'CAPITALISED'
       and a.capitalisation_date <= p.end_date and a.accumulated_dep < a.acquisition_cost - a.residual_value
       and not exists (select 1 from AFD_FIN_DEPRECIATION x where x.asset_id = a.asset_id and x.period_id = p.period_id);
    put_check(p, 'DEPRECIATION', case when n = 0 then 'OK' else 'WARNING' end, n || ' asset(s) without depreciation for the period.');
    select count(*) into n from AFD_FIN_JOURNALS where company_id = p.company_id and doc_status = 'POSTED' and reversed_by is null
       and auto_reverse_date is not null and auto_reverse_date <= p.end_date;
    put_check(p, 'AUTO_REVERSALS', case when n = 0 then 'OK' else 'WARNING' end, n || ' accrual(s) due for automatic reversal not yet reversed.');
    select count(*) into l_block from AFD_FIN_CLOSE_CHECKS where period_id = p.period_id and check_result = 'BLOCKING';
    return l_block;
  end;

  procedure waive_check(p_close_check_id in number, p_reason in varchar2) is
    c AFD_FIN_CLOSE_CHECKS%rowtype;
  begin
    select * into c from AFD_FIN_CLOSE_CHECKS where close_check_id = p_close_check_id for update;
    AFD_FIN.assert_cap(c.company_id, 'FIN_CONTROLLER');
    if c.check_code in ('TRIAL_BALANCE','UNPOSTED_JOURNALS','AR_SUBLEDGER','AP_SUBLEDGER') then
      AFD_CORE.fail('This check protects the integrity of the ledger and cannot be waived.');
    end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for the waiver.'); end if;
    AFD_FIN.enter;
    begin
      update AFD_FIN_CLOSE_CHECKS set check_result = 'WAIVED', detail = substr(detail || ' | Waived: ' || p_reason, 1, 1000)
       where close_check_id = c.close_check_id;
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
  exception when no_data_found then AFD_CORE.fail('Check not found.');
  end;

  procedure set_status(p AFD_CFG_ACCOUNTING_PERIODS%rowtype, p_action in varchar2, p_to in varchar2, p_reason in varchar2) is
  begin
    update AFD_CFG_ACCOUNTING_PERIODS set status = p_to where period_id = p.period_id;
    AFD_FIN.enter;
    begin
      insert into AFD_FIN_PERIOD_ACTIONS (company_id, period_id, action_code, from_status, to_status, reason)
      values (p.company_id, p.period_id, p_action, p.status, p_to, substr(p_reason, 1, 400));
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    AFD_FIN.hist(p.company_id, 'ACCOUNTING_PERIOD', p.period_id, p.period_name, p_action, p.status, p_to, p_reason);
  end;

  procedure close_period(p_period_id in number, p_reason in varchar2 default null) is
    p AFD_CFG_ACCOUNTING_PERIODS%rowtype := per(p_period_id, true); n number;
  begin
    AFD_FIN.assert_cap(p.company_id, 'FIN_CONTROLLER');
    if p.status <> 'OPEN' then AFD_CORE.fail('The period is already ' || lower(p.status) || '.'); end if;
    n := run_checks(p.period_id);
    if n > 0 then AFD_CORE.fail(n || ' blocking check(s) remain. Resolve or waive them on the closing checklist.'); end if;
    set_status(p, 'CLOSE', 'CLOSED', p_reason);
  end;

  procedure lock_period(p_period_id in number, p_reason in varchar2 default null) is
    p AFD_CFG_ACCOUNTING_PERIODS%rowtype := per(p_period_id, true);
  begin
    AFD_FIN.assert_cap(p.company_id, 'FIN_CONTROLLER');
    if p.status <> 'CLOSED' then AFD_CORE.fail('Close the period before locking it.'); end if;
    set_status(p, 'LOCK', 'LOCKED', p_reason);
  end;

  procedure reopen_period(p_period_id in number, p_reason in varchar2) is
    p AFD_CFG_ACCOUNTING_PERIODS%rowtype := per(p_period_id, true); n number;
  begin
    AFD_FIN.assert_cap(p.company_id, 'FIN_CONTROLLER');
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for reopening the period.'); end if;
    if p.status = 'OPEN' then return; end if;
    if p.status = 'LOCKED' and not AFD_FIN.has_cap(p.company_id, 'ADMIN') then
      AFD_CORE.fail('A locked period can be reopened only by a Finance administrator.', -20100);
    end if;
    select count(*) into n from AFD_CFG_FINANCIAL_YEARS where fy_id = p.fy_id and status = 'CLOSED';
    if n > 0 then AFD_CORE.fail('The financial year is closed. Its periods cannot be reopened.'); end if;
    set_status(p, 'REOPEN', 'OPEN', p_reason);
  end;

  function year_close(p_fy_id in number, p_reason in varchar2) return number is
    y AFD_CFG_FINANCIAL_YEARS%rowtype; p AFD_CFG_ACCOUNTING_PERIODS%rowtype; n number; l_j number; l_line number; l_no varchar2(30);
    l_net number := 0; l_re number;
  begin
    select * into y from AFD_CFG_FINANCIAL_YEARS where fy_id = p_fy_id for update;
    AFD_FIN.assert_cap(y.company_id, 'FIN_CONTROLLER');
    if y.status = 'CLOSED' then AFD_CORE.fail('The financial year is already closed.'); end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason (approval reference).'); end if;
    select * into p from AFD_CFG_ACCOUNTING_PERIODS where fy_id = y.fy_id
       and period_no = (select max(period_no) from AFD_CFG_ACCOUNTING_PERIODS where fy_id = y.fy_id) for update;
    select count(*) into n from AFD_CFG_ACCOUNTING_PERIODS where fy_id = y.fy_id and period_id <> p.period_id and status = 'OPEN';
    if n > 0 then AFD_CORE.fail(n || ' earlier period(s) of the year are still open. Close them first.'); end if;
    if p.status <> 'OPEN' then AFD_CORE.fail('The last period must be open to receive the closing journal.'); end if;
    n := run_checks(p.period_id);
    if n > 0 then AFD_CORE.fail(n || ' blocking check(s) remain for the last period.'); end if;
    l_re := AFD_FIN.account(y.company_id, 'RETAINED_EARNINGS', y.end_date);
    l_j := AFD_FIN_GL.new_journal(y.company_id, 'CLOSING', y.end_date, AFD_FIN.base_currency(y.company_id), 1,
                                  substr('Year-end close ' || y.fy_code || ': ' || p_reason, 1, 400), 'FINANCE', 'YEAR_CLOSE', y.fy_id, y.fy_code,
                                  'YEAR_CLOSE:' || y.fy_id);
    for a in (select l.account_ref_id, sum(l.debit_base - l.credit_base) bal
                from AFD_FIN_JOURNAL_LINES l join AFD_FIN_JOURNALS j on j.journal_id = l.journal_id
                join AFD_ACCOUNT_REFS r on r.account_ref_id = l.account_ref_id
               where j.company_id = y.company_id and j.doc_status in ('POSTED','REVERSED') and j.journal_date between y.start_date and y.end_date
                 and r.account_type in ('REVENUE','COGS','EXPENSE','OTHER_INCOME','OTHER_EXPENSE')
               group by l.account_ref_id having sum(l.debit_base - l.credit_base) <> 0) loop
      l_line := AFD_FIN_GL.line_signed(l_j, a.account_ref_id, -a.bal, 'Close to retained earnings', p_amount_txn => abs(a.bal));
      l_net := l_net + a.bal;
    end loop;
    if l_net <> 0 or AFD_FIN_GL.imbalance(l_j) <> 0 then
      l_line := AFD_FIN_GL.line_signed(l_j, l_re, l_net, case when l_net < 0 then 'Profit for the year' else 'Loss for the year' end,
                                       'RETAINED_EARNINGS', p_amount_txn => abs(l_net));
    end if;
    select count(*) into n from AFD_FIN_JOURNAL_LINES where journal_id = l_j;
    if n > 0 then l_no := AFD_FIN_GL.post_system(l_j); end if;
    set_status(p, 'YEAR_CLOSE', 'CLOSED', p_reason);
    update AFD_CFG_FINANCIAL_YEARS set status = 'CLOSED' where fy_id = y.fy_id;
    return case when n > 0 then l_j end;
  exception when no_data_found then AFD_CORE.fail('Financial year not found.');
  end;

  function revalue(p_period_id in number) return number is
    p AFD_CFG_ACCOUNTING_PERIODS%rowtype := per(p_period_id); l_cur varchar2(3); l_j number; l_line number; l_no varchar2(30);
    l_total number := 0; n pls_integer := 0; l_id number; l_rate number; l_diff number;
  begin
    AFD_FIN.assert_cap(p.company_id, 'FIN_CONTROLLER');
    select count(*) into n from AFD_FIN_REVALUATIONS where company_id = p.company_id and period_id = p.period_id;
    if n > 0 then AFD_CORE.fail('The period is already revalued.'); end if;
    l_cur := AFD_FIN.base_currency(p.company_id);
    l_j := AFD_FIN_GL.new_journal(p.company_id, 'REVALUATION', p.end_date, l_cur, 1, 'Unrealised exchange differences ' || p.period_name,
                                  'FINANCE', 'REVALUATION', p.period_id, p.period_name, 'REVAL:' || p.period_id,
                                  p_auto_reverse_date => p.end_date + 1);
    n := 0;
    for g in (select i.account_ref_id, i.party_type, i.party_id, i.currency_code, sum(i.open_amount) open_amt, sum(i.open_amount_base) open_base
                from AFD_FIN_OPEN_ITEMS i
               where i.company_id = p.company_id and i.item_status in ('OPEN','PARTIAL') and i.currency_code <> l_cur and i.doc_date <= p.end_date
               group by i.account_ref_id, i.party_type, i.party_id, i.currency_code) loop
      l_rate := AFD_CORE.fx_rate(p.company_id, g.currency_code, l_cur, p.end_date);
      l_diff := AFD_FIN.round_base(p.company_id, g.open_amt * l_rate) - g.open_base;
      if l_diff <> 0 then
        -- receivables are debit balances, payables credit balances: the control account moves with the item value
        l_diff := case g.party_type when 'CUSTOMER' then l_diff else -l_diff end;
        l_line := AFD_FIN_GL.line_signed(l_j, g.account_ref_id, l_diff, 'Revaluation ' || g.currency_code || ' at ' || l_rate, null,
                                         g.party_type, g.party_id, p_amount_txn => 0);
        l_total := l_total + l_diff; n := n + 1;
      end if;
    end loop;
    if n = 0 then
      AFD_FIN.enter;
      begin
        update AFD_FIN_JOURNALS set doc_status = 'CANCELLED', source_key = null where journal_id = l_j;
      exception when others then AFD_FIN.leave; raise;
      end;
      AFD_FIN.leave;
      l_j := null;
    else
      l_line := AFD_FIN_GL.line_signed(l_j, AFD_FIN.account(p.company_id, 'FX_UNREALISED', p.end_date), -l_total, 'Unrealised exchange difference',
                                       'FX_UNREALISED', p_amount_txn => 0);
      l_no := AFD_FIN_GL.post_system(l_j);
    end if;
    AFD_FIN.enter;
    begin
      insert into AFD_FIN_REVALUATIONS (company_id, period_id, revaluation_date, items_count, difference_base, journal_id)
      values (p.company_id, p.period_id, p.end_date, n, l_total, l_j) returning revaluation_id into l_id;
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    return l_id;
  end;

  ---------------------------------------------------------------- fixed assets
  function asset(p_id in number, p_lock in boolean default false) return AFD_FIN_ASSETS%rowtype is
    a AFD_FIN_ASSETS%rowtype;
  begin
    if p_lock then select * into a from AFD_FIN_ASSETS where asset_id = p_id for update;
    else select * into a from AFD_FIN_ASSETS where asset_id = p_id; end if;
    return a;
  exception when no_data_found then AFD_CORE.fail('Asset not found.');
  end;

  function asset_create(p_company_id in number, p_name in varchar2, p_asset_category_id in number, p_acquisition_date in date,
                        p_cost in number, p_residual in number default null, p_life_months in number default null,
                        p_cost_center_id in number default null, p_branch_id in number default null) return number is
    c AFD_FIN_ASSET_CATEGORIES%rowtype; l_id number; l_code varchar2(60);
  begin
    AFD_FIN.assert_any(p_company_id, 'ACCOUNTANT,FIN_CONTROLLER');
    select * into c from AFD_FIN_ASSET_CATEGORIES where asset_category_id = p_asset_category_id and company_id = p_company_id and status = 'ACTIVE';
    if trim(p_name) is null or nvl(p_cost, 0) <= 0 or p_acquisition_date is null then
      AFD_CORE.fail('Enter the asset name, acquisition date and a positive cost.');
    end if;
    l_code := AFD_CORE.next_doc_no(p_company_id, 'FIXED_ASSET', p_acquisition_date);
    AFD_FIN.enter;
    begin
      insert into AFD_FIN_ASSETS (company_id, asset_code, asset_name, asset_category_id, branch_id, cost_center_id, acquisition_date,
                                  acquisition_cost, residual_value, useful_life_months, dep_method)
      values (p_company_id, l_code, trim(p_name), c.asset_category_id, p_branch_id,
              p_cost_center_id, p_acquisition_date, p_cost, nvl(p_residual, AFD_FIN.round_base(p_company_id, p_cost * c.residual_pct / 100)),
              nvl(p_life_months, c.useful_life_months), c.dep_method)
      returning asset_id into l_id;
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    return l_id;
  exception when no_data_found then AFD_CORE.fail('Choose an active asset category of this company.');
  end;

  procedure asset_capitalise(p_asset_id in number, p_date in date, p_source_account_id in number default null) is
    a AFD_FIN_ASSETS%rowtype := asset(p_asset_id, true); c AFD_FIN_ASSET_CATEGORIES%rowtype; l_j number; l_line number; l_no varchar2(30);
  begin
    AFD_FIN.assert_any(a.company_id, 'ACCOUNTANT,FIN_CONTROLLER');
    if a.asset_status <> 'DRAFT' then AFD_CORE.fail('Only a draft asset can be capitalised.'); end if;
    select * into c from AFD_FIN_ASSET_CATEGORIES where asset_category_id = a.asset_category_id;
    if p_source_account_id is not null then
      l_j := AFD_FIN_GL.new_journal(a.company_id, 'AUTO', p_date, AFD_FIN.base_currency(a.company_id), 1, 'Capitalisation ' || a.asset_code || ' ' || a.asset_name,
                                    'FINANCE', 'FIXED_ASSET', a.asset_id, a.asset_code, 'ASSET_CAP:' || a.asset_id);
      l_line := AFD_FIN_GL.line_signed(l_j, c.asset_account_id, a.acquisition_cost, a.asset_name, p_cost_center_id => a.cost_center_id);
      l_line := AFD_FIN_GL.line_signed(l_j, p_source_account_id, -a.acquisition_cost, 'Capitalised to ' || a.asset_code);
      l_no := AFD_FIN_GL.post_system(l_j);
    end if;
    AFD_FIN.enter;
    begin
      update AFD_FIN_ASSETS set asset_status = 'CAPITALISED', capitalisation_date = p_date, capitalisation_journal_id = l_j where asset_id = a.asset_id;
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    AFD_FIN.hist(a.company_id, 'FIXED_ASSET', a.asset_id, a.asset_code, 'CAPITALISED', 'DRAFT', 'CAPITALISED');
  end;

  function monthly_depreciation(p_asset_id in number) return number is
    a AFD_FIN_ASSETS%rowtype := asset(p_asset_id); c AFD_FIN_ASSET_CATEGORIES%rowtype; l number; l_left number;
  begin
    select * into c from AFD_FIN_ASSET_CATEGORIES where asset_category_id = a.asset_category_id;
    l_left := a.acquisition_cost - a.residual_value - a.accumulated_dep;
    if l_left <= 0 then return 0; end if;
    if a.dep_method = 'SLM' then
      l := (a.acquisition_cost - a.residual_value) / a.useful_life_months;
    else
      l := (a.acquisition_cost - a.accumulated_dep) * c.wdv_rate_pct / 100 / 12;
    end if;
    return least(AFD_FIN.round_base(a.company_id, l), l_left);
  end;

  function depreciation_run(p_company_id in number, p_period_id in number) return number is
    p AFD_CFG_ACCOUNTING_PERIODS%rowtype := per(p_period_id); l_j number; l_line number; l_no varchar2(30); l_amt number; n pls_integer := 0;
  begin
    AFD_FIN.assert_any(p_company_id, 'ACCOUNTANT,FIN_CONTROLLER');
    if p.company_id <> p_company_id then AFD_CORE.fail('The period belongs to another company.', -20100); end if;
    for a in (select x.*, c.accum_dep_account_id, c.dep_expense_account_id from AFD_FIN_ASSETS x
                join AFD_FIN_ASSET_CATEGORIES c on c.asset_category_id = x.asset_category_id
               where x.company_id = p_company_id and x.asset_status = 'CAPITALISED' and x.capitalisation_date <= p.end_date
                 and not exists (select 1 from AFD_FIN_DEPRECIATION d where d.asset_id = x.asset_id and d.period_id = p.period_id
                                    and d.dep_status = 'POSTED')
               order by x.asset_id for update of x.accumulated_dep skip locked) loop
      l_amt := monthly_depreciation(a.asset_id);
      if l_amt > 0 then
        if l_j is null then
          l_j := AFD_FIN_GL.new_journal(p_company_id, 'DEPRECIATION', p.end_date, AFD_FIN.base_currency(p_company_id), 1,
                                        'Depreciation ' || p.period_name, 'FINANCE', 'DEPRECIATION', p.period_id, p.period_name,
                                        'DEP:' || p.period_id || ':' || to_char(systimestamp, 'YYYYMMDDHH24MISSFF3'));
        end if;
        l_line := AFD_FIN_GL.line_signed(l_j, a.dep_expense_account_id, l_amt, a.asset_code || ' ' || a.asset_name, p_cost_center_id => a.cost_center_id);
        l_line := AFD_FIN_GL.line_signed(l_j, a.accum_dep_account_id, -l_amt, a.asset_code || ' accumulated depreciation');
        AFD_FIN.enter;
        begin
          insert into AFD_FIN_DEPRECIATION (asset_id, company_id, period_id, amount, journal_id) values (a.asset_id, p_company_id, p.period_id, l_amt, l_j);
          update AFD_FIN_ASSETS set accumulated_dep = accumulated_dep + l_amt where asset_id = a.asset_id;
        exception when others then AFD_FIN.leave; raise;
        end;
        AFD_FIN.leave;
        n := n + 1;
      end if;
    end loop;
    if l_j is not null then l_no := AFD_FIN_GL.post_system(l_j); end if;
    return n;
  end;

  procedure asset_dispose(p_asset_id in number, p_date in date, p_proceeds in number, p_proceeds_account_id in number) is
    a AFD_FIN_ASSETS%rowtype := asset(p_asset_id, true); c AFD_FIN_ASSET_CATEGORIES%rowtype; l_j number; l_line number; l_no varchar2(30);
    l_gain number;
  begin
    AFD_FIN.assert_cap(a.company_id, 'FIN_CONTROLLER');
    if a.asset_status <> 'CAPITALISED' then AFD_CORE.fail('Only a capitalised asset can be disposed of.'); end if;
    if nvl(p_proceeds, 0) < 0 then AFD_CORE.fail('Proceeds cannot be negative.'); end if;
    if nvl(p_proceeds, 0) > 0 and p_proceeds_account_id is null then AFD_CORE.fail('Choose the account that received the proceeds.'); end if;
    select * into c from AFD_FIN_ASSET_CATEGORIES where asset_category_id = a.asset_category_id;
    l_j := AFD_FIN_GL.new_journal(a.company_id, 'AUTO', p_date, AFD_FIN.base_currency(a.company_id), 1, 'Disposal ' || a.asset_code || ' ' || a.asset_name,
                                  'FINANCE', 'FIXED_ASSET', a.asset_id, a.asset_code, 'ASSET_DISP:' || a.asset_id);
    l_line := AFD_FIN_GL.line_signed(l_j, c.accum_dep_account_id, a.accumulated_dep, 'Accumulated depreciation');
    if nvl(p_proceeds, 0) > 0 then l_line := AFD_FIN_GL.line_signed(l_j, p_proceeds_account_id, p_proceeds, 'Proceeds'); end if;
    l_line := AFD_FIN_GL.line_signed(l_j, c.asset_account_id, -a.acquisition_cost, 'Cost of ' || a.asset_code);
    l_gain := nvl(p_proceeds, 0) - (a.acquisition_cost - a.accumulated_dep);
    if l_gain <> 0 then
      l_line := AFD_FIN_GL.line_signed(l_j, AFD_FIN.account(a.company_id, 'ASSET_DISPOSAL', p_date), -l_gain,
                                       case when l_gain > 0 then 'Gain on disposal' else 'Loss on disposal' end, 'ASSET_DISPOSAL');
    end if;
    l_no := AFD_FIN_GL.post_system(l_j);
    AFD_FIN.enter;
    begin
      update AFD_FIN_ASSETS set asset_status = 'DISPOSED', disposal_date = p_date, disposal_proceeds = nvl(p_proceeds, 0), disposal_journal_id = l_j
       where asset_id = a.asset_id;
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    AFD_FIN.hist(a.company_id, 'FIXED_ASSET', a.asset_id, a.asset_code, 'DISPOSED', 'CAPITALISED', 'DISPOSED');
  end;
end AFD_FIN_CLOSE;
/
