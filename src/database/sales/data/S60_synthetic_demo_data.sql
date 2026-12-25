-- OPTIONAL synthetic demonstration data for Sales & Distribution (fictional; development only).
-- Creates one clearly labelled fictional Indian company (code AFSDEMO, Maharashtra) with its own Configuration masters
-- and walks real documents through the Sales and Inventory APIs:
--   * intra-state sale (CGST + SGST): enquiry, quotation, approval, acceptance, order, reservation, picking, delivery,
--     dispatch (stock issued through Inventory), tax invoice, development e-invoice payload, partial return with
--     quarantine receipt and inspection, credit note;
--   * inter-state sale (IGST) with a partial dispatch and a backorder;
--   * export under LUT in USD (zero-rated);
--   * a blanket contract with a draft release, an approved open quotation (pipeline), a credit hold with an override
--     request, a customer awaiting approval, commission accruals and monthly targets.
-- Nothing is inserted into stock, document-status or accounting tables directly: quantities come from posted
-- Inventory documents and statuses from the Sales APIs. Finance events stay in the outbox (nothing is posted).
-- GSTIN, PAN and LUT values are synthetic test identifiers (format-valid; not registrations). No government portal,
-- e-mail, payment or AI service is called.
-- Rerunnable: skipped when AFSDEMO exists. The whole load is one transaction: on any error nothing is kept.
-- Works in SQL Workshop > SQL Scripts and in SQL*Plus/SQLcl.
set serveroutput on size unlimited
declare
  n number; co number; br number; fy number; wh number; l_a01 number; l_a02 number;
  t_net30 number; t_net45 number; t18 number; t12 number; t5 number; t0 number; acc_inv number; acc_rev number;
  cat_fg number; cat_svc number; u_ea number; u_m number; u_box number; u_h number;
  i_pump number; i_valve number; i_cable number; i_lube number; i_bag number; i_svc number;
  org number; team number; r_anita number; r_vikram number; r_agent number;
  ter_w number; ter_s number; ter_x number; ch_dir number; ch_dlr number; ch_exp number; cg_dist number; cg_retail number;
  pl_std number; pl_usd number;
  c_west number; c_deccan number; c_harbor number; c_metro number; c_sunrise number;
  a_west number; a_deccan number; a_harbor number; a_metro number; a_sunrise number;
  enq number; q number; q2 number; o number; o2 number; o3 number; o4 number; k number; kl number;
  pk number; dl number; dl2 number; dl3 number; inv number; inv2 number; inv3 number; ret number; cn number; x number; d number;
  l_res number; l_lines varchar2(4000); l_gstin varchar2(15);
  function unit(c varchar2) return number is r number; begin select unit_id into r from AFD_CFG_UNITS where unit_code = c; return r; end;
  function gstin(p14 varchar2) return varchar2 is begin return p14 || AFD_SAL.gstin_check_char(p14); end;
  procedure approve_all(p_doc_type varchar2, p_doc_id number) is
  begin
    for t in (select task_id from AFD_APPROVAL_TASKS where module_code = 'SALES' and doc_type = p_doc_type and doc_id = p_doc_id
                 and status = 'PENDING' order by level_no) loop
      AFD_SAL_DOC.approval_decide(t.task_id, 'APPROVE', 'Synthetic demo approval');
    end loop;
  end;
  procedure inv_flow(p_doc_id number) is
    l_type varchar2(30);
  begin
    AFD_INV_DOC.submit(p_doc_id);
    select doc_type into l_type from AFD_INV_DOCS where doc_id = p_doc_id;
    for t in (select task_id from AFD_APPROVAL_TASKS where module_code = 'INVENTORY' and doc_type = l_type and doc_id = p_doc_id
                 and status = 'PENDING' order by level_no) loop
      AFD_INV_DOC.approval_decide(t.task_id, 'APPROVE', 'Synthetic demo approval');
    end loop;
    AFD_INV_DOC.post(p_doc_id);
  end;
  function customer(p_name varchar2, p_type varchar2, p_reg varchar2, p_cty varchar2, p_state varchar2, p_state_name varchar2,
                    p_gstin varchar2, p_cur varchar2, p_limit number, p_rep number, p_ter number, p_ch number, p_grp number,
                    p_city varchar2, p_addr varchar2, p_pin varchar2, p_risk varchar2, p_partner number default null,
                    p_pl number default null) return number is
    l_id number;
  begin
    insert into AFD_SAL_CUSTOMERS (company_id, legal_name, trading_name, customer_type, group_id, country_code, state_code, state_name,
                                   gst_reg_type, gstin, pan, currency_code, payment_term_id, credit_limit, credit_days, risk_class,
                                   territory_id, rep_id, partner_rep_id, channel_id, price_list_id, email, remarks)
    values (co, p_name, replace(p_name, ' (synthetic)'), p_type, p_grp, p_cty, p_state, p_state_name, p_reg, p_gstin,
            case when p_gstin is not null then substr(p_gstin, 3, 10) end, p_cur, t_net30, p_limit, 30, p_risk,
            p_ter, p_rep, p_partner, p_ch, p_pl, 'buyer@' || lower(regexp_replace(p_name, '[^A-Za-z]', '')) || '.example.invalid',
            'Synthetic demonstration customer')
    returning customer_id into l_id;
    insert into AFD_SAL_CUST_ADDRESSES (company_id, customer_id, address_type, address_name, address_line1, city_name, state_name,
                                        state_code, postal_code, country_code, gstin, is_default)
    values (co, l_id, 'BOTH', 'Registered office', p_addr, p_city, p_state_name, p_state, p_pin, p_cty, p_gstin, 'Y');
    insert into AFD_SAL_CUST_CONTACTS (company_id, customer_id, contact_name, designation, email, is_primary)
    values (co, l_id, 'Purchase desk (synthetic)', 'Purchase officer', 'purchase@' || lower(regexp_replace(p_name, '[^A-Za-z]', '')) || '.example.invalid', 'Y');
    return l_id;
  end;
  procedure activate(p_customer_id number) is
  begin
    AFD_SAL.customer_submit(p_customer_id);
    approve_all('CUSTOMER', p_customer_id);
  end;
  -- Orders within the approval policy are confirmed on submission; approved ones are confirmed here.
  procedure confirm(p_order_id number) is
  begin
    if AFD_SAL_DOC.status_of('SALES_ORDER', p_order_id) = 'APPROVED' then AFD_SAL_DOC.order_confirm(p_order_id); end if;
  end;
  function addr(p_customer_id number) return number is r number;
  begin select min(address_id) into r from AFD_SAL_CUST_ADDRESSES where customer_id = p_customer_id; return r; end;
  function order_line(p_order number) return number is r number;
  begin select min(order_line_id) into r from AFD_SAL_ORDER_LINES where order_id = p_order; return r; end;
