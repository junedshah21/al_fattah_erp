-- Sales & Distribution functional test suite (PL/SQL, runs inside the database).
-- Creates its own fixtures (companies T_SALTEST and T_SALOUT, test users TS_*), exercises the Sales, Inventory and
-- shared APIs as different users, and ROLLS BACK everything at the end: no data is kept. Nothing here commits.
-- Output: one line per check (PASS/FAIL) and a summary line.
-- End-to-end workflows (W1..W10):
--   W1  quotation, approval, acceptance, partial conversion, no excess conversion, revision
--   W2  order, reservation, picking, delivery, dispatch exactly once, tax invoice (CGST+SGST), Finance events
--   W3  credit hold, override request, segregation of duties, confirmation
--   W4  inter-state (IGST) partial dispatch, backorder, no overselling, close releases the reservation
--   W5  return, quarantine receipt, inspection, credit note with approval, no excess return or credit
--   W6  blanket contract, release, no release beyond the contract quantity
--   W7  export under LUT in USD (zero-rated, base-currency conversion)
--   W8  delivery reversal before invoicing restores stock
--   W9  posted invoice cancellation reverses quantities, commission and the Finance event
--   W10 commission approval (no self-approval), targets, forecast separated from revenue
-- Plus pricing, GST, customer lifecycle, representative isolation, company isolation, tamper protection, direct
-- package calls, print, AI tools and output escaping.
-- Safe to run on a development schema only; it refuses to run if T_SALTEST already exists.
set serveroutput on size unlimited
declare
  g_pass pls_integer := 0; g_fail pls_integer := 0; g_section varchar2(100);
  co number; co2 number; br number; wh number; loc number; u_ea number; t18 number; t0 number; term number;
  i_pump number; i_valve number; i_svc number; d number; x number; n number; m number; v varchar2(4000); c clob;
  rep1 number; rep2 number; rep_adm number; pl number; pl_incl number; pl_usd number; pline number;
  c_intra number; c_inter number; c_exp number; c_small number; c_tmp number; a_intra number; a_inter number; a_exp number; a_small number;
  q number; q_rev number; o number; o2 number; o3 number; o4 number; o5 number; o6 number; ol number; ol2 number;
  pk number; dl number; dl2 number; dl3 number; dl4 number; inv number; inv2 number; inv3 number; inv4 number;
  ret number; rl number; cn number; k number; kl number; req number; l_before number; l_ev number;
  g_co varchar2(15); g_intra varchar2(15); g_inter varchar2(15); g_small varchar2(15);
  l_free number; l_onhand number; l_cogs number; l_ledger number;

  procedure section(p varchar2) is begin g_section := p; dbms_output.put_line('-- ' || p); end;
  procedure chk(p_name varchar2, p_ok boolean, p_info varchar2 default null) is
  begin
    if p_ok then g_pass := g_pass + 1; dbms_output.put_line('PASS ' || p_name);
    else g_fail := g_fail + 1; dbms_output.put_line('FAIL ' || p_name || case when p_info is not null then ' [' || substr(p_info, 1, 300) || ']' end); end if;
  end;
  procedure as_user(u varchar2) is begin AFD_CORE.set_test_user(u); end;
  procedure grant_cap(u varchar2, p_co number, cap varchar2, p_mod varchar2 default 'SALES') is
  begin insert into AFD_SEC_USER_ACCESS (user_name, company_id, module_code, capability) values (u, p_co, p_mod, cap); end;
  function num(p_sql varchar2) return number is r number; begin execute immediate p_sql into r; return r; end;
  function str(p_sql varchar2) return varchar2 is r varchar2(4000); begin execute immediate p_sql into r; return r; end;
  function ostat(p number) return varchar2 is r varchar2(30); begin select doc_status into r from AFD_SAL_ORDERS where order_id = p; return r; end;
  function qstat(p number) return varchar2 is r varchar2(30); begin select doc_status into r from AFD_SAL_QUOTES where quote_id = p; return r; end;
  function cstat(p number) return varchar2 is r varchar2(30); begin select lifecycle_status into r from AFD_SAL_CUSTOMERS where customer_id = p; return r; end;
  function dstat(p number) return varchar2 is r varchar2(30); begin select doc_status into r from AFD_SAL_DELIVERIES where delivery_id = p; return r; end;
  function istat(p number) return varchar2 is r varchar2(30); begin select doc_status into r from AFD_SAL_INVOICES where invoice_id = p; return r; end;
  function onhand(p_item number, p_status varchar2 default null) return number is r number;
  begin select nvl(sum(qty_on_hand), 0) into r from AFD_INV_BALANCES where item_id = p_item and warehouse_id = wh
           and (p_status is null or stock_status = p_status); return r; end;
  function task(p_doc_type varchar2, p_doc_id number) return number is r number;
  begin select min(task_id) into r from AFD_APPROVAL_TASKS where doc_type = p_doc_type and doc_id = p_doc_id and status = 'PENDING'; return r; end;
  procedure approve(p_doc_type varchar2, p_doc_id number, u varchar2 default 'TS_APP') is
  begin
    as_user(u);
    for t in (select task_id from AFD_APPROVAL_TASKS where doc_type = p_doc_type and doc_id = p_doc_id and status = 'PENDING' order by level_no) loop
      AFD_SAL_DOC.approval_decide(t.task_id, 'APPROVE', 'Test approval');
    end loop;
  end;
  function customer(p_name varchar2, p_type varchar2, p_reg varchar2, p_cty varchar2, p_state varchar2, p_gstin varchar2,
                    p_cur varchar2, p_limit number) return number is
    l_id number;
  begin
    insert into AFD_SAL_CUSTOMERS (company_id, legal_name, customer_type, country_code, state_code, gst_reg_type, gstin, currency_code,
                                   payment_term_id, credit_limit, credit_days, risk_class)
    values (co, p_name, p_type, p_cty, p_state, p_reg, p_gstin, p_cur, term, p_limit, 30, 'LOW') returning customer_id into l_id;
    return l_id;
  end;
  function address(p_customer number, p_cty varchar2, p_state varchar2, p_gstin varchar2) return number is
    l_id number;
  begin
    insert into AFD_SAL_CUST_ADDRESSES (company_id, customer_id, address_type, address_name, address_line1, city_name, state_code,
                                        country_code, gstin, is_default)
    values (co, p_customer, 'BOTH', 'Main', 'Test street 1', 'Test city', p_state, p_cty, p_gstin, 'Y') returning address_id into l_id;
    return l_id;
  end;
  function new_order(p_customer number, p_addr number, p_cur varchar2 default 'INR', p_type varchar2 default 'DIRECT') return number is
    l_id number;
  begin
    insert into AFD_SAL_ORDERS (company_id, branch_id, order_type, customer_id, bill_to_id, ship_to_id, currency_code, payment_term_id, warehouse_id)
    values (co, br, p_type, p_customer, p_addr, p_addr, p_cur, term, wh) returning order_id into l_id;
    return l_id;
  end;
  function add_line(p_order number, p_no number, p_item number, p_qty number, p_price number default null, p_disc number default 0) return number is
    l_id number;
  begin
    insert into AFD_SAL_ORDER_LINES (company_id, order_id, line_no, item_id, unit_id, quantity, unit_price, discount_pct, price_source)
    values (co, p_order, p_no, p_item, u_ea, p_qty, p_price, p_disc, case when p_price is null then 'LIST' else 'MANUAL' end)
    returning order_line_id into l_id;
    return l_id;
  end;
  procedure drop_order(p_order number) is
  begin delete from AFD_SAL_ORDER_LINES where order_id = p_order; delete from AFD_SAL_ORDERS where order_id = p_order; end;
  function res_qty(p_order_line number) return number is r number;
  begin
    select nvl(sum(r.reserved_qty - r.consumed_qty - r.released_qty), 0) into r
      from AFD_SAL_ORDER_RESERVATIONS k join AFD_INV_RESERVATIONS r on r.reservation_id = k.reservation_id
     where k.order_line_id = p_order_line and r.res_status in ('ACTIVE','PARTIAL','ALLOCATED','PICKED');
    return r;
  end;
