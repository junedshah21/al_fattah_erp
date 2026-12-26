-- Al Fattah ERP — Finance: bank statements and reconciliation. Statements are imported from pasted CSV text (synthetic
-- in this edition; no bank connection). Statement lines are matched to the posted ledger lines of the bank account,
-- automatically (same amount, date within the company's matching window, one candidate) or by hand.
create or replace package AFD_FIN_BANK authid definer as
  -- p_csv: one line per transaction "YYYY-MM-DD,description,reference,amount" (positive = money in); a header line
  -- starting with "date" is skipped. The closing balance must equal the opening balance plus the lines.
  function  statement_import(p_bank_account_id in number, p_ref in varchar2, p_date_from in date, p_date_to in date,
                             p_opening in number, p_closing in number, p_csv in clob, p_request_key in varchar2 default null) return number;
  function  auto_match(p_statement_id in number) return number;
  procedure match_line(p_stmt_line_id in number, p_journal_line_id in number, p_note in varchar2 default null);
  procedure unmatch_line(p_stmt_line_id in number, p_reason in varchar2);
  procedure exclude_line(p_stmt_line_id in number, p_note in varchar2);
  -- Ledger balance of a bank account (account currency) on a date.
  function  book_balance(p_bank_account_id in number, p_as_of in date) return number;
  -- Bank reconciliation statement as JSON: book balance, unpresented payments, uncredited receipts, bank lines not in
  -- the books, adjusted balances and the difference (zero when reconciled).
  function  brs(p_bank_account_id in number, p_as_of in date) return clob;
end AFD_FIN_BANK;
/
create or replace package body AFD_FIN_BANK as
  function bank(p_id in number) return AFD_FIN_BANK_ACCOUNTS%rowtype is
    b AFD_FIN_BANK_ACCOUNTS%rowtype;
  begin
    select * into b from AFD_FIN_BANK_ACCOUNTS where bank_account_id = p_id;
    return b;
  exception when no_data_found then AFD_CORE.fail('Bank account not found.');
  end;

  procedure refresh_status(p_statement_id in number) is
    n pls_integer;
  begin
    select count(*) into n from AFD_FIN_BANK_STMT_LINES where statement_id = p_statement_id and match_status = 'UNMATCHED';
    AFD_FIN.enter;
    begin
      update AFD_FIN_BANK_STATEMENTS set stmt_status = case when n = 0 then 'RECONCILED' else 'IMPORTED' end where statement_id = p_statement_id;
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
  end;

  function statement_import(p_bank_account_id in number, p_ref in varchar2, p_date_from in date, p_date_to in date,
                            p_opening in number, p_closing in number, p_csv in clob, p_request_key in varchar2 default null) return number is
    b AFD_FIN_BANK_ACCOUNTS%rowtype := bank(p_bank_account_id); l_id number; l_line varchar2(4000); l_no pls_integer := 0;
    l_sum number := 0; l_date date; l_amt number; l_pos pls_integer := 1; l_next pls_integer; l_text clob := replace(p_csv, chr(13)); l_desc varchar2(400); l_ref varchar2(60);
    function field(p_s in varchar2, p_n in pls_integer) return varchar2 is
    begin
      return trim(regexp_substr(p_s, '([^,]*)(,|$)', 1, p_n, null, 1));
    end;
  begin
    AFD_FIN.assert_any(b.company_id, 'CASHIER,ACCOUNTANT,FIN_CONTROLLER');
    if trim(p_ref) is null or p_date_from is null or p_date_to is null or p_opening is null or p_closing is null then
      AFD_CORE.fail('Enter the statement reference, period and balances.');
    end if;
    AFD_CORE.claim_request(p_request_key, 'FIN_STMT_IMPORT');
    AFD_FIN.enter;
    begin
      insert into AFD_FIN_BANK_STATEMENTS (company_id, bank_account_id, statement_ref, date_from, date_to, opening_balance, closing_balance)
      values (b.company_id, b.bank_account_id, trim(p_ref), p_date_from, p_date_to, p_opening, p_closing)
      returning statement_id into l_id;
      while l_pos <= nvl(dbms_lob.getlength(l_text), 0) loop
        l_next := dbms_lob.instr(l_text, chr(10), l_pos);
        if l_next = 0 then l_next := dbms_lob.getlength(l_text) + 1; end if;
        l_line := trim(dbms_lob.substr(l_text, least(l_next - l_pos, 4000), l_pos));
        l_pos := l_next + 1;
        if l_line is not null and lower(substr(l_line, 1, 4)) <> 'date' then
          l_no := l_no + 1;
          begin
            l_date := to_date(field(l_line, 1), 'YYYY-MM-DD');
            l_amt := to_number(field(l_line, 4), '999999999999990D9999', 'nls_numeric_characters=''.,''');
          exception when others then
            AFD_CORE.fail('Line ' || l_no || ' is not "YYYY-MM-DD,description,reference,amount": ' || substr(l_line, 1, 100));
          end;
          if l_date not between p_date_from and p_date_to then AFD_CORE.fail('Line ' || l_no || ' is outside the statement period.'); end if;
          l_desc := substr(field(l_line, 2), 1, 400); l_ref := substr(field(l_line, 3), 1, 60);
          insert into AFD_FIN_BANK_STMT_LINES (statement_id, company_id, line_no, txn_date, description, reference_no, amount)
          values (l_id, b.company_id, l_no, l_date, l_desc, l_ref, l_amt);
          l_sum := l_sum + l_amt;
        end if;
      end loop;
    exception
      when dup_val_on_index then AFD_FIN.leave; AFD_CORE.fail('Statement ' || p_ref || ' is already imported for this account.', -20101);
      when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    if l_no = 0 then AFD_CORE.fail('The statement has no lines.'); end if;
    if p_opening + l_sum <> p_closing then
      AFD_CORE.fail('Opening balance ' || p_opening || ' plus the lines (' || l_sum || ') is not the closing balance ' || p_closing || '.');
    end if;
    AFD_FIN.hist(b.company_id, 'FIN_BANK_STATEMENT', l_id, p_ref, 'IMPORTED', null, 'IMPORTED', l_no || ' line(s)');
    return l_id;
  end;

  function candidates(s in AFD_FIN_BANK_STMT_LINES%rowtype, p_account in number, p_days in number, p_ref_only in boolean) return number is
    l number; n pls_integer;
  begin
    select count(*), max(l.line_id) into n, l
      from AFD_FIN_JOURNAL_LINES l join AFD_FIN_JOURNALS j on j.journal_id = l.journal_id
      left join AFD_FIN_VOUCHERS v on v.journal_id = j.journal_id
     where l.account_ref_id = p_account and j.doc_status in ('POSTED','REVERSED') and j.company_id = s.company_id
       and l.debit - l.credit = s.amount and j.journal_date between s.txn_date - p_days and s.txn_date + p_days
       and not exists (select 1 from AFD_FIN_BANK_STMT_LINES m where m.matched_line_id = l.line_id)
       and (not p_ref_only or (s.reference_no is not null and (v.reference_no = s.reference_no or j.journal_no = s.reference_no
                                                                or v.voucher_no = s.reference_no)));
    return case when n = 1 then l end;
  end;

  function auto_match(p_statement_id in number) return number is
    st AFD_FIN_BANK_STATEMENTS%rowtype; b AFD_FIN_BANK_ACCOUNTS%rowtype; n pls_integer := 0; l number; l_days number;
  begin
    select * into st from AFD_FIN_BANK_STATEMENTS where statement_id = p_statement_id for update;
    b := bank(st.bank_account_id);
    AFD_FIN.assert_any(st.company_id, 'CASHIER,ACCOUNTANT,FIN_CONTROLLER');
    l_days := AFD_FIN.settings(st.company_id).match_days;
    for s in (select * from AFD_FIN_BANK_STMT_LINES where statement_id = st.statement_id and match_status = 'UNMATCHED' order by line_no) loop
      l := candidates(s, b.account_ref_id, l_days, true);          -- 1. same amount and reference
      if l is null then l := candidates(s, b.account_ref_id, l_days, false); end if;   -- 2. same amount, one candidate in the window
      if l is not null then
        AFD_FIN.enter;
        begin
          update AFD_FIN_BANK_STMT_LINES set match_status = 'AUTO', matched_line_id = l, matched_by = AFD_CORE.app_user, matched_at = systimestamp
           where stmt_line_id = s.stmt_line_id;
        exception when others then AFD_FIN.leave; raise;
        end;
        AFD_FIN.leave;
        n := n + 1;
      end if;
    end loop;
    refresh_status(st.statement_id);
    return n;
  exception when no_data_found then AFD_CORE.fail('Statement not found.');
  end;

  procedure match_line(p_stmt_line_id in number, p_journal_line_id in number, p_note in varchar2 default null) is
    s AFD_FIN_BANK_STMT_LINES%rowtype; st AFD_FIN_BANK_STATEMENTS%rowtype; b AFD_FIN_BANK_ACCOUNTS%rowtype; n pls_integer;
  begin
    select * into s from AFD_FIN_BANK_STMT_LINES where stmt_line_id = p_stmt_line_id for update;
    select * into st from AFD_FIN_BANK_STATEMENTS where statement_id = s.statement_id;
    b := bank(st.bank_account_id);
    AFD_FIN.assert_any(s.company_id, 'CASHIER,ACCOUNTANT,FIN_CONTROLLER');
    if s.match_status <> 'UNMATCHED' then AFD_CORE.fail('The statement line is already matched or excluded.'); end if;
    select count(*) into n from AFD_FIN_JOURNAL_LINES l join AFD_FIN_JOURNALS j on j.journal_id = l.journal_id
     where l.line_id = p_journal_line_id and l.account_ref_id = b.account_ref_id and j.doc_status in ('POSTED','REVERSED')
       and l.debit - l.credit = s.amount;
    if n = 0 then AFD_CORE.fail('Choose a posted ledger line of this bank account with the same amount.'); end if;
    AFD_FIN.enter;
    begin
      update AFD_FIN_BANK_STMT_LINES set match_status = 'MANUAL', matched_line_id = p_journal_line_id, matched_by = AFD_CORE.app_user,
             matched_at = systimestamp, match_note = substr(p_note, 1, 400)
       where stmt_line_id = s.stmt_line_id;
    exception
      when dup_val_on_index then AFD_FIN.leave; AFD_CORE.fail('That ledger line is already matched to another statement line.', -20101);
      when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    refresh_status(s.statement_id);
  exception when no_data_found then AFD_CORE.fail('Statement line not found.');
  end;

  procedure unmatch_line(p_stmt_line_id in number, p_reason in varchar2) is
    s AFD_FIN_BANK_STMT_LINES%rowtype;
  begin
    select * into s from AFD_FIN_BANK_STMT_LINES where stmt_line_id = p_stmt_line_id for update;
    AFD_FIN.assert_any(s.company_id, 'CASHIER,ACCOUNTANT,FIN_CONTROLLER');
    if s.match_status = 'UNMATCHED' then return; end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason.'); end if;
    AFD_FIN.enter;
    begin
      update AFD_FIN_BANK_STMT_LINES set match_status = 'UNMATCHED', matched_line_id = null, matched_by = null, matched_at = null,
             match_note = substr('Unmatched: ' || p_reason, 1, 400)
       where stmt_line_id = s.stmt_line_id;
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    refresh_status(s.statement_id);
  exception when no_data_found then AFD_CORE.fail('Statement line not found.');
  end;

  procedure exclude_line(p_stmt_line_id in number, p_note in varchar2) is
    s AFD_FIN_BANK_STMT_LINES%rowtype;
  begin
    select * into s from AFD_FIN_BANK_STMT_LINES where stmt_line_id = p_stmt_line_id for update;
    AFD_FIN.assert_any(s.company_id, 'ACCOUNTANT,FIN_CONTROLLER');
    if s.match_status <> 'UNMATCHED' then AFD_CORE.fail('Only an unmatched line can be excluded.'); end if;
    if trim(p_note) is null then AFD_CORE.fail('Enter why the line is excluded.'); end if;
    AFD_FIN.enter;
    begin
      update AFD_FIN_BANK_STMT_LINES set match_status = 'EXCLUDED', match_note = substr(p_note, 1, 400), matched_by = AFD_CORE.app_user,
             matched_at = systimestamp
       where stmt_line_id = s.stmt_line_id;
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    refresh_status(s.statement_id);
  exception when no_data_found then AFD_CORE.fail('Statement line not found.');
  end;

  function book_balance(p_bank_account_id in number, p_as_of in date) return number is
    b AFD_FIN_BANK_ACCOUNTS%rowtype := bank(p_bank_account_id); l number;
  begin
    AFD_FIN.assert_cap(b.company_id, 'VIEWER');
    select nvl(sum(l.debit - l.credit), 0) into l
      from AFD_FIN_JOURNAL_LINES l join AFD_FIN_JOURNALS j on j.journal_id = l.journal_id
     where l.account_ref_id = b.account_ref_id and j.doc_status in ('POSTED','REVERSED') and j.journal_date <= p_as_of;
    return l;
  end;

  function brs(p_bank_account_id in number, p_as_of in date) return clob is
    b AFD_FIN_BANK_ACCOUNTS%rowtype := bank(p_bank_account_id); l_book number; l_bank number; l_unpres number; l_uncred number;
    l_notbook number; l clob;
  begin
    l_book := book_balance(p_bank_account_id, p_as_of);
    select max(closing_balance) keep (dense_rank last order by date_to, statement_id) into l_bank
      from AFD_FIN_BANK_STATEMENTS where bank_account_id = b.bank_account_id and date_to <= p_as_of;
    -- ledger lines up to the date not (yet) on a statement up to the date
    select nvl(sum(case when l.credit > 0 then l.credit end), 0), nvl(sum(case when l.debit > 0 then l.debit end), 0)
      into l_unpres, l_uncred
      from AFD_FIN_JOURNAL_LINES l join AFD_FIN_JOURNALS j on j.journal_id = l.journal_id
     where l.account_ref_id = b.account_ref_id and j.doc_status in ('POSTED','REVERSED') and j.journal_date <= p_as_of
       and not exists (select 1 from AFD_FIN_BANK_STMT_LINES s join AFD_FIN_BANK_STATEMENTS t on t.statement_id = s.statement_id
                        where s.matched_line_id = l.line_id and s.txn_date <= p_as_of);
    -- statement lines up to the date that are not in the books (bank charges, interest, unknown receipts)
    select nvl(sum(s.amount), 0) into l_notbook
      from AFD_FIN_BANK_STMT_LINES s join AFD_FIN_BANK_STATEMENTS t on t.statement_id = s.statement_id
     where t.bank_account_id = b.bank_account_id and s.txn_date <= p_as_of and s.match_status in ('UNMATCHED','EXCLUDED');
    select json_object('bank_account' value b.account_code, 'currency' value b.currency_code, 'as_of' value to_char(p_as_of, 'YYYY-MM-DD'),
             'book_balance' value l_book, 'unpresented_payments' value l_unpres, 'uncredited_receipts' value l_uncred,
             'bank_lines_not_in_books' value l_notbook,
             'adjusted_book_balance' value l_book + l_notbook,
             'bank_balance' value l_bank, 'adjusted_bank_balance' value nvl(l_bank, 0) + l_uncred - l_unpres,
             'difference' value (l_book + l_notbook) - (nvl(l_bank, 0) + l_uncred - l_unpres)
             returning clob) into l from dual;
    return l;
  end;
end AFD_FIN_BANK;
/
