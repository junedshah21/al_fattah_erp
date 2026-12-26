-- Finance & Accounting functional test suite (PL/SQL, runs inside the database).
-- Part 1 creates its own fixtures (company T_FINTEST, isolation company T_FINOUT, test users TF_*), exercises the
-- Finance APIs as different users and checks the results against values worked out by hand in the comments.
-- Part 2 replays, for one existing company that has not activated Finance, every business event Purchase, Inventory
-- and Sales wrote to the outbox, and checks the accounting invariants against the source documents.
-- Everything is ROLLED BACK at the end: no data is kept and nothing commits.
-- Output: one line per check (PASS/FAIL/SKIP) and a summary line.
-- Safe to run on a development schema only; it refuses to run if T_FINTEST already exists.
set serveroutput on size unlimited
declare
  g_pass pls_integer := 0; g_fail pls_integer := 0; g_skip pls_integer := 0;
  co number; co2 number; br number; fy number; fy20 number; s1 number; c1 number; term number;
  j number; j2 number; j3 number; jr number; v number; v2 number; v3 number; v4 number; bk number; bk_usd number; st number;
  a_rent number; a_bank number; a_bank_usd number; a_ar number; a_ap number; a_prepaid number; a_cap number; a_inc number;
  a_re number; a_fxl number; a_fxu number; a_accr number; a_plant number; a_accdep number; a_dep number; a_disp number;
  acat number; ast number; p_dec number; p_jul number; p_dec20 number; tk number; n number; m number; x number; y number;
  s varchar2(4000); c clob; l_co number; l_before number; l_after number; l_replayed pls_integer := 0;

  procedure section(p varchar2) is begin dbms_output.put_line('-- ' || p); end;
  procedure chk(p_name varchar2, p_ok boolean, p_info varchar2 default null) is
  begin
    if p_ok then g_pass := g_pass + 1; dbms_output.put_line('PASS ' || p_name);
    else g_fail := g_fail + 1; dbms_output.put_line('FAIL ' || p_name || case when p_info is not null then ' [' || substr(p_info, 1, 300) || ']' end); end if;
  end;
  procedure skip(p_name varchar2, p_why varchar2) is
  begin g_skip := g_skip + 1; dbms_output.put_line('SKIP ' || p_name || ' (' || p_why || ')'); end;
  procedure as_user(u varchar2) is begin AFD_CORE.set_test_user(u); end;
  procedure grant_cap(u varchar2, p_co number, cap varchar2, p_mod varchar2 default 'FINANCE') is
  begin insert into AFD_SEC_USER_ACCESS (user_name, company_id, module_code, capability) values (u, p_co, p_mod, cap); end;
  function num(p_sql varchar2) return number is r number; begin execute immediate p_sql into r; return r; end;
  function acc(p_code varchar2, p_co number default null) return number is r number;
  begin select account_ref_id into r from AFD_ACCOUNT_REFS where company_id = nvl(p_co, co) and account_code = p_code; return r; end;
  function jstat(p number) return varchar2 is r varchar2(30); begin select doc_status into r from AFD_FIN_JOURNALS where journal_id = p; return r; end;
  function vstat(p number) return varchar2 is r varchar2(30); begin select doc_status into r from AFD_FIN_VOUCHERS where voucher_id = p; return r; end;
  -- balance (debit - credit, base currency) of an account over posted journals, optionally up to a date
  function bal(p_acc number, p_to date default null) return number is r number;
  begin
    select nvl(sum(l.debit_base - l.credit_base), 0) into r from AFD_FIN_JOURNAL_LINES l join AFD_FIN_JOURNALS jj on jj.journal_id = l.journal_id
     where l.account_ref_id = p_acc and jj.doc_status in ('POSTED','REVERSED') and (p_to is null or jj.journal_date <= p_to);
    return r;
  end;
  function err(p_block varchar2) return varchar2 is   -- runs a PL/SQL block; returns the error text or 'OK'
  begin
    execute immediate 'begin ' || p_block || ' end;';
    return 'OK';
  exception when others then return sqlerrm;
  end;
  function journal(p_date date, p_dr number, p_cr number, p_amt number, p_desc varchar2 default 'Test journal',
                   p_type varchar2 default 'MANUAL') return number is
    l number; ln number;
  begin
    l := AFD_FIN_GL.journal_create(co, p_type, p_date, 'INR', 1, p_desc);
    ln := AFD_FIN_GL.journal_add_line(l, p_dr, p_amt, 0, p_desc);
    ln := AFD_FIN_GL.journal_add_line(l, p_cr, 0, p_amt, p_desc);
    return l;
  end;
