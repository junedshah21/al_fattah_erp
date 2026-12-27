-- LOCAL QA FIXTURE ONLY (never part of the installation package).
-- Extends the Purchase isolation fixture (purchase_isolation_fixture.sql: companies AFPQAN / AFPQAS, users
-- QA_NORTH / QA_SOUTH) for the browser Sales isolation test (t_sales_isolation.js):
--   AFPQAN (AE): QA_NORTH is a restricted sales representative (SALES_REP only; representative access restricted).
--                Two active customers: QAN-MINE assigned to QA_NORTH's representative, QAN-OTHER to another one,
--                and one draft order of QAN-OTHER that QA_NORTH must not see.
--   QA_FIXTURE (no APEX account) approves the fixture customers; the submitter may not approve its own submission.
--   AFPQAS (IN): QA_SOUTH is Sales administrator. One active customer and one quotation submitted by QA_SOUTH that
--                waits for approval (self-approval stays off, so QA_SOUTH cannot approve it).
-- Synthetic names, tax numbers and addresses only. Re-running changes nothing.
set serveroutput on
declare
  n number;
  procedure grant_cap(u varchar2, co number, cap varchar2) is
  begin
    insert into AFD_SEC_USER_ACCESS (user_name, company_id, module_code, capability)
    select u, co, 'SALES', cap from dual
     where not exists (select 1 from AFD_SEC_USER_ACCESS where user_name = u and company_id = co and module_code = 'SALES' and capability = cap);
  end;
  function company_id(p_code varchar2) return number is co number;
  begin
    select max(company_id) into co from AFD_SAAS_COMPANIES where company_code = p_code;
    if co is null then raise_application_error(-20000, 'Run purchase_isolation_fixture.sql first.'); end if;
    return co;
  end;
  function rep(co number, p_code varchar2, p_name varchar2, p_user varchar2) return number is r number;
  begin
    insert into AFD_SAL_REPS (company_id, rep_code, rep_name, user_name) values (co, p_code, p_name, p_user) returning rep_id into r;
    return r;
  end;
  function customer(co number, p_name varchar2, p_cty varchar2, p_state varchar2, p_reg varchar2, p_gstin varchar2, p_cur varchar2,
                    p_rep number) return number is c number;
  begin
    insert into AFD_SAL_CUSTOMERS (company_id, legal_name, customer_type, country_code, state_code, gst_reg_type, gstin, currency_code,
                                   credit_limit, credit_days, risk_class, rep_id)
    values (co, p_name, 'DOMESTIC', p_cty, p_state, p_reg, p_gstin, p_cur, 100000, 30, 'LOW', p_rep) returning customer_id into c;
    insert into AFD_SAL_CUST_ADDRESSES (company_id, customer_id, address_type, address_name, address_line1, city_name, state_code,
                                        country_code, gstin, is_default)
    values (co, c, 'BOTH', 'Main (synthetic)', '1 Synthetic Road', 'Test city', p_state, p_cty, p_gstin, 'Y');
    AFD_SAL.customer_submit(c);
    -- approved by a separate synthetic approver (segregation of duties: the submitter cannot approve)
    AFD_CORE.set_test_user('QA_FIXTURE');
    for t in (select task_id from AFD_APPROVAL_TASKS where doc_type = 'CUSTOMER' and doc_id = c and status = 'PENDING' order by level_no) loop
      AFD_SAL_DOC.approval_decide(t.task_id, 'APPROVE', 'QA fixture');
    end loop;
    AFD_CORE.set_test_user('AFERP_DEV_OWNER');
    return c;
  end;
  procedure north is
    co number := company_id('AFPQAN'); r_me number; r_other number; c_mine number; c_other number; o number;
  begin
    select count(*) into n from AFD_SAL_REPS where company_id = co and rep_code = 'QAN-REP';
    if n > 0 then return; end if;
    AFD_CORE.set_test_user('AFERP_DEV_OWNER');
    AFD_SAL.ensure_settings(co);
    update AFD_SAL_SETTINGS set restrict_rep_access = 'Y', self_approval = 'N' where company_id = co;
    grant_cap('QA_NORTH', co, 'SALES_REP');
    grant_cap('QA_FIXTURE', co, 'APPROVER');
    r_me := rep(co, 'QAN-REP', 'QA North representative (synthetic)', 'QA_NORTH');
    r_other := rep(co, 'QAN-OTH', 'Other representative (synthetic)', null);
    c_mine := customer(co, 'QAN-MINE Customer (synthetic)', 'AE', null, 'OVERSEAS', null, 'AED', r_me);
    c_other := customer(co, 'QAN-OTHER Customer (synthetic)', 'AE', null, 'OVERSEAS', null, 'AED', r_other);
    o := AFD_SAL_DOC.order_create(co, c_other, 'DIRECT', 'QAN-OTHER-PO');
    AFD_CORE.set_test_user(null);
  end;
  procedure south is
    co number := company_id('AFPQAS'); r number; c number; q number; it number; u_ea number; g varchar2(15); g_co varchar2(15);
  begin
    select count(*) into n from AFD_SAL_REPS where company_id = co and rep_code = 'QAS-REP';
    if n > 0 then return; end if;
    AFD_CORE.set_test_user('AFERP_DEV_OWNER');
    AFD_SAL.ensure_settings(co);
    g_co := '27QASCO0001Q1Z'; g_co := g_co || AFD_SAL.gstin_check_char(g_co);
    g := '27QASCU0002Q1Z'; g := g || AFD_SAL.gstin_check_char(g);
    update AFD_SAL_SETTINGS set self_approval = 'N', quote_approval = 'ALWAYS', company_gstin = g_co, company_state_code = '27'
     where company_id = co;
    grant_cap('QA_SOUTH', co, 'ADMIN');
    grant_cap('QA_FIXTURE', co, 'APPROVER');
    r := rep(co, 'QAS-REP', 'QA South representative (synthetic)', 'QA_SOUTH');
    c := customer(co, 'QAS-CUST Customer (synthetic)', 'IN', '27', 'REGULAR', g, 'INR', r);
    select unit_id into u_ea from AFD_CFG_UNITS where unit_code = 'EA';
    select max(item_id) into it from AFD_ITEMS where company_id = co and item_code = 'QAS-ITEM';
    AFD_CORE.set_test_user('QA_SOUTH');
    q := AFD_SAL_DOC.quote_create(co, c, null, 'QAS-RFQ');
    insert into AFD_SAL_QUOTE_LINES (company_id, quote_id, line_no, item_id, unit_id, quantity, unit_price, price_source)
    values (co, q, 1, it, u_ea, 2, 500, 'MANUAL');
    AFD_SAL_DOC.quote_recalc(q);
    AFD_SAL_DOC.quote_submit(q);
    AFD_CORE.set_test_user(null);
  end;
begin
  north;
  south;
  commit;
  for r in (select c.company_code,
                   (select count(*) from AFD_SAL_CUSTOMERS x where x.company_id = c.company_id and x.lifecycle_status = 'ACTIVE') customers,
                   (select count(*) from AFD_SAL_ORDERS x where x.company_id = c.company_id) orders,
                   (select listagg(doc_status, ',') within group (order by quote_id) from AFD_SAL_QUOTES x where x.company_id = c.company_id) quotes
              from AFD_SAAS_COMPANIES c where c.company_code in ('AFPQAN', 'AFPQAS') order by 1) loop
    dbms_output.put_line('FIXTURE ' || r.company_code || ' active customers=' || r.customers || ' orders=' || r.orders || ' quotations=' || r.quotes);
  end loop;
exception when others then
  AFD_CORE.set_test_user(null);
  rollback;
  raise;
end;
/
