#!/usr/bin/env bash
# Sales concurrency tests with real parallel database sessions (local test instance only).
# usage: sal_concurrency.sh <container> <schema> <password-file>
# Creates its own committed fixture company T_SALCONC_<n> in the given schema, so run it only in a disposable
# test schema (for example the local HOSTSIM2 workspace), never in the production schema.
# Scenarios (each pair of sessions starts within a second; the first holds its transaction open before committing):
#   1. Two deliveries of 7 each, 10 in stock, dispatched at the same time: one dispatches, one is refused; stock 3.
#   2. Two sessions dispatch the same delivery: stock is issued once.
#   3. Two sessions invoice the same delivery: one invoice.
#   4. Two sessions post the same invoice: posted once, one Finance event.
#   5. Two sessions convert 6 each of a quotation for 10: one order, no excess conversion.
#   6. A dispatch fails on its second line: nothing of it remains.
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
  co number; br number; wh number; l number; u number; ia number; ib number; d number; ln number; t18 number; term number;
  cu number; ad number; o number; dl number; q number; x number;
  procedure approve_all(p_type varchar2, p_id number) is
  begin
    for t in (select task_id from AFD_APPROVAL_TASKS where module_code = 'SALES' and doc_type = p_type and doc_id = p_id and status = 'PENDING' order by level_no) loop
      AFD_SAL_DOC.approval_decide(t.task_id, 'APPROVE', 'Concurrency fixture');
    end loop;
  end;
  function new_order(p_ref varchar2, p_item number, p_qty number, p_item2 number default null, p_qty2 number default null) return number is
    l_o number; l_x number;
  begin
    insert into AFD_SAL_ORDERS (company_id, branch_id, order_type, customer_id, bill_to_id, ship_to_id, currency_code, payment_term_id, warehouse_id, customer_po_no)
    values (co, br, 'DIRECT', cu, ad, ad, 'INR', term, wh, p_ref) returning order_id into l_o;
    insert into AFD_SAL_ORDER_LINES (company_id, order_id, line_no, item_id, unit_id, quantity, unit_price, price_source)
    values (co, l_o, 1, p_item, u, p_qty, 100, 'MANUAL');
    if p_item2 is not null then
      insert into AFD_SAL_ORDER_LINES (company_id, order_id, line_no, item_id, unit_id, quantity, unit_price, price_source)
      values (co, l_o, 2, p_item2, u, p_qty2, 100, 'MANUAL');
    end if;
    AFD_SAL_DOC.order_submit(l_o);
    approve_all('SALES_ORDER', l_o);
    if AFD_SAL_DOC.status_of('SALES_ORDER', l_o) = 'APPROVED' then AFD_SAL_DOC.order_confirm(l_o); end if;
    return l_o;
  end;
  function delivery(p_order number) return number is l_d number;
  begin l_d := AFD_SAL_FUL.create_delivery(p_order, wh); AFD_SAL_FUL.delivery_authorize(l_d); return l_d; end;
