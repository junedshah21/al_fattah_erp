-- Al Fattah ERP — Sales billing: invoices (goods from dispatched deliveries, services from orders, charges), credit
-- and debit notes, and GST e-invoice / e-way bill payload preparation.
--
-- Over-invoicing is impossible: an invoice line takes at most what is dispatched and not yet invoiced (goods) or
-- ordered and not yet invoiced (services); quantities pending on other open invoices are deducted when lines are
-- created, and posting re-checks under row locks (and the table check constraints enforce the limits).
-- Invoice numbers are allocated at posting, so drafts that are cancelled leave no gaps in the posted series.
-- No government API is called: e-invoice and e-way bill payloads are prepared and validated only; an IRN, an
-- acknowledgement or an e-way bill number can only be recorded manually after an authorized external submission.
create or replace package AFD_SAL_BILL authid definer as
  function  invoice_from_delivery(p_delivery_id in number, p_request_key in varchar2 default null) return number;
  function  invoice_from_order(p_order_id in number, p_request_key in varchar2 default null) return number;
  procedure invoice_recalc(p_invoice_id in number);
  procedure invoice_submit(p_invoice_id in number, p_row_version in number default null, p_request_key in varchar2 default null);
  procedure invoice_post(p_invoice_id in number, p_request_key in varchar2 default null);
  procedure invoice_decided(p_invoice_id in number, p_outcome in varchar2, p_comments in varchar2) accessible by (package AFD_SAL_DOC);
  procedure invoice_cancel(p_invoice_id in number, p_reason in varchar2);
  function  invoice_open_goods(p_delivery_line_id in number, p_exclude_invoice_id in number default null) return number;
  function  invoice_open_service(p_order_line_id in number, p_exclude_invoice_id in number default null) return number;

  function  einvoice_prepare(p_invoice_id in number) return number;
  procedure einvoice_record(p_invoice_id in number, p_irn in varchar2, p_ack_no in varchar2, p_ack_date in date);
  function  ewaybill_prepare(p_delivery_id in number) return number;
  procedure ewaybill_record(p_delivery_id in number, p_ewb_no in varchar2, p_ewb_date in date);

  function  note_create(p_invoice_id in number, p_kind in varchar2, p_reason_code in varchar2, p_remarks in varchar2,
                        p_request_key in varchar2 default null) return number;
  -- Quantity-based line (qty), value-based line (amount = taxable value) or tax-only line (tax_only = 'Y', amount = tax).
  procedure note_add_line(p_note_id in number, p_invoice_line_id in number, p_qty in number, p_amount in number,
                          p_tax_only in varchar2 default 'N', p_description in varchar2 default null, p_return_line_id in number default null);
  procedure note_remove_line(p_note_line_id in number);
  function  note_from_return(p_return_id in number, p_request_key in varchar2 default null) return number;
  procedure note_recalc(p_note_id in number);
  procedure note_submit(p_note_id in number, p_request_key in varchar2 default null);
  procedure note_post(p_note_id in number, p_request_key in varchar2 default null);
  procedure note_decided(p_note_id in number, p_outcome in varchar2, p_comments in varchar2) accessible by (package AFD_SAL_DOC);
  procedure note_cancel(p_note_id in number, p_reason in varchar2);