begin
  select count(*) into n from AFD_SAAS_COMPANIES where company_code in ('T_FINTEST', 'T_FINOUT');
  if n > 0 then raise_application_error(-20001, 'T_FINTEST exists: this suite runs only on a schema without its fixtures.'); end if;

  ------------------------------------------------------------------ fixtures
  insert into AFD_SAAS_COMPANIES (company_code, legal_name, country_code, state_name, base_currency, fy_start_month)
  values ('T_FINTEST', 'Finance test company', 'IN', 'Maharashtra', 'INR', 4) returning company_id into co;
  insert into AFD_SAAS_COMPANIES (company_code, legal_name, country_code, base_currency, fy_start_month)
  values ('T_FINOUT', 'Finance isolation company', 'IN', 'INR', 4) returning company_id into co2;
  insert into AFD_SAAS_BRANCHES (company_id, branch_code, branch_name, branch_type, country_code, is_head_office)
  values (co, 'TF-HQ', 'Test HQ', 'OFFICE', 'IN', 'Y') returning branch_id into br;
  insert into AFD_CFG_FINANCIAL_YEARS (company_id, fy_code, fy_name, start_date, end_date, status)
  values (co, 'TF-FY', 'Test year', add_months(trunc(sysdate, 'MM'), -6), add_months(trunc(sysdate, 'MM'), 6) - 1, 'OPEN') returning fy_id into fy;
  insert into AFD_CFG_FINANCIAL_YEARS (company_id, fy_code, fy_name, start_date, end_date, status)
  values (co, 'TF-FY20', 'Test year 2020', date '2020-01-01', date '2020-12-31', 'OPEN') returning fy_id into fy20;
  insert into AFD_CFG_FINANCIAL_YEARS (company_id, fy_code, fy_name, start_date, end_date, status)
  values (co2, 'TO-FY', 'Isolation year', add_months(trunc(sysdate, 'MM'), -6), add_months(trunc(sysdate, 'MM'), 6) - 1, 'OPEN');
  insert into AFD_CFG_EXCHANGE_RATES (company_id, from_currency, to_currency, effective_date, exchange_rate, rate_type, rate_source)
  values (co, 'USD', 'INR', add_months(trunc(sysdate), -3), 83, 'SPOT', 'Test rate');
  insert into AFD_PAYMENT_TERMS (company_id, term_code, term_name, net_days) values (co, 'TF-N30', 'Net 30', 30) returning term_id into term;
  insert into AFD_PUR_SUPPLIERS (company_id, legal_name, supplier_type, country_code, tax_registration_no, currency_code, payment_term_id)
  values (co, 'Finance Test Supplier', 'GOODS', 'IN', 'T-FIN-1', 'INR', term) returning supplier_id into s1;
  insert into AFD_SAL_CUSTOMERS (company_id, legal_name, customer_type, country_code, state_code, gst_reg_type, currency_code,
                                 payment_term_id, credit_limit, credit_days, risk_class)
  values (co, 'Finance Test Customer', 'DOMESTIC', 'IN', '27', 'UNREGISTERED', 'INR', term, 100000, 30, 'LOW') returning customer_id into c1;
  grant_cap('TF_CTL', co, 'FIN_CONTROLLER'); grant_cap('TF_CTL', co, 'ADMIN');
  grant_cap('TF_ACC', co, 'ACCOUNTANT'); grant_cap('TF_ACC', co, 'APPROVER'); grant_cap('TF_ACC', co, 'AR_CLERK');
  grant_cap('TF_APP', co, 'APPROVER'); grant_cap('TF_APP', co, 'VIEWER');
  grant_cap('TF_CSH', co, 'CASHIER');
  grant_cap('TF_VIEW', co, 'VIEWER');
  grant_cap('TF_OUT', co2, 'FIN_CONTROLLER');

  ------------------------------------------------------------------ 1. setup and activation
  section('1 setup and activation');
  as_user('TF_CTL');
  AFD_FIN.ensure_settings(co);
  chk('finance starts in SETUP', AFD_FIN.settings(co).finance_status = 'SETUP');
  s := err('declare n number; begin n := AFD_FIN_ENG.process_pending(' || co || '); end;');
  chk('events are not processed before activation', s like '%not active%', s);
  s := err('AFD_FIN.activate(' || co || ');');
  chk('activation needs a go-live date', s like '%go-live%', s);
  as_user('TF_ACC');
  s := err('declare n number; begin n := AFD_FIN.apply_coa_template(' || co || '); end;');
  chk('an accountant cannot apply the chart template', s like '%ORA-20100%' or s like '%not allowed%' or s like '%access%', s);
  as_user('TF_CTL');
  n := AFD_FIN.apply_coa_template(co);
  chk('chart template adds the synthetic accounts', n >= 70, n);
  chk('every required role is mapped', AFD_FIN.missing_roles(co) is null, AFD_FIN.missing_roles(co));
  m := AFD_FIN.apply_coa_template(co);
  chk('re-applying the template adds nothing', m = 0, m);
  a_rent := acc('6300'); a_bank := acc('1150'); a_ar := acc('1200'); a_ap := acc('2100'); a_prepaid := acc('1600');
  a_cap := acc('3100'); a_inc := acc('4200'); a_re := acc('3200'); a_fxl := acc('7910'); a_fxu := acc('7920'); a_accr := acc('2600');
  a_plant := acc('1710'); a_accdep := acc('1790'); a_dep := acc('6500'); a_disp := acc('7930');
  AFD_FIN.save_settings(co, trunc(sysdate, 'MM'), 'NEVER', 0, 'NEVER', 0, 'N', 1, 'OFF', 5);
  AFD_FIN.activate(co);
  chk('finance active after setup', AFD_FIN.settings(co).finance_status = 'ACTIVE');
  s := err('AFD_FIN.save_settings(' || co || ', trunc(sysdate, ''MM'') - 40, ''NEVER'', 0, ''NEVER'', 0, ''N'', 1, ''OFF'', 5);');
  chk('the go-live date cannot change once active', s like '%cannot change%', s);
  chk('accounting periods generated for the year', num('select count(*) from AFD_CFG_ACCOUNTING_PERIODS where fy_id = ' || fy) = 12);
  p_dec := AFD_FIN.period_id(co, trunc(sysdate));
  p_jul := AFD_FIN.period_id(co, add_months(trunc(sysdate, 'MM'), -5));

  ------------------------------------------------------------------ 2. manual journals
  section('2 manual journals');
  as_user('TF_ACC');
  j := journal(trunc(sysdate), a_rent, a_prepaid, 1000, 'Rent December');
  s := AFD_FIN_GL.journal_submit(j);
  chk('balanced journal posts without approval when the policy is NEVER', jstat(j) = 'POSTED', s || ' ' || jstat(j));
  chk('posted journal is numbered JV-', num('select count(*) from AFD_FIN_JOURNALS where journal_id = ' || j || ' and journal_no like ''JV-%''') = 1);
  chk('rent debited 1000', bal(a_rent) = 1000, bal(a_rent));
  chk('prepaid credited 1000', bal(a_prepaid) = -1000, bal(a_prepaid));
  j2 := AFD_FIN_GL.journal_create(co, 'MANUAL', trunc(sysdate), 'INR', 1, 'Unbalanced');
  n := AFD_FIN_GL.journal_add_line(j2, a_rent, 500, 0);
  n := AFD_FIN_GL.journal_add_line(j2, a_prepaid, 0, 400);
  s := err('declare s varchar2(30); begin s := AFD_FIN_GL.journal_submit(' || j2 || '); end;');
  chk('unbalanced journal is refused', s not like 'OK' and jstat(j2) = 'DRAFT', s);
  s := err('declare n number; begin n := AFD_FIN_GL.journal_add_line(' || j2 || ', ' || a_ar || ', 100, 0); end;');
  chk('control account (receivables) refused in a manual journal', s <> 'OK', s);
  s := err('declare n number; begin n := AFD_FIN_GL.journal_add_line(' || j2 || ', ' || a_bank || ', 100, 0); end;');
  chk('bank control account refused in a manual journal', s <> 'OK', s);
  s := err('declare n number; begin n := AFD_FIN_GL.journal_add_line(' || j2 || ', ' || acc('1000') || ', 100, 0); end;');
  chk('header (non-posting) account refused', s <> 'OK', s);
  AFD_FIN_GL.journal_cancel(j2, 'Test cancel');
  chk('draft journal cancelled', jstat(j2) = 'CANCELLED');
  as_user('TF_VIEW');
  s := err('declare n number; begin n := AFD_FIN_GL.journal_create(' || co || ', ''MANUAL'', trunc(sysdate), ''INR'', 1, ''x''); end;');
  chk('a viewer cannot create a journal', s like '%ORA-20100%', s);
  as_user('TF_CTL');
  s := err('update AFD_FIN_JOURNALS set description = ''tampered'' where journal_id = ' || j || ';');
  chk('direct update of a posted journal refused', s like '%ORA-20100%', s);
  s := err('delete from AFD_FIN_JOURNAL_LINES where journal_id = ' || j || ';');
  chk('direct delete of journal lines refused', s like '%ORA-20100%', s);
  s := err('insert into AFD_FIN_OPEN_ITEMS (company_id) values (' || co || ');');
  chk('direct insert of an open item refused', s like '%ORA-20100%', s);
  s := err('insert into AFD_FIN_ROLE_CATALOG (role_code, role_name, role_group, account_type) values (''X'', ''X'', ''X'', ''ASSET'');');
  chk('role catalogue is installer-only', s like '%ORA-20100%', s);
  as_user('TF_ACC');
  jr := AFD_FIN_GL.journal_reverse(j, trunc(sysdate), 'Posted to the wrong account');
  chk('reversal posted', jstat(jr) = 'POSTED' and jstat(j) = 'REVERSED', jstat(jr) || '/' || jstat(j));
  chk('reversal nets rent to zero', bal(a_rent) = 0, bal(a_rent));
  s := err('declare n number; begin n := AFD_FIN_GL.journal_reverse(' || j || ', trunc(sysdate), ''again''); end;');
  chk('a journal is reversed only once', s <> 'OK', s);
  chk('trial balance of the company balances', num('select nvl(sum(debit_base - credit_base), 0) from AFD_FIN_JOURNAL_LINES l join AFD_FIN_JOURNALS j on j.journal_id = l.journal_id where j.company_id = ' || co || ' and j.doc_status in (''POSTED'',''REVERSED'')') = 0);

  ------------------------------------------------------------------ 3. approval and segregation of duties
  section('3 journal approval');
  as_user('TF_CTL');
  AFD_FIN.save_settings(co, trunc(sysdate, 'MM'), 'ALWAYS', 0, 'ALWAYS', 0, 'N', 1, 'OFF', 5);
  as_user('TF_ACC');
  j3 := journal(trunc(sysdate), a_rent, a_prepaid, 2500, 'Rent needing approval');
  s := AFD_FIN_GL.journal_submit(j3);
  chk('journal waits for approval', jstat(j3) = 'SUBMITTED', s || ' ' || jstat(j3));
  chk('nothing posted while waiting', bal(a_rent) = 0, bal(a_rent));
  select min(task_id) into tk from AFD_APPROVAL_TASKS where doc_type = 'JOURNAL' and doc_id = j3 and status = 'PENDING';
  chk('approval task created', tk is not null);
  s := err('AFD_FIN_GL.approval_decide(' || nvl(tk, 0) || ', ''APPROVE'', ''self'');');
  chk('the preparer cannot approve the own journal', s <> 'OK' and jstat(j3) = 'SUBMITTED', s);
  as_user('TF_APP');
  AFD_FIN_GL.approval_decide(tk, 'APPROVE', 'Checked');
  chk('approved journal posts', jstat(j3) = 'POSTED', jstat(j3));
  chk('rent 2500 after approval', bal(a_rent) = 2500, bal(a_rent));
  as_user('TF_CTL');
  AFD_FIN.save_settings(co, trunc(sysdate, 'MM'), 'NEVER', 0, 'NEVER', 0, 'N', 1, 'OFF', 5);

  ------------------------------------------------------------------ 4. vouchers, bank and reconciliation
  section('4 vouchers and bank reconciliation');
  as_user('TF_CTL');
  bk := AFD_FIN_APAR.bank_account_create(co, 'HDFC-CUR', 'Test current account', 'BANK', 'INR', a_bank, p_last4 => '1234');
  s := err('declare n number; begin n := AFD_FIN_APAR.bank_account_create(' || co || ', ''BAD'', ''Bad'', ''BANK'', ''INR'', ' || a_rent || '); end;');
  chk('a bank account must use a bank ledger account', s <> 'OK', s);
  as_user('TF_CSH');
  -- receipt of 5,000 on account from the customer: Dr bank 5,000 / Cr receivables 5,000; open item -5,000
  v := AFD_FIN_APAR.voucher_create(co, 'RECEIPT', 'ON_ACCOUNT', trunc(sysdate) - 3, bk, 'CUSTOMER', c1, 'INR', 1, 5000, p_reference => 'NEFT-001');
  s := AFD_FIN_APAR.voucher_submit(v);
  chk('receipt voucher posted', vstat(v) = 'POSTED', s || ' ' || vstat(v));
  chk('bank debited 5000', bal(a_bank) = 5000, bal(a_bank));
  chk('receivables credited 5000', bal(a_ar) = -5000, bal(a_ar));
  chk('customer open item -5000', num('select nvl(sum(open_amount_base), 0) from AFD_FIN_OPEN_ITEMS where company_id = ' || co || ' and party_type = ''CUSTOMER''') = -5000);
  -- advance of 2,000 to the supplier: Dr supplier advances / Cr bank
  v2 := AFD_FIN_APAR.voucher_create(co, 'PAYMENT', 'ADVANCE', trunc(sysdate) - 2, bk, 'SUPPLIER', s1, 'INR', 1, 2000, p_reference => 'CHQ-777');
  s := AFD_FIN_APAR.voucher_submit(v2);
  chk('payment voucher posted (policy NEVER)', vstat(v2) = 'POSTED', s || ' ' || vstat(v2));
  chk('bank 3000 after the payment', bal(a_bank) = 3000, bal(a_bank));
  chk('supplier advance 2000', bal(acc('1500')) = 2000, bal(acc('1500')));
  chk('AR subledger equals control', AFD_FIN_CLOSE.subledger_diff(co, 'CUSTOMER') = 0, AFD_FIN_CLOSE.subledger_diff(co, 'CUSTOMER'));
  chk('AP subledger equals control', AFD_FIN_CLOSE.subledger_diff(co, 'SUPPLIER') = 0, AFD_FIN_CLOSE.subledger_diff(co, 'SUPPLIER'));
  -- statement: +5,000 receipt, -2,000 cheque, -50 bank charges; opening 0, closing 2,950
  st := AFD_FIN_BANK.statement_import(bk, 'STMT-TEST-1', trunc(sysdate) - 10, trunc(sysdate), 0, 2950,
          'date,description,reference,amount' || chr(10) || to_char(trunc(sysdate) - 3, 'YYYY-MM-DD') || ',NEFT receipt,NEFT-001,5000' || chr(10)
          || to_char(trunc(sysdate) - 1, 'YYYY-MM-DD') || ',Cheque 777,CHQ-777,-2000' || chr(10)
          || to_char(trunc(sysdate), 'YYYY-MM-DD') || ',Bank charges,,-50');
  chk('statement imported with 3 lines', num('select count(*) from AFD_FIN_BANK_STMT_LINES where statement_id = ' || st) = 3);
  s := err('declare n number; begin n := AFD_FIN_BANK.statement_import(' || bk || ', ''STMT-BAD'', trunc(sysdate) - 10, trunc(sysdate), 0, 100, ''2026-01-01,x,,50''); end;');
  chk('statement whose lines do not reach the closing balance is refused', s <> 'OK', s);
  n := AFD_FIN_BANK.auto_match(st);
  chk('auto match finds the receipt and the cheque', n = 2, n);
  c := AFD_FIN_BANK.brs(bk, trunc(sysdate));
  chk('reconciliation difference is zero', json_value(c, '$.difference' returning number) = 0, dbms_lob.substr(c, 300, 1));
  chk('bank charges shown as not in the books (-50)', json_value(c, '$.bank_lines_not_in_books' returning number) = -50, dbms_lob.substr(c, 300, 1));
  s := err('AFD_FIN_APAR.voucher_reverse(' || v || ', trunc(sysdate), ''x'');');
  chk('a bank-matched voucher cannot be reversed', s <> 'OK', s);

  ------------------------------------------------------------------ 5. foreign currency and allocation
  section('5 foreign currency settlement');
  as_user('TF_CTL');
  x := acc('1100');
  insert into AFD_ACCOUNT_REFS (company_id, account_code, account_name, account_class, status, parent_id, account_type, normal_balance,
                                posting_flag, control_type, cash_flow_category, currency_code, allow_manual)
  values (co, '1160', 'Bank - USD account', 'BANK', 'ACTIVE', x, 'ASSET', 'D', 'Y', 'BANK', 'CASH', 'USD', 'N')
  returning account_ref_id into a_bank_usd;
  bk_usd := AFD_FIN_APAR.bank_account_create(co, 'HDFC-USD', 'Test USD account', 'BANK', 'USD', a_bank_usd);
  as_user('TF_CSH');
  -- 100 USD received on account at 83 (8,300 INR), refunded at 85 (8,500 INR): realised exchange loss 200
  v3 := AFD_FIN_APAR.voucher_create(co, 'RECEIPT', 'ON_ACCOUNT', trunc(sysdate) - 2, bk_usd, 'CUSTOMER', c1, 'USD', 83, 100);
  s := AFD_FIN_APAR.voucher_submit(v3);
  v4 := AFD_FIN_APAR.voucher_create(co, 'PAYMENT', 'REFUND', trunc(sysdate) - 1, bk_usd, 'CUSTOMER', c1, 'USD', 85, 100);
  s := AFD_FIN_APAR.voucher_submit(v4);
  chk('USD receipt and refund posted', vstat(v3) = 'POSTED' and vstat(v4) = 'POSTED', vstat(v3) || '/' || vstat(v4));
  chk('USD bank ledger nets to -200 INR (8300 in, 8500 out)', bal(a_bank_usd) = -200, bal(a_bank_usd));
  select max(open_item_id) into x from AFD_FIN_OPEN_ITEMS where doc_type = 'FIN_PAYMENT' and doc_id = v4;
  select max(open_item_id) into y from AFD_FIN_OPEN_ITEMS where doc_type = 'FIN_RECEIPT' and doc_id = v3;
  if x is null or y is null then
    select max(case when amount > 0 then open_item_id end), max(case when amount < 0 then open_item_id end) into x, y
      from AFD_FIN_OPEN_ITEMS where company_id = co and currency_code = 'USD';
  end if;
  as_user('TF_ACC');
  n := AFD_FIN_APAR.allocate(x, y, 100, trunc(sysdate));
  chk('both USD items settled', num('select count(*) from AFD_FIN_OPEN_ITEMS where open_item_id in (' || x || ',' || y || ') and item_status = ''SETTLED'' and open_amount_base = 0') = 2);
  chk('realised exchange loss 200', bal(a_fxl) = 200, bal(a_fxl));
  chk('receivables control nets to zero for the USD pair', AFD_FIN_CLOSE.subledger_diff(co, 'CUSTOMER') = 0, AFD_FIN_CLOSE.subledger_diff(co, 'CUSTOMER'));
  s := err('declare n number; begin n := AFD_FIN_APAR.allocate(' || x || ', ' || y || ', 1, trunc(sysdate)); end;');
  chk('a settled item cannot be allocated again', s <> 'OK', s);

  ------------------------------------------------------------------ 6. revaluation
  section('6 period-end revaluation');
  as_user('TF_CSH');
  v3 := AFD_FIN_APAR.voucher_create(co, 'RECEIPT', 'ON_ACCOUNT', trunc(sysdate) - 1, bk_usd, 'CUSTOMER', c1, 'USD', 83, 100);
  s := AFD_FIN_APAR.voucher_submit(v3);
  as_user('TF_CTL');
  insert into AFD_CFG_EXCHANGE_RATES (company_id, from_currency, to_currency, effective_date, exchange_rate, rate_type, rate_source)
  values (co, 'USD', 'INR', trunc(sysdate), 84, 'SPOT', 'Test rate');
  x := bal(a_fxu);
  n := AFD_FIN_CLOSE.revalue(p_dec);
  -- open advance of 100 USD from the customer: 8,300 at 83, 8,400 at 84 -> receivables credited 100, unrealised loss 100
  chk('unrealised exchange difference 100', bal(a_fxu) - x = 100, bal(a_fxu) - x);
  chk('revaluation journal reverses on the next day',
      num('select count(*) from AFD_FIN_JOURNALS j join AFD_FIN_REVALUATIONS r on r.journal_id = j.journal_id join AFD_CFG_ACCOUNTING_PERIODS p on p.period_id = r.period_id where r.revaluation_id = ' || n || ' and j.auto_reverse_date = p.end_date + 1') = 1);
  s := err('declare n number; begin n := AFD_FIN_CLOSE.revalue(' || p_dec || '); end;');
  chk('a period is revalued once', s <> 'OK', s);

  ------------------------------------------------------------------ 7. fixed assets
  section('7 fixed assets');
  as_user('TF_CTL');
  insert into AFD_FIN_ASSET_CATEGORIES (company_id, category_code, category_name, asset_account_id, accum_dep_account_id, dep_expense_account_id,
                                        dep_method, useful_life_months, residual_pct, wdv_rate_pct)
  values (co, 'PLANT', 'Plant', a_plant, a_accdep, a_dep, 'SLM', 60, 0, 0) returning asset_category_id into acat;
  as_user('TF_ACC');
  ast := AFD_FIN_CLOSE.asset_create(co, 'Test lathe', acat, trunc(sysdate, 'MM'), 120000, 0, 60);
  AFD_FIN_CLOSE.asset_capitalise(ast, trunc(sysdate, 'MM'), a_accr);
  chk('asset capitalised: plant 120000', bal(a_plant) = 120000, bal(a_plant));
  n := AFD_FIN_CLOSE.depreciation_run(co, p_dec);
  -- straight line: 120,000 / 60 months = 2,000 a month
  chk('monthly depreciation 2000', bal(a_dep) = 2000 and bal(a_accdep) = -2000, bal(a_dep));
  n := AFD_FIN_CLOSE.depreciation_run(co, p_dec);
  chk('depreciation runs once per period', n = 0 and bal(a_dep) = 2000, n);
  as_user('TF_CTL');
  AFD_FIN_CLOSE.asset_dispose(ast, trunc(sysdate), 115000, a_prepaid);
  -- book value 118,000, proceeds 115,000: loss 3,000
  chk('loss on disposal 3000', bal(a_disp) = 3000, bal(a_disp));
  chk('asset account cleared', bal(a_plant) = 0 and bal(a_accdep) = 0, bal(a_plant) || '/' || bal(a_accdep));

  ------------------------------------------------------------------ 8. period close and year-end close
  section('8 period and year-end close');
  as_user('TF_CTL');
  n := AFD_FIN_CLOSE.run_checks(p_jul);
  chk('closing checklist of a quiet period has no blocking finding', n = 0, n);
  AFD_FIN_CLOSE.close_period(p_jul, 'Month end');
  chk('period closed', AFD_FIN.period_status(p_jul) = 'CLOSED');
  as_user('TF_ACC');
  s := err('declare l number; n number; s varchar2(30); begin l := AFD_FIN_GL.journal_create(' || co || ', ''MANUAL'', date ''' ||
           to_char(add_months(trunc(sysdate, 'MM'), -5) + 3, 'YYYY-MM-DD') || ''', ''INR'', 1, ''late''); end;');
  chk('no journal in a closed period', s <> 'OK', s);
  s := err('AFD_FIN_CLOSE.reopen_period(' || p_jul || ', ''x'');');
  chk('an accountant cannot reopen a period', s <> 'OK', s);
  as_user('TF_CTL');
  AFD_FIN_CLOSE.lock_period(p_jul, 'Audit');
  chk('period locked', AFD_FIN.period_status(p_jul) = 'LOCKED');
  AFD_FIN_CLOSE.reopen_period(p_jul, 'Correction approved by the owner');
  chk('locked period reopened by the Finance administrator', AFD_FIN.period_status(p_jul) = 'OPEN');
  -- year 2020: rent 400, other income 1,000 -> profit 600 to retained earnings
  as_user('TF_ACC');
  j := journal(date '2020-06-15', a_rent, a_cap, 400, 'Rent 2020'); s := AFD_FIN_GL.journal_submit(j);
  j2 := journal(date '2020-07-15', a_prepaid, a_inc, 1000, 'Income 2020'); s := AFD_FIN_GL.journal_submit(j2);
  as_user('TF_CTL');
  for p in (select period_id from AFD_CFG_ACCOUNTING_PERIODS where fy_id = fy20 and period_no < 12 order by period_no) loop
    AFD_FIN_CLOSE.close_period(p.period_id, 'Year 2020');
  end loop;
  s := err('declare n number; begin n := AFD_FIN_CLOSE.year_close(' || fy20 || ', null); end;');
  chk('year close needs a reason', s <> 'OK', s);
  x := bal(a_re);
  j3 := AFD_FIN_CLOSE.year_close(fy20, 'Board approval TEST');
  chk('profit 600 moved to retained earnings', bal(a_re) - x = -600, bal(a_re) - x);
  chk('profit and loss accounts of 2020 are zero after closing',
      num('select nvl(sum(l.debit_base - l.credit_base), 0) from AFD_FIN_JOURNAL_LINES l join AFD_FIN_JOURNALS j on j.journal_id = l.journal_id join AFD_ACCOUNT_REFS a on a.account_ref_id = l.account_ref_id where j.company_id = ' || co || ' and j.doc_status in (''POSTED'',''REVERSED'') and j.journal_date between date ''2020-01-01'' and date ''2020-12-31'' and a.account_type in (''REVENUE'',''COGS'',''EXPENSE'',''OTHER_INCOME'',''OTHER_EXPENSE'')') = 0);
  chk('statements: profit and loss of 2020 shows the profit 600 (closing entries excluded)',
      AFD_FIN_UI.pl_net(co, date '2020-01-01', date '2020-12-31') = 600, AFD_FIN_UI.pl_net(co, date '2020-01-01', date '2020-12-31'));
  chk('statements: no profit of 2020 left unclosed on the balance sheet', AFD_FIN_UI.type_total(co, 'PL', date '2020-12-31') = 0,
      AFD_FIN_UI.type_total(co, 'PL', date '2020-12-31'));
  chk('statements: balance sheet balances after the year close', AFD_FIN_UI.bs_difference(co, trunc(sysdate)) = 0
      and AFD_FIN_UI.bs_difference(co, date '2020-12-31') = 0, AFD_FIN_UI.bs_difference(co, trunc(sysdate)));
  chk('financial year closed', num('select count(*) from AFD_CFG_FINANCIAL_YEARS where fy_id = ' || fy20 || ' and status = ''CLOSED''') = 1);
  select max(period_id) into p_dec20 from AFD_CFG_ACCOUNTING_PERIODS where fy_id = fy20 and period_no = 1;
  s := err('AFD_FIN_CLOSE.reopen_period(' || p_dec20 || ', ''x'');');
  chk('periods of a closed year cannot be reopened', s <> 'OK', s);

  ------------------------------------------------------------------ 9. recurring journals and auto reversal
  section('9 recurring and accrual reversal');
  as_user('TF_CTL');
  insert into AFD_FIN_RECURRING (company_id, template_name, frequency, next_run_date, currency_code)
  values (co, 'Monthly rent', 'MONTHLY', trunc(sysdate, 'MM'), 'INR') returning recurring_id into x;
  insert into AFD_FIN_RECURRING_LINES (recurring_id, company_id, line_no, account_ref_id, debit, credit) values (x, co, 1, a_rent, 300, 0);
  insert into AFD_FIN_RECURRING_LINES (recurring_id, company_id, line_no, account_ref_id, debit, credit) values (x, co, 2, a_prepaid, 0, 300);
  y := bal(a_rent);
  n := AFD_FIN_GL.run_recurring(co, trunc(sysdate));
  m := AFD_FIN_GL.run_recurring(co, trunc(sysdate));
  chk('recurring journal posted exactly once', n = 1 and m = 0 and bal(a_rent) - y = 300, n || '/' || m || '/' || (bal(a_rent) - y));
  as_user('TF_ACC');
  j := AFD_FIN_GL.journal_create(co, 'ACCRUAL', trunc(sysdate) - 1, 'INR', 1, 'Accrued audit fee', p_auto_reverse_date => trunc(sysdate));
  n := AFD_FIN_GL.journal_add_line(j, a_rent, 700, 0); n := AFD_FIN_GL.journal_add_line(j, a_accr, 0, 700);
  s := AFD_FIN_GL.journal_submit(j);
  y := bal(a_accr);
  n := AFD_FIN_GL.run_auto_reversals(co, trunc(sysdate));
  chk('accrual reversed on its date', n = 1 and bal(a_accr) - y = 700 and jstat(j) = 'REVERSED', n || '/' || (bal(a_accr) - y));

  ------------------------------------------------------------------ 10. company isolation
  section('9b financial statements of the test company');
  chk('statements: trial balance, balance sheet and cash flow reconcile for the test company',
      AFD_FIN_UI.bs_difference(co, trunc(sysdate)) = 0
      and AFD_FIN_UI.cash_flow_total(co, date '2000-01-01', trunc(sysdate)) = AFD_FIN_UI.cash_balance(co, trunc(sysdate))
      and AFD_FIN_UI.cash_balance(co, trunc(sysdate)) <> 0,
      AFD_FIN_UI.bs_difference(co, trunc(sysdate)) || ' / ' || AFD_FIN_UI.cash_flow_total(co, date '2000-01-01', trunc(sysdate)) || ' / ' || AFD_FIN_UI.cash_balance(co, trunc(sysdate)));
  chk('statements: profit of the running year equals the profit and loss accounts not yet closed',
      AFD_FIN_UI.pl_net(co, date '2021-01-01', trunc(sysdate)) = AFD_FIN_UI.type_total(co, 'PL', trunc(sysdate)),
      AFD_FIN_UI.pl_net(co, date '2021-01-01', trunc(sysdate)) || ' / ' || AFD_FIN_UI.type_total(co, 'PL', trunc(sysdate)));
  as_user('TF_OUT');
  chk('statements: another company''s user gets no figures', AFD_FIN_UI.trial_balance_html(co, date '2000-01-01', trunc(sysdate)) not like '%<table%');
  as_user('TF_CTL');

  section('10 company isolation');
  as_user('TF_OUT');
  chk('another company sees no journals of the test company', num('select count(*) from AFD_FIN_JOURNALS_V where company_id = ' || co) = 0);
  chk('another company sees no ledger lines', num('select count(*) from AFD_FIN_LEDGER_V where company_id = ' || co) = 0);
  s := err('declare n number; begin n := AFD_FIN_GL.journal_create(' || co || ', ''MANUAL'', trunc(sysdate), ''INR'', 1, ''x''); end;');
  chk('no journal in a company without access', s like '%ORA-20100%', s);
  s := err('declare c clob; begin c := AFD_FIN_BANK.brs(' || bk || ', trunc(sysdate)); end;');
  chk('no bank reconciliation of another company', s like '%ORA-20100%', s);
  as_user('TF_CTL');
  chk('own company visible in the views', num('select count(*) from AFD_FIN_JOURNALS_V where company_id = ' || co) > 0);

  ------------------------------------------------------------------ 11. replay of the existing business events
  section('11 business event replay (existing data)');
  for k in (select x.company_id, count(*) cnt from AFD_INTEGRATION_EVENTS x
             where x.target_module = 'FINANCE'
               and not exists (select 1 from AFD_FIN_SETTINGS f where f.company_id = x.company_id and f.finance_status = 'ACTIVE')
             group by x.company_id order by count(*) desc) loop
    l_co := k.company_id; l_replayed := l_replayed + 1;
    dbms_output.put_line('   replaying company ' || l_co || ' (' || k.cnt || ' events)');
    as_user(null);
    grant_cap('TF_CTL', l_co, 'FIN_CONTROLLER'); grant_cap('TF_CTL', l_co, 'ADMIN');
    grant_cap('TF_CTL', l_co, 'ADMIN', 'PURCHASE');
    as_user('TF_CTL');
    n := AFD_FIN.apply_coa_template(l_co);
    -- historical mode first: go-live after every event -> nothing is posted automatically
    AFD_FIN.save_settings(l_co, trunc(sysdate) + 1, 'NEVER', 0, 'NEVER', 0, 'N', 1, 'OFF', 5);
    AFD_FIN.activate(l_co);
    n := AFD_FIN_ENG.process_pending(l_co);
    chk('events before go-live are not posted', n = 0 and num('select count(*) from AFD_FIN_JOURNALS where company_id = ' || l_co) = 0, n);
    chk('events before go-live are HISTORICAL', num('select count(*) from AFD_FIN_EVENT_LOG where company_id = ' || l_co || ' and fin_status <> ''HISTORICAL''') = 0);
    select nvl(min(case when event_type in ('INVENTORY_VALUE_CHANGE','AP_INVOICE_APPROVED','SALES_INVOICE_POSTED') then event_id end), min(event_id))
      into x from AFD_FIN_EVENT_LOG where company_id = l_co and fin_status = 'HISTORICAL';
    c := AFD_FIN_ENG.preview(x);
    chk('preview shows the result and keeps nothing', json_value(c, '$.result') in ('POSTED','NOT_APPLICABLE','RECONCILED','AWAITING_APPROVAL')
        and num('select count(*) from AFD_FIN_JOURNALS where company_id = ' || l_co) = 0
        and num('select count(*) from AFD_FIN_VOUCHERS where company_id = ' || l_co) = 0, dbms_lob.substr(c, 200, 1));
    c := AFD_FIN_ENG.historical_preview(l_co);
    chk('historical preview counts the events', json_value(c, '$.historical_events' returning number) > 0, dbms_lob.substr(c, 200, 1));
    as_user(null);
    grant_cap('TF_ACC2', l_co, 'ACCOUNTANT');
    as_user('TF_ACC2');
    s := err('AFD_FIN_ENG.historical_apply(' || x || ', ''review'');');
    chk('an accountant cannot post a historical event', s like '%ORA-20100%', s);
    as_user('TF_CTL');
    AFD_FIN_ENG.historical_apply(x, 'Reviewed in test');
    chk('historical event posted after review', num('select count(*) from AFD_FIN_EVENT_LOG where event_id = ' || x || ' and fin_status in (''POSTED'',''NOT_APPLICABLE'',''RECONCILED'')') = 1);
    s := err('AFD_FIN_ENG.historical_apply(' || x || ', ''again'');');
    chk('a historical event is posted once', s <> 'OK', s);
    -- the rest as if Finance had gone live before the events (direct replay)
    for g in (select event_id from AFD_FIN_EVENT_LOG where company_id = l_co and fin_status = 'HISTORICAL' order by event_id) loop
      AFD_FIN_ENG.historical_apply(g.event_id, 'Replay test');
    end loop;
    chk('no event failed', num('select count(*) from AFD_FIN_EVENT_LOG where company_id = ' || l_co || ' and fin_status in (''FAILED'',''PENDING'',''HISTORICAL'')') = 0,
        num('select count(*) from AFD_FIN_EVENT_LOG where company_id = ' || l_co || ' and fin_status in (''FAILED'',''PENDING'',''HISTORICAL'')'));
    for r in (select event_type, last_error from AFD_FIN_EVENT_LOG where company_id = l_co and fin_status = 'FAILED' and rownum <= 5) loop
      dbms_output.put_line('     failed ' || r.event_type || ': ' || r.last_error);
    end loop;
    chk('every journal balances (base currency)',
        num('select count(*) from AFD_FIN_JOURNALS where company_id = ' || l_co || ' and doc_status = ''POSTED'' and total_debit_base <> total_credit_base') = 0);
    chk('lines agree with the journal totals', num('select count(*) from AFD_FIN_JOURNALS j where company_id = ' || l_co ||
        ' and doc_status in (''POSTED'',''REVERSED'') and total_debit_base <> (select sum(debit_base) from AFD_FIN_JOURNAL_LINES l where l.journal_id = j.journal_id)') = 0);
    chk('at most one live journal per event', num('select count(*) from (select event_id from AFD_FIN_JOURNALS where company_id = ' || l_co ||
        ' and event_id is not null and journal_type = ''AUTO'' group by event_id having count(*) > 1)') = 0);
    chk('no journal from requisitions, orders or quotations', num('select count(*) from AFD_FIN_JOURNALS where company_id = ' || l_co ||
        ' and source_doc_type in (''PURCHASE_REQUISITION'',''PURCHASE_ORDER'',''SALES_ORDER'',''SALES_QUOTATION'',''SALES_ENQUIRY'')') = 0);
    chk('receivables subledger equals control', AFD_FIN_CLOSE.subledger_diff(l_co, 'CUSTOMER') = 0, AFD_FIN_CLOSE.subledger_diff(l_co, 'CUSTOMER'));
    chk('payables subledger equals control', AFD_FIN_CLOSE.subledger_diff(l_co, 'SUPPLIER') = 0, AFD_FIN_CLOSE.subledger_diff(l_co, 'SUPPLIER'));
    -- inventory accounts against the stock ledger (one rounding step of 0.01 at most per document)
    x := num('select nvl(sum(l.debit_base - l.credit_base), 0) from AFD_FIN_JOURNAL_LINES l join AFD_FIN_JOURNALS j on j.journal_id = l.journal_id where j.company_id = ' || l_co || ' and j.doc_status in (''POSTED'',''REVERSED'') and l.role_code = ''INVENTORY''');
    y := num('select nvl(sum(value_base), 0) from AFD_INV_LEDGER where company_id = ' || l_co);
    n := num('select count(distinct doc_id) from AFD_INV_LEDGER where company_id = ' || l_co);
    chk('inventory accounts equal the stock ledger', abs(x - y) <= 0.01 * greatest(n, 1), x || ' / ' || y);
    chk('GRNI subledger equals the GRNI account', num('select nvl(sum(value_base), 0) from AFD_FIN_GRNI_LEDGER where company_id = ' || l_co) =
        -num('select nvl(sum(l.debit_base - l.credit_base), 0) from AFD_FIN_JOURNAL_LINES l join AFD_FIN_JOURNALS j on j.journal_id = l.journal_id where j.company_id = ' || l_co || ' and j.doc_status in (''POSTED'',''REVERSED'') and l.role_code = ''GRNI'''));
    -- cost of sales posted once: COGS equals the Sales dispatch cost less return receipts (from the Sales events)
    if num('select count(*) from AFD_INTEGRATION_EVENTS where company_id = ' || l_co || ' and event_type = ''SALES_COGS''') > 0 then
      x := num('select nvl(sum(l.debit_base - l.credit_base), 0) from AFD_FIN_JOURNAL_LINES l join AFD_FIN_JOURNALS j on j.journal_id = l.journal_id where j.company_id = ' || l_co || ' and j.doc_status in (''POSTED'',''REVERSED'') and l.role_code = ''COGS''');
      y := num('select nvl(sum(json_value(payload, ''$.cogs_value_base'' returning number)), 0) from AFD_INTEGRATION_EVENTS where company_id = ' || l_co || ' and event_type in (''SALES_COGS'',''SALES_COGS_REVERSED'')')
         - num('select nvl(sum(json_value(payload, ''$.stock_value_base'' returning number)), 0) from AFD_INTEGRATION_EVENTS where company_id = ' || l_co || ' and event_type = ''SALES_RETURN_RECEIVED''');
      chk('cost of sales posted once (no duplicate COGS)', abs(x - y) <= 0.05, x || ' / ' || y);
      chk('Sales COGS events reconciled, not posted', num('select count(*) from AFD_FIN_EVENT_LOG where company_id = ' || l_co || ' and event_type = ''SALES_COGS'' and (fin_status <> ''RECONCILED'' or journal_id is not null)') = 0);
    else
      skip('cost of sales posted once', 'no Sales COGS events in company ' || l_co);
    end if;
    -- every sales invoice: receivable = invoice total in base currency (from the Sales invoice table)
    if num('select count(*) from AFD_INTEGRATION_EVENTS where company_id = ' || l_co || ' and event_type = ''SALES_INVOICE_POSTED''') > 0 then
      chk('sales invoice receivables equal the invoice totals', num('select count(*) from AFD_SAL_INVOICES s join AFD_FIN_OPEN_ITEMS o on o.doc_type = ''SALES_INVOICE'' and o.doc_id = s.invoice_id where s.company_id = ' || l_co || ' and o.amount_base <> s.total_amount_base') = 0);
    else
      skip('sales invoice receivables', 'no Sales invoices in company ' || l_co);
    end if;
    -- every supplier invoice: payable = (total - reverse charge tax) x invoice rate (from the Purchase invoice table)
    if num('select count(*) from AFD_INTEGRATION_EVENTS where company_id = ' || l_co || ' and event_type = ''AP_INVOICE_APPROVED''') > 0 then
      chk('supplier invoice payables equal total x rate', num('select count(*) from AFD_PUR_INVOICES i join AFD_FIN_OPEN_ITEMS o on o.doc_type = ''SUPPLIER_INVOICE'' and o.doc_id = i.invoice_id where i.company_id = ' || l_co || ' and o.amount = i.total_amount and abs(o.amount_base - round(i.total_amount * case when i.currency_code = (select base_currency from AFD_SAAS_COMPANIES where company_id = i.company_id) then 1 else i.exchange_rate end, 2)) > 0.01') = 0);
    else
      skip('supplier invoice payables', 'no supplier invoices in company ' || l_co);
    end if;
    -- idempotency: processing again posts nothing more
    l_before := num('select count(*) from AFD_FIN_JOURNALS where company_id = ' || l_co);
    n := AFD_FIN_ENG.process_pending(l_co);
    l_after := num('select count(*) from AFD_FIN_JOURNALS where company_id = ' || l_co);
    chk('processing again posts nothing (exactly once)', n = 0 and l_before = l_after, n || ' ' || l_before || '/' || l_after);
    select min(event_id) into x from AFD_FIN_EVENT_LOG where company_id = l_co and fin_status = 'POSTED';
    s := err('AFD_FIN_ENG.retry_event(' || nvl(x, 0) || ');');
    chk('a posted event cannot be processed again', s <> 'OK', s);
    chk('posted source events acknowledged', num('select count(*) from AFD_INTEGRATION_EVENTS x join AFD_FIN_EVENT_LOG l on l.event_id = x.event_id where x.company_id = ' || l_co || ' and l.fin_status in (''POSTED'',''RECONCILED'',''NOT_APPLICABLE'') and x.status <> ''ACKNOWLEDGED''') = 0);
    -- the statements reconcile on the replayed data
    chk('statements: balance sheet balances (assets = liabilities + equity + unclosed profit)',
        AFD_FIN_UI.bs_difference(l_co, trunc(sysdate)) = 0, AFD_FIN_UI.bs_difference(l_co, trunc(sysdate)));
    chk('statements: profit and loss equals the unclosed profit on the balance sheet',
        AFD_FIN_UI.pl_net(l_co, date '2000-01-01', trunc(sysdate)) = AFD_FIN_UI.type_total(l_co, 'PL', trunc(sysdate)),
        AFD_FIN_UI.pl_net(l_co, date '2000-01-01', trunc(sysdate)) || ' / ' || AFD_FIN_UI.type_total(l_co, 'PL', trunc(sysdate)));
    chk('statements: cash flow explains the change in cash and bank',
        AFD_FIN_UI.cash_flow_total(l_co, date '2000-01-01', trunc(sysdate)) = AFD_FIN_UI.cash_balance(l_co, trunc(sysdate))
        and AFD_FIN_UI.cash_flow_total(l_co, date '2000-01-01', trunc(sysdate), 'OPERATING') + AFD_FIN_UI.cash_flow_total(l_co, date '2000-01-01', trunc(sysdate), 'INVESTING')
          + AFD_FIN_UI.cash_flow_total(l_co, date '2000-01-01', trunc(sysdate), 'FINANCING') = AFD_FIN_UI.cash_flow_total(l_co, date '2000-01-01', trunc(sysdate)),
        AFD_FIN_UI.cash_flow_total(l_co, date '2000-01-01', trunc(sysdate)) || ' / ' || AFD_FIN_UI.cash_balance(l_co, trunc(sysdate)));
    chk('payment requests wait for the cashier, nothing paid', num('select count(*) from AFD_FIN_VOUCHERS where company_id = ' || l_co || ' and source_module = ''PURCHASE'' and doc_status <> ''DRAFT''') = 0);
  end loop;
  if l_replayed = 0 then skip('event replay', 'no company with business events and Finance inactive'); end if;

  rollback;
  AFD_CORE.set_test_user(null);
  dbms_output.put_line('SUMMARY: ' || g_pass || ' passed, ' || g_fail || ' failed, ' || g_skip || ' skipped (all test data rolled back)');
exception when others then
  dbms_output.put_line('ABORT ' || sqlerrm || ' ' || dbms_utility.format_error_backtrace);
  rollback;
  AFD_CORE.set_test_user(null);
  dbms_output.put_line('SUMMARY: ' || g_pass || ' passed, ' || (g_fail + 1) || ' failed, ' || g_skip || ' skipped (aborted; all test data rolled back)');
end;
/