begin
  AFD_CORE.set_test_user('AFERP_DEV_OWNER');
  insert into AFD_SAAS_COMPANIES (company_code, legal_name, country_code, base_currency, fy_start_month)
  values ('T_SALCONC_$TAG', 'Sales concurrency test', 'IN', 'INR', 4) returning company_id into co;
  insert into AFD_SAAS_BRANCHES (company_id, branch_code, branch_name, branch_type, country_code, is_head_office)
  values (co, 'C$TAG', 'HQ', 'OFFICE', 'IN', 'Y') returning branch_id into br;
  insert into AFD_CFG_FINANCIAL_YEARS (company_id, fy_code, fy_name, start_date, end_date, status)
  values (co, 'C$TAG', 'FY', add_months(trunc(sysdate, 'MM'), -6), add_months(trunc(sysdate, 'MM'), 6) - 1, 'OPEN');
  insert into AFD_CFG_TAX_CODES (company_id, country_code, tax_code, tax_name, tax_type, tax_rate, effective_from)
  values (co, 'IN', 'C$TAG', 'GST 18', 'GST', 18, add_months(trunc(sysdate), -12)) returning tax_id into t18;
  insert into AFD_PAYMENT_TERMS (company_id, term_code, term_name, net_days) values (co, 'C$TAG', 'Net 30', 30) returning term_id into term;
  insert into AFD_WAREHOUSES (company_id, branch_id, warehouse_code, warehouse_name, country_code) values (co, br, 'C$TAG', 'WH', 'IN') returning warehouse_id into wh;
  insert into AFD_STORAGE_LOCATIONS (company_id, warehouse_id, location_code, location_name, location_kind, location_role)
  values (co, wh, 'C$TAG-B1', 'Bin', 'BIN', 'STORAGE') returning location_id into l;
  AFD_INV.ensure_settings(co);
  update AFD_INV_SETTINGS set appr_opening = 'N', appr_issue = 'N', appr_reversal = 'N' where company_id = co;
  AFD_INV.prepare_warehouse(wh);
  select unit_id into u from AFD_CFG_UNITS where unit_code = 'EA';
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id, default_tax_id, tariff_code)
  values (co, 'CA$TAG', 'Item A', 'STOCK', u, t18, '8413') returning item_id into ia;
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id, default_tax_id, tariff_code)
  values (co, 'CB$TAG', 'Item B', 'STOCK', u, t18, '8413') returning item_id into ib;
  insert into AFD_SEC_USER_ACCESS (user_name, company_id, module_code, capability) values ('TC_SAL', co, 'SALES', 'ADMIN');
  insert into AFD_SEC_USER_ACCESS (user_name, company_id, module_code, capability) values ('TC_SAL', co, 'INVENTORY', 'ADMIN');
  insert into AFD_SEC_USER_ACCESS (user_name, company_id, module_code, capability) values ('TC_SAL', co, 'INVENTORY', 'RECEIVER');
  AFD_SAL.ensure_settings(co);
  update AFD_SAL_SETTINGS set company_state_code = '27', self_approval = 'Y', quote_approval = 'NEVER', order_approval = 'NEVER',
         credit_check = 'OFF', reserve_on_confirm = 'N', require_picking = 'N', invoice_approval = 'N', allow_backorder = 'Y'
   where company_id = co;
  AFD_CORE.set_test_user('TC_SAL');
  d := AFD_INV_DOC.create_doc(co, 'OPENING_STOCK', wh);
  ln := AFD_INV_DOC.add_line(d, ia, 10, u, p_to_location_id => l, p_unit_cost => 50);
  ln := AFD_INV_DOC.add_line(d, ib, 10, u, p_to_location_id => l, p_unit_cost => 50);
  AFD_INV_DOC.submit(d); AFD_INV_DOC.post(d);
  insert into AFD_SAL_CUSTOMERS (company_id, legal_name, customer_type, country_code, state_code, gst_reg_type, currency_code, payment_term_id, credit_limit, credit_days, risk_class)
  values (co, 'Concurrency customer', 'DOMESTIC', 'IN', '27', 'UNREGISTERED', 'INR', term, 0, 30, 'LOW') returning customer_id into cu;
  insert into AFD_SAL_CUST_ADDRESSES (company_id, customer_id, address_type, address_name, address_line1, city_name, state_code, country_code, is_default)
  values (co, cu, 'BOTH', 'Main', 'Street 1', 'City', '27', 'IN', 'Y') returning address_id into ad;
  AFD_SAL.customer_submit(cu); approve_all('CUSTOMER', cu);
  -- scenario 1: two deliveries of 7 of item A (10 in stock), no reservations
  x := delivery(new_order('RACE-1', ia, 7)); x := delivery(new_order('RACE-2', ia, 7));
  -- scenario 2: one delivery dispatched by two sessions
  x := delivery(new_order('SAME', ib, 1));
  -- scenario 3: one dispatched delivery invoiced by two sessions
  dl := delivery(new_order('INVD', ib, 1)); AFD_SAL_FUL.delivery_dispatch(dl);
  -- scenario 4: one draft invoice posted by two sessions
  dl := delivery(new_order('INVP', ib, 1)); AFD_SAL_FUL.delivery_dispatch(dl); x := AFD_SAL_BILL.invoice_from_delivery(dl);
  -- scenario 5: an accepted quotation for 10
  insert into AFD_SAL_QUOTES (company_id, branch_id, quote_date, customer_id, bill_to_id, ship_to_id, currency_code, payment_term_id, customer_reference)
  values (co, br, trunc(sysdate), cu, ad, ad, 'INR', term, 'QUOTE') returning quote_id into q;
  insert into AFD_SAL_QUOTE_LINES (company_id, quote_id, line_no, item_id, unit_id, quantity, unit_price, price_source)
  values (co, q, 1, ib, u, 10, 100, 'MANUAL');
  AFD_SAL_DOC.quote_submit(q); approve_all('SALES_QUOTATION', q); AFD_SAL_DOC.quote_accept(q, 'PO-Q');
  -- scenario 6: two lines, the second more than is in stock
  x := delivery(new_order('FAIL', ib, 1, ia, 9999));
  AFD_CORE.set_test_user(null);
  commit;
  dbms_output.put_line('SETUP OK company ' || co);
