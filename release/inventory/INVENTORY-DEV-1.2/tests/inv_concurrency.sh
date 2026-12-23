#!/usr/bin/env bash
# Inventory concurrency tests with real parallel database sessions (local test instance only).
# usage: inv_concurrency.sh <container> <schema> <password-file>
# Creates its own committed fixture company T_INVCONC_<n> in the given schema, so run it only in a disposable
# test schema (for example the local HOSTSIM2 workspace), never in the production schema.
# Scenarios:
#   1. Two sessions issue 7 each from 10 in stock at the same time: exactly one succeeds, stock never negative.
#   2. Two sessions post the same document at the same time: it is posted once.
#   3. Two documents lock the same two items in opposite line order: no deadlock, both post.
#   4. A session fails half way through a multi-line posting: nothing of it remains.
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
declare co number; br number; wh number; l number; u number; ia number; ib number; d number; ln number;
begin
  AFD_CORE.set_test_user('AFERP_DEV_OWNER');
  insert into AFD_SAAS_COMPANIES (company_code, legal_name, country_code, base_currency, fy_start_month)
  values ('T_INVCONC_$TAG', 'Concurrency test', 'AE', 'AED', 1) returning company_id into co;
  insert into AFD_CFG_FINANCIAL_YEARS (company_id, fy_code, fy_name, start_date, end_date, status)
  values (co, 'C$TAG', 'FY', trunc(sysdate, 'YYYY'), add_months(trunc(sysdate, 'YYYY'), 12) - 1, 'OPEN');
  AFD_INV.ensure_settings(co);
  update AFD_INV_SETTINGS set appr_opening = 'N', appr_adjustment = 'N' where company_id = co;
  insert into AFD_WAREHOUSES (company_id, warehouse_code, warehouse_name) values (co, 'C$TAG', 'Concurrency WH') returning warehouse_id into wh;
  insert into AFD_STORAGE_LOCATIONS (company_id, warehouse_id, location_code, location_name) values (co, wh, 'C$TAG-B1', 'Bin') returning location_id into l;
  select unit_id into u from AFD_CFG_UNITS where unit_code = 'EA';
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id) values (co, 'CA$TAG', 'Item A', 'STOCK', u) returning item_id into ia;
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id) values (co, 'CB$TAG', 'Item B', 'STOCK', u) returning item_id into ib;
  insert into AFD_SEC_USER_ACCESS (user_name, company_id, module_code, capability) values ('TC_OP', co, 'INVENTORY', 'RECEIVER');
  insert into AFD_SEC_USER_ACCESS (user_name, company_id, module_code, capability) values ('TC_OP', co, 'INVENTORY', 'ADMIN');
  AFD_CORE.set_test_user('TC_OP');
  d := AFD_INV_DOC.create_doc(co, 'OPENING_STOCK', wh);
  ln := AFD_INV_DOC.add_line(d, ia, 10, u, p_to_location_id => l, p_unit_cost => 5);
  ln := AFD_INV_DOC.add_line(d, ib, 10, u, p_to_location_id => l, p_unit_cost => 5);
  AFD_INV_DOC.submit(d); AFD_INV_DOC.post(d);
  -- documents used by the scenarios (approved, ready to post)
  for k in 1 .. 2 loop
    d := AFD_INV_DOC.create_doc(co, 'MATERIAL_ISSUE', wh, p_purpose => 'CONSUMPTION', p_reference => 'RACE-' || k);
    ln := AFD_INV_DOC.add_line(d, ia, 7, u); AFD_INV_DOC.submit(d);
  end loop;
  d := AFD_INV_DOC.create_doc(co, 'MATERIAL_ISSUE', wh, p_purpose => 'CONSUMPTION', p_reference => 'SAME');
  ln := AFD_INV_DOC.add_line(d, ib, 1, u); AFD_INV_DOC.submit(d);
  d := AFD_INV_DOC.create_doc(co, 'MATERIAL_ISSUE', wh, p_purpose => 'CONSUMPTION', p_reference => 'ORDER-1');
  ln := AFD_INV_DOC.add_line(d, ia, 1, u); ln := AFD_INV_DOC.add_line(d, ib, 1, u); AFD_INV_DOC.submit(d);
  d := AFD_INV_DOC.create_doc(co, 'MATERIAL_ISSUE', wh, p_purpose => 'CONSUMPTION', p_reference => 'ORDER-2');
  ln := AFD_INV_DOC.add_line(d, ib, 1, u); ln := AFD_INV_DOC.add_line(d, ia, 1, u); AFD_INV_DOC.submit(d);
  d := AFD_INV_DOC.create_doc(co, 'MATERIAL_ISSUE', wh, p_purpose => 'CONSUMPTION', p_reference => 'FAIL');
  ln := AFD_INV_DOC.add_line(d, ib, 1, u); ln := AFD_INV_DOC.add_line(d, ib, 9999, u); AFD_INV_DOC.submit(d);
  AFD_CORE.set_test_user(null);
  commit;
  dbms_output.put_line('SETUP OK company ' || co);
end;
/
exit
SQL
grep -q "SETUP OK" "$OUT/setup.log" || { echo "FAIL setup"; cat "$OUT/setup.log"; exit 1; }
CO=$(grep -o "SETUP OK company [0-9]*" "$OUT/setup.log" | awk '{print $4}')

