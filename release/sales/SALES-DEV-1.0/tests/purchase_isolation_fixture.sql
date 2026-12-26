-- LOCAL QA FIXTURE ONLY (never part of the installation package).
-- Two synthetic companies, each administered by one synthetic user, for the browser company-isolation test
-- (t_purchase_isolation.js):
--   AFPQAN  "QA North Trading (synthetic)"  -> user QA_NORTH (ADMIN)
--   AFPQAS  "QA South Industries (synthetic)" -> user QA_SOUTH (ADMIN)
-- Each company gets the minimum masters and one submitted requisition raised by its own user.
-- Self-approval keeps its default (N) so the owner of the requisition cannot approve it.
-- Re-running changes nothing. The APEX accounts are created separately by the test runner.
declare
  procedure company(p_code varchar2, p_name varchar2, p_country varchar2, p_ccy varchar2, p_user varchar2, p_item varchar2) is
    co number; br number; cc number; wh number; it number; tx number; fy number; pr number; n number;
    u_ea number;
  begin
    select max(company_id) into co from AFD_SAAS_COMPANIES where company_code = p_code;
    if co is not null then return; end if;
    AFD_CORE.set_test_user('AFERP_DEV_OWNER');
    insert into AFD_SAAS_COMPANIES (company_code, legal_name, country_code, base_currency, fy_start_month)
    values (p_code, p_name, p_country, p_ccy, 1) returning company_id into co;
    insert into AFD_SAAS_BRANCHES (company_id, branch_code, branch_name, branch_type, country_code, is_head_office)
    values (co, 'HQ', 'Head office (synthetic)', 'OFFICE', p_country, 'Y') returning branch_id into br;
    insert into AFD_CFG_FINANCIAL_YEARS (company_id, fy_code, fy_name, start_date, end_date, status)
    values (co, 'FY' || to_char(sysdate, 'YYYY'), 'Financial year ' || to_char(sysdate, 'YYYY'), trunc(sysdate, 'YYYY'),
            add_months(trunc(sysdate, 'YYYY'), 12) - 1, 'OPEN') returning fy_id into fy;
    insert into AFD_CFG_FINANCIAL_YEARS (company_id, fy_code, fy_name, start_date, end_date, status)
    values (co, 'FY' || (to_number(to_char(sysdate, 'YYYY')) + 1), 'Next financial year', add_months(trunc(sysdate, 'YYYY'), 12),
            add_months(trunc(sysdate, 'YYYY'), 24) - 1, 'OPEN');
    insert into AFD_CFG_TAX_CODES (company_id, country_code, tax_code, tax_name, tax_type, tax_rate, effective_from)
    values (co, p_country, 'QA-TAX0', 'Zero rate (synthetic)', 'VAT', 0, trunc(sysdate) - 365) returning tax_id into tx;
    AFD_PUR.ensure_settings(co);
    insert into AFD_COST_CENTERS (company_id, cost_center_code, cost_center_name) values (co, 'CC-QA', 'QA cost centre') returning cost_center_id into cc;
    insert into AFD_BUDGETS (company_id, fy_id, budget_code, cost_center_id, currency_code, budget_amount, control_mode)
    values (co, fy, 'B-QA', cc, p_ccy, 1000000, 'ADVISORY');
    insert into AFD_WAREHOUSES (company_id, branch_id, warehouse_code, warehouse_name) values (co, br, 'WH-QA', 'QA warehouse') returning warehouse_id into wh;
    select unit_id into u_ea from AFD_CFG_UNITS where unit_code = 'EA';
    insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id, default_tax_id)
    values (co, p_item, p_name || ' item', 'NON_STOCK', u_ea, tx) returning item_id into it;
    insert into AFD_SEC_USER_ACCESS (user_name, company_id, capability) values (p_user, co, 'ADMIN');
    -- One submitted requisition raised by the company's own user.
    AFD_CORE.set_test_user(p_user);
    insert into AFD_PUR_REQUISITIONS (company_id, branch_id, cost_center_id, purpose, currency_code, need_by_date, requester)
    values (co, br, cc, 'Isolation test requisition of ' || p_code, p_ccy, trunc(sysdate) + 14, p_user) returning req_id into pr;
    insert into AFD_PUR_REQ_LINES (req_id, company_id, line_no, item_id, description, unit_id, quantity, est_unit_price, warehouse_id)
    values (pr, co, 10, it, 'Isolation test line', u_ea, 2, 100, wh);
    AFD_PUR.req_submit(pr);
    AFD_CORE.set_test_user(null);
    select count(*) into n from AFD_PUR_SETTINGS where company_id = co and self_approval = 'N';
    if n <> 1 then raise_application_error(-20000, 'Self-approval must default to N.'); end if;
  end;
begin
  company('AFPQAN', 'QA North Trading (synthetic)', 'AE', 'AED', 'QA_NORTH', 'QAN-ITEM');
  company('AFPQAS', 'QA South Industries (synthetic)', 'IN', 'INR', 'QA_SOUTH', 'QAS-ITEM');
  commit;
  for r in (select c.company_code, c.company_id, (select count(*) from AFD_PUR_REQUISITIONS q where q.company_id = c.company_id) reqs
              from AFD_SAAS_COMPANIES c where c.company_code in ('AFPQAN', 'AFPQAS') order by 1) loop
    dbms_output.put_line('FIXTURE ' || r.company_code || ' id=' || r.company_id || ' requisitions=' || r.reqs);
  end loop;
exception when others then
  AFD_CORE.set_test_user(null);
  rollback;
  raise;
end;
/
