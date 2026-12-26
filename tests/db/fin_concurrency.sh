#!/usr/bin/env bash
# Finance concurrency tests with real parallel database sessions (local test instance only).
# usage: fin_concurrency.sh <container> <schema> <password-file>
# Creates its own committed fixture company T_FINCONC_<n> with Finance active and synthetic business events, so run it
# only in a disposable test schema (for example the local HOSTSIM2 workspace), never in the production schema.
# Scenarios (each pair of sessions starts within a second; the first holds its transaction open before committing):
#   1. Two sessions process the same 20 pending events: each event posted exactly once.
#   2. Two sessions post the same payment voucher: one journal, one open item.
#   3. Two sessions allocate the same receipt against the same refund: one allocation.
#   4. Two sessions run the same recurring journal for the same date: one journal.
#   5. Two sessions run depreciation for the same period: one charge per asset.
#   6. An event whose handler fails part way leaves no journal, no open item and the event FAILED.
set -uo pipefail
C=$1; SCHEMA=$2; PW=$(cat "$3")
TAG=$(date +%s)
sqlrun() {  # sqlrun <name> ; SQL on stdin; output to $OUT/<name>.log
  docker exec -i "$C" bash -c "sqlplus -s -l '$SCHEMA/\"$PW\"@localhost/FREEPDB1'" > "$OUT/$1.log" 2>&1
}
OUT=$(mktemp -d)
echo "logs: $OUT"

# ---- fixture (committed)
sqlrun setup <<SQL
set serveroutput on feedback off define off
whenever sqlerror exit failure
declare
  co number; fy number; term number; cu number; su number; bk number; v number; x number; s varchar2(30); acat number; a number; p number;
  a1 number; a2 number; a3 number; a4 number; a5 number;
  function acc(p_code varchar2) return number is r number;
  begin select account_ref_id into r from AFD_ACCOUNT_REFS where company_id = co and account_code = p_code; return r; end;
