-- Purchase functional test suite (PL/SQL, runs inside the database).
-- Creates its own fixtures (companies T_PURTEST / T_PURTEST2, test users T_*), exercises the
-- Purchase APIs as different users, and ROLLS BACK everything at the end: no data is kept.
-- Output: one line per check (PASS/FAIL) and a summary line. Nothing here commits.
-- Safe to run on a development schema only; it refuses to run if T_PURTEST already exists.
set serveroutput on size unlimited
declare
  g_pass pls_integer := 0; g_fail pls_integer := 0; g_section varchar2(100);
  yr  varchar2(4) := to_char(sysdate, 'YYYY');
  co number; co2 number; br number; fy number; fy2 number; cc number; cc2 number; wh number; loc number; wh2 number;
  t_net number; t_adv number; tax5 number; u_ea number; u_box number;
  i_stk number; i_svc number; i_insp number; i_other number;
  s1 number; s2 number; s3 number; s_adv number; s_new number;
  r_low number; r_high number; wf number; bud number;
  pr1 number; pr2 number; pr3 number; pr4 number; prl number; prl2 number;
  po number; po_b number; po_c number; po_u number; pol number; pol2 number;
  grn number; grn2 number; rl number; ret number; dn number;
  inv number; inv2 number; inv3 number; exc number;
  adv number; pay number; rfq number; q1 number; q2 number; q3 number; ctr number; rel number; lc number;
  n number; m number; v varchar2(4000); x number;

  procedure section(p varchar2) is begin g_section := p; dbms_output.put_line('-- ' || p); end;
  procedure chk(p_name varchar2, p_ok boolean, p_info varchar2 default null) is
  begin
    if p_ok then g_pass := g_pass + 1; dbms_output.put_line('PASS ' || p_name);
    else g_fail := g_fail + 1; dbms_output.put_line('FAIL ' || p_name || case when p_info is not null then ' [' || p_info || ']' end); end if;
  end;
  procedure as_user(u varchar2) is begin AFD_CORE.set_test_user(u); end;
  procedure grant_cap(u varchar2, c number, cap varchar2, role number default null) is
  begin insert into AFD_SEC_USER_ACCESS (user_name, company_id, capability, role_id) values (u, c, cap, role); end;
  function num(p_sql varchar2) return number is r number; begin execute immediate p_sql into r; return r; end;
  function task(p_doc_type varchar2, p_doc_id number, p_level number default null) return number is r number;
  begin
    select min(task_id) keep (dense_rank first order by level_no) into r from AFD_APPROVAL_TASKS
     where doc_type = p_doc_type and doc_id = p_doc_id and status = 'PENDING' and (p_level is null or level_no = p_level);
    return r;
  end;
  procedure approve(p_doc_type varchar2, p_doc_id number, u varchar2) is
  begin as_user(u); AFD_PUR.approval_decide(task(p_doc_type, p_doc_id), 'APPROVE', 'Test approval'); end;
  function status_of(p_tab varchar2, p_pk varchar2, p_id number, p_col varchar2 default 'DOC_STATUS') return varchar2 is r varchar2(100);
  begin execute immediate 'select ' || p_col || ' from ' || p_tab || ' where ' || p_pk || ' = :1' into r using p_id; return r; end;
  procedure new_pr(p_id out number, p_line out number, p_qty number, p_price number, p_item number default null, p_cc number default null) is
  begin
    insert into AFD_PUR_REQUISITIONS (company_id, branch_id, cost_center_id, purpose, currency_code, need_by_date, requester)
    values (co, br, nvl(p_cc, cc), 'Test requisition', 'AED', trunc(sysdate) + 14, AFD_CORE.app_user) returning req_id into p_id;
    insert into AFD_PUR_REQ_LINES (req_id, company_id, line_no, item_id, description, unit_id, quantity, est_unit_price, warehouse_id)
    values (p_id, co, 10, nvl(p_item, i_stk), 'Test item', u_ea, p_qty, p_price, wh) returning req_line_id into p_line;
  end;
  function budget_sum(p_doc_type varchar2, p_doc_id number, p_stage varchar2) return number is r number;
  begin select nvl(sum(amount), 0) into r from AFD_BUDGET_CONSUMPTION where doc_type = p_doc_type and doc_id = p_doc_id and stage = p_stage; return r; end;
