-- Al Fattah ERP — Sales documents: enquiries, quotations (revisions, approval, acceptance, conversion), contracts
-- and blanket agreements (approval, releases, amendments), sales orders (submission, approval, credit check,
-- confirmation with stock reservation, amendment, cancellation, closing) and the Sales approval callback.
-- Every transition locks the document row, checks the capability and the expected row version where a page
-- supplies one, records AFD_DOC_HISTORY and refuses transitions that are not allowed from the current status.
create or replace package AFD_SAL_DOC authid definer as
  ---------------------------------------------------------------- enquiries
  procedure enquiry_lost(p_enquiry_id in number, p_reason in varchar2, p_remarks in varchar2);
  procedure enquiry_cancel(p_enquiry_id in number, p_reason in varchar2);
  procedure enquiry_reopen(p_enquiry_id in number);
  function  enquiry_to_quote(p_enquiry_id in number, p_customer_id in number default null, p_request_key in varchar2 default null) return number;

  ---------------------------------------------------------------- quotations
  -- New draft quotation for an active customer with the customer's defaults (addresses, terms, price list, validity).
  function  quote_create(p_company_id in number, p_customer_id in number, p_branch_id in number default null,
                         p_customer_reference in varchar2 default null, p_request_key in varchar2 default null) return number;
  procedure quote_recalc(p_quote_id in number);
  procedure quote_submit(p_quote_id in number, p_row_version in number default null, p_request_key in varchar2 default null);
  procedure quote_accept(p_quote_id in number, p_reference in varchar2, p_accepted_on in date default trunc(sysdate));
  procedure quote_customer_reject(p_quote_id in number, p_reason in varchar2);
  function  quote_revise(p_quote_id in number, p_reason in varchar2) return number;
  procedure quote_cancel(p_quote_id in number, p_reason in varchar2);
  function  quote_expire(p_company_id in number) return number;
  -- p_lines: null converts every open quantity; otherwise "quote_line_id:qty,quote_line_id:qty".
  function  quote_to_order(p_quote_id in number, p_lines in varchar2 default null, p_customer_po in varchar2 default null,
                           p_request_key in varchar2 default null) return number;

  ---------------------------------------------------------------- contracts and blanket agreements
  procedure contract_submit(p_contract_id in number, p_row_version in number default null, p_request_key in varchar2 default null);
  procedure contract_amend(p_contract_id in number, p_reason in varchar2);
  procedure contract_close(p_contract_id in number, p_reason in varchar2);
  procedure contract_cancel(p_contract_id in number, p_reason in varchar2);
  function  contract_expire(p_company_id in number) return number;
  -- p_lines: "contract_line_id:qty,..." (required).
  function  contract_release(p_contract_id in number, p_lines in varchar2, p_customer_po in varchar2 default null,
                             p_request_key in varchar2 default null) return number;

  ---------------------------------------------------------------- sales orders
  -- New draft direct, export or service order with the customer's defaults (addresses, terms, warehouse).
  function  order_create(p_company_id in number, p_customer_id in number, p_order_type in varchar2 default 'DIRECT',
                         p_customer_po in varchar2 default null, p_branch_id in number default null,
                         p_request_key in varchar2 default null) return number;
  procedure order_recalc(p_order_id in number);
  procedure order_submit(p_order_id in number, p_row_version in number default null, p_request_key in varchar2 default null);
  procedure order_confirm(p_order_id in number, p_request_key in varchar2 default null);
  procedure order_reopen(p_order_id in number);
  procedure order_amend(p_order_id in number, p_reason in varchar2);
  procedure order_submit_amendment(p_order_id in number, p_request_key in varchar2 default null);
  procedure order_cancel(p_order_id in number, p_reason in varchar2);
  procedure order_close(p_order_id in number, p_reason in varchar2);
  procedure order_refresh_status(p_order_id in number);
  -- Live credit status of an order (not stored): WITHIN, WARNING, HOLD, OVERRIDDEN or NOT_REQUIRED.
  function  order_credit_status(p_order_id in number) return varchar2;

  ---------------------------------------------------------------- approvals (every Sales document type)
  procedure approval_decide(p_task_id in number, p_action in varchar2, p_comments in varchar2, p_request_key in varchar2 default null);
  function  status_of(p_doc_type in varchar2, p_doc_id in number) return varchar2;
