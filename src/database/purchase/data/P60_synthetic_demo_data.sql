-- OPTIONAL synthetic demonstration data for the Purchase development edition.
-- Creates one clearly labelled fictional company (code AFPDEMO) and walks real documents
-- through the Purchase APIs. Runs once: skipped when AFPDEMO already exists.
-- All names are fictional; exchange rates are illustrative and marked as synthetic.
declare
  n number;
  co number; br number; dept number; cc_ops number; cc_it number; prj number; wh number; loc number;
  fy number; t_net30 number; t_adv number; acc_exp number; acc_inv number; cat_it number; cat_raw number; cat_svc number;
  u_ea number; u_kg number; u_hr number; u_box number; tax5 number; tax0 number;
  i_laptop number; i_steel number; i_clean number; i_paper number;
  s_a number; s_b number; s_c number; s_d number;
  pr number; po number; po2 number; grn number; inv number; wf number;
  function unit(c varchar2) return number is r number; begin select unit_id into r from AFD_CFG_UNITS where unit_code = c; return r; end;
  procedure approve_all(p_doc_type varchar2, p_doc_id number) is
  begin
    for t in (select task_id from AFD_APPROVAL_TASKS where doc_type = p_doc_type and doc_id = p_doc_id and status in ('PENDING','WAITING') order by level_no) loop
      AFD_PUR.approval_decide(t.task_id, 'APPROVE', 'Synthetic demo approval');
    end loop;
  end;