begin
  select count(*) into n from AFD_SAAS_COMPANIES where company_code in ('T_PURTEST', 'T_PURTEST2');
  if n > 0 then raise_application_error(-20000, 'Test companies already exist; refusing to run.'); end if;
  savepoint suite_start;

  ---------------------------------------------------------------- fixtures (as owner)
  as_user('AFERP_DEV_OWNER');
  insert into AFD_SAAS_COMPANIES (company_code, legal_name, country_code, base_currency, fy_start_month)
  values ('T_PURTEST', 'Purchase test company', 'AE', 'AED', 1) returning company_id into co;
  insert into AFD_SAAS_COMPANIES (company_code, legal_name, country_code, base_currency, fy_start_month)
  values ('T_PURTEST2', 'Purchase isolation company', 'IN', 'INR', 4) returning company_id into co2;
  insert into AFD_SAAS_BRANCHES (company_id, branch_code, branch_name, branch_type, country_code, is_head_office)
  values (co, 'T-HQ', 'Test HQ', 'OFFICE', 'AE', 'Y') returning branch_id into br;
  insert into AFD_CFG_FINANCIAL_YEARS (company_id, fy_code, fy_name, start_date, end_date, status)
  values (co, 'T' || yr, 'Test FY', trunc(sysdate, 'YYYY'), add_months(trunc(sysdate, 'YYYY'), 12) - 1, 'OPEN') returning fy_id into fy;
  insert into AFD_CFG_FINANCIAL_YEARS (company_id, fy_code, fy_name, start_date, end_date, status)
  values (co, 'T' || (yr + 1), 'Test FY next', add_months(trunc(sysdate, 'YYYY'), 12), add_months(trunc(sysdate, 'YYYY'), 24) - 1, 'OPEN') returning fy_id into fy2;
  insert into AFD_CFG_EXCHANGE_RATES (company_id, from_currency, to_currency, effective_date, exchange_rate, rate_type, rate_source)
  values (co, 'USD', 'AED', trunc(sysdate) - 30, 3.6725, 'SPOT', 'Test rate');
  insert into AFD_CFG_TAX_CODES (company_id, country_code, tax_code, tax_name, tax_type, tax_rate, effective_from)
  values (co, 'AE', 'T-VAT5', 'Test VAT 5', 'VAT', 5, trunc(sysdate) - 365) returning tax_id into tax5;
  AFD_PUR.ensure_settings(co);
  update AFD_PUR_SETTINGS set self_approval = 'N', price_tolerance_pct = 2, amount_tolerance = 1, over_receipt_pct = 10,
         qty_tolerance_pct = 0, approval_fallback = 'SINGLE' where company_id = co;
  insert into AFD_COST_CENTERS (company_id, cost_center_code, cost_center_name) values (co, 'T-CC1', 'Test CC 1') returning cost_center_id into cc;
  insert into AFD_COST_CENTERS (company_id, cost_center_code, cost_center_name) values (co, 'T-CC2', 'Test CC 2 (advisory)') returning cost_center_id into cc2;
  insert into AFD_WAREHOUSES (company_id, branch_id, warehouse_code, warehouse_name) values (co, br, 'T-WH', 'Test WH') returning warehouse_id into wh;
  insert into AFD_STORAGE_LOCATIONS (company_id, warehouse_id, location_code, location_name) values (co, wh, 'T-L1', 'Bin') returning location_id into loc;
  insert into AFD_WAREHOUSES (company_id, warehouse_code, warehouse_name) values (co2, 'T2-WH', 'Other company WH') returning warehouse_id into wh2;
  insert into AFD_PAYMENT_TERMS (company_id, term_code, term_name, net_days) values (co, 'T-N30', 'Net 30', 30) returning term_id into t_net;
  insert into AFD_PAYMENT_TERMS (company_id, term_code, term_name, net_days, advance_pct) values (co, 'T-ADV30', '30% advance', 30, 30) returning term_id into t_adv;
  select unit_id into u_ea from AFD_CFG_UNITS where unit_code = 'EA';
  select unit_id into u_box from AFD_CFG_UNITS where unit_code = 'BOX';
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id, default_tax_id) values (co, 'T-STK', 'Stock item', 'STOCK', u_ea, tax5) returning item_id into i_stk;
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id, default_tax_id) values (co, 'T-SVC', 'Service item', 'SERVICE', u_ea, tax5) returning item_id into i_svc;
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id, default_tax_id, inspection_required) values (co, 'T-INSP', 'Inspected item', 'STOCK', u_ea, tax5, 'Y') returning item_id into i_insp;
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id) values (co2, 'T2-ITEM', 'Other company item', 'STOCK', u_ea) returning item_id into i_other;
  insert into AFD_ITEM_UOM_CONVERSIONS (company_id, item_id, from_unit_id, to_unit_id, factor) values (co, i_stk, u_box, u_ea, 12);
  insert into AFD_BUDGETS (company_id, fy_id, budget_code, cost_center_id, currency_code, budget_amount, control_mode)
  values (co, fy, 'T-B1', cc, 'AED', 500000, 'HARD') returning budget_id into bud;
  insert into AFD_BUDGETS (company_id, fy_id, budget_code, cost_center_id, currency_code, budget_amount, control_mode)
  values (co, fy, 'T-B2', cc2, 'AED', 1000, 'ADVISORY');
  insert into AFD_SAAS_ROLES (role_code, role_name, scope_level) values ('T_PUR_APPROVER_LOW', 'Test approver up to 100k', 'COMPANY') returning role_id into r_low;
  insert into AFD_SAAS_ROLES (role_code, role_name, scope_level) values ('T_PUR_APPROVER_HIGH', 'Test approver unlimited', 'COMPANY') returning role_id into r_high;
  insert into AFD_CFG_APPROVAL_LIMITS (company_id, role_id, document_type, currency_code, min_amount, max_amount, effective_from)
  values (co, r_low, 'PURCHASE_ORDER', 'AED', 0, 100000, trunc(sysdate) - 1);
  insert into AFD_CFG_APPROVAL_LIMITS (company_id, role_id, document_type, currency_code, min_amount, max_amount, effective_from)
  values (co, r_high, 'PURCHASE_ORDER', 'AED', 0, null, trunc(sysdate) - 1);
  insert into AFD_CFG_APPROVAL_WORKFLOWS (company_id, workflow_code, workflow_name, document_type, routing_mode, effective_from)
  values (co, 'T-PO', 'Test PO workflow', 'PURCHASE_ORDER', 'SEQUENTIAL', trunc(sysdate) - 1) returning workflow_id into wf;
  insert into AFD_CFG_APPROVAL_LEVELS (company_id, workflow_id, level_no, level_name, min_amount) values (co, wf, 1, 'Manager', 0);
  insert into AFD_CFG_APPROVAL_LEVELS (company_id, workflow_id, level_no, level_name, min_amount) values (co, wf, 2, 'Director', 50000);
  grant_cap('T_REQ', co, 'REQUESTER');
  grant_cap('T_BUY', co, 'BUYER'); grant_cap('T_BUY', co, 'CONTRACT_MANAGER');
  grant_cap('T_APP1', co, 'APPROVER', r_low); grant_cap('T_APP1', co, 'REQUESTER');
  grant_cap('T_APP2', co, 'APPROVER', r_high);
  grant_cap('T_RCV', co, 'RECEIVER'); grant_cap('T_RCV', co, 'INSPECTOR');
  grant_cap('T_AP', co, 'AP_CLERK');
  grant_cap('T_ADM', co, 'ADMIN', r_high);
  grant_cap('T_SUP', co, 'SUPPLIER_MANAGER');
  grant_cap('T_OUT', co2, 'ADMIN');
  insert into AFD_PUR_SUPPLIERS (company_id, legal_name, supplier_type, country_code, tax_registration_no, currency_code, payment_term_id)
  values (co, 'Test Supplier One', 'GOODS', 'AE', 'T-TRN-1', 'AED', t_net) returning supplier_id into s1;
  insert into AFD_PUR_SUPPLIERS (company_id, legal_name, supplier_type, country_code, tax_registration_no, currency_code, payment_term_id)
  values (co, 'Test Supplier Two', 'GOODS', 'AE', 'T-TRN-2', 'AED', t_net) returning supplier_id into s2;
  insert into AFD_PUR_SUPPLIERS (company_id, legal_name, supplier_type, country_code, tax_registration_no, currency_code, payment_term_id)
  values (co, 'Test Supplier Three', 'GOODS', 'US', 'T-EIN-3', 'USD', t_net) returning supplier_id into s3;
  insert into AFD_PUR_SUPPLIERS (company_id, legal_name, supplier_type, country_code, tax_registration_no, currency_code, payment_term_id)
  values (co, 'Test Supplier Advance', 'GOODS', 'AE', 'T-TRN-4', 'AED', t_adv) returning supplier_id into s_adv;
  insert into AFD_PUR_SUPPLIERS (company_id, legal_name, supplier_type, country_code, tax_registration_no, currency_code)
  values (co, 'Test Supplier New', 'GOODS', 'AE', 'T-TRN-5', 'AED') returning supplier_id into s_new;

  ---------------------------------------------------------------- suppliers
  section('Supplier onboarding');
  as_user('T_SUP');
  for s in (select column_value id from table(sys.odcinumberlist(s1, s2, s3, s_adv, s_new))) loop
    AFD_PUR.supplier_start_onboarding(s.id);
  end loop;
  begin savepoint t; AFD_PUR.supplier_approve(s1); chk('approval blocked while mandatory checks pending', false);
  exception when others then rollback to t; chk('approval blocked while mandatory checks pending', sqlcode = -20000, sqlerrm); end;
  begin savepoint t;
    select check_id into x from AFD_PUR_ONBOARDING_CHECKS where supplier_id = s1 and is_mandatory = 'Y' fetch first 1 row only;
    AFD_PUR.supplier_verify_check(x, 'WAIVED', null, null, 'Try waiver'); chk('mandatory waiver needs ADMIN', false);
  exception when others then rollback to t; chk('mandatory waiver needs ADMIN', sqlcode in (-20100, -20000), sqlerrm); end;
  for s in (select column_value id from table(sys.odcinumberlist(s1, s2, s3, s_adv))) loop
    for c in (select check_id from AFD_PUR_ONBOARDING_CHECKS where supplier_id = s.id and is_mandatory = 'Y') loop
      AFD_PUR.supplier_verify_check(c.check_id, 'VERIFIED', 'T-REF', null, 'ok');
    end loop;
  end loop;
  select row_version into n from AFD_PUR_SUPPLIERS where supplier_id = s1;
  begin savepoint t; AFD_PUR.supplier_approve(s1, n - 1); chk('stale row_version rejected', false);
  exception when others then rollback to t; chk('stale row_version rejected', sqlcode = -20102, sqlerrm); end;
  AFD_PUR.supplier_approve(s1, n); AFD_PUR.supplier_approve(s2); AFD_PUR.supplier_approve(s3); AFD_PUR.supplier_approve(s_adv);
  chk('supplier approved', status_of('AFD_PUR_SUPPLIERS', 'supplier_id', s1, 'lifecycle_status') = 'APPROVED');
  chk('supplier code numbered', status_of('AFD_PUR_SUPPLIERS', 'supplier_id', s1, 'supplier_code') like 'SUP-' || yr || '-%');
  begin savepoint t; update AFD_PUR_SUPPLIERS set legal_name = 'Renamed' where supplier_id = s1; chk('approved supplier identity locked', false);
  exception when others then rollback to t; chk('approved supplier identity locked', sqlcode = -20120, sqlerrm); end;
  begin savepoint t; AFD_PUR.assert_supplier_usable(co, s_new); chk('unapproved supplier not usable', false);
  exception when others then rollback to t; chk('unapproved supplier not usable', sqlcode = -20000, sqlerrm); end;

  ---------------------------------------------------------------- requisitions, budget, approvals
  section('Requisitions, budget and approvals');
  as_user('T_REQ');
  new_pr(pr1, prl, 100, 200);                         -- 20,000 AED
  chk('PR numbered on insert', status_of('AFD_PUR_REQUISITIONS', 'req_id', pr1, 'req_no') like 'PR-' || yr || '-_____');
  chk('PR forced to DRAFT', status_of('AFD_PUR_REQUISITIONS', 'req_id', pr1) = 'DRAFT');
  select row_version into n from AFD_PUR_REQUISITIONS where req_id = pr1;
  begin savepoint t; AFD_PUR.req_submit(pr1, n + 5); chk('PR stale version rejected', false);
  exception when others then rollback to t; chk('PR stale version rejected', sqlcode = -20102, sqlerrm); end;
  as_user('T_OUT');
  begin savepoint t; AFD_PUR.req_submit(pr1); chk('other-company user denied', false);
  exception when others then rollback to t; chk('other-company user denied', sqlcode = -20100, sqlerrm); end;
  chk('other-company user sees no PRs', num('select count(*) from AFD_PUR_REQ_V where company_id = ' || co) = 0);
  as_user('T_REQ');
  chk('requester sees own company PRs', num('select count(*) from AFD_PUR_REQ_V where company_id = ' || co) = 1);
  AFD_PUR.req_submit(pr1, n, 'T-KEY-PR1');
  chk('PR submitted', status_of('AFD_PUR_REQUISITIONS', 'req_id', pr1) = 'SUBMITTED');
  chk('budget reserved on submit', budget_sum('PURCHASE_REQUISITION', pr1, 'RESERVED') = 20000);
  begin savepoint t; AFD_CORE.claim_request('T-KEY-PR1', 'PR_SUBMIT'); chk('duplicate request key rejected', false);
  exception when others then rollback to t; chk('duplicate request key rejected', sqlcode = -20101, sqlerrm); end;
  begin savepoint t; update AFD_PUR_REQ_LINES set quantity = 1 where req_line_id = prl; chk('submitted PR line locked', false);
  exception when others then rollback to t; chk('submitted PR line locked', sqlcode = -20120, sqlerrm); end;
  as_user('T_APP1'); AFD_PUR.approval_decide(task('PURCHASE_REQUISITION', pr1), 'APPROVE', 'ok');
  chk('PR approved (single-level fallback)', status_of('AFD_PUR_REQUISITIONS', 'req_id', pr1) = 'APPROVED');

  -- segregation of duties: T_APP1 raises a PR and cannot approve it
  as_user('T_APP1'); new_pr(pr2, prl2, 50, 200); AFD_PUR.req_submit(pr2);
  begin savepoint t; AFD_PUR.approval_decide(task('PURCHASE_REQUISITION', pr2), 'APPROVE', 'self'); chk('self-approval blocked (SoD)', false);
  exception when others then rollback to t; chk('self-approval blocked (SoD)', sqlcode = -20100, sqlerrm); end;
  as_user('T_APP2');
  begin savepoint t; AFD_PUR.approval_decide(task('PURCHASE_REQUISITION', pr2), 'REJECT', null); chk('rejection needs a reason', false);
  exception when others then rollback to t; chk('rejection needs a reason', sqlcode = -20000, sqlerrm); end;
  AFD_PUR.approval_decide(task('PURCHASE_REQUISITION', pr2), 'REJECT', 'Not needed');
  chk('PR rejected', status_of('AFD_PUR_REQUISITIONS', 'req_id', pr2) = 'REJECTED');
  chk('rejected PR budget released', budget_sum('PURCHASE_REQUISITION', pr2, 'RESERVED') = 0);
  as_user('T_APP1'); AFD_PUR.req_reopen(pr2);
  chk('rejected PR reopened to DRAFT', status_of('AFD_PUR_REQUISITIONS', 'req_id', pr2) = 'DRAFT');
  AFD_PUR.req_submit(pr2); approve('PURCHASE_REQUISITION', pr2, 'T_APP2');
  chk('resubmitted PR approved (new cycle)', status_of('AFD_PUR_REQUISITIONS', 'req_id', pr2) = 'APPROVED');

  -- hard budget
  as_user('T_REQ'); new_pr(pr3, x, 3000, 200);        -- 600,000 > 500,000 hard budget
  begin savepoint t; AFD_PUR.req_submit(pr3); chk('hard budget blocks overspend', false);
  exception when others then rollback to t; chk('hard budget blocks overspend', sqlcode = -20110, sqlerrm); end;
  chk('blocked PR stays DRAFT', status_of('AFD_PUR_REQUISITIONS', 'req_id', pr3) = 'DRAFT');
  new_pr(pr4, x, 10, 200, null, cc2);                  -- 2,000 > 1,000 advisory budget
  AFD_PUR.req_submit(pr4);
  chk('advisory budget warns but allows', status_of('AFD_PUR_REQUISITIONS', 'req_id', pr4, 'budget_status') in ('EXCEEDED_ADV'),
      status_of('AFD_PUR_REQUISITIONS', 'req_id', pr4, 'budget_status'));

  ---------------------------------------------------------------- consolidation into PO, PO approval levels and limits
  section('Purchase order creation and approval');
  as_user('T_BUY');
  po := AFD_PUR.po_from_req_lines(co, s1, prl || ':' || prl2, null, wh);
  select count(*), max(quantity), max(po_line_id) into n, m, pol from AFD_PUR_ORDER_LINES where po_id = po;
  chk('two PR lines consolidated into one PO line', n = 1 and m = 150, n || ' lines, qty ' || m);
  chk('line sources recorded', num('select count(*) from AFD_PUR_LINE_SOURCES where target_line_id = ' || pol || ' and status = ''ACTIVE''') = 2);
  chk('PO header cost centre inherited for budget', num('select count(*) from AFD_PUR_ORDER_LINES where po_id = ' || po || ' and cost_center_id = ' || cc) = 1);
  update AFD_PUR_ORDER_LINES set unit_price = 199.999 where po_line_id = pol;
  AFD_PUR.po_recalc(po);
  select subtotal, tax_amount, total_amount into n, m, x from AFD_PUR_ORDERS where po_id = po;
  chk('PO totals and VAT rounded to currency', n = 29999.85 and m = 1499.99 and x = 31499.84, n || '/' || m || '/' || x);
  AFD_PUR.po_submit(po);
  chk('PR reservation moved to PO commitment', budget_sum('PURCHASE_REQUISITION', pr1, 'RESERVED') = 0 and budget_sum('PURCHASE_ORDER', po, 'COMMITTED') = 29999.85,
      budget_sum('PURCHASE_REQUISITION', pr1, 'RESERVED') || ' / ' || budget_sum('PURCHASE_ORDER', po, 'COMMITTED'));
  chk('PO below 50k needs one level', num('select count(*) from AFD_APPROVAL_TASKS where doc_type = ''PURCHASE_ORDER'' and doc_id = ' || po) = 1);
  approve('PURCHASE_ORDER', po, 'T_APP1');
  chk('PO approved', status_of('AFD_PUR_ORDERS', 'po_id', po) = 'APPROVED');
  chk('PR fully ordered', status_of('AFD_PUR_REQUISITIONS', 'req_id', pr1) in ('ORDERED', 'CLOSED'), status_of('AFD_PUR_REQUISITIONS', 'req_id', pr1));

  -- large PO: two levels, approval limits, no two levels by the same approver
  as_user('T_BUY');
  insert into AFD_PUR_ORDERS (company_id, branch_id, supplier_id, currency_code, ship_to_warehouse_id) values (co, br, s2, 'AED', wh) returning po_id into po_b;
  insert into AFD_PUR_ORDER_LINES (po_id, company_id, line_no, item_id, description, unit_id, quantity, unit_price, tax_id, cost_center_id, warehouse_id)
  values (po_b, co, 10, i_stk, 'Bulk', u_ea, 1000, 120, tax5, cc, wh);
  AFD_PUR.po_submit(po_b);
  chk('PO above 50k needs two levels', num('select count(*) from AFD_APPROVAL_TASKS where doc_type = ''PURCHASE_ORDER'' and doc_id = ' || po_b) = 2);
  as_user('T_APP1');
  chk('approval limit enforced (100k role, 120k PO)', AFD_CORE.can_approve(task('PURCHASE_ORDER', po_b)) = 'N');
  approve('PURCHASE_ORDER', po_b, 'T_APP2');
  as_user('T_APP2');
  begin savepoint t; AFD_PUR.approval_decide(task('PURCHASE_ORDER', po_b), 'APPROVE', 'again'); chk('same approver blocked on second level', false);
  exception when others then rollback to t; chk('same approver blocked on second level', sqlcode = -20100, sqlerrm); end;
  approve('PURCHASE_ORDER', po_b, 'T_ADM');
  chk('two-level PO approved', status_of('AFD_PUR_ORDERS', 'po_id', po_b) = 'APPROVED');

  -- foreign-currency PO
  as_user('T_BUY');
  insert into AFD_PUR_ORDERS (company_id, supplier_id, currency_code, ship_to_warehouse_id) values (co, s3, 'USD', wh) returning po_id into po_u;
  insert into AFD_PUR_ORDER_LINES (po_id, company_id, line_no, item_id, description, unit_id, quantity, unit_price, cost_center_id, warehouse_id)
  values (po_u, co, 10, i_stk, 'Imported', u_ea, 10, 100, cc, wh);
  AFD_PUR.po_recalc(po_u);
  chk('USD PO converted to base currency', status_of('AFD_PUR_ORDERS', 'po_id', po_u, 'total_amount_base') = '3672.5',
      status_of('AFD_PUR_ORDERS', 'po_id', po_u, 'total_amount_base'));
  chk('UOM conversion BOX->EA (12)', AFD_CORE.convert_qty(co, i_stk, u_box, u_ea, 3) = 36);
  begin savepoint t;
    insert into AFD_PUR_ORDER_LINES (po_id, company_id, line_no, item_id, description, unit_id, quantity, unit_price) values (po_u, co, 20, i_other, 'x', u_ea, 1, 1);
    chk('cross-company item reference rejected', false);
  exception when others then rollback to t; chk('cross-company item reference rejected', sqlcode = -2291, sqlerrm); end;
  as_user('T_OUT');
  begin savepoint t; AFD_PUR.po_issue(po); chk('other-company user cannot issue PO', false);
  exception when others then rollback to t; chk('other-company user cannot issue PO', sqlcode = -20100, sqlerrm); end;

  ---------------------------------------------------------------- receipts, over-receipt, inspection, returns
  section('Receipts, inspection and returns');
  as_user('T_BUY'); AFD_PUR.po_issue(po);
  chk('PO issued and Inventory expected-receipt event queued',
      num('select count(*) from AFD_INTEGRATION_EVENTS where source_doc_id = ' || po || ' and event_type = ''EXPECTED_RECEIPT''') = 1);
  as_user('T_RCV');
  grn := AFD_PUR_RCV.receipt_from_po(po, trunc(sysdate), 'DN-1', 'N');
  update AFD_PUR_RECEIPT_LINES set received_qty = 60, location_id = loc where receipt_id = grn;
  AFD_PUR_RCV.receipt_post(grn);
  chk('partial receipt posted', status_of('AFD_PUR_ORDERS', 'po_id', po, 'receipt_status') = 'PARTIAL');
  chk('GRNI accrual event pending in Finance', num('select count(*) from AFD_INTEGRATION_EVENTS where source_doc_id = ' || grn ||
      ' and source_doc_type = ''GOODS_RECEIPT'' and event_type = ''GRNI_ACCRUAL''' ||
      ' and target_module = ''FINANCE'' and status = ''PENDING''') = 1);
  grn2 := AFD_PUR_RCV.receipt_from_po(po, trunc(sysdate), 'DN-2', 'N');
  update AFD_PUR_RECEIPT_LINES set received_qty = 110 where receipt_id = grn2;   -- 170 > 150 + 10%
  begin savepoint t; AFD_PUR_RCV.receipt_post(grn2); chk('over-receipt beyond tolerance blocked', false);
  exception when others then rollback to t; chk('over-receipt beyond tolerance blocked', sqlcode = -20000, sqlerrm); end;
  update AFD_PUR_RECEIPT_LINES set received_qty = 90 where receipt_id = grn2;
  AFD_PUR_RCV.receipt_post(grn2);
  chk('fully received', status_of('AFD_PUR_ORDERS', 'po_id', po, 'receipt_status') in ('FULL', 'RECEIVED'), status_of('AFD_PUR_ORDERS', 'po_id', po, 'receipt_status'));
  begin savepoint t; AFD_PUR.po_cancel(po, 'try'); chk('received PO cannot be cancelled', false);
  exception when others then rollback to t; chk('received PO cannot be cancelled', sqlcode in (-20000, -20100), sqlerrm); end;

  -- inspected item on PO B
  as_user('T_BUY');
  insert into AFD_PUR_ORDERS (company_id, supplier_id, currency_code, ship_to_warehouse_id) values (co, s1, 'AED', wh) returning po_id into po_c;
  insert into AFD_PUR_ORDER_LINES (po_id, company_id, line_no, item_id, description, unit_id, quantity, unit_price, tax_id, cost_center_id, warehouse_id, inspection_required)
  values (po_c, co, 10, i_insp, 'Inspected', u_ea, 20, 50, tax5, cc, wh, 'Y') returning po_line_id into pol2;
  insert into AFD_PUR_ORDER_LINES (po_id, company_id, line_no, item_id, description, unit_id, quantity, unit_price, tax_id, cost_center_id, warehouse_id)
  values (po_c, co, 20, i_stk, 'Plain', u_ea, 10, 150, tax5, cc, wh);
  AFD_PUR.po_submit(po_c); approve('PURCHASE_ORDER', po_c, 'T_APP1'); as_user('T_BUY'); AFD_PUR.po_issue(po_c);
  as_user('T_RCV');
  grn := AFD_PUR_RCV.receipt_from_po(po_c, trunc(sysdate), 'DN-3');
  AFD_PUR_RCV.receipt_post(grn);
  select receipt_line_id into rl from AFD_PUR_RECEIPT_LINES where receipt_id = grn and po_line_id = pol2;
  chk('inspection queue holds received goods', num('select count(*) from AFD_PUR_INSPECTION_QUEUE_V where receipt_line_id = ' || rl) = 1);
  begin savepoint t; AFD_PUR_RCV.inspect(rl, 15, 6, 'too many', 'SCRAP'); chk('inspection quantities must reconcile', false);
  exception when others then rollback to t; chk('inspection quantities must reconcile', sqlcode = -20000, sqlerrm); end;
  AFD_PUR_RCV.inspect(rl, 16, 4, 'Scratched surface', 'RETURN_TO_SUPPLIER');
  chk('inspection recorded', status_of('AFD_PUR_RECEIPT_LINES', 'receipt_line_id', rl, 'rejected_qty') = '4');
  chk('rejected goods listed', num('select count(*) from AFD_PUR_REJECTED_GOODS_V where receipt_line_id = ' || rl) = 1);
  ret := AFD_PUR_RCV.return_from_receipt(grn, 'Quality rejection');
  begin savepoint t; AFD_PUR_RCV.return_line(ret, rl, 21); AFD_PUR_RCV.return_post(ret); chk('cannot return more than received', false);
  exception when others then rollback to t; chk('cannot return more than received', sqlcode = -20000, sqlerrm); end;
  AFD_PUR_RCV.return_line(ret, rl, 4); AFD_PUR_RCV.return_post(ret);
  chk('return posted and Inventory event queued', status_of('AFD_PUR_RETURNS', 'return_id', ret) = 'POSTED' and
      num('select count(*) from AFD_INTEGRATION_EVENTS where source_doc_id = ' || ret || ' and event_type = ''GOODS_RETURNED''') = 1);
  as_user('T_AP');
  dn := AFD_PUR_AP.debit_note_from_return(ret);
  chk('debit note value = returned qty x price + VAT', status_of('AFD_PUR_NOTES', 'note_id', dn, 'total_amount') = '210',
      status_of('AFD_PUR_NOTES', 'note_id', dn, 'total_amount'));
  begin savepoint t; x := AFD_PUR_AP.debit_note_from_return(ret); chk('only one debit note per return', false);
  exception when others then rollback to t; chk('only one debit note per return', sqlcode in (-20000, -20101, -1), sqlerrm); end;

  ---------------------------------------------------------------- landed cost
  section('Landed cost');
  as_user('T_RCV');
  insert into AFD_PUR_LANDED_COSTS (company_id, receipt_id, charge_type, currency_code, exchange_rate, amount, allocation_basis)
  values (co, grn, 'FREIGHT', 'USD', 3.6725, 100, 'VALUE') returning landed_cost_id into lc;
  AFD_PUR_RCV.landed_cost_allocate(lc);
  select nvl(sum(allocated_base), 0), count(*) into n, m from AFD_PUR_LC_ALLOCATIONS where landed_cost_id = lc;
  chk('landed cost fully allocated without rounding loss', n = 367.25 and m = 2, n || ' over ' || m);

  ---------------------------------------------------------------- invoices and matching
  section('Invoices and matching');
  as_user('T_AP');
  inv := AFD_PUR_AP.invoice_create(co, s1, 'INV-001/A', trunc(sysdate), 'AED', 31499.84, po);
  begin savepoint t; x := AFD_PUR_AP.invoice_create(co, s1, 'inv 001a', trunc(sysdate), 'AED', 1, po); chk('duplicate supplier invoice no. rejected (normalised)', false);
  exception when others then rollback to t; chk('duplicate supplier invoice no. rejected (normalised)', sqlcode = -20101, sqlerrm); end;
  begin savepoint t; x := AFD_PUR_AP.invoice_create(co, s1, 'INV-CCY', trunc(sysdate), 'EUR', 1, po); chk('invoice in another currency than its order rejected', false);
  exception when others then rollback to t; chk('invoice in another currency than its order rejected', sqlerrm like '%must match the purchase order currency%', sqlerrm); end;
  AFD_PUR_AP.invoice_lines_from_po(inv);
  update AFD_PUR_INVOICE_LINES set unit_price = 210 where invoice_id = inv;     -- +5% over PO price
  AFD_PUR_AP.invoice_recalc(inv);
  v := AFD_PUR_AP.invoice_match(inv);
  chk('price variance beyond tolerance flagged', num('select count(*) from AFD_PUR_MATCH_EXCEPTIONS where invoice_id = ' || inv ||
      ' and exception_type = ''PRICE_VARIANCE'' and exc_status = ''OPEN''') = 1, v);
  begin savepoint t; AFD_PUR_AP.invoice_submit(inv); chk('invoice with open exceptions cannot be submitted', false);
  exception when others then rollback to t; chk('invoice with open exceptions cannot be submitted', sqlcode = -20000, sqlerrm); end;
  update AFD_PUR_INVOICE_LINES set unit_price = 200.5 where invoice_id = inv;    -- within 2%
  AFD_PUR_AP.invoice_recalc(inv);
  update AFD_PUR_INVOICES set supplier_total = total_amount where invoice_id = inv;
  v := AFD_PUR_AP.invoice_match(inv);
  chk('within tolerance matches; old exception superseded', status_of('AFD_PUR_INVOICES', 'invoice_id', inv, 'match_status') = 'MATCHED' and
      num('select count(*) from AFD_PUR_MATCH_EXCEPTIONS where invoice_id = ' || inv || ' and exc_status = ''OPEN''') = 0, v);
  inv2 := AFD_PUR_AP.invoice_create(co, s1, 'INV-002', trunc(sysdate), 'AED', 105, po);
  insert into AFD_PUR_INVOICE_LINES (invoice_id, company_id, line_no, po_line_id, description, quantity, unit_price, tax_id)
  values (inv2, co, 10, pol, 'Extra', 1, 199.999, tax5);
  AFD_PUR_AP.invoice_recalc(inv2); v := AFD_PUR_AP.invoice_match(inv2);
  chk('invoicing beyond received quantity flagged (3-way)', num('select count(*) from AFD_PUR_MATCH_EXCEPTIONS where invoice_id = ' || inv2 ||
      ' and exception_type like ''QTY_OVER%'' and exc_status = ''OPEN''') >= 1, v);
  select exception_id into exc from AFD_PUR_MATCH_EXCEPTIONS where invoice_id = inv2 and exception_type like 'QTY_OVER%' and exc_status = 'OPEN' fetch first 1 row only;
  begin savepoint t; AFD_PUR_AP.exception_resolve(exc, 'WAIVED', 'waive'); chk('quantity waiver needs ADMIN', false);
  exception when others then rollback to t; chk('quantity waiver needs ADMIN', sqlcode in (-20100, -20000), sqlerrm); end;
  AFD_PUR_AP.invoice_cancel(inv2, 'Raised in error');
  chk('cancelled invoice frees its number', status_of('AFD_PUR_INVOICES', 'invoice_id', inv2) = 'CANCELLED');
  -- 4-way match against PO C: only accepted quantity may be invoiced
  inv3 := AFD_PUR_AP.invoice_create(co, s1, 'INV-003', trunc(sysdate), 'AED', 1, po_c, 'FOUR_WAY');
  AFD_PUR_AP.invoice_lines_from_po(inv3);
  chk('4-way invoice lines limited to accepted qty', num('select sum(quantity) from AFD_PUR_INVOICE_LINES where invoice_id = ' || inv3) = 26,
      num('select sum(quantity) from AFD_PUR_INVOICE_LINES where invoice_id = ' || inv3));
  AFD_PUR_AP.invoice_cancel(inv3, 'test only');

  AFD_PUR_AP.invoice_submit(inv);
  approve('SUPPLIER_INVOICE', inv, 'T_APP1');
  chk('approved invoice waits for Finance posting', status_of('AFD_PUR_INVOICES', 'invoice_id', inv) = 'POSTING_PENDING');
  chk('PO invoiced quantity updated', status_of('AFD_PUR_ORDER_LINES', 'po_line_id', pol, 'invoiced_qty') = '150');
  chk('commitment relieved to actual', budget_sum('SUPPLIER_INVOICE', inv, 'ACTUAL') > 0 and budget_sum('PURCHASE_ORDER', po, 'COMMITTED') < 29999.85,
      budget_sum('SUPPLIER_INVOICE', inv, 'ACTUAL') || ' / ' || budget_sum('PURCHASE_ORDER', po, 'COMMITTED'));
  chk('AP integration event queued (no posting fabricated)', num('select count(*) from AFD_INTEGRATION_EVENTS where source_doc_id = ' || inv ||
      ' and event_type = ''AP_INVOICE_APPROVED'' and status = ''PENDING''') = 1);
  as_user('T_AP');
  pay := AFD_PUR_AP.payment_request_for_invoice(inv);
  AFD_PUR_AP.payment_request_submit(pay); approve('PAYMENT_REQUEST', pay, 'T_APP1');
  as_user('T_AP'); AFD_PUR_AP.payment_request_send(pay);
  chk('payment request stops at SENT_TO_FINANCE (no settlement)', status_of('AFD_PUR_PAYMENT_REQUESTS', 'pay_request_id', pay) = 'SENT_TO_FINANCE');

  ---------------------------------------------------------------- advances
  section('Supplier advances');
  as_user('T_BUY');
  insert into AFD_PUR_ORDERS (company_id, supplier_id, currency_code, payment_term_id, ship_to_warehouse_id) values (co, s_adv, 'AED', t_adv, wh) returning po_id into x;
  insert into AFD_PUR_ORDER_LINES (po_id, company_id, line_no, item_id, description, unit_id, quantity, unit_price, cost_center_id, warehouse_id)
  values (x, co, 10, i_stk, 'Advance item', u_ea, 10, 100, cc, wh);
  AFD_PUR.po_submit(x); approve('PURCHASE_ORDER', x, 'T_APP1'); as_user('T_BUY'); AFD_PUR.po_issue(x);
  insert into AFD_PUR_ADVANCES (company_id, supplier_id, po_id, currency_code, amount, reason) values (co, s_adv, x, 'AED', 500, 'Too much') returning advance_id into adv;
  begin savepoint t; AFD_PUR_AP.advance_submit(adv); chk('advance capped by payment-term percentage', false);
  exception when others then rollback to t; chk('advance capped by payment-term percentage', sqlcode = -20000, sqlerrm); end;
  update AFD_PUR_ADVANCES set amount = 300 where advance_id = adv;
  AFD_PUR_AP.advance_submit(adv); approve('SUPPLIER_ADVANCE', adv, 'T_APP1');
  as_user('T_AP');
  pay := AFD_PUR_AP.payment_request_for_advance(adv);
  AFD_PUR_AP.payment_request_submit(pay); approve('PAYMENT_REQUEST', pay, 'T_APP1');
  as_user('T_AP'); AFD_PUR_AP.payment_request_send(pay);
  chk('advance awaits Finance payment', status_of('AFD_PUR_ADVANCES', 'advance_id', adv) = 'PAYMENT_PENDING',
      status_of('AFD_PUR_ADVANCES', 'advance_id', adv));
  begin savepoint t; AFD_PUR_AP.advance_confirm_paid(adv, 300, 'T-PAY'); chk('only ADMIN confirms an advance as paid', false);
  exception when others then rollback to t; chk('only ADMIN confirms an advance as paid', sqlcode = -20100, sqlerrm); end;
  as_user('T_ADM'); AFD_PUR_AP.advance_confirm_paid(adv, 300, 'T-PAY-REF');
  chk('advance marked paid by Finance confirmation', status_of('AFD_PUR_ADVANCES', 'advance_id', adv) = 'PAID');

  ---------------------------------------------------------------- amendments and cancellation
  section('Amendments and cancellation');
  as_user('T_BUY'); AFD_PUR.po_issue(po_b);
  AFD_PUR.po_start_amendment(po_b, 'Price change');
  update AFD_PUR_ORDER_LINES set unit_price = 125 where po_id = po_b;
  AFD_PUR.po_submit_amendment(po_b);
  as_user('T_APP2'); AFD_PUR.approval_decide(task('PURCHASE_ORDER', po_b), 'REJECT', 'Price not agreed');
  chk('rejected amendment restores previous values', num('select unit_price from AFD_PUR_ORDER_LINES where po_id = ' || po_b) = 120 and
      status_of('AFD_PUR_ORDERS', 'po_id', po_b) = 'ISSUED', status_of('AFD_PUR_ORDERS', 'po_id', po_b));
  as_user('T_BUY'); AFD_PUR.po_start_amendment(po_b, 'Qty change');
  update AFD_PUR_ORDER_LINES set quantity = 900 where po_id = po_b;
  AFD_PUR.po_submit_amendment(po_b);
  approve('PURCHASE_ORDER', po_b, 'T_APP2');
  if task('PURCHASE_ORDER', po_b) is not null then approve('PURCHASE_ORDER', po_b, 'T_ADM'); end if;
  -- revision numbers are attempt numbers: the rejected attempt keeps no. 1, the approved one becomes the current revision
  chk('approved amendment becomes current revision', status_of('AFD_PUR_ORDERS', 'po_id', po_b, 'revision_no') =
      num('select max(revision_no) from AFD_PUR_ORDER_REVISIONS where rev_status = ''APPROVED'' and po_id = ' || po_b) and
      num('select count(*) from AFD_PUR_ORDER_REVISIONS where po_id = ' || po_b) = 2 and status_of('AFD_PUR_ORDERS', 'po_id', po_b) = 'ISSUED',
      status_of('AFD_PUR_ORDERS', 'po_id', po_b, 'revision_no'));
  chk('amended quantity in force', num('select quantity from AFD_PUR_ORDER_LINES where po_id = ' || po_b) = 900);
  as_user('T_BUY'); AFD_PUR.po_cancel(po_b, 'No longer required');
  chk('cancelled PO releases its commitment', budget_sum('PURCHASE_ORDER', po_b, 'COMMITTED') = 0);

  ---------------------------------------------------------------- sourcing
  section('RFQ, evaluation and award');
  as_user('T_REQ'); new_pr(pr3, prl, 40, 100); AFD_PUR.req_submit(pr3); approve('PURCHASE_REQUISITION', pr3, 'T_APP2');
  as_user('T_BUY');
  rfq := AFD_PUR_SRC.rfq_from_req_lines(co, to_char(prl), 'Test RFQ', trunc(sysdate) + 7);
  chk('requisition line moved to sourcing', status_of('AFD_PUR_REQ_LINES', 'req_line_id', prl, 'line_status') = 'SOURCING');
  AFD_PUR_SRC.rfq_invite(rfq, s1); AFD_PUR_SRC.rfq_invite(rfq, s2);
  AFD_PUR_SRC.rfq_issue(rfq);
  begin savepoint t; x := AFD_PUR_SRC.quote_create(rfq, s3, trunc(sysdate), 'USD'); chk('quote only from invited supplier', false);
  exception when others then rollback to t; chk('quote only from invited supplier', sqlcode = -20100, sqlerrm); end;
  q1 := AFD_PUR_SRC.quote_create(rfq, s1, trunc(sysdate), 'AED', trunc(sysdate) + 30);
  q2 := AFD_PUR_SRC.quote_create(rfq, s2, trunc(sysdate), 'AED', trunc(sysdate) + 30);
  begin savepoint t; x := AFD_PUR_SRC.quote_create(rfq, s2, trunc(sysdate), 'AED'); chk('one quotation per supplier', false);
  exception when others then rollback to t; chk('one quotation per supplier', sqlcode = -20101, sqlerrm); end;
  select rfq_line_id into x from AFD_PUR_RFQ_LINES where rfq_id = rfq;
  AFD_PUR_SRC.quote_line(q1, x, 95, null, 0, tax5);
  AFD_PUR_SRC.quote_line(q2, x, 90, null, 0, tax5);
  AFD_PUR_SRC.rfq_close(rfq); AFD_PUR_SRC.rfq_evaluate(rfq);
  chk('lowest price ranked first', num('select rank_no from AFD_PUR_QUOTATIONS where quote_id = ' || q2) = 1);
  chk('comparison matrix available', num('select count(*) from AFD_PUR_COMPARISON_V where rfq_id = ' || rfq) = 2);
  select quote_line_id into n from AFD_PUR_QUOTE_LINES where quote_id = q1;
  begin savepoint t; AFD_PUR_SRC.award_line(x, n, 40); chk('non-lowest award requires justification', false);
  exception when others then rollback to t; chk('non-lowest award requires justification', sqlcode = -20000, sqlerrm); end;
  AFD_PUR_SRC.award_best(rfq); AFD_PUR_SRC.rfq_finalize_award(rfq);
  po_c := AFD_PUR_SRC.po_from_awards(rfq, s2);
  chk('PO created from award at awarded price', num('select unit_price from AFD_PUR_ORDER_LINES where po_id = ' || po_c) = 90 and
      num('select count(*) from AFD_PUR_LINE_SOURCES s join AFD_PUR_ORDER_LINES l on l.po_line_id = s.target_line_id where s.target_doc_type = ''PO'' and l.po_id = ' || po_c) = 1);

  ---------------------------------------------------------------- contracts
  section('Contracts and releases');
  as_user('T_BUY');
  insert into AFD_PUR_CONTRACTS (company_id, contract_type, supplier_id, title, start_date, end_date, currency_code, ceiling_amount)
  values (co, 'BLANKET', s1, 'Test blanket', trunc(sysdate) - 1, trunc(sysdate) + 20, 'AED', 1000) returning contract_id into ctr;
  insert into AFD_PUR_CONTRACT_LINES (contract_id, company_id, line_no, item_id, description, unit_id, agreed_price)
  values (ctr, co, 10, i_stk, 'Blanket item', u_ea, 10);
  AFD_PUR.contract_submit(ctr); approve('PURCHASE_CONTRACT', ctr, 'T_APP1');
  chk('contract active', status_of('AFD_PUR_CONTRACTS', 'contract_id', ctr) = 'ACTIVE');
  as_user('T_BUY'); rel := AFD_PUR.contract_release(ctr);
  update AFD_PUR_ORDER_LINES set quantity = 150, cost_center_id = cc, warehouse_id = wh where po_id = rel;     -- 1,500 > 1,000 ceiling
  begin savepoint t; AFD_PUR.po_submit(rel); chk('release beyond contract ceiling blocked', false);
  exception when others then rollback to t; chk('release beyond contract ceiling blocked', sqlcode = -20000, sqlerrm); end;
  update AFD_PUR_ORDER_LINES set quantity = 50 where po_id = rel;
  AFD_PUR.po_submit(rel);
  chk('release within ceiling submitted', status_of('AFD_PUR_ORDERS', 'po_id', rel) = 'SUBMITTED');
  AFD_PUR.contract_refresh_expiry(co);
  chk('contract expiry notification raised', num('select count(*) from AFD_NOTIFICATIONS where company_id = ' || co || ' and doc_type = ''PURCHASE_CONTRACT''') >= 1);

  ---------------------------------------------------------------- weighted RFP evaluation
  section('Weighted RFP evaluation');
  as_user('T_REQ'); new_pr(pr4, prl2, 10, 500); AFD_PUR.req_submit(pr4); approve('PURCHASE_REQUISITION', pr4, 'T_APP2');
  as_user('T_BUY');
  rfq := AFD_PUR_SRC.rfq_from_req_lines(co, to_char(prl2), 'Test RFP', trunc(sysdate) + 7, 'RFP');
  update AFD_PUR_RFQS set evaluation_method = 'WEIGHTED', technical_weight = 40, commercial_weight = 60, min_technical_score = 60 where rfq_id = rfq;
  insert into AFD_PUR_RFQ_CRITERIA (rfq_id, company_id, criterion_name, weight_pct, max_score) values (rfq, co, 'Quality', 70, 10) returning criterion_id into n;
  insert into AFD_PUR_RFQ_CRITERIA (rfq_id, company_id, criterion_name, weight_pct, max_score) values (rfq, co, 'Delivery', 20, 10) returning criterion_id into m;
  begin savepoint t; AFD_PUR_SRC.rfq_issue(rfq); chk('technical weights must total 100', false);
  exception when others then rollback to t; chk('technical weights must total 100', sqlcode = -20000, sqlerrm); end;
  update AFD_PUR_RFQ_CRITERIA set weight_pct = 30 where criterion_id = m;
  AFD_PUR_SRC.rfq_invite(rfq, s1); AFD_PUR_SRC.rfq_invite(rfq, s2); AFD_PUR_SRC.rfq_invite(rfq, s3); AFD_PUR_SRC.rfq_issue(rfq);
  select rfq_line_id into x from AFD_PUR_RFQ_LINES where rfq_id = rfq;
  q1 := AFD_PUR_SRC.quote_create(rfq, s1, trunc(sysdate), 'AED'); AFD_PUR_SRC.quote_line(q1, x, 480);
  q2 := AFD_PUR_SRC.quote_create(rfq, s2, trunc(sysdate), 'AED'); AFD_PUR_SRC.quote_line(q2, x, 400);
  q3 := AFD_PUR_SRC.quote_create(rfq, s3, trunc(sysdate), 'USD'); AFD_PUR_SRC.quote_line(q3, x, 120);   -- 440.70 AED
  AFD_PUR_SRC.quote_score(q1, n, 9); AFD_PUR_SRC.quote_score(q1, m, 8);   -- technical 87
  AFD_PUR_SRC.quote_score(q2, n, 4); AFD_PUR_SRC.quote_score(q2, m, 5);   -- technical 43 (< 60)
  AFD_PUR_SRC.quote_score(q3, n, 8); AFD_PUR_SRC.quote_score(q3, m, 9);   -- technical 83
  AFD_PUR_SRC.rfq_close(rfq); AFD_PUR_SRC.rfq_evaluate(rfq);
  chk('below minimum technical score is disqualified', status_of('AFD_PUR_QUOTATIONS', 'quote_id', q2, 'quote_status') = 'TECH_REJECTED',
      status_of('AFD_PUR_QUOTATIONS', 'quote_id', q2, 'quote_status'));
  chk('foreign-currency quote compared in base currency', status_of('AFD_PUR_QUOTATIONS', 'quote_id', q3, 'total_amount_base') = '4407',
      status_of('AFD_PUR_QUOTATIONS', 'quote_id', q3, 'total_amount_base'));
  chk('weighted score ranks the best value first', num('select rank_no from AFD_PUR_QUOTATIONS where quote_id = ' || q3) = 1,
      num('select weighted_score from AFD_PUR_QUOTATIONS where quote_id = ' || q1) || ' vs ' || num('select weighted_score from AFD_PUR_QUOTATIONS where quote_id = ' || q3));
  AFD_PUR_SRC.rfq_cancel(rfq, 'Test cancellation');
  chk('cancelled RFQ returns requisition line to open', status_of('AFD_PUR_REQ_LINES', 'req_line_id', prl2, 'line_status') = 'OPEN',
      status_of('AFD_PUR_REQ_LINES', 'req_line_id', prl2, 'line_status'));

  ---------------------------------------------------------------- reversals
  section('Cancellation and reversal');
  as_user('T_BUY');
  x := AFD_PUR.po_from_req_lines(co, s1, to_char(prl2), null, wh);
  chk('PO draft reserves requisition quantity', num('select ordered_qty from AFD_PUR_REQ_LINES where req_line_id = ' || prl2) = 10);
  AFD_PUR.po_cancel(x, 'Test cancel');
  chk('cancelled PO returns quantity to requisition', num('select ordered_qty from AFD_PUR_REQ_LINES where req_line_id = ' || prl2) = 0 and
      status_of('AFD_PUR_REQ_LINES', 'req_line_id', prl2, 'line_status') = 'OPEN');
  as_user('T_REQ'); AFD_PUR.req_cancel(pr4, 'No longer needed');
  chk('cancelled PR releases its reservation', budget_sum('PURCHASE_REQUISITION', pr4, 'RESERVED') = 0 and
      status_of('AFD_PUR_REQUISITIONS', 'req_id', pr4) = 'CANCELLED');
  as_user('T_RCV');
  AFD_PUR_RCV.landed_cost_cancel(lc, 'Wrong freight bill');
  chk('landed cost cancellation reverses allocation', status_of('AFD_PUR_LANDED_COSTS', 'landed_cost_id', lc) = 'CANCELLED' and
      num('select count(*) from AFD_INTEGRATION_EVENTS where source_doc_id = ' || lc || ' and source_doc_type = ''LANDED_COST''') >= 1);
  begin savepoint t; AFD_PUR_RCV.receipt_cancel(grn, 'try'); chk('receipt with returns/invoices cannot be cancelled', false);
  exception when others then rollback to t; chk('receipt with returns/invoices cannot be cancelled', sqlcode = -20000, sqlerrm); end;
  as_user('T_BUY'); AFD_PUR.contract_terminate(ctr, 'Supplier exit');
  chk('contract terminated', status_of('AFD_PUR_CONTRACTS', 'contract_id', ctr) = 'TERMINATED', status_of('AFD_PUR_CONTRACTS', 'contract_id', ctr));
  begin savepoint t; x := AFD_PUR.contract_release(ctr); chk('no release from terminated contract', false);
  exception when others then rollback to t; chk('no release from terminated contract', sqlcode = -20000, sqlerrm); end;
  as_user('T_SUP'); AFD_PUR.supplier_block(s2, 'Quality incidents');
  as_user('T_BUY');
  insert into AFD_PUR_ORDERS (company_id, supplier_id, currency_code, ship_to_warehouse_id) values (co, s2, 'AED', wh) returning po_id into x;
  insert into AFD_PUR_ORDER_LINES (po_id, company_id, line_no, item_id, description, unit_id, quantity, unit_price, cost_center_id, warehouse_id)
  values (x, co, 10, i_stk, 'Blocked supplier', u_ea, 1, 1, cc, wh);
  begin savepoint t; AFD_PUR.po_submit(x); chk('blocked supplier cannot receive orders', false);
  exception when others then rollback to t; chk('blocked supplier cannot receive orders', sqlcode = -20000, sqlerrm); end;

  ---------------------------------------------------------------- printing with Configuration document templates
  section('Document print templates');
  as_user('T_BUY');
  v := dbms_lob.substr(AFD_PUR_PRINT.html('PURCHASE_ORDER', po, 'en'), 4000, 1);
  chk('print uses the built-in layout when no template is active', v like '%data-template="built-in"%' and v like '%Purchase order%', substr(v, 1, 200));
  insert into AFD_CFG_DOCUMENT_TEMPLATES (company_id, template_code, template_type, template_name, language_code, version_no, use_company_branding,
                                          header_text, body_template, footer_text, status)
  values (co, 'T-PO', 'PURCHASE_ORDER', 'Test order layout', 'en', 1, 'Y', 'Version one {{doc_no}}', null, null, 'ACTIVE');
  insert into AFD_CFG_DOCUMENT_TEMPLATES (company_id, template_code, template_type, template_name, language_code, version_no, use_company_branding,
                                          header_text, body_template, footer_text, status)
  values (co, 'T-PO', 'PURCHASE_ORDER', 'Test order layout', 'en', 2, 'N',
          '## Order {{doc_no}}' || chr(10) || chr(10) || 'Dear {{supplier_name}} <script>alert(1)</script>',
          '{{details}}' || chr(10) || chr(10) || '{{lines}}' || chr(10) || chr(10) || '{{totals}}' || chr(10) || chr(10) || 'Unknown:[{{no_such_field}}]',
          'Regards, {{company}}', 'ACTIVE');
  insert into AFD_CFG_DOCUMENT_TEMPLATES (company_id, template_code, template_type, template_name, language_code, version_no, use_company_branding,
                                          header_text, status)
  values (co, 'T-PO', 'PURCHASE_ORDER', 'Test order layout (draft)', 'en', 3, 'Y', 'Draft version {{doc_no}}', 'DRAFT');
  insert into AFD_CFG_DOCUMENT_TEMPLATES (company_id, template_code, template_type, template_name, language_code, version_no, use_company_branding,
                                          header_text, status)
  values (co, 'T-PO-AR', 'PURCHASE_ORDER', 'Test order layout (Arabic)', 'ar', 1, 'Y', 'AR {{doc_no}}', 'ACTIVE');
  v := dbms_lob.substr(AFD_PUR_PRINT.html('PURCHASE_ORDER', po, 'en'), 4000, 1);
  chk('the highest active version of the language is used', v like '%data-template="T-PO v2 en"%' and v not like '%Draft version%', substr(v, 1, 200));
  chk('template text is escaped (no script element)', v like '%&lt;script&gt;alert(1)&lt;%' and lower(v) not like '%<script%');
  chk('template headings and placeholders are filled', v like '%<h2>Order %' and v like '%Regards, Purchase test company%');
  chk('unknown placeholders render empty', v like '%Unknown:[]%');
  chk('company branding follows the template setting', v not like '%af-print-doc__company%');
  chk('the line table is rendered inside the template', v like '%<table class="af-print-table">%');
  v := dbms_lob.substr(AFD_PUR_PRINT.html('PURCHASE_ORDER', po, 'ar-AE'), 4000, 1);
  chk('language fallback to the primary subtag (ar-AE -> ar)', v like '%data-template="T-PO-AR v1 ar"%', substr(v, 1, 200));
  v := dbms_lob.substr(AFD_PUR_PRINT.html('PURCHASE_ORDER', po, 'fr'), 4000, 1);
  chk('language without a template falls back to English', v like '%data-template="T-PO v2 en"%', substr(v, 1, 200));
  chk('template label names the template', AFD_PUR_PRINT.template_label('PURCHASE_ORDER', po, 'en') = 'Test order layout (T-PO, version 2, en)');
  declare dd AFD_PRINT.t_doc; rr AFD_PRINT.t_row;
  begin
    dd.company_id := co; dd.doc_type := 'PURCHASE_REQUISITION'; dd.title := 'Test <b>title</b>'; dd.doc_no := 'T-1'; dd.language := 'en';
    AFD_PRINT.field(dd, 'purpose', 'Purpose', '<img src=x onerror=alert(1)>');
    AFD_PRINT.col(dd, 'description', 'Description'); rr('description') := '"><svg onload=alert(1)>'; AFD_PRINT.add_row(dd, rr);
    v := dbms_lob.substr(AFD_PRINT.render(dd), 4000, 1);
    chk('document data is escaped in fields, lines and titles',
        v like '%&lt;img src=x onerror=alert(1)&gt;%' and v like '%&quot;&gt;&lt;svg onload=alert(1)&gt;%' and v like '%Test &lt;b&gt;title%'
        and lower(v) not like '%<img%' and lower(v) not like '%<svg%' and lower(v) not like '%<b>%', substr(v, 1, 300));
  end;
  update AFD_CFG_DOCUMENT_TEMPLATES set status = 'RETIRED' where company_id = co and template_code like 'T-PO%';
  v := dbms_lob.substr(AFD_PUR_PRINT.html('PURCHASE_ORDER', po, 'en'), 4000, 1);
  chk('retired templates are not used', v like '%data-template="built-in"%');
  for t in (select column_value dt from table(sys.odcivarchar2list('PURCHASE_REQUISITION', 'PURCHASE_ORDER', 'GOODS_RECEIPT', 'SUPPLIER_INVOICE'))) loop
    execute immediate 'select max(' || case t.dt when 'PURCHASE_REQUISITION' then 'req_id) from AFD_PUR_REQUISITIONS'
      when 'PURCHASE_ORDER' then 'po_id) from AFD_PUR_ORDERS' when 'GOODS_RECEIPT' then 'receipt_id) from AFD_PUR_RECEIPTS'
      else 'invoice_id) from AFD_PUR_INVOICES' end || ' where company_id = :1' into x using co;
    v := dbms_lob.substr(AFD_PUR_PRINT.html(t.dt, x), 4000, 1);
    chk('prints ' || lower(replace(t.dt, '_', ' ')), x is not null and v like '<article class="af-print-doc"%', t.dt || ' ' || x);
  end loop;
  begin v := dbms_lob.substr(AFD_PUR_PRINT.html('NO_SUCH_TYPE', po), 100, 1); chk('unsupported document types are refused', false);
  exception when others then chk('unsupported document types are refused', sqlcode = -20000, sqlerrm); end;
  as_user('T_OUT');
  begin v := dbms_lob.substr(AFD_PUR_PRINT.html('PURCHASE_ORDER', po), 100, 1); chk('another company''s document cannot be printed', false);
  exception when others then chk('another company''s document cannot be printed', sqlcode = -20100, sqlerrm); end;
  v := dbms_lob.substr(AFD_PUR_PRINT.page_html('PURCHASE_ORDER', po), 4000, 1);
  chk('the print page shows a message instead of another company''s document',
      v like '%not found or is not in your companies%' and v not like '%af-print-doc%', substr(v, 1, 200));
  as_user('T_BUY');

  ---------------------------------------------------------------- self-approval is limited to single-user evaluation
  section('Self-approval policy');
  as_user('T_ADM'); update AFD_PUR_SETTINGS set self_approval = 'Y' where company_id = co;
  as_user('T_APP1'); new_pr(x, m, 50, 200); AFD_PUR.req_submit(x);
  v := AFD_CORE.can_approve(task('PURCHASE_REQUISITION', x));
  chk('self-approval setting is ignored while other approvers exist', v = 'N', v);
  begin savepoint t; AFD_PUR.approval_decide(task('PURCHASE_REQUISITION', x), 'APPROVE', 'own'); chk('own document cannot be approved', false);
  exception when others then rollback to t;
    chk('own document cannot be approved', sqlcode = -20100 and sqlerrm like '%Segregation of duties%', sqlerrm); end;
  chk('self-approval not effective for a company with several approvers', not AFD_CORE.self_approval_effective(co, 'T_APP1'));
  as_user('AFERP_DEV_OWNER'); AFD_PUR.ensure_settings(co2);
  as_user('T_OUT'); update AFD_PUR_SETTINGS set self_approval = 'N' where company_id = co2;
  chk('self-approval off by setting even for a single user', not AFD_CORE.self_approval_effective(co2, 'T_OUT'));
  update AFD_PUR_SETTINGS set self_approval = 'Y' where company_id = co2;
  chk('self-approval effective only for a single-user company', AFD_CORE.self_approval_effective(co2, 'T_OUT'));
  grant_cap('T_OUT2', co2, 'APPROVER');
  chk('a second approver disables self-approval automatically', not AFD_CORE.self_approval_effective(co2, 'T_OUT'));
  chk('new company settings default to no self-approval',
      num('select count(*) from AFD_PUR_SETTINGS where company_id = ' || co || ' and self_approval = ''Y''') = 1
      and num('select count(*) from user_tab_columns where table_name = ''AFD_PUR_SETTINGS'' and column_name = ''SELF_APPROVAL'' and data_default_vc like ''%''''N''''%''') = 1);
  as_user('T_ADM'); update AFD_PUR_SETTINGS set self_approval = 'N' where company_id = co;
  as_user('T_BUY');

  ---------------------------------------------------------------- AI assistant interface (readiness only)
  section('AI assistant interface (no AI service connected)');
  as_user('T_BUY');
  chk('no AI service is connected', AFD_AI.assistant_status = 'NOT_CONNECTED');
  v := dbms_lob.substr(AFD_AI.catalog_json('PURCHASE'), 4000, 1);
  chk('catalog lists only tools the user may call', v like '%PUR_DOCUMENT_SUMMARY%' and v not like '%PUR_OPEN_APPROVALS%', substr(v, 1, 200));
  select nvl(max(call_id), 0) into m from AFD_AI_CALL_LOG;
  v := dbms_lob.substr(AFD_AI.invoke('PUR_DOCUMENT_SUMMARY', co, '{"doc_type":"PURCHASE_ORDER","doc_id":' || po || '}'), 4000, 1);
  chk('read tool returns the document summary', json_value(v, '$.outcome') = 'OK' and v like '%"part":"header"%' and v like '%"part":"line"%', substr(v, 1, 200));
  v := dbms_lob.substr(AFD_AI.invoke('PUR_SUPPLIER_OVERVIEW', co, '{"supplier_id":' || s1 || '}'), 4000, 1);
  chk('supplier overview excludes bank and contact details', json_value(v, '$.outcome') = 'OK' and lower(v) not like '%bank%'
      and lower(v) not like '%email%' and lower(v) not like '%phone%', substr(v, 1, 200));
  v := dbms_lob.substr(AFD_AI.invoke('PUR_SPEND_SUMMARY', co, '{"days":365}'), 4000, 1);
  chk('spend summary runs', json_value(v, '$.outcome') = 'OK', substr(v, 1, 200));
  v := dbms_lob.substr(AFD_AI.invoke('PUR_OVERDUE_DELIVERIES', co), 4000, 1);
  chk('overdue deliveries runs', json_value(v, '$.outcome') = 'OK', substr(v, 1, 200));
  v := dbms_lob.substr(AFD_AI.invoke('PUR_OPEN_APPROVALS', co), 4000, 1);
  chk('tool needing another capability is denied', json_value(v, '$.outcome') = 'DENIED', substr(v, 1, 200));
  v := dbms_lob.substr(AFD_AI.invoke('NO_SUCH_TOOL', co), 4000, 1);
  chk('unknown tool is refused', json_value(v, '$.outcome') = 'UNKNOWN_TOOL', substr(v, 1, 200));
  v := dbms_lob.substr(AFD_AI.invoke('PUR_SPEND_SUMMARY', co, '{"days":5000}'), 4000, 1);
  chk('out-of-range argument is refused', json_value(v, '$.outcome') = 'INVALID_INPUT', substr(v, 1, 200));
  v := dbms_lob.substr(AFD_AI.invoke('PUR_SPEND_SUMMARY', co, '{"sql":"select 1"}'), 4000, 1);
  chk('unknown argument is refused', json_value(v, '$.outcome') = 'INVALID_INPUT', substr(v, 1, 200));
  v := dbms_lob.substr(AFD_AI.invoke('PUR_SPEND_SUMMARY', co, 'not json'), 4000, 1);
  chk('non-JSON arguments are refused', json_value(v, '$.outcome') = 'INVALID_INPUT', substr(v, 1, 200));
  v := dbms_lob.substr(AFD_AI.invoke('PUR_SPEND_SUMMARY', co, '{}', 'ASSISTANT'), 4000, 1);
  chk('assistant channel is closed while no AI service is connected', json_value(v, '$.outcome') = 'NOT_ALLOWED', substr(v, 1, 200));
  as_user('T_OUT');
  v := dbms_lob.substr(AFD_AI.invoke('PUR_DOCUMENT_SUMMARY', co, '{"doc_type":"PURCHASE_ORDER","doc_id":' || po || '}'), 4000, 1);
  chk('another company''s data is denied', json_value(v, '$.outcome') = 'DENIED' and v not like '%"part"%', substr(v, 1, 200));
  v := dbms_lob.substr(AFD_AI.invoke('PUR_DOCUMENT_SUMMARY', co2, '{"doc_type":"PURCHASE_ORDER","doc_id":' || po || '}'), 4000, 1);
  chk('a document cannot be read through the user''s own company', json_value(v, '$.outcome') = 'DENIED' and v not like '%"part"%', substr(v, 1, 200));
  AFD_CORE.set_test_user(null);
  update AFD_AI_TOOLS set status = 'DISABLED' where tool_code = 'PUR_SPEND_SUMMARY';
  as_user('T_BUY');
  v := dbms_lob.substr(AFD_AI.invoke('PUR_SPEND_SUMMARY', co), 4000, 1);
  chk('disabled tools do not run', json_value(v, '$.outcome') = 'DISABLED', substr(v, 1, 200));
  AFD_CORE.set_test_user(null);
  update AFD_AI_TOOLS set status = 'ENABLED' where tool_code = 'PUR_SPEND_SUMMARY';
  as_user('T_ADM');
  begin savepoint t; update AFD_AI_TOOLS set access_mode = 'WRITE' where tool_code = 'PUR_SPEND_SUMMARY';
    chk('application users cannot change the tool catalog', false);
  exception when others then rollback to t; chk('application users cannot change the tool catalog', sqlcode = -20100, sqlerrm); end;
  begin savepoint t; delete from AFD_AI_CALL_LOG where call_id > m; chk('the AI call log cannot be deleted', false);
  exception when others then rollback to t; chk('the AI call log cannot be deleted', sqlcode = -20100, sqlerrm); end;
  chk('every call is logged with its outcome',
      num('select count(*) from AFD_AI_CALL_LOG where call_id > ' || m) = 13
      and num('select count(distinct outcome) from AFD_AI_CALL_LOG where call_id > ' || m) = 6);
  chk('the call log holds metadata only (no input or result columns)',
      num('select count(*) from user_tab_columns where table_name = ''AFD_AI_CALL_LOG'' and data_type in (''CLOB'',''BLOB'',''JSON'')') = 0);
  chk('the AI interface makes no outbound calls (no HTTP, TCP, mail or cloud APIs in its code)',
      num('select count(*) from user_source where name in (''AFD_AI'',''AFD_PUR_AI'') and regexp_like(upper(text), '
          || '''UTL_HTTP|UTL_TCP|UTL_SMTP|APEX_WEB_SERVICE|DBMS_CLOUD|APEX_AI|DBMS_VECTOR|DBMS_AI'')') = 0);
  as_user('T_BUY');

  ---------------------------------------------------------------- integration, audit, history
  section('Integration, audit and history');
  AFD_CORE.emit(co, 'FINANCE', 'TEST_EVENT', 'TEST', 1, 'T-1', 'T-IDEMP-1', '{"a":1}');
  AFD_CORE.emit(co, 'FINANCE', 'TEST_EVENT', 'TEST', 1, 'T-1', 'T-IDEMP-1', '{"a":1}');
  chk('integration events are idempotent', num('select count(*) from AFD_INTEGRATION_EVENTS where idempotency_key = ''T-IDEMP-1''') = 1);
  chk('audit trail captured PO changes', num('select count(*) from AFD_AUDIT_TRAIL where table_name = ''AFD_PUR_ORDERS'' and row_pk = ''' || po || '''') >= 3);
  chk('document history captured', num('select count(*) from AFD_DOC_HISTORY where doc_type = ''PURCHASE_ORDER'' and doc_id = ' || po) >= 3);
  as_user('T_OUT');
  chk('views isolate other companies (PO)', num('select count(*) from AFD_PUR_PO_V where company_id = ' || co) = 0);
  chk('views isolate other companies (inbox)', num('select count(*) from AFD_APPROVAL_INBOX_V where company_id = ' || co) = 0);

  ---------------------------------------------------------------- direct table writes (forms) and tenant boundary
  section('Row-level company authorization');
  begin savepoint t; insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id) values (co, 'T-X1', 'Cross-tenant item', 'STOCK', u_ea);
    chk('other company admin cannot write this company''s masters', false);
  exception when others then rollback to t; chk('other company admin cannot write this company''s masters', sqlcode = -20100, sqlerrm); end;
  begin savepoint t; update AFD_PUR_ORDERS set notes = 'x' where po_id = po;
    chk('other company user cannot update this company''s order', false);
  exception when others then rollback to t; chk('other company user cannot update this company''s order', sqlcode = -20100, sqlerrm); end;
  as_user('T_BUY');
  begin savepoint t; insert into AFD_COST_CENTERS (company_id, cost_center_code, cost_center_name) values (co, 'T-CCX', 'Buyer cost centre');
    chk('setup masters need the administrator capability', false);
  exception when others then rollback to t; chk('setup masters need the administrator capability', sqlcode = -20100, sqlerrm); end;
  begin savepoint t; grant_cap('T_BUY', co, 'ADMIN'); chk('users cannot grant themselves access', false);
  exception when others then rollback to t; chk('users cannot grant themselves access', sqlcode = -20100, sqlerrm); end;
  begin savepoint t; update AFD_PUR_ORDERS set company_id = co2 where po_id = po; chk('records cannot move to another company', false);
  exception when others then rollback to t; chk('records cannot move to another company', sqlcode = -20100, sqlerrm); end;
  begin savepoint t; insert into AFD_PUR_PRICE_LISTS (company_id, supplier_id, price_list_code, currency_code, valid_from)
    values (co, s1, 'T-PLX', 'AED', trunc(sysdate)); rollback to t; chk('buyers maintain price lists', true);
  exception when others then rollback to t; chk('buyers maintain price lists', false, sqlerrm); end;
  as_user('T_ADM');
  begin savepoint t; grant_cap('T_NEW', co, 'VIEWER'); insert into AFD_PROJECTS (company_id, project_code, project_name) values (co, 'T-PX', 'Admin project');
    rollback to t; chk('administrators grant access and maintain masters', true);
  exception when others then rollback to t; chk('administrators grant access and maintain masters', false, sqlerrm); end;

  ---------------------------------------------------------------- done
  AFD_CORE.set_test_user(null);
  rollback to suite_start;
  rollback;

  ---------------------------------------------------------------- installer context
  -- Runs after the rollback: creating an APEX session below cannot keep any test data.
  section('Installer context (SQL*Plus, SQLcl and SQL Workshop) and application sessions');
  chk('a database session without APEX is installer context', AFD_CORE.installer_context and AFD_CORE.is_installer);
  AFD_CORE.set_test_user('T_CTX');
  chk('a test user acts as an application user, not as the installer', AFD_CORE.app_user = 'T_CTX' and not AFD_CORE.is_installer);
  begin
    insert into AFD_AI_TOOLS (tool_code, module_code, tool_name, description, access_mode, required_capability, status)
    values ('T_CTX_TOOL', 'PURCHASE', 'x', 'x', 'READ', 'VIEWER', 'DISABLED');
    rollback; chk('a test user cannot change installer-only data', false);
  exception when others then rollback; chk('a test user cannot change installer-only data', sqlcode = -20100, sqlerrm); end;
  select min(application_id) into x from apex_application_pages where page_id = 30000;
  if x is null then
    dbms_output.put_line('INFO no application with Purchase pages in this workspace; application-session checks skipped');
  elsif sys_context('APEX$SESSION', 'APP_SESSION') is not null then
    -- SQL Workshop runs the script inside its own APEX session; APEX refuses a nested application session there.
    dbms_output.put_line('INFO running inside an APEX session (SQL Workshop); application-session checks skipped (run them in SQL*Plus or SQLcl)');
  else
    -- An application request that reuses this database connection must not see the test user.
    apex_session.create_session(p_app_id => x, p_page_id => 1, p_username => 'T_APP_USER');
    chk('an application session is never installer context', not AFD_CORE.installer_context and not AFD_CORE.is_installer,
        'app ' || sys_context('APEX$SESSION','APP_ID'));
    chk('a test user set outside the application session does not apply inside it', AFD_CORE.app_user = 'T_APP_USER', AFD_CORE.app_user);
    begin AFD_CORE.set_test_user('AFERP_DEV_OWNER'); chk('an application session cannot switch to another user', false);
    exception when others then chk('an application session cannot switch to another user', sqlcode = -20100, sqlerrm); end;
    chk('the refused switch changed nothing', AFD_CORE.app_user = 'T_APP_USER', AFD_CORE.app_user);
    begin
      insert into AFD_AI_TOOLS (tool_code, module_code, tool_name, description, access_mode, required_capability, status)
      values ('T_CTX_TOOL', 'PURCHASE', 'x', 'x', 'READ', 'VIEWER', 'DISABLED');
      rollback; chk('an application session cannot change installer-only data', false);
    exception when others then rollback; chk('an application session cannot change installer-only data', sqlcode = -20100, sqlerrm); end;
    begin
      update AFD_AI_CALL_LOG set outcome = outcome where rownum = 1;  -- statement trigger fires even for zero rows
      rollback; chk('an application session cannot change the AI call log', false);
    exception when others then rollback; chk('an application session cannot change the AI call log', sqlcode = -20100, sqlerrm); end;
    apex_session.delete_session(p_session_id => to_number(sys_context('APEX$SESSION','APP_SESSION')));
    chk('back in the database session the test user applies again', AFD_CORE.app_user = 'T_CTX', AFD_CORE.app_user);
  end if;
  AFD_CORE.set_test_user(null);
  chk('after reset the installer context is restored', AFD_CORE.is_installer);
  rollback;

  dbms_output.put_line('SUMMARY: ' || g_pass || ' passed, ' || g_fail || ' failed (all test data rolled back)');
exception when others then
  dbms_output.put_line('ABORTED in section [' || g_section || ']: ' || sqlerrm);
  dbms_output.put_line(dbms_utility.format_error_backtrace);
  AFD_CORE.set_test_user(null);
  rollback;
  dbms_output.put_line('SUMMARY: ' || g_pass || ' passed, ' || g_fail || ' failed, suite ABORTED');
end;
/
