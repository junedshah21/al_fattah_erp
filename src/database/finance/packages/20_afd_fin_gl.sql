-- Al Fattah ERP — Finance: general ledger. Journals are created as drafts, validated, approved where the company
-- policy requires it (shared approval workflow, document type JOURNAL), numbered and posted. A posted journal is
-- immutable: corrections are reversal journals. Every posted journal balances in base currency.
create or replace package AFD_FIN_GL authid definer as
  -- System journal types (created by the engine) and user journal types.
  function  is_system_type(p_type in varchar2) return boolean;

  ---------------------------------------------------------------- engine interface (Finance packages only)
  function  new_journal(p_company_id in number, p_type in varchar2, p_date in date, p_currency in varchar2, p_rate in number,
                        p_description in varchar2, p_source_module in varchar2 default null, p_source_doc_type in varchar2 default null,
                        p_source_doc_id in number default null, p_source_doc_no in varchar2 default null,
                        p_source_key in varchar2 default null, p_event_id in number default null, p_branch_id in number default null,
                        p_auto_reverse_date in date default null)
                        return number accessible by (package AFD_FIN_GL, package AFD_FIN_APAR, package AFD_FIN_ENG, package AFD_FIN_BANK, package AFD_FIN_CLOSE);
  -- Adds a line. Amounts are positive; give either the debit or the credit. Base amounts are computed with the journal
  -- rate unless given. Zero lines are skipped (returns null).
  function  line(p_journal_id in number, p_account_ref_id in number, p_debit in number, p_credit in number,
                 p_description in varchar2 default null, p_debit_base in number default null, p_credit_base in number default null,
                 p_role in varchar2 default null, p_party_type in varchar2 default null, p_party_id in number default null,
                 p_cost_center_id in number default null, p_project_id in number default null, p_department_id in number default null,
                 p_branch_id in number default null, p_tax_id in number default null, p_item_id in number default null,
                 p_open_item_id in number default null)
                 return number accessible by (package AFD_FIN_GL, package AFD_FIN_APAR, package AFD_FIN_ENG, package AFD_FIN_BANK, package AFD_FIN_CLOSE);
  -- Signed convenience: positive base amount = debit, negative = credit (transaction amount = base / rate).
  function  line_signed(p_journal_id in number, p_account_ref_id in number, p_amount_base in number, p_description in varchar2 default null,
                        p_role in varchar2 default null, p_party_type in varchar2 default null, p_party_id in number default null,
                        p_cost_center_id in number default null, p_project_id in number default null, p_item_id in number default null,
                        p_tax_id in number default null, p_open_item_id in number default null, p_amount_txn in number default null)
                        return number accessible by (package AFD_FIN_GL, package AFD_FIN_APAR, package AFD_FIN_ENG, package AFD_FIN_BANK, package AFD_FIN_CLOSE);
  -- Validates, numbers and posts (system journals; no approval). Returns the journal number.
  function  post_system(p_journal_id in number)
                        return varchar2 accessible by (package AFD_FIN_GL, package AFD_FIN_APAR, package AFD_FIN_ENG, package AFD_FIN_BANK, package AFD_FIN_CLOSE);
  -- Reverses a posted journal with a REVERSAL journal on the date (lines swapped). Returns the reversal journal id.
  function  reverse_internal(p_journal_id in number, p_date in date, p_reason in varchar2, p_type in varchar2 default 'REVERSAL')
                        return number accessible by (package AFD_FIN_GL, package AFD_FIN_APAR, package AFD_FIN_ENG, package AFD_FIN_BANK, package AFD_FIN_CLOSE);
  -- Base debit minus credit of a journal (0 when balanced).
  function  imbalance(p_journal_id in number) return number;

  ---------------------------------------------------------------- user journals
  -- Types: MANUAL, ACCRUAL, ADJUSTMENT, OPENING. ACCRUAL journals may carry an automatic reversal date.
  function  journal_create(p_company_id in number, p_type in varchar2, p_date in date, p_currency in varchar2,
                           p_rate in number, p_description in varchar2, p_auto_reverse_date in date default null,
                           p_branch_id in number default null, p_request_key in varchar2 default null) return number;
  function  journal_add_line(p_journal_id in number, p_account_ref_id in number, p_debit in number, p_credit in number,
                             p_description in varchar2 default null, p_cost_center_id in number default null,
                             p_project_id in number default null, p_department_id in number default null,
                             p_branch_id in number default null, p_row_version in number default null) return number;
  procedure journal_delete_line(p_line_id in number);
  -- Submits a draft: posts it directly, or starts the approval when the company policy requires one.
  -- Returns the resulting status (POSTED or SUBMITTED).
  function  journal_submit(p_journal_id in number, p_request_key in varchar2 default null) return varchar2;
  procedure journal_cancel(p_journal_id in number, p_reason in varchar2);
  -- Reverses a posted user journal (accountant) or any posted journal not owned by a subledger (financial controller).
  function  journal_reverse(p_journal_id in number, p_date in date, p_reason in varchar2, p_request_key in varchar2 default null) return number;
  -- Approval decision on a Finance approval task (journals and vouchers).
  procedure approval_decide(p_task_id in number, p_action in varchar2, p_comments in varchar2, p_request_key in varchar2 default null);
  -- Called by approval_decide for a voucher.
  procedure after_journal_approval(p_journal_id in number, p_result in varchar2, p_comments in varchar2)
                        accessible by (package AFD_FIN_GL);

  ---------------------------------------------------------------- recurring, automatic reversal, intercompany
  -- Creates and posts the journals of active recurring templates due on or before the date (idempotent per run date).
  function  run_recurring(p_company_id in number, p_as_of in date) return number;
  -- Posts the automatic reversals of accrual journals due on or before the date.
  function  run_auto_reversals(p_company_id in number, p_as_of in date) return number;
  -- Posts a pair of intercompany journals: company A debits its intercompany receivable and credits p_account_a;
  -- company B debits p_account_b and credits its intercompany payable. Needs accountant access to both companies.
  function  intercompany_post(p_company_a in number, p_company_b in number, p_date in date, p_amount in number,
                              p_account_a in number, p_account_b in number, p_description in varchar2,
                              p_request_key in varchar2 default null) return number;