begin
  select count(*) into n from AFD_SAAS_COMPANIES where company_code = 'AFPDEMO';
  if n > 0 then dbms_output.put_line('Synthetic demo company already present; nothing loaded.'); return; end if;
  AFD_CORE.set_test_user('AFERP_DEV_OWNER');

  insert into AFD_SAAS_COMPANIES (company_code, legal_name, trading_name, company_type, country_code, city_name, base_currency, fy_start_month, time_zone)
  values ('AFPDEMO', 'Purchase Demo Trading LLC (synthetic)', 'Purchase Demo (synthetic)', 'LLC', 'AE', 'Dubai', 'AED', 1, null)
  returning company_id into co;
  insert into AFD_SAAS_BRANCHES (company_id, branch_code, branch_name, branch_type, country_code, city_name, is_head_office)
  values (co, 'HQ', 'Head office (synthetic)', 'OFFICE', 'AE', 'Dubai', 'Y') returning branch_id into br;
  insert into AFD_SAAS_DEPARTMENTS (company_id, branch_id, department_code, department_name)
  values (co, br, 'OPS', 'Operations') returning department_id into dept;
  insert into AFD_CFG_FINANCIAL_YEARS (company_id, fy_code, fy_name, start_date, end_date, status)
  values (co, 'FY2026', 'Financial year 2026', date '2026-01-01', date '2026-12-31', 'OPEN') returning fy_id into fy;
  insert into AFD_CFG_FINANCIAL_YEARS (company_id, fy_code, fy_name, start_date, end_date, status)
  values (co, 'FY2027', 'Financial year 2027', date '2027-01-01', date '2027-12-31', 'OPEN');
  insert into AFD_CFG_EXCHANGE_RATES (company_id, from_currency, to_currency, effective_date, exchange_rate, rate_type, rate_source)
  select co, f, 'AED', date '2026-01-01', r, 'SPOT', 'Synthetic demo rate (not market data)' from (
    select 'USD' f, 3.6725 r from dual union all select 'EUR', 4.0000 from dual union all select 'INR', 0.0440 from dual);
  insert into AFD_CFG_TAX_CODES (company_id, country_code, tax_code, tax_name, tax_type, tax_rate, effective_from)
  values (co, 'AE', 'VAT-STD', 'Standard-rated input VAT', 'VAT', 5, date '2026-01-01') returning tax_id into tax5;
  insert into AFD_CFG_TAX_CODES (company_id, country_code, tax_code, tax_name, tax_type, tax_rate, effective_from)
  values (co, 'AE', 'VAT-ZERO', 'Zero-rated / out of scope', 'VAT', 0, date '2026-01-01') returning tax_id into tax0;

  AFD_PUR.ensure_settings(co);
  -- Single-account development edition: the one owner account must be able to approve.
  update AFD_PUR_SETTINGS set self_approval = 'Y', price_tolerance_pct = 2, amount_tolerance = 1, over_receipt_pct = 5
   where company_id = co;

  insert into AFD_ACCOUNT_REFS (company_id, account_code, account_name, account_class) values (co, '5100', 'Operating expenses', 'EXPENSE') returning account_ref_id into acc_exp;
  insert into AFD_ACCOUNT_REFS (company_id, account_code, account_name, account_class) values (co, '1300', 'Inventory', 'INVENTORY') returning account_ref_id into acc_inv;
  insert into AFD_ACCOUNT_REFS (company_id, account_code, account_name, account_class) values (co, '2150', 'Goods received not invoiced', 'GRNI');
  insert into AFD_COST_CENTERS (company_id, cost_center_code, cost_center_name, department_id) values (co, 'CC-OPS', 'Operations', dept) returning cost_center_id into cc_ops;
  insert into AFD_COST_CENTERS (company_id, cost_center_code, cost_center_name) values (co, 'CC-IT', 'Information technology') returning cost_center_id into cc_it;
  insert into AFD_PROJECTS (company_id, project_code, project_name, start_date) values (co, 'PRJ-WH2', 'Second warehouse fit-out', date '2026-06-01') returning project_id into prj;
  insert into AFD_PURCHASING_ORGS (company_id, org_code, org_name, branch_id) values (co, 'PORG-HQ', 'Central procurement', br);
  insert into AFD_WAREHOUSES (company_id, branch_id, warehouse_code, warehouse_name, country_code, city_name)
  values (co, br, 'WH-MAIN', 'Main warehouse (synthetic)', 'AE', 'Dubai') returning warehouse_id into wh;
  insert into AFD_STORAGE_LOCATIONS (company_id, warehouse_id, location_code, location_name) values (co, wh, 'A-01', 'Aisle A bin 01') returning location_id into loc;
  insert into AFD_WAREHOUSES (company_id, branch_id, warehouse_code, warehouse_name, warehouse_type) values (co, br, 'WH-QA', 'Quarantine', 'QUARANTINE');
  insert into AFD_PAYMENT_TERMS (company_id, term_code, term_name, net_days) values (co, 'NET30', 'Net 30 days', 30) returning term_id into t_net30;
  insert into AFD_PAYMENT_TERMS (company_id, term_code, term_name, net_days, advance_pct) values (co, 'ADV20-N45', '20% advance, balance net 45', 45, 20) returning term_id into t_adv;

  u_ea := unit('EA'); u_kg := unit('KG'); u_box := unit('BOX');
  select max(unit_id) into u_hr from AFD_CFG_UNITS where unit_code in ('H','HR','HOUR');
  u_hr := nvl(u_hr, u_ea);
  insert into AFD_ITEM_CATEGORIES (company_id, category_code, category_name, item_class, expense_account_id) values (co, 'IT-HW', 'IT hardware', 'GOODS', acc_exp) returning category_id into cat_it;
  insert into AFD_ITEM_CATEGORIES (company_id, category_code, category_name, item_class, inventory_account_id) values (co, 'RAW-MET', 'Raw materials - metals', 'GOODS', acc_inv) returning category_id into cat_raw;
  insert into AFD_ITEM_CATEGORIES (company_id, category_code, category_name, item_class, expense_account_id) values (co, 'SVC-FAC', 'Facility services', 'SERVICE', acc_exp) returning category_id into cat_svc;
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, category_id, base_unit_id, default_tax_id, inspection_required)
  values (co, 'IT-LAP-14', 'Laptop 14-inch (standard spec)', 'NON_STOCK', cat_it, u_ea, tax5, 'N') returning item_id into i_laptop;
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, category_id, base_unit_id, default_tax_id, inspection_required, tariff_code, lot_controlled)
  values (co, 'RM-STL-304', 'Stainless steel sheet 304', 'STOCK', cat_raw, u_kg, tax5, 'Y', '7219', 'Y') returning item_id into i_steel;
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, category_id, base_unit_id, default_tax_id)
  values (co, 'SV-CLEAN', 'Office cleaning service', 'SERVICE', cat_svc, u_hr, tax5) returning item_id into i_clean;
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, category_id, base_unit_id, purchase_unit_id, default_tax_id)
  values (co, 'OF-PAPER-A4', 'A4 copy paper', 'STOCK', cat_it, u_ea, u_box, tax5) returning item_id into i_paper;
  insert into AFD_ITEM_UOM_CONVERSIONS (company_id, item_id, from_unit_id, to_unit_id, factor) values (co, i_paper, u_box, u_ea, 5);

  insert into AFD_BUDGETS (company_id, fy_id, budget_code, cost_center_id, currency_code, budget_amount, control_mode)
  values (co, fy, 'B26-OPS', cc_ops, 'AED', 750000, 'HARD');
  insert into AFD_BUDGETS (company_id, fy_id, budget_code, cost_center_id, currency_code, budget_amount, control_mode)
  values (co, fy, 'B26-IT', cc_it, 'AED', 150000, 'ADVISORY');

  insert into AFD_CFG_APPROVAL_WORKFLOWS (company_id, workflow_code, workflow_name, document_type, routing_mode, effective_from)
  values (co, 'PO-STD', 'Purchase order approval', 'PURCHASE_ORDER', 'SEQUENTIAL', date '2026-01-01') returning workflow_id into wf;
  insert into AFD_CFG_APPROVAL_LEVELS (company_id, workflow_id, level_no, level_name, min_amount) values (co, wf, 1, 'Procurement manager', 0);
  insert into AFD_CFG_APPROVAL_LEVELS (company_id, workflow_id, level_no, level_name, min_amount) values (co, wf, 2, 'Finance controller', 50000);

  insert into AFD_PUR_SUPPLIERS (company_id, legal_name, supplier_type, country_code, tax_registration_no, currency_code, payment_term_id, incoterm_code, email)
  values (co, 'Alpha Office Supplies (synthetic)', 'GOODS', 'AE', 'DEMO-TRN-0001', 'AED', t_net30, 'DAP', 'orders@alpha.example.invalid') returning supplier_id into s_a;
  insert into AFD_PUR_SUPPLIERS (company_id, legal_name, supplier_type, country_code, tax_registration_no, currency_code, payment_term_id, incoterm_code, email)
  values (co, 'Beta Metals GmbH (synthetic)', 'GOODS', 'DE', 'DEMO-VAT-0002', 'EUR', t_adv, 'FOB', 'sales@beta.example.invalid') returning supplier_id into s_b;
  insert into AFD_PUR_SUPPLIERS (company_id, legal_name, supplier_type, country_code, tax_registration_no, currency_code, payment_term_id, email)
  values (co, 'Gamma Facility Services (synthetic)', 'SERVICES', 'AE', 'DEMO-TRN-0003', 'AED', t_net30, 'contracts@gamma.example.invalid') returning supplier_id into s_c;
  insert into AFD_PUR_SUPPLIERS (company_id, legal_name, supplier_type, country_code, tax_registration_no, currency_code, payment_term_id)
  values (co, 'Delta Components Pvt Ltd (synthetic)', 'GOODS', 'IN', 'DEMO-GST-0004', 'INR', t_net30) returning supplier_id into s_d;
  for s in (select column_value id from table(sys.odcinumberlist(s_a, s_b, s_c, s_d))) loop
    AFD_PUR.supplier_start_onboarding(s.id);
    if s.id <> s_d then
      for c in (select check_id from AFD_PUR_ONBOARDING_CHECKS where supplier_id = s.id and is_mandatory = 'Y') loop
        AFD_PUR.supplier_verify_check(c.check_id, 'VERIFIED', 'DEMO-EVIDENCE', null, 'Synthetic evidence');
      end loop;
      AFD_PUR.supplier_approve(s.id);
    end if;
  end loop;
  insert into AFD_PUR_SUPPLIER_RISKS (company_id, supplier_id, risk_category, description, likelihood, impact, mitigation)
  values (co, s_b, 'GEOPOLITICAL', 'Long sea-freight lead time and route disruption exposure', 3, 4, 'Hold 6 weeks safety stock; qualify second source');
  AFD_PUR.supplier_refresh_risk(s_b);
  insert into AFD_PUR_QUALIFICATIONS (company_id, supplier_id, category_id, qual_status, score, valid_from, valid_to, evaluated_by)
  values (co, s_b, cat_raw, 'QUALIFIED', 86, date '2026-01-01', date '2027-12-31', 'AFERP_DEV_OWNER');
  insert into AFD_PUR_QUALIFICATIONS (company_id, supplier_id, category_id, qual_status, score, valid_from, evaluated_by)
  values (co, s_a, cat_it, 'QUALIFIED', 78, date '2026-01-01', 'AFERP_DEV_OWNER');
  insert into AFD_PUR_PRICE_LISTS (company_id, supplier_id, price_list_code, currency_code, valid_from, valid_to)
  values (co, s_a, 'PL-ALPHA-2026', 'AED', date '2026-01-01', date '2027-06-30') returning price_list_id into n;
  insert into AFD_PUR_PRICE_LIST_LINES (price_list_id, company_id, item_id, unit_id, min_qty, unit_price, lead_time_days) values (n, co, i_laptop, u_ea, 0, 3950, 10);
  insert into AFD_PUR_PRICE_LIST_LINES (price_list_id, company_id, item_id, unit_id, min_qty, unit_price, lead_time_days) values (n, co, i_laptop, u_ea, 20, 3800, 14);
  AFD_PUR.price_list_activate(n);

  -- Requisition -> approved -> purchase order -> issued -> partial receipt -> invoice matched.
  insert into AFD_PUR_REQUISITIONS (company_id, branch_id, department_id, cost_center_id, purpose, currency_code, need_by_date)
  values (co, br, dept, cc_ops, 'Laptops for new operations staff (synthetic)', 'AED', trunc(sysdate) + 21) returning req_id into pr;
  insert into AFD_PUR_REQ_LINES (req_id, company_id, line_no, item_id, description, unit_id, quantity, est_unit_price, warehouse_id)
  values (pr, co, 10, i_laptop, 'Laptop 14-inch (standard spec)', u_ea, 6, 4000, wh);
  insert into AFD_PUR_REQ_LINES (req_id, company_id, line_no, item_id, description, unit_id, quantity, est_unit_price, warehouse_id)
  values (pr, co, 20, i_paper, 'A4 copy paper', u_box, 40, 22, wh);
  AFD_PUR.req_submit(pr);
  approve_all('PURCHASE_REQUISITION', pr);
  select listagg(req_line_id, ':') within group (order by line_no) into n from AFD_PUR_REQ_LINES where req_id = pr and line_no = 10;
  po := AFD_PUR.po_from_req_lines(co, s_a, to_char(n), 'AED', wh);
  AFD_PUR.po_submit(po);
  approve_all('PURCHASE_ORDER', po);
  AFD_PUR.po_issue(po);
  grn := AFD_PUR_RCV.receipt_from_po(po, trunc(sysdate), 'DN-ALPHA-7781');
  update AFD_PUR_RECEIPT_LINES set received_qty = 4, location_id = loc where receipt_id = grn;
  AFD_PUR_RCV.receipt_post(grn);
  inv := AFD_PUR_AP.invoice_create(co, s_a, 'ALPHA-INV-2026-0412', trunc(sysdate), 'AED', 16590, po, 'THREE_WAY');
  AFD_PUR_AP.invoice_lines_from_po(inv);
  n := length(AFD_PUR_AP.invoice_match(inv));

  -- Import order in EUR from the German supplier, awaiting approval (two levels: above 50,000 AED).
  insert into AFD_PUR_ORDERS (company_id, branch_id, supplier_id, currency_code, payment_term_id, incoterm_code, incoterm_place, ship_to_warehouse_id, is_import, po_type)
  values (co, br, s_b, 'EUR', t_adv, 'FOB', 'Hamburg', wh, 'Y', 'IMPORT') returning po_id into po2;
  insert into AFD_PUR_ORDER_LINES (po_id, company_id, line_no, item_id, description, unit_id, quantity, unit_price, tax_id, cost_center_id, inspection_required, need_by_date)
  values (po2, co, 10, i_steel, 'Stainless steel sheet 304, 2 mm', u_kg, 5000, 3.85, tax0, cc_ops, 'Y', trunc(sysdate) + 60);
  AFD_PUR.po_submit(po2);
  insert into AFD_PUR_SHIPMENTS (company_id, po_id, shipment_no, transport_mode, port_of_loading, port_of_discharge, etd, eta)
  values (co, po2, 'SHP-DEMO-001', 'SEA', 'Hamburg', 'Jebel Ali', trunc(sysdate) + 20, trunc(sysdate) + 48);

  -- Service contract (blanket) for cleaning.
  insert into AFD_PUR_CONTRACTS (company_id, contract_type, supplier_id, title, start_date, end_date, currency_code, ceiling_amount, payment_term_id, notice_days)
  values (co, 'SERVICE', s_c, 'Office cleaning framework 2026-27 (synthetic)', date '2026-01-01', trunc(sysdate) + 45, 'AED', 120000, t_net30, 60)
  returning contract_id into n;
  insert into AFD_PUR_CONTRACT_LINES (contract_id, company_id, line_no, item_id, description, unit_id, agreed_price, max_qty)
  values (n, co, 10, i_clean, 'Office cleaning service', u_hr, 45, 2400);
  AFD_PUR.contract_submit(n);
  approve_all('PURCHASE_CONTRACT', n);
  AFD_PUR.contract_refresh_expiry(co);
  commit;
  AFD_CORE.set_test_user(null);
  dbms_output.put_line('Synthetic demo company AFPDEMO loaded (company_id ' || co || ').');
