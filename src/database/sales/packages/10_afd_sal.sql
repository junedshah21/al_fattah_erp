-- Al Fattah ERP — Sales core: settings, access control (capabilities, representative restriction, customer
-- visibility), customer lifecycle, GSTIN/PAN validation, provisional credit exposure and credit checks.
--
-- Every Sales table is written only by the AFD_SAL* packages for status, numbers, totals and tracking quantities:
-- the guard triggers refuse such changes unless AFD_SAL.engine_active is true (set by enter/leave around writes).
-- Forms may write editable master data and draft document fields directly; the row triggers then check the
-- capability for the row's company (AFD_CORE.check_row_access, module SALES).
create or replace package AFD_SAL authid definer as
  c_module constant varchar2(30) := 'SALES';

  procedure enter accessible by (package AFD_SAL, package AFD_SAL_DOC, package AFD_SAL_FUL, package AFD_SAL_BILL, package AFD_SAL_RET, package AFD_SAL_COM, package AFD_SAL_FIN);
  procedure leave accessible by (package AFD_SAL, package AFD_SAL_DOC, package AFD_SAL_FUL, package AFD_SAL_BILL, package AFD_SAL_RET, package AFD_SAL_COM, package AFD_SAL_FIN);
  function  engine_active return boolean;

  ---------------------------------------------------------------- settings and access
  procedure ensure_settings(p_company_id in number);
  function  settings(p_company_id in number) return AFD_SAL_SETTINGS%rowtype;
  function  has_cap(p_company_id in number, p_capability in varchar2) return boolean;
  function  has_cap_y(p_company_id in number, p_capability in varchar2) return varchar2;
  procedure assert_cap(p_company_id in number, p_capability in varchar2);
  procedure assert_any(p_company_id in number, p_caps in varchar2);
  function  company_ids_csv(p_capability in varchar2 default 'VIEWER') return varchar2;
  -- The active representative record linked to the current user in the company (null when none).
  function  my_rep_id(p_company_id in number) return number;
  -- True when the company restricts representatives to their customers and the user has no wider Sales role.
  function  restricted(p_company_id in number) return boolean;
  -- Customer visibility: Sales access to the company and, for restricted representatives, the customer is theirs.
  function  customer_visible(p_customer_id in number) return varchar2;
  procedure assert_customer(p_customer_id in number);
  -- The same check from the row's own values, for the customer table's trigger (which cannot read its own table).
  function  customer_row_visible(p_company_id in number, p_customer_id in number, p_rep_id in number, p_partner_rep_id in number) return varchar2;

  ---------------------------------------------------------------- validation helpers
  -- Null when valid, otherwise the problem. Mode STRICT checks the check character, FORMAT only the pattern.
  function  gstin_error(p_gstin in varchar2, p_mode in varchar2 default 'STRICT') return varchar2;
  function  gstin_check_char(p_first14 in varchar2) return varchar2;
  function  pan_error(p_pan in varchar2) return varchar2;
  function  label_customer(p_customer_id in number) return varchar2;
  function  label_item(p_item_id in number) return varchar2;

  ---------------------------------------------------------------- customers
  procedure customer_validate(p_customer_id in number);
  procedure customer_submit(p_customer_id in number, p_request_key in varchar2 default null);
  procedure customer_decide(p_customer_id in number, p_action in varchar2, p_comments in varchar2) accessible by (package AFD_SAL_DOC);
  procedure customer_hold(p_customer_id in number, p_reason in varchar2);
  procedure customer_release(p_customer_id in number, p_reason in varchar2);
  procedure customer_block(p_customer_id in number, p_reason in varchar2);
  procedure customer_deactivate(p_customer_id in number, p_reason in varchar2);
  procedure customer_reactivate(p_customer_id in number, p_reason in varchar2);
  procedure customer_reassign(p_customer_id in number, p_rep_id in number, p_territory_id in number,
                              p_partner_rep_id in number, p_reason in varchar2);
  -- Customer may receive new orders, deliveries and invoices (ACTIVE).
  procedure assert_customer_active(p_customer_id in number);

  ---------------------------------------------------------------- credit (provisional; Finance not installed)
  -- Exposure in the company base currency, from Sales records only:
  --   open confirmed orders (not yet dispatched) + dispatched not invoiced + posted invoices
  --   - posted credit notes + posted debit notes. Posted invoices count as unpaid: no receipts exist.
  function  exposure(p_customer_id in number, p_exclude_order_id in number default null) return number;
  function  exposure_json(p_customer_id in number) return clob;
  -- Limit in base currency (customer limit is kept in the customer currency).
  function  credit_limit_base(p_customer_id in number) return number;
  -- The same for reports and lists: null when the customer currency has no exchange rate to the base currency
  -- (credit checks use credit_limit_base, which refuses in that case).
  function  credit_limit_base_or_null(p_customer_id in number) return number;
  -- WITHIN / WARNING / HOLD / NOT_REQUIRED for an amount (base currency) added to the exposure.
  function  credit_status(p_customer_id in number, p_amount_base in number, p_exclude_order_id in number default null) return varchar2;
  function  credit_request(p_customer_id in number, p_kind in varchar2, p_order_id in number, p_requested_limit in number,
                           p_requested_days in number, p_reason in varchar2, p_request_key in varchar2 default null) return number;
  procedure credit_decide(p_request_id in number, p_action in varchar2, p_note in varchar2, p_valid_to in date default null);
  procedure credit_cancel(p_request_id in number);
