-- Al Fattah ERP — Finance user interface helpers and financial statements.
-- Read-only: nothing in this package posts, approves or changes data. Every function reads through the Finance
-- views (rows of the user's Finance companies only) and returns escaped HTML or numbers for the pages and tests.
create or replace package AFD_FIN_UI as
  procedure handle_error(p_code in number, p_message in varchar2);
  function  money(p_amount in number, p_currency in varchar2 default null) return varchar2;
  function  status_badge(p_status in varchar2) return varchar2;
  -- Page link of a Finance document, or of a Purchase, Inventory or Sales source document.
  function  doc_url(p_doc_type in varchar2, p_doc_id in number) return varchar2;
  -- 'Y' when the current user may perform the action on the document now (page button conditions only:
  -- the APIs check again).
  function  can(p_action in varchar2, p_doc_type in varchar2, p_doc_id in number) return varchar2;
  function  timeline_html(p_doc_type in varchar2, p_doc_id in number) return clob;
  function  dashboard_html return clob;
  function  setup_html(p_company_id in number) return clob;
  function  preview_html(p_json in clob) return clob;
  function  brs_html(p_bank_account_id in number, p_as_of in date) return clob;
  -- Statements. Amounts are in the company base currency from posted (and later reversed) journals.
  function  gl_url(p_company_id in number, p_account_ref_id in number, p_from in date, p_to in date) return varchar2;
  function  trial_balance_html(p_company_id in number, p_from in date, p_to in date) return clob;
  function  profit_loss_html(p_company_id in number, p_from in date, p_to in date) return clob;
  function  balance_sheet_html(p_company_id in number, p_as_of in date) return clob;
  function  cash_flow_html(p_company_id in number, p_from in date, p_to in date) return clob;
  function  ageing_html(p_company_id in number, p_party_type in varchar2) return clob;
  -- Figures behind the statements (also used by the tests to prove that the statements reconcile).
  -- pl_net: profit of the period before year-end closing entries; type_total: cumulative balance (ASSET as debit,
  -- the others as credit; 'PL' = profit not yet closed to retained earnings).
  function  pl_net(p_company_id in number, p_from in date, p_to in date) return number;
  function  type_total(p_company_id in number, p_type in varchar2, p_as_of in date) return number;
  function  bs_difference(p_company_id in number, p_as_of in date) return number;
  function  cash_balance(p_company_id in number, p_as_of in date) return number;
  function  cash_flow_total(p_company_id in number, p_from in date, p_to in date, p_category in varchar2 default null) return number;
end AFD_FIN_UI;
/
create or replace package body AFD_FIN_UI as

  procedure handle_error(p_code in number, p_message in varchar2) is
  begin
    AFD_PUR_UI.handle_error(p_code, p_message);
  end;

  function money(p_amount in number, p_currency in varchar2 default null) return varchar2 is
  begin
    if p_amount is null then return null; end if;
    return case when p_currency is not null then p_currency || ' ' end || to_char(p_amount, 'FM999G999G999G999G990D00');
  end;

  function amt(p_amount in number) return varchar2 is
  begin
    return case when nvl(p_amount, 0) = 0 then '<span class="af-muted">-</span>'
                when p_amount < 0 then '(' || to_char(-p_amount, 'FM999G999G999G999G990D00') || ')'
                else to_char(p_amount, 'FM999G999G999G999G990D00') end;
  end;

  function status_badge(p_status in varchar2) return varchar2 is
  begin
    return AFD_PUR_UI.status_badge(p_status);
  end;

  function visible(p_company_id in number) return boolean is
  begin
    return p_company_id is not null and AFD_FIN.has_cap(p_company_id, 'VIEWER');
  end;

  function denied return clob is
  begin
    return '<p class="af-muted">Choose a company whose Finance records you may view.</p>';
  end;

  function doc_url(p_doc_type in varchar2, p_doc_id in number) return varchar2 is
  begin
    if p_doc_id is null then return null; end if;
    case
      when p_doc_type = 'JOURNAL' then
        return apex_page.get_url(p_page => 50101, p_clear_cache => '50101', p_items => 'P50101_JOURNAL_ID', p_values => to_char(p_doc_id));
      when p_doc_type in ('FIN_PAYMENT','FIN_RECEIPT','FIN_CONTRA','PETTY_CASH','VOUCHER') then
        return apex_page.get_url(p_page => 50201, p_clear_cache => '50201', p_items => 'P50201_VOUCHER_ID', p_values => to_char(p_doc_id));
      when p_doc_type = 'FIXED_ASSET' then
        return apex_page.get_url(p_page => 50601, p_clear_cache => '50601', p_items => 'P50601_ASSET_ID', p_values => to_char(p_doc_id));
      else
        return AFD_SAL_UI.doc_url(p_doc_type, p_doc_id);   -- Sales, then Inventory, then Purchase documents
    end case;
  exception when others then
    return null;
  end;

  function can(p_action in varchar2, p_doc_type in varchar2, p_doc_id in number) return varchar2 is
    l_co number; l_status varchar2(20); l_type varchar2(20); l_matched number := 0;
    function cap(p varchar2) return boolean is begin return AFD_FIN.has_cap(l_co, p); end;
  begin
    if p_doc_id is null then return 'N'; end if;
    if p_doc_type = 'JOURNAL' then
      select company_id, doc_status, journal_type into l_co, l_status, l_type from AFD_FIN_JOURNALS_V where journal_id = p_doc_id;
      return case
               when p_action in ('EDIT','SUBMIT') then
                 case when l_status in ('DRAFT','REJECTED') and not AFD_FIN_GL.is_system_type(l_type) and (cap('ACCOUNTANT') or cap('FIN_CONTROLLER')) then 'Y' else 'N' end
               when p_action = 'CANCEL' then
                 case when l_status in ('DRAFT','REJECTED','SUBMITTED','APPROVED') and not AFD_FIN_GL.is_system_type(l_type) and (cap('ACCOUNTANT') or cap('FIN_CONTROLLER')) then 'Y' else 'N' end
               when p_action = 'REVERSE' then
                 case when l_status = 'POSTED' and (cap('ACCOUNTANT') or cap('FIN_CONTROLLER')) then 'Y' else 'N' end
               else 'N' end;
    elsif p_doc_type = 'VOUCHER' then
      select v.company_id, v.doc_status, v.voucher_type into l_co, l_status, l_type from AFD_FIN_VOUCHERS_V v where v.voucher_id = p_doc_id;
      select count(*) into l_matched from AFD_FIN_BANK_STMT_LINES s join AFD_FIN_JOURNAL_LINES l on l.line_id = s.matched_line_id
       join AFD_FIN_VOUCHERS v on v.journal_id = l.journal_id where v.voucher_id = p_doc_id and s.match_status = 'MATCHED';
      return case
               when p_action in ('EDIT','SUBMIT') then
                 case when l_status = 'DRAFT' and (cap('CASHIER') or cap('AR_CLERK') or cap('ACCOUNTANT') or cap('FIN_CONTROLLER')) then 'Y' else 'N' end
               when p_action = 'CANCEL' then
                 case when l_status in ('DRAFT','SUBMITTED','APPROVED') and (cap('CASHIER') or cap('AR_CLERK') or cap('ACCOUNTANT') or cap('FIN_CONTROLLER')) then 'Y' else 'N' end
               when p_action = 'REVERSE' then
                 case when l_status = 'POSTED' and l_matched = 0 and (cap('ACCOUNTANT') or cap('FIN_CONTROLLER')) then 'Y' else 'N' end
               else 'N' end;
    elsif p_doc_type = 'FIXED_ASSET' then
      select company_id, asset_status into l_co, l_status from AFD_FIN_ASSETS where asset_id = p_doc_id;
      if not visible(l_co) then return 'N'; end if;
      return case
               when p_action = 'CAPITALISE' then case when l_status = 'DRAFT' and cap('FIN_CONTROLLER') then 'Y' else 'N' end
               when p_action = 'DISPOSE' then case when l_status = 'CAPITALISED' and cap('FIN_CONTROLLER') then 'Y' else 'N' end
               else 'N' end;
    end if;
    return 'N';
  exception when no_data_found then
    return 'N';
  end;

  function timeline_html(p_doc_type in varchar2, p_doc_id in number) return clob is
    l clob; n pls_integer := 0;
    l_types varchar2(200) := case when p_doc_type = 'VOUCHER' then 'FIN_PAYMENT,FIN_RECEIPT,FIN_CONTRA,PETTY_CASH' else p_doc_type end;
  begin
    if p_doc_id is null then return null; end if;
    l := '<div class="af-timeline"><h3 class="af-section-title">Approvals</h3><ol class="af-timeline__list">';
    for t in (select t.cycle_no, t.level_no, t.level_name, t.status, t.acted_by, t.acted_at, t.comments
                from AFD_APPROVAL_TASKS t
               where t.doc_id = p_doc_id and t.module_code = 'FINANCE'
                 and t.doc_type in (select column_value from table(apex_string.split(l_types, ',')))
                 and t.company_id in (select company_id from AFD_FIN_MY_COMPANIES_V)
               order by t.cycle_no desc, t.level_no) loop
      n := n + 1;
      l := l || '<li class="af-timeline__item af-timeline__item--' || lower(t.status) || '"><strong>Cycle ' || t.cycle_no
             || ' · Level ' || t.level_no || ' · ' || apex_escape.html(t.level_name) || '</strong> ' || status_badge(t.status)
             || case when t.acted_by is not null then '<span class="af-muted"> by ' || apex_escape.html(t.acted_by) || ' · '
                     || to_char(t.acted_at, 'YYYY-MM-DD HH24:MI') || ' UTC</span>' end
             || case when t.comments is not null then '<p>' || apex_escape.html(t.comments) || '</p>' end || '</li>';
    end loop;
    if n = 0 then l := l || '<li class="af-muted">No approval requested.</li>'; end if;
    l := l || '</ol><h3 class="af-section-title">History</h3><ol class="af-timeline__list">';
    n := 0;
    for h in (select action, to_status, remarks, performed_by, performed_at from AFD_FIN_HISTORY_V
               where doc_id = p_doc_id and doc_type in (select column_value from table(apex_string.split(l_types, ',')))
               order by history_id desc fetch first 40 rows only) loop
      n := n + 1;
      l := l || '<li class="af-timeline__item"><strong>' || apex_escape.html(initcap(replace(h.action, '_', ' '))) || '</strong>'
             || case when h.to_status is not null then ' ' || status_badge(h.to_status) end
             || '<span class="af-muted"> ' || apex_escape.html(h.performed_by) || ' · ' || to_char(h.performed_at, 'YYYY-MM-DD HH24:MI') || ' UTC</span>'
             || case when h.remarks is not null then '<p>' || apex_escape.html(h.remarks) || '</p>' end || '</li>';
    end loop;
    if n = 0 then l := l || '<li class="af-muted">No history yet.</li>'; end if;
    return l || '</ol></div>';
  end;

  function kpi(p_label in varchar2, p_value in varchar2, p_url in varchar2 default null, p_tone in varchar2 default null) return varchar2 is
  begin
    return case when p_url is not null then '<a href="' || apex_escape.html_attribute(p_url) || '"' else '<div' end
        || ' class="af-kpi' || case when p_tone is not null then ' af-kpi--' || p_tone end || '"><div>'
        || '<span class="af-kpi__label">' || apex_escape.html(p_label) || '</span><strong class="af-kpi__value">' || p_value || '</strong>'
        || '</div>' || case when p_url is not null then '</a>' else '</div>' end;
  end;

  function dashboard_html return clob is
    l clob; o clob; n pls_integer := 0;
    l_pending number; l_failed number; l_hist number; l_jnl number; l_vch number; l_ar number; l_ap number; l_cash number; l_appr number;
  begin
    -- Companies that do not post yet: one compact row each (status and the events waiting for go-live).
    for c in (select m.*, (select count(*) from AFD_FIN_EVENT_MONITOR_V e where e.company_id = m.company_id
                                and e.fin_status in ('PENDING','NOT_SYNCED','HISTORICAL')) waiting
                from AFD_FIN_MY_COMPANIES_V m where nvl(m.finance_status, 'SETUP') <> 'ACTIVE' order by m.legal_name) loop
      n := n + 1;
      o := o || '<tr><td>' || apex_escape.html(c.legal_name || ' (' || c.company_code || ')') || '</td><td>'
             || status_badge(nvl(c.finance_status, 'SETUP')) || '</td><td class="af-num">' || c.waiting || '</td><td>'
             || case when AFD_FIN.has_cap_y(c.company_id, 'FIN_CONTROLLER') = 'Y' then '<a href="' || apex_escape.html_attribute(apex_page.get_url(p_page => 50010,
                     p_items => 'P50010_COMPANY_ID', p_values => c.company_id)) || '">Set up</a>' end || '</td></tr>';
    end loop;
    for c in (select * from AFD_FIN_MY_COMPANIES_V where finance_status = 'ACTIVE' order by legal_name) loop
      n := n + 1;
      select count(case when fin_status in ('PENDING','NOT_SYNCED') then 1 end), count(case when fin_status = 'FAILED' then 1 end),
             count(case when fin_status = 'HISTORICAL' then 1 end)
        into l_pending, l_failed, l_hist from AFD_FIN_EVENT_MONITOR_V where company_id = c.company_id;
      select count(*) into l_jnl from AFD_FIN_JOURNALS where company_id = c.company_id and doc_status in ('DRAFT','SUBMITTED','APPROVED');
      select count(*) into l_vch from AFD_FIN_VOUCHERS where company_id = c.company_id and doc_status in ('DRAFT','SUBMITTED','APPROVED');
      select count(*) into l_appr from AFD_FIN_APPROVALS_V where company_id = c.company_id and can_act = 'Y';
      select nvl(sum(case when party_type = 'CUSTOMER' then open_amount_base end), 0), nvl(sum(case when party_type = 'SUPPLIER' then open_amount_base end), 0)
        into l_ar, l_ap from AFD_FIN_OPEN_ITEMS where company_id = c.company_id and item_status in ('OPEN','PARTIAL');
      l_cash := cash_balance(c.company_id, trunc(sysdate));
      l := l || '<section class="af-fin-company"><h2>' || apex_escape.html(c.legal_name || ' (' || c.company_code || ')') || ' '
             || status_badge(nvl(c.finance_status, 'SETUP'))
             || case when c.go_live_date is not null then ' <span class="af-muted">go-live ' || to_char(c.go_live_date, 'YYYY-MM-DD') || '</span>' end
             || '</h2><div class="af-kpis">'
             || kpi('Cash and bank', money(l_cash, c.base_currency), apex_page.get_url(p_page => 50300))
             || kpi('Receivables open', money(l_ar, c.base_currency), apex_page.get_url(p_page => 50806))
             || kpi('Payables open', money(-l_ap, c.base_currency), apex_page.get_url(p_page => 50807))
             || kpi('Waiting for your approval', to_char(l_appr), apex_page.get_url(p_page => 50050), case when l_appr > 0 then 'warning' end)
             || kpi('Unposted journals', to_char(l_jnl), apex_page.get_url(p_page => 50100))
             || kpi('Unposted vouchers', to_char(l_vch), apex_page.get_url(p_page => 50200))
             || kpi('Events to process', to_char(l_pending), apex_page.get_url(p_page => 50400), case when l_pending > 0 then 'info' end)
             || kpi('Failed events', to_char(l_failed), apex_page.get_url(p_page => 50400), case when l_failed > 0 then 'danger' end)
             || kpi('Historical events to review', to_char(l_hist), apex_page.get_url(p_page => 50400))
             || '</div></section>';
    end loop;
    if n = 0 then
      return '<p class="af-muted">You have no Finance access in any company. A Finance administrator grants it on the Finance access page.</p>';
    end if;
    if o is not null then
      l := l || '<section class="af-fin-company"><h2>Companies not posting yet</h2><table class="af-fin-table"><thead><tr><th>Company</th>'
             || '<th>Finance status</th><th class="af-num">Business events waiting</th><th></th></tr></thead><tbody>' || o || '</tbody></table>'
             || '<p class="af-muted">Business events are kept until Finance is active; events before the go-live date stay historical.</p></section>';
    end if;
    return l;
  end;

  function setup_html(p_company_id in number) return clob is
    s AFD_FIN_SETTINGS%rowtype; l clob; l_missing varchar2(4000); l_acc number; l_per number; l_bank number; l_hist number;
    function step(p_ok boolean, p_text varchar2) return varchar2 is
    begin
      return '<li class="af-check af-check--' || case when p_ok then 'ok">&#10003; ' else 'todo">&#9675; ' end || p_text || '</li>';
    end;
  begin
    if not visible(p_company_id) then return denied; end if;
    begin select * into s from AFD_FIN_SETTINGS where company_id = p_company_id;
    exception when no_data_found then s.finance_status := 'SETUP'; s.base_currency := AFD_FIN.base_currency(p_company_id);
    end;
    select count(*) into l_acc from AFD_ACCOUNT_REFS where company_id = p_company_id and posting_flag = 'Y';
    select count(*) into l_per from AFD_CFG_ACCOUNTING_PERIODS where company_id = p_company_id;
    select count(*) into l_bank from AFD_FIN_BANK_ACCOUNTS where company_id = p_company_id and status = 'ACTIVE';
    select count(*) into l_hist from AFD_FIN_EVENT_LOG where company_id = p_company_id and fin_status = 'HISTORICAL';
    l_missing := AFD_FIN.missing_roles(p_company_id);
    l := '<div class="af-doc-summary"><div><span>Finance status</span><strong>' || status_badge(s.finance_status) || '</strong></div>'
      || '<div><span>Base currency</span><strong>' || apex_escape.html(s.base_currency) || '</strong></div>'
      || '<div><span>Go-live date</span><strong>' || nvl(to_char(s.go_live_date, 'YYYY-MM-DD'), 'not set') || '</strong></div>'
      || '<div><span>Posting accounts</span><strong>' || l_acc || '</strong></div>'
      || '<div><span>Accounting periods</span><strong>' || l_per || '</strong></div>'
      || '<div><span>Bank and cash accounts</span><strong>' || l_bank || '</strong></div></div>'
      || '<ol class="af-checklist">'
      || step(l_acc > 0, 'Chart of accounts: add the standard template or your own accounts.')
      || step(l_missing is null, 'Map every required account role'
              || case when l_missing is not null then ': missing <code>' || apex_escape.html(substr(l_missing, 1, 1500)) || '</code>' end || '.')
      || step(l_per > 0, 'Accounting periods are generated from the Configuration financial years when Finance is activated.')
      || step(s.go_live_date is not null, 'Save the settings with a go-live date. Events before it stay historical and are never posted automatically.')
      || step(l_bank > 0, 'Add bank and cash accounts (optional before activation).')
      || step(s.finance_status = 'ACTIVE', 'Activate Finance (financial controller).')
      || '</ol>'
      || case when l_hist > 0 then '<div class="af-callout af-callout--info"><div>' || l_hist
              || ' historical event(s) wait for review on the integration monitor. They are posted only one by one, with a reason.</div></div>' end;
    return l;
  end;

  function preview_html(p_json in clob) return clob is
    o json_object_t; a json_array_t; e json_object_t; l clob; d number := 0; c number := 0;
  begin
    if p_json is null then return null; end if;
    o := json_object_t.parse(p_json);
    l := '<div class="af-doc-summary"><div><span>Result</span><strong>' || status_badge(o.get_string('result')) || '</strong></div>'
      || case when o.get_string('note') is not null then '<div><span>Note</span><strong>' || apex_escape.html(o.get_string('note')) || '</strong></div>' end
      || case when o.get_string('error') is not null then '<div><span>Error</span><strong>' || apex_escape.html(o.get_string('error')) || '</strong></div>' end
      || '</div>';
    if o.has('lines') and not o.get('lines').is_null then
      a := treat(o.get('lines') as json_array_t);
      l := l || '<table class="af-fin-table"><thead><tr><th>Account</th><th>Description</th><th class="af-num">Debit</th><th class="af-num">Credit</th></tr></thead><tbody>';
      for i in 0 .. a.get_size - 1 loop
        e := treat(a.get(i) as json_object_t);
        d := d + nvl(e.get_number('debit'), 0); c := c + nvl(e.get_number('credit'), 0);
        l := l || '<tr><td>' || apex_escape.html(e.get_string('account')) || '</td><td>' || apex_escape.html(e.get_string('description'))
               || '</td><td class="af-num">' || amt(e.get_number('debit')) || '</td><td class="af-num">' || amt(e.get_number('credit')) || '</td></tr>';
      end loop;
      l := l || '</tbody><tfoot><tr><th colspan="2">Total</th><th class="af-num">' || amt(d) || '</th><th class="af-num">' || amt(c)
             || '</th></tr></tfoot></table><p class="af-muted">Preview only: nothing was kept.</p>';
    end if;
    return l;
  end;

  function brs_html(p_bank_account_id in number, p_as_of in date) return clob is
    o json_object_t; l_cur varchar2(3);
    function row_(p_label varchar2, p_val number, p_strong boolean default false) return varchar2 is
    begin
      return '<tr><td>' || case when p_strong then '<strong>' || p_label || '</strong>' else p_label end || '</td><td class="af-num">'
          || case when p_strong then '<strong>' || amt(p_val) || '</strong>' else amt(p_val) end || '</td></tr>';
    end;
  begin
    if p_bank_account_id is null or p_as_of is null then return '<p class="af-muted">Choose a bank account and a date.</p>'; end if;
    o := json_object_t.parse(AFD_FIN_BANK.brs(p_bank_account_id, p_as_of));
    l_cur := o.get_string('currency');
    return '<table class="af-fin-table af-fin-statement"><caption>Bank reconciliation ' || apex_escape.html(o.get_string('bank_account'))
        || ' as of ' || o.get_string('as_of') || ' (' || apex_escape.html(l_cur) || ')</caption><tbody>'
        || row_('Balance as per books', o.get_number('book_balance'))
        || row_('Add / (less): bank entries not yet in the books', o.get_number('bank_lines_not_in_books'))
        || row_('Adjusted book balance', o.get_number('adjusted_book_balance'), true)
        || row_('Balance as per bank statement', o.get_number('bank_balance'))
        || row_('Add: receipts not yet credited by the bank', o.get_number('uncredited_receipts'))
        || row_('Less: payments not yet presented', -o.get_number('unpresented_payments'))
        || row_('Adjusted bank balance', o.get_number('adjusted_bank_balance'), true)
        || row_('Difference', o.get_number('difference'), true)
        || '</tbody></table>'
        || case when o.get_number('difference') = 0 then '<div class="af-callout af-callout--success"><div>The books and the bank agree.</div></div>'
                else '<div class="af-callout af-callout--warning"><div>Match or book the remaining lines to clear the difference.</div></div>' end;
  end;

  ---------------------------------------------------------------- statement figures
  function cash_account(p_control in varchar2, p_cf in varchar2) return boolean is
  begin
    return p_control in ('BANK','CASH') or p_cf = 'CASH';
  end;

  function pl_net(p_company_id in number, p_from in date, p_to in date) return number is
    l number;
  begin
    select -nvl(sum(net_base), 0) into l from AFD_FIN_LEDGER_V
     where company_id = p_company_id and journal_date between p_from and p_to and journal_type <> 'CLOSING'
       and account_type in ('REVENUE','COGS','EXPENSE','OTHER_INCOME','OTHER_EXPENSE');
    return l;
  end;

  function type_total(p_company_id in number, p_type in varchar2, p_as_of in date) return number is
    l number;
  begin
    select nvl(sum(net_base), 0) into l from AFD_FIN_LEDGER_V
     where company_id = p_company_id and journal_date <= p_as_of
       and (account_type = p_type or (p_type = 'PL' and account_type in ('REVENUE','COGS','EXPENSE','OTHER_INCOME','OTHER_EXPENSE')));
    return case when p_type in ('ASSET') then l else -l end;
  end;

  function bs_difference(p_company_id in number, p_as_of in date) return number is
  begin
    return type_total(p_company_id, 'ASSET', p_as_of) - type_total(p_company_id, 'LIABILITY', p_as_of)
         - type_total(p_company_id, 'EQUITY', p_as_of) - type_total(p_company_id, 'PL', p_as_of);
  end;

  function cash_balance(p_company_id in number, p_as_of in date) return number is
    l number;
  begin
    select nvl(sum(l.net_base), 0) into l
      from AFD_FIN_LEDGER_V l join AFD_ACCOUNT_REFS a on a.account_ref_id = l.account_ref_id
     where l.company_id = p_company_id and l.journal_date <= p_as_of
       and (a.control_type in ('BANK','CASH') or a.cash_flow_category = 'CASH');
    return l;
  end;

  -- Direct method: the cash movement of each journal is attributed to its other (non-cash) lines.
  function cash_flow_total(p_company_id in number, p_from in date, p_to in date, p_category in varchar2 default null) return number is
    l number;
  begin
    select -nvl(sum(l.net_base), 0) into l
      from AFD_FIN_LEDGER_V l join AFD_ACCOUNT_REFS a on a.account_ref_id = l.account_ref_id
     where l.company_id = p_company_id and l.journal_date between p_from and p_to
       and not (a.control_type in ('BANK','CASH') or a.cash_flow_category = 'CASH')
       and (p_category is null or nvl(a.cash_flow_category, 'OPERATING') = p_category)
       and exists (select 1 from AFD_FIN_JOURNAL_LINES x join AFD_ACCOUNT_REFS b on b.account_ref_id = x.account_ref_id
                    where x.journal_id = l.journal_id and (b.control_type in ('BANK','CASH') or b.cash_flow_category = 'CASH'));
    return l;
  end;

  function gl_url(p_company_id in number, p_account_ref_id in number, p_from in date, p_to in date) return varchar2 is
  begin
    return apex_page.get_url(p_page => 50802, p_clear_cache => '50802',
                             p_items => 'P50802_COMPANY_ID,P50802_ACCOUNT_ID,P50802_DATE_FROM,P50802_DATE_TO',
                             p_values => p_company_id || ',' || p_account_ref_id || ',' || to_char(p_from, 'YYYY-MM-DD') || ',' || to_char(p_to, 'YYYY-MM-DD'));
  end;

  function acct_link(p_company_id number, p_id number, p_label varchar2, p_from date, p_to date) return varchar2 is
  begin
    return '<a href="' || apex_escape.html_attribute(gl_url(p_company_id, p_id, p_from, p_to)) || '">' || apex_escape.html(p_label) || '</a>';
  end;

  function head(p_company_id number, p_title varchar2, p_period varchar2) return varchar2 is
    l_name varchar2(400); l_cur varchar2(3);
  begin
    select legal_name, base_currency into l_name, l_cur from AFD_FIN_MY_COMPANIES_V where company_id = p_company_id;
    return '<div class="af-fin-statement__head"><strong>' || apex_escape.html(l_name) || '</strong><span>' || apex_escape.html(p_title)
        || '</span><span class="af-muted">' || apex_escape.html(p_period) || ' · amounts in ' || l_cur || '</span></div>';
  end;

  function trial_balance_html(p_company_id in number, p_from in date, p_to in date) return clob is
    l clob; t_od number := 0; t_oc number := 0; t_pd number := 0; t_pc number := 0; t_cd number := 0; t_cc number := 0; n pls_integer := 0;
  begin
    if not visible(p_company_id) then return denied; end if;
    if p_from is null or p_to is null or p_from > p_to then return '<p class="af-muted">Choose a valid date range.</p>'; end if;
    l := head(p_company_id, 'Trial balance', to_char(p_from, 'YYYY-MM-DD') || ' to ' || to_char(p_to, 'YYYY-MM-DD'))
      || '<table class="af-fin-table af-fin-statement"><thead><tr><th>Account</th><th class="af-num">Opening Dr</th><th class="af-num">Opening Cr</th>'
      || '<th class="af-num">Debit</th><th class="af-num">Credit</th><th class="af-num">Closing Dr</th><th class="af-num">Closing Cr</th></tr></thead><tbody>';
    for r in (select account_ref_id, account_code, account_name,
                     sum(case when journal_date < p_from then net_base else 0 end) opening,
                     sum(case when journal_date >= p_from then debit_base else 0 end) dr,
                     sum(case when journal_date >= p_from then credit_base else 0 end) cr,
                     sum(net_base) closing
                from AFD_FIN_LEDGER_V where company_id = p_company_id and journal_date <= p_to
               group by account_ref_id, account_code, account_name
              having sum(case when journal_date < p_from then net_base else 0 end) <> 0
                  or sum(case when journal_date >= p_from then debit_base + credit_base else 0 end) <> 0
               order by account_code) loop
      n := n + 1;
      t_od := t_od + greatest(r.opening, 0); t_oc := t_oc + greatest(-r.opening, 0); t_pd := t_pd + r.dr; t_pc := t_pc + r.cr;
      t_cd := t_cd + greatest(r.closing, 0); t_cc := t_cc + greatest(-r.closing, 0);
      l := l || '<tr><td>' || acct_link(p_company_id, r.account_ref_id, r.account_code || ' ' || r.account_name, p_from, p_to) || '</td>'
             || '<td class="af-num">' || amt(greatest(r.opening, 0)) || '</td><td class="af-num">' || amt(greatest(-r.opening, 0)) || '</td>'
             || '<td class="af-num">' || amt(r.dr) || '</td><td class="af-num">' || amt(r.cr) || '</td>'
             || '<td class="af-num">' || amt(greatest(r.closing, 0)) || '</td><td class="af-num">' || amt(greatest(-r.closing, 0)) || '</td></tr>';
    end loop;
    if n = 0 then l := l || '<tr><td colspan="7" class="af-muted">No posted entries up to this date.</td></tr>'; end if;
    l := l || '</tbody><tfoot><tr><th>Total</th><th class="af-num">' || amt(t_od) || '</th><th class="af-num">' || amt(t_oc) || '</th><th class="af-num">'
           || amt(t_pd) || '</th><th class="af-num">' || amt(t_pc) || '</th><th class="af-num">' || amt(t_cd) || '</th><th class="af-num">' || amt(t_cc)
           || '</th></tr></tfoot></table>'
           || case when t_od = t_oc and t_pd = t_pc and t_cd = t_cc then '<div class="af-callout af-callout--success"><div>Debits equal credits.</div></div>'
                   else '<div class="af-callout af-callout--danger"><div>The trial balance does not balance. Report this to the Finance administrator.</div></div>' end;
    return l;
  end;

  function section(p_company_id number, p_title varchar2, p_types varchar2, p_sign number, p_from date, p_to date, p_total out number,
                   p_cumulative boolean default false) return clob is
    l clob; n pls_integer := 0;
  begin
    p_total := 0;
    l := '<tr class="af-fin-section"><th colspan="2">' || apex_escape.html(p_title) || '</th></tr>';
    for r in (select account_ref_id, account_code, account_name, sum(net_base) * p_sign amount
                from AFD_FIN_LEDGER_V
               where company_id = p_company_id and journal_date <= p_to and (p_cumulative or (journal_date >= p_from and journal_type <> 'CLOSING'))
                 and account_type in (select column_value from table(apex_string.split(p_types, ',')))
               group by account_ref_id, account_code, account_name having sum(net_base) <> 0 order by account_code) loop
      n := n + 1;
      p_total := p_total + r.amount;
      l := l || '<tr><td class="af-fin-indent">' || acct_link(p_company_id, r.account_ref_id, r.account_code || ' ' || r.account_name,
                                                              case when p_cumulative then date '2000-01-01' else p_from end, p_to)
             || '</td><td class="af-num">' || amt(r.amount) || '</td></tr>';
    end loop;
    if n = 0 then l := l || '<tr><td class="af-fin-indent af-muted">None</td><td></td></tr>'; end if;
    return l || '<tr class="af-fin-subtotal"><th>Total ' || lower(apex_escape.html(p_title)) || '</th><th class="af-num">' || amt(p_total) || '</th></tr>';
  end;

  function total_row(p_label varchar2, p_amount number) return varchar2 is
  begin
    return '<tr class="af-fin-total"><th>' || apex_escape.html(p_label) || '</th><th class="af-num">' || amt(p_amount) || '</th></tr>';
  end;

  function profit_loss_html(p_company_id in number, p_from in date, p_to in date) return clob is
    l clob; rev number; cogs number; exp number; oi number; oe number;
  begin
    if not visible(p_company_id) then return denied; end if;
    if p_from is null or p_to is null or p_from > p_to then return '<p class="af-muted">Choose a valid date range.</p>'; end if;
    l := head(p_company_id, 'Profit and loss', to_char(p_from, 'YYYY-MM-DD') || ' to ' || to_char(p_to, 'YYYY-MM-DD'))
      || '<table class="af-fin-table af-fin-statement"><tbody>'
      || section(p_company_id, 'Revenue', 'REVENUE', -1, p_from, p_to, rev)
      || section(p_company_id, 'Cost of sales', 'COGS', 1, p_from, p_to, cogs);
    l := l || total_row('Gross profit', rev - cogs)
      || section(p_company_id, 'Operating expenses', 'EXPENSE', 1, p_from, p_to, exp);
    l := l || total_row('Operating profit', rev - cogs - exp)
      || section(p_company_id, 'Other income', 'OTHER_INCOME', -1, p_from, p_to, oi)
      || section(p_company_id, 'Other expenses', 'OTHER_EXPENSE', 1, p_from, p_to, oe);
    l := l || total_row('Net profit (loss)', rev - cogs - exp + oi - oe) || '</tbody></table>';
    return l;
  end;

  function balance_sheet_html(p_company_id in number, p_as_of in date) return clob is
    l clob; a number; li number; e number; p number; d number;
  begin
    if not visible(p_company_id) then return denied; end if;
    if p_as_of is null then return '<p class="af-muted">Choose a date.</p>'; end if;
    l := head(p_company_id, 'Balance sheet', 'as of ' || to_char(p_as_of, 'YYYY-MM-DD'))
      || '<table class="af-fin-table af-fin-statement"><tbody>'
      || section(p_company_id, 'Assets', 'ASSET', 1, null, p_as_of, a, true)
      || section(p_company_id, 'Liabilities', 'LIABILITY', -1, null, p_as_of, li, true)
      || section(p_company_id, 'Equity', 'EQUITY', -1, null, p_as_of, e, true);
    p := type_total(p_company_id, 'PL', p_as_of);
    d := a - li - e - p;
    l := l || '<tr><td class="af-fin-indent">Profit not yet closed to retained earnings</td><td class="af-num">' || amt(p) || '</td></tr>'
      || total_row('Total liabilities and equity', li + e + p) || '</tbody></table>'
      || case when d = 0 then '<div class="af-callout af-callout--success"><div>Assets equal liabilities and equity.</div></div>'
              else '<div class="af-callout af-callout--danger"><div>Difference ' || amt(d) || ': report this to the Finance administrator.</div></div>' end;
    return l;
  end;

  function cash_flow_html(p_company_id in number, p_from in date, p_to in date) return clob is
    l clob; o number; cl number; t number := 0; s number;
  begin
    if not visible(p_company_id) then return denied; end if;
    if p_from is null or p_to is null or p_from > p_to then return '<p class="af-muted">Choose a valid date range.</p>'; end if;
    o := cash_balance(p_company_id, p_from - 1);
    cl := cash_balance(p_company_id, p_to);
    l := head(p_company_id, 'Cash flow (direct method)', to_char(p_from, 'YYYY-MM-DD') || ' to ' || to_char(p_to, 'YYYY-MM-DD'))
      || '<table class="af-fin-table af-fin-statement"><tbody>' || total_row('Opening cash and bank', o);
    for c in (select column_value cat from table(sys.odcivarchar2list('OPERATING','INVESTING','FINANCING'))) loop
      l := l || '<tr class="af-fin-section"><th colspan="2">' || initcap(c.cat) || ' activities</th></tr>';
      s := 0;
      for r in (select l.account_ref_id, a.account_code, a.account_name, -sum(l.net_base) amount
                  from AFD_FIN_LEDGER_V l join AFD_ACCOUNT_REFS a on a.account_ref_id = l.account_ref_id
                 where l.company_id = p_company_id and l.journal_date between p_from and p_to
                   and not (a.control_type in ('BANK','CASH') or a.cash_flow_category = 'CASH')
                   and nvl(a.cash_flow_category, 'OPERATING') = c.cat
                   and exists (select 1 from AFD_FIN_JOURNAL_LINES x join AFD_ACCOUNT_REFS b on b.account_ref_id = x.account_ref_id
                                where x.journal_id = l.journal_id and (b.control_type in ('BANK','CASH') or b.cash_flow_category = 'CASH'))
                 group by l.account_ref_id, a.account_code, a.account_name having sum(l.net_base) <> 0 order by a.account_code) loop
        s := s + r.amount;
        l := l || '<tr><td class="af-fin-indent">' || acct_link(p_company_id, r.account_ref_id, r.account_code || ' ' || r.account_name, p_from, p_to)
               || '</td><td class="af-num">' || amt(r.amount) || '</td></tr>';
      end loop;
      t := t + s;
      l := l || '<tr class="af-fin-subtotal"><th>Net cash from ' || lower(c.cat) || ' activities</th><th class="af-num">' || amt(s) || '</th></tr>';
    end loop;
    l := l || total_row('Net change in cash', t) || total_row('Closing cash and bank', o + t) || '</tbody></table>'
      || case when o + t = cl then '<div class="af-callout af-callout--success"><div>Closing cash agrees with the cash and bank accounts ('
                                  || amt(cl) || ').</div></div>'
              else '<div class="af-callout af-callout--danger"><div>Closing cash differs from the cash and bank accounts by ' || amt(o + t - cl)
                   || '.</div></div>' end;
    return l;
  end;

  function ageing_html(p_company_id in number, p_party_type in varchar2) return clob is
    l clob; t1 number := 0; t2 number := 0; t3 number := 0; t4 number := 0; t5 number := 0; t6 number := 0;
    s number := case when p_party_type = 'SUPPLIER' then -1 else 1 end;
  begin
    if not visible(p_company_id) then return denied; end if;
    l := head(p_company_id, case when p_party_type = 'SUPPLIER' then 'Payables ageing' else 'Receivables ageing' end, 'as of ' || to_char(sysdate, 'YYYY-MM-DD'))
      || '<table class="af-fin-table af-fin-statement"><thead><tr><th>' || case when p_party_type = 'SUPPLIER' then 'Supplier' else 'Customer' end
      || '</th><th class="af-num">Not due</th><th class="af-num">1-30</th><th class="af-num">31-60</th><th class="af-num">61-90</th><th class="af-num">Over 90</th>'
      || '<th class="af-num">Total</th></tr></thead><tbody>';
    for r in (select party_id, party_code, party_name,
                     sum(case when ageing_bucket = 'NOT_DUE' then open_amount_base end) * s b0,
                     sum(case when ageing_bucket = '1-30' then open_amount_base end) * s b1,
                     sum(case when ageing_bucket = '31-60' then open_amount_base end) * s b2,
                     sum(case when ageing_bucket = '61-90' then open_amount_base end) * s b3,
                     sum(case when ageing_bucket = '90+' then open_amount_base end) * s b4,
                     sum(open_amount_base) * s tot
                from AFD_FIN_OPEN_ITEMS_V
               where company_id = p_company_id and party_type = p_party_type and item_status in ('OPEN','PARTIAL')
               group by party_id, party_code, party_name having sum(open_amount_base) <> 0 order by party_name) loop
      t1 := t1 + nvl(r.b0, 0); t2 := t2 + nvl(r.b1, 0); t3 := t3 + nvl(r.b2, 0); t4 := t4 + nvl(r.b3, 0); t5 := t5 + nvl(r.b4, 0); t6 := t6 + r.tot;
      l := l || '<tr><td>' || apex_escape.html(r.party_name || ' (' || r.party_code || ')') || '</td><td class="af-num">' || amt(r.b0)
             || '</td><td class="af-num">' || amt(r.b1) || '</td><td class="af-num">' || amt(r.b2) || '</td><td class="af-num">' || amt(r.b3)
             || '</td><td class="af-num">' || amt(r.b4) || '</td><td class="af-num"><strong>' || amt(r.tot) || '</strong></td></tr>';
    end loop;
    return l || '</tbody><tfoot><tr><th>Total</th><th class="af-num">' || amt(t1) || '</th><th class="af-num">' || amt(t2) || '</th><th class="af-num">'
             || amt(t3) || '</th><th class="af-num">' || amt(t4) || '</th><th class="af-num">' || amt(t5) || '</th><th class="af-num">' || amt(t6)
             || '</th></tr></tfoot></table><p class="af-muted">Amounts in base currency; negative amounts are advances or credits not yet allocated.</p>';
  end;
end AFD_FIN_UI;
/