end AFD_SAL_BILL;
/
create or replace package body AFD_SAL_BILL as
  c_mod constant varchar2(30) := 'SALES';

  procedure enter is begin AFD_SAL.enter; end;
  procedure leave is begin AFD_SAL.leave; end;

  procedure hist(p_co in number, p_type in varchar2, p_id in number, p_no in varchar2, p_action in varchar2,
                 p_from in varchar2 default null, p_to in varchar2 default null, p_remarks in varchar2 default null) is
  begin
    AFD_CORE.history(p_co, p_type, p_id, p_no, p_action, p_from, p_to, p_remarks, c_mod);
  end;

  function lock_inv(p_id in number) return AFD_SAL_INVOICES%rowtype is
    i AFD_SAL_INVOICES%rowtype;
  begin
    select * into i from AFD_SAL_INVOICES where invoice_id = p_id for update;
    AFD_SAL.assert_customer(i.customer_id);
    return i;
  exception when no_data_found then AFD_CORE.fail('Invoice not found.');
  end;

  procedure inv_status(i in AFD_SAL_INVOICES%rowtype, p_status in varchar2, p_action in varchar2, p_remarks in varchar2 default null) is
  begin
    enter;
    begin
      update AFD_SAL_INVOICES set doc_status = p_status where invoice_id = i.invoice_id;
      hist(i.company_id, 'SALES_INVOICE', i.invoice_id, nvl(i.invoice_no, 'Draft ' || i.invoice_id), p_action, i.doc_status, p_status, p_remarks);
    exception when others then leave; raise;
    end;
    leave;
  end;

  procedure assert_billable_customer(p_customer_id in number) is
    l varchar2(20);
  begin
    select lifecycle_status into l from AFD_SAL_CUSTOMERS where customer_id = p_customer_id;
    -- Goods already dispatched are invoiced even while the customer is on credit hold or blocked.
    if l in ('DRAFT','PENDING_APPROVAL','REJECTED','INACTIVE') then
      AFD_CORE.fail('The customer is ' || lower(replace(l, '_', ' ')) || ' and cannot be invoiced.');
    end if;
  end;

  function invoice_open_goods(p_delivery_line_id in number, p_exclude_invoice_id in number default null) return number is
    d AFD_SAL_DELIVERY_LINES%rowtype; l_pend number;
  begin
    select * into d from AFD_SAL_DELIVERY_LINES where delivery_line_id = p_delivery_line_id;
    if d.line_status <> 'DISPATCHED' then return 0; end if;
    select nvl(sum(il.quantity), 0) into l_pend
      from AFD_SAL_INVOICE_LINES il join AFD_SAL_INVOICES i on i.invoice_id = il.invoice_id
     where il.delivery_line_id = p_delivery_line_id and i.doc_status in ('DRAFT','SUBMITTED','APPROVED')
       and (p_exclude_invoice_id is null or i.invoice_id <> p_exclude_invoice_id);
    return greatest(d.quantity - d.invoiced_qty - l_pend, 0);
  end;

  function invoice_open_service(p_order_line_id in number, p_exclude_invoice_id in number default null) return number is
    l AFD_SAL_ORDER_LINES%rowtype; l_pend number;
  begin
    select * into l from AFD_SAL_ORDER_LINES where order_line_id = p_order_line_id;
    if l.is_stock = 'Y' or l.line_status = 'CANCELLED' then return 0; end if;
    select nvl(sum(il.quantity), 0) into l_pend
      from AFD_SAL_INVOICE_LINES il join AFD_SAL_INVOICES i on i.invoice_id = il.invoice_id
     where il.order_line_id = p_order_line_id and il.line_kind = 'SERVICE' and i.doc_status in ('DRAFT','SUBMITTED','APPROVED')
       and (p_exclude_invoice_id is null or i.invoice_id <> p_exclude_invoice_id);
    return greatest(l.quantity - l.cancelled_qty - l.invoiced_qty - l_pend, 0);
  end;

  function new_invoice(o in AFD_SAL_ORDERS%rowtype) return number is
    l_id number; c AFD_SAL_CUSTOMERS%rowtype; s AFD_SAL_SETTINGS%rowtype; l_gstin varchar2(15);
  begin
    select * into c from AFD_SAL_CUSTOMERS where customer_id = o.customer_id;
    s := AFD_SAL.settings(o.company_id);
    select nvl(max(gstin), c.gstin) into l_gstin from AFD_SAL_CUST_ADDRESSES where address_id = o.bill_to_id;
    insert into AFD_SAL_INVOICES (company_id, branch_id, invoice_type, customer_id, order_id, bill_to_id, ship_to_id, customer_gstin,
                                  currency_code, exchange_rate, supply_type, place_of_supply, payment_term_id, terms,
                                  einv_status)
    values (o.company_id, o.branch_id,
            case when o.supply_type in ('EXPORT_LUT','EXPORT_PAY') then 'EXPORT'
                 when s.tax_regime = 'GST_IN' then 'TAX_INVOICE' else 'COMMERCIAL' end,
            o.customer_id, o.order_id, o.bill_to_id, o.ship_to_id, l_gstin, o.currency_code, o.exchange_rate, o.supply_type,
            o.place_of_supply, o.payment_term_id, s.invoice_terms,
            case when s.einvoice_enabled = 'Y' and s.tax_regime = 'GST_IN' and (l_gstin is not null or o.supply_type like 'EXPORT%')
                 then 'PENDING_PREPARATION' else 'NOT_APPLICABLE' end)
    returning invoice_id into l_id;
    return l_id;
  end;

  -- Manual and rule discounts of an order line combined into the one invoice discount.
  function effective(l in AFD_SAL_ORDER_LINES%rowtype) return number is
  begin
    return AFD_SAL_PRICE.effective_discount(l.discount_pct, l.rule_discount_pct);
  end;

  procedure add_goods(p_invoice_id in number, p_company_id in number, x in AFD_SAL_DELIVERY_LINES%rowtype, p_qty in number, p_no in out number) is
    l AFD_SAL_ORDER_LINES%rowtype; l_disc number;
  begin
    select * into l from AFD_SAL_ORDER_LINES where order_line_id = x.order_line_id;
    l_disc := effective(l);
    p_no := p_no + 10;
    insert into AFD_SAL_INVOICE_LINES (company_id, invoice_id, line_no, line_kind, delivery_line_id, order_line_id, item_id, description,
                                       hsn_sac_code, unit_id, quantity, unit_price, discount_pct, tax_id, tax_rate, cess_pct)
    values (p_company_id, p_invoice_id, p_no, 'GOODS', x.delivery_line_id, l.order_line_id, l.item_id,
            nvl(l.description, (select item_name from AFD_ITEMS where item_id = l.item_id)), l.hsn_sac_code, l.unit_id, p_qty,
            l.unit_price, l_disc, l.tax_id, l.tax_rate, l.cess_pct);
  end;

  function invoice_from_delivery(p_delivery_id in number, p_request_key in varchar2 default null) return number is
    d AFD_SAL_DELIVERIES%rowtype; o AFD_SAL_ORDERS%rowtype; l_id number; l_no number := 0; l_q number;
  begin
    select * into d from AFD_SAL_DELIVERIES where delivery_id = p_delivery_id for update;
    AFD_SAL.assert_cap(d.company_id, 'BILLING_CLERK');
    AFD_SAL.assert_customer(d.customer_id);
    assert_billable_customer(d.customer_id);
    if d.doc_status not in ('DISPATCHED','DELIVERED') then AFD_CORE.fail('Only dispatched deliveries can be invoiced.'); end if;
    AFD_CORE.claim_request(p_request_key, 'SAL_INV_CREATE');
    select * into o from AFD_SAL_ORDERS where order_id = d.order_id;
    enter;
    begin
      l_id := new_invoice(o);
      update AFD_SAL_INVOICES set ship_to_id = nvl(d.ship_to_id, ship_to_id) where invoice_id = l_id;
      for x in (select * from AFD_SAL_DELIVERY_LINES where delivery_id = d.delivery_id and line_status = 'DISPATCHED' order by line_no) loop
        l_q := invoice_open_goods(x.delivery_line_id, l_id);
        if l_q > 0 then add_goods(l_id, d.company_id, x, l_q, l_no); end if;
      end loop;
      if l_no = 0 then AFD_CORE.fail('Everything on this delivery is already invoiced or on another open invoice.'); end if;
    exception when others then leave; raise;
    end;
    leave;
    invoice_recalc(l_id);
    return l_id;
  end;

  function invoice_from_order(p_order_id in number, p_request_key in varchar2 default null) return number is
    o AFD_SAL_ORDERS%rowtype; l_id number; l_no number := 0; l_q number; l_disc number;
  begin
    select * into o from AFD_SAL_ORDERS where order_id = p_order_id for update;
    AFD_SAL.assert_cap(o.company_id, 'BILLING_CLERK');
    AFD_SAL.assert_customer(o.customer_id);
    assert_billable_customer(o.customer_id);
    if o.doc_status not in ('CONFIRMED','PARTIALLY_DISPATCHED','DISPATCHED','CLOSED') then
      AFD_CORE.fail('Only confirmed orders can be invoiced.');
    end if;
    AFD_CORE.claim_request(p_request_key, 'SAL_INV_CREATE');
    enter;
    begin
      l_id := new_invoice(o);
      for x in (select x.* from AFD_SAL_DELIVERY_LINES x join AFD_SAL_DELIVERIES d on d.delivery_id = x.delivery_id
                 where d.order_id = o.order_id and x.line_status = 'DISPATCHED' and d.doc_status in ('DISPATCHED','DELIVERED')
                 order by d.delivery_id, x.line_no) loop
        l_q := invoice_open_goods(x.delivery_line_id, l_id);
        if l_q > 0 then add_goods(l_id, o.company_id, x, l_q, l_no); end if;
      end loop;
      for l in (select * from AFD_SAL_ORDER_LINES where order_id = o.order_id and is_stock = 'N' and line_status <> 'CANCELLED' order by line_no) loop
        l_q := invoice_open_service(l.order_line_id, l_id);
        if l_q > 0 then
          l_disc := effective(l);
          l_no := l_no + 10;
          insert into AFD_SAL_INVOICE_LINES (company_id, invoice_id, line_no, line_kind, order_line_id, item_id, description, hsn_sac_code,
                                             unit_id, quantity, unit_price, discount_pct, tax_id, tax_rate, cess_pct)
          values (o.company_id, l_id, l_no, 'SERVICE', l.order_line_id, l.item_id,
                  nvl(l.description, (select item_name from AFD_ITEMS where item_id = l.item_id)), l.hsn_sac_code, l.unit_id, l_q,
                  l.unit_price, l_disc, l.tax_id, l.tax_rate, l.cess_pct);
        end if;
      end loop;
      if l_no = 0 then AFD_CORE.fail('Nothing on this order is waiting to be invoiced (dispatch goods first).'); end if;
    exception when others then leave; raise;
    end;
    leave;
    invoice_recalc(l_id);
    return l_id;
  end;

  procedure invoice_recalc(p_invoice_id in number) is
    i AFD_SAL_INVOICES%rowtype; c AFD_SAL_PRICE.t_calc; s AFD_SAL_SETTINGS%rowtype; l_incl varchar2(1); l_rate number; l_cogs number;
    t_g number := 0; t_d number := 0; t_ch number := 0; t_t number := 0; t_c number := 0; t_s number := 0; t_i number := 0;
    t_ce number := 0; t_v number := 0; t_cogs number := 0; l_total number; l_round number := 0;
  begin
    select * into i from AFD_SAL_INVOICES where invoice_id = p_invoice_id for update;
    if i.doc_status not in ('DRAFT') then return; end if;
    s := AFD_SAL.settings(i.company_id);
    select nvl(max(price_includes_tax), 'N') into l_incl from AFD_SAL_ORDERS where order_id = i.order_id;
    enter;
    begin
      for l in (select * from AFD_SAL_INVOICE_LINES where invoice_id = p_invoice_id order by line_no for update) loop
        if l.line_kind = 'CHARGE' then
          l_rate := AFD_CORE.tax_rate(i.company_id, l.tax_id, i.invoice_date);
        else
          l_rate := l.tax_rate;      -- the rate agreed on the order line
        end if;
        c.quantity := l.quantity; c.unit_price := l.unit_price; c.discount_pct := l.discount_pct; c.rule_discount_pct := 0;
        c.tax_inclusive := case when l.line_kind = 'CHARGE' then 'N' else l_incl end; c.tax_rate := l_rate; c.cess_pct := l.cess_pct;
        c.supply_type := i.supply_type; c.currency_code := i.currency_code;
        AFD_SAL_PRICE.calc(c);
        l_cogs := 0;
        if l.line_kind = 'GOODS' then
          select round(cogs_value * l.quantity / quantity, 4) into l_cogs from AFD_SAL_DELIVERY_LINES where delivery_line_id = l.delivery_line_id;
        end if;
        update AFD_SAL_INVOICE_LINES
           set tax_rate = l_rate, gross_amount = c.gross_amount, discount_amount = c.discount_amount, taxable_amount = c.taxable_amount,
               cgst_amount = c.cgst_amount, sgst_amount = c.sgst_amount, igst_amount = c.igst_amount, cess_amount = c.cess_amount,
               vat_amount = c.vat_amount, tax_amount = c.tax_amount, line_total = c.line_total, cogs_value_base = l_cogs
         where invoice_line_id = l.invoice_line_id;
        if l.line_kind = 'CHARGE' then t_ch := t_ch + c.taxable_amount; end if;
        t_g := t_g + c.gross_amount; t_d := t_d + c.discount_amount; t_t := t_t + c.taxable_amount; t_c := t_c + c.cgst_amount;
        t_s := t_s + c.sgst_amount; t_i := t_i + c.igst_amount; t_ce := t_ce + c.cess_amount; t_v := t_v + c.vat_amount;
        t_cogs := t_cogs + l_cogs;
      end loop;
      l_total := t_t + t_c + t_s + t_i + t_ce + t_v;
      if s.invoice_round_off = 'UNIT' then l_round := round(l_total, 0) - l_total; end if;
      update AFD_SAL_INVOICES
         set gross_amount = t_g, discount_amount = t_d, charges_amount = t_ch, taxable_amount = t_t, cgst_amount = t_c, sgst_amount = t_s,
             igst_amount = t_i, cess_amount = t_ce, vat_amount = t_v, tax_amount = t_c + t_s + t_i + t_ce + t_v, round_off = l_round,
             total_amount = l_total + l_round,
             total_amount_base = AFD_CORE.round_amt((l_total + l_round) * i.exchange_rate, AFD_CORE.base_currency(i.company_id)),
             cogs_value_base = t_cogs
       where invoice_id = p_invoice_id;
    exception when others then leave; raise;
    end;
    leave;
  end;

  procedure validate_invoice(i in AFD_SAL_INVOICES%rowtype) is
    n pls_integer; s AFD_SAL_SETTINGS%rowtype := AFD_SAL.settings(i.company_id);
  begin
    assert_billable_customer(i.customer_id);
    select count(*) into n from AFD_SAL_INVOICE_LINES where invoice_id = i.invoice_id;
    if n = 0 then AFD_CORE.fail('Add at least one line.'); end if;
    if i.invoice_date > trunc(sysdate) then AFD_CORE.fail('The invoice date cannot be in the future.'); end if;
    if s.tax_regime = 'GST_IN' then
      select count(*) into n from AFD_SAL_INVOICE_LINES where invoice_id = i.invoice_id and line_kind <> 'CHARGE' and hsn_sac_code is null;
      if n > 0 then AFD_CORE.fail(n || ' line(s) have no HSN/SAC code. Set it under Sales > Item tax data.'); end if;
      if i.supply_type in ('EXPORT_LUT','SEZ_LUT') and s.lut_reference is null then
        AFD_CORE.fail('Zero-rated supply under LUT needs the LUT reference in Sales > Settings.');
      end if;
    end if;
  end;

  procedure invoice_submit(p_invoice_id in number, p_row_version in number default null, p_request_key in varchar2 default null) is
    i AFD_SAL_INVOICES%rowtype := lock_inv(p_invoice_id); s AFD_SAL_SETTINGS%rowtype;
  begin
    AFD_SAL.assert_cap(i.company_id, 'BILLING_CLERK');
    AFD_CORE.check_version(p_row_version, i.row_version);
    AFD_CORE.claim_request(p_request_key, 'SAL_INV_SUBMIT');
    if i.doc_status not in ('DRAFT','REJECTED') then AFD_CORE.fail('Only draft or rejected invoices can be submitted.'); end if;
    if i.doc_status = 'REJECTED' then inv_status(i, 'DRAFT', 'REOPENED'); select * into i from AFD_SAL_INVOICES where invoice_id = i.invoice_id; end if;
    invoice_recalc(i.invoice_id);
    select * into i from AFD_SAL_INVOICES where invoice_id = i.invoice_id;
    validate_invoice(i);
    s := AFD_SAL.settings(i.company_id);
    if s.invoice_approval = 'Y' then
      inv_status(i, 'SUBMITTED', 'SUBMITTED');
      AFD_CORE.approval_start(i.company_id, c_mod, 'SALES_INVOICE', i.invoice_id, 'Draft invoice ' || i.invoice_id, i.total_amount_base,
                              AFD_CORE.base_currency(i.company_id), i.branch_id);
    else
      inv_status(i, 'APPROVED', 'SUBMITTED', 'No approval required by the company sales policy');
      invoice_post(i.invoice_id);
    end if;
  end;

  procedure invoice_decided(p_invoice_id in number, p_outcome in varchar2, p_comments in varchar2) accessible by (package AFD_SAL_DOC) is
    i AFD_SAL_INVOICES%rowtype;
  begin
    select * into i from AFD_SAL_INVOICES where invoice_id = p_invoice_id for update;
    if i.doc_status <> 'SUBMITTED' then AFD_CORE.fail('The invoice is not awaiting approval.'); end if;
    inv_status(i, p_outcome, p_outcome, p_comments);
  end;

  procedure invoice_post(p_invoice_id in number, p_request_key in varchar2 default null) is
    i AFD_SAL_INVOICES%rowtype := lock_inv(p_invoice_id); s AFD_SAL_SETTINGS%rowtype; d AFD_SAL_DELIVERY_LINES%rowtype;
    l AFD_SAL_ORDER_LINES%rowtype; l_no varchar2(60); l_days number; n pls_integer;
  begin
    AFD_SAL.assert_cap(i.company_id, 'BILLING_CLERK');
    AFD_CORE.claim_request(p_request_key, 'SAL_INV_POST');
    if i.doc_status = 'POSTED' then AFD_CORE.fail('This invoice is already posted.', -20101); end if;
    if i.doc_status <> 'APPROVED' then AFD_CORE.fail('Only approved invoices can be posted.'); end if;
    validate_invoice(i);
    s := AFD_SAL.settings(i.company_id);
    enter;
    begin
      for x in (select * from AFD_SAL_INVOICE_LINES where invoice_id = i.invoice_id order by line_no) loop
        if x.line_kind = 'GOODS' then
          select * into d from AFD_SAL_DELIVERY_LINES where delivery_line_id = x.delivery_line_id for update;
          if d.line_status <> 'DISPATCHED' or d.invoiced_qty + x.quantity > d.quantity then
            AFD_CORE.fail('Line ' || x.line_no || ': only ' || (d.quantity - d.invoiced_qty) || ' of the delivery remain to be invoiced.');
          end if;
          update AFD_SAL_DELIVERY_LINES set invoiced_qty = invoiced_qty + x.quantity where delivery_line_id = d.delivery_line_id;
          update AFD_SAL_ORDER_LINES set invoiced_qty = invoiced_qty + x.quantity where order_line_id = d.order_line_id;
        elsif x.line_kind = 'SERVICE' then
          select * into l from AFD_SAL_ORDER_LINES where order_line_id = x.order_line_id for update;
          if l.invoiced_qty + x.quantity > l.quantity - l.cancelled_qty then
            AFD_CORE.fail('Line ' || x.line_no || ': only ' || (l.quantity - l.cancelled_qty - l.invoiced_qty) || ' remain to be invoiced.');
          end if;
          update AFD_SAL_ORDER_LINES set invoiced_qty = invoiced_qty + x.quantity where order_line_id = l.order_line_id;
        end if;
      end loop;
      l_no := AFD_CORE.next_doc_no(i.company_id, 'SALES_INVOICE', i.invoice_date, i.branch_id);
      if s.tax_regime = 'GST_IN' and length(l_no) > 16 then
        AFD_CORE.fail('GST invoice numbers have at most 16 characters; "' || l_no || '" is longer. Shorten the SALES_INVOICE numbering format.');
      end if;
      select max(net_days) into l_days from AFD_PAYMENT_TERMS where term_id = i.payment_term_id;
      if l_days is null then
        select max(credit_days) into l_days from AFD_SAL_CUSTOMERS where customer_id = i.customer_id;
      end if;
      update AFD_SAL_INVOICES set invoice_no = l_no, due_date = invoice_date + nvl(l_days, 0), doc_status = 'POSTED',
             posted_at = systimestamp, posted_by = AFD_CORE.app_user
       where invoice_id = i.invoice_id;
      hist(i.company_id, 'SALES_INVOICE', i.invoice_id, l_no, 'POSTED', i.doc_status, 'POSTED', null);
    exception when others then leave; raise;
    end;
    leave;
    if i.order_id is not null then AFD_SAL_DOC.order_refresh_status(i.order_id); end if;
    AFD_SAL_COM.accrue_invoice(i.invoice_id);
    AFD_SAL_FIN.invoice_posted(i.invoice_id);
  end;

  procedure invoice_cancel(p_invoice_id in number, p_reason in varchar2) is
    i AFD_SAL_INVOICES%rowtype := lock_inv(p_invoice_id); n pls_integer;
  begin
    AFD_SAL.assert_cap(i.company_id, 'BILLING_CLERK');
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for cancelling.'); end if;
    if i.doc_status in ('DRAFT','SUBMITTED','APPROVED','REJECTED') then
      AFD_CORE.approval_cancel('SALES_INVOICE', i.invoice_id);
      enter;
      begin
        update AFD_SAL_INVOICES set cancel_reason = p_reason where invoice_id = i.invoice_id;
      exception when others then leave; raise;
      end;
      leave;
      inv_status(i, 'CANCELLED', 'CANCELLED', p_reason);
      return;
    end if;
    if i.doc_status <> 'POSTED' then AFD_CORE.fail('This invoice cannot be cancelled.'); end if;
    select count(*) into n from AFD_SAL_NOTES where invoice_id = i.invoice_id and doc_status <> 'CANCELLED';
    if n > 0 then AFD_CORE.fail('The invoice has credit or debit notes; issue a credit note instead of cancelling.'); end if;
    select count(*) into n from AFD_SAL_RETURNS where invoice_id = i.invoice_id and doc_status not in ('CANCELLED','REJECTED');
    if n > 0 then AFD_CORE.fail('Goods on this invoice were returned; issue a credit note instead of cancelling.'); end if;
    if i.einv_status = 'MANUALLY_RECORDED' then
      AFD_CORE.fail('An e-invoice reference (IRN) is recorded. Cancel the e-invoice on the government portal first, then issue a credit note.');
    end if;
    enter;
    begin
      for x in (select * from AFD_SAL_INVOICE_LINES where invoice_id = i.invoice_id) loop
        if x.line_kind = 'GOODS' then
          update AFD_SAL_DELIVERY_LINES set invoiced_qty = invoiced_qty - x.quantity where delivery_line_id = x.delivery_line_id;
          update AFD_SAL_ORDER_LINES set invoiced_qty = invoiced_qty - x.quantity
           where order_line_id = (select order_line_id from AFD_SAL_DELIVERY_LINES where delivery_line_id = x.delivery_line_id);
        elsif x.line_kind = 'SERVICE' then
          update AFD_SAL_ORDER_LINES set invoiced_qty = invoiced_qty - x.quantity where order_line_id = x.order_line_id;
        end if;
      end loop;
      update AFD_SAL_INVOICES set cancel_reason = p_reason where invoice_id = i.invoice_id;
    exception when others then leave; raise;
    end;
    leave;
    inv_status(i, 'CANCELLED', 'CANCELLED', p_reason);
    AFD_SAL_COM.reverse_invoice(i.invoice_id);
    AFD_SAL_FIN.invoice_cancelled(i.invoice_id);
  end;

  ---------------------------------------------------------------- GST e-invoice / e-way bill preparation
  procedure gst_log(p_req in number, p_co in number, p_kind in varchar2, p_field in varchar2, p_msg in varchar2) is
  begin
    insert into AFD_SAL_GST_LOG (company_id, request_id, log_kind, field_path, message, logged_by)
    values (p_co, p_req, p_kind, p_field, substr(p_msg, 1, 1000), AFD_CORE.app_user);
  end;

  function einvoice_prepare(p_invoice_id in number) return number is
    i AFD_SAL_INVOICES%rowtype := lock_inv(p_invoice_id); s AFD_SAL_SETTINGS%rowtype; c AFD_SAL_CUSTOMERS%rowtype; co AFD_SAAS_COMPANIES%rowtype;
    b AFD_SAL_CUST_ADDRESSES%rowtype; l_payload clob; l_id number; l_attempt number; l_errs pls_integer := 0; l_err varchar2(400);
    type t_err is table of varchar2(400) index by pls_integer; e t_err; f t_err;
    procedure err(p_field varchar2, p_msg varchar2) is begin l_errs := l_errs + 1; f(l_errs) := p_field; e(l_errs) := p_msg; end;
  begin
    AFD_SAL.assert_cap(i.company_id, 'BILLING_CLERK');
    s := AFD_SAL.settings(i.company_id);
    if s.tax_regime <> 'GST_IN' then AFD_CORE.fail('E-invoice preparation applies to the Indian GST regime only.'); end if;
    if i.doc_status <> 'POSTED' then AFD_CORE.fail('Post the invoice before preparing the e-invoice payload.'); end if;
    if i.einv_status = 'MANUALLY_RECORDED' then AFD_CORE.fail('An IRN is already recorded for this invoice.'); end if;
    select * into c from AFD_SAL_CUSTOMERS where customer_id = i.customer_id;
    select * into co from AFD_SAAS_COMPANIES where company_id = i.company_id;
    begin select * into b from AFD_SAL_CUST_ADDRESSES where address_id = i.bill_to_id; exception when no_data_found then null; end;
    -- validation
    l_err := AFD_SAL.gstin_error(s.company_gstin, 'STRICT');
    if s.company_gstin is null then err('SellerDtls.Gstin', 'The company GSTIN is not set in Sales > Settings.');
    elsif l_err is not null then err('SellerDtls.Gstin', l_err); end if;
    if i.supply_type not like 'EXPORT%' then
      if i.customer_gstin is null then err('BuyerDtls.Gstin', 'B2B e-invoices need the buyer GSTIN (B2C invoices are not e-invoiced).');
      else
        l_err := AFD_SAL.gstin_error(i.customer_gstin, 'STRICT');
        if l_err is not null then err('BuyerDtls.Gstin', l_err); end if;
      end if;
    end if;
    if i.place_of_supply is null then err('BuyerDtls.Pos', 'The place of supply is missing.'); end if;
    if length(i.invoice_no) > 16 then err('DocDtls.No', 'The invoice number has more than 16 characters.'); end if;
    for x in (select line_no, hsn_sac_code from AFD_SAL_INVOICE_LINES where invoice_id = i.invoice_id and line_kind <> 'CHARGE'
                 and (hsn_sac_code is null or length(hsn_sac_code) < 4)) loop
      err('ItemList[' || x.line_no || '].HsnCd', 'Line ' || x.line_no || ': HSN/SAC code missing or shorter than 4 digits.');
    end loop;
    select json_object(
             'Version' value '1.1',
             'TranDtls' value json_object('TaxSch' value 'GST',
                                          'SupTyp' value case i.supply_type when 'EXPORT_LUT' then 'EXPWOP' when 'EXPORT_PAY' then 'EXPWP'
                                                                            when 'SEZ_LUT' then 'SEZWOP' when 'SEZ_PAY' then 'SEZWP' else 'B2B' end,
                                          'RegRev' value i.reverse_charge),
             'DocDtls' value json_object('Typ' value 'INV', 'No' value i.invoice_no, 'Dt' value to_char(i.invoice_date, 'DD/MM/YYYY')),
             'SellerDtls' value json_object('Gstin' value s.company_gstin, 'LglNm' value co.legal_name, 'Addr1' value co.address_line1,
                                            'Loc' value co.city_name, 'Pin' value co.postal_code, 'Stcd' value s.company_state_code),
             'BuyerDtls' value json_object('Gstin' value nvl(i.customer_gstin, 'URP'), 'LglNm' value c.legal_name, 'Pos' value i.place_of_supply,
                                           'Addr1' value b.address_line1, 'Loc' value b.city_name, 'Pin' value b.postal_code,
                                           'Stcd' value nvl(b.state_code, c.state_code)),
             'ItemList' value (select json_arrayagg(json_object(
                                 'SlNo' value to_char(x.line_no), 'PrdDesc' value x.description,
                                 'IsServc' value case when x.line_kind = 'GOODS' then 'N' else 'Y' end,
                                 'HsnCd' value x.hsn_sac_code, 'Qty' value x.quantity,
                                 'Unit' value (select unit_code from AFD_CFG_UNITS where unit_id = x.unit_id),
                                 'UnitPrice' value x.unit_price, 'TotAmt' value x.gross_amount, 'Discount' value x.discount_amount,
                                 'AssAmt' value x.taxable_amount, 'GstRt' value x.tax_rate, 'IgstAmt' value x.igst_amount,
                                 'CgstAmt' value x.cgst_amount, 'SgstAmt' value x.sgst_amount, 'CesRt' value x.cess_pct,
                                 'CesAmt' value x.cess_amount, 'TotItemVal' value x.line_total) order by x.line_no returning clob)
                                 from AFD_SAL_INVOICE_LINES x where x.invoice_id = i.invoice_id),
             'ValDtls' value json_object('AssVal' value i.taxable_amount, 'CgstVal' value i.cgst_amount, 'SgstVal' value i.sgst_amount,
                                         'IgstVal' value i.igst_amount, 'CesVal' value i.cess_amount, 'RndOffAmt' value i.round_off,
                                         'TotInvVal' value i.total_amount),
             'ExpDtls' value case when i.supply_type like 'EXPORT%' then
                               json_object('ShipBNo' value i.shipping_bill_no, 'ShipBDt' value to_char(i.shipping_bill_date, 'DD/MM/YYYY'),
                                           'Port' value i.export_port, 'ForCur' value i.currency_code, 'CntCode' value c.country_code) end,
             'Notice' value 'DEVELOPMENT PAYLOAD - NOT SUBMITTED - NOT A REGISTERED E-INVOICE'
             returning clob)
      into l_payload from dual;
    select nvl(max(attempt_no), 0) + 1 into l_attempt from AFD_SAL_GST_REQUESTS
     where request_kind = 'EINVOICE' and doc_type = 'SALES_INVOICE' and doc_id = i.invoice_id;
    enter;
    begin
      update AFD_SAL_GST_REQUESTS set req_status = 'SUPERSEDED'
       where request_kind = 'EINVOICE' and doc_type = 'SALES_INVOICE' and doc_id = i.invoice_id and req_status in ('PREPARED','VALIDATION_FAILED');
      insert into AFD_SAL_GST_REQUESTS (company_id, request_kind, doc_type, doc_id, doc_no, attempt_no, schema_version, payload, req_status, error_count)
      values (i.company_id, 'EINVOICE', 'SALES_INVOICE', i.invoice_id, i.invoice_no, l_attempt, '1.1', l_payload,
              case when l_errs = 0 then 'PREPARED' else 'VALIDATION_FAILED' end, l_errs)
      returning request_id into l_id;
      for k in 1 .. l_errs loop gst_log(l_id, i.company_id, 'ERROR', f(k), e(k)); end loop;
      gst_log(l_id, i.company_id, 'STATUS', null, case when l_errs = 0 then 'Payload prepared; not submitted to any government system.'
                                                       else l_errs || ' validation error(s).' end);
      update AFD_SAL_INVOICES set einv_status = case when l_errs = 0 then 'PREPARED' else 'VALIDATION_FAILED' end where invoice_id = i.invoice_id;
    exception when others then leave; raise;
    end;
    leave;
    return l_id;
  end;

  procedure einvoice_record(p_invoice_id in number, p_irn in varchar2, p_ack_no in varchar2, p_ack_date in date) is
    i AFD_SAL_INVOICES%rowtype := lock_inv(p_invoice_id); l_req number;
  begin
    AFD_SAL.assert_cap(i.company_id, 'BILLING_CLERK');
    if i.einv_status <> 'PREPARED' then AFD_CORE.fail('Prepare and validate the e-invoice payload first.'); end if;
    if not regexp_like(lower(p_irn), '^[0-9a-f]{64}$') then AFD_CORE.fail('An IRN is 64 hexadecimal characters.'); end if;
    if p_ack_no is null or not regexp_like(p_ack_no, '^[0-9]{10,20}$') then AFD_CORE.fail('Enter the acknowledgement number (digits).'); end if;
    if p_ack_date is null or p_ack_date < i.invoice_date or p_ack_date > trunc(sysdate) then
      AFD_CORE.fail('The acknowledgement date must be between the invoice date and today.');
    end if;
    select max(request_id) into l_req from AFD_SAL_GST_REQUESTS
     where request_kind = 'EINVOICE' and doc_type = 'SALES_INVOICE' and doc_id = i.invoice_id and req_status = 'PREPARED';
    enter;
    begin
      update AFD_SAL_INVOICES set irn = lower(p_irn), ack_no = p_ack_no, ack_date = p_ack_date, einv_status = 'MANUALLY_RECORDED'
       where invoice_id = i.invoice_id;
      update AFD_SAL_GST_REQUESTS set req_status = 'MANUALLY_RECORDED', reference_no = lower(p_irn), reference_date = p_ack_date,
             recorded_by = AFD_CORE.app_user, recorded_at = systimestamp
       where request_id = l_req;
      gst_log(l_req, i.company_id, 'STATUS', null, 'IRN recorded manually by ' || AFD_CORE.app_user || ' (obtained outside this system).');
      hist(i.company_id, 'SALES_INVOICE', i.invoice_id, i.invoice_no, 'IRN_RECORDED', null, null, 'Ack ' || p_ack_no);
    exception when others then leave; raise;
    end;
    leave;
  end;

  function ewaybill_prepare(p_delivery_id in number) return number is
    d AFD_SAL_DELIVERIES%rowtype; s AFD_SAL_SETTINGS%rowtype; c AFD_SAL_CUSTOMERS%rowtype; a AFD_SAL_CUST_ADDRESSES%rowtype;
    l_payload clob; l_id number; l_attempt number; l_errs pls_integer := 0; l_inv AFD_SAL_INVOICES%rowtype;
    type t_err is table of varchar2(400) index by pls_integer; e t_err;
    procedure err(p_msg varchar2) is begin l_errs := l_errs + 1; e(l_errs) := p_msg; end;
  begin
    select * into d from AFD_SAL_DELIVERIES where delivery_id = p_delivery_id for update;
    AFD_SAL.assert_any(d.company_id, 'DISPATCHER,BILLING_CLERK');
    AFD_SAL.assert_customer(d.customer_id);
    s := AFD_SAL.settings(d.company_id);
    if s.tax_regime <> 'GST_IN' then AFD_CORE.fail('E-way bills apply to the Indian GST regime only.'); end if;
    if d.doc_status not in ('DISPATCHED','DELIVERED','AUTHORIZED','PACKED') then AFD_CORE.fail('Prepare the e-way bill for an authorized or dispatched delivery.'); end if;
    select * into c from AFD_SAL_CUSTOMERS where customer_id = d.customer_id;
    begin select * into a from AFD_SAL_CUST_ADDRESSES where address_id = d.ship_to_id; exception when no_data_found then null; end;
    begin
      select i.* into l_inv from AFD_SAL_INVOICES i
       where i.invoice_id = (select max(il.invoice_id) from AFD_SAL_INVOICE_LINES il join AFD_SAL_DELIVERY_LINES x on x.delivery_line_id = il.delivery_line_id
                              join AFD_SAL_INVOICES v on v.invoice_id = il.invoice_id
                             where x.delivery_id = d.delivery_id and v.doc_status = 'POSTED');
    exception when no_data_found then null; end;
    if s.company_gstin is null then err('The company GSTIN is not set in Sales > Settings.'); end if;
    if d.vehicle_no is null and d.transporter_id is null then err('Enter the vehicle number or the transporter ID.'); end if;
    if d.vehicle_no is not null and not regexp_like(replace(d.vehicle_no, ' ', ''), '^[A-Z]{2}[0-9]{1,2}[A-Z]{0,3}[0-9]{4}$') then
      err('Vehicle number ' || d.vehicle_no || ' is not in the format AA00AA0000.');
    end if;
    if d.distance_km is null or d.distance_km <= 0 then err('Enter the approximate distance in kilometres.'); end if;
    if d.transporter_id is not null and AFD_SAL.gstin_error(d.transporter_id, 'FORMAT') is not null then
      err('The transporter ID must have the 15-character GSTIN/TRANSIN format.');
    end if;
    select json_object('Version' value '1.0.0421',
             'supplyType' value 'O', 'subSupplyType' value case when c.customer_type = 'EXPORT' then '3' else '1' end,
             'docType' value case when l_inv.invoice_id is not null then 'INV' else 'CHL' end,
             'docNo' value nvl(l_inv.invoice_no, d.delivery_no), 'docDate' value to_char(nvl(l_inv.invoice_date, d.delivery_date), 'DD/MM/YYYY'),
             'fromGstin' value s.company_gstin, 'fromStateCode' value s.company_state_code,
             'toGstin' value nvl(nvl(a.gstin, c.gstin), 'URP'), 'toPincode' value a.postal_code,
             'toStateCode' value case when c.customer_type = 'EXPORT' then '96' else nvl(a.state_code, c.state_code) end,
             'transMode' value case d.transport_mode when 'ROAD' then '1' when 'RAIL' then '2' when 'AIR' then '3' when 'SHIP' then '4' else '1' end,
             'transDistance' value d.distance_km, 'transporterId' value d.transporter_id, 'transporterName' value d.transporter_name,
             'transDocNo' value d.lr_no, 'transDocDate' value to_char(d.lr_date, 'DD/MM/YYYY'), 'vehicleNo' value replace(d.vehicle_no, ' ', ''),
             'totInvValue' value nvl(l_inv.total_amount, d.total_value),
             'itemList' value (select json_arrayagg(json_object('productName' value i.item_name,
                                 'hsnCode' value l.hsn_sac_code, 'quantity' value x.quantity,
                                 'qtyUnit' value (select unit_code from AFD_CFG_UNITS where unit_id = x.unit_id),
                                 'taxableAmount' value round(l.taxable_amount * x.quantity / l.quantity, 2)) order by x.line_no returning clob)
                                 from AFD_SAL_DELIVERY_LINES x join AFD_SAL_ORDER_LINES l on l.order_line_id = x.order_line_id
                                 join AFD_ITEMS i on i.item_id = x.item_id where x.delivery_id = d.delivery_id and x.line_status <> 'CANCELLED'),
             'Notice' value 'DEVELOPMENT PAYLOAD - NOT SUBMITTED - NOT A GENERATED E-WAY BILL' returning clob)
      into l_payload from dual;
    select nvl(max(attempt_no), 0) + 1 into l_attempt from AFD_SAL_GST_REQUESTS
     where request_kind = 'EWAYBILL' and doc_type = 'DELIVERY_NOTE' and doc_id = d.delivery_id;
    enter;
    begin
      update AFD_SAL_GST_REQUESTS set req_status = 'SUPERSEDED'
       where request_kind = 'EWAYBILL' and doc_type = 'DELIVERY_NOTE' and doc_id = d.delivery_id and req_status in ('PREPARED','VALIDATION_FAILED');
      insert into AFD_SAL_GST_REQUESTS (company_id, request_kind, doc_type, doc_id, doc_no, attempt_no, schema_version, payload, req_status, error_count)
      values (d.company_id, 'EWAYBILL', 'DELIVERY_NOTE', d.delivery_id, d.delivery_no, l_attempt, '1.0.0421', l_payload,
              case when l_errs = 0 then 'PREPARED' else 'VALIDATION_FAILED' end, l_errs)
      returning request_id into l_id;
      for k in 1 .. l_errs loop gst_log(l_id, d.company_id, 'ERROR', null, e(k)); end loop;
      if l_errs = 0 then
        update AFD_SAL_DELIVERIES set eway_status = 'PREPARED' where delivery_id = d.delivery_id and eway_status in ('REQUIRED','NOT_REQUIRED','PREPARED');
      end if;
    exception when others then leave; raise;
    end;
    leave;
    return l_id;
  end;

  procedure ewaybill_record(p_delivery_id in number, p_ewb_no in varchar2, p_ewb_date in date) is
    d AFD_SAL_DELIVERIES%rowtype; l_req number;
  begin
    select * into d from AFD_SAL_DELIVERIES where delivery_id = p_delivery_id for update;
    AFD_SAL.assert_any(d.company_id, 'DISPATCHER,BILLING_CLERK');
    if d.eway_status <> 'PREPARED' then AFD_CORE.fail('Prepare and validate the e-way bill payload first.'); end if;
    if not regexp_like(p_ewb_no, '^[0-9]{12}$') then AFD_CORE.fail('An e-way bill number has 12 digits.'); end if;
    if p_ewb_date is null or p_ewb_date > trunc(sysdate) then AFD_CORE.fail('Enter the e-way bill date (not in the future).'); end if;
    select max(request_id) into l_req from AFD_SAL_GST_REQUESTS
     where request_kind = 'EWAYBILL' and doc_type = 'DELIVERY_NOTE' and doc_id = d.delivery_id and req_status = 'PREPARED';
    enter;
    begin
      update AFD_SAL_DELIVERIES set eway_bill_no = p_ewb_no, eway_bill_date = p_ewb_date, eway_status = 'MANUALLY_RECORDED'
       where delivery_id = d.delivery_id;
      update AFD_SAL_GST_REQUESTS set req_status = 'MANUALLY_RECORDED', reference_no = p_ewb_no, reference_date = p_ewb_date,
             recorded_by = AFD_CORE.app_user, recorded_at = systimestamp where request_id = l_req;
      gst_log(l_req, d.company_id, 'STATUS', null, 'E-way bill number recorded manually (obtained outside this system).');
    exception when others then leave; raise;
    end;
    leave;
  end;

  ---------------------------------------------------------------- credit and debit notes
  function lock_note(p_id in number) return AFD_SAL_NOTES%rowtype is
    n AFD_SAL_NOTES%rowtype;
  begin
    select * into n from AFD_SAL_NOTES where note_id = p_id for update;
    AFD_SAL.assert_customer(n.customer_id);
    return n;
  exception when no_data_found then AFD_CORE.fail('Note not found.');
  end;

  function note_type(n in AFD_SAL_NOTES%rowtype) return varchar2 is
  begin
    return case n.note_kind when 'CREDIT' then 'CREDIT_NOTE' else 'SALES_DEBIT_NOTE' end;
  end;

  procedure note_status(n in AFD_SAL_NOTES%rowtype, p_status in varchar2, p_action in varchar2, p_remarks in varchar2 default null) is
  begin
    enter;
    begin
      update AFD_SAL_NOTES set doc_status = p_status where note_id = n.note_id;
      hist(n.company_id, note_type(n), n.note_id, nvl(n.note_no, 'Draft ' || n.note_id), p_action, n.doc_status, p_status, p_remarks);
    exception when others then leave; raise;
    end;
    leave;
  end;

  function note_create(p_invoice_id in number, p_kind in varchar2, p_reason_code in varchar2, p_remarks in varchar2,
                       p_request_key in varchar2 default null) return number is
    i AFD_SAL_INVOICES%rowtype := lock_inv(p_invoice_id); l_id number;
  begin
    AFD_SAL.assert_cap(i.company_id, 'BILLING_CLERK');
    if i.doc_status <> 'POSTED' then AFD_CORE.fail('Notes are issued against posted invoices.'); end if;
    if p_kind not in ('CREDIT','DEBIT') then AFD_CORE.fail('Choose credit or debit note.'); end if;
    if p_reason_code = 'RETURN' then AFD_CORE.fail('Credit notes for returns are created from the sales return.'); end if;
    AFD_CORE.claim_request(p_request_key, 'SAL_NOTE_CREATE');
    enter;
    begin
      insert into AFD_SAL_NOTES (company_id, branch_id, note_kind, reason_code, customer_id, invoice_id, currency_code, exchange_rate,
                                 supply_type, place_of_supply, remarks)
      values (i.company_id, i.branch_id, p_kind, p_reason_code, i.customer_id, i.invoice_id, i.currency_code, i.exchange_rate,
              i.supply_type, i.place_of_supply, p_remarks)
      returning note_id into l_id;
      hist(i.company_id, case p_kind when 'CREDIT' then 'CREDIT_NOTE' else 'SALES_DEBIT_NOTE' end, l_id, 'Draft ' || l_id, 'CREATED',
           null, 'DRAFT', 'Invoice ' || i.invoice_no);
    exception when others then leave; raise;
    end;
    leave;
    return l_id;
  end;

  procedure line_amounts(n in AFD_SAL_NOTES%rowtype, x in out nocopy AFD_SAL_NOTE_LINES%rowtype) is
    r number := x.tax_rate; ce number := x.cess_pct;
    function rd(p number) return number is begin return AFD_CORE.round_amt(p, n.currency_code); end;
  begin
    x.cgst_amount := 0; x.sgst_amount := 0; x.igst_amount := 0; x.cess_amount := 0; x.vat_amount := 0;
    if x.tax_only = 'Y' then
      -- the amount entered is the tax difference itself
      if n.supply_type = 'INTRA' then x.cgst_amount := rd(x.taxable_amount / 2); x.sgst_amount := x.taxable_amount - x.cgst_amount;
      elsif n.supply_type in ('INTER','EXPORT_PAY','SEZ_PAY') then x.igst_amount := x.taxable_amount;
      elsif n.supply_type = 'VAT' then x.vat_amount := x.taxable_amount;
      else AFD_CORE.fail('A zero-rated invoice has no tax to adjust.');
      end if;
      x.tax_amount := x.taxable_amount; x.line_total := x.taxable_amount; x.taxable_amount := 0;
      return;
    end if;
    if AFD_SAL_PRICE.zero_rated(n.supply_type) then r := 0; ce := 0; end if;
    if n.supply_type = 'INTRA' then x.cgst_amount := rd(x.taxable_amount * r / 200); x.sgst_amount := rd(x.taxable_amount * r / 200);
    elsif n.supply_type in ('INTER','EXPORT_PAY','SEZ_PAY') then x.igst_amount := rd(x.taxable_amount * r / 100);
    elsif n.supply_type = 'VAT' then x.vat_amount := rd(x.taxable_amount * r / 100);
    end if;
    if n.supply_type in ('INTRA','INTER','EXPORT_PAY','SEZ_PAY') then x.cess_amount := rd(x.taxable_amount * ce / 100); end if;
    x.tax_amount := x.cgst_amount + x.sgst_amount + x.igst_amount + x.cess_amount + x.vat_amount;
    x.line_total := x.taxable_amount + x.tax_amount;
  end;

  procedure note_add_line(p_note_id in number, p_invoice_line_id in number, p_qty in number, p_amount in number,
                          p_tax_only in varchar2 default 'N', p_description in varchar2 default null, p_return_line_id in number default null) is
    n AFD_SAL_NOTES%rowtype := lock_note(p_note_id); il AFD_SAL_INVOICE_LINES%rowtype; x AFD_SAL_NOTE_LINES%rowtype; l_pend_q number;
    l_pend_a number;
  begin
    AFD_SAL.assert_cap(n.company_id, 'BILLING_CLERK');
    if n.doc_status <> 'DRAFT' then AFD_CORE.fail('Lines change only while the note is a draft.'); end if;
    select * into il from AFD_SAL_INVOICE_LINES where invoice_line_id = p_invoice_line_id and invoice_id = n.invoice_id for update;
    x.tax_only := nvl(p_tax_only, 'N');
    if x.tax_only = 'Y' then
      if p_amount is null or p_amount <= 0 then AFD_CORE.fail('Enter the tax difference.'); end if;
      x.taxable_amount := AFD_CORE.round_amt(p_amount, n.currency_code);
    elsif p_qty is not null then
      if p_qty <= 0 then AFD_CORE.fail('Enter a quantity greater than zero.'); end if;
      x.quantity := p_qty;
      x.unit_price := round(il.taxable_amount / il.quantity, 6);
      x.taxable_amount := AFD_CORE.round_amt(il.taxable_amount * p_qty / il.quantity, n.currency_code);
    else
      if p_amount is null or p_amount <= 0 then AFD_CORE.fail('Enter the quantity or the taxable value.'); end if;
      x.taxable_amount := AFD_CORE.round_amt(p_amount, n.currency_code);
    end if;
    if n.note_kind = 'CREDIT' then
      -- never credit more than was invoiced (posted and pending credit notes together)
      select nvl(sum(l.quantity), 0), nvl(sum(l.taxable_amount), 0) into l_pend_q, l_pend_a
        from AFD_SAL_NOTE_LINES l join AFD_SAL_NOTES h on h.note_id = l.note_id
       where l.invoice_line_id = il.invoice_line_id and h.note_kind = 'CREDIT' and h.doc_status in ('DRAFT','SUBMITTED','APPROVED');
      if nvl(x.quantity, 0) > 0 and il.credited_qty + l_pend_q + x.quantity > il.quantity then
        AFD_CORE.fail('Invoice line ' || il.line_no || ': only ' || (il.quantity - il.credited_qty - l_pend_q) || ' remain to be credited.');
      end if;
      if x.tax_only = 'N' and il.credited_amount + l_pend_a + x.taxable_amount > il.taxable_amount then
        AFD_CORE.fail('Invoice line ' || il.line_no || ': at most ' || (il.taxable_amount - il.credited_amount - l_pend_a)
                      || ' taxable value remains to be credited.');
      end if;
    end if;
    x.tax_rate := il.tax_rate; x.cess_pct := il.cess_pct;
    line_amounts(n, x);
    enter;
    begin
      insert into AFD_SAL_NOTE_LINES (company_id, note_id, line_no, invoice_line_id, return_line_id, description, quantity, unit_price,
                                      taxable_amount, tax_rate, cess_pct, tax_only, cgst_amount, sgst_amount, igst_amount, cess_amount,
                                      vat_amount, tax_amount, line_total)
      values (n.company_id, n.note_id, (select nvl(max(line_no), 0) + 10 from AFD_SAL_NOTE_LINES where note_id = n.note_id),
              il.invoice_line_id, p_return_line_id, nvl(p_description, il.description), x.quantity, x.unit_price, x.taxable_amount,
              x.tax_rate, x.cess_pct, x.tax_only, x.cgst_amount, x.sgst_amount, x.igst_amount, x.cess_amount, x.vat_amount,
              x.tax_amount, x.line_total);
    exception when others then leave; raise;
    end;
    leave;
    note_recalc(n.note_id);
  exception when no_data_found then AFD_CORE.fail('The invoice line is not on the note''s invoice.');
  end;

  procedure note_remove_line(p_note_line_id in number) is
    x AFD_SAL_NOTE_LINES%rowtype; n AFD_SAL_NOTES%rowtype;
  begin
    select * into x from AFD_SAL_NOTE_LINES where note_line_id = p_note_line_id;
    n := lock_note(x.note_id);
    AFD_SAL.assert_cap(n.company_id, 'BILLING_CLERK');
    if n.doc_status <> 'DRAFT' then AFD_CORE.fail('Lines change only while the note is a draft.'); end if;
    enter;
    begin
      delete from AFD_SAL_NOTE_LINES where note_line_id = p_note_line_id;
    exception when others then leave; raise;
    end;
    leave;
    note_recalc(n.note_id);
  exception when no_data_found then AFD_CORE.fail('Note line not found.');
  end;

  procedure note_recalc(p_note_id in number) is
    n AFD_SAL_NOTES%rowtype;
  begin
    select * into n from AFD_SAL_NOTES where note_id = p_note_id for update;
    enter;
    begin
      update AFD_SAL_NOTES h set (taxable_amount, cgst_amount, sgst_amount, igst_amount, cess_amount, vat_amount, tax_amount, total_amount) =
             (select nvl(sum(taxable_amount), 0), nvl(sum(cgst_amount), 0), nvl(sum(sgst_amount), 0), nvl(sum(igst_amount), 0),
                     nvl(sum(cess_amount), 0), nvl(sum(vat_amount), 0), nvl(sum(tax_amount), 0), nvl(sum(line_total), 0)
                from AFD_SAL_NOTE_LINES where note_id = p_note_id)
       where note_id = p_note_id;
      update AFD_SAL_NOTES set total_amount_base = AFD_CORE.round_amt(total_amount * exchange_rate, AFD_CORE.base_currency(company_id))
       where note_id = p_note_id;
    exception when others then leave; raise;
    end;
    leave;
  end;

  function note_from_return(p_return_id in number, p_request_key in varchar2 default null) return number is
    r AFD_SAL_RETURNS%rowtype; l_id number; l_inv number; l_q number; l_il number; n pls_integer := 0; l_pend number;
    i AFD_SAL_INVOICES%rowtype; l_left number;
  begin
    select * into r from AFD_SAL_RETURNS where return_id = p_return_id for update;
    AFD_SAL.assert_cap(r.company_id, 'BILLING_CLERK');
    AFD_SAL.assert_customer(r.customer_id);
    if r.doc_status not in ('PARTIALLY_RECEIVED','RECEIVED','INSPECTED') then AFD_CORE.fail('Credit notes are issued for received returns.'); end if;
    AFD_CORE.claim_request(p_request_key, 'SAL_NOTE_RETURN');
    for x in (select * from AFD_SAL_RETURN_LINES where return_id = r.return_id and disposition = 'CREDIT' order by line_no) loop
      l_il := x.invoice_line_id;
      if l_il is null then
        select max(il.invoice_line_id) into l_il from AFD_SAL_INVOICE_LINES il join AFD_SAL_INVOICES i on i.invoice_id = il.invoice_id
         where il.delivery_line_id = x.delivery_line_id and i.doc_status = 'POSTED' and il.quantity > il.credited_qty;
      end if;
      if l_il is null then continue; end if;
      select nvl(sum(l.quantity), 0) into l_pend from AFD_SAL_NOTE_LINES l join AFD_SAL_NOTES h on h.note_id = l.note_id
       where l.return_line_id = x.return_line_id and h.doc_status in ('DRAFT','SUBMITTED','APPROVED');
      l_q := x.received_qty - x.credited_qty - l_pend;
      if l_q <= 0 then continue; end if;
      select invoice_id into l_inv from AFD_SAL_INVOICE_LINES where invoice_line_id = l_il;
      if l_id is null then
        select count(*) into n from AFD_SAL_INVOICES where invoice_id = l_inv and doc_status = 'POSTED';
        if n = 0 then AFD_CORE.fail('The invoice of the returned goods is not posted.'); end if;
        enter;
        begin
          select * into i from AFD_SAL_INVOICES where invoice_id = l_inv;
          insert into AFD_SAL_NOTES (company_id, branch_id, note_kind, reason_code, customer_id, invoice_id, return_id, currency_code, exchange_rate,
                                     supply_type, place_of_supply, remarks)
          values (i.company_id, i.branch_id, 'CREDIT', 'RETURN', i.customer_id, i.invoice_id, r.return_id, i.currency_code, i.exchange_rate,
                  i.supply_type, i.place_of_supply, 'Return ' || r.return_no)
          returning note_id into l_id;
          update AFD_SAL_RETURNS set credit_note_id = l_id where return_id = r.return_id;
        exception when others then leave; raise;
        end;
        leave;
      end if;
      select quantity - credited_qty into l_left from AFD_SAL_INVOICE_LINES where invoice_line_id = l_il;
      note_add_line(l_id, l_il, least(l_q, l_left), null, 'N', 'Return ' || r.return_no || ' line ' || x.line_no, x.return_line_id);
    end loop;
    if l_id is null then AFD_CORE.fail('Nothing received on this return is waiting for a credit note (invoiced goods with disposition "credit").'); end if;
    return l_id;
  end;

  procedure note_submit(p_note_id in number, p_request_key in varchar2 default null) is
    n AFD_SAL_NOTES%rowtype := lock_note(p_note_id); s AFD_SAL_SETTINGS%rowtype; k pls_integer;
  begin
    AFD_SAL.assert_cap(n.company_id, 'BILLING_CLERK');
    AFD_CORE.claim_request(p_request_key, 'SAL_NOTE_SUBMIT');
    if n.doc_status not in ('DRAFT','REJECTED') then AFD_CORE.fail('Only draft or rejected notes can be submitted.'); end if;
    select count(*) into k from AFD_SAL_NOTE_LINES where note_id = n.note_id;
    if k = 0 then AFD_CORE.fail('Add at least one line.'); end if;
    note_recalc(n.note_id);
    select * into n from AFD_SAL_NOTES where note_id = n.note_id;
    s := AFD_SAL.settings(n.company_id);
    if s.note_approval = 'Y' then
      note_status(n, 'SUBMITTED', 'SUBMITTED');
      AFD_CORE.approval_start(n.company_id, c_mod, note_type(n), n.note_id, 'Draft note ' || n.note_id, n.total_amount_base,
                              AFD_CORE.base_currency(n.company_id), n.branch_id);
    else
      note_status(n, 'APPROVED', 'SUBMITTED', 'No approval required by the company sales policy');
      note_post(n.note_id);
    end if;
  end;

  procedure note_decided(p_note_id in number, p_outcome in varchar2, p_comments in varchar2) accessible by (package AFD_SAL_DOC) is
    n AFD_SAL_NOTES%rowtype;
  begin
    select * into n from AFD_SAL_NOTES where note_id = p_note_id for update;
    if n.doc_status <> 'SUBMITTED' then AFD_CORE.fail('The note is not awaiting approval.'); end if;
    note_status(n, p_outcome, p_outcome, p_comments);
  end;

  procedure note_post(p_note_id in number, p_request_key in varchar2 default null) is
    n AFD_SAL_NOTES%rowtype := lock_note(p_note_id); i AFD_SAL_INVOICES%rowtype; il AFD_SAL_INVOICE_LINES%rowtype; l_no varchar2(60);
    s AFD_SAL_SETTINGS%rowtype;
  begin
    AFD_SAL.assert_cap(n.company_id, 'BILLING_CLERK');
    AFD_CORE.claim_request(p_request_key, 'SAL_NOTE_POST');
    if n.doc_status = 'POSTED' then AFD_CORE.fail('This note is already posted.', -20101); end if;
    if n.doc_status <> 'APPROVED' then AFD_CORE.fail('Only approved notes can be posted.'); end if;
    select * into i from AFD_SAL_INVOICES where invoice_id = n.invoice_id for update;
    if i.doc_status <> 'POSTED' then AFD_CORE.fail('The invoice is no longer posted.'); end if;
    s := AFD_SAL.settings(n.company_id);
    enter;
    begin
      for x in (select * from AFD_SAL_NOTE_LINES where note_id = n.note_id) loop
        select * into il from AFD_SAL_INVOICE_LINES where invoice_line_id = x.invoice_line_id for update;
        if n.note_kind = 'CREDIT' then
          if il.credited_qty + nvl(x.quantity, 0) > il.quantity or il.credited_amount + x.taxable_amount > il.taxable_amount then
            AFD_CORE.fail('Invoice line ' || il.line_no || ' would be credited above its invoiced quantity or value.');
          end if;
          update AFD_SAL_INVOICE_LINES set credited_qty = credited_qty + nvl(x.quantity, 0), credited_amount = credited_amount + x.taxable_amount
           where invoice_line_id = il.invoice_line_id;
          if x.return_line_id is not null then
            update AFD_SAL_RETURN_LINES set credited_qty = credited_qty + nvl(x.quantity, 0) where return_line_id = x.return_line_id;
          end if;
        end if;
      end loop;
      l_no := AFD_CORE.next_doc_no(n.company_id, note_type(n), n.note_date, n.branch_id);
      if s.tax_regime = 'GST_IN' and length(l_no) > 16 then
        AFD_CORE.fail('GST note numbers have at most 16 characters; "' || l_no || '" is longer. Shorten the numbering format.');
      end if;
      update AFD_SAL_NOTES set note_no = l_no, doc_status = 'POSTED', posted_at = systimestamp, posted_by = AFD_CORE.app_user
       where note_id = n.note_id;
      if n.note_kind = 'CREDIT' then
        update AFD_SAL_INVOICES set credited_amount = credited_amount + n.total_amount where invoice_id = i.invoice_id;
      else
        update AFD_SAL_INVOICES set debited_amount = debited_amount + n.total_amount where invoice_id = i.invoice_id;
      end if;
      hist(n.company_id, note_type(n), n.note_id, l_no, 'POSTED', n.doc_status, 'POSTED', 'Invoice ' || i.invoice_no);
    exception when others then leave; raise;
    end;
    leave;
    if n.note_kind = 'CREDIT' then AFD_SAL_COM.adjust_note(n.note_id); end if;
    AFD_SAL_FIN.note_posted(n.note_id);
  end;

  procedure note_cancel(p_note_id in number, p_reason in varchar2) is
    n AFD_SAL_NOTES%rowtype := lock_note(p_note_id);
  begin
    AFD_SAL.assert_cap(n.company_id, 'BILLING_CLERK');
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for cancelling.'); end if;
    if n.doc_status not in ('DRAFT','SUBMITTED','APPROVED','REJECTED') then
      AFD_CORE.fail('A posted note cannot be cancelled; issue an opposite note instead.');
    end if;
    AFD_CORE.approval_cancel(note_type(n), n.note_id);
    enter;
    begin
      update AFD_SAL_NOTES set cancel_reason = p_reason where note_id = n.note_id;
      update AFD_SAL_RETURNS set credit_note_id = null where credit_note_id = n.note_id;
    exception when others then leave; raise;
    end;
    leave;
    note_status(n, 'CANCELLED', 'CANCELLED', p_reason);
  end;
end AFD_SAL_BILL;
/