exception
  when others then
    -- Nothing is kept from a failed run, and the demo identity never outlives the script.
    rollback;
    AFD_CORE.set_test_user(null);
    raise;
end;
/

-- Synthetic print templates for the demo company only (AFPDEMO). Real companies get no templates from this
-- script: they print with the built-in layout until an administrator activates a template in Configuration,
-- Document templates. Added only when missing, so re-running changes nothing.
declare
  co number;
  procedure tpl(p_code varchar2, p_type varchar2, p_name varchar2, p_header varchar2, p_body varchar2, p_footer varchar2) is
  begin
    insert into AFD_CFG_DOCUMENT_TEMPLATES (company_id, template_code, template_type, template_name, language_code, version_no,
                                            use_company_branding, header_text, body_template, footer_text, status)
    select co, p_code, p_type, p_name, 'en', 1, 'Y', p_header, p_body, p_footer, 'ACTIVE' from dual
     where not exists (select 1 from AFD_CFG_DOCUMENT_TEMPLATES where company_id = co and template_code = p_code);
  end;
begin
  select max(company_id) into co from AFD_SAAS_COMPANIES where company_code = 'AFPDEMO';
  if co is null then return; end if;
  tpl('DEMO-PO', 'PURCHASE_ORDER', 'Demo purchase order (synthetic)',
      'To: {{supplier_name}}' || chr(10) || '{{supplier_address}}' || chr(10) || chr(10) || 'Please supply the goods below under order {{doc_no}}.',
      '## Order details' || chr(10) || chr(10) || '{{details}}' || chr(10) || chr(10) || '## Lines' || chr(10) || chr(10) || '{{lines}}'
        || chr(10) || chr(10) || '{{totals}}',
      'Quote order {{doc_no}} on the delivery note and invoice.' || chr(10) || 'Issued by {{company}} (synthetic demonstration company).');
  tpl('DEMO-PR', 'PURCHASE_REQUISITION', 'Demo requisition (synthetic)', null,
      '{{details}}' || chr(10) || chr(10) || '{{lines}}' || chr(10) || chr(10) || '{{totals}}',
      'Internal document of {{company}} (synthetic). Not an order to a supplier.');
  commit;
  dbms_output.put_line('Synthetic AFPDEMO print templates present.');
end;
/