end AFD_SAL;
/
create or replace package body AFD_SAL as
  g_depth pls_integer := 0;

  procedure enter accessible by (package AFD_SAL, package AFD_SAL_DOC, package AFD_SAL_FUL, package AFD_SAL_BILL, package AFD_SAL_RET, package AFD_SAL_COM, package AFD_SAL_FIN) is begin g_depth := g_depth + 1; end;
  procedure leave accessible by (package AFD_SAL, package AFD_SAL_DOC, package AFD_SAL_FUL, package AFD_SAL_BILL, package AFD_SAL_RET, package AFD_SAL_COM, package AFD_SAL_FIN) is begin g_depth := greatest(g_depth - 1, 0); end;
  function engine_active return boolean is begin return g_depth > 0; end;

  procedure ensure_settings(p_company_id in number) is
    l_cur varchar2(3); l_cty varchar2(2);
  begin
    select max(base_currency), max(country_code) into l_cur, l_cty from AFD_SAAS_COMPANIES where company_id = p_company_id;
    if l_cur is null then AFD_CORE.fail('Set the company base currency under Configuration before using Sales.'); end if;
    enter;
    begin
      insert into AFD_SAL_SETTINGS (company_id, base_currency, tax_regime)
      select p_company_id, l_cur, case l_cty when 'IN' then 'GST_IN' else 'VAT' end from dual
       where not exists (select 1 from AFD_SAL_SETTINGS where company_id = p_company_id);
    exception
      when dup_val_on_index then null;
      when others then leave; raise;
    end;
    leave;
  end;

  function settings(p_company_id in number) return AFD_SAL_SETTINGS%rowtype is
    s AFD_SAL_SETTINGS%rowtype;
  begin
    begin
      select * into s from AFD_SAL_SETTINGS where company_id = p_company_id;
    exception when no_data_found then
      ensure_settings(p_company_id);
      select * into s from AFD_SAL_SETTINGS where company_id = p_company_id;
    end;
    return s;
  end;

  function has_cap(p_company_id in number, p_capability in varchar2) return boolean is
  begin
    return AFD_CORE.has_access(p_company_id, p_capability, c_module);
  end;

  function has_cap_y(p_company_id in number, p_capability in varchar2) return varchar2 is
  begin
    return case when has_cap(p_company_id, p_capability) then 'Y' else 'N' end;
  end;

  procedure assert_cap(p_company_id in number, p_capability in varchar2) is
  begin
    AFD_CORE.assert_access(p_company_id, p_capability, c_module);
  end;

  procedure assert_any(p_company_id in number, p_caps in varchar2) is
  begin
    AFD_CORE.assert_any(p_company_id, p_caps, c_module);
  end;

  function company_ids_csv(p_capability in varchar2 default 'VIEWER') return varchar2 is
  begin
    return AFD_CORE.company_ids_csv(p_capability, c_module);
  end;

  function my_rep_id(p_company_id in number) return number is
    l number;
  begin
    select max(rep_id) into l from AFD_SAL_REPS
     where company_id = p_company_id and user_name = AFD_CORE.app_user and status = 'ACTIVE';
    return l;
  end;

  function restricted(p_company_id in number) return boolean is
    n pls_integer; l_flag varchar2(1);
  begin
    select max(restrict_rep_access) into l_flag from AFD_SAL_SETTINGS where company_id = p_company_id;
    if nvl(l_flag, 'N') <> 'Y' or AFD_CORE.app_user = AFD_CORE.c_owner or AFD_CORE.is_installer then return false; end if;
    select count(*) into n from AFD_SEC_USER_ACCESS
     where user_name = AFD_CORE.app_user and company_id = p_company_id and module_code = c_module and status = 'ACTIVE'
       and capability in ('ADMIN','APPROVER','CREDIT_CONTROLLER','CUSTOMER_MANAGER','PRICING_MANAGER','DISPATCHER','BILLING_CLERK');
    if n > 0 then return false; end if;
    select count(*) into n from AFD_SEC_USER_ACCESS
     where user_name = AFD_CORE.app_user and company_id = p_company_id and module_code = c_module and status = 'ACTIVE'
       and capability = 'SALES_REP';
    return n > 0;
  end;

  function customer_row_visible(p_company_id in number, p_customer_id in number, p_rep_id in number, p_partner_rep_id in number) return varchar2 is
    l_rep number; n pls_integer;
  begin
    if not has_cap(p_company_id, 'VIEWER') then return 'N'; end if;
    if not restricted(p_company_id) then return 'Y'; end if;
    l_rep := my_rep_id(p_company_id);
    if l_rep is null then return 'N'; end if;
    if p_rep_id = l_rep or p_partner_rep_id = l_rep then return 'Y'; end if;
    select count(*) into n from AFD_SAL_CUST_ASSIGNMENTS
     where customer_id = p_customer_id and (rep_id = l_rep or partner_rep_id = l_rep)
       and trunc(sysdate) between valid_from and nvl(valid_to, date '9999-12-31');
    return case when n > 0 then 'Y' else 'N' end;
  end;

  function customer_visible(p_customer_id in number) return varchar2 is
    c AFD_SAL_CUSTOMERS%rowtype;
  begin
    select * into c from AFD_SAL_CUSTOMERS where customer_id = p_customer_id;
    return customer_row_visible(c.company_id, c.customer_id, c.rep_id, c.partner_rep_id);
  exception when no_data_found then return 'N';
  end;

  procedure assert_customer(p_customer_id in number) is
  begin
    if customer_visible(p_customer_id) <> 'Y' then
      AFD_CORE.fail('You are not authorized to work with this customer.', -20100);
    end if;
  end;

  ---------------------------------------------------------------- validation
  -- GSTIN check character: base-36 weighted sum (factors 1,2 alternating, digits of the product summed in base 36).
  function gstin_check_char(p_first14 in varchar2) return varchar2 is
    c_set constant varchar2(36) := '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ';
    l_sum pls_integer := 0; l_val pls_integer; l_prod pls_integer;
  begin
    for i in 1 .. 14 loop
      l_val := instr(c_set, substr(p_first14, i, 1)) - 1;
      if l_val < 0 then return null; end if;
      l_prod := l_val * case when mod(i, 2) = 0 then 2 else 1 end;
      l_sum := l_sum + trunc(l_prod / 36) + mod(l_prod, 36);
    end loop;
    return substr(c_set, mod(36 - mod(l_sum, 36), 36) + 1, 1);
  end;

  function gstin_error(p_gstin in varchar2, p_mode in varchar2 default 'STRICT') return varchar2 is
    l_st pls_integer;
  begin
    if p_gstin is null or p_mode = 'OFF' then return null; end if;
    if not regexp_like(p_gstin, '^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][0-9A-Z]Z[0-9A-Z]$') then
      return 'GSTIN ' || p_gstin || ' does not have the 15-character GSTIN format (state code, PAN, entity number, Z, check character).';
    end if;
    l_st := to_number(substr(p_gstin, 1, 2));
    if l_st not between 1 and 38 and l_st <> 97 and l_st <> 99 then
      return 'GSTIN ' || p_gstin || ' has an unknown state code ' || substr(p_gstin, 1, 2) || '.';
    end if;
    if p_mode = 'STRICT' and gstin_check_char(substr(p_gstin, 1, 14)) <> substr(p_gstin, 15, 1) then
      return 'GSTIN ' || p_gstin || ' has an invalid check character.';
    end if;
    return null;
  end;

  function pan_error(p_pan in varchar2) return varchar2 is
  begin
    if p_pan is null then return null; end if;
    if not regexp_like(p_pan, '^[A-Z]{5}[0-9]{4}[A-Z]$') then return 'PAN ' || p_pan || ' does not have the PAN format (AAAAA9999A).'; end if;
    return null;
  end;

  function label_customer(p_customer_id in number) return varchar2 is
    l varchar2(300);
  begin
    select max(customer_code || ' - ' || legal_name) into l from AFD_SAL_CUSTOMERS where customer_id = p_customer_id;
    return l;
  end;

  function label_item(p_item_id in number) return varchar2 is
    l varchar2(300);
  begin
    select max(item_code || ' - ' || item_name) into l from AFD_ITEMS where item_id = p_item_id;
    return l;
  end;

  ---------------------------------------------------------------- customers
  function lock_customer(p_customer_id in number) return AFD_SAL_CUSTOMERS%rowtype is
    c AFD_SAL_CUSTOMERS%rowtype;
  begin
    select * into c from AFD_SAL_CUSTOMERS where customer_id = p_customer_id for update;
    return c;
  exception when no_data_found then AFD_CORE.fail('Customer not found.');
  end;

  procedure hist(c in AFD_SAL_CUSTOMERS%rowtype, p_action in varchar2, p_from in varchar2, p_to in varchar2, p_remarks in varchar2) is
  begin
    AFD_CORE.history(c.company_id, 'CUSTOMER', c.customer_id, c.customer_code, p_action, p_from, p_to, p_remarks, c_module);
  end;

  procedure set_lifecycle(c in AFD_SAL_CUSTOMERS%rowtype, p_status in varchar2, p_action in varchar2, p_remarks in varchar2,
                          p_hold_reason in varchar2 default null) is
  begin
    enter;
    begin
      update AFD_SAL_CUSTOMERS
         set lifecycle_status = p_status,
             hold_reason = case when p_status in ('ON_HOLD','BLOCKED') then p_hold_reason end,
             approved_by = case when p_action = 'APPROVED' then AFD_CORE.app_user else approved_by end,
             approved_at = case when p_action = 'APPROVED' then systimestamp else approved_at end
       where customer_id = c.customer_id;
      hist(c, p_action, c.lifecycle_status, p_status, p_remarks);
    exception when others then leave; raise;
    end;
    leave;
  end;

  procedure customer_validate(p_customer_id in number) is
    c AFD_SAL_CUSTOMERS%rowtype; s AFD_SAL_SETTINGS%rowtype; l_err varchar2(400); n pls_integer;
  begin
    select * into c from AFD_SAL_CUSTOMERS where customer_id = p_customer_id;
    s := settings(c.company_id);
    if s.tax_regime = 'GST_IN' and c.customer_type = 'DOMESTIC' then
      if c.gst_reg_type in ('REGULAR','COMPOSITION','SEZ','DEEMED_EXPORT') and c.gstin is null then
        AFD_CORE.fail('Enter the GSTIN of a registered customer (registration type ' || lower(c.gst_reg_type) || ').');
      end if;
      l_err := gstin_error(c.gstin, s.gstin_validation);
      if l_err is not null then AFD_CORE.fail(l_err); end if;
      if c.gstin is not null and c.state_code is not null and substr(c.gstin, 1, 2) <> c.state_code then
        AFD_CORE.fail('The GSTIN state code ' || substr(c.gstin, 1, 2) || ' differs from the customer state code ' || c.state_code || '.');
      end if;
      if c.gstin is not null and c.pan is not null and substr(c.gstin, 3, 10) <> c.pan then
        AFD_CORE.fail('The PAN inside the GSTIN (' || substr(c.gstin, 3, 10) || ') differs from the PAN entered.');
      end if;
      if c.state_code is null then AFD_CORE.fail('Enter the state code (GST place of supply) of a domestic customer.'); end if;
    end if;
    l_err := pan_error(c.pan);
    if l_err is not null then AFD_CORE.fail(l_err); end if;
    if c.customer_type = 'EXPORT' and c.country_code = 'IN' and s.tax_regime = 'GST_IN' then
      AFD_CORE.fail('An export customer must be located outside India.');
    end if;
    select count(*) into n from AFD_SAL_CUST_ADDRESSES where customer_id = c.customer_id and status = 'ACTIVE';
    if n = 0 then AFD_CORE.fail('Add at least one active address before submitting the customer.'); end if;
    for a in (select * from AFD_SAL_CUST_ADDRESSES where customer_id = c.customer_id and status = 'ACTIVE' and gstin is not null) loop
      l_err := gstin_error(a.gstin, s.gstin_validation);
      if l_err is not null then AFD_CORE.fail('Address ' || a.address_name || ': ' || l_err); end if;
    end loop;
  exception when no_data_found then AFD_CORE.fail('Customer not found.');
  end;

  procedure customer_submit(p_customer_id in number, p_request_key in varchar2 default null) is
    c AFD_SAL_CUSTOMERS%rowtype := lock_customer(p_customer_id);
  begin
    assert_any(c.company_id, 'CUSTOMER_MANAGER,SALES_REP');
    assert_customer(c.customer_id);
    AFD_CORE.claim_request(p_request_key, 'SAL_CUST_SUBMIT');
    if c.lifecycle_status not in ('DRAFT','REJECTED') then AFD_CORE.fail('Only draft or rejected customers can be submitted.'); end if;
    customer_validate(c.customer_id);
    enter;
    begin
      if c.customer_code is null then
        update AFD_SAL_CUSTOMERS set customer_code = AFD_CORE.next_doc_no(c.company_id, 'CUSTOMER') where customer_id = c.customer_id
        returning customer_code into c.customer_code;
      end if;
      update AFD_SAL_CUSTOMERS set lifecycle_status = 'PENDING_APPROVAL' where customer_id = c.customer_id;
      hist(c, 'SUBMITTED', c.lifecycle_status, 'PENDING_APPROVAL', null);
      AFD_CORE.approval_start(c.company_id, c_module, 'CUSTOMER', c.customer_id, c.customer_code,
                              c.credit_limit, c.currency_code, null);
    exception when others then leave; raise;
    end;
    leave;
  end;

  -- Called by AFD_SAL_DOC.approval_decide once the approval workflow has an outcome.
  procedure customer_decide(p_customer_id in number, p_action in varchar2, p_comments in varchar2) accessible by (package AFD_SAL_DOC) is
    c AFD_SAL_CUSTOMERS%rowtype := lock_customer(p_customer_id);
  begin
    if c.lifecycle_status <> 'PENDING_APPROVAL' then AFD_CORE.fail('The customer is not awaiting approval.'); end if;
    if p_action = 'APPROVED' then
      set_lifecycle(c, 'ACTIVE', 'APPROVED', p_comments);
    elsif p_action = 'REJECTED' then
      set_lifecycle(c, 'REJECTED', 'REJECTED', p_comments);
    end if;
  end;

  procedure customer_hold(p_customer_id in number, p_reason in varchar2) is
    c AFD_SAL_CUSTOMERS%rowtype := lock_customer(p_customer_id);
  begin
    assert_cap(c.company_id, 'CREDIT_CONTROLLER');
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for the hold.'); end if;
    if c.lifecycle_status <> 'ACTIVE' then AFD_CORE.fail('Only active customers can be put on hold.'); end if;
    set_lifecycle(c, 'ON_HOLD', 'HOLD', p_reason, p_reason);
    AFD_CORE.notify(c.company_id, 'SALES', 'Customer on hold: ' || c.customer_code, p_reason, p_capability => 'SALES_REP',
                    p_doc_type => 'CUSTOMER', p_doc_id => c.customer_id);
  end;

  procedure customer_release(p_customer_id in number, p_reason in varchar2) is
    c AFD_SAL_CUSTOMERS%rowtype := lock_customer(p_customer_id);
  begin
    assert_cap(c.company_id, 'CREDIT_CONTROLLER');
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for the release.'); end if;
    if c.lifecycle_status not in ('ON_HOLD','BLOCKED') then AFD_CORE.fail('Only customers on hold or blocked can be released.'); end if;
    if c.updated_by = AFD_CORE.app_user and c.lifecycle_status = 'BLOCKED'
       and not AFD_CORE.self_approval_effective(c.company_id, AFD_CORE.app_user, 'CREDIT_CONTROLLER', c_module) then
      AFD_CORE.fail('Segregation of duties: another credit controller must release a customer you blocked.', -20100);
    end if;
    set_lifecycle(c, 'ACTIVE', 'RELEASED', p_reason);
  end;

  procedure customer_block(p_customer_id in number, p_reason in varchar2) is
    c AFD_SAL_CUSTOMERS%rowtype := lock_customer(p_customer_id);
  begin
    assert_cap(c.company_id, 'CREDIT_CONTROLLER');
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for blocking.'); end if;
    if c.lifecycle_status not in ('ACTIVE','ON_HOLD') then AFD_CORE.fail('Only active or held customers can be blocked.'); end if;
    set_lifecycle(c, 'BLOCKED', 'BLOCKED', p_reason, p_reason);
  end;

  procedure customer_deactivate(p_customer_id in number, p_reason in varchar2) is
    c AFD_SAL_CUSTOMERS%rowtype := lock_customer(p_customer_id); n pls_integer;
  begin
    assert_cap(c.company_id, 'CUSTOMER_MANAGER');
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for deactivating.'); end if;
    select count(*) into n from AFD_SAL_ORDERS
     where customer_id = c.customer_id and doc_status in ('SUBMITTED','APPROVED','CONFIRMED','PARTIALLY_DISPATCHED','AMENDMENT');
    if n > 0 then AFD_CORE.fail('The customer has ' || n || ' open sales order(s). Close or cancel them first.'); end if;
    set_lifecycle(c, 'INACTIVE', 'DEACTIVATED', p_reason);
  end;

  procedure customer_reactivate(p_customer_id in number, p_reason in varchar2) is
    c AFD_SAL_CUSTOMERS%rowtype := lock_customer(p_customer_id);
  begin
    assert_cap(c.company_id, 'CUSTOMER_MANAGER');
    if c.lifecycle_status <> 'INACTIVE' then AFD_CORE.fail('Only inactive customers can be reactivated.'); end if;
    -- Reactivation goes through approval again.
    set_lifecycle(c, 'DRAFT', 'REACTIVATED', p_reason);
  end;

  procedure customer_reassign(p_customer_id in number, p_rep_id in number, p_territory_id in number,
                              p_partner_rep_id in number, p_reason in varchar2) is
    c AFD_SAL_CUSTOMERS%rowtype := lock_customer(p_customer_id);
  begin
    assert_cap(c.company_id, 'CUSTOMER_MANAGER');
    enter;
    begin
      update AFD_SAL_CUST_ASSIGNMENTS set valid_to = greatest(valid_from, trunc(sysdate) - 1)
       where customer_id = c.customer_id and valid_to is null;
      insert into AFD_SAL_CUST_ASSIGNMENTS (company_id, customer_id, rep_id, territory_id, partner_rep_id, valid_from, reason)
      values (c.company_id, c.customer_id, p_rep_id, p_territory_id, p_partner_rep_id, trunc(sysdate), p_reason);
      update AFD_SAL_CUSTOMERS set rep_id = p_rep_id, territory_id = p_territory_id, partner_rep_id = p_partner_rep_id
       where customer_id = c.customer_id;
      hist(c, 'REASSIGNED', null, null, p_reason);
    exception when others then leave; raise;
    end;
    leave;
  end;

  procedure assert_customer_active(p_customer_id in number) is
    c AFD_SAL_CUSTOMERS%rowtype;
  begin
    select * into c from AFD_SAL_CUSTOMERS where customer_id = p_customer_id;
    if c.lifecycle_status <> 'ACTIVE' then
      AFD_CORE.fail('Customer ' || c.customer_code || ' is ' || lower(replace(c.lifecycle_status, '_', ' '))
                    || case when c.hold_reason is not null then ' (' || c.hold_reason || ')' end || '.');
    end if;
  exception when no_data_found then AFD_CORE.fail('Customer not found.');
  end;

  ---------------------------------------------------------------- credit
  function exposure(p_customer_id in number, p_exclude_order_id in number default null) return number is
    l_orders number; l_unbilled number; l_inv number; l_cn number; l_dn number;
  begin
    -- Open order value not yet dispatched (stock lines) or not yet invoiced (service lines), pro rata to the line total.
    select nvl(sum(round(l.line_total * (l.quantity - l.cancelled_qty - case when l.is_stock = 'Y' then l.dispatched_qty else l.invoiced_qty end)
                         / l.quantity, 4) * o.exchange_rate), 0)
      into l_orders
      from AFD_SAL_ORDERS o join AFD_SAL_ORDER_LINES l on l.order_id = o.order_id
     where o.customer_id = p_customer_id and o.doc_status in ('CONFIRMED','PARTIALLY_DISPATCHED','AMENDMENT')
       and (p_exclude_order_id is null or o.order_id <> p_exclude_order_id) and l.line_status not in ('CANCELLED','CLOSED');
    -- Dispatched but not yet invoiced.
    select nvl(sum(round(l.line_total * (d.quantity - d.invoiced_qty) / l.quantity, 4) * o.exchange_rate), 0)
      into l_unbilled
      from AFD_SAL_DELIVERY_LINES d
      join AFD_SAL_DELIVERIES h on h.delivery_id = d.delivery_id
      join AFD_SAL_ORDER_LINES l on l.order_line_id = d.order_line_id
      join AFD_SAL_ORDERS o on o.order_id = l.order_id
     where h.customer_id = p_customer_id and h.doc_status in ('DISPATCHED','DELIVERED') and d.line_status = 'DISPATCHED';
    select nvl(sum(total_amount_base), 0) into l_inv from AFD_SAL_INVOICES where customer_id = p_customer_id and doc_status = 'POSTED';
    select nvl(sum(case note_kind when 'CREDIT' then total_amount_base end), 0),
           nvl(sum(case note_kind when 'DEBIT' then total_amount_base end), 0)
      into l_cn, l_dn
      from AFD_SAL_NOTES where customer_id = p_customer_id and doc_status = 'POSTED';
    return round(l_orders + l_unbilled + l_inv - l_cn + l_dn, 4);
  end;

  function credit_limit_base(p_customer_id in number) return number is
    c AFD_SAL_CUSTOMERS%rowtype; l_base varchar2(3);
  begin
    select * into c from AFD_SAL_CUSTOMERS where customer_id = p_customer_id;
    l_base := AFD_CORE.base_currency(c.company_id);
    return round(c.credit_limit * AFD_CORE.fx_rate(c.company_id, c.currency_code, l_base, trunc(sysdate)), 4);
  end;

  function credit_limit_base_or_null(p_customer_id in number) return number is
  begin
    return credit_limit_base(p_customer_id);
  exception when others then
    if sqlcode between -20999 and -20000 then return null; end if;
    raise;
  end;

  function exposure_json(p_customer_id in number) return clob is
    c AFD_SAL_CUSTOMERS%rowtype; l clob; l_exp number; l_lim number;
  begin
    select * into c from AFD_SAL_CUSTOMERS where customer_id = p_customer_id;
    assert_customer(p_customer_id);
    l_exp := exposure(p_customer_id);
    l_lim := credit_limit_base(p_customer_id);
    select json_object('customer_id' value c.customer_id, 'customer' value c.customer_code,
                       'currency' value AFD_CORE.base_currency(c.company_id),
                       'exposure' value l_exp, 'credit_limit' value l_lim, 'available' value l_lim - l_exp,
                       'status' value c.lifecycle_status,
                       'basis' value 'PROVISIONAL: Sales orders, dispatches, invoices and notes only; no receipts are recorded until Finance is installed.'
                       returning clob) into l from dual;
    return l;
  end;

  function credit_status(p_customer_id in number, p_amount_base in number, p_exclude_order_id in number default null) return varchar2 is
    c AFD_SAL_CUSTOMERS%rowtype; s AFD_SAL_SETTINGS%rowtype; l_tol number; l_lim number; l_exp number;
  begin
    select * into c from AFD_SAL_CUSTOMERS where customer_id = p_customer_id;
    s := settings(c.company_id);
    if s.credit_check = 'OFF' then return 'NOT_REQUIRED'; end if;
    if c.lifecycle_status in ('ON_HOLD','BLOCKED') then return 'HOLD'; end if;
    select nvl(max(tolerance_pct), 0) into l_tol from AFD_SAL_CREDIT_POLICIES
     where company_id = c.company_id and risk_class = c.risk_class;
    l_lim := credit_limit_base(p_customer_id);
    l_exp := exposure(p_customer_id, p_exclude_order_id) + nvl(p_amount_base, 0);
    if l_exp <= l_lim then return 'WITHIN'; end if;
    if l_exp <= l_lim * (1 + l_tol / 100) or s.credit_check = 'WARN' then return 'WARNING'; end if;
    return 'HOLD';
  end;

  function credit_request(p_customer_id in number, p_kind in varchar2, p_order_id in number, p_requested_limit in number,
                          p_requested_days in number, p_reason in varchar2, p_request_key in varchar2 default null) return number is
    c AFD_SAL_CUSTOMERS%rowtype; l_id number; l_amt number; n pls_integer;
  begin
    select * into c from AFD_SAL_CUSTOMERS where customer_id = p_customer_id;
    assert_any(c.company_id, 'SALES_REP,CUSTOMER_MANAGER,CREDIT_CONTROLLER');
    assert_customer(p_customer_id);
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for the request.'); end if;
    AFD_CORE.claim_request(p_request_key, 'SAL_CREDIT_REQUEST');
    if p_kind = 'OVERRIDE' then
      -- The credit check is live: the request is allowed when the order would be held now (not on a stored status).
      select max(total_amount_base) into l_amt from AFD_SAL_ORDERS
       where order_id = p_order_id and customer_id = p_customer_id and doc_status in ('DRAFT','SUBMITTED','APPROVED','REJECTED');
      if l_amt is null then AFD_CORE.fail('The order is not an open order of this customer.'); end if;
      if credit_status(p_customer_id, l_amt, p_order_id) <> 'HOLD' then
        AFD_CORE.fail('The order is within the customer''s credit limit; no override is needed.');
      end if;
      select count(*) into n from AFD_SAL_CREDIT_REQUESTS where order_id = p_order_id and req_status = 'PENDING';
      if n > 0 then AFD_CORE.fail('A credit override request for this order is already pending.', -20101); end if;
    elsif p_kind = 'LIMIT_CHANGE' then
      if p_requested_limit is null and p_requested_days is null then AFD_CORE.fail('Enter the requested limit or credit days.'); end if;
    else
      AFD_CORE.fail('Unknown credit request type.');
    end if;
    enter;
    begin
      insert into AFD_SAL_CREDIT_REQUESTS (company_id, request_no, request_kind, customer_id, order_id, current_limit, requested_limit,
                                           current_days, requested_days, exposure, order_amount, reason, requested_by)
      values (c.company_id, AFD_CORE.next_doc_no(c.company_id, 'CREDIT_REQUEST'), p_kind, c.customer_id,
              case when p_kind = 'OVERRIDE' then p_order_id end, c.credit_limit, p_requested_limit, c.credit_days, p_requested_days,
              exposure(c.customer_id, p_order_id), l_amt, p_reason, AFD_CORE.app_user)
      returning request_id into l_id;
      AFD_CORE.notify(c.company_id, 'APPROVAL', 'Credit request for ' || c.customer_code,
                      initcap(replace(p_kind, '_', ' ')) || ': ' || p_reason, p_capability => 'CREDIT_CONTROLLER',
                      p_doc_type => 'CREDIT_REQUEST', p_doc_id => l_id);
    exception when others then leave; raise;
    end;
    leave;
    return l_id;
  exception when no_data_found then AFD_CORE.fail('Customer not found.');
  end;

  procedure credit_decide(p_request_id in number, p_action in varchar2, p_note in varchar2, p_valid_to in date default null) is
    r AFD_SAL_CREDIT_REQUESTS%rowtype; c AFD_SAL_CUSTOMERS%rowtype;
  begin
    select * into r from AFD_SAL_CREDIT_REQUESTS where request_id = p_request_id for update;
    assert_cap(r.company_id, 'CREDIT_CONTROLLER');
    if r.req_status <> 'PENDING' then AFD_CORE.fail('The request is not pending.'); end if;
    if r.requested_by = AFD_CORE.app_user
       and not AFD_CORE.self_approval_effective(r.company_id, AFD_CORE.app_user, 'CREDIT_CONTROLLER', c_module) then
      AFD_CORE.fail('Segregation of duties: you cannot decide a credit request you raised.', -20100);
    end if;
    if p_action not in ('APPROVE','REJECT') then AFD_CORE.fail('Unknown action.'); end if;
    if p_action = 'REJECT' and trim(p_note) is null then AFD_CORE.fail('Enter the reason for the rejection.'); end if;
    enter;
    begin
      update AFD_SAL_CREDIT_REQUESTS
         set req_status = case p_action when 'APPROVE' then 'APPROVED' else 'REJECTED' end,
             decided_by = AFD_CORE.app_user, decided_at = systimestamp, decision_note = p_note,
             valid_to = case when p_action = 'APPROVE' and request_kind = 'OVERRIDE' then nvl(p_valid_to, trunc(sysdate) + 7) end
       where request_id = r.request_id;
      if p_action = 'APPROVE' and r.request_kind = 'LIMIT_CHANGE' then
        select * into c from AFD_SAL_CUSTOMERS where customer_id = r.customer_id for update;
        update AFD_SAL_CUSTOMERS set credit_limit = nvl(r.requested_limit, credit_limit), credit_days = nvl(r.requested_days, credit_days)
         where customer_id = r.customer_id;
        hist(c, 'CREDIT_LIMIT_CHANGED', to_char(c.credit_limit) || ' / ' || c.credit_days || 'd',
             to_char(nvl(r.requested_limit, c.credit_limit)) || ' / ' || nvl(r.requested_days, c.credit_days) || 'd', r.request_no);
      end if;
      AFD_CORE.history(r.company_id, 'CREDIT_REQUEST', r.request_id, r.request_no, p_action || 'D', 'PENDING',
                       case p_action when 'APPROVE' then 'APPROVED' else 'REJECTED' end, p_note, c_module);
      AFD_CORE.notify(r.company_id, 'SALES', 'Credit request ' || r.request_no || ' ' || lower(p_action) || 'd', p_note,
                      p_user => r.requested_by, p_doc_type => 'CREDIT_REQUEST', p_doc_id => r.request_id);
    exception when others then leave; raise;
    end;
    leave;
  exception when no_data_found then AFD_CORE.fail('Credit request not found.');
  end;

  procedure credit_cancel(p_request_id in number) is
    r AFD_SAL_CREDIT_REQUESTS%rowtype;
  begin
    select * into r from AFD_SAL_CREDIT_REQUESTS where request_id = p_request_id for update;
    if r.requested_by <> AFD_CORE.app_user then assert_cap(r.company_id, 'CREDIT_CONTROLLER'); end if;
    if r.req_status <> 'PENDING' then AFD_CORE.fail('Only pending requests can be cancelled.'); end if;
    enter;
    begin
      update AFD_SAL_CREDIT_REQUESTS set req_status = 'CANCELLED' where request_id = r.request_id;
    exception when others then leave; raise;
    end;
    leave;
  exception when no_data_found then AFD_CORE.fail('Credit request not found.');
  end;
end AFD_SAL;
/