begin
  select count(*) into n from AFD_SAAS_COMPANIES where company_code in ('T_SALTEST', 'T_SALOUT');
  if n > 0 then raise_application_error(-20000, 'Test companies already exist; refusing to run.'); end if;
  select count(*) into l_before from AFD_INV_LEDGER;
  select count(*) into l_ev from AFD_INTEGRATION_EVENTS;
  savepoint suite_start;

  ---------------------------------------------------------------- fixtures (as owner)
  section('Fixtures');
  as_user('AFERP_DEV_OWNER');
  insert into AFD_SAAS_COMPANIES (company_code, legal_name, country_code, state_name, base_currency, fy_start_month)
  values ('T_SALTEST', 'Sales test company', 'IN', 'Maharashtra', 'INR', 4) returning company_id into co;
  insert into AFD_SAAS_COMPANIES (company_code, legal_name, country_code, base_currency, fy_start_month)
  values ('T_SALOUT', 'Sales isolation company', 'IN', 'INR', 4) returning company_id into co2;
  insert into AFD_SAAS_BRANCHES (company_id, branch_code, branch_name, branch_type, country_code, is_head_office)
  values (co, 'TS-HQ', 'Test HQ', 'OFFICE', 'IN', 'Y') returning branch_id into br;
  insert into AFD_CFG_FINANCIAL_YEARS (company_id, fy_code, fy_name, start_date, end_date, status)
  values (co, 'TS-FY', 'Test year', add_months(trunc(sysdate, 'MM'), -6), add_months(trunc(sysdate, 'MM'), 6) - 1, 'OPEN');
  insert into AFD_CFG_EXCHANGE_RATES (company_id, from_currency, to_currency, effective_date, exchange_rate, rate_type, rate_source)
  values (co, 'USD', 'INR', add_months(trunc(sysdate), -1), 80, 'SPOT', 'Test rate');
  insert into AFD_CFG_TAX_CODES (company_id, country_code, tax_code, tax_name, tax_type, tax_rate, effective_from)
  values (co, 'IN', 'TGST18', 'GST 18', 'GST', 18, add_months(trunc(sysdate), -12)) returning tax_id into t18;
  insert into AFD_CFG_TAX_CODES (company_id, country_code, tax_code, tax_name, tax_type, tax_rate, effective_from)
  values (co, 'IN', 'TGST0', 'GST 0', 'GST', 0, add_months(trunc(sysdate), -12)) returning tax_id into t0;
  insert into AFD_PAYMENT_TERMS (company_id, term_code, term_name, net_days) values (co, 'TNET30', 'Net 30', 30) returning term_id into term;
  insert into AFD_WAREHOUSES (company_id, branch_id, warehouse_code, warehouse_name, country_code) values (co, br, 'TS-WH', 'Test WH', 'IN') returning warehouse_id into wh;
  insert into AFD_STORAGE_LOCATIONS (company_id, warehouse_id, location_code, location_name, location_kind, location_role)
  values (co, wh, 'TS-A1', 'Bin A1', 'BIN', 'STORAGE') returning location_id into loc;
  AFD_INV.ensure_settings(co);
  update AFD_INV_SETTINGS set appr_opening = 'N', appr_issue = 'N', appr_reversal = 'N', appr_adjustment = 'N' where company_id = co;
  AFD_INV.prepare_warehouse(wh);
  select unit_id into u_ea from AFD_CFG_UNITS where unit_code = 'EA';
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id, default_tax_id, tariff_code)
  values (co, 'TS-PUMP', 'Test pump', 'STOCK', u_ea, t18, '8413') returning item_id into i_pump;
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id, default_tax_id, tariff_code, lot_controlled)
  values (co, 'TS-VALVE', 'Test valve', 'STOCK', u_ea, t18, '8481', 'Y') returning item_id into i_valve;
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id, default_tax_id, tariff_code)
  values (co, 'TS-SVC', 'Test service', 'SERVICE', u_ea, t18, '998719') returning item_id into i_svc;
  d := AFD_INV_DOC.create_doc(co, 'OPENING_STOCK', wh, p_reference => 'TS-OPEN');
  x := AFD_INV_DOC.add_line(d, i_pump, 50, u_ea, p_to_location_id => loc, p_unit_cost => 1000);
  x := AFD_INV_DOC.add_line(d, i_valve, 100, u_ea, p_to_location_id => loc, p_batch_no => 'TB1', p_unit_cost => 200);
  AFD_INV_DOC.submit(d); AFD_INV_DOC.post(d);
  chk('fixture stock posted through Inventory', onhand(i_pump) = 50 and onhand(i_valve) = 100);

  grant_cap('TS_ADMIN', co, 'ADMIN');
  grant_cap('TS_PRICE', co, 'PRICING_MANAGER');
  grant_cap('TS_CUST', co, 'CUSTOMER_MANAGER');
  grant_cap('TS_REP1', co, 'SALES_REP'); grant_cap('TS_REP1', co, 'REQUESTER', 'INVENTORY');
  grant_cap('TS_REP2', co, 'SALES_REP'); grant_cap('TS_REP2', co, 'REQUESTER', 'INVENTORY');
  grant_cap('TS_REP0', co, 'SALES_REP');
  grant_cap('TS_APP', co, 'APPROVER');
  grant_cap('TS_CREDIT', co, 'CREDIT_CONTROLLER');
  grant_cap('TS_DISP', co, 'DISPATCHER'); grant_cap('TS_DISP', co, 'RECEIVER', 'INVENTORY');
  grant_cap('TS_QC', co, 'DISPATCHER'); grant_cap('TS_QC', co, 'INSPECTOR', 'INVENTORY');
  grant_cap('TS_BILL', co, 'BILLING_CLERK');
  grant_cap('TS_VIEW', co, 'VIEWER');
  grant_cap('TS_OUT', co2, 'ADMIN');

  AFD_SAL.ensure_settings(co);
  AFD_SAL.ensure_settings(co2);
  g_co := '27ZZZCT0001T1Z'; g_co := g_co || AFD_SAL.gstin_check_char(g_co);
  g_intra := '27ZZZPT1111A1Z'; g_intra := g_intra || AFD_SAL.gstin_check_char(g_intra);
  g_inter := '29ZZZPT2222B1Z'; g_inter := g_inter || AFD_SAL.gstin_check_char(g_inter);
  g_small := '27ZZZPT3333C1Z'; g_small := g_small || AFD_SAL.gstin_check_char(g_small);
  update AFD_SAL_SETTINGS
     set company_gstin = g_co, company_state_code = '27', company_pan = 'ZZZCT0001T', lut_reference = 'TEST-LUT',
         self_approval = 'N', quote_approval = 'ABOVE', quote_approval_amount = 100000, order_approval = 'ABOVE',
         order_approval_amount = 200000, credit_check = 'BLOCK', reserve_on_confirm = 'Y', allow_backorder = 'Y',
         require_picking = 'N', invoice_approval = 'N', return_approval = 'N', note_approval = 'Y', restrict_rep_access = 'Y',
         invoice_round_off = 'UNIT', einvoice_enabled = 'Y', eway_threshold = 50000, default_warehouse_id = wh,
         default_payment_term_id = term, max_rep_discount_pct = 10
   where company_id = co;

  ---------------------------------------------------------------- masters and pricing
  section('Masters, pricing and validation');
  chk('GSTIN with a correct check character is valid', AFD_SAL.gstin_error(g_intra) is null, AFD_SAL.gstin_error(g_intra));
  chk('GSTIN with a wrong check character is rejected',
      AFD_SAL.gstin_error(substr(g_intra, 1, 14) || case when substr(g_intra, 15) = 'A' then 'B' else 'A' end) is not null);
  chk('malformed PAN is rejected', AFD_SAL.pan_error('12345ABCDE') is not null and AFD_SAL.pan_error('ZZZPT1111A') is null);
  as_user('TS_ADMIN');
  insert into AFD_SAL_REPS (company_id, rep_code, rep_name, rep_type, user_name, max_discount_pct) values (co, 'R1', 'Rep one', 'EMPLOYEE', 'TS_REP1', 5) returning rep_id into rep1;
  insert into AFD_SAL_REPS (company_id, rep_code, rep_name, rep_type, user_name, max_discount_pct) values (co, 'R2', 'Rep two', 'EMPLOYEE', 'TS_REP2', 5) returning rep_id into rep2;
  insert into AFD_SAL_REPS (company_id, rep_code, rep_name, rep_type, user_name, max_discount_pct) values (co, 'RA', 'Admin rep', 'EMPLOYEE', 'TS_ADMIN', 5) returning rep_id into rep_adm;
  insert into AFD_SAL_COMMISSION_RULES (company_id, rule_code, rule_name, beneficiary_type, scope, calc_method, rate, valid_from)
  values (co, 'TC-ALL', 'Two percent', 'EMPLOYEE', 'ALL', 'PERCENT', 2, add_months(trunc(sysdate), -12));
  begin savepoint t; update AFD_SAL_REPS set max_discount_pct = 50 where rep_id = rep_adm; chk('an administrator cannot raise their own discount limit', false);
  exception when others then rollback to t; chk('an administrator cannot raise their own discount limit', sqlcode = -20100, sqlerrm); end;
  as_user('TS_REP1');
  begin savepoint t; update AFD_SAL_REPS set max_discount_pct = 50 where rep_id = rep1; chk('a representative cannot change representative masters', false);
  exception when others then rollback to t; chk('a representative cannot change representative masters', sqlcode = -20100, sqlerrm); end;
  begin savepoint t;
    insert into AFD_SAL_PRICE_LISTS (company_id, list_code, list_name, currency_code, valid_from, status) values (co, 'X', 'X', 'INR', trunc(sysdate), 'ACTIVE');
    chk('a representative cannot create price lists', false);
  exception when others then rollback to t; chk('a representative cannot create price lists', sqlcode = -20100, sqlerrm); end;
  as_user('TS_PRICE');
  insert into AFD_SAL_PRICE_LISTS (company_id, list_code, list_name, list_scope, currency_code, tax_inclusive, priority, valid_from, status)
  values (co, 'TS-STD', 'Standard', 'STANDARD', 'INR', 'N', 100, add_months(trunc(sysdate), -1), 'ACTIVE') returning price_list_id into pl;
  insert into AFD_SAL_PRICE_LINES (company_id, price_list_id, item_id, unit_id, min_qty, unit_price, min_price, max_discount_pct)
  values (co, pl, i_pump, u_ea, 1, 1200, 1000, 10) returning price_line_id into pline;
  insert into AFD_SAL_PRICE_LINES (company_id, price_list_id, item_id, unit_id, min_qty, unit_price, min_price, max_discount_pct)
  values (co, pl, i_pump, u_ea, 10, 1100, 1000, 10);
  insert into AFD_SAL_PRICE_LINES (company_id, price_list_id, item_id, unit_id, unit_price) values (co, pl, i_valve, u_ea, 300);
  insert into AFD_SAL_PRICE_LINES (company_id, price_list_id, item_id, unit_id, unit_price) values (co, pl, i_svc, u_ea, 500);
  insert into AFD_SAL_PRICE_LISTS (company_id, list_code, list_name, list_scope, currency_code, tax_inclusive, priority, valid_from, status)
  values (co, 'TS-USD', 'Export', 'STANDARD', 'USD', 'N', 100, add_months(trunc(sysdate), -1), 'ACTIVE') returning price_list_id into pl_usd;
  insert into AFD_SAL_PRICE_LINES (company_id, price_list_id, item_id, unit_id, unit_price) values (co, pl_usd, i_pump, u_ea, 15);
  insert into AFD_SAL_ITEM_TAX (company_id, item_id, hsn_sac_code, sales_tax_id, min_sell_price, min_price_currency) values (co, i_pump, '8413', t18, 1000, 'INR');
  insert into AFD_SAL_ITEM_TAX (company_id, item_id, hsn_sac_code, sales_tax_id) values (co, i_valve, '8481', t18);
  insert into AFD_SAL_ITEM_TAX (company_id, item_id, hsn_sac_code, sales_tax_id) values (co, i_svc, '998719', t18);
  update AFD_SAL_PRICE_LINES set unit_price = 1250 where price_line_id = pline;
  update AFD_SAL_PRICE_LINES set unit_price = 1200 where price_line_id = pline;
  chk('price changes are recorded in the price history', num('select count(*) from AFD_SAL_PRICE_HISTORY where price_line_id = ' || pline) >= 3);
  begin savepoint t; delete from AFD_SAL_PRICE_HISTORY where price_line_id = pline; chk('price history is append-only', false);
  exception when others then rollback to t; chk('price history is append-only', sqlcode = -20100, sqlerrm); end;

  ---------------------------------------------------------------- customers
  section('Customer lifecycle and representative isolation');
  as_user('TS_REP1');
  c_intra := customer('Intra customer', 'DOMESTIC', 'REGULAR', 'IN', '27', g_intra, 'INR', 500000);
  chk('a new customer starts as a draft assigned to the creating representative',
      cstat(c_intra) = 'DRAFT' and num('select rep_id from AFD_SAL_CUSTOMERS where customer_id = ' || c_intra) = rep1);
  begin savepoint t; AFD_SAL.customer_submit(c_intra); chk('a customer without an address cannot be submitted', false);
  exception when others then rollback to t; chk('a customer without an address cannot be submitted', sqlcode = -20000, sqlerrm); end;
  a_intra := address(c_intra, 'IN', '27', g_intra);
  begin savepoint t; update AFD_SAL_CUSTOMERS set gstin = substr(g_intra, 1, 14) || case when substr(g_intra, 15) = 'A' then 'B' else 'A' end where customer_id = c_intra;
    AFD_SAL.customer_submit(c_intra); chk('an invalid GSTIN blocks submission', false);
  exception when others then rollback to t; chk('an invalid GSTIN blocks submission', sqlcode in (-20000, -20100), sqlerrm); end;
  AFD_SAL.customer_submit(c_intra);
  chk('submission assigns the customer code and waits for approval',
      cstat(c_intra) = 'PENDING_APPROVAL' and str('select customer_code from AFD_SAL_CUSTOMERS where customer_id = ' || c_intra) is not null);
  begin savepoint t; AFD_SAL_DOC.approval_decide(task('CUSTOMER', c_intra), 'APPROVE', 'x'); chk('a representative cannot approve a customer', false);
  exception when others then rollback to t; chk('a representative cannot approve a customer', sqlcode = -20100, sqlerrm); end;
  approve('CUSTOMER', c_intra);
  chk('the approver activates the customer', cstat(c_intra) = 'ACTIVE');
  as_user('TS_REP1');
  c_exp := customer('Export customer', 'EXPORT', 'OVERSEAS', 'US', null, null, 'USD', 100000);
  a_exp := address(c_exp, 'US', null, null);
  AFD_SAL.customer_submit(c_exp); approve('CUSTOMER', c_exp);
  as_user('TS_REP1');
  c_small := customer('Small customer', 'DOMESTIC', 'REGULAR', 'IN', '27', g_small, 'INR', 20000);
  a_small := address(c_small, 'IN', '27', g_small);
  AFD_SAL.customer_submit(c_small); approve('CUSTOMER', c_small);
  as_user('TS_REP2');
  c_inter := customer('Inter customer', 'DOMESTIC', 'REGULAR', 'IN', '29', g_inter, 'INR', 1000000);
  a_inter := address(c_inter, 'IN', '29', g_inter);
  AFD_SAL.customer_submit(c_inter); approve('CUSTOMER', c_inter);
  as_user('TS_REP2');
  chk('a restricted representative does not see another representative''s customer',
      AFD_SAL.customer_visible(c_intra) = 'N' and num('select count(*) from AFD_SAL_CUSTOMERS_V where customer_id = ' || c_intra) = 0
      and AFD_SAL.customer_visible(c_inter) = 'Y');
  begin savepoint t; o := new_order(c_intra, a_intra); chk('a representative cannot order for another representative''s customer', false);
  exception when others then rollback to t; chk('a representative cannot order for another representative''s customer', sqlcode = -20100, sqlerrm); end;
  as_user('TS_REP1');
  begin savepoint t; update AFD_SAL_CUSTOMERS set credit_limit = 9999999 where customer_id = c_intra; chk('credit fields of an active customer are locked', false);
  exception when others then rollback to t; chk('credit fields of an active customer are locked', sqlcode = -20100, sqlerrm); end;
  begin savepoint t; update AFD_SAL_CUSTOMERS set lifecycle_status = 'BLOCKED' where customer_id = c_intra; chk('customer status cannot be set directly', false);
  exception when others then rollback to t; chk('customer status cannot be set directly', sqlcode = -20100, sqlerrm); end;
  as_user('TS_REP1');
  begin savepoint t; c_tmp := customer('Duplicate GSTIN', 'DOMESTIC', 'REGULAR', 'IN', '27', g_intra, 'INR', 1000);
    chk('a second customer with the same GSTIN is refused', false);
  exception when others then rollback to t; chk('a second customer with the same GSTIN is refused', sqlcode = -1 and sqlerrm like '%AFD_SCUS_GSTIN_UK%', sqlerrm); end;
  as_user('TS_CREDIT');
  AFD_SAL.customer_hold(c_small, 'Test hold');
  as_user('TS_REP1');
  o := new_order(c_small, a_small); ol := add_line(o, 1, i_valve, 1);
  begin savepoint t; AFD_SAL_DOC.order_submit(o); chk('orders for a customer on hold cannot be submitted', false);
  exception when others then rollback to t; chk('orders for a customer on hold cannot be submitted', sqlcode in (-20000, -20100), sqlerrm); end;
  as_user('TS_CREDIT');
  AFD_SAL.customer_release(c_small, 'Test release');
  chk('the credit controller holds and releases a customer', cstat(c_small) = 'ACTIVE');
  as_user('TS_REP1'); drop_order(o);

  ---------------------------------------------------------------- pricing and GST
  section('Pricing and GST');
  as_user('TS_REP1');
  chk('price resolution picks the quantity tier',
      AFD_SAL_PRICE.resolve(co, c_intra, i_pump, u_ea, 5, 'INR', trunc(sysdate)).unit_price = 1200
      and AFD_SAL_PRICE.resolve(co, c_intra, i_pump, u_ea, 12, 'INR', trunc(sysdate)).unit_price = 1100);
  chk('supply type: intra-state, inter-state and export under LUT',
      AFD_SAL_PRICE.supply_type(co, c_intra) = 'INTRA' and AFD_SAL_PRICE.supply_type(co, c_exp) = 'EXPORT_LUT');
  as_user('TS_PRICE');
  insert into AFD_SAL_PRICE_LISTS (company_id, list_code, list_name, list_scope, customer_id, currency_code, tax_inclusive, priority, valid_from, status)
  values (co, 'TS-INCL', 'Inclusive', 'CUSTOMER', c_inter, 'INR', 'Y', 10, add_months(trunc(sysdate), -1), 'ACTIVE') returning price_list_id into pl_incl;
  insert into AFD_SAL_PRICE_LINES (company_id, price_list_id, item_id, unit_id, unit_price) values (co, pl_incl, i_valve, u_ea, 354);
  as_user('TS_REP2');
  o := new_order(c_inter, a_inter); ol := add_line(o, 1, i_valve, 10);
  AFD_SAL_DOC.order_recalc(o);
  select count(*) into n from AFD_SAL_ORDERS where order_id = o and supply_type = 'INTER' and price_includes_tax = 'Y'
     and taxable_amount = 3000 and igst_amount = 540 and cgst_amount = 0 and total_amount = 3540;
  chk('tax-inclusive customer price: taxable 3000 + IGST 540 = 3540 (inter-state)', n = 1,
      str('select taxable_amount||''/''||igst_amount||''/''||total_amount||''/''||price_includes_tax||''/''||supply_type from AFD_SAL_ORDERS where order_id = ' || o));
  drop_order(o);
  as_user('TS_REP1');
  o := new_order(c_intra, a_intra); ol := add_line(o, 1, i_pump, 2, 900);
  AFD_SAL_DOC.order_recalc(o);
  chk('a price below the minimum needs approval',
      str('select needs_approval from AFD_SAL_ORDER_LINES where order_line_id = ' || ol) = 'Y'
      and str('select approval_reason from AFD_SAL_ORDERS where order_id = ' || o) is not null);
  update AFD_SAL_ORDER_LINES set unit_price = null, discount_pct = 8 where order_line_id = ol;
  AFD_SAL_DOC.order_recalc(o);
  chk('a discount above the representative''s limit needs approval', str('select needs_approval from AFD_SAL_ORDER_LINES where order_line_id = ' || ol) = 'Y');
  update AFD_SAL_ORDER_LINES set discount_pct = 0 where order_line_id = ol;
  AFD_SAL_DOC.order_recalc(o);
  select count(*) into n from AFD_SAL_ORDERS where order_id = o and supply_type = 'INTRA' and taxable_amount = 2400 and cgst_amount = 216
     and sgst_amount = 216 and igst_amount = 0;
  chk('intra-state GST splits into equal CGST and SGST', n = 1);
  begin savepoint t; update AFD_SAL_ORDER_LINES set line_total = 1 where order_line_id = ol; chk('line amounts cannot be set directly', false);
  exception when others then rollback to t; chk('line amounts cannot be set directly', sqlcode = -20100, sqlerrm); end;
  drop_order(o);

  ---------------------------------------------------------------- W1
  section('W1 quotation to order');
  as_user('TS_REP1');
  insert into AFD_SAL_QUOTES (company_id, branch_id, quote_date, customer_id, bill_to_id, ship_to_id, currency_code, payment_term_id)
  values (co, br, trunc(sysdate), c_intra, a_intra, a_intra, 'INR', term) returning quote_id into q;
  insert into AFD_SAL_QUOTE_LINES (company_id, quote_id, line_no, item_id, unit_id, quantity, price_source) values (co, q, 1, i_pump, u_ea, 100, 'LIST');
  AFD_SAL_DOC.quote_recalc(q);
  AFD_SAL_DOC.quote_submit(q);
  chk('a quotation above the threshold waits for approval', qstat(q) = 'SUBMITTED' and task('SALES_QUOTATION', q) is not null);
  begin savepoint t; AFD_SAL_DOC.approval_decide(task('SALES_QUOTATION', q), 'APPROVE', 'x'); chk('the representative cannot approve their own quotation', false);
  exception when others then rollback to t; chk('the representative cannot approve their own quotation', sqlcode = -20100, sqlerrm); end;
  as_user('TS_REP1');
  begin savepoint t; update AFD_SAL_QUOTE_LINES set quantity = 1 where quote_id = q; chk('a submitted quotation is locked', false);
  exception when others then rollback to t; chk('a submitted quotation is locked', sqlcode = -20100, sqlerrm); end;
  approve('SALES_QUOTATION', q);
  as_user('TS_REP1');
  AFD_SAL_DOC.quote_accept(q, 'PO-T1');
  chk('the approved quotation is accepted', qstat(q) = 'ACCEPTED');
  select quote_line_id into x from AFD_SAL_QUOTE_LINES where quote_id = q;
  o := AFD_SAL_DOC.quote_to_order(q, x || ':10', 'PO-T1');
  chk('partial conversion: 10 of 100 ordered at the quoted price', qstat(q) = 'PARTIALLY_ORDERED'
      and num('select ordered_qty from AFD_SAL_QUOTE_LINES where quote_line_id = ' || x) = 10
      and num('select unit_price from AFD_SAL_ORDER_LINES where order_id = ' || o) = 1100
      and str('select price_source from AFD_SAL_ORDER_LINES where order_id = ' || o) = 'QUOTATION');
  begin savepoint t; o2 := AFD_SAL_DOC.quote_to_order(q, x || ':91'); chk('conversion beyond the quoted quantity is refused', false);
  exception when others then rollback to t; chk('conversion beyond the quoted quantity is refused', sqlcode = -20000, sqlerrm); end;
  begin savepoint t; update AFD_SAL_ORDER_LINES set unit_price = 1 where order_id = o; chk('quoted prices on the order are locked', false);
  exception when others then rollback to t; chk('quoted prices on the order are locked', sqlcode = -20100, sqlerrm); end;
  insert into AFD_SAL_QUOTES (company_id, branch_id, quote_date, customer_id, bill_to_id, ship_to_id, currency_code, payment_term_id)
  values (co, br, trunc(sysdate), c_intra, a_intra, a_intra, 'INR', term) returning quote_id into q_rev;
  insert into AFD_SAL_QUOTE_LINES (company_id, quote_id, line_no, item_id, unit_id, quantity, price_source) values (co, q_rev, 1, i_valve, u_ea, 2, 'LIST');
  AFD_SAL_DOC.quote_submit(q_rev);
  chk('a quotation within the threshold is approved on submission', qstat(q_rev) = 'APPROVED');
  x := AFD_SAL_DOC.quote_revise(q_rev, 'Customer asked for more');
  chk('a revision supersedes the previous quotation', qstat(q_rev) = 'SUPERSEDED' and qstat(x) = 'DRAFT'
      and num('select revision_no from AFD_SAL_QUOTES where quote_id = ' || x) = 1);
  begin savepoint t; m := AFD_SAL_DOC.quote_to_order(q_rev); chk('a superseded quotation cannot be converted', false);
  exception when others then rollback to t; chk('a superseded quotation cannot be converted', sqlcode = -20000, sqlerrm); end;

  ---------------------------------------------------------------- W2
  section('W2 order to invoice');
  as_user('TS_REP0');
  chk('a sales user without a representative record sees no customers when access is restricted',
      AFD_SAL.customer_visible(c_intra) = 'N' and num('select count(*) from AFD_SAL_ORDERS_V where order_id = ' || o) = 0);
  begin savepoint t; AFD_SAL_DOC.order_submit(o); chk('a sales user without a representative record cannot submit the order', false);
  exception when others then rollback to t; chk('a sales user without a representative record cannot submit the order', sqlcode = -20100, sqlerrm); end;
  as_user('TS_REP1');
  AFD_SAL_DOC.order_submit(o);
  if ostat(o) = 'APPROVED' then AFD_SAL_DOC.order_confirm(o); end if;
  select order_line_id into ol from AFD_SAL_ORDER_LINES where order_id = o;
  chk('confirmation reserves the ordered stock in Inventory', ostat(o) = 'CONFIRMED' and res_qty(ol) = 10, ostat(o) || ' ' || res_qty(ol));
  chk('Inventory free quantity falls by the reservation', AFD_INV.free_qty(i_pump, wh) = 40, AFD_INV.free_qty(i_pump, wh));
  as_user('TS_DISP');
  pk := AFD_SAL_FUL.create_pick_list(o, wh);
  select pick_no into v from AFD_SAL_PICK_LISTS where pick_list_id = pk;
  chk('a pick list is numbered from the PICK_LIST series', v like 'PCK-%', v);
  select pick_line_id into x from AFD_SAL_PICK_LINES where pick_list_id = pk;
  begin savepoint t; AFD_SAL_FUL.pick_confirm(x, 11); chk('picking more than ordered is refused', false);
  exception when others then rollback to t; chk('picking more than ordered is refused', sqlcode = -20000, sqlerrm); end;
  AFD_SAL_FUL.pick_confirm(x, 10);
  dl := AFD_SAL_FUL.create_delivery(o, wh, pk);
  begin savepoint t; update AFD_SAL_DELIVERY_LINES set quantity = 11 where delivery_id = dl; chk('delivery quantities can only be reduced', false);
  exception when others then rollback to t; chk('delivery quantities can only be reduced', sqlcode in (-20000, -20100), sqlerrm); end;
  AFD_SAL_FUL.delivery_authorize(dl);
  l_onhand := onhand(i_pump);
  AFD_SAL_FUL.delivery_dispatch(dl);
  chk('dispatch issues the stock once through Inventory', onhand(i_pump) = l_onhand - 10 and dstat(dl) = 'DISPATCHED'
      and ostat(o) = 'DISPATCHED', onhand(i_pump) || ' ' || dstat(dl) || ' ' || ostat(o));
  begin savepoint t; AFD_SAL_FUL.delivery_dispatch(dl); chk('a delivery cannot be dispatched twice', false);
  exception when others then rollback to t; chk('a delivery cannot be dispatched twice', sqlcode in (-20000, -20101) and onhand(i_pump) = l_onhand - 10, sqlerrm); end;
  select cogs_value into l_cogs from AFD_SAL_DELIVERIES where delivery_id = dl;
  select -nvl(sum(g.value_base), 0) into l_ledger from AFD_INV_LEDGER g
   where g.movement_type = 'ISSUE' and g.doc_id in (select inv_doc_id from AFD_SAL_INV_LINKS k join AFD_SAL_DELIVERY_LINES dl2 on dl2.delivery_line_id = k.sales_line_id
                                                    where k.sales_doc_type = 'DELIVERY_NOTE' and k.link_kind = 'ISSUE' and dl2.delivery_id = dl);
  chk('cost of goods sold equals the Inventory ledger value', l_cogs = 10000 and l_ledger = l_cogs, l_cogs || ' / ' || l_ledger);
  begin savepoint t; update AFD_SAL_DELIVERIES set doc_status = 'DRAFT' where delivery_id = dl; chk('delivery status cannot be reset directly', false);
  exception when others then rollback to t; chk('delivery status cannot be reset directly', sqlcode = -20100, sqlerrm); end;
  as_user('TS_BILL');
  inv := AFD_SAL_BILL.invoice_from_delivery(dl);
  begin savepoint t; x := AFD_SAL_BILL.invoice_from_delivery(dl); chk('a delivery cannot be invoiced twice', false);
  exception when others then rollback to t; chk('a delivery cannot be invoiced twice', sqlcode = -20000, sqlerrm); end;
  AFD_SAL_BILL.invoice_submit(inv);
  select count(*) into n from AFD_SAL_INVOICES where invoice_id = inv and doc_status = 'POSTED' and invoice_no is not null and length(invoice_no) <= 16
     and taxable_amount = 11000 and cgst_amount = 990 and sgst_amount = 990 and igst_amount = 0 and total_amount = 12980 and due_date = invoice_date + 30;
  chk('the invoice is posted with a GST number of at most 16 characters, CGST + SGST and the due date', n = 1,
      str('select invoice_no||'' ''||doc_status||'' ''||taxable_amount||''/''||cgst_amount||''/''||total_amount from AFD_SAL_INVOICES where invoice_id = ' || inv));
  chk('order line invoiced quantity follows the invoice', num('select invoiced_qty from AFD_SAL_ORDER_LINES where order_line_id = ' || ol) = 10);
  chk('Finance events written once to the outbox (COGS, invoice)',
      num('select count(*) from AFD_INTEGRATION_EVENTS where idempotency_key = ''SAL:INV:POST:' || inv || '''') = 1
      and num('select count(*) from AFD_INTEGRATION_EVENTS where idempotency_key = ''SAL:DLV:COGS:' || dl || '''') = 1
      and num('select count(*) from AFD_INTEGRATION_EVENTS where source_module = ''SALES'' and source_doc_type = ''SALES_INVOICE'' and source_doc_id = ' || inv || ' and status <> ''PENDING''') = 0);
  begin savepoint t; update AFD_SAL_INVOICES set total_amount = 1 where invoice_id = inv; chk('a posted invoice cannot be changed', false);
  exception when others then rollback to t; chk('a posted invoice cannot be changed', sqlcode = -20100, sqlerrm); end;
  x := AFD_SAL_BILL.einvoice_prepare(inv);
  chk('e-invoice preparation builds a development payload only (no IRN)',
      str('select einv_status from AFD_SAL_INVOICES where invoice_id = ' || inv) = 'PREPARED'
      and str('select irn from AFD_SAL_INVOICES where invoice_id = ' || inv) is null
      and num('select count(*) from AFD_SAL_GST_REQUESTS where request_id = ' || x || ' and dbms_lob.instr(payload, ''DEVELOPMENT PAYLOAD - NOT SUBMITTED'') > 0') = 1);
  begin savepoint t; AFD_SAL_BILL.einvoice_record(inv, 'NOT-AN-IRN', '1', trunc(sysdate)); chk('a malformed IRN is refused', false);
  exception when others then rollback to t; chk('a malformed IRN is refused', sqlcode = -20000, sqlerrm); end;
  as_user('TS_DISP');
  x := AFD_SAL_BILL.ewaybill_prepare(dl);
  chk('an e-way bill payload without vehicle or transporter and distance fails validation and is not marked prepared',
      str('select req_status from AFD_SAL_GST_REQUESTS where request_id = ' || x) = 'VALIDATION_FAILED'
      and str('select eway_status from AFD_SAL_DELIVERIES where delivery_id = ' || dl) <> 'PREPARED');
  begin savepoint t; AFD_SAL_BILL.ewaybill_record(dl, '123456789012', trunc(sysdate)); chk('an e-way bill number cannot be recorded before a valid payload', false);
  exception when others then rollback to t; chk('an e-way bill number cannot be recorded before a valid payload', sqlcode = -20000, sqlerrm); end;
  update AFD_SAL_DELIVERIES set vehicle_no = 'mh 12 ab 1234', distance_km = 150 where delivery_id = dl;
  x := AFD_SAL_BILL.ewaybill_prepare(dl);
  chk('a valid e-way bill payload is prepared as a development payload, with no e-way bill number',
      str('select req_status from AFD_SAL_GST_REQUESTS where request_id = ' || x) = 'PREPARED'
      and str('select eway_status from AFD_SAL_DELIVERIES where delivery_id = ' || dl) = 'PREPARED'
      and str('select eway_bill_no from AFD_SAL_DELIVERIES where delivery_id = ' || dl) is null
      and str('select vehicle_no from AFD_SAL_DELIVERIES where delivery_id = ' || dl) = 'MH12AB1234');
  begin savepoint t; AFD_SAL_BILL.ewaybill_record(dl, 'EWB-1', trunc(sysdate)); chk('a malformed e-way bill number is refused', false);
  exception when others then rollback to t; chk('a malformed e-way bill number is refused', sqlcode = -20000, sqlerrm); end;
  begin savepoint t; AFD_SAL_BILL.ewaybill_record(dl, '123456789012', trunc(sysdate) + 1); chk('a future e-way bill date is refused', false);
  exception when others then rollback to t; chk('a future e-way bill date is refused', sqlcode = -20000, sqlerrm); end;
  begin savepoint t; update AFD_SAL_DELIVERIES set eway_bill_no = '123456789012' where delivery_id = dl; chk('the e-way bill number cannot be written directly', false);
  exception when others then rollback to t; chk('the e-way bill number cannot be written directly', sqlcode = -20100, sqlerrm); end;
  AFD_SAL_BILL.ewaybill_record(dl, '123456789012', trunc(sysdate));
  chk('an e-way bill number obtained outside the system is recorded as manually recorded, and the delivery is then locked',
      str('select eway_status || '':'' || eway_bill_no from AFD_SAL_DELIVERIES where delivery_id = ' || dl) = 'MANUALLY_RECORDED:123456789012'
      and str('select req_status from AFD_SAL_GST_REQUESTS where request_id = ' || x) = 'MANUALLY_RECORDED');
  begin savepoint t; update AFD_SAL_DELIVERIES set vehicle_no = 'MH12AB9999' where delivery_id = dl; chk('a delivery with a recorded e-way bill cannot be edited', false);
  exception when others then rollback to t; chk('a delivery with a recorded e-way bill cannot be edited', sqlcode = -20100, sqlerrm); end;

  ---------------------------------------------------------------- W3
  section('W3 credit hold and override');
  as_user('TS_REP1');
  o3 := new_order(c_small, a_small); x := add_line(o3, 1, i_valve, 80);
  begin savepoint t; AFD_SAL_DOC.order_submit(o3); chk('an order above the credit limit is held', false);
  exception when others then rollback to t; chk('an order above the credit limit is held', sqlcode = -20000 and ostat(o3) = 'DRAFT', sqlerrm); end;
  as_user('TS_REP1');
  AFD_SAL_DOC.order_recalc(o3);
  chk('the live credit status shows the hold', AFD_SAL_DOC.order_credit_status(o3) = 'HOLD');
  req := AFD_SAL.credit_request(c_small, 'OVERRIDE', o3, null, null, 'Test override');
  begin savepoint t; AFD_SAL.credit_decide(req, 'APPROVE', 'self'); chk('the requester cannot decide their own credit request', false);
  exception when others then rollback to t; chk('the requester cannot decide their own credit request', sqlcode = -20100, sqlerrm); end;
  as_user('TS_CREDIT');
  AFD_SAL.credit_decide(req, 'APPROVE', 'Advance confirmed');
  as_user('TS_REP1');
  AFD_SAL_DOC.order_submit(o3);
  approve('SALES_ORDER', o3);
  as_user('TS_REP1');
  if ostat(o3) = 'APPROVED' then AFD_SAL_DOC.order_confirm(o3); end if;
  chk('the approved override lets the order be confirmed', ostat(o3) = 'CONFIRMED'
      and str('select credit_status from AFD_SAL_ORDERS where order_id = ' || o3) = 'OVERRIDDEN', ostat(o3));
  chk('the override request is consumed', str('select req_status from AFD_SAL_CREDIT_REQUESTS where request_id = ' || req) = 'USED');
  chk('exposure counts open orders and invoices (no payments recorded)', AFD_SAL.exposure(c_intra) = 12980, AFD_SAL.exposure(c_intra));
  -- A customer whose currency has no exchange rate: the credit list still lists it, with a note; credit checks still refuse.
  select min(k.currency_code) into v from AFD_CFG_CURRENCIES k
   where k.currency_code <> AFD_CORE.base_currency(co)
     and not exists (select 1 from AFD_CFG_EXCHANGE_RATES r where r.company_id = co and k.currency_code in (r.from_currency, r.to_currency));
  if v is null then
    chk('the credit list shows a customer whose currency has no exchange rate', false, 'no currency without a rate to test with');
  else
    x := customer('No rate customer', 'EXPORT', 'OVERSEAS', 'US', null, null, v, 5000);
    select count(*), max(rate_note) into n, v from AFD_SAL_CREDIT_V where customer_id = x and credit_limit_base is null and available_base is null;
    chk('the credit list shows a customer whose currency has no exchange rate, with a note', n = 1 and v like 'No exchange rate from %', v);
    begin n := AFD_SAL.credit_limit_base(x); chk('the credit limit check still refuses a customer without an exchange rate', false, n);
    exception when others then chk('the credit limit check still refuses a customer without an exchange rate', sqlcode = -20000, sqlerrm); end;
  end if;

  ---------------------------------------------------------------- W4
  section('W4 inter-state partial dispatch, backorder and overselling');
  as_user('TS_REP2');
  o4 := new_order(c_inter, a_inter); ol2 := add_line(o4, 1, i_pump, 45); x := add_line(o4, 2, i_svc, 2);
  AFD_SAL_DOC.order_submit(o4);
  approve('SALES_ORDER', o4);
  as_user('TS_REP2');
  if ostat(o4) = 'APPROVED' then AFD_SAL_DOC.order_confirm(o4); end if;
  l_free := AFD_INV.free_qty(i_pump, wh);
  chk('with backorders allowed only the free stock (40 of 45) is reserved', ostat(o4) = 'CONFIRMED' and res_qty(ol2) = 40 and l_free = 0,
      ostat(o4) || ' res ' || res_qty(ol2) || ' free ' || l_free);
  as_user('TS_DISP');
  dl2 := AFD_SAL_FUL.create_delivery(o4, wh);
  chk('the delivery proposes the open quantity', num('select quantity from AFD_SAL_DELIVERY_LINES where delivery_id = ' || dl2) = 45);
  l_onhand := onhand(i_pump);
  begin savepoint t; AFD_SAL_FUL.delivery_authorize(dl2); AFD_SAL_FUL.delivery_dispatch(dl2);
    chk('dispatching more than the stock on hand is refused (no overselling)', false);
  exception when others then rollback to t; chk('dispatching more than the stock on hand is refused (no overselling)',
                                                sqlcode in (-20000, -20100) and onhand(i_pump) = l_onhand and dstat(dl2) = 'DRAFT', sqlerrm); end;
  as_user('TS_DISP');
  update AFD_SAL_DELIVERY_LINES set quantity = 20 where delivery_id = dl2;
  AFD_SAL_FUL.delivery_authorize(dl2);
  AFD_SAL_FUL.delivery_dispatch(dl2);
  chk('partial dispatch: 20 issued, 25 open, 20 still reserved, the order is partially dispatched', ostat(o4) = 'PARTIALLY_DISPATCHED'
      and onhand(i_pump) = l_onhand - 20 and res_qty(ol2) = 20, ostat(o4) || ' ' || res_qty(ol2));
  as_user('TS_BILL');
  inv2 := AFD_SAL_BILL.invoice_from_delivery(dl2);
  AFD_SAL_BILL.invoice_submit(inv2);
  select count(*) into n from AFD_SAL_INVOICES where invoice_id = inv2 and supply_type = 'INTER' and igst_amount > 0 and cgst_amount = 0;
  chk('inter-state invoice carries IGST only', n = 1);
  x := AFD_SAL_BILL.invoice_from_order(o4);
  chk('the service line is invoiced from the order', num('select count(*) from AFD_SAL_INVOICE_LINES where invoice_id = ' || x || ' and line_kind = ''SERVICE''') = 1);
  AFD_SAL_BILL.invoice_submit(x);
  begin savepoint t; m := AFD_SAL_BILL.invoice_from_order(o4); chk('nothing is invoiced twice', false);
  exception when others then rollback to t; chk('nothing is invoiced twice', sqlcode = -20000, sqlerrm); end;
  as_user('TS_REP2');
  AFD_SAL_DOC.order_close(o4, 'Customer cancelled the balance');
  chk('closing the order releases the remaining reservation', ostat(o4) = 'CLOSED' and res_qty(ol2) = 0 and AFD_INV.free_qty(i_pump, wh) = 20,
      ostat(o4) || ' ' || res_qty(ol2) || ' ' || AFD_INV.free_qty(i_pump, wh));

  ---------------------------------------------------------------- W5
  section('W5 return and credit note');
  as_user('TS_REP1');
  ret := AFD_SAL_RET.return_create(c_intra, inv, dl, wh, 'DEFECTIVE', 'Two faulty');
  select delivery_line_id into x from AFD_SAL_DELIVERY_LINES where delivery_id = dl;
  begin savepoint t; AFD_SAL_RET.return_add_line(ret, x, 11); chk('returning more than delivered is refused', false);
  exception when others then rollback to t; chk('returning more than delivered is refused', sqlcode = -20000, sqlerrm); end;
  AFD_SAL_RET.return_add_line(ret, x, 2);
  AFD_SAL_RET.return_submit(ret);
  as_user('TS_DISP');
  l_onhand := onhand(i_pump, 'QUARANTINE');
  AFD_SAL_RET.return_receive(ret);
  chk('returned goods are received into quarantine at the original cost', onhand(i_pump, 'QUARANTINE') = l_onhand + 2
      and str('select doc_status from AFD_SAL_RETURNS where return_id = ' || ret) = 'RECEIVED',
      onhand(i_pump, 'QUARANTINE') || ' ' || str('select doc_status from AFD_SAL_RETURNS where return_id = ' || ret));
  select return_line_id into rl from AFD_SAL_RETURN_LINES where return_id = ret;
  begin savepoint t; AFD_SAL_RET.return_inspect(rl, 2, 1, 0, 'x'); chk('inspection cannot exceed the received quantity', false);
  exception when others then rollback to t; chk('inspection cannot exceed the received quantity', sqlcode = -20000, sqlerrm); end;
  begin savepoint t; AFD_SAL_RET.return_inspect(rl, 1, 1, 0, 'x'); chk('inspection needs Inventory inspector access', false);
  exception when others then rollback to t; chk('inspection needs Inventory inspector access', sqlcode = -20100, sqlerrm); end;
  as_user('TS_QC');
  l_onhand := onhand(i_pump, 'AVAILABLE');
  AFD_SAL_RET.return_inspect(rl, 1, 1, 0, 'One usable');
  chk('inspection restocks the accepted unit and keeps the damaged one apart', onhand(i_pump, 'AVAILABLE') = l_onhand + 1
      and onhand(i_pump, 'QUARANTINE') = 0, onhand(i_pump, 'AVAILABLE') || ' q ' || onhand(i_pump, 'QUARANTINE'));
  as_user('TS_BILL');
  cn := AFD_SAL_BILL.note_from_return(ret);
  chk('the credit note covers the returned quantity at the invoiced price', num('select taxable_amount from AFD_SAL_NOTES where note_id = ' || cn) = 2200,
      num('select taxable_amount from AFD_SAL_NOTES where note_id = ' || cn));
  begin savepoint t; m := AFD_SAL_BILL.note_from_return(ret); chk('a return is credited only once', false);
  exception when others then rollback to t; chk('a return is credited only once', sqlcode = -20000, sqlerrm); end;
  AFD_SAL_BILL.note_submit(cn);
  begin savepoint t; AFD_SAL_DOC.approval_decide(task('CREDIT_NOTE', cn), 'APPROVE', 'x'); chk('the billing clerk cannot approve the credit note', false);
  exception when others then rollback to t; chk('the billing clerk cannot approve the credit note', sqlcode = -20100, sqlerrm); end;
  approve('CREDIT_NOTE', cn);
  as_user('TS_BILL');
  if str('select doc_status from AFD_SAL_NOTES where note_id = ' || cn) = 'APPROVED' then AFD_SAL_BILL.note_post(cn); end if;
  chk('the approved credit note is posted and reduces exposure', str('select doc_status from AFD_SAL_NOTES where note_id = ' || cn) = 'POSTED'
      and AFD_SAL.exposure(c_intra) = 12980 - 2596, AFD_SAL.exposure(c_intra));
  x := AFD_SAL_BILL.note_create(inv, 'CREDIT', 'PRICE_DIFF', 'Too much');
  select invoice_line_id into m from AFD_SAL_INVOICE_LINES where invoice_id = inv;
  begin savepoint t; AFD_SAL_BILL.note_add_line(x, m, null, 9000); chk('credit beyond the invoiced amount is refused', false);
  exception when others then rollback to t; chk('credit beyond the invoiced amount is refused', sqlcode = -20000, sqlerrm); end;
  AFD_SAL_BILL.note_cancel(x, 'Test');

  ---------------------------------------------------------------- W6
  section('W6 blanket contract');
  as_user('TS_REP1');
  insert into AFD_SAL_CONTRACTS (company_id, branch_id, contract_type, customer_id, currency_code, valid_from, valid_to, payment_term_id)
  values (co, br, 'BLANKET', c_intra, 'INR', trunc(sysdate), add_months(trunc(sysdate), 3), term) returning contract_id into k;
  insert into AFD_SAL_CONTRACT_LINES (company_id, contract_id, line_no, item_id, unit_id, contract_qty, unit_price)
  values (co, k, 1, i_valve, u_ea, 50, 280) returning contract_line_id into kl;
  AFD_SAL_DOC.contract_submit(k);
  approve('SALES_CONTRACT', k);
  as_user('TS_REP1');
  chk('the contract is active after approval', str('select doc_status from AFD_SAL_CONTRACTS where contract_id = ' || k) = 'ACTIVE');
  o5 := AFD_SAL_DOC.contract_release(k, kl || ':30');
  chk('a release order takes the contract price', num('select unit_price from AFD_SAL_ORDER_LINES where order_id = ' || o5) = 280
      and num('select released_qty from AFD_SAL_CONTRACT_LINES where contract_line_id = ' || kl) = 30);
  begin savepoint t; m := AFD_SAL_DOC.contract_release(k, kl || ':21'); chk('releases beyond the contract quantity are refused', false);
  exception when others then rollback to t; chk('releases beyond the contract quantity are refused', sqlcode = -20000, sqlerrm); end;

  ---------------------------------------------------------------- W7
  section('W7 export under LUT');
  as_user('TS_REP1');
  o6 := new_order(c_exp, a_exp, 'USD', 'EXPORT'); x := add_line(o6, 1, i_pump, 2);
  AFD_SAL_DOC.order_submit(o6);
  if ostat(o6) = 'APPROVED' then AFD_SAL_DOC.order_confirm(o6); end if;
  as_user('TS_DISP');
  dl3 := AFD_SAL_FUL.create_delivery(o6, wh); AFD_SAL_FUL.delivery_authorize(dl3); AFD_SAL_FUL.delivery_dispatch(dl3);
  as_user('TS_BILL');
  inv3 := AFD_SAL_BILL.invoice_from_delivery(dl3); AFD_SAL_BILL.invoice_submit(inv3);
  select count(*) into n from AFD_SAL_INVOICES where invoice_id = inv3 and supply_type = 'EXPORT_LUT' and tax_amount = 0 and total_amount = 30
     and total_amount_base = 2400 and doc_status = 'POSTED';
  chk('export under LUT: zero-rated, USD 30 = INR 2400 at the recorded rate', n = 1,
      str('select supply_type||'' ''||tax_amount||'' ''||total_amount||'' ''||total_amount_base from AFD_SAL_INVOICES where invoice_id = ' || inv3));

  ---------------------------------------------------------------- W8
  section('W8 delivery reversal');
  as_user('TS_REP1');
  o2 := new_order(c_intra, a_intra); x := add_line(o2, 1, i_valve, 5);
  AFD_SAL_DOC.order_submit(o2);
  if ostat(o2) = 'APPROVED' then AFD_SAL_DOC.order_confirm(o2); end if;
  as_user('TS_DISP');
  dl4 := AFD_SAL_FUL.create_delivery(o2, wh); AFD_SAL_FUL.delivery_authorize(dl4);
  l_onhand := onhand(i_valve);
  AFD_SAL_FUL.delivery_dispatch(dl4);
  AFD_SAL_FUL.delivery_reverse(dl4, 'Wrong consignment');
  if dstat(dl4) = 'REVERSAL_PENDING' then AFD_SAL_FUL.delivery_reversal_refresh(dl4); end if;
  chk('reversing an uninvoiced delivery restores the stock and the open quantity', dstat(dl4) = 'REVERSED' and onhand(i_valve) = l_onhand
      and num('select dispatched_qty from AFD_SAL_ORDER_LINES where order_id = ' || o2) = 0, dstat(dl4) || ' ' || onhand(i_valve) || '/' || l_onhand);
  chk('the reversal is a Finance event too', num('select count(*) from AFD_INTEGRATION_EVENTS where idempotency_key = ''SAL:DLV:REV:' || dl4 || '''') = 1);
  begin savepoint t; AFD_SAL_FUL.delivery_reverse(dl, 'x'); chk('an invoiced delivery cannot be reversed', false);
  exception when others then rollback to t; chk('an invoiced delivery cannot be reversed', sqlcode = -20000, sqlerrm); end;

  section('Creation from pages');
  as_user('TS_REP1');
  x := AFD_SAL_DOC.order_create(co, c_intra, 'DIRECT', 'PO-PAGE');
  chk('a page-created order takes the customer''s addresses, currency, terms and the default warehouse',
      num('select count(*) from AFD_SAL_ORDERS where order_id = ' || x || ' and doc_status = ''DRAFT'' and bill_to_id = ' || a_intra
          || ' and ship_to_id = ' || a_intra || ' and currency_code = ''INR'' and payment_term_id = ' || term || ' and warehouse_id = ' || wh
          || ' and rep_id = ' || rep1 || ' and order_no is not null') = 1);
  begin savepoint t; m := AFD_SAL_DOC.order_create(co, c_intra, 'RELEASE'); chk('a page cannot create release orders', false);
  exception when others then rollback to t; chk('a page cannot create release orders', sqlcode = -20000, sqlerrm); end;
  begin savepoint t; m := AFD_SAL_DOC.order_create(co, c_inter, 'DIRECT'); chk('a representative cannot create an order for another representative''s customer', false);
  exception when others then rollback to t; chk('a representative cannot create an order for another representative''s customer', sqlcode = -20100, sqlerrm); end;
  m := AFD_SAL_DOC.quote_create(co, c_intra, null, 'RFQ-PAGE');
  chk('a page-created quotation takes the customer''s defaults and the validity period',
      num('select count(*) from AFD_SAL_QUOTES where quote_id = ' || m || ' and doc_status = ''DRAFT'' and bill_to_id = ' || a_intra
          || ' and valid_to > quote_date and customer_reference = ''RFQ-PAGE''') = 1);
  begin savepoint t; as_user('TS_VIEW'); n := AFD_SAL_DOC.quote_create(co, c_intra); chk('a viewer cannot create quotations', false);
  exception when others then rollback to t; chk('a viewer cannot create quotations', sqlcode = -20100, sqlerrm); end;

  section('Enquiry to quotation');
  as_user('AFERP_DEV_OWNER');
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id, default_tax_id, tariff_code)
  values (co, 'TS-NOPRICE', 'Test item without a price list', 'STOCK', u_ea, t18, '8413') returning item_id into m;
  as_user('TS_REP1');
  insert into AFD_SAL_ENQUIRIES (company_id, branch_id, prospect_name, source, currency_code, requirement)
  values (co, br, 'Test prospect', 'EXHIBITION', 'INR', 'Pumps and a special item') returning enquiry_id into n;
  insert into AFD_SAL_ENQUIRY_LINES (company_id, enquiry_id, line_no, item_id, description, unit_id, quantity)
  values (co, n, 1, i_pump, 'Pump', u_ea, 4);
  insert into AFD_SAL_ENQUIRY_LINES (company_id, enquiry_id, line_no, item_id, description, unit_id, quantity)
  values (co, n, 2, m, 'Special item', u_ea, 2) returning enquiry_line_id into x;
  begin savepoint t; d := AFD_SAL_DOC.enquiry_to_quote(n, c_intra); chk('an enquiry item without a price list or target price cannot be quoted', false);
  exception when others then rollback to t;
    chk('an enquiry item without a price list or target price cannot be quoted', sqlcode = -20000 and sqlerrm like '%target price%', sqlerrm); end;
  -- direct updates of open enquiry lines are allowed (the enquiry is still OPEN)
  update AFD_SAL_ENQUIRY_LINES set target_price = 750 where enquiry_line_id = x;
  d := AFD_SAL_DOC.enquiry_to_quote(n, c_intra);
  chk('the quotation from an enquiry prices listed items from the price list',
      num('select count(*) from AFD_SAL_QUOTE_LINES where quote_id = ' || d || ' and item_id = ' || i_pump
          || ' and unit_price = 1200 and price_source = ''LIST''') = 1);
  chk('an unlisted item is quoted at the enquiry''s target price as a manual price',
      num('select count(*) from AFD_SAL_QUOTE_LINES where quote_id = ' || d || ' and item_id = ' || m
          || ' and unit_price = 750 and price_source = ''MANUAL''') = 1);
  chk('the enquiry is marked quoted for the customer',
      num('select count(*) from AFD_SAL_ENQUIRIES where enquiry_id = ' || n || ' and doc_status = ''QUOTED'' and customer_id = ' || c_intra) = 1);

  ---------------------------------------------------------------- W9
  section('W9 invoice cancellation');
  as_user('TS_BILL');
  chk('commission accrued on the posted invoice', num('select count(*) from AFD_SAL_COMMISSIONS where invoice_id = ' || inv3 || ' and entry_kind = ''ACCRUAL''') = 1);
  AFD_SAL_BILL.invoice_cancel(inv3, 'Raised in error');
  chk('cancelling a posted invoice reopens the quantity, reverses commission and emits a reversal event', istat(inv3) = 'CANCELLED'
      and num('select invoiced_qty from AFD_SAL_ORDER_LINES where order_id = ' || o6) = 0
      and num('select nvl(sum(commission_base), 0) from AFD_SAL_COMMISSIONS where invoice_id = ' || inv3) = 0
      and num('select count(*) from AFD_INTEGRATION_EVENTS where idempotency_key = ''SAL:INV:REV:' || inv3 || '''') = 1);
  begin savepoint t; AFD_SAL_BILL.invoice_cancel(inv, 'x'); chk('an invoice with a credit note cannot be cancelled', false);
  exception when others then rollback to t; chk('an invoice with a credit note cannot be cancelled', sqlcode = -20000, sqlerrm); end;

  ---------------------------------------------------------------- W10
  section('W10 commission, targets, forecast');
  as_user('TS_ADMIN');
  insert into AFD_SAL_TARGETS (company_id, period_type, period_start, dimension, rep_id, target_amount_base) values (co, 'MONTH', trunc(sysdate, 'MM'), 'REP', rep1, 50000)
  returning target_id into x;
  chk('target actual = the representative''s net revenue (invoices less credit notes)', AFD_SAL_COM.target_actual(x) = 11000 - 2200,
      AFD_SAL_COM.target_actual(x));
  c := AFD_SAL_COM.forecast_json(co, trunc(sysdate, 'MM'));
  chk('forecast keeps confirmed revenue, committed backlog and unconfirmed pipeline apart',
      json_value(c, '$.confirmed_revenue' returning number) is not null and json_value(c, '$.unconfirmed_pipeline' returning number) > 0
      and json_value(c, '$.committed_backlog' returning number) > 0, dbms_lob.substr(c, 300, 1));
  as_user('TS_APP');
  AFD_SAL_COM.approve_period(co, rep1, trunc(sysdate, 'MM'));
  chk('commission approved for the period and sent to the Finance outbox',
      num('select count(*) from AFD_SAL_COMMISSIONS where rep_id = ' || rep1 || ' and entry_status <> ''APPROVED''') = 0
      and num('select count(*) from AFD_INTEGRATION_EVENTS where company_id = ' || co || ' and event_type = ''COMMISSION_LIABILITY''') = 1);
  begin savepoint t; grant_cap('TS_APP', co, 'ADMIN'); chk('an approver cannot grant themselves more Sales access', false);
  exception when others then rollback to t; chk('an approver cannot grant themselves more Sales access', sqlcode = -20100, sqlerrm); end;
  as_user('AFERP_DEV_OWNER');
  grant_cap('TS_REP1', co, 'APPROVER');
  as_user('TS_REP1');
  begin savepoint t; AFD_SAL_COM.approve_period(co, rep1, trunc(sysdate, 'MM')); chk('a representative cannot approve their own commission', false);
  exception when others then rollback to t; chk('a representative cannot approve their own commission', sqlcode in (-20100, -20000), sqlerrm); end;
  as_user('AFERP_DEV_OWNER'); delete from AFD_SEC_USER_ACCESS where user_name = 'TS_REP1' and capability = 'APPROVER';

  ---------------------------------------------------------------- tamper protection and isolation
  section('Tamper protection and direct calls');
  as_user('TS_ADMIN');
  begin savepoint t; update AFD_SAL_ORDERS set doc_status = 'CONFIRMED' where order_id = o2; chk('order status cannot be set directly', false);
  exception when others then rollback to t; chk('order status cannot be set directly', sqlcode = -20100, sqlerrm); end;
  begin savepoint t; insert into AFD_SAL_COMMISSIONS (company_id, rep_id, source_type, source_id, entry_kind, commission_base)
    values (co, rep1, 'INVOICE', 1, 'ACCRUAL', 1000000); chk('commission entries cannot be inserted directly', false);
  exception when others then rollback to t; chk('commission entries cannot be inserted directly', sqlcode in (-20100, -1400), sqlerrm); end;
  begin savepoint t; delete from AFD_SAL_INV_LINKS where rownum = 1; chk('Inventory links are permanent', false);
  exception when others then rollback to t; chk('Inventory links are permanent', sqlcode = -20100, sqlerrm); end;
  begin savepoint t; update AFD_SAL_ORDER_LINES set dispatched_qty = 0 where order_line_id = ol; chk('tracking quantities cannot be changed directly', false);
  exception when others then rollback to t; chk('tracking quantities cannot be changed directly', sqlcode = -20100, sqlerrm); end;
  begin savepoint t; execute immediate 'begin AFD_SAL.enter; end;'; chk('the Sales engine switch cannot be called directly', false);
  exception when others then rollback to t; chk('the Sales engine switch cannot be called directly', sqlcode in (-6550, -6552, -6553, -904), sqlerrm); end;
  begin savepoint t; execute immediate 'begin AFD_SAL_FIN.invoice_posted(:1); end;' using inv; chk('Finance event entry points cannot be called directly', false);
  exception when others then rollback to t; chk('Finance event entry points cannot be called directly', sqlcode in (-6550, -6552, -6553, -904), sqlerrm); end;
  begin savepoint t; execute immediate 'begin AFD_SAL_BILL.invoice_decided(:1, ''APPROVED'', null); end;' using inv; chk('approval callbacks cannot be called directly', false);
  exception when others then rollback to t; chk('approval callbacks cannot be called directly', sqlcode in (-6550, -6552, -6553, -904), sqlerrm); end;
  begin savepoint t; AFD_CORE.claim_request('TS-KEY-1', 'X'); AFD_CORE.claim_request('TS-KEY-1', 'X'); chk('a repeated request key is refused', false);
  exception when others then rollback to t; chk('a repeated request key is refused', sqlcode = -20101, sqlerrm); end;
  as_user('TS_REP1');
  x := new_order(c_intra, a_intra); m := add_line(x, 1, i_valve, 1);
  begin savepoint t; AFD_SAL_DOC.order_submit(x, num('select row_version from AFD_SAL_ORDERS where order_id = ' || x) - 1);
    chk('a stale row version is refused', false);
  exception when others then rollback to t; chk('a stale row version is refused', sqlcode = -20102, sqlerrm); end;
  section('Company isolation and read-only roles');
  as_user('TS_OUT');
  chk('another company''s administrator sees no orders, customers or invoices of this company',
      num('select count(*) from AFD_SAL_ORDERS_V where company_id = ' || co) = 0
      and num('select count(*) from AFD_SAL_CUSTOMERS_V where company_id = ' || co) = 0
      and num('select count(*) from AFD_SAL_INVOICES_V where company_id = ' || co) = 0);
  begin savepoint t; AFD_SAL_DOC.order_submit(x); chk('another company''s administrator cannot act on an order', false);
  exception when others then rollback to t; chk('another company''s administrator cannot act on an order', sqlcode = -20100, sqlerrm); end;
  begin savepoint t; c := AFD_SAL_PRINT.html('SALES_INVOICE', inv); chk('another company cannot print the invoice', false);
  exception when others then rollback to t; chk('another company cannot print the invoice', sqlcode = -20100, sqlerrm); end;
  as_user('TS_VIEW');
  chk('a viewer sees the company''s documents', num('select count(*) from AFD_SAL_ORDERS_V where company_id = ' || co) > 0);
  begin savepoint t; x := new_order(c_intra, a_intra); chk('a viewer cannot create orders', false);
  exception when others then rollback to t; chk('a viewer cannot create orders', sqlcode = -20100, sqlerrm); end;

  ---------------------------------------------------------------- output, print, AI
  section('Print, escaping, views and AI tools');
  as_user('TS_REP1');
  update AFD_SAL_CUSTOMERS set trading_name = '<script>alert(1)</script>' where customer_id = c_intra;
  as_user('TS_ADMIN');
  c := AFD_SAL_PRINT.html('SALES_INVOICE', inv);
  chk('the tax invoice prints with its number and GST particulars',
      dbms_lob.instr(c, str('select invoice_no from AFD_SAL_INVOICES where invoice_id = ' || inv)) > 0 and dbms_lob.instr(c, 'CGST') > 0);
  c := AFD_SAL_PRINT.html('SALES_ORDER', o) || AFD_SAL_UI.related_html('SALES_ORDER', o) || AFD_SAL_UI.timeline_html('SALES_ORDER', o)
       || AFD_SAL_UI.customer_360_html(c_intra) || AFD_SAL_UI.dashboard_html;
  chk('customer data is escaped in printed and rendered HTML', dbms_lob.instr(c, '<script>') = 0);
  for p in (select column_value t from table(sys.odcivarchar2list('SALES_QUOTATION','PICK_LIST','DELIVERY_NOTE','PACKING_LIST','CREDIT_NOTE','SALES_RETURN'))) loop
    begin
      c := AFD_SAL_PRINT.html(p.t, case p.t when 'SALES_QUOTATION' then q when 'PICK_LIST' then pk when 'CREDIT_NOTE' then cn
                                             when 'SALES_RETURN' then ret else dl end);
      chk('print ' || p.t, dbms_lob.getlength(c) > 200);
    exception when others then chk('print ' || p.t, false, sqlerrm); end;
  end loop;
  chk('no Invoice action on a fully invoiced delivery', AFD_SAL_UI.can('INVOICE', 'DELIVERY_NOTE', dl) = 'N');
  chk('no Cancel action on an invoice with a credit note', AFD_SAL_UI.can('CANCEL', 'SALES_INVOICE', inv) = 'N');
  chk('Print offered on a posted invoice', AFD_SAL_UI.can('PRINT', 'SALES_INVOICE', inv) = 'Y');
  chk('no Invoice action on a fully invoiced order', AFD_SAL_UI.can('INVOICE', 'SALES_ORDER', o) = 'N' and AFD_SAL_UI.can('PRINT', 'SALES_ORDER', o) = 'Y');
  chk('revenue view: invoices less credit notes', num('select sum(amount_base) from AFD_SAL_REVENUE_V where company_id = ' || co)
      = 11000 + num('select taxable_amount from AFD_SAL_INVOICES where invoice_id = ' || inv2) + 1000 - 2200,
      num('select sum(amount_base) from AFD_SAL_REVENUE_V where company_id = ' || co));
  chk('GST summary by HSN for the month', num('select count(*) from AFD_SAL_GST_SUMMARY_V where company_id = ' || co || ' and hsn_sac_code = ''8413''') > 0);
  n := num('select count(*) from AFD_SAL_ORDERS') + num('select count(*) from AFD_INV_LEDGER');
  for tl in (select tool_code from AFD_AI_TOOLS where module_code = 'SALES' order by tool_code) loop
    begin
      c := AFD_SAL_AI.run(tl.tool_code, co, case tl.tool_code when 'SAL_CUSTOMER_SUMMARY' then '{"customer_id":' || c_intra || '}'
                                                  when 'SAL_PRICE_CHECK' then '{"customer_id":' || c_intra || ',"item_id":' || i_pump || ',"quantity":12}'
                                                  else '{}' end, 20);
      chk('AI tool ' || tl.tool_code || ' returns JSON', c is not null and (c is json));
    exception when others then chk('AI tool ' || tl.tool_code || ' returns JSON', false, sqlerrm); end;
  end loop;
  chk('AI tools changed nothing', num('select count(*) from AFD_SAL_ORDERS') + num('select count(*) from AFD_INV_LEDGER') = n);
  begin c := AFD_SAL_AI.run('SAL_BACKLOG', co, '{"sql":"x"}', 5); chk('AI tool refuses unknown arguments', false);
  exception when others then chk('AI tool refuses unknown arguments', sqlcode = -20000, sqlerrm); end;
  as_user('TS_OUT');
  begin c := AFD_SAL_AI.run('SAL_BACKLOG', co, '{}', 5); chk('AI tool refuses another company', false);
  exception when others then chk('AI tool refuses another company', sqlcode = -20100, sqlerrm); end;
  chk('AI assistant is not connected to any service', AFD_AI.assistant_status = 'NOT_CONNECTED');

  ---------------------------------------------------------------- end
  section('Test-user context');
  AFD_CORE.set_test_user(null);
  chk('test user cleared at the end of the suite', AFD_CORE.is_installer);
  rollback to suite_start;
  rollback;
  chk('everything rolled back', num('select count(*) from AFD_INV_LEDGER') = l_before
      and num('select count(*) from AFD_INTEGRATION_EVENTS') = l_ev
      and num('select count(*) from AFD_SAAS_COMPANIES where company_code in (''T_SALTEST'',''T_SALOUT'')') = 0);
  dbms_output.put_line('SUMMARY: ' || g_pass || ' passed, ' || g_fail || ' failed (all test data rolled back)');
exception when others then
  dbms_output.put_line('ABORTED in section [' || g_section || ']: ' || sqlerrm);
  dbms_output.put_line(dbms_utility.format_error_backtrace);
  AFD_CORE.set_test_user(null);
  rollback;
  dbms_output.put_line('SUMMARY: ' || g_pass || ' passed, ' || g_fail || ' failed, suite ABORTED');
end;
/