end;
/
exit
SQL
grep -q "SETUP OK" "$OUT/setup.log" || { echo "FAIL setup"; cat "$OUT/setup.log"; exit 1; }
CO=$(grep -o "SETUP OK company [0-9]*" "$OUT/setup.log" | awk '{print $4}')

# act <name> <seconds to hold the transaction open> <PL/SQL using variables o (order), dl (delivery), inv, q>
act() {
  sqlrun "$1" <<SQL
set serveroutput on feedback off define off
declare o number; dl number; inv number; q number; x number;
  function ord(p_ref varchar2) return number is r number;
  begin select order_id into r from AFD_SAL_ORDERS where company_id = $CO and customer_po_no = p_ref; return r; end;
  function dlv(p_ref varchar2) return number is r number; l_o number := ord(p_ref);
  begin select max(delivery_id) into r from AFD_SAL_DELIVERIES where order_id = l_o and doc_status <> 'CANCELLED'; return r; end;
begin
  AFD_CORE.set_test_user('TC_SAL');
  $3
  dbms_session.sleep($2);
  commit;
  AFD_CORE.set_test_user(null);
  dbms_output.put_line('DONE $1');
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
refused_count() { cat "$OUT/$1.log" "$OUT/$2.log" | grep -c "^REFUSED"; }
logs() { cat "$OUT/$1.log" "$OUT/$2.log" | tr '\n' ' '; }
onhand() { q "select nvl(sum(b.qty_on_hand), 0) from AFD_INV_BALANCES b join AFD_ITEMS i on i.item_id = b.item_id where i.item_code = '$1$TAG';"; }

# 1. competing dispatches
pair race1 race2 "AFD_SAL_FUL.delivery_dispatch(dlv('RACE-1'));" "AFD_SAL_FUL.delivery_dispatch(dlv('RACE-2'));"
a=$(onhand CA)
[ "$(done_count race1 race2)" = 1 ] && [ "$(refused_count race1 race2)" = 1 ] && check "competing dispatches of 7 + 7 from 10: one dispatched, one refused" ok || check "competing dispatches of 7 + 7 from 10: one dispatched, one refused" no "$(logs race1 race2)"
[ "$a" = 3 ] && check "stock after the race is 10 - 7 = 3, never negative" ok || check "stock after the race is 10 - 7 = 3, never negative" no "$a"

# 2. the same delivery dispatched twice
b0=$(onhand CB)
pair same1 same2 "AFD_SAL_FUL.delivery_dispatch(dlv('SAME'));" "AFD_SAL_FUL.delivery_dispatch(dlv('SAME'));"
b1=$(onhand CB)
n=$(q "select count(*) from AFD_SAL_INV_LINKS k join AFD_SAL_DELIVERY_LINES l on l.delivery_line_id = k.sales_line_id where k.sales_doc_type = 'DELIVERY_NOTE' and k.link_kind = 'ISSUE' and l.delivery_id = (select max(delivery_id) from AFD_SAL_DELIVERIES d join AFD_SAL_ORDERS o on o.order_id = d.order_id where o.company_id = $CO and o.customer_po_no = 'SAME');")
[ "$(done_count same1 same2)" = 1 ] && [ $((b0 - b1)) = 1 ] && [ "$n" = 1 ] && check "same delivery dispatched by two sessions: stock issued once, one Inventory document" ok || check "same delivery dispatched by two sessions: stock issued once, one Inventory document" no "done $(done_count same1 same2), issued $((b0 - b1)), links $n: $(logs same1 same2)"

# 3. the same delivery invoiced twice
pair invd1 invd2 "x := AFD_SAL_BILL.invoice_from_delivery(dlv('INVD'));" "x := AFD_SAL_BILL.invoice_from_delivery(dlv('INVD'));"
n=$(q "select count(*) from AFD_SAL_INVOICES where company_id = $CO and order_id = (select order_id from AFD_SAL_ORDERS where company_id = $CO and customer_po_no = 'INVD') and doc_status <> 'CANCELLED';")
[ "$n" = 1 ] && [ "$(done_count invd1 invd2)" = 1 ] && check "same delivery invoiced by two sessions: one invoice" ok || check "same delivery invoiced by two sessions: one invoice" no "invoices $n: $(logs invd1 invd2)"

# 4. the same invoice posted twice
SEL="o := ord('INVP'); select invoice_id into inv from AFD_SAL_INVOICES where company_id = $CO and order_id = o;"
pair invp1 invp2 "$SEL AFD_SAL_BILL.invoice_submit(inv);" "$SEL AFD_SAL_BILL.invoice_submit(inv);"
st=$(q "select doc_status from AFD_SAL_INVOICES where company_id = $CO and order_id = (select order_id from AFD_SAL_ORDERS where company_id = $CO and customer_po_no = 'INVP');")
ev=$(q "select count(*) from AFD_INTEGRATION_EVENTS e join AFD_SAL_INVOICES i on e.idempotency_key = 'SAL:INV:POST:' || i.invoice_id where i.company_id = $CO and i.order_id = (select order_id from AFD_SAL_ORDERS where company_id = $CO and customer_po_no = 'INVP');")
nos=$(q "select count(distinct invoice_no) from AFD_SAL_INVOICES where company_id = $CO and invoice_no is not null;")
[ "$st" = POSTED ] && [ "$ev" = 1 ] && [ "$(done_count invp1 invp2)" = 1 ] && check "same invoice posted by two sessions: posted once, one Finance event" ok || check "same invoice posted by two sessions: posted once, one Finance event" no "$st events $ev: $(logs invp1 invp2)"

# 5. competing quotation conversions
SELQ="select quote_id into q from AFD_SAL_QUOTES where company_id = $CO and customer_reference = 'QUOTE'; select quote_line_id into x from AFD_SAL_QUOTE_LINES where quote_id = q;"
pair qc1 qc2 "$SELQ o := AFD_SAL_DOC.quote_to_order(q, x || ':6');" "$SELQ o := AFD_SAL_DOC.quote_to_order(q, x || ':6');"
oq=$(q "select ordered_qty from AFD_SAL_QUOTE_LINES l join AFD_SAL_QUOTES h on h.quote_id = l.quote_id where h.company_id = $CO and h.customer_reference = 'QUOTE';")
no=$(q "select count(*) from AFD_SAL_ORDERS where company_id = $CO and quote_id = (select quote_id from AFD_SAL_QUOTES where company_id = $CO and customer_reference = 'QUOTE');")
[ "$oq" = 6 ] && [ "$no" = 1 ] && check "competing conversions of 6 + 6 from a quotation for 10: one order, ordered 6" ok || check "competing conversions of 6 + 6 from a quotation for 10: one order, ordered 6" no "ordered $oq, orders $no: $(logs qc1 qc2)"

# 6. failure part way through a dispatch
before=$(q "select count(*) from AFD_INV_LEDGER where company_id = $CO;")
b0=$(onhand CB)
act fail1 0 "AFD_SAL_FUL.delivery_dispatch(dlv('FAIL'));"
after=$(q "select count(*) from AFD_INV_LEDGER where company_id = $CO;")
st=$(q "select doc_status from AFD_SAL_DELIVERIES where delivery_id = (select max(delivery_id) from AFD_SAL_DELIVERIES d join AFD_SAL_ORDERS o on o.order_id = d.order_id where o.company_id = $CO and o.customer_po_no = 'FAIL');")
grep -q "^REFUSED" "$OUT/fail1.log" && [ "$before" = "$after" ] && [ "$st" = AUTHORIZED ] && [ "$(onhand CB)" = "$b0" ] && check "a dispatch failing on its second line leaves no ledger rows and the delivery authorized" ok || check "a dispatch failing on its second line leaves no ledger rows and the delivery authorized" no "$before/$after/$st $(cat $OUT/fail1.log | tr '\n' ' ')"

# reconciliation
rec=$(docker exec -i "$C" bash -c "sqlplus -s -l '$SCHEMA/\"$PW\"@localhost/FREEPDB1'" <<SQL | tr -d '[:space:]'
set heading off feedback off pagesize 0 serveroutput on
begin AFD_CORE.set_test_user('TC_SAL'); dbms_output.put_line(json_value(AFD_INV.reconcile_json($CO), '\$.reconciled')); AFD_CORE.set_test_user(null); end;
/
exit
SQL
)
[ "$rec" = true ] && check "Inventory ledger, balances and positions reconcile after the concurrent runs" ok || check "Inventory ledger, balances and positions reconcile after the concurrent runs" no "$rec"
neg=$(q "select count(*) from AFD_INV_BALANCES where company_id = $CO and qty_on_hand < 0;")
[ "$neg" = 0 ] && check "no negative balance" ok || check "no negative balance" no "$neg"
dup=$(q "select count(*) from (select idempotency_key from AFD_INTEGRATION_EVENTS where company_id = $CO group by idempotency_key having count(*) > 1);")
[ "$dup" = 0 ] && check "no duplicate Finance event" ok || check "no duplicate Finance event" no "$dup"
echo "SUMMARY: $pass passed, $fail failed (fixture company T_SALCONC_$TAG left in the test schema)"
[ $fail = 0 ]