begin
  AFD_CORE.set_test_user('AFERP_DEV_OWNER');
  insert into AFD_SAAS_COMPANIES (company_code, legal_name, country_code, base_currency, fy_start_month)
  values ('T_FINCONC_$TAG', 'Finance concurrency test', 'IN', 'INR', 4) returning company_id into co;
  insert into AFD_CFG_FINANCIAL_YEARS (company_id, fy_code, fy_name, start_date, end_date, status)
  values (co, 'C$TAG', 'FY', add_months(trunc(sysdate, 'MM'), -6), add_months(trunc(sysdate, 'MM'), 6) - 1, 'OPEN') returning fy_id into fy;
  insert into AFD_PAYMENT_TERMS (company_id, term_code, term_name, net_days) values (co, 'C$TAG', 'Net 30', 30) returning term_id into term;
  insert into AFD_SAL_CUSTOMERS (company_id, legal_name, customer_type, country_code, state_code, gst_reg_type, currency_code, payment_term_id, credit_limit, credit_days, risk_class)
  values (co, 'Concurrency customer', 'DOMESTIC', 'IN', '27', 'UNREGISTERED', 'INR', term, 0, 30, 'LOW') returning customer_id into cu;
  insert into AFD_PUR_SUPPLIERS (company_id, legal_name, supplier_type, country_code, tax_registration_no, currency_code, payment_term_id)
  values (co, 'Concurrency supplier', 'GOODS', 'IN', 'C$TAG', 'INR', term) returning supplier_id into su;
  for cap in (select column_value c from table(sys.odcivarchar2list('ADMIN','FIN_CONTROLLER','ACCOUNTANT','CASHIER','AR_CLERK','APPROVER'))) loop
    insert into AFD_SEC_USER_ACCESS (user_name, company_id, module_code, capability) values ('TC_FIN', co, 'FINANCE', cap.c);
  end loop;
  AFD_CORE.set_test_user('TC_FIN');
  x := AFD_FIN.apply_coa_template(co);
  AFD_FIN.save_settings(co, add_months(trunc(sysdate, 'MM'), -1), 'NEVER', 0, 'NEVER', 0, 'Y', 1, 'OFF', 5);
  AFD_FIN.activate(co);
  -- 20 synthetic commission events (posted by the engine: Dr commission expense / Cr commission payable)
  for i in 1 .. 20 loop
    AFD_CORE.emit(co, 'FINANCE', 'COMMISSION_LIABILITY', 'SALES_COMMISSION', i, 'C' || i, 'FINCONC:$TAG:' || i,
                  json_object('rep_id' value i, 'rep_code' value 'R' || i, 'month' value to_char(trunc(sysdate), 'YYYY-MM'),
                              'approved_amount_base' value 100 * i, 'entries' value 1, 'currency' value 'INR'), 'SALES');
  end loop;
  -- one event whose handler fails (the rep's month is not a valid month)
  AFD_CORE.emit(co, 'FINANCE', 'COMMISSION_LIABILITY', 'SALES_COMMISSION', 99, 'BAD', 'FINCONC:$TAG:BAD',
                json_object('rep_id' value 99, 'rep_code' value 'BAD', 'month' value '2026-13', 'approved_amount_base' value 5,
                            'entries' value 1, 'currency' value 'INR'), 'SALES');
  bk := AFD_FIN_APAR.bank_account_create(co, 'B$TAG', 'Bank', 'BANK', 'INR', acc('1150'));
  -- scenario 2: a draft payment voucher (advance to the supplier)
  v := AFD_FIN_APAR.voucher_create(co, 'PAYMENT', 'ADVANCE', trunc(sysdate), bk, 'SUPPLIER', su, 'INR', 1, 700, p_reference => 'PAYTWICE');
  -- scenario 3: a receipt on account and a refund of the same amount, posted, not allocated
  v := AFD_FIN_APAR.voucher_create(co, 'RECEIPT', 'ON_ACCOUNT', trunc(sysdate), bk, 'CUSTOMER', cu, 'INR', 1, 400, p_reference => 'ALLOC-R');
  s := AFD_FIN_APAR.voucher_submit(v);
  v := AFD_FIN_APAR.voucher_create(co, 'PAYMENT', 'REFUND', trunc(sysdate), bk, 'CUSTOMER', cu, 'INR', 1, 400, p_reference => 'ALLOC-P');
  s := AFD_FIN_APAR.voucher_submit(v);
  -- scenario 4: a monthly recurring journal due today
  a1 := acc('6300'); a2 := acc('1600'); a3 := acc('1710'); a4 := acc('1790'); a5 := acc('6500');
  insert into AFD_FIN_RECURRING (company_id, template_name, frequency, next_run_date, currency_code)
  values (co, 'Rent', 'MONTHLY', trunc(sysdate), 'INR') returning recurring_id into x;
  insert into AFD_FIN_RECURRING_LINES (recurring_id, company_id, line_no, account_ref_id, debit, credit) values (x, co, 1, a1, 300, 0);
  insert into AFD_FIN_RECURRING_LINES (recurring_id, company_id, line_no, account_ref_id, debit, credit) values (x, co, 2, a2, 0, 300);
  -- scenario 5: three capitalised assets
  insert into AFD_FIN_ASSET_CATEGORIES (company_id, category_code, category_name, asset_account_id, accum_dep_account_id, dep_expense_account_id,
                                        dep_method, useful_life_months, residual_pct)
  values (co, 'C$TAG', 'Plant', a3, a4, a5, 'SLM', 60, 0) returning asset_category_id into acat;
  for i in 1 .. 3 loop
    a := AFD_FIN_CLOSE.asset_create(co, 'Machine ' || i, acat, trunc(sysdate, 'MM'), 6000 * i, 0, 60);
    AFD_FIN_CLOSE.asset_capitalise(a, trunc(sysdate, 'MM'), acc('2600'));
  end loop;
  AFD_CORE.set_test_user(null);
  commit;
  dbms_output.put_line('SETUP OK company ' || co);
end;
/
exit
SQL
grep -q "SETUP OK" "$OUT/setup.log" || { echo "FAIL setup"; cat "$OUT/setup.log"; exit 1; }
CO=$(grep -o "SETUP OK company [0-9]*" "$OUT/setup.log" | awk '{print $4}')

# act <name> <seconds to hold the transaction open> <PL/SQL>
act() {
  sqlrun "$1" <<SQL
set serveroutput on feedback off define off
declare v number; x number; y number; s varchar2(30);
  function vch(p_ref varchar2) return number is r number;
  begin select voucher_id into r from AFD_FIN_VOUCHERS where company_id = $CO and reference_no = p_ref; return r; end;
  function item(p_ref varchar2) return number is r number; l_v number := vch(p_ref);
  begin select open_item_id into r from AFD_FIN_OPEN_ITEMS where doc_id = l_v and doc_type like 'FIN_%'; return r; end;
begin
  AFD_CORE.set_test_user('TC_FIN');
  $3
  dbms_session.sleep($2);
  commit;
  AFD_CORE.set_test_user(null);
  dbms_output.put_line('DONE $1 ' || x);
exception when others then
  rollback; AFD_CORE.set_test_user(null);
  dbms_output.put_line('REFUSED $1: ' || regexp_substr(sqlerrm, '^[^' || chr(10) || ']*'));
end;
/
exit
SQL
}
q() { docker exec -i "$C" bash -c "sqlplus -s -l '$SCHEMA/\"$PW\"@localhost/FREEPDB1'" <<SQL | tr -d '[:space:]'
set heading off feedback off pagesize 0
$1
exit
SQL
}
pass=0; fail=0
check() { if [ "$2" = "ok" ]; then pass=$((pass+1)); echo "PASS $1"; else fail=$((fail+1)); echo "FAIL $1 [$3]"; fi; }
pair() {  # pair <a> <b> <PL/SQL a> <PL/SQL b>: a holds 4 seconds, b starts 1 second later
  act "$1" 4 "$3" & p1=$!; sleep 1; act "$2" 0 "$4" & p2=$!; wait $p1 $p2
}
done_count() { cat "$OUT/$1.log" "$OUT/$2.log" | grep -c "^DONE"; }
logs() { cat "$OUT/$1.log" "$OUT/$2.log" | tr '\n' ' '; }

# 1. the same pending events processed by two sessions
pair ev1 ev2 "x := AFD_FIN_ENG.process_pending($CO);" "x := AFD_FIN_ENG.process_pending($CO);"
posted=$(q "select count(*) from AFD_FIN_EVENT_LOG where company_id = $CO and fin_status = 'POSTED';")
jn=$(q "select count(*) from AFD_FIN_JOURNALS where company_id = $CO and event_id is not null and doc_status = 'POSTED';")
dup=$(q "select count(*) from (select event_id from AFD_FIN_JOURNALS where company_id = $CO and event_id is not null and doc_status <> 'CANCELLED' group by event_id having count(*) > 1);")
amt=$(q "select nvl(sum(l.debit_base), 0) from AFD_FIN_JOURNAL_LINES l join AFD_FIN_JOURNALS j on j.journal_id = l.journal_id where j.company_id = $CO and l.role_code = 'COMMISSION_EXPENSE' and j.doc_status = 'POSTED';")
[ "$posted" = 20 ] && [ "$jn" = 20 ] && [ "$dup" = 0 ] && check "20 events processed by two sessions: 20 journals, none twice" ok || check "20 events processed by two sessions: 20 journals, none twice" no "posted $posted, journals $jn, duplicates $dup: $(logs ev1 ev2)"
# 100 x (1 + 2 + ... + 20) = 21,000
[ "$amt" = 21000 ] && check "commission expense posted 21000 = 100 x (1 + ... + 20)" ok || check "commission expense posted 21000 = 100 x (1 + ... + 20)" no "$amt"

# 6. the failing event
st=$(q "select fin_status from AFD_FIN_EVENT_LOG l join AFD_INTEGRATION_EVENTS x on x.event_id = l.event_id where x.idempotency_key = 'FINCONC:$TAG:BAD';")
jb=$(q "select count(*) from AFD_FIN_JOURNALS j join AFD_INTEGRATION_EVENTS x on x.event_id = j.event_id where x.idempotency_key = 'FINCONC:$TAG:BAD';")
[ "$st" = FAILED ] && [ "$jb" = 0 ] && check "an event failing in its handler is FAILED and leaves no journal" ok || check "an event failing in its handler is FAILED and leaves no journal" no "$st $jb"

# 2. the same voucher posted twice
pair pay1 pay2 "s := AFD_FIN_APAR.voucher_submit(vch('PAYTWICE'));" "s := AFD_FIN_APAR.voucher_submit(vch('PAYTWICE'));"
jv=$(q "select count(*) from AFD_FIN_JOURNALS where company_id = $CO and source_key = 'VCH:' || (select voucher_id from AFD_FIN_VOUCHERS where company_id = $CO and reference_no = 'PAYTWICE');")
oi=$(q "select count(*) from AFD_FIN_OPEN_ITEMS where company_id = $CO and doc_id = (select voucher_id from AFD_FIN_VOUCHERS where company_id = $CO and reference_no = 'PAYTWICE') and doc_type like 'FIN_%';")
[ "$jv" = 1 ] && [ "$oi" = 1 ] && [ "$(done_count pay1 pay2)" -ge 1 ] && check "the same voucher posted by two sessions: one journal, one open item" ok || check "the same voucher posted by two sessions: one journal, one open item" no "journals $jv, items $oi: $(logs pay1 pay2)"

# 3. the same allocation twice
pair al1 al2 "x := AFD_FIN_APAR.allocate(item('ALLOC-P'), item('ALLOC-R'), 400, trunc(sysdate));" "x := AFD_FIN_APAR.allocate(item('ALLOC-P'), item('ALLOC-R'), 400, trunc(sysdate));"
na=$(q "select count(*) from AFD_FIN_ALLOCATIONS a join AFD_FIN_OPEN_ITEMS i on i.open_item_id = a.neg_item_id where i.company_id = $CO and a.alloc_status = 'ACTIVE';")
op=$(q "select nvl(sum(abs(open_amount)), 0) from AFD_FIN_OPEN_ITEMS where company_id = $CO and party_type = 'CUSTOMER';")
[ "$na" = 1 ] && [ "$op" = 0 ] && [ "$(done_count al1 al2)" = 1 ] && check "the same allocation by two sessions: one allocation, both items settled" ok || check "the same allocation by two sessions: one allocation, both items settled" no "allocations $na, open $op: $(logs al1 al2)"

# 4. the same recurring journal
pair rc1 rc2 "x := AFD_FIN_GL.run_recurring($CO, trunc(sysdate));" "x := AFD_FIN_GL.run_recurring($CO, trunc(sysdate));"
nr=$(q "select count(*) from AFD_FIN_JOURNALS where company_id = $CO and journal_type = 'RECURRING' and doc_status = 'POSTED';")
[ "$nr" = 1 ] && check "the same recurring journal run by two sessions: one journal" ok || check "the same recurring journal run by two sessions: one journal" no "journals $nr: $(logs rc1 rc2)"

# 5. depreciation run twice
P=$(q "select period_id from AFD_CFG_ACCOUNTING_PERIODS where company_id = $CO and trunc(sysdate) between start_date and end_date;")
pair dp1 dp2 "x := AFD_FIN_CLOSE.depreciation_run($CO, $P);" "x := AFD_FIN_CLOSE.depreciation_run($CO, $P);"
nd=$(q "select count(*) from AFD_FIN_DEPRECIATION where company_id = $CO and period_id = $P;")
da=$(q "select nvl(sum(amount), 0) from AFD_FIN_DEPRECIATION where company_id = $CO and period_id = $P;")
# 6000/60 + 12000/60 + 18000/60 = 100 + 200 + 300 = 600
[ "$nd" = 3 ] && [ "$da" = 600 ] && check "depreciation run by two sessions: one charge per asset, total 600" ok || check "depreciation run by two sessions: one charge per asset, total 600" no "rows $nd, amount $da: $(logs dp1 dp2)"

# integrity after the concurrent runs
ub=$(q "select count(*) from AFD_FIN_JOURNALS where company_id = $CO and doc_status in ('POSTED','REVERSED') and total_debit_base <> total_credit_base;")
tb=$(q "select nvl(sum(l.debit_base - l.credit_base), 0) from AFD_FIN_JOURNAL_LINES l join AFD_FIN_JOURNALS j on j.journal_id = l.journal_id where j.company_id = $CO and j.doc_status in ('POSTED','REVERSED');")
[ "$ub" = 0 ] && [ "$tb" = 0 ] && check "every journal balances and the trial balance is zero" ok || check "every journal balances and the trial balance is zero" no "$ub / $tb"
sd=$(q "select abs(AFD_FIN_CLOSE.subledger_diff($CO, 'CUSTOMER')) + abs(AFD_FIN_CLOSE.subledger_diff($CO, 'SUPPLIER')) from dual;")
[ "$sd" = 0 ] && check "receivable and payable subledgers equal their control accounts" ok || check "receivable and payable subledgers equal their control accounts" no "$sd"
echo "SUMMARY: $pass passed, $fail failed (fixture company T_FINCONC_$TAG left in the test schema)"
[ $fail = 0 ]