end AFD_SAL_DOC;
/
create or replace package body AFD_SAL_DOC as
  c_mod constant varchar2(30) := 'SALES';
  type t_pair is record (id number, qty number);
  type t_pairs is table of t_pair index by pls_integer;

  function order_no_of(p_order_id in number) return varchar2 is
    l varchar2(60);
  begin
    select max(order_no) into l from AFD_SAL_ORDERS where order_id = p_order_id;
    return l;
  end;

  function item_base_unit(p_item_id in number) return number is
    l number;
  begin
    select base_unit_id into l from AFD_ITEMS where item_id = p_item_id;
    return l;
  end;

  function pl_min_price(p_price_line_id in number) return number is
    l number;
  begin
    select max(min_price) into l from AFD_SAL_PRICE_LINES where price_line_id = p_price_line_id;
    return l;
  end;

  function pl_max_disc(p_price_line_id in number) return number is
    l number;
  begin
    select max(max_discount_pct) into l from AFD_SAL_PRICE_LINES where price_line_id = p_price_line_id;
    return l;
  end;

  function agreed_disc(p_quote_line_id in number, p_contract_line_id in number) return number is
    l number;
  begin
    select coalesce((select discount_pct from AFD_SAL_QUOTE_LINES where quote_line_id = p_quote_line_id),
                    (select discount_pct from AFD_SAL_CONTRACT_LINES where contract_line_id = p_contract_line_id))
      into l from dual;
    return l;
  end;

  procedure enter is begin AFD_SAL.enter; end;
  procedure leave is begin AFD_SAL.leave; end;

  procedure hist(p_co in number, p_type in varchar2, p_id in number, p_no in varchar2, p_action in varchar2,
                 p_from in varchar2 default null, p_to in varchar2 default null, p_remarks in varchar2 default null) is
  begin
    AFD_CORE.history(p_co, p_type, p_id, p_no, p_action, p_from, p_to, p_remarks, c_mod);
  end;

  function base_rate(p_company_id in number, p_currency in varchar2, p_date in date) return number is
    l_base varchar2(3) := AFD_CORE.base_currency(p_company_id);
  begin
    return case when p_currency = l_base then 1 else AFD_CORE.fx_rate(p_company_id, p_currency, l_base, p_date) end;
  end;

  -- "id:qty,id:qty" parsed into pairs.
  function pairs(p_lines in varchar2) return t_pairs is
    r t_pairs; n pls_integer := 0;
  begin
    for x in (select trim(column_value) v from table(apex_string.split(p_lines, ',')) where trim(column_value) is not null) loop
      if not regexp_like(x.v, '^[0-9]+:[0-9]+(\.[0-9]+)?$') then AFD_CORE.fail('Line selection "' || x.v || '" is not "line:quantity".'); end if;
      n := n + 1;
      r(n).id := to_number(substr(x.v, 1, instr(x.v, ':') - 1));
      r(n).qty := to_number(substr(x.v, instr(x.v, ':') + 1), '9999999999999990D999999', 'NLS_NUMERIC_CHARACTERS=''.,''');
      if r(n).qty <= 0 then AFD_CORE.fail('Quantities to convert must be greater than zero.'); end if;
    end loop;
    if n = 0 then AFD_CORE.fail('Choose at least one line and quantity.'); end if;
    return r;
  end;

  -- The customer's default active address of the kind (BILLING or SHIPPING; BOTH serves either), else the first one.
  function default_address(p_customer_id in number, p_kind in varchar2) return number is
    l_id number;
  begin
    select max(address_id) keep (dense_rank first order by case when is_default = 'Y' then 0 else 1 end,
                                 case when address_type = p_kind then 0 else 1 end, address_id)
      into l_id from AFD_SAL_CUST_ADDRESSES
     where customer_id = p_customer_id and status = 'ACTIVE' and address_type in (p_kind, 'BOTH');
    return l_id;
  end;

  ---------------------------------------------------------------- creation from pages
  -- Plain inserts (not engine): the guard triggers check the capability, the customer and the initial state.
  function customer_for_new_doc(p_company_id in number, p_customer_id in number) return AFD_SAL_CUSTOMERS%rowtype is
    c AFD_SAL_CUSTOMERS%rowtype;
  begin
    AFD_SAL.assert_cap(p_company_id, 'SALES_REP');
    select * into c from AFD_SAL_CUSTOMERS where customer_id = p_customer_id and company_id = p_company_id;
    AFD_SAL.assert_customer(c.customer_id);
    AFD_SAL.assert_customer_active(c.customer_id);
    return c;
  exception when no_data_found then AFD_CORE.fail('Customer not found in this company.');
  end;

  function quote_create(p_company_id in number, p_customer_id in number, p_branch_id in number default null,
                        p_customer_reference in varchar2 default null, p_request_key in varchar2 default null) return number is
    c AFD_SAL_CUSTOMERS%rowtype := customer_for_new_doc(p_company_id, p_customer_id); s AFD_SAL_SETTINGS%rowtype; l_id number;
    l_bill number := default_address(p_customer_id, 'BILLING'); l_ship number := default_address(p_customer_id, 'SHIPPING');
  begin
    AFD_CORE.claim_request(p_request_key, 'SAL_QUOTE_CREATE');
    s := AFD_SAL.settings(p_company_id);
    insert into AFD_SAL_QUOTES (company_id, branch_id, quote_date, valid_to, customer_id, bill_to_id, ship_to_id, rep_id, currency_code,
                                payment_term_id, incoterm_code, price_list_id, customer_reference)
    values (p_company_id, p_branch_id, trunc(sysdate), trunc(sysdate) + s.quote_validity_days, c.customer_id, l_bill, l_ship, c.rep_id,
            c.currency_code, nvl(c.payment_term_id, s.default_payment_term_id), c.incoterm_code, c.price_list_id, p_customer_reference)
    returning quote_id into l_id;
    return l_id;
  end;

  function order_create(p_company_id in number, p_customer_id in number, p_order_type in varchar2 default 'DIRECT',
                        p_customer_po in varchar2 default null, p_branch_id in number default null,
                        p_request_key in varchar2 default null) return number is
    c AFD_SAL_CUSTOMERS%rowtype := customer_for_new_doc(p_company_id, p_customer_id); s AFD_SAL_SETTINGS%rowtype; l_id number;
    l_bill number := default_address(p_customer_id, 'BILLING'); l_ship number := default_address(p_customer_id, 'SHIPPING');
  begin
    if nvl(p_order_type, 'X') not in ('DIRECT','EXPORT','SERVICE') then
      AFD_CORE.fail('Choose a direct, export or service order. Orders from quotations, contracts and returns are created by their conversion actions.');
    end if;
    AFD_CORE.claim_request(p_request_key, 'SAL_ORDER_CREATE');
    s := AFD_SAL.settings(p_company_id);
    insert into AFD_SAL_ORDERS (company_id, branch_id, order_type, customer_id, customer_po_no, customer_po_date, bill_to_id, ship_to_id,
                                rep_id, partner_rep_id, channel_id, currency_code, price_list_id, payment_term_id, incoterm_code, warehouse_id)
    values (p_company_id, p_branch_id, p_order_type, c.customer_id, p_customer_po, case when p_customer_po is not null then trunc(sysdate) end,
            l_bill, l_ship, c.rep_id, c.partner_rep_id, c.channel_id, c.currency_code, c.price_list_id,
            nvl(c.payment_term_id, s.default_payment_term_id), c.incoterm_code, s.default_warehouse_id)
    returning order_id into l_id;
    return l_id;
  end;

  ---------------------------------------------------------------- enquiries
  function lock_enq(p_id in number) return AFD_SAL_ENQUIRIES%rowtype is
    e AFD_SAL_ENQUIRIES%rowtype;
  begin
    select * into e from AFD_SAL_ENQUIRIES where enquiry_id = p_id for update;
    AFD_SAL.assert_any(e.company_id, 'SALES_REP');
    if e.customer_id is not null then AFD_SAL.assert_customer(e.customer_id); end if;
    return e;
  exception when no_data_found then AFD_CORE.fail('Enquiry not found.');
  end;

  procedure enq_status(e in AFD_SAL_ENQUIRIES%rowtype, p_status in varchar2, p_action in varchar2, p_remarks in varchar2) is
  begin
    enter;
    begin
      update AFD_SAL_ENQUIRIES set doc_status = p_status where enquiry_id = e.enquiry_id;
      hist(e.company_id, 'SALES_ENQUIRY', e.enquiry_id, e.enquiry_no, p_action, e.doc_status, p_status, p_remarks);
    exception when others then leave; raise;
    end;
    leave;
  end;

  procedure enquiry_lost(p_enquiry_id in number, p_reason in varchar2, p_remarks in varchar2) is
    e AFD_SAL_ENQUIRIES%rowtype := lock_enq(p_enquiry_id);
  begin
    if e.doc_status not in ('OPEN','QUOTED') then AFD_CORE.fail('Only open or quoted enquiries can be marked lost.'); end if;
    if p_reason is null then AFD_CORE.fail('Choose the reason the enquiry was lost.'); end if;
    enter;
    begin
      update AFD_SAL_ENQUIRIES set lost_reason = p_reason, lost_remarks = p_remarks, probability_pct = 0 where enquiry_id = e.enquiry_id;
    exception when others then leave; raise;
    end;
    leave;
    enq_status(e, 'LOST', 'LOST', p_reason || nvl2(p_remarks, ': ' || p_remarks, ''));
  end;

  procedure enquiry_cancel(p_enquiry_id in number, p_reason in varchar2) is
    e AFD_SAL_ENQUIRIES%rowtype := lock_enq(p_enquiry_id);
  begin
    if e.doc_status <> 'OPEN' then AFD_CORE.fail('Only open enquiries can be cancelled.'); end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for cancelling.'); end if;
    enq_status(e, 'CANCELLED', 'CANCELLED', p_reason);
  end;

  procedure enquiry_reopen(p_enquiry_id in number) is
    e AFD_SAL_ENQUIRIES%rowtype := lock_enq(p_enquiry_id);
  begin
    if e.doc_status not in ('LOST','CANCELLED') then AFD_CORE.fail('Only lost or cancelled enquiries can be reopened.'); end if;
    enq_status(e, 'OPEN', 'REOPENED', null);
  end;

  function enquiry_to_quote(p_enquiry_id in number, p_customer_id in number default null, p_request_key in varchar2 default null) return number is
    e AFD_SAL_ENQUIRIES%rowtype := lock_enq(p_enquiry_id); l_cus number; l_id number; l_bill number; l_ship number; s AFD_SAL_SETTINGS%rowtype; c AFD_SAL_CUSTOMERS%rowtype;
  begin
    if e.doc_status not in ('OPEN','QUOTED') then AFD_CORE.fail('Only open enquiries can be quoted.'); end if;
    l_cus := nvl(p_customer_id, e.customer_id);
    if l_cus is null then AFD_CORE.fail('Create the prospect as a customer first, then choose it.'); end if;
    select * into c from AFD_SAL_CUSTOMERS where customer_id = l_cus and company_id = e.company_id;
    AFD_SAL.assert_customer(l_cus);
    if c.lifecycle_status in ('BLOCKED','INACTIVE','REJECTED') then
      AFD_CORE.fail('Customer ' || c.customer_code || ' is ' || lower(c.lifecycle_status) || '.');
    end if;
    AFD_CORE.claim_request(p_request_key, 'SAL_ENQ_QUOTE');
    s := AFD_SAL.settings(e.company_id);
    enter;
    begin
      l_bill := default_address(l_cus, 'BILLING'); l_ship := default_address(l_cus, 'SHIPPING');
      insert into AFD_SAL_QUOTES (company_id, branch_id, quote_date, valid_to, enquiry_id, customer_id, bill_to_id, ship_to_id, rep_id,
                                  currency_code, payment_term_id, incoterm_code, price_list_id)
      values (e.company_id, e.branch_id, trunc(sysdate), trunc(sysdate) + s.quote_validity_days, e.enquiry_id, l_cus, l_bill, l_ship,
              nvl(e.rep_id, c.rep_id), e.currency_code, c.payment_term_id, c.incoterm_code, c.price_list_id)
      returning quote_id into l_id;
      insert into AFD_SAL_QUOTE_LINES (company_id, quote_id, line_no, item_id, description, unit_id, quantity, unit_price,
                                       price_source, enquiry_line_id, delivery_date)
      select e.company_id, l_id, l.line_no, l.item_id, l.description, nvl(l.unit_id, nvl(i.sales_unit_id, i.base_unit_id)), l.quantity,
             null, 'LIST', l.enquiry_line_id, l.required_by
        from AFD_SAL_ENQUIRY_LINES l join AFD_ITEMS i on i.item_id = l.item_id
       where l.enquiry_id = e.enquiry_id and l.item_id is not null;
      update AFD_SAL_ENQUIRIES set doc_status = 'QUOTED', customer_id = l_cus where enquiry_id = e.enquiry_id;
      hist(e.company_id, 'SALES_ENQUIRY', e.enquiry_id, e.enquiry_no, 'QUOTED', e.doc_status, 'QUOTED', null);
    exception when others then leave; raise;
    end;
    leave;
    quote_recalc(l_id);
    return l_id;
  exception when no_data_found then AFD_CORE.fail('Customer not found in this company.');
  end;

  ---------------------------------------------------------------- quotations
  function lock_quote(p_id in number) return AFD_SAL_QUOTES%rowtype is
    q AFD_SAL_QUOTES%rowtype;
  begin
    select * into q from AFD_SAL_QUOTES where quote_id = p_id for update;
    AFD_SAL.assert_customer(q.customer_id);
    return q;
  exception when no_data_found then AFD_CORE.fail('Quotation not found.');
  end;

  procedure quote_status(q in AFD_SAL_QUOTES%rowtype, p_status in varchar2, p_action in varchar2, p_remarks in varchar2 default null) is
  begin
    enter;
    begin
      update AFD_SAL_QUOTES set doc_status = p_status where quote_id = q.quote_id;
      hist(q.company_id, 'SALES_QUOTATION', q.quote_id, q.quote_no || case when q.revision_no > 0 then '/R' || q.revision_no end,
           p_action, q.doc_status, p_status, p_remarks);
    exception when others then leave; raise;
    end;
    leave;
  end;

  procedure quote_recalc(p_quote_id in number) is
    q AFD_SAL_QUOTES%rowtype; c AFD_SAL_PRICE.t_calc; p AFD_SAL_PRICE.t_price; l_rule number; l_pct number; l_tax number; l_hsn varchar2(8);
    l_cess number; l_rate number; l_reason varchar2(400); l_any varchar2(400); l_editable boolean;
    t_g number := 0; t_d number := 0; t_t number := 0; t_c number := 0; t_s number := 0; t_i number := 0; t_ce number := 0; t_v number := 0;
  begin
    select * into q from AFD_SAL_QUOTES where quote_id = p_quote_id for update;
    l_editable := q.doc_status = 'DRAFT';
    enter;
    begin
      if l_editable then
        q.supply_type := AFD_SAL_PRICE.supply_type(q.company_id, q.customer_id, q.ship_to_id);
        q.place_of_supply := AFD_SAL_PRICE.place_of_supply(q.company_id, q.customer_id, q.ship_to_id);
        begin q.exchange_rate := base_rate(q.company_id, q.currency_code, q.quote_date); exception when others then null; end;
      end if;
      for l in (select * from AFD_SAL_QUOTE_LINES where quote_id = p_quote_id order by line_no for update) loop
        if l_editable then
          if (l.list_price is null or l.unit_price is null) and l.price_source in ('LIST','MANUAL') then
            p := AFD_SAL_PRICE.resolve(q.company_id, q.customer_id, l.item_id, l.unit_id, l.quantity, q.currency_code, q.quote_date);
            l.price_list_id := p.price_list_id; l.price_line_id := p.price_line_id; l.list_price := p.list_price;
            if l.unit_price is null then
              l.unit_price := p.unit_price;
              l.price_source := case when p.unit_price is null then 'MANUAL' else 'LIST' end;
              if p.tax_inclusive = 'Y' then q.price_includes_tax := 'Y'; end if;
            elsif p.unit_price is null or l.unit_price <> p.unit_price then
              l.price_source := 'MANUAL';
            end if;
          end if;
          if l.unit_price is null and l.enquiry_line_id is not null then
            -- Quoted from an enquiry and no price list covers the item: the customer's target price is the manual price.
            select max(target_price) into l.unit_price from AFD_SAL_ENQUIRY_LINES where enquiry_line_id = l.enquiry_line_id;
            if l.unit_price is not null then l.price_source := 'MANUAL'; end if;
          end if;
          if l.unit_price is null then
            AFD_CORE.fail('Line ' || l.line_no || ': no price list covers ' || AFD_SAL.label_item(l.item_id)
                          || case when l.enquiry_line_id is not null then '; enter a target price on the enquiry line or add the item to a price list.'
                                  else '; enter the price.' end);
          end if;
          AFD_SAL_PRICE.rule_discount(q.company_id, q.customer_id, l.item_id, l.quantity, l.quantity * l.unit_price, q.quote_date, l_rule, l_pct);
          l.rule_id := l_rule; l.rule_discount_pct := l_pct;
          AFD_SAL_PRICE.item_tax(q.company_id, l.item_id, l_tax, l_hsn, l_cess);
          l.tax_id := nvl(l.tax_id, l_tax); l.hsn_sac_code := nvl(l.hsn_sac_code, l_hsn); l.cess_pct := l_cess;
          l.qty_base := AFD_CORE.convert_qty(q.company_id, l.item_id, l.unit_id,
                                             item_base_unit(l.item_id), l.quantity);
        end if;
        l_rate := case when l_editable then AFD_CORE.tax_rate(q.company_id, l.tax_id, q.quote_date) else l.tax_rate end;
        c.quantity := l.quantity; c.unit_price := l.unit_price; c.discount_pct := l.discount_pct; c.rule_discount_pct := l.rule_discount_pct;
        c.tax_inclusive := q.price_includes_tax; c.tax_rate := l_rate; c.cess_pct := l.cess_pct; c.supply_type := q.supply_type;
        c.currency_code := q.currency_code;
        AFD_SAL_PRICE.calc(c);
        l_reason := AFD_SAL_PRICE.policy_reason(q.company_id, q.rep_id, l.item_id, l.unit_id, q.currency_code, q.quote_date, l.list_price,
                                                l.unit_price, l.discount_pct, l.rule_discount_pct,
                                                pl_min_price(l.price_line_id), pl_max_disc(l.price_line_id));
        if l_reason is not null then l_any := substr(l_any || 'Line ' || l.line_no || ': ' || l_reason || ' ', 1, 400); end if;
        update AFD_SAL_QUOTE_LINES
           set price_list_id = l.price_list_id, price_line_id = l.price_line_id, list_price = l.list_price, unit_price = l.unit_price,
               price_source = l.price_source, rule_id = l.rule_id, rule_discount_pct = l.rule_discount_pct, tax_id = l.tax_id,
               hsn_sac_code = l.hsn_sac_code, cess_pct = l.cess_pct, qty_base = l.qty_base, tax_rate = l_rate,
               gross_amount = c.gross_amount, discount_amount = c.discount_amount, taxable_amount = c.taxable_amount,
               cgst_amount = c.cgst_amount, sgst_amount = c.sgst_amount, igst_amount = c.igst_amount, cess_amount = c.cess_amount,
               vat_amount = c.vat_amount, tax_amount = c.tax_amount, line_total = c.line_total,
               needs_approval = case when l_reason is null then 'N' else 'Y' end, approval_reason = substr(l_reason, 1, 400)
         where quote_line_id = l.quote_line_id;
        t_g := t_g + c.gross_amount; t_d := t_d + c.discount_amount; t_t := t_t + c.taxable_amount; t_c := t_c + c.cgst_amount;
        t_s := t_s + c.sgst_amount; t_i := t_i + c.igst_amount; t_ce := t_ce + c.cess_amount; t_v := t_v + c.vat_amount;
      end loop;
      update AFD_SAL_QUOTES
         set supply_type = q.supply_type, place_of_supply = q.place_of_supply, exchange_rate = q.exchange_rate,
             price_includes_tax = q.price_includes_tax,
             gross_amount = t_g, discount_amount = t_d, taxable_amount = t_t, cgst_amount = t_c, sgst_amount = t_s, igst_amount = t_i,
             cess_amount = t_ce, vat_amount = t_v, tax_amount = t_c + t_s + t_i + t_ce + t_v, total_amount = t_t + t_c + t_s + t_i + t_ce + t_v,
             total_amount_base = AFD_CORE.round_amt((t_t + t_c + t_s + t_i + t_ce + t_v) * q.exchange_rate, AFD_CORE.base_currency(q.company_id)),
             approval_reason = l_any
       where quote_id = p_quote_id;
    exception when others then leave; raise;
    end;
    leave;
  end;

  procedure quote_submit(p_quote_id in number, p_row_version in number default null, p_request_key in varchar2 default null) is
    q AFD_SAL_QUOTES%rowtype := lock_quote(p_quote_id); s AFD_SAL_SETTINGS%rowtype; c AFD_SAL_CUSTOMERS%rowtype; n pls_integer; l_need boolean;
  begin
    AFD_SAL.assert_cap(q.company_id, 'SALES_REP');
    AFD_CORE.check_version(p_row_version, q.row_version);
    AFD_CORE.claim_request(p_request_key, 'SAL_QUOTE_SUBMIT');
    if q.doc_status <> 'DRAFT' then AFD_CORE.fail('Only draft quotations can be submitted.'); end if;
    select * into c from AFD_SAL_CUSTOMERS where customer_id = q.customer_id;
    if c.lifecycle_status in ('BLOCKED','INACTIVE','REJECTED') then
      AFD_CORE.fail('Customer ' || c.customer_code || ' is ' || lower(c.lifecycle_status) || '.');
    end if;
    if q.valid_to < trunc(sysdate) then AFD_CORE.fail('The validity date has passed; change it before submitting.'); end if;
    select count(*) into n from AFD_SAL_QUOTE_LINES where quote_id = q.quote_id;
    if n = 0 then AFD_CORE.fail('Add at least one line.'); end if;
    q.exchange_rate := base_rate(q.company_id, q.currency_code, q.quote_date);   -- fails clearly when no rate exists
    quote_recalc(q.quote_id);
    select * into q from AFD_SAL_QUOTES where quote_id = q.quote_id;
    s := AFD_SAL.settings(q.company_id);
    l_need := s.quote_approval = 'ALWAYS' or (s.quote_approval = 'ABOVE' and q.total_amount_base > s.quote_approval_amount)
              or q.approval_reason is not null;
    if l_need then
      quote_status(q, 'SUBMITTED', 'SUBMITTED', q.approval_reason);
      AFD_CORE.approval_start(q.company_id, c_mod, 'SALES_QUOTATION', q.quote_id, q.quote_no, q.total_amount_base,
                              AFD_CORE.base_currency(q.company_id), q.branch_id);
    else
      quote_status(q, 'APPROVED', 'SUBMITTED', 'No approval required by the company sales policy');
    end if;
  end;

  procedure quote_accept(p_quote_id in number, p_reference in varchar2, p_accepted_on in date default trunc(sysdate)) is
    q AFD_SAL_QUOTES%rowtype := lock_quote(p_quote_id);
  begin
    AFD_SAL.assert_cap(q.company_id, 'SALES_REP');
    if q.doc_status <> 'APPROVED' then AFD_CORE.fail('Only approved quotations can be accepted.'); end if;
    if nvl(p_accepted_on, trunc(sysdate)) > q.valid_to then AFD_CORE.fail('The quotation expired on ' || to_char(q.valid_to, 'YYYY-MM-DD') || '. Revise it.'); end if;
    if nvl(p_accepted_on, trunc(sysdate)) > trunc(sysdate) then AFD_CORE.fail('The acceptance date cannot be in the future.'); end if;
    if trim(p_reference) is null then AFD_CORE.fail('Enter the customer acceptance reference (purchase order, email or letter).'); end if;
    enter;
    begin
      update AFD_SAL_QUOTES set accepted_at = nvl(p_accepted_on, trunc(sysdate)), acceptance_ref = p_reference where quote_id = q.quote_id;
    exception when others then leave; raise;
    end;
    leave;
    quote_status(q, 'ACCEPTED', 'ACCEPTED', p_reference);
  end;

  procedure quote_customer_reject(p_quote_id in number, p_reason in varchar2) is
    q AFD_SAL_QUOTES%rowtype := lock_quote(p_quote_id);
  begin
    AFD_SAL.assert_cap(q.company_id, 'SALES_REP');
    if q.doc_status not in ('APPROVED','ACCEPTED') then AFD_CORE.fail('Only approved or accepted quotations can be declined by the customer.'); end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason the customer gave.'); end if;
    enter;
    begin
      update AFD_SAL_QUOTES set decline_reason = p_reason where quote_id = q.quote_id;
    exception when others then leave; raise;
    end;
    leave;
    quote_status(q, 'CUSTOMER_REJECTED', 'CUSTOMER_REJECTED', p_reason);
  end;

  function quote_revise(p_quote_id in number, p_reason in varchar2) return number is
    q AFD_SAL_QUOTES%rowtype := lock_quote(p_quote_id); l_id number; s AFD_SAL_SETTINGS%rowtype;
  begin
    AFD_SAL.assert_cap(q.company_id, 'SALES_REP');
    if q.doc_status not in ('APPROVED','ACCEPTED','REJECTED','CUSTOMER_REJECTED','EXPIRED') then
      AFD_CORE.fail('Only approved, accepted, rejected, declined or expired quotations can be revised.');
    end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for the revision.'); end if;
    s := AFD_SAL.settings(q.company_id);
    enter;
    begin
      insert into AFD_SAL_QUOTES (company_id, branch_id, quote_no, revision_no, revision_of, quote_date, valid_to, enquiry_id, customer_id,
                                  contact_id, bill_to_id, ship_to_id, rep_id, currency_code, exchange_rate, price_list_id, price_includes_tax,
                                  payment_term_id, incoterm_code, delivery_terms, commercial_terms, customer_reference, remarks)
      values (q.company_id, q.branch_id, q.quote_no, q.revision_no + 1, q.quote_id, trunc(sysdate), trunc(sysdate) + s.quote_validity_days,
              q.enquiry_id, q.customer_id, q.contact_id, q.bill_to_id, q.ship_to_id, q.rep_id, q.currency_code, q.exchange_rate,
              q.price_list_id, q.price_includes_tax, q.payment_term_id, q.incoterm_code, q.delivery_terms, q.commercial_terms,
              q.customer_reference, p_reason)
      returning quote_id into l_id;
      insert into AFD_SAL_QUOTE_LINES (company_id, quote_id, line_no, item_id, description, unit_id, quantity, price_source, price_list_id,
                                       price_line_id, list_price, unit_price, discount_pct, tax_id, hsn_sac_code, delivery_date, enquiry_line_id)
      select company_id, l_id, line_no, item_id, description, unit_id, quantity, price_source, price_list_id, price_line_id,
             list_price, unit_price, discount_pct, tax_id, hsn_sac_code, delivery_date, enquiry_line_id
        from AFD_SAL_QUOTE_LINES where quote_id = q.quote_id;
    exception when others then leave; raise;
    end;
    leave;
    quote_status(q, 'SUPERSEDED', 'REVISED', 'Revision ' || (q.revision_no + 1) || ': ' || p_reason);
    AFD_CORE.approval_cancel('SALES_QUOTATION', q.quote_id);
    quote_recalc(l_id);
    return l_id;
  end;

  procedure quote_cancel(p_quote_id in number, p_reason in varchar2) is
    q AFD_SAL_QUOTES%rowtype := lock_quote(p_quote_id); n pls_integer;
  begin
    AFD_SAL.assert_cap(q.company_id, 'SALES_REP');
    if q.doc_status not in ('DRAFT','SUBMITTED','APPROVED','ACCEPTED','REJECTED') then AFD_CORE.fail('This quotation cannot be cancelled.'); end if;
    select count(*) into n from AFD_SAL_QUOTE_LINES where quote_id = q.quote_id and ordered_qty > 0;
    if n > 0 then AFD_CORE.fail('The quotation has been converted to orders; close it instead.'); end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for cancelling.'); end if;
    AFD_CORE.approval_cancel('SALES_QUOTATION', q.quote_id);
    quote_status(q, 'CANCELLED', 'CANCELLED', p_reason);
  end;

  function quote_expire(p_company_id in number) return number is
    n pls_integer := 0;
  begin
    AFD_SAL.assert_any(p_company_id, 'SALES_REP,ADMIN');
    for q in (select * from AFD_SAL_QUOTES where company_id = p_company_id and doc_status in ('SUBMITTED','APPROVED','ACCEPTED')
                 and valid_to < trunc(sysdate) for update skip locked) loop
      AFD_CORE.approval_cancel('SALES_QUOTATION', q.quote_id);
      quote_status(q, 'EXPIRED', 'EXPIRED', 'Validity ended ' || to_char(q.valid_to, 'YYYY-MM-DD'));
      n := n + 1;
    end loop;
    return n;
  end;

  function new_order_header(p_company_id in number, p_branch_id in number, p_type in varchar2, p_customer_id in number,
                            p_currency in varchar2, p_rep_id in number, p_bill in number, p_ship in number, p_term in number,
                            p_incoterm in varchar2, p_price_list in number, p_tax_incl in varchar2, p_quote in number,
                            p_contract in number, p_customer_po in varchar2) return number is
    l_id number; c AFD_SAL_CUSTOMERS%rowtype; s AFD_SAL_SETTINGS%rowtype; l_bill number; l_ship number;
  begin
    select * into c from AFD_SAL_CUSTOMERS where customer_id = p_customer_id;
    s := AFD_SAL.settings(p_company_id);
    l_bill := nvl(p_bill, default_address(p_customer_id, 'BILLING'));
    l_ship := nvl(p_ship, default_address(p_customer_id, 'SHIPPING'));
    insert into AFD_SAL_ORDERS (company_id, branch_id, order_type, customer_id, customer_po_no, customer_po_date, bill_to_id, ship_to_id,
                                rep_id, partner_rep_id, channel_id, quote_id, contract_id, currency_code, price_list_id, price_includes_tax,
                                payment_term_id, incoterm_code, warehouse_id)
    values (p_company_id, p_branch_id, p_type, p_customer_id, p_customer_po, case when p_customer_po is not null then trunc(sysdate) end,
            l_bill, l_ship,
            nvl(p_rep_id, c.rep_id), c.partner_rep_id, c.channel_id, p_quote, p_contract, p_currency, p_price_list,
            nvl(p_tax_incl, 'N'), nvl(p_term, c.payment_term_id), nvl(p_incoterm, c.incoterm_code), s.default_warehouse_id)
    returning order_id into l_id;
    return l_id;
  end;

  function quote_to_order(p_quote_id in number, p_lines in varchar2 default null, p_customer_po in varchar2 default null,
                          p_request_key in varchar2 default null) return number is
    q AFD_SAL_QUOTES%rowtype := lock_quote(p_quote_id); l_id number; ps t_pairs; l AFD_SAL_QUOTE_LINES%rowtype; n pls_integer := 0;
    l_open number; l_no number := 0; l_all boolean := p_lines is null;
  begin
    AFD_SAL.assert_cap(q.company_id, 'SALES_REP');
    AFD_SAL.assert_customer_active(q.customer_id);
    if q.doc_status not in ('ACCEPTED','PARTIALLY_ORDERED') then AFD_CORE.fail('Only accepted quotations can be converted to orders.'); end if;
    if q.valid_to < trunc(sysdate) then AFD_CORE.fail('The quotation expired on ' || to_char(q.valid_to, 'YYYY-MM-DD') || '. Revise it.'); end if;
    AFD_CORE.claim_request(p_request_key, 'SAL_QUOTE_ORDER');
    if l_all then
      for x in (select quote_line_id, quantity - ordered_qty q from AFD_SAL_QUOTE_LINES where quote_id = q.quote_id and quantity > ordered_qty) loop
        n := n + 1; ps(n).id := x.quote_line_id; ps(n).qty := x.q;
      end loop;
      if n = 0 then AFD_CORE.fail('Every line of this quotation is already ordered.'); end if;
    else
      ps := pairs(p_lines);
    end if;
    enter;
    begin
      l_id := new_order_header(q.company_id, q.branch_id, 'QUOTATION', q.customer_id, q.currency_code, q.rep_id, q.bill_to_id, q.ship_to_id,
                               q.payment_term_id, q.incoterm_code, q.price_list_id, q.price_includes_tax, q.quote_id, null,
                               nvl(p_customer_po, q.acceptance_ref));
      for i in 1 .. ps.count loop
        begin
          select * into l from AFD_SAL_QUOTE_LINES where quote_line_id = ps(i).id and quote_id = q.quote_id for update;
        exception when no_data_found then AFD_CORE.fail('Line ' || ps(i).id || ' is not on this quotation.');
        end;
        l_open := l.quantity - l.ordered_qty;
        if ps(i).qty > l_open then
          AFD_CORE.fail('Line ' || l.line_no || ': only ' || l_open || ' remain to be ordered (requested ' || ps(i).qty || ').');
        end if;
        l_no := l_no + 10;
        insert into AFD_SAL_ORDER_LINES (company_id, order_id, line_no, item_id, description, unit_id, quantity, requested_date, price_source,
                                         price_list_id, price_line_id, list_price, unit_price, discount_pct, rule_id, rule_discount_pct,
                                         hsn_sac_code, tax_id, quote_line_id)
        values (q.company_id, l_id, l_no, l.item_id, l.description, l.unit_id, ps(i).qty, l.delivery_date, 'QUOTATION', l.price_list_id,
                l.price_line_id, l.list_price, l.unit_price, l.discount_pct, l.rule_id, l.rule_discount_pct, l.hsn_sac_code, l.tax_id,
                l.quote_line_id);
        update AFD_SAL_QUOTE_LINES set ordered_qty = ordered_qty + ps(i).qty where quote_line_id = l.quote_line_id;
      end loop;
      select count(*) into n from AFD_SAL_QUOTE_LINES where quote_id = q.quote_id and ordered_qty < quantity;
      update AFD_SAL_QUOTES set doc_status = case when n = 0 then 'ORDERED' else 'PARTIALLY_ORDERED' end where quote_id = q.quote_id;
      hist(q.company_id, 'SALES_QUOTATION', q.quote_id, q.quote_no, 'CONVERTED', q.doc_status, case when n = 0 then 'ORDERED' else 'PARTIALLY_ORDERED' end,
           'Order ' || order_no_of(l_id));
    exception when others then leave; raise;
    end;
    leave;
    order_recalc(l_id);
    return l_id;
  end;

  ---------------------------------------------------------------- contracts
  function lock_ctr(p_id in number) return AFD_SAL_CONTRACTS%rowtype is
    k AFD_SAL_CONTRACTS%rowtype;
  begin
    select * into k from AFD_SAL_CONTRACTS where contract_id = p_id for update;
    AFD_SAL.assert_customer(k.customer_id);
    return k;
  exception when no_data_found then AFD_CORE.fail('Contract not found.');
  end;

  procedure ctr_status(k in AFD_SAL_CONTRACTS%rowtype, p_status in varchar2, p_action in varchar2, p_remarks in varchar2 default null) is
  begin
    enter;
    begin
      update AFD_SAL_CONTRACTS set doc_status = p_status where contract_id = k.contract_id;
      hist(k.company_id, 'SALES_CONTRACT', k.contract_id, k.contract_no, p_action, k.doc_status, p_status, p_remarks);
    exception when others then leave; raise;
    end;
    leave;
  end;

  procedure contract_submit(p_contract_id in number, p_row_version in number default null, p_request_key in varchar2 default null) is
    k AFD_SAL_CONTRACTS%rowtype := lock_ctr(p_contract_id); n pls_integer; l_val number;
  begin
    AFD_SAL.assert_any(k.company_id, 'SALES_REP,ADMIN');
    AFD_CORE.check_version(p_row_version, k.row_version);
    AFD_CORE.claim_request(p_request_key, 'SAL_CTR_SUBMIT');
    if k.doc_status not in ('DRAFT','AMENDMENT','REJECTED') then AFD_CORE.fail('Only draft contracts or amendments can be submitted.'); end if;
    AFD_SAL.assert_customer_active(k.customer_id);
    select count(*), nvl(sum(contract_qty * unit_price * (1 - discount_pct / 100)), 0) into n, l_val
      from AFD_SAL_CONTRACT_LINES where contract_id = k.contract_id;
    if n = 0 then AFD_CORE.fail('Add at least one line.'); end if;
    if k.valid_to < trunc(sysdate) then AFD_CORE.fail('The contract end date has passed.'); end if;
    ctr_status(k, 'SUBMITTED', case when k.doc_status = 'AMENDMENT' then 'AMENDMENT_SUBMITTED' else 'SUBMITTED' end);
    AFD_CORE.approval_start(k.company_id, c_mod, 'SALES_CONTRACT', k.contract_id, k.contract_no,
                            AFD_CORE.round_amt(nvl(k.max_value, l_val) * base_rate(k.company_id, k.currency_code, k.valid_from),
                                               AFD_CORE.base_currency(k.company_id)),
                            AFD_CORE.base_currency(k.company_id), k.branch_id);
  end;

  procedure contract_amend(p_contract_id in number, p_reason in varchar2) is
    k AFD_SAL_CONTRACTS%rowtype := lock_ctr(p_contract_id);
  begin
    AFD_SAL.assert_any(k.company_id, 'SALES_REP,ADMIN');
    if k.doc_status <> 'ACTIVE' then AFD_CORE.fail('Only active contracts can be amended.'); end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for the amendment.'); end if;
    enter;
    begin
      update AFD_SAL_CONTRACTS set revision_no = revision_no + 1, amendment_reason = p_reason where contract_id = k.contract_id;
    exception when others then leave; raise;
    end;
    leave;
    ctr_status(k, 'AMENDMENT', 'AMENDMENT_STARTED', p_reason);
  end;

  procedure contract_close(p_contract_id in number, p_reason in varchar2) is
    k AFD_SAL_CONTRACTS%rowtype := lock_ctr(p_contract_id);
  begin
    AFD_SAL.assert_any(k.company_id, 'SALES_REP,ADMIN');
    if k.doc_status not in ('ACTIVE','EXPIRED') then AFD_CORE.fail('Only active or expired contracts can be closed.'); end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for closing.'); end if;
    enter;
    begin
      update AFD_SAL_CONTRACTS set close_reason = p_reason where contract_id = k.contract_id;
    exception when others then leave; raise;
    end;
    leave;
    ctr_status(k, 'CLOSED', 'CLOSED', p_reason);
  end;

  procedure contract_cancel(p_contract_id in number, p_reason in varchar2) is
    k AFD_SAL_CONTRACTS%rowtype := lock_ctr(p_contract_id); n pls_integer;
  begin
    AFD_SAL.assert_any(k.company_id, 'SALES_REP,ADMIN');
    if k.doc_status not in ('DRAFT','SUBMITTED','REJECTED','ACTIVE') then AFD_CORE.fail('This contract cannot be cancelled.'); end if;
    select count(*) into n from AFD_SAL_CONTRACT_LINES where contract_id = k.contract_id and released_qty > 0;
    if n > 0 then AFD_CORE.fail('Orders were released against this contract; close it instead.'); end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for cancelling.'); end if;
    AFD_CORE.approval_cancel('SALES_CONTRACT', k.contract_id);
    ctr_status(k, 'CANCELLED', 'CANCELLED', p_reason);
  end;

  function contract_expire(p_company_id in number) return number is
    n pls_integer := 0;
  begin
    AFD_SAL.assert_any(p_company_id, 'SALES_REP,ADMIN');
    for k in (select * from AFD_SAL_CONTRACTS where company_id = p_company_id and doc_status = 'ACTIVE' and valid_to < trunc(sysdate)
               for update skip locked) loop
      ctr_status(k, 'EXPIRED', 'EXPIRED', 'Validity ended ' || to_char(k.valid_to, 'YYYY-MM-DD'));
      n := n + 1;
    end loop;
    return n;
  end;

  function contract_release(p_contract_id in number, p_lines in varchar2, p_customer_po in varchar2 default null,
                            p_request_key in varchar2 default null) return number is
    k AFD_SAL_CONTRACTS%rowtype := lock_ctr(p_contract_id); ps t_pairs := pairs(p_lines); l AFD_SAL_CONTRACT_LINES%rowtype;
    l_id number; l_no number := 0; l_val number := 0; l_ship number; l_bill number;
  begin
    AFD_SAL.assert_cap(k.company_id, 'SALES_REP');
    AFD_SAL.assert_customer_active(k.customer_id);
    if k.doc_status <> 'ACTIVE' then AFD_CORE.fail('Releases need an active contract.'); end if;
    if trunc(sysdate) not between k.valid_from and k.valid_to then
      AFD_CORE.fail('The contract is valid from ' || to_char(k.valid_from, 'YYYY-MM-DD') || ' to ' || to_char(k.valid_to, 'YYYY-MM-DD') || '.');
    end if;
    AFD_CORE.claim_request(p_request_key, 'SAL_CTR_RELEASE');
    select max(address_id) keep (dense_rank first order by case when is_default = 'Y' then 0 else 1 end, address_id)
      into l_ship from AFD_SAL_CUST_ADDRESSES where customer_id = k.customer_id and status = 'ACTIVE' and address_type in ('SHIPPING','BOTH');
    select max(address_id) keep (dense_rank first order by case when is_default = 'Y' then 0 else 1 end, address_id)
      into l_bill from AFD_SAL_CUST_ADDRESSES where customer_id = k.customer_id and status = 'ACTIVE' and address_type in ('BILLING','BOTH');
    enter;
    begin
      l_id := new_order_header(k.company_id, k.branch_id, 'RELEASE', k.customer_id, k.currency_code, k.rep_id, l_bill, l_ship,
                               k.payment_term_id, k.incoterm_code, null, 'N', null, k.contract_id, nvl(p_customer_po, k.customer_reference));
      for i in 1 .. ps.count loop
        begin
          select * into l from AFD_SAL_CONTRACT_LINES where contract_line_id = ps(i).id and contract_id = k.contract_id for update;
        exception when no_data_found then AFD_CORE.fail('Line ' || ps(i).id || ' is not on this contract.');
        end;
        if l.released_qty + ps(i).qty > l.contract_qty then
          AFD_CORE.fail('Line ' || l.line_no || ': only ' || (l.contract_qty - l.released_qty) || ' remain on the contract (requested ' || ps(i).qty || ').');
        end if;
        l_no := l_no + 10;
        insert into AFD_SAL_ORDER_LINES (company_id, order_id, line_no, item_id, unit_id, quantity, price_source, list_price, unit_price,
                                         discount_pct, tax_id, contract_line_id)
        values (k.company_id, l_id, l_no, l.item_id, l.unit_id, ps(i).qty, 'CONTRACT', l.unit_price, l.unit_price, l.discount_pct, l.tax_id,
                l.contract_line_id);
        update AFD_SAL_CONTRACT_LINES set released_qty = released_qty + ps(i).qty where contract_line_id = l.contract_line_id;
        update AFD_SAL_CONTRACT_SCHEDULES s set released_qty = least(quantity, released_qty + ps(i).qty)
         where contract_line_id = l.contract_line_id
           and schedule_id = (select min(schedule_id) keep (dense_rank first order by due_date) from AFD_SAL_CONTRACT_SCHEDULES
                               where contract_line_id = l.contract_line_id and released_qty < quantity);
        l_val := l_val + AFD_CORE.round_amt(ps(i).qty * l.unit_price * (1 - l.discount_pct / 100), k.currency_code);
      end loop;
      if k.max_value is not null and k.released_value + l_val > k.max_value then
        AFD_CORE.fail('The release value ' || l_val || ' exceeds the remaining contract value ' || (k.max_value - k.released_value) || '.');
      end if;
      update AFD_SAL_CONTRACTS set released_value = released_value + l_val where contract_id = k.contract_id;
      hist(k.company_id, 'SALES_CONTRACT', k.contract_id, k.contract_no, 'RELEASED', null, null,
           'Order ' || order_no_of(l_id) || ', value ' || l_val);
    exception when others then leave; raise;
    end;
    leave;
    order_recalc(l_id);
    return l_id;
  end;

  ---------------------------------------------------------------- sales orders
  function lock_order(p_id in number) return AFD_SAL_ORDERS%rowtype is
    o AFD_SAL_ORDERS%rowtype;
  begin
    select * into o from AFD_SAL_ORDERS where order_id = p_id for update;
    AFD_SAL.assert_customer(o.customer_id);
    return o;
  exception when no_data_found then AFD_CORE.fail('Sales order not found.');
  end;

  procedure order_status(o in AFD_SAL_ORDERS%rowtype, p_status in varchar2, p_action in varchar2, p_remarks in varchar2 default null) is
  begin
    enter;
    begin
      update AFD_SAL_ORDERS set doc_status = p_status,
             confirmed_at = case when p_status = 'CONFIRMED' and confirmed_at is null then systimestamp else confirmed_at end,
             confirmed_by = case when p_status = 'CONFIRMED' and confirmed_by is null then AFD_CORE.app_user else confirmed_by end
       where order_id = o.order_id;
      hist(o.company_id, 'SALES_ORDER', o.order_id, o.order_no, p_action, o.doc_status, p_status, p_remarks);
    exception when others then leave; raise;
    end;
    leave;
  end;

  procedure order_recalc(p_order_id in number) is
    o AFD_SAL_ORDERS%rowtype; c AFD_SAL_PRICE.t_calc; p AFD_SAL_PRICE.t_price; l_rule number; l_pct number; l_tax number; l_hsn varchar2(8);
    l_cess number; l_rate number; l_reason varchar2(400); l_any varchar2(400); l_editable boolean; l_base_unit number;
    t_g number := 0; t_d number := 0; t_t number := 0; t_c number := 0; t_s number := 0; t_i number := 0; t_ce number := 0; t_v number := 0;
  begin
    select * into o from AFD_SAL_ORDERS where order_id = p_order_id for update;
    l_editable := o.doc_status in ('DRAFT','AMENDMENT');
    enter;
    begin
      if o.doc_status = 'DRAFT' then
        o.supply_type := AFD_SAL_PRICE.supply_type(o.company_id, o.customer_id, o.ship_to_id);
        o.place_of_supply := AFD_SAL_PRICE.place_of_supply(o.company_id, o.customer_id, o.ship_to_id);
        begin o.exchange_rate := base_rate(o.company_id, o.currency_code, o.order_date); exception when others then null; end;
      end if;
      for l in (select * from AFD_SAL_ORDER_LINES where order_id = p_order_id order by line_no for update) loop
        if l_editable and l.dispatched_qty = 0 and l.invoiced_qty = 0 then
          if (l.list_price is null or l.unit_price is null) and l.price_source in ('LIST','MANUAL') then
            p := AFD_SAL_PRICE.resolve(o.company_id, o.customer_id, l.item_id, l.unit_id, l.quantity, o.currency_code, o.order_date);
            l.price_list_id := p.price_list_id; l.price_line_id := p.price_line_id; l.list_price := p.list_price;
            if l.unit_price is null then
              l.unit_price := p.unit_price;
              l.price_source := case when p.unit_price is null then 'MANUAL' else 'LIST' end;
              if p.tax_inclusive = 'Y' and o.doc_status = 'DRAFT' then o.price_includes_tax := 'Y'; end if;
            elsif p.unit_price is null or l.unit_price <> p.unit_price then
              l.price_source := 'MANUAL';
            end if;
          end if;
          if l.unit_price is null and l.price_source = 'ZERO' then l.unit_price := 0; end if;
          if l.unit_price is null then AFD_CORE.fail('Line ' || l.line_no || ': no price list covers ' || AFD_SAL.label_item(l.item_id)
                                                       || '; enter the price.'); end if;
          if l.price_source in ('LIST','MANUAL') then
            AFD_SAL_PRICE.rule_discount(o.company_id, o.customer_id, l.item_id, l.quantity, l.quantity * l.unit_price, o.order_date, l_rule, l_pct);
            l.rule_id := l_rule; l.rule_discount_pct := l_pct;
          end if;
          AFD_SAL_PRICE.item_tax(o.company_id, l.item_id, l_tax, l_hsn, l_cess);
          l.tax_id := nvl(l.tax_id, l_tax); l.hsn_sac_code := nvl(l.hsn_sac_code, l_hsn); l.cess_pct := l_cess;
          l.is_stock := case when AFD_INV.is_stock_item(l.item_id) then 'Y' else 'N' end;
          l.warehouse_id := case when l.is_stock = 'Y' then nvl(l.warehouse_id, o.warehouse_id) end;
        end if;
        if l_editable then
          select base_unit_id into l_base_unit from AFD_ITEMS where item_id = l.item_id;
          l.qty_base := AFD_CORE.convert_qty(o.company_id, l.item_id, l.unit_id, l_base_unit, l.quantity);
        end if;
        l_rate := case when l_editable and l.dispatched_qty = 0 and l.invoiced_qty = 0
                       then AFD_CORE.tax_rate(o.company_id, l.tax_id, o.order_date) else l.tax_rate end;
        c.quantity := l.quantity; c.unit_price := l.unit_price; c.discount_pct := l.discount_pct; c.rule_discount_pct := l.rule_discount_pct;
        c.tax_inclusive := o.price_includes_tax; c.tax_rate := l_rate; c.cess_pct := l.cess_pct; c.supply_type := o.supply_type;
        c.currency_code := o.currency_code;
        AFD_SAL_PRICE.calc(c);
        l_reason := case when l.price_source in ('LIST','MANUAL') then
                      AFD_SAL_PRICE.policy_reason(o.company_id, o.rep_id, l.item_id, l.unit_id, o.currency_code, o.order_date, l.list_price,
                                                  l.unit_price, l.discount_pct, l.rule_discount_pct,
                                                  pl_min_price(l.price_line_id), pl_max_disc(l.price_line_id))
                    when l.price_source in ('QUOTATION','CONTRACT') and l.discount_pct > 0
                         and l.discount_pct > nvl(agreed_disc(l.quote_line_id, l.contract_line_id), 0)
                    then 'Discount above the agreed ' || lower(l.price_source) || ' discount.' end;
        if l_reason is not null and l.line_status <> 'CANCELLED' then
          l_any := substr(l_any || 'Line ' || l.line_no || ': ' || l_reason || ' ', 1, 400);
        end if;
        update AFD_SAL_ORDER_LINES
           set price_list_id = l.price_list_id, price_line_id = l.price_line_id, list_price = l.list_price, unit_price = l.unit_price,
               price_source = l.price_source, rule_id = l.rule_id, rule_discount_pct = l.rule_discount_pct, tax_id = l.tax_id,
               hsn_sac_code = l.hsn_sac_code, cess_pct = l.cess_pct, qty_base = l.qty_base, tax_rate = l_rate, is_stock = l.is_stock,
               warehouse_id = l.warehouse_id,
               gross_amount = c.gross_amount, discount_amount = c.discount_amount, taxable_amount = c.taxable_amount,
               cgst_amount = c.cgst_amount, sgst_amount = c.sgst_amount, igst_amount = c.igst_amount, cess_amount = c.cess_amount,
               vat_amount = c.vat_amount, tax_amount = c.tax_amount, line_total = c.line_total,
               needs_approval = case when l_reason is null then 'N' else 'Y' end, approval_reason = substr(l_reason, 1, 400)
         where order_line_id = l.order_line_id;
        if l.line_status <> 'CANCELLED' then
          t_g := t_g + c.gross_amount; t_d := t_d + c.discount_amount; t_t := t_t + c.taxable_amount; t_c := t_c + c.cgst_amount;
          t_s := t_s + c.sgst_amount; t_i := t_i + c.igst_amount; t_ce := t_ce + c.cess_amount; t_v := t_v + c.vat_amount;
        end if;
      end loop;
      update AFD_SAL_ORDERS
         set supply_type = o.supply_type, place_of_supply = o.place_of_supply, exchange_rate = o.exchange_rate,
             price_includes_tax = o.price_includes_tax,
             gross_amount = t_g, discount_amount = t_d, taxable_amount = t_t, cgst_amount = t_c, sgst_amount = t_s, igst_amount = t_i,
             cess_amount = t_ce, vat_amount = t_v, tax_amount = t_c + t_s + t_i + t_ce + t_v, total_amount = t_t + t_c + t_s + t_i + t_ce + t_v,
             total_amount_base = AFD_CORE.round_amt((t_t + t_c + t_s + t_i + t_ce + t_v) * o.exchange_rate, AFD_CORE.base_currency(o.company_id)),
             approval_reason = case when l_editable then l_any else approval_reason end
       where order_id = p_order_id;
    exception when others then leave; raise;
    end;
    leave;
  end;

  function override_id(o in AFD_SAL_ORDERS%rowtype) return number is
    l number;
  begin
    select max(request_id) into l from AFD_SAL_CREDIT_REQUESTS
     where order_id = o.order_id and request_kind = 'OVERRIDE' and req_status = 'APPROVED' and nvl(valid_to, trunc(sysdate)) >= trunc(sysdate)
       and order_amount >= o.total_amount_base;
    return l;
  end;

  function order_credit_status(p_order_id in number) return varchar2 is
    o AFD_SAL_ORDERS%rowtype; l varchar2(20);
  begin
    select * into o from AFD_SAL_ORDERS where order_id = p_order_id;
    if o.doc_status in ('CONFIRMED','PARTIALLY_DISPATCHED','DISPATCHED','CLOSED','CANCELLED') then return o.credit_status; end if;
    l := AFD_SAL.credit_status(o.customer_id, o.total_amount_base, o.order_id);
    if l = 'HOLD' and override_id(o) is not null then return 'OVERRIDDEN'; end if;
    return l;
  exception when no_data_found then return null;
  end;

  -- Credit check before submission and confirmation; fails on HOLD without an approved override.
  procedure credit_gate(o in out AFD_SAL_ORDERS%rowtype, p_consume in boolean) is
    l_st varchar2(20); l_ovr number; l_exp number; l_lim number;
  begin
    l_st := AFD_SAL.credit_status(o.customer_id, o.total_amount_base, o.order_id);
    if l_st = 'HOLD' then
      l_ovr := override_id(o);
      if l_ovr is null then
        AFD_CORE.fail('Credit hold: customer exposure ' || AFD_SAL.exposure(o.customer_id, o.order_id) || ' plus this order '
                      || o.total_amount_base || ' exceeds the credit limit ' || AFD_SAL.credit_limit_base(o.customer_id)
                      || ' (base currency), or the customer is on hold. Request a credit override from a credit controller.');
      end if;
      l_st := 'OVERRIDDEN';
      if p_consume then
        update AFD_SAL_CREDIT_REQUESTS set req_status = 'USED' where request_id = l_ovr;
        o.credit_override_id := l_ovr;
      end if;
    end if;
    l_exp := AFD_SAL.exposure(o.customer_id, o.order_id);   -- read before the update: the function reads AFD_SAL_ORDERS
    l_lim := AFD_SAL.credit_limit_base(o.customer_id);
    update AFD_SAL_ORDERS set credit_status = l_st, credit_exposure = l_exp,
           credit_limit_at_check = l_lim, credit_override_id = nvl(o.credit_override_id, credit_override_id)
     where order_id = o.order_id;
    o.credit_status := l_st;
  end;

  procedure validate_order(o in AFD_SAL_ORDERS%rowtype) is
    n pls_integer;
  begin
    AFD_SAL.assert_customer_active(o.customer_id);
    select count(*) into n from AFD_SAL_ORDER_LINES where order_id = o.order_id and line_status <> 'CANCELLED';
    if n = 0 then AFD_CORE.fail('Add at least one line.'); end if;
    for l in (select l.line_no, l.warehouse_id, l.is_stock, i.status, i.item_code, t.is_sellable
                from AFD_SAL_ORDER_LINES l join AFD_ITEMS i on i.item_id = l.item_id left join AFD_SAL_ITEM_TAX t on t.item_id = l.item_id
               where l.order_id = o.order_id and l.line_status <> 'CANCELLED') loop
      if l.is_stock = 'Y' and l.warehouse_id is null then AFD_CORE.fail('Line ' || l.line_no || ': choose the warehouse.'); end if;
      if l.status <> 'ACTIVE' then AFD_CORE.fail('Line ' || l.line_no || ': item ' || l.item_code || ' is not active.'); end if;
      if nvl(l.is_sellable, 'Y') = 'N' then AFD_CORE.fail('Line ' || l.line_no || ': item ' || l.item_code || ' is not sellable.'); end if;
    end loop;
    if o.ship_to_id is null then AFD_CORE.fail('Choose the ship-to address.'); end if;
  end;

  procedure order_submit(p_order_id in number, p_row_version in number default null, p_request_key in varchar2 default null) is
    o AFD_SAL_ORDERS%rowtype := lock_order(p_order_id); s AFD_SAL_SETTINGS%rowtype; l_need boolean;
  begin
    AFD_SAL.assert_cap(o.company_id, 'SALES_REP');
    AFD_CORE.check_version(p_row_version, o.row_version);
    AFD_CORE.claim_request(p_request_key, 'SAL_ORDER_SUBMIT');
    if o.doc_status not in ('DRAFT','REJECTED') then AFD_CORE.fail('Only draft or rejected orders can be submitted.'); end if;
    if o.doc_status = 'REJECTED' then order_status(o, 'DRAFT', 'REOPENED'); select * into o from AFD_SAL_ORDERS where order_id = o.order_id; end if;
    o.exchange_rate := base_rate(o.company_id, o.currency_code, o.order_date);
    order_recalc(o.order_id);
    select * into o from AFD_SAL_ORDERS where order_id = o.order_id;
    validate_order(o);
    enter;
    begin
      credit_gate(o, false);
    exception when others then leave; raise;
    end;
    leave;
    s := AFD_SAL.settings(o.company_id);
    l_need := s.order_approval = 'ALWAYS' or (s.order_approval = 'ABOVE' and o.total_amount_base > s.order_approval_amount)
              or o.approval_reason is not null or o.credit_status = 'WARNING';
    if l_need then
      order_status(o, 'SUBMITTED', 'SUBMITTED', nvl(o.approval_reason, case when o.credit_status = 'WARNING' then 'Credit warning' end));
      AFD_CORE.approval_start(o.company_id, c_mod, 'SALES_ORDER', o.order_id, o.order_no, o.total_amount_base,
                              AFD_CORE.base_currency(o.company_id), o.branch_id);
    else
      order_status(o, 'APPROVED', 'SUBMITTED', 'No approval required by the company sales policy');
      order_confirm(o.order_id);
    end if;
  end;

  procedure order_confirm(p_order_id in number, p_request_key in varchar2 default null) is
    o AFD_SAL_ORDERS%rowtype := lock_order(p_order_id); s AFD_SAL_SETTINGS%rowtype;
  begin
    AFD_SAL.assert_cap(o.company_id, 'SALES_REP');
    AFD_CORE.claim_request(p_request_key, 'SAL_ORDER_CONFIRM');
    if o.doc_status <> 'APPROVED' then AFD_CORE.fail('Only approved orders can be confirmed.'); end if;
    validate_order(o);
    s := AFD_SAL.settings(o.company_id);
    enter;
    begin
      credit_gate(o, true);
    exception when others then leave; raise;
    end;
    leave;
    order_status(o, 'CONFIRMED', 'CONFIRMED', 'Credit ' || lower(o.credit_status));
    -- After an amendment the reservations follow the new quantities (released above the open quantity).
    AFD_SAL_FUL.sync_reservations(o.order_id, s.reserve_on_confirm = 'Y');
    order_refresh_status(o.order_id);
  end;

  procedure order_reopen(p_order_id in number) is
    o AFD_SAL_ORDERS%rowtype := lock_order(p_order_id);
  begin
    AFD_SAL.assert_cap(o.company_id, 'SALES_REP');
    if o.doc_status not in ('SUBMITTED','APPROVED','REJECTED') then AFD_CORE.fail('Only submitted, approved or rejected orders can be reopened.'); end if;
    AFD_CORE.approval_cancel('SALES_ORDER', o.order_id);
    order_status(o, 'DRAFT', 'REOPENED');
  end;

  procedure snapshot(o in AFD_SAL_ORDERS%rowtype, p_reason in varchar2) is
    l clob;
  begin
    select json_object('order_no' value o.order_no, 'revision' value o.revision_no, 'total' value o.total_amount,
                       'ship_to_id' value o.ship_to_id, 'requested_date' value o.requested_date,
                       'lines' value (select json_arrayagg(json_object('line_no' value line_no, 'item_id' value item_id, 'unit_id' value unit_id,
                                                                       'quantity' value quantity, 'unit_price' value unit_price,
                                                                       'discount_pct' value discount_pct, 'line_total' value line_total,
                                                                       'dispatched_qty' value dispatched_qty) order by line_no returning clob)
                                        from AFD_SAL_ORDER_LINES where order_id = o.order_id) returning clob)
      into l from dual;
    insert into AFD_SAL_ORDER_REVISIONS (company_id, order_id, revision_no, reason, snapshot, created_by)
    values (o.company_id, o.order_id, o.revision_no, p_reason, l, AFD_CORE.app_user);
  end;

  procedure order_amend(p_order_id in number, p_reason in varchar2) is
    o AFD_SAL_ORDERS%rowtype := lock_order(p_order_id);
  begin
    AFD_SAL.assert_cap(o.company_id, 'SALES_REP');
    if o.doc_status not in ('CONFIRMED','PARTIALLY_DISPATCHED') then AFD_CORE.fail('Only confirmed orders can be amended.'); end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for the amendment.'); end if;
    enter;
    begin
      snapshot(o, p_reason);
      update AFD_SAL_ORDERS set revision_no = revision_no + 1 where order_id = o.order_id;
    exception when others then leave; raise;
    end;
    leave;
    order_status(o, 'AMENDMENT', 'AMENDMENT_STARTED', p_reason);
  end;

  procedure order_submit_amendment(p_order_id in number, p_request_key in varchar2 default null) is
    o AFD_SAL_ORDERS%rowtype := lock_order(p_order_id); s AFD_SAL_SETTINGS%rowtype; l_need boolean;
  begin
    AFD_SAL.assert_cap(o.company_id, 'SALES_REP');
    AFD_CORE.claim_request(p_request_key, 'SAL_ORDER_AMEND');
    if o.doc_status <> 'AMENDMENT' then AFD_CORE.fail('The order is not being amended.'); end if;
    order_recalc(o.order_id);
    select * into o from AFD_SAL_ORDERS where order_id = o.order_id;
    validate_order(o);
    enter;
    begin
      credit_gate(o, false);
    exception when others then leave; raise;
    end;
    leave;
    s := AFD_SAL.settings(o.company_id);
    l_need := s.order_approval = 'ALWAYS' or (s.order_approval = 'ABOVE' and o.total_amount_base > s.order_approval_amount)
              or o.approval_reason is not null or o.credit_status = 'WARNING';
    if l_need then
      order_status(o, 'SUBMITTED', 'AMENDMENT_SUBMITTED', o.approval_reason);
      AFD_CORE.approval_start(o.company_id, c_mod, 'SALES_ORDER', o.order_id, o.order_no, o.total_amount_base,
                              AFD_CORE.base_currency(o.company_id), o.branch_id);
    else
      order_status(o, 'APPROVED', 'AMENDMENT_SUBMITTED', 'No approval required by the company sales policy');
      order_confirm(o.order_id);
    end if;
  end;

  -- Returns quotation/contract quantities of order lines that will never be supplied.
  procedure give_back(p_line in AFD_SAL_ORDER_LINES%rowtype, p_qty in number) is
    l_price number;
  begin
    if p_qty <= 0 then return; end if;
    if p_line.quote_line_id is not null then
      update AFD_SAL_QUOTE_LINES set ordered_qty = greatest(ordered_qty - p_qty, 0) where quote_line_id = p_line.quote_line_id;
      update AFD_SAL_QUOTES q set doc_status = case when (select sum(ordered_qty) from AFD_SAL_QUOTE_LINES where quote_id = q.quote_id) = 0
                                                    then 'ACCEPTED' else 'PARTIALLY_ORDERED' end
       where quote_id = (select quote_id from AFD_SAL_QUOTE_LINES where quote_line_id = p_line.quote_line_id)
         and doc_status in ('ORDERED','PARTIALLY_ORDERED');
    end if;
    if p_line.contract_line_id is not null then
      update AFD_SAL_CONTRACT_LINES set released_qty = greatest(released_qty - p_qty, 0) where contract_line_id = p_line.contract_line_id
      returning unit_price * (1 - discount_pct / 100) into l_price;
      update AFD_SAL_CONTRACTS set released_value = greatest(released_value - round(p_qty * l_price, 4), 0)
       where contract_id = (select contract_id from AFD_SAL_CONTRACT_LINES where contract_line_id = p_line.contract_line_id);
    end if;
  end;

  procedure order_cancel(p_order_id in number, p_reason in varchar2) is
    o AFD_SAL_ORDERS%rowtype := lock_order(p_order_id); n pls_integer;
  begin
    AFD_SAL.assert_cap(o.company_id, 'SALES_REP');
    if o.doc_status not in ('DRAFT','SUBMITTED','APPROVED','REJECTED','CONFIRMED') then
      AFD_CORE.fail('Only orders without dispatches can be cancelled; close a partially dispatched order instead.');
    end if;
    select count(*) into n from AFD_SAL_ORDER_LINES where order_id = o.order_id and (dispatched_qty > 0 or picked_qty > 0 or invoiced_qty > 0);
    if n > 0 then AFD_CORE.fail('Stock was picked, dispatched or invoiced for this order; close it instead.'); end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for cancelling.'); end if;
    AFD_SAL_FUL.release_order(o.order_id, 'Order cancelled: ' || p_reason);
    enter;
    begin
      for l in (select * from AFD_SAL_ORDER_LINES where order_id = o.order_id and line_status <> 'CANCELLED') loop
        give_back(l, l.quantity - l.cancelled_qty);
        update AFD_SAL_ORDER_LINES set cancelled_qty = quantity, line_status = 'CANCELLED' where order_line_id = l.order_line_id;
      end loop;
      update AFD_SAL_ORDERS set cancel_reason = p_reason where order_id = o.order_id;
      update AFD_SAL_PICK_LISTS set doc_status = 'CANCELLED' where order_id = o.order_id and doc_status = 'OPEN';
      update AFD_SAL_DELIVERIES set doc_status = 'CANCELLED' where order_id = o.order_id and doc_status in ('DRAFT','AUTHORIZED','PACKED');
    exception when others then leave; raise;
    end;
    leave;
    AFD_CORE.approval_cancel('SALES_ORDER', o.order_id);
    order_status(o, 'CANCELLED', 'CANCELLED', p_reason);
  end;

  procedure order_close(p_order_id in number, p_reason in varchar2) is
    o AFD_SAL_ORDERS%rowtype := lock_order(p_order_id); n pls_integer;
  begin
    AFD_SAL.assert_cap(o.company_id, 'SALES_REP');
    if o.doc_status not in ('CONFIRMED','PARTIALLY_DISPATCHED','DISPATCHED') then AFD_CORE.fail('Only confirmed orders can be closed.'); end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for closing.'); end if;
    select count(*) into n from AFD_SAL_DELIVERIES where order_id = o.order_id and doc_status in ('AUTHORIZED','PACKED','REVERSAL_PENDING');
    if n > 0 then AFD_CORE.fail('Finish or cancel the open deliveries of this order first.'); end if;
    AFD_SAL_FUL.release_order(o.order_id, 'Order closed: ' || p_reason);
    enter;
    begin
      for l in (select * from AFD_SAL_ORDER_LINES where order_id = o.order_id and line_status not in ('CANCELLED','CLOSED')) loop
        if l.is_stock = 'Y' then
          give_back(l, l.quantity - l.dispatched_qty - l.cancelled_qty);
          update AFD_SAL_ORDER_LINES set cancelled_qty = quantity - dispatched_qty, line_status = 'CLOSED' where order_line_id = l.order_line_id;
        else
          give_back(l, l.quantity - l.invoiced_qty - l.cancelled_qty);
          update AFD_SAL_ORDER_LINES set cancelled_qty = quantity - invoiced_qty, line_status = 'CLOSED' where order_line_id = l.order_line_id;
        end if;
      end loop;
      update AFD_SAL_PICK_LISTS set doc_status = 'CLOSED' where order_id = o.order_id and doc_status in ('OPEN','PARTIALLY_PICKED','PICKED');
      update AFD_SAL_DELIVERIES set doc_status = 'CANCELLED' where order_id = o.order_id and doc_status = 'DRAFT';
    exception when others then leave; raise;
    end;
    leave;
    order_status(o, 'CLOSED', 'CLOSED', p_reason);
  end;

  procedure order_refresh_status(p_order_id in number) is
    o AFD_SAL_ORDERS%rowtype; l_open number; l_disp number; l_new varchar2(20);
  begin
    select * into o from AFD_SAL_ORDERS where order_id = p_order_id for update;
    if o.doc_status not in ('CONFIRMED','PARTIALLY_DISPATCHED','DISPATCHED') then return; end if;
    enter;
    begin
      update AFD_SAL_ORDER_LINES
         set line_status = case when line_status in ('CANCELLED','CLOSED') then line_status
                                when (is_stock = 'Y' and dispatched_qty + cancelled_qty >= quantity)
                                  or (is_stock = 'N' and invoiced_qty + cancelled_qty >= quantity) then 'DISPATCHED'
                                when dispatched_qty > 0 or invoiced_qty > 0 then 'PARTIAL' else 'OPEN' end
       where order_id = p_order_id;
      select count(case when line_status in ('OPEN','PARTIAL') then 1 end),
             count(case when dispatched_qty > 0 or (is_stock = 'N' and invoiced_qty > 0) then 1 end)
        into l_open, l_disp
        from AFD_SAL_ORDER_LINES where order_id = p_order_id;
      l_new := case when l_open = 0 then 'DISPATCHED' when l_disp > 0 then 'PARTIALLY_DISPATCHED' else 'CONFIRMED' end;
    exception when others then leave; raise;
    end;
    leave;
    if l_new <> o.doc_status then order_status(o, l_new, 'FULFILMENT'); end if;
  end;

  ---------------------------------------------------------------- approvals
  procedure approval_decide(p_task_id in number, p_action in varchar2, p_comments in varchar2, p_request_key in varchar2 default null) is
    t AFD_APPROVAL_TASKS%rowtype; l_out varchar2(20); l_status varchar2(30);
  begin
    select * into t from AFD_APPROVAL_TASKS where task_id = p_task_id;
    if t.module_code <> c_mod then AFD_CORE.fail('This approval belongs to another module.', -20100); end if;
    AFD_SAL.assert_cap(t.company_id, 'APPROVER');
    AFD_CORE.claim_request(p_request_key, 'SAL_APPROVAL');
    l_status := status_of(t.doc_type, t.doc_id);
    if t.doc_type = 'CUSTOMER' and l_status <> 'PENDING_APPROVAL' or t.doc_type <> 'CUSTOMER' and l_status <> 'SUBMITTED' then
      AFD_CORE.fail('The document is not awaiting approval.');
    end if;
    enter;
    begin
      l_out := AFD_CORE.approval_act(p_task_id, p_action, p_comments);
      hist(t.company_id, t.doc_type, t.doc_id, t.doc_no, case p_action when 'APPROVE' then 'LEVEL_APPROVED' else 'LEVEL_REJECTED' end,
           null, null, t.level_name || case when p_comments is not null then ': ' || p_comments end);
    exception when others then leave; raise;
    end;
    leave;
    if l_out in ('APPROVED','REJECTED') then
      case t.doc_type
        when 'CUSTOMER' then AFD_SAL.customer_decide(t.doc_id, l_out, p_comments);
        when 'SALES_QUOTATION' then
          declare q AFD_SAL_QUOTES%rowtype; begin
            select * into q from AFD_SAL_QUOTES where quote_id = t.doc_id for update;
            quote_status(q, l_out, l_out, p_comments);
          end;
        when 'SALES_CONTRACT' then
          declare k AFD_SAL_CONTRACTS%rowtype; begin
            select * into k from AFD_SAL_CONTRACTS where contract_id = t.doc_id for update;
            ctr_status(k, case l_out when 'APPROVED' then 'ACTIVE' else 'REJECTED' end, l_out, p_comments);
          end;
        when 'SALES_ORDER' then
          declare o AFD_SAL_ORDERS%rowtype; begin
            select * into o from AFD_SAL_ORDERS where order_id = t.doc_id for update;
            order_status(o, l_out, l_out, p_comments);
          end;
        when 'SALES_INVOICE' then AFD_SAL_BILL.invoice_decided(t.doc_id, l_out, p_comments);
        when 'CREDIT_NOTE' then AFD_SAL_BILL.note_decided(t.doc_id, l_out, p_comments);
        when 'SALES_DEBIT_NOTE' then AFD_SAL_BILL.note_decided(t.doc_id, l_out, p_comments);
        when 'SALES_RETURN' then AFD_SAL_RET.return_decided(t.doc_id, l_out, p_comments);
        else AFD_CORE.fail('Unknown Sales document type ' || t.doc_type || '.');
      end case;
    end if;
  exception when no_data_found then AFD_CORE.fail('Approval task not found.');
  end;

  function status_of(p_doc_type in varchar2, p_doc_id in number) return varchar2 is
    l varchar2(30);
  begin
    case p_doc_type
      when 'CUSTOMER' then select max(lifecycle_status) into l from AFD_SAL_CUSTOMERS where customer_id = p_doc_id;
      when 'SALES_ENQUIRY' then select max(doc_status) into l from AFD_SAL_ENQUIRIES where enquiry_id = p_doc_id;
      when 'SALES_QUOTATION' then select max(doc_status) into l from AFD_SAL_QUOTES where quote_id = p_doc_id;
      when 'SALES_CONTRACT' then select max(doc_status) into l from AFD_SAL_CONTRACTS where contract_id = p_doc_id;
      when 'SALES_ORDER' then select max(doc_status) into l from AFD_SAL_ORDERS where order_id = p_doc_id;
      when 'PICK_LIST' then select max(doc_status) into l from AFD_SAL_PICK_LISTS where pick_list_id = p_doc_id;
      when 'DELIVERY_NOTE' then select max(doc_status) into l from AFD_SAL_DELIVERIES where delivery_id = p_doc_id;
      when 'SALES_INVOICE' then select max(doc_status) into l from AFD_SAL_INVOICES where invoice_id = p_doc_id;
      when 'CREDIT_NOTE' then select max(doc_status) into l from AFD_SAL_NOTES where note_id = p_doc_id;
      when 'SALES_DEBIT_NOTE' then select max(doc_status) into l from AFD_SAL_NOTES where note_id = p_doc_id;
      when 'SALES_RETURN' then select max(doc_status) into l from AFD_SAL_RETURNS where return_id = p_doc_id;
      else l := null;
    end case;
    return l;
  end;
end AFD_SAL_DOC;
/