# post <name> <reference> <seconds to hold the transaction open after posting>
post() {
  sqlrun "$1" <<SQL
set serveroutput on feedback off define off
declare d number;
begin
  AFD_CORE.set_test_user('TC_OP');
  select doc_id into d from AFD_INV_DOCS where company_id = $CO and reference_no = '$2';
  AFD_INV_DOC.post(d);
  dbms_session.sleep($3);
  commit;
  AFD_CORE.set_test_user(null);
  dbms_output.put_line('POSTED $2');
exception when others then
  rollback; AFD_CORE.set_test_user(null);
  dbms_output.put_line('REFUSED $2: ' || regexp_substr(sqlerrm, '^[^' || chr(10) || ']*'));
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

# 1. competing issues
post race1 RACE-1 4 & p1=$!; sleep 1; post race2 RACE-2 0 & p2=$!; wait $p1 $p2
ok=$(cat "$OUT/race1.log" "$OUT/race2.log" | grep -c "^POSTED"); ref=$(cat "$OUT/race1.log" "$OUT/race2.log" | grep -c "^REFUSED")
onhand=$(q "select sum(qty_on_hand) from AFD_INV_BALANCES b join AFD_ITEMS i on i.item_id = b.item_id where i.item_code = 'CA$TAG';")
[ "$ok" = 1 ] && [ "$ref" = 1 ] && check "competing issues: one posted, one refused for shortage" ok || check "competing issues: one posted, one refused for shortage" no "$(cat $OUT/race1.log $OUT/race2.log | tr '\n' ' ')"
[ "$onhand" = 3 ] && check "stock after the race is 10 - 7 = 3, never negative" ok || check "stock after the race is 10 - 7 = 3, never negative" no "$onhand"
grep -q "Insufficient\|reserved\|needed" "$OUT/race1.log" "$OUT/race2.log" && check "the second session saw the first session's committed stock" ok || check "the second session saw the first session's committed stock" no

# 2. same document twice
post same1 SAME 3 & p1=$!; sleep 1; post same2 SAME 0 & p2=$!; wait $p1 $p2
ok=$(cat "$OUT/same1.log" "$OUT/same2.log" | grep -c "^POSTED")
n=$(q "select count(*) from AFD_INV_LEDGER where company_id = $CO and doc_id = (select doc_id from AFD_INV_DOCS where company_id = $CO and reference_no = 'SAME');")
[ "$ok" = 1 ] && [ "$n" = 1 ] && check "same document posted by two sessions: posted once, one ledger row" ok || check "same document posted by two sessions: posted once, one ledger row" no "posted $ok, rows $n"

# 3. opposite line order
post ord1 ORDER-1 3 & p1=$!; sleep 1; post ord2 ORDER-2 0 & p2=$!; wait $p1 $p2
ok=$(cat "$OUT/ord1.log" "$OUT/ord2.log" | grep -c "^POSTED")
grep -q "ORA-00060" "$OUT/ord1.log" "$OUT/ord2.log" && dl=yes || dl=no
[ "$ok" = 2 ] && [ "$dl" = no ] && check "opposite line order: both posted, no deadlock (deterministic lock order)" ok || check "opposite line order: both posted, no deadlock (deterministic lock order)" no "$(cat $OUT/ord1.log $OUT/ord2.log | tr '\n' ' ')"

# 4. failure part way through
before=$(q "select count(*) from AFD_INV_LEDGER where company_id = $CO;")
post fail1 FAIL 0
after=$(q "select count(*) from AFD_INV_LEDGER where company_id = $CO;")
st=$(q "select doc_status from AFD_INV_DOCS where company_id = $CO and reference_no = 'FAIL';")
grep -q "^REFUSED" "$OUT/fail1.log" && [ "$before" = "$after" ] && [ "$st" = APPROVED ] && check "failure in the second line leaves no ledger rows and the document unposted" ok || check "failure in the second line leaves no ledger rows and the document unposted" no "$before/$after/$st"

# reconciliation
rec=$(q "select json_value(AFD_INV.reconcile_json($CO), '\$.reconciled') from dual;" 2>/dev/null)
if [ "$rec" != "true" ]; then
  rec=$(docker exec -i "$C" bash -c "sqlplus -s -l '$SCHEMA/\"$PW\"@localhost/FREEPDB1'" <<SQL | tr -d '[:space:]'
set heading off feedback off pagesize 0 serveroutput on
begin AFD_CORE.set_test_user('TC_OP'); dbms_output.put_line(json_value(AFD_INV.reconcile_json($CO), '\$.reconciled')); AFD_CORE.set_test_user(null); end;
/
exit
SQL
)
fi
[ "$rec" = true ] && check "ledger, balances and positions reconcile after the concurrent runs" ok || check "ledger, balances and positions reconcile after the concurrent runs" no "$rec"
neg=$(q "select count(*) from AFD_INV_BALANCES where company_id = $CO and qty_on_hand < 0;")
[ "$neg" = 0 ] && check "no negative balance" ok || check "no negative balance" no "$neg"
echo "SUMMARY: $pass passed, $fail failed (fixture company T_INVCONC_$TAG left in the test schema)"
[ $fail = 0 ]