begin
  select count(*) into n from AFD_SAAS_COMPANIES where company_code = 'AFSDEMO';
  if n > 0 then dbms_output.put_line('Synthetic Sales demo company AFSDEMO already present; nothing loaded.'); return; end if;
  AFD_CORE.set_test_user('AFERP_DEV_OWNER');

  ------------------------------------------------------------------ company and Configuration masters (new company only)
  insert into AFD_SAAS_COMPANIES (company_code, legal_name, trading_name, company_type, country_code, state_name, city_name, base_currency,
                                  fy_start_month, time_zone, tax_registration_no)
  values ('AFSDEMO', 'Sales Demo Distribution Private Limited (synthetic)', 'Sales Demo (synthetic)', 'PRIVATE_LIMITED', 'IN',
          'Maharashtra', 'Mumbai', 'INR', 4, 'Asia/Kolkata', null)
  returning company_id into co;
  insert into AFD_SAAS_BRANCHES (company_id, branch_code, branch_name, branch_type, country_code, city_name, is_head_office)
  values (co, 'HQ', 'Head office and warehouse (synthetic)', 'OFFICE', 'IN', 'Mumbai', 'Y') returning branch_id into br;
  insert into AFD_CFG_FINANCIAL_YEARS (company_id, fy_code, fy_name, start_date, end_date, status)
  values (co, 'FY2026-27', 'Financial year 2026-27', date '2026-04-01', date '2027-03-31', 'OPEN') returning fy_id into fy;
  insert into AFD_CFG_FINANCIAL_YEARS (company_id, fy_code, fy_name, start_date, end_date, status)
  values (co, 'FY2027-28', 'Financial year 2027-28', date '2027-04-01', date '2028-03-31', 'OPEN');
  insert into AFD_CFG_EXCHANGE_RATES (company_id, from_currency, to_currency, effective_date, exchange_rate, rate_type, rate_source)
  values (co, 'USD', 'INR', date '2026-04-01', 83.25, 'SPOT', 'Synthetic demo rate (not market data)');
  insert into AFD_CFG_TAX_CODES (company_id, country_code, tax_code, tax_name, tax_type, tax_rate, effective_from)
  values (co, 'IN', 'GST18', 'GST 18% (synthetic demo)', 'GST', 18, date '2026-04-01') returning tax_id into t18;
  insert into AFD_CFG_TAX_CODES (company_id, country_code, tax_code, tax_name, tax_type, tax_rate, effective_from)
  values (co, 'IN', 'GST12', 'GST 12% (synthetic demo)', 'GST', 12, date '2026-04-01') returning tax_id into t12;
  insert into AFD_CFG_TAX_CODES (company_id, country_code, tax_code, tax_name, tax_type, tax_rate, effective_from)
  values (co, 'IN', 'GST5', 'GST 5% (synthetic demo)', 'GST', 5, date '2026-04-01') returning tax_id into t5;
  insert into AFD_CFG_TAX_CODES (company_id, country_code, tax_code, tax_name, tax_type, tax_rate, effective_from)
  values (co, 'IN', 'GST0', 'Nil-rated / zero-rated (synthetic demo)', 'GST', 0, date '2026-04-01') returning tax_id into t0;
  insert into AFD_PAYMENT_TERMS (company_id, term_code, term_name, net_days) values (co, 'NET30', 'Net 30 days', 30) returning term_id into t_net30;
  insert into AFD_PAYMENT_TERMS (company_id, term_code, term_name, net_days) values (co, 'NET45', 'Net 45 days', 45) returning term_id into t_net45;
  insert into AFD_ACCOUNT_REFS (company_id, account_code, account_name, account_class) values (co, '1300', 'Inventory', 'INVENTORY') returning account_ref_id into acc_inv;
  insert into AFD_WAREHOUSES (company_id, branch_id, warehouse_code, warehouse_name, country_code, city_name)
  values (co, br, 'WH-MUM', 'Mumbai distribution centre (synthetic)', 'IN', 'Mumbai') returning warehouse_id into wh;
  insert into AFD_STORAGE_LOCATIONS (company_id, warehouse_id, location_code, location_name, location_kind, location_role, pick_sequence)
  values (co, wh, 'A-01', 'Aisle A bin 01', 'BIN', 'STORAGE', 10) returning location_id into l_a01;
  insert into AFD_STORAGE_LOCATIONS (company_id, warehouse_id, location_code, location_name, location_kind, location_role, pick_sequence)
  values (co, wh, 'A-02', 'Aisle A bin 02', 'BIN', 'STORAGE', 20) returning location_id into l_a02;
  AFD_INV.ensure_settings(co);
  update AFD_INV_SETTINGS set self_approval = 'Y' where company_id = co;
  AFD_INV.prepare_warehouse(wh);

  u_ea := unit('EA'); u_m := unit('M'); u_box := unit('BOX'); u_h := unit('H');
  insert into AFD_ITEM_CATEGORIES (company_id, category_code, category_name, item_class, inventory_account_id)
  values (co, 'FG-FLOW', 'Finished goods - fluid handling', 'GOODS', acc_inv) returning category_id into cat_fg;
  insert into AFD_ITEM_CATEGORIES (company_id, category_code, category_name, item_class)
  values (co, 'SVC-FLD', 'Field services', 'SERVICE') returning category_id into cat_svc;
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, category_id, base_unit_id, default_tax_id, tariff_code, sku, stock_class, default_warehouse_id)
  values (co, 'FG-PUMP-1HP', 'Monoblock pump 1 HP (synthetic)', 'STOCK', cat_fg, u_ea, t18, '8413', 'PMP-1HP', 'FINISHED_GOOD', wh) returning item_id into i_pump;
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, category_id, base_unit_id, sales_unit_id, default_tax_id, tariff_code, sku, stock_class, lot_controlled, default_warehouse_id)
  values (co, 'FG-VALVE-50', 'Gate valve 50 mm (synthetic)', 'STOCK', cat_fg, u_ea, u_ea, t18, '8481', 'VLV-50', 'FINISHED_GOOD', 'Y', wh) returning item_id into i_valve;
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, category_id, base_unit_id, default_tax_id, tariff_code, sku, stock_class, default_warehouse_id)
  values (co, 'FG-CABLE-2.5', 'Copper cable 2.5 sq mm (synthetic)', 'STOCK', cat_fg, u_m, t18, '8544', 'CBL-25', 'FINISHED_GOOD', wh) returning item_id into i_cable;
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, category_id, base_unit_id, sales_unit_id, default_tax_id, tariff_code, sku, stock_class, default_warehouse_id)
  values (co, 'CN-LUBE-1L', 'Pump lubricant 1 litre (synthetic)', 'STOCK', cat_fg, u_ea, u_box, t12, '3403', 'LUB-1L', 'CONSUMABLE', wh) returning item_id into i_lube;
  insert into AFD_ITEM_UOM_CONVERSIONS (company_id, item_id, from_unit_id, to_unit_id, factor) values (co, i_lube, u_box, u_ea, 12);
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, category_id, base_unit_id, default_tax_id, tariff_code, sku, stock_class, default_warehouse_id)
  values (co, 'FG-JUTE-BAG', 'Jute packing bag (synthetic)', 'STOCK', cat_fg, u_ea, t5, '6305', 'BAG-J', 'FINISHED_GOOD', wh) returning item_id into i_bag;
  insert into AFD_ITEMS (company_id, item_code, item_name, item_type, category_id, base_unit_id, default_tax_id, tariff_code)
  values (co, 'SV-INSTALL', 'Pump installation service (synthetic)', 'SERVICE', cat_svc, u_h, t18, '998719') returning item_id into i_svc;

  -- Opening stock through Inventory (the only source of stock quantities).
  d := AFD_INV_DOC.create_doc(co, 'OPENING_STOCK', wh, p_reference => 'SALES-DEMO-OPENING', p_remarks => 'Synthetic opening balances for the Sales demo');
  x := AFD_INV_DOC.add_line(d, i_pump, 60, u_ea, p_to_location_id => l_a01, p_unit_cost => 7200);
  x := AFD_INV_DOC.add_line(d, i_valve, 120, u_ea, p_to_location_id => l_a01, p_batch_no => 'VB-2611', p_unit_cost => 1450);
  x := AFD_INV_DOC.add_line(d, i_cable, 5000, u_m, p_to_location_id => l_a02, p_unit_cost => 38);
  x := AFD_INV_DOC.add_line(d, i_lube, 240, u_ea, p_to_location_id => l_a02, p_unit_cost => 210);
  x := AFD_INV_DOC.add_line(d, i_bag, 2000, u_ea, p_to_location_id => l_a02, p_unit_cost => 22);
  inv_flow(d);

  ------------------------------------------------------------------ Sales settings and organisation
  AFD_SAL.ensure_settings(co);
  l_gstin := gstin('27ZZZCS0001Z1Z');
  update AFD_SAL_SETTINGS
     set company_gstin = l_gstin, company_state_code = '27', company_pan = 'ZZZCS0001Z',
         lut_reference = 'AD2704260000001 (synthetic LUT reference)', gstin_validation = 'STRICT',
         -- Single-account development edition: the one owner account must be able to approve its own demo documents.
         self_approval = 'Y', quote_approval = 'ABOVE', quote_approval_amount = 300000, order_approval = 'ABOVE',
         order_approval_amount = 400000, credit_check = 'BLOCK', reserve_on_confirm = 'Y', allow_backorder = 'Y',
         require_picking = 'N', invoice_round_off = 'UNIT', einvoice_enabled = 'Y', eway_threshold = 50000,
         default_warehouse_id = wh, default_payment_term_id = t_net30, max_rep_discount_pct = 10,
         invoice_terms = 'Synthetic demonstration invoice. Not a registered tax document.'
   where company_id = co;

  insert into AFD_SAL_ORGS (company_id, branch_id, org_code, org_name, currency_code) values (co, br, 'SORG-IN', 'Domestic and export sales', 'INR') returning org_id into org;
  insert into AFD_SAL_TEAMS (company_id, org_id, team_code, team_name) values (co, org, 'T-WEST', 'West and South team') returning team_id into team;
  insert into AFD_SAL_REPS (company_id, rep_code, rep_name, rep_type, team_id, max_discount_pct, default_commission_pct)
  values (co, 'REP-AN', 'Anita Rao (synthetic)', 'EMPLOYEE', team, 8, 1.5) returning rep_id into r_anita;
  insert into AFD_SAL_REPS (company_id, rep_code, rep_name, rep_type, team_id, max_discount_pct, default_commission_pct)
  values (co, 'REP-VK', 'Vikram Shah (synthetic)', 'EMPLOYEE', team, 5, 1.5) returning rep_id into r_vikram;
  insert into AFD_SAL_REPS (company_id, rep_code, rep_name, rep_type, max_discount_pct, default_commission_pct)
  values (co, 'AGT-KA', 'Kaveri Trade Agency (synthetic)', 'AGENT', 0, 2) returning rep_id into r_agent;
  insert into AFD_SAL_TERRITORIES (company_id, territory_code, territory_name, country_code) values (co, 'IN', 'India', 'IN') returning territory_id into x;
  insert into AFD_SAL_TERRITORIES (company_id, territory_code, territory_name, parent_territory_id, country_code, state_code)
  values (co, 'IN-MH', 'Maharashtra', x, 'IN', '27') returning territory_id into ter_w;
  insert into AFD_SAL_TERRITORIES (company_id, territory_code, territory_name, parent_territory_id, country_code, state_code)
  values (co, 'IN-KA', 'Karnataka', x, 'IN', '29') returning territory_id into ter_s;
  insert into AFD_SAL_TERRITORIES (company_id, territory_code, territory_name) values (co, 'EXPORT', 'Export markets') returning territory_id into ter_x;
  insert into AFD_SAL_TERRITORY_REPS (company_id, territory_id, rep_id, role_code, valid_from) values (co, ter_w, r_anita, 'OWNER', date '2026-04-01');
  insert into AFD_SAL_TERRITORY_REPS (company_id, territory_id, rep_id, role_code, valid_from) values (co, ter_s, r_vikram, 'OWNER', date '2026-04-01');
  insert into AFD_SAL_TERRITORY_REPS (company_id, territory_id, rep_id, role_code, valid_from) values (co, ter_x, r_anita, 'OWNER', date '2026-04-01');
  insert into AFD_SAL_CHANNELS (company_id, channel_code, channel_name, channel_kind) values (co, 'DIRECT', 'Direct sales', 'DIRECT') returning channel_id into ch_dir;
  insert into AFD_SAL_CHANNELS (company_id, channel_code, channel_name, channel_kind) values (co, 'DEALER', 'Dealers', 'DEALER') returning channel_id into ch_dlr;
  insert into AFD_SAL_CHANNELS (company_id, channel_code, channel_name, channel_kind) values (co, 'EXPORT', 'Export', 'EXPORT') returning channel_id into ch_exp;
  insert into AFD_SAL_CUST_CATEGORIES (company_id, category_kind, category_code, category_name) values (co, 'GROUP', 'DIST', 'Distributors') returning category_id into cg_dist;
  insert into AFD_SAL_CUST_CATEGORIES (company_id, category_kind, category_code, category_name) values (co, 'GROUP', 'RETAIL', 'Retail and projects') returning category_id into cg_retail;
  insert into AFD_SAL_CREDIT_POLICIES (company_id, risk_class, tolerance_pct, block_overdue, overdue_grace_days) values (co, 'LOW', 10, 'N', 15);
  insert into AFD_SAL_CREDIT_POLICIES (company_id, risk_class, tolerance_pct, block_overdue, overdue_grace_days) values (co, 'MEDIUM', 5, 'Y', 7);
  insert into AFD_SAL_CREDIT_POLICIES (company_id, risk_class, tolerance_pct, block_overdue, overdue_grace_days) values (co, 'HIGH', 0, 'Y', 0);

  ------------------------------------------------------------------ pricing, item tax, discounts, commission, targets
  insert into AFD_SAL_ITEM_TAX (company_id, item_id, hsn_sac_code, sales_tax_id, min_sell_price, min_price_currency) values (co, i_pump, '8413', t18, 8000, 'INR');
  insert into AFD_SAL_ITEM_TAX (company_id, item_id, hsn_sac_code, sales_tax_id, min_sell_price, min_price_currency) values (co, i_valve, '8481', t18, 1600, 'INR');
  insert into AFD_SAL_ITEM_TAX (company_id, item_id, hsn_sac_code, sales_tax_id) values (co, i_cable, '8544', t18);
  insert into AFD_SAL_ITEM_TAX (company_id, item_id, hsn_sac_code, sales_tax_id) values (co, i_lube, '3403', t12);
  insert into AFD_SAL_ITEM_TAX (company_id, item_id, hsn_sac_code, sales_tax_id) values (co, i_bag, '6305', t5);
  insert into AFD_SAL_ITEM_TAX (company_id, item_id, hsn_sac_code, sales_tax_id) values (co, i_svc, '998719', t18);
  insert into AFD_SAL_PRICE_LISTS (company_id, list_code, list_name, list_scope, currency_code, tax_inclusive, priority, valid_from, status)
  values (co, 'STD-INR', 'Standard price list (INR)', 'STANDARD', 'INR', 'N', 100, date '2026-04-01', 'ACTIVE') returning price_list_id into pl_std;
  insert into AFD_SAL_PRICE_LINES (company_id, price_list_id, item_id, unit_id, min_qty, unit_price, min_price, max_discount_pct)
  values (co, pl_std, i_pump, u_ea, 1, 9800, 8400, 12);
  insert into AFD_SAL_PRICE_LINES (company_id, price_list_id, item_id, unit_id, min_qty, unit_price, min_price, max_discount_pct)
  values (co, pl_std, i_pump, u_ea, 10, 9400, 8400, 12);
  insert into AFD_SAL_PRICE_LINES (company_id, price_list_id, item_id, unit_id, unit_price, min_price, max_discount_pct) values (co, pl_std, i_valve, u_ea, 1950, 1700, 10);
  insert into AFD_SAL_PRICE_LINES (company_id, price_list_id, item_id, unit_id, unit_price) values (co, pl_std, i_cable, u_m, 52);
  insert into AFD_SAL_PRICE_LINES (company_id, price_list_id, item_id, unit_id, unit_price) values (co, pl_std, i_lube, u_box, 3300);
  insert into AFD_SAL_PRICE_LINES (company_id, price_list_id, item_id, unit_id, unit_price) values (co, pl_std, i_lube, u_ea, 290);
  insert into AFD_SAL_PRICE_LINES (company_id, price_list_id, item_id, unit_id, unit_price) values (co, pl_std, i_bag, u_ea, 35);
  insert into AFD_SAL_PRICE_LINES (company_id, price_list_id, item_id, unit_id, unit_price) values (co, pl_std, i_svc, u_h, 1200);
  insert into AFD_SAL_PRICE_LISTS (company_id, list_code, list_name, list_scope, currency_code, tax_inclusive, priority, valid_from, status)
  values (co, 'EXP-USD', 'Export price list (USD)', 'STANDARD', 'USD', 'N', 100, date '2026-04-01', 'ACTIVE') returning price_list_id into pl_usd;
  insert into AFD_SAL_PRICE_LINES (company_id, price_list_id, item_id, unit_id, unit_price, max_discount_pct) values (co, pl_usd, i_pump, u_ea, 128, 10);
  insert into AFD_SAL_PRICE_LINES (company_id, price_list_id, item_id, unit_id, unit_price, max_discount_pct) values (co, pl_usd, i_valve, u_ea, 26, 10);
  insert into AFD_SAL_DISCOUNT_RULES (company_id, rule_code, rule_name, scope, customer_group_id, basis, min_value, discount_pct, valid_from)
  values (co, 'DIST-QTY', 'Distributor volume discount', 'GROUP', cg_dist, 'AMOUNT', 100000, 3, date '2026-04-01');
  insert into AFD_SAL_COMMISSION_RULES (company_id, rule_code, rule_name, beneficiary_type, scope, calc_method, rate, priority, valid_from)
  values (co, 'EMP-ALL', 'Employees - 1.5% of net taxable value', 'EMPLOYEE', 'ALL', 'PERCENT', 1.5, 100, date '2026-04-01');
  insert into AFD_SAL_COMMISSION_RULES (company_id, rule_code, rule_name, beneficiary_type, rep_id, scope, item_id, calc_method, rate, priority, valid_from)
  values (co, 'AGT-PUMP', 'Agent - INR 150 per pump', 'AGENT', r_agent, 'ITEM', i_pump, 'PER_UNIT', 150, 10, date '2026-04-01');
  insert into AFD_SAL_TARGETS (company_id, period_type, period_start, dimension, target_amount_base, remarks)
  values (co, 'MONTH', trunc(sysdate, 'MM'), 'COMPANY', 1500000, 'Synthetic monthly target');
  insert into AFD_SAL_TARGETS (company_id, period_type, period_start, dimension, rep_id, target_amount_base) values (co, 'MONTH', trunc(sysdate, 'MM'), 'REP', r_anita, 900000);
  insert into AFD_SAL_TARGETS (company_id, period_type, period_start, dimension, rep_id, target_amount_base) values (co, 'MONTH', trunc(sysdate, 'MM'), 'REP', r_vikram, 600000);
  insert into AFD_SAL_TARGETS (company_id, period_type, period_start, dimension, territory_id, target_amount_base) values (co, 'MONTH', trunc(sysdate, 'MM'), 'TERRITORY', ter_w, 800000);

  ------------------------------------------------------------------ customers (DRAFT -> submit -> approve)
  c_west := customer('Western Pump Traders (synthetic)', 'DOMESTIC', 'REGULAR', 'IN', '27', 'Maharashtra', gstin('27ZZZPW1234A1Z'), 'INR',
                     1500000, r_anita, ter_w, ch_dlr, cg_dist, 'Pune', '12 Synthetic Industrial Estate', '411001', 'LOW');
  c_deccan := customer('Deccan Agro Supplies (synthetic)', 'DOMESTIC', 'REGULAR', 'IN', '29', 'Karnataka', gstin('29ZZZPD5678B1Z'), 'INR',
                       800000, r_vikram, ter_s, ch_dlr, cg_dist, 'Bengaluru', '4 Example Market Road', '560001', 'MEDIUM', r_agent);
  c_harbor := customer('Harbor Fluid Systems Inc (synthetic)', 'EXPORT', 'OVERSEAS', 'US', null, 'Texas', null, 'USD',
                       60000, r_anita, ter_x, ch_exp, null, 'Houston', '100 Example Port Way', '77001', 'MEDIUM', null, pl_usd);
  c_metro := customer('Metro Building Projects (synthetic)', 'DOMESTIC', 'REGULAR', 'IN', '27', 'Maharashtra', gstin('27ZZZCM4321C1Z'), 'INR',
                      150000, r_anita, ter_w, ch_dir, cg_retail, 'Mumbai', '7 Sample Tower, Example Road', '400001', 'HIGH');
  c_sunrise := customer('Sunrise Farm Equipment (synthetic)', 'DOMESTIC', 'UNREGISTERED', 'IN', '29', 'Karnataka', null, 'INR',
                        100000, r_vikram, ter_s, ch_dir, cg_retail, 'Mysuru', '22 Demo Lane', '570001', 'MEDIUM');
  activate(c_west); activate(c_deccan); activate(c_harbor); activate(c_metro);
  AFD_SAL.customer_submit(c_sunrise);   -- left awaiting approval
  a_west := addr(c_west); a_deccan := addr(c_deccan); a_harbor := addr(c_harbor); a_metro := addr(c_metro);

  ------------------------------------------------------------------ flow A: intra-state, enquiry to credit note
  insert into AFD_SAL_ENQUIRIES (company_id, branch_id, enquiry_date, customer_id, contact_name, source, rep_id, territory_id, requirement,
                                 currency_code, expected_value, probability_pct, expected_close)
  values (co, br, trunc(sysdate) - 20, c_west, 'Purchase desk (synthetic)', 'EMAIL', r_anita, ter_w, 'Pumps and valves for a dealer restock',
          'INR', 420000, 70, trunc(sysdate) - 5)
  returning enquiry_id into enq;
  insert into AFD_SAL_ENQUIRY_LINES (company_id, enquiry_id, line_no, item_id, description, unit_id, quantity)
  values (co, enq, 1, i_pump, 'Monoblock pump 1 HP', u_ea, 30);
  insert into AFD_SAL_ENQUIRY_LINES (company_id, enquiry_id, line_no, item_id, description, unit_id, quantity)
  values (co, enq, 2, i_valve, 'Gate valve 50 mm', u_ea, 40);
  q := AFD_SAL_DOC.enquiry_to_quote(enq);
  update AFD_SAL_QUOTE_LINES set discount_pct = 2 where quote_id = q and item_id = i_pump;
  AFD_SAL_DOC.quote_recalc(q);
  AFD_SAL_DOC.quote_submit(q);
  approve_all('SALES_QUOTATION', q);
  AFD_SAL_DOC.quote_accept(q, 'WPT/PO/SYN-001');
  -- Partial conversion: 24 of 30 pumps and all valves now; the rest stays open on the quotation.
  select listagg(quote_line_id || ':' || case when item_id = i_pump then 24 else quantity end, ',') within group (order by line_no)
    into l_lines from AFD_SAL_QUOTE_LINES where quote_id = q;
  o := AFD_SAL_DOC.quote_to_order(q, l_lines, 'WPT/PO/SYN-001');
  AFD_SAL_DOC.order_submit(o);
  approve_all('SALES_ORDER', o);
  confirm(o);
  pk := AFD_SAL_FUL.create_pick_list(o, wh);
  for p in (select pick_line_id, qty_to_pick from AFD_SAL_PICK_LINES where pick_list_id = pk) loop
    AFD_SAL_FUL.pick_confirm(p.pick_line_id, p.qty_to_pick);
  end loop;
  dl := AFD_SAL_FUL.create_delivery(o, wh, pk);
  update AFD_SAL_DELIVERIES set transport_mode = 'ROAD', transporter_name = 'Example Roadways (synthetic)', vehicle_no = 'MH12ZZ0001',
         distance_km = 150 where delivery_id = dl;
  AFD_SAL_FUL.delivery_authorize(dl);
  AFD_SAL_FUL.delivery_dispatch(dl);
  AFD_SAL_FUL.delivery_pod(dl, 'Stores in-charge (synthetic)', trunc(sysdate), 'Received in good order');
  inv := AFD_SAL_BILL.invoice_from_delivery(dl);
  AFD_SAL_BILL.invoice_submit(inv);
  approve_all('SALES_INVOICE', inv);
  select count(*) into n from AFD_SAL_INVOICES where invoice_id = inv and doc_status = 'APPROVED';
  if n = 1 then AFD_SAL_BILL.invoice_post(inv); end if;
  x := AFD_SAL_BILL.einvoice_prepare(inv);   -- development payload only; no IRN, nothing submitted
  ret := AFD_SAL_RET.return_create(c_west, inv, dl, wh, 'DEFECTIVE', 'Two valves leak at the gland (synthetic)');
  for r in (select delivery_line_id from AFD_SAL_DELIVERY_LINES where delivery_id = dl and item_id = i_valve) loop
    AFD_SAL_RET.return_add_line(ret, r.delivery_line_id, 2, 'CREDIT', 'VB-2611');
  end loop;
  AFD_SAL_RET.return_submit(ret);
  approve_all('SALES_RETURN', ret);
  AFD_SAL_RET.return_receive(ret);
  for r in (select return_line_id from AFD_SAL_RETURN_LINES where return_id = ret) loop
    AFD_SAL_RET.return_inspect(r.return_line_id, 1, 1, 0, 'One valve reusable after inspection; one damaged (synthetic)');
  end loop;
  cn := AFD_SAL_BILL.note_from_return(ret);
  AFD_SAL_BILL.note_submit(cn);
  approve_all('CREDIT_NOTE', cn);
  select count(*) into n from AFD_SAL_NOTES where note_id = cn and doc_status = 'APPROVED';
  if n = 1 then AFD_SAL_BILL.note_post(cn); end if;

  ------------------------------------------------------------------ flow B: inter-state, partial dispatch and backorder
  insert into AFD_SAL_ORDERS (company_id, branch_id, order_date, order_type, customer_id, customer_po_no, customer_po_date, bill_to_id,
                              ship_to_id, rep_id, partner_rep_id, channel_id, currency_code, payment_term_id, warehouse_id, requested_date)
  values (co, br, trunc(sysdate) - 6, 'DIRECT', c_deccan, 'DAS/2026/SYN-77', trunc(sysdate) - 7, a_deccan, a_deccan, r_vikram, r_agent,
          ch_dlr, 'INR', t_net45, wh, trunc(sysdate) + 3)
  returning order_id into o2;
  insert into AFD_SAL_ORDER_LINES (company_id, order_id, line_no, item_id, unit_id, quantity, price_source) values (co, o2, 1, i_pump, u_ea, 20, 'LIST');
  insert into AFD_SAL_ORDER_LINES (company_id, order_id, line_no, item_id, unit_id, quantity, price_source) values (co, o2, 2, i_lube, u_box, 3, 'LIST');
  insert into AFD_SAL_ORDER_LINES (company_id, order_id, line_no, item_id, unit_id, quantity, price_source) values (co, o2, 3, i_svc, u_h, 6, 'LIST');
  AFD_SAL_DOC.order_recalc(o2);
  AFD_SAL_DOC.order_submit(o2);
  approve_all('SALES_ORDER', o2);
  confirm(o2);
  dl2 := AFD_SAL_FUL.create_delivery(o2, wh);
  -- Ship 12 of the 20 pumps now; the remaining 8 stay reserved as a backorder.
  update AFD_SAL_DELIVERY_LINES set quantity = 12 where delivery_id = dl2 and item_id = i_pump;
  update AFD_SAL_DELIVERIES set transport_mode = 'ROAD', transporter_name = 'Example Logistics (synthetic)', vehicle_no = 'KA01ZZ0002',
         distance_km = 980 where delivery_id = dl2;
  AFD_SAL_FUL.delivery_authorize(dl2);
  AFD_SAL_FUL.delivery_dispatch(dl2);
  x := AFD_SAL_BILL.ewaybill_prepare(dl2);   -- development payload only; no e-way bill number is generated
  inv2 := AFD_SAL_BILL.invoice_from_delivery(dl2);
  AFD_SAL_BILL.invoice_submit(inv2);
  approve_all('SALES_INVOICE', inv2);
  select count(*) into n from AFD_SAL_INVOICES where invoice_id = inv2 and doc_status = 'APPROVED';
  if n = 1 then AFD_SAL_BILL.invoice_post(inv2); end if;

  ------------------------------------------------------------------ flow C: export under LUT (USD, zero-rated)
  insert into AFD_SAL_ORDERS (company_id, branch_id, order_date, order_type, customer_id, customer_po_no, bill_to_id, ship_to_id, rep_id,
                              channel_id, currency_code, payment_term_id, incoterm_code, warehouse_id, requested_date)
  values (co, br, trunc(sysdate) - 4, 'EXPORT', c_harbor, 'HFS-SYN-5501', a_harbor, a_harbor, r_anita, ch_exp, 'USD', t_net45, 'FOB', wh,
          trunc(sysdate) + 10)
  returning order_id into o3;
  insert into AFD_SAL_ORDER_LINES (company_id, order_id, line_no, item_id, unit_id, quantity, price_source) values (co, o3, 1, i_pump, u_ea, 10, 'LIST');
  insert into AFD_SAL_ORDER_LINES (company_id, order_id, line_no, item_id, unit_id, quantity, price_source) values (co, o3, 2, i_valve, u_ea, 30, 'LIST');
  AFD_SAL_DOC.order_recalc(o3);
  AFD_SAL_DOC.order_submit(o3);
  approve_all('SALES_ORDER', o3);
  confirm(o3);
  dl3 := AFD_SAL_FUL.create_delivery(o3, wh);
  update AFD_SAL_DELIVERIES set transport_mode = 'SHIP', transporter_name = 'Example Ocean Lines (synthetic)' where delivery_id = dl3;
  AFD_SAL_FUL.delivery_authorize(dl3);
  AFD_SAL_FUL.delivery_dispatch(dl3);
  inv3 := AFD_SAL_BILL.invoice_from_delivery(dl3);
  update AFD_SAL_INVOICES set export_port = 'INNSA1 (synthetic)' where invoice_id = inv3;
  AFD_SAL_BILL.invoice_submit(inv3);
  approve_all('SALES_INVOICE', inv3);
  select count(*) into n from AFD_SAL_INVOICES where invoice_id = inv3 and doc_status = 'APPROVED';
  if n = 1 then AFD_SAL_BILL.invoice_post(inv3); end if;

  ------------------------------------------------------------------ blanket contract with a draft release
  insert into AFD_SAL_CONTRACTS (company_id, branch_id, contract_type, customer_id, customer_reference, rep_id, currency_code, valid_from,
                                 valid_to, max_value, payment_term_id, terms)
  values (co, br, 'BLANKET', c_west, 'WPT-BLANKET-SYN-2026', r_anita, 'INR', trunc(sysdate, 'MM'), add_months(trunc(sysdate, 'MM'), 6) - 1,
          2500000, t_net30, 'Fixed prices for six months; releases against the blanket quantity (synthetic).')
  returning contract_id into k;
  insert into AFD_SAL_CONTRACT_LINES (company_id, contract_id, line_no, item_id, unit_id, contract_qty, unit_price)
  values (co, k, 1, i_cable, u_m, 20000, 49) returning contract_line_id into kl;
  insert into AFD_SAL_CONTRACT_LINES (company_id, contract_id, line_no, item_id, unit_id, contract_qty, unit_price)
  values (co, k, 2, i_bag, u_ea, 10000, 32);
  AFD_SAL_DOC.contract_submit(k);
  approve_all('SALES_CONTRACT', k);
  o4 := AFD_SAL_DOC.contract_release(k, kl || ':1500', 'WPT-REL-SYN-01');

  ------------------------------------------------------------------ open approved quotation (unconfirmed pipeline)
  insert into AFD_SAL_QUOTES (company_id, branch_id, quote_date, customer_id, bill_to_id, ship_to_id, rep_id, currency_code, payment_term_id,
                              customer_reference)
  values (co, br, trunc(sysdate) - 2, c_deccan, a_deccan, a_deccan, r_vikram, 'INR', t_net45, 'DAS-RFQ-SYN-09')
  returning quote_id into q2;
  insert into AFD_SAL_QUOTE_LINES (company_id, quote_id, line_no, item_id, unit_id, quantity, price_source) values (co, q2, 1, i_valve, u_ea, 60, 'LIST');
  insert into AFD_SAL_QUOTE_LINES (company_id, quote_id, line_no, item_id, unit_id, quantity, price_source) values (co, q2, 2, i_cable, u_m, 1500, 'LIST');
  AFD_SAL_DOC.quote_recalc(q2);
  AFD_SAL_DOC.quote_submit(q2);
  approve_all('SALES_QUOTATION', q2);

  ------------------------------------------------------------------ credit hold with a pending override request
  insert into AFD_SAL_ORDERS (company_id, branch_id, order_date, order_type, customer_id, customer_po_no, bill_to_id, ship_to_id, rep_id,
                              channel_id, currency_code, payment_term_id, warehouse_id)
  values (co, br, trunc(sysdate), 'DIRECT', c_metro, 'MBP-SYN-310', a_metro, a_metro, r_anita, ch_dir, 'INR', t_net30, wh)
  returning order_id into x;
  insert into AFD_SAL_ORDER_LINES (company_id, order_id, line_no, item_id, unit_id, quantity, price_source) values (co, x, 1, i_pump, u_ea, 16, 'LIST');
  AFD_SAL_DOC.order_recalc(x);
  if AFD_SAL_DOC.order_credit_status(x) = 'HOLD' then
    n := AFD_SAL.credit_request(c_metro, 'OVERRIDE', x, null, null, 'Project order above the credit limit; advance expected (synthetic)');
  end if;

  commit;
  select count(*) into n from AFD_SAL_ORDERS where company_id = co;
  dbms_output.put_line('Synthetic Sales demo loaded for AFSDEMO: ' || n || ' orders.');
  for r in (select doc_type, count(*) cnt from (
              select 'invoices posted' doc_type from AFD_SAL_INVOICES where company_id = co and doc_status = 'POSTED'
              union all select 'credit notes posted' from AFD_SAL_NOTES where company_id = co and doc_status = 'POSTED'
              union all select 'Finance events (outbox, not posted)' from AFD_INTEGRATION_EVENTS where company_id = co and source_module = 'SALES')
             group by doc_type order by 1) loop
    dbms_output.put_line('  ' || r.doc_type || ': ' || r.cnt);
  end loop;
exception
  when others then
    rollback;
    dbms_output.put_line('Synthetic Sales demo NOT loaded (nothing kept): ' || sqlerrm);
    raise;
end;
/
