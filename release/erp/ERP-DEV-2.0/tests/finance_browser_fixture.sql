-- LOCAL QA FIXTURE ONLY (never part of the installation package).
-- Creates a new synthetic company AFFQA<ddhh24miss> (INR, financial year around today) on every run, for the Finance
-- browser tests (t_finance_flow.js, t_finance_crawl.js); pass the printed code to the test as AF_FIN_CO. Posted
-- accounting cannot be deleted, so each run starts from a fresh company. Finance stays in SETUP: the browser test
-- applies the chart of accounts, saves the settings and activates Finance through the pages. The development owner gets every Finance capability in AFFQA only, and
-- VIEWER in the companies that already have business events for Finance (to see the integration monitor; nothing is
-- posted there). Synthetic names only.
set serveroutput on
declare
  co number; term number; n number; l_code varchar2(30) := 'AFFQA' || to_char(sysdate, 'DDHH24MISS');
  procedure grant_cap(u varchar2, p_co number, cap varchar2) is
  begin
    insert into AFD_SEC_USER_ACCESS (user_name, company_id, module_code, capability)
    select u, p_co, 'FINANCE', cap from dual
     where not exists (select 1 from AFD_SEC_USER_ACCESS where user_name = u and company_id = p_co and module_code = 'FINANCE' and capability = cap);
  end;
begin
  begin
    insert into AFD_SAAS_COMPANIES (company_code, legal_name, country_code, state_name, base_currency, fy_start_month)
    values (l_code, 'Finance QA Trading ' || substr(l_code, 6) || ' (synthetic)', 'IN', 'Maharashtra', 'INR', 4) returning company_id into co;
    insert into AFD_CFG_FINANCIAL_YEARS (company_id, fy_code, fy_name, start_date, end_date, status)
    values (co, l_code || '-FY', 'QA year', add_months(trunc(sysdate, 'MM'), -6), add_months(trunc(sysdate, 'MM'), 6) - 1, 'OPEN');
    insert into AFD_PAYMENT_TERMS (company_id, term_code, term_name, net_days) values (co, l_code || '-N30', 'Net 30', 30) returning term_id into term;
    insert into AFD_PUR_SUPPLIERS (company_id, legal_name, supplier_type, country_code, tax_registration_no, currency_code, payment_term_id)
    values (co, 'QA Office Supplies (synthetic)', 'GOODS', 'IN', l_code || '-S1', 'INR', term);
    insert into AFD_SAL_CUSTOMERS (company_id, legal_name, customer_type, country_code, state_code, gst_reg_type, currency_code,
                                   payment_term_id, credit_limit, credit_days, risk_class)
    values (co, 'QA Retail Customer (synthetic)', 'DOMESTIC', 'IN', '27', 'UNREGISTERED', 'INR', term, 500000, 30, 'LOW');
  end;
  for c in (select column_value cap from table(sys.odcivarchar2list('VIEWER','ACCOUNTANT','CASHIER','AR_CLERK','APPROVER','FIN_CONTROLLER','ADMIN'))) loop
    grant_cap('AFERP_DEV_OWNER', co, c.cap);
  end loop;
  for x in (select distinct company_id from AFD_INTEGRATION_EVENTS where target_module = 'FINANCE') loop
    grant_cap('AFERP_DEV_OWNER', x.company_id, 'VIEWER');
  end loop;
  commit;
  select count(*) into n from AFD_SEC_USER_ACCESS where user_name = 'AFERP_DEV_OWNER' and module_code = 'FINANCE';
  dbms_output.put_line('FIXTURE OK AF_FIN_CO=' || l_code || ' company ' || co || ', Finance access rows ' || n);
end;
/