end AFD_FIN_GL;
/
create or replace package body AFD_FIN_GL as
  c_mod constant varchar2(30) := 'FINANCE';

  function is_system_type(p_type in varchar2) return boolean is
  begin
    return p_type in ('AUTO','REVERSAL','CLOSING','REVALUATION','DEPRECIATION','VOUCHER','INTERCOMPANY','RECURRING');
  end;

  function jnl(p_journal_id in number, p_lock in boolean default false) return AFD_FIN_JOURNALS%rowtype is
    j AFD_FIN_JOURNALS%rowtype;
  begin
    if p_lock then
      select * into j from AFD_FIN_JOURNALS where journal_id = p_journal_id for update;
    else
      select * into j from AFD_FIN_JOURNALS where journal_id = p_journal_id;
    end if;
    return j;
  exception when no_data_found then AFD_CORE.fail('Journal not found.');
  end;

  function new_journal(p_company_id in number, p_type in varchar2, p_date in date, p_currency in varchar2, p_rate in number,
                       p_description in varchar2, p_source_module in varchar2 default null, p_source_doc_type in varchar2 default null,
                       p_source_doc_id in number default null, p_source_doc_no in varchar2 default null,
                       p_source_key in varchar2 default null, p_event_id in number default null, p_branch_id in number default null,
                       p_auto_reverse_date in date default null)
                       return number accessible by (package AFD_FIN_GL, package AFD_FIN_APAR, package AFD_FIN_ENG, package AFD_FIN_BANK, package AFD_FIN_CLOSE) is
    l_id number; l_rate number := nvl(p_rate, 1); l_period number;
  begin
    if p_date is null then AFD_CORE.fail('Enter the journal date.'); end if;
    l_period := AFD_FIN.period_id(p_company_id, p_date);
    if trim(p_description) is null then AFD_CORE.fail('Enter the journal description.'); end if;
    if upper(p_currency) = AFD_FIN.base_currency(p_company_id) then l_rate := 1; end if;
    if l_rate <= 0 then AFD_CORE.fail('The exchange rate must be positive.'); end if;
    AFD_FIN.enter;
    begin
      insert into AFD_FIN_JOURNALS (company_id, branch_id, journal_type, journal_date, period_id, currency_code, exchange_rate, description,
                                    source_module, source_doc_type, source_doc_id, source_doc_no, source_key, event_id, auto_reverse_date)
      values (p_company_id, p_branch_id, p_type, trunc(p_date), l_period, upper(p_currency), l_rate,
              substr(p_description, 1, 400), p_source_module, p_source_doc_type, p_source_doc_id, p_source_doc_no, p_source_key,
              p_event_id, p_auto_reverse_date)
      returning journal_id into l_id;
    exception
      when dup_val_on_index then
        AFD_FIN.leave;
        AFD_CORE.fail('A journal for ' || nvl(p_source_doc_no, p_source_key) || ' already exists (source ' || p_source_key || ').', -20101);
      when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    return l_id;
  end;

  function line(p_journal_id in number, p_account_ref_id in number, p_debit in number, p_credit in number,
                p_description in varchar2 default null, p_debit_base in number default null, p_credit_base in number default null,
                p_role in varchar2 default null, p_party_type in varchar2 default null, p_party_id in number default null,
                p_cost_center_id in number default null, p_project_id in number default null, p_department_id in number default null,
                p_branch_id in number default null, p_tax_id in number default null, p_item_id in number default null,
                p_open_item_id in number default null)
                return number accessible by (package AFD_FIN_GL, package AFD_FIN_APAR, package AFD_FIN_ENG, package AFD_FIN_BANK, package AFD_FIN_CLOSE) is
    j AFD_FIN_JOURNALS%rowtype := jnl(p_journal_id);
    l_dr number := nvl(p_debit, 0); l_cr number := nvl(p_credit, 0); l_drb number; l_crb number; l_id number; l_no number;
  begin
    if l_dr < 0 or l_cr < 0 then AFD_CORE.fail('Journal amounts must not be negative.'); end if;
    if l_dr > 0 and l_cr > 0 then AFD_CORE.fail('A journal line is either a debit or a credit.'); end if;
    l_drb := AFD_FIN.round_base(j.company_id, nvl(p_debit_base, l_dr * j.exchange_rate));
    l_crb := AFD_FIN.round_base(j.company_id, nvl(p_credit_base, l_cr * j.exchange_rate));
    if l_drb < 0 or l_crb < 0 then AFD_CORE.fail('Journal amounts must not be negative.'); end if;
    if l_dr = 0 and l_cr = 0 and l_drb = 0 and l_crb = 0 then return null; end if;
    if l_drb > 0 and l_crb > 0 then
      -- both sides after conversion: keep the net
      if l_drb >= l_crb then l_drb := l_drb - l_crb; l_crb := 0; else l_crb := l_crb - l_drb; l_drb := 0; end if;
    end if;
    if not AFD_FIN.account_ok(j.company_id, p_account_ref_id) then
      AFD_CORE.fail('Account ' || nvl(AFD_FIN.account_code(p_account_ref_id), '(none)') || ' is not an active posting account of this company.');
    end if;
    select nvl(max(line_no), 0) + 1 into l_no from AFD_FIN_JOURNAL_LINES where journal_id = p_journal_id;
    AFD_FIN.enter;
    begin
      insert into AFD_FIN_JOURNAL_LINES (journal_id, company_id, line_no, account_ref_id, role_code, debit, credit, debit_base, credit_base,
                                         branch_id, cost_center_id, department_id, project_id, party_type, party_id, tax_id, item_id,
                                         open_item_id, description)
      values (p_journal_id, j.company_id, l_no, p_account_ref_id, p_role, round(l_dr, 4), round(l_cr, 4), l_drb, l_crb,
              nvl(p_branch_id, j.branch_id), p_cost_center_id, p_department_id, p_project_id, p_party_type, p_party_id, p_tax_id,
              p_item_id, p_open_item_id, substr(p_description, 1, 400))
      returning line_id into l_id;
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    return l_id;
  end;

  function line_signed(p_journal_id in number, p_account_ref_id in number, p_amount_base in number, p_description in varchar2 default null,
                       p_role in varchar2 default null, p_party_type in varchar2 default null, p_party_id in number default null,
                       p_cost_center_id in number default null, p_project_id in number default null, p_item_id in number default null,
                       p_tax_id in number default null, p_open_item_id in number default null, p_amount_txn in number default null)
                       return number accessible by (package AFD_FIN_GL, package AFD_FIN_APAR, package AFD_FIN_ENG, package AFD_FIN_BANK, package AFD_FIN_CLOSE) is
    j AFD_FIN_JOURNALS%rowtype := jnl(p_journal_id); l_txn number;
  begin
    if nvl(p_amount_base, 0) = 0 and nvl(p_amount_txn, 0) = 0 then return null; end if;
    l_txn := abs(nvl(p_amount_txn, round(p_amount_base / j.exchange_rate, 4)));
    if nvl(p_amount_base, 0) > 0 or (nvl(p_amount_base, 0) = 0 and p_amount_txn > 0) then
      return line(p_journal_id, p_account_ref_id, l_txn, 0, p_description, abs(p_amount_base), 0, p_role, p_party_type, p_party_id,
                  p_cost_center_id, p_project_id, null, null, p_tax_id, p_item_id, p_open_item_id);
    end if;
    return line(p_journal_id, p_account_ref_id, 0, l_txn, p_description, 0, abs(p_amount_base), p_role, p_party_type, p_party_id,
                p_cost_center_id, p_project_id, null, null, p_tax_id, p_item_id, p_open_item_id);
  end;

  function imbalance(p_journal_id in number) return number is
    l number;
  begin
    select nvl(sum(debit_base), 0) - nvl(sum(credit_base), 0) into l from AFD_FIN_JOURNAL_LINES where journal_id = p_journal_id;
    return l;
  end;

  -- Validation shared by every posting. Adds a rounding line for a base difference within the company tolerance
  -- (transaction amounts of a user journal must balance exactly).
  procedure validate(j in out nocopy AFD_FIN_JOURNALS%rowtype) is
    s AFD_FIN_SETTINGS%rowtype := AFD_FIN.settings(j.company_id);
    n_dr pls_integer; n_cr pls_integer; l_diff number; l_txn number; l_id number; n pls_integer;
  begin
    AFD_FIN.assert_open(j.company_id, j.journal_date);
    -- period-end system journals (revaluation, depreciation, closing) are dated at the period end; user journals and
    -- business documents may not be dated beyond the allowed number of days ahead
    if j.journal_date > trunc(sysdate) + s.allow_future_days
       and not (j.journal_type in ('REVALUATION','DEPRECIATION','CLOSING') and j.journal_date = last_day(j.journal_date)) then
      AFD_CORE.fail('The journal date ' || to_char(j.journal_date, 'YYYY-MM-DD') || ' is in the future.');
    end if;
    select count(case when debit_base > 0 or debit > 0 then 1 end), count(case when credit_base > 0 or credit > 0 then 1 end)
      into n_dr, n_cr from AFD_FIN_JOURNAL_LINES where journal_id = j.journal_id;
    if n_dr = 0 or n_cr = 0 then AFD_CORE.fail('A journal needs at least one debit and one credit line.'); end if;
    select count(*) into n from AFD_FIN_JOURNAL_LINES l join AFD_ACCOUNT_REFS a on a.account_ref_id = l.account_ref_id
     where l.journal_id = j.journal_id and (a.company_id <> j.company_id or a.status <> 'ACTIVE' or a.posting_flag <> 'Y');
    if n > 0 then AFD_CORE.fail('The journal uses an inactive account, a header account or an account of another company.'); end if;
    if not is_system_type(j.journal_type) then
      select count(*) into n from AFD_FIN_JOURNAL_LINES l join AFD_ACCOUNT_REFS a on a.account_ref_id = l.account_ref_id
       where l.journal_id = j.journal_id and a.allow_manual = 'N';
      if n > 0 then
        AFD_CORE.fail('Control accounts (receivables, payables, inventory, GRNI, bank, advances) are posted only through their documents.');
      end if;
      select nvl(sum(debit), 0) - nvl(sum(credit), 0) into l_txn from AFD_FIN_JOURNAL_LINES where journal_id = j.journal_id;
      if l_txn <> 0 then
        AFD_CORE.fail('The journal is not balanced: debits minus credits = ' || to_char(l_txn, 'FM999G999G999G990D0099') || ' ' || j.currency_code || '.');
      end if;
    end if;
    l_diff := imbalance(j.journal_id);
    if l_diff <> 0 then
      if abs(l_diff) > s.rounding_tolerance then
        AFD_CORE.fail('The journal is not balanced in base currency (difference ' || l_diff || ' ' || s.base_currency || ').');
      end if;
      l_id := line(j.journal_id, AFD_FIN.account(j.company_id, 'ROUNDING', j.journal_date), 0, 0, 'Rounding difference',
                   case when l_diff < 0 then -l_diff else 0 end, case when l_diff > 0 then l_diff else 0 end, 'ROUNDING');
    end if;
  end;

  procedure budget_check(j in AFD_FIN_JOURNALS%rowtype) is
    s AFD_FIN_SETTINGS%rowtype := AFD_FIN.settings(j.company_id); l_res varchar2(30); l_warn varchar2(4000);
  begin
    if s.budget_control = 'OFF' or j.journal_type in ('AUTO','REVERSAL','CLOSING','REVALUATION','OPENING','INTERCOMPANY') then
      return;
    end if;
    for l in (select x.line_id, x.account_ref_id, x.cost_center_id, x.project_id, x.debit_base - x.credit_base amt
                from AFD_FIN_JOURNAL_LINES x join AFD_ACCOUNT_REFS a on a.account_ref_id = x.account_ref_id
               where x.journal_id = j.journal_id and a.account_type in ('EXPENSE','COGS','OTHER_EXPENSE')
                 and x.debit_base - x.credit_base <> 0) loop
      l_res := AFD_CORE.budget_consume(j.company_id, 'JOURNAL', j.journal_id, l.line_id, j.journal_date, l.cost_center_id,
                                       l.project_id, l.account_ref_id, l.amt, AFD_FIN.base_currency(j.company_id), 'ACTUAL',
                                       s.budget_control = 'BLOCK');
      if l_res = 'EXCEEDED_ADV' then l_warn := l_warn || AFD_FIN.account_code(l.account_ref_id) || ' '; end if;
    end loop;
    update AFD_BUDGET_CONSUMPTION set module_code = c_mod where doc_type = 'JOURNAL' and doc_id = j.journal_id and module_code <> c_mod;
    if l_warn is not null then
      AFD_CORE.notify(j.company_id, 'BUDGET', 'Budget exceeded', 'Journal ' || j.journal_no || ' exceeds the budget of account(s) ' || l_warn,
                      p_capability => 'FIN_CONTROLLER', p_doc_type => 'JOURNAL', p_doc_id => j.journal_id);
    end if;
  end;

  procedure do_post(p_journal_id in number) is
    j AFD_FIN_JOURNALS%rowtype := jnl(p_journal_id, true); l_dr number; l_cr number; l_period number;
  begin
    if j.doc_status not in ('DRAFT','APPROVED') then
      AFD_CORE.fail('Journal ' || nvl(j.journal_no, '#' || j.journal_id) || ' is ' || lower(j.doc_status) || ' and cannot be posted.');
    end if;
    validate(j);
    select nvl(sum(debit_base), 0), nvl(sum(credit_base), 0) into l_dr, l_cr from AFD_FIN_JOURNAL_LINES where journal_id = j.journal_id;
    if l_dr <> l_cr then AFD_CORE.fail('Internal check: journal not balanced after validation.'); end if;
    j.journal_no := nvl(j.journal_no, AFD_CORE.next_doc_no(j.company_id, 'JOURNAL', j.journal_date, j.branch_id));
    l_period := AFD_FIN.period_id(j.company_id, j.journal_date);
    AFD_FIN.enter;
    begin
      update AFD_FIN_JOURNALS
         set doc_status = 'POSTED', journal_no = j.journal_no, total_debit_base = l_dr, total_credit_base = l_cr,
             posted_by = AFD_CORE.app_user, posted_at = systimestamp, period_id = l_period
       where journal_id = j.journal_id;
      j.doc_status := 'POSTED';
      budget_check(j);
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
  end;

  function post_system(p_journal_id in number)
                       return varchar2 accessible by (package AFD_FIN_GL, package AFD_FIN_APAR, package AFD_FIN_ENG, package AFD_FIN_BANK, package AFD_FIN_CLOSE) is
    l_no varchar2(30);
  begin
    do_post(p_journal_id);
    select journal_no into l_no from AFD_FIN_JOURNALS where journal_id = p_journal_id;
    return l_no;
  end;

  function reverse_internal(p_journal_id in number, p_date in date, p_reason in varchar2, p_type in varchar2 default 'REVERSAL')
                       return number accessible by (package AFD_FIN_GL, package AFD_FIN_APAR, package AFD_FIN_ENG, package AFD_FIN_BANK, package AFD_FIN_CLOSE) is
    j AFD_FIN_JOURNALS%rowtype := jnl(p_journal_id, true); l_id number; l_line number; l_no varchar2(30);
  begin
    if j.doc_status <> 'POSTED' then AFD_CORE.fail('Only a posted journal can be reversed.'); end if;
    if j.reversed_by is not null then AFD_CORE.fail('The journal is already reversed.'); end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for the reversal.'); end if;
    l_id := new_journal(j.company_id, p_type, nvl(p_date, j.journal_date), j.currency_code, j.exchange_rate,
                        substr('Reversal of ' || j.journal_no || ': ' || p_reason, 1, 400), j.source_module, j.source_doc_type,
                        j.source_doc_id, j.source_doc_no, null, j.event_id, j.branch_id);
    for x in (select * from AFD_FIN_JOURNAL_LINES where journal_id = j.journal_id order by line_no) loop
      l_line := line(l_id, x.account_ref_id, x.credit, x.debit, x.description, x.credit_base, x.debit_base, x.role_code,
                     x.party_type, x.party_id, x.cost_center_id, x.project_id, x.department_id, x.branch_id, x.tax_id, x.item_id,
                     x.open_item_id);
    end loop;
    AFD_FIN.enter;
    begin
      update AFD_FIN_JOURNALS set reversal_of = j.journal_id where journal_id = l_id;
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    l_no := post_system(l_id);
    AFD_FIN.enter;
    begin
      update AFD_FIN_JOURNALS set doc_status = 'REVERSED', reversed_by = l_id where journal_id = j.journal_id;
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    AFD_CORE.budget_release('JOURNAL', j.journal_id, 'ACTUAL');
    AFD_FIN.hist(j.company_id, 'JOURNAL', j.journal_id, j.journal_no, 'REVERSED', 'POSTED', 'REVERSED', 'By ' || l_no || ': ' || p_reason);
    return l_id;
  end;

  ---------------------------------------------------------------- user journals
  function journal_create(p_company_id in number, p_type in varchar2, p_date in date, p_currency in varchar2,
                          p_rate in number, p_description in varchar2, p_auto_reverse_date in date default null,
                          p_branch_id in number default null, p_request_key in varchar2 default null) return number is
    l_id number;
  begin
    AFD_FIN.assert_any(p_company_id, 'ACCOUNTANT,FIN_CONTROLLER');
    if p_type not in ('MANUAL','ACCRUAL','ADJUSTMENT','OPENING') then
      AFD_CORE.fail('Choose a journal type: manual, accrual, adjustment or opening.');
    end if;
    if p_type = 'OPENING' and not AFD_FIN.has_cap(p_company_id, 'FIN_CONTROLLER') then
      AFD_CORE.fail('Opening balance journals need financial controller access.', -20100);
    end if;
    if p_auto_reverse_date is not null and (p_type <> 'ACCRUAL' or p_auto_reverse_date <= p_date) then
      AFD_CORE.fail('Only an accrual journal can be reversed automatically, on a date after the journal date.');
    end if;
    if p_date is not null then AFD_FIN.assert_open(p_company_id, p_date); end if;
    AFD_CORE.claim_request(p_request_key, 'FIN_JOURNAL_CREATE');
    l_id := new_journal(p_company_id, p_type, p_date, nvl(p_currency, AFD_FIN.base_currency(p_company_id)), p_rate, p_description,
                        p_branch_id => p_branch_id, p_auto_reverse_date => p_auto_reverse_date);
    AFD_FIN.hist(p_company_id, 'JOURNAL', l_id, '#' || l_id, 'CREATED', null, 'DRAFT', p_type);
    return l_id;
  end;

  function journal_add_line(p_journal_id in number, p_account_ref_id in number, p_debit in number, p_credit in number,
                            p_description in varchar2 default null, p_cost_center_id in number default null,
                            p_project_id in number default null, p_department_id in number default null,
                            p_branch_id in number default null, p_row_version in number default null) return number is
    j AFD_FIN_JOURNALS%rowtype := jnl(p_journal_id, true); n pls_integer;
  begin
    AFD_FIN.assert_any(j.company_id, 'ACCOUNTANT,FIN_CONTROLLER');
    if is_system_type(j.journal_type) then AFD_CORE.fail('System journals cannot be edited.'); end if;
    if j.doc_status not in ('DRAFT','REJECTED') then AFD_CORE.fail('Only a draft journal can be changed.'); end if;
    if p_row_version is not null then AFD_CORE.check_version(p_row_version, j.row_version); end if;
    select count(*) into n from AFD_ACCOUNT_REFS where account_ref_id = p_account_ref_id and company_id = j.company_id and allow_manual = 'N';
    if n > 0 then
      AFD_CORE.fail('Account ' || AFD_FIN.account_code(p_account_ref_id) || ' is a control account and is posted only through its documents.');
    end if;
    if nvl(p_debit, 0) <= 0 and nvl(p_credit, 0) <= 0 then AFD_CORE.fail('Enter a positive debit or credit amount.'); end if;
    return line(p_journal_id, p_account_ref_id, p_debit, p_credit, p_description, p_cost_center_id => p_cost_center_id,
                p_project_id => p_project_id, p_department_id => p_department_id, p_branch_id => p_branch_id);
  end;

  procedure journal_delete_line(p_line_id in number) is
    j AFD_FIN_JOURNALS%rowtype; l_jid number;
  begin
    select journal_id into l_jid from AFD_FIN_JOURNAL_LINES where line_id = p_line_id;
    j := jnl(l_jid, true);
    AFD_FIN.assert_any(j.company_id, 'ACCOUNTANT,FIN_CONTROLLER');
    if is_system_type(j.journal_type) or j.doc_status not in ('DRAFT','REJECTED') then
      AFD_CORE.fail('Only a line of a draft user journal can be removed.');
    end if;
    AFD_FIN.enter;
    begin
      delete from AFD_FIN_JOURNAL_LINES where line_id = p_line_id;
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
  exception when no_data_found then AFD_CORE.fail('Journal line not found.');
  end;

  function needs_approval(j in AFD_FIN_JOURNALS%rowtype) return boolean is
    s AFD_FIN_SETTINGS%rowtype := AFD_FIN.settings(j.company_id); l_amt number;
  begin
    select nvl(sum(debit_base), 0) into l_amt from AFD_FIN_JOURNAL_LINES where journal_id = j.journal_id;
    return s.journal_approval = 'ALWAYS' or (s.journal_approval = 'ABOVE' and l_amt > s.journal_approval_amount)
        or j.journal_type = 'OPENING';
  end;

  function journal_submit(p_journal_id in number, p_request_key in varchar2 default null) return varchar2 is
    j AFD_FIN_JOURNALS%rowtype := jnl(p_journal_id, true); l_amt number;
  begin
    AFD_FIN.assert_any(j.company_id, 'ACCOUNTANT,FIN_CONTROLLER');
    if is_system_type(j.journal_type) then AFD_CORE.fail('System journals are posted by the engine.'); end if;
    if j.doc_status not in ('DRAFT','REJECTED') then AFD_CORE.fail('Only a draft journal can be submitted.'); end if;
    AFD_CORE.claim_request(p_request_key, 'FIN_JOURNAL_SUBMIT');
    validate(j);     -- refuses early (period, balance, accounts); the rounding line, if any, is kept
    if needs_approval(j) then
      select nvl(sum(debit_base), 0) into l_amt from AFD_FIN_JOURNAL_LINES where journal_id = j.journal_id;
      j.journal_no := nvl(j.journal_no, AFD_CORE.next_doc_no(j.company_id, 'JOURNAL', j.journal_date, j.branch_id));
      AFD_FIN.enter;
      begin
        update AFD_FIN_JOURNALS set doc_status = 'SUBMITTED', journal_no = j.journal_no, submitted_by = AFD_CORE.app_user
         where journal_id = j.journal_id;
        AFD_CORE.approval_start(j.company_id, c_mod, 'JOURNAL', j.journal_id, j.journal_no, l_amt, AFD_FIN.base_currency(j.company_id), j.branch_id);
      exception when others then AFD_FIN.leave; raise;
      end;
      AFD_FIN.leave;
      AFD_FIN.hist(j.company_id, 'JOURNAL', j.journal_id, j.journal_no, 'SUBMITTED', j.doc_status, 'SUBMITTED');
      return 'SUBMITTED';
    end if;
    do_post(j.journal_id);
    select journal_no into j.journal_no from AFD_FIN_JOURNALS where journal_id = j.journal_id;
    AFD_FIN.hist(j.company_id, 'JOURNAL', j.journal_id, j.journal_no, 'POSTED', 'DRAFT', 'POSTED');
    return 'POSTED';
  end;

  procedure journal_cancel(p_journal_id in number, p_reason in varchar2) is
    j AFD_FIN_JOURNALS%rowtype := jnl(p_journal_id, true);
  begin
    AFD_FIN.assert_any(j.company_id, 'ACCOUNTANT,FIN_CONTROLLER');
    if is_system_type(j.journal_type) then AFD_CORE.fail('System journals cannot be cancelled; reverse them.'); end if;
    if j.doc_status not in ('DRAFT','REJECTED','SUBMITTED') then AFD_CORE.fail('Only an unposted journal can be cancelled.'); end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason.'); end if;
    AFD_FIN.enter;
    begin
      update AFD_FIN_JOURNALS set doc_status = 'CANCELLED', description = substr(description || ' | Cancelled: ' || p_reason, 1, 400)
       where journal_id = j.journal_id;
      AFD_CORE.approval_cancel('JOURNAL', j.journal_id);
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    AFD_FIN.hist(j.company_id, 'JOURNAL', j.journal_id, nvl(j.journal_no, '#' || j.journal_id), 'CANCELLED', j.doc_status, 'CANCELLED', p_reason);
  end;

  function journal_reverse(p_journal_id in number, p_date in date, p_reason in varchar2, p_request_key in varchar2 default null) return number is
    j AFD_FIN_JOURNALS%rowtype := jnl(p_journal_id); n pls_integer;
  begin
    if is_system_type(j.journal_type) or j.journal_type = 'OPENING' then
      AFD_FIN.assert_cap(j.company_id, 'FIN_CONTROLLER');
    else
      AFD_FIN.assert_any(j.company_id, 'ACCOUNTANT,FIN_CONTROLLER');
    end if;
    -- journals that carry open items are reversed through their documents (the subledger must follow)
    select count(*) into n from AFD_FIN_JOURNAL_LINES where journal_id = j.journal_id and open_item_id is not null;
    if n > 0 then AFD_CORE.fail('This journal belongs to a receivable or payable document. Reverse it from the document.'); end if;
    select count(*) into n from AFD_FIN_GRNI_LEDGER where journal_id = j.journal_id;
    if n > 0 then AFD_CORE.fail('This journal belongs to a goods receipt or supplier invoice. It is reversed through the purchase document.'); end if;
    select count(*) into n from AFD_FIN_VOUCHERS where journal_id = j.journal_id;
    if n > 0 then AFD_CORE.fail('This journal belongs to a voucher. Reverse the voucher.'); end if;
    AFD_CORE.claim_request(p_request_key, 'FIN_JOURNAL_REVERSE');
    return reverse_internal(p_journal_id, p_date, p_reason);
  end;

  procedure after_journal_approval(p_journal_id in number, p_result in varchar2, p_comments in varchar2)
                        accessible by (package AFD_FIN_GL) is
    j AFD_FIN_JOURNALS%rowtype := jnl(p_journal_id, true);
  begin
    if j.doc_status <> 'SUBMITTED' then AFD_CORE.fail('The journal is not awaiting approval.'); end if;
    AFD_FIN.enter;
    begin
      update AFD_FIN_JOURNALS set doc_status = case p_result when 'APPROVED' then 'APPROVED' else 'REJECTED' end,
             approved_by = case p_result when 'APPROVED' then AFD_CORE.app_user end
       where journal_id = j.journal_id;
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    AFD_FIN.hist(j.company_id, 'JOURNAL', j.journal_id, j.journal_no, p_result, 'SUBMITTED', p_result, p_comments);
    if p_result = 'APPROVED' then
      do_post(j.journal_id);
      AFD_FIN.hist(j.company_id, 'JOURNAL', j.journal_id, j.journal_no, 'POSTED', 'APPROVED', 'POSTED');
    end if;
  end;

  procedure approval_decide(p_task_id in number, p_action in varchar2, p_comments in varchar2, p_request_key in varchar2 default null) is
    t AFD_APPROVAL_TASKS%rowtype; l_out varchar2(20);
  begin
    select * into t from AFD_APPROVAL_TASKS where task_id = p_task_id;
    if t.module_code <> c_mod then AFD_CORE.fail('This approval belongs to another module.', -20100); end if;
    AFD_FIN.assert_cap(t.company_id, 'APPROVER');
    AFD_CORE.claim_request(p_request_key, 'FIN_APPROVAL');
    AFD_FIN.enter;
    begin
      l_out := AFD_CORE.approval_act(p_task_id, p_action, p_comments);
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    AFD_FIN.hist(t.company_id, t.doc_type, t.doc_id, t.doc_no, case p_action when 'APPROVE' then 'LEVEL_APPROVED' else 'LEVEL_REJECTED' end,
                 null, null, t.level_name || case when p_comments is not null then ': ' || p_comments end);
    if l_out in ('APPROVED','REJECTED') then
      if t.doc_type = 'JOURNAL' then
        after_journal_approval(t.doc_id, l_out, p_comments);
      elsif t.doc_type in ('FIN_PAYMENT','FIN_RECEIPT','FIN_CONTRA','PETTY_CASH') then
        AFD_FIN_APAR.voucher_decided(t.doc_id, l_out, p_comments);
      else
        AFD_CORE.fail('Unknown Finance document type ' || t.doc_type || '.');
      end if;
    end if;
  exception when no_data_found then AFD_CORE.fail('Approval task not found.');
  end;

  ---------------------------------------------------------------- recurring, automatic reversal, intercompany
  function add_period(p_date in date, p_freq in varchar2) return date is
  begin
    return add_months(p_date, case p_freq when 'MONTHLY' then 1 when 'QUARTERLY' then 3 else 12 end);
  end;

  function run_recurring(p_company_id in number, p_as_of in date) return number is
    n pls_integer := 0; l_id number; l_line number; l_no varchar2(30); l_key varchar2(200); c pls_integer;
  begin
    AFD_FIN.assert_any(p_company_id, 'ACCOUNTANT,FIN_CONTROLLER');
    for r in (select * from AFD_FIN_RECURRING where company_id = p_company_id and status = 'ACTIVE' and next_run_date <= p_as_of
                 order by recurring_id for update skip locked) loop
      declare d date := r.next_run_date;
      begin
        while d <= p_as_of and (r.end_date is null or d <= r.end_date) loop
          l_key := 'REC:' || r.recurring_id || ':' || to_char(d, 'YYYYMMDD');
          select count(*) into c from AFD_FIN_JOURNALS where company_id = p_company_id and source_key = l_key and doc_status <> 'CANCELLED';
          if c = 0 then
            l_id := new_journal(p_company_id, 'RECURRING', d, r.currency_code, AFD_CORE.fx_rate(p_company_id, r.currency_code,
                                AFD_FIN.base_currency(p_company_id), d), r.template_name, 'FINANCE', 'RECURRING', r.recurring_id,
                                r.template_name, l_key, p_auto_reverse_date => case when r.auto_reverse = 'Y' then add_months(trunc(d, 'MM'), 1) end);
            for x in (select * from AFD_FIN_RECURRING_LINES where recurring_id = r.recurring_id order by line_no) loop
              l_line := line(l_id, x.account_ref_id, x.debit, x.credit, x.description, p_cost_center_id => x.cost_center_id);
            end loop;
            l_no := post_system(l_id);
            n := n + 1;
          end if;
          d := add_period(d, r.frequency);
        end loop;
        AFD_FIN.enter;
        begin
          update AFD_FIN_RECURRING set next_run_date = d, status = case when end_date is not null and d > end_date then 'ENDED' else status end
           where recurring_id = r.recurring_id;
        exception when others then AFD_FIN.leave; raise;
        end;
        AFD_FIN.leave;
      end;
    end loop;
    return n;
  end;

  function run_auto_reversals(p_company_id in number, p_as_of in date) return number is
    n pls_integer := 0; l_id number;
  begin
    AFD_FIN.assert_any(p_company_id, 'ACCOUNTANT,FIN_CONTROLLER');
    for j in (select journal_id, auto_reverse_date from AFD_FIN_JOURNALS
               where company_id = p_company_id and doc_status = 'POSTED' and reversed_by is null
                 and auto_reverse_date is not null and auto_reverse_date <= p_as_of
               order by journal_id) loop
      l_id := reverse_internal(j.journal_id, j.auto_reverse_date, 'Automatic reversal of accrual');
      n := n + 1;
    end loop;
    return n;
  end;

  function intercompany_post(p_company_a in number, p_company_b in number, p_date in date, p_amount in number,
                             p_account_a in number, p_account_b in number, p_description in varchar2,
                             p_request_key in varchar2 default null) return number is
    l_a number; l_b number; l_line number; l_no varchar2(30); l_link number; l_cur varchar2(3);
  begin
    if p_company_a = p_company_b then AFD_CORE.fail('Choose two different companies.'); end if;
    AFD_FIN.assert_any(p_company_a, 'ACCOUNTANT,FIN_CONTROLLER');
    AFD_FIN.assert_any(p_company_b, 'ACCOUNTANT,FIN_CONTROLLER');
    if nvl(p_amount, 0) <= 0 then AFD_CORE.fail('Enter a positive amount.'); end if;
    l_cur := AFD_FIN.base_currency(p_company_a);
    if l_cur <> AFD_FIN.base_currency(p_company_b) then
      AFD_CORE.fail('Intercompany journals in this edition need the same base currency in both companies.');
    end if;
    AFD_CORE.claim_request(p_request_key, 'FIN_IC_POST');
    l_a := new_journal(p_company_a, 'INTERCOMPANY', p_date, l_cur, 1, p_description, 'FINANCE', 'INTERCOMPANY');
    l_line := line(l_a, AFD_FIN.account(p_company_a, 'IC_DUE_FROM', p_date), p_amount, 0, p_description, p_role => 'IC_DUE_FROM');
    l_line := line(l_a, p_account_a, 0, p_amount, p_description);
    l_no := post_system(l_a);
    l_b := new_journal(p_company_b, 'INTERCOMPANY', p_date, l_cur, 1, p_description, 'FINANCE', 'INTERCOMPANY');
    l_line := line(l_b, p_account_b, p_amount, 0, p_description);
    l_line := line(l_b, AFD_FIN.account(p_company_b, 'IC_DUE_TO', p_date), 0, p_amount, p_description, p_role => 'IC_DUE_TO');
    l_no := post_system(l_b);
    AFD_FIN.enter;
    begin
      insert into AFD_FIN_IC_LINKS (company_id, partner_company_id, journal_id, partner_journal_id, amount_base)
      values (p_company_a, p_company_b, l_a, l_b, AFD_FIN.round_base(p_company_a, p_amount))
      returning ic_link_id into l_link;
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    return l_link;
  end;
end AFD_FIN_GL;
/
