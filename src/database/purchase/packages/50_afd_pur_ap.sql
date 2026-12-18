create or replace package AFD_PUR_AP authid definer as
  -- Supplier invoices, 2/3/4-way matching, exceptions, debit/credit notes, advances,
  -- payment requests and supplier scorecards. Nothing here pays or posts to a ledger:
  -- approved documents are published to the Finance outbox with status POSTING_PENDING.
  c_inv constant varchar2(30) := 'SUPPLIER_INVOICE';
  c_dn  constant varchar2(30) := 'PURCHASE_DEBIT_NOTE';
  c_cn  constant varchar2(30) := 'PURCHASE_CREDIT_NOTE';
  c_adv constant varchar2(30) := 'SUPPLIER_ADVANCE';
  c_pay constant varchar2(30) := 'PAYMENT_REQUEST';

  function  invoice_create(p_company_id in number, p_supplier_id in number, p_supplier_invoice_no in varchar2,
                           p_invoice_date in date, p_currency in varchar2, p_supplier_total in number,
                           p_po_id in number default null, p_match_type in varchar2 default null) return number;
  procedure invoice_lines_from_po(p_invoice_id in number);
  procedure invoice_recalc(p_invoice_id in number);
  function  invoice_match(p_invoice_id in number) return varchar2;
  procedure exception_resolve(p_exception_id in number, p_status in varchar2, p_note in varchar2);
  procedure invoice_submit(p_invoice_id in number, p_row_version in number default null, p_request_key in varchar2 default null);
  procedure invoice_hold(p_invoice_id in number, p_reason in varchar2);
  procedure invoice_release_hold(p_invoice_id in number);
  procedure invoice_cancel(p_invoice_id in number, p_reason in varchar2);
  procedure advance_apply(p_invoice_id in number, p_advance_id in number, p_amount in number);

  function  debit_note_from_return(p_return_id in number) return number;
  procedure note_submit(p_note_id in number);
  procedure note_cancel(p_note_id in number, p_reason in varchar2);

  procedure advance_submit(p_advance_id in number);
  -- Integration contract for the future Finance module: confirms an external payment.
  procedure advance_confirm_paid(p_advance_id in number, p_amount in number, p_payment_ref in varchar2);
  function  payment_request_for_invoice(p_invoice_id in number, p_amount in number default null) return number;
  function  payment_request_for_advance(p_advance_id in number) return number;
  procedure payment_request_submit(p_pay_request_id in number);
  procedure payment_request_send(p_pay_request_id in number);
  procedure payment_request_cancel(p_pay_request_id in number, p_reason in varchar2);

  procedure on_decision(p_doc_type in varchar2, p_doc_id in number, p_outcome in varchar2, p_comments in varchar2);
  procedure refresh_scorecards(p_company_id in number, p_from in date, p_to in date);
end AFD_PUR_AP;
/
create or replace package body AFD_PUR_AP as

  function settings(p_company_id in number) return AFD_PUR_SETTINGS%rowtype is
    s AFD_PUR_SETTINGS%rowtype;
  begin
    AFD_PUR.ensure_settings(p_company_id);
    select * into s from AFD_PUR_SETTINGS where company_id = p_company_id;
    return s;
  end;

  function lock_inv(p_id in number) return AFD_PUR_INVOICES%rowtype is
    i AFD_PUR_INVOICES%rowtype;
  begin
    select * into i from AFD_PUR_INVOICES where invoice_id = p_id for update;
    AFD_CORE.assert_access(i.company_id, 'VIEWER');
    return i;
  exception when no_data_found then AFD_CORE.fail('Invoice not found.');
  end;

  procedure set_inv_status(i in AFD_PUR_INVOICES%rowtype, p_to in varchar2, p_action in varchar2, p_remarks in varchar2 default null) is
  begin
    update AFD_PUR_INVOICES set doc_status = p_to where invoice_id = i.invoice_id;
    AFD_CORE.history(i.company_id, c_inv, i.invoice_id, i.invoice_no, p_action, i.doc_status, p_to, p_remarks);
  end;

  ------------------------------------------------------------------ invoices
  function invoice_create(p_company_id in number, p_supplier_id in number, p_supplier_invoice_no in varchar2,
                          p_invoice_date in date, p_currency in varchar2, p_supplier_total in number,
                          p_po_id in number default null, p_match_type in varchar2 default null) return number is
    s AFD_PUR_SETTINGS%rowtype; l_id number; l_term number; l_days number; h AFD_PUR_ORDERS%rowtype;
  begin
    AFD_CORE.assert_access(p_company_id, 'AP_CLERK');
    s := settings(p_company_id);
    if p_invoice_date > trunc(sysdate) then AFD_CORE.fail('The invoice date cannot be in the future.'); end if;
    if p_po_id is not null then
      select * into h from AFD_PUR_ORDERS where po_id = p_po_id and company_id = p_company_id;
      if h.supplier_id <> p_supplier_id then AFD_CORE.fail('The purchase order belongs to another supplier.'); end if;
      if h.doc_status not in ('ISSUED','CLOSED') then AFD_CORE.fail('Invoices can be matched only to an issued purchase order.'); end if;
      if h.currency_code <> p_currency then
        AFD_CORE.fail('The invoice currency (' || p_currency || ') must match the purchase order currency (' || h.currency_code || ').');
      end if;
      l_term := h.payment_term_id;
    end if;
    if l_term is null then select payment_term_id into l_term from AFD_PUR_SUPPLIERS where supplier_id = p_supplier_id and company_id = p_company_id; end if;
    if l_term is not null then select net_days into l_days from AFD_PAYMENT_TERMS where term_id = l_term; end if;
    insert into AFD_PUR_INVOICES (company_id, branch_id, supplier_invoice_no, supplier_id, po_id, invoice_date, due_date, currency_code,
                                  exchange_rate, match_type, supplier_total)
    values (p_company_id, h.branch_id, trim(p_supplier_invoice_no), p_supplier_id, p_po_id, p_invoice_date, p_invoice_date + nvl(l_days, 0),
            p_currency, AFD_CORE.fx_rate(p_company_id, p_currency, s.base_currency, p_invoice_date),
            nvl(p_match_type, case when h.po_type = 'SERVICE' then 'TWO_WAY' else s.default_match_type end), p_supplier_total)
    returning invoice_id into l_id;
    return l_id;
  exception
    when dup_val_on_index then
      AFD_CORE.fail('Duplicate invoice: supplier invoice ' || p_supplier_invoice_no || ' is already recorded for this supplier.', -20101);
    when no_data_found then AFD_CORE.fail('The purchase order or supplier does not belong to this company.', -20100);
  end;

  -- Quantity still invoiceable on a PO line under a match type, excluding one invoice.
  function invoiceable(pl in AFD_PUR_ORDER_LINES%rowtype, p_match_type in varchar2, p_exclude in number) return number is
    l_other number;
  begin
    select nvl(sum(l.quantity), 0) into l_other from AFD_PUR_INVOICE_LINES l join AFD_PUR_INVOICES i on i.invoice_id = l.invoice_id
     where l.po_line_id = pl.po_line_id and i.invoice_id <> nvl(p_exclude, -1) and i.doc_status not in ('CANCELLED','REJECTED');
    return case p_match_type
             when 'TWO_WAY' then pl.quantity
             when 'THREE_WAY' then pl.received_qty - pl.returned_qty
             -- four-way: accepted quantity; returns are taken from rejected goods first
             else pl.accepted_qty - greatest(pl.returned_qty - pl.rejected_qty, 0) end - l_other;
  end;

  procedure invoice_lines_from_po(p_invoice_id in number) is
    i AFD_PUR_INVOICES%rowtype := lock_inv(p_invoice_id); n pls_integer; q number;
  begin
    AFD_CORE.assert_access(i.company_id, 'AP_CLERK');
    if i.doc_status not in ('DRAFT','EXCEPTION') then AFD_CORE.fail('Lines can change only on a draft invoice.'); end if;
    if i.po_id is null then AFD_CORE.fail('Link the invoice to a purchase order first.'); end if;
    select nvl(max(line_no), 0) into n from AFD_PUR_INVOICE_LINES where invoice_id = i.invoice_id;
    for pl in (select * from AFD_PUR_ORDER_LINES where po_id = i.po_id and line_status <> 'CANCELLED'
                  and po_line_id not in (select po_line_id from AFD_PUR_INVOICE_LINES where invoice_id = i.invoice_id and po_line_id is not null)
                order by line_no) loop
      q := invoiceable(pl, i.match_type, i.invoice_id);
      if q > 0 then
        n := n + 10;
        insert into AFD_PUR_INVOICE_LINES (invoice_id, company_id, line_no, po_line_id, description, quantity, unit_price, tax_id, tax_rate)
        values (i.invoice_id, i.company_id, n, pl.po_line_id, pl.description, q, round(pl.unit_price * (1 - pl.discount_pct / 100), 6), pl.tax_id, pl.tax_rate);
      end if;
    end loop;
    invoice_recalc(i.invoice_id);
  end;

  procedure invoice_recalc(p_invoice_id in number) is
    i AFD_PUR_INVOICES%rowtype; l_sub number := 0; l_tax number := 0;
  begin
    select * into i from AFD_PUR_INVOICES where invoice_id = p_invoice_id for update;
    for l in (select invoice_line_id, tax_id, line_net, tax_rate from AFD_PUR_INVOICE_LINES where invoice_id = p_invoice_id) loop
      declare r number := case when l.tax_id is null then l.tax_rate else AFD_CORE.tax_rate(i.company_id, l.tax_id, i.invoice_date) end;
      begin
        if r <> l.tax_rate then update AFD_PUR_INVOICE_LINES set tax_rate = r where invoice_line_id = l.invoice_line_id; end if;
        l_sub := l_sub + l.line_net;
        l_tax := l_tax + AFD_CORE.round_amt(l.line_net * r / 100, i.currency_code);
      end;
    end loop;
    l_sub := AFD_CORE.round_amt(l_sub, i.currency_code);
    update AFD_PUR_INVOICES
       set subtotal = l_sub, tax_amount = l_tax, total_amount = l_sub + l_tax + freight_amount,
           total_amount_base = AFD_CORE.round_amt((l_sub + l_tax + freight_amount) * exchange_rate, AFD_CORE.base_currency(company_id)),
           match_status = 'NOT_MATCHED',
           doc_status = case when doc_status in ('EXCEPTION','MATCHED') then 'DRAFT' else doc_status end
     where invoice_id = p_invoice_id;
  end;

  function invoice_match(p_invoice_id in number) return varchar2 is
    i AFD_PUR_INVOICES%rowtype := lock_inv(p_invoice_id); s AFD_PUR_SETTINGS%rowtype; pl AFD_PUR_ORDER_LINES%rowtype;
    h AFD_PUR_ORDERS%rowtype; n pls_integer := 0; l_avail number; l_po_price number; l_exc pls_integer;

    procedure exc(p_line in number, p_type in varchar2, p_expected in number, p_actual in number) is
    begin
      insert into AFD_PUR_MATCH_EXCEPTIONS (company_id, invoice_id, invoice_line_id, exception_type, expected_value, actual_value, variance)
      values (i.company_id, i.invoice_id, p_line, p_type, p_expected, p_actual, p_actual - p_expected);
      if p_line is not null then update AFD_PUR_INVOICE_LINES set match_status = 'EXCEPTION' where invoice_line_id = p_line; end if;
      n := n + 1;
    end;
  begin
    AFD_CORE.assert_access(i.company_id, 'AP_CLERK');
    if i.doc_status not in ('DRAFT','EXCEPTION','MATCHED') then AFD_CORE.fail('Only a draft invoice can be matched.'); end if;
    invoice_recalc(i.invoice_id);
    select * into i from AFD_PUR_INVOICES where invoice_id = i.invoice_id;
    s := settings(i.company_id);
    select count(*) into l_exc from AFD_PUR_INVOICE_LINES where invoice_id = i.invoice_id;
    if l_exc = 0 then AFD_CORE.fail('Add invoice lines before matching.'); end if;
    update AFD_PUR_MATCH_EXCEPTIONS set exc_status = 'SUPERSEDED' where invoice_id = i.invoice_id and exc_status = 'OPEN';
    update AFD_PUR_INVOICE_LINES set match_status = 'MATCHED' where invoice_id = i.invoice_id;
    for l in (select * from AFD_PUR_INVOICE_LINES where invoice_id = i.invoice_id order by line_no) loop
      if l.po_line_id is null then exc(l.invoice_line_id, 'NO_PO_LINE', null, l.quantity);
      else
        select * into pl from AFD_PUR_ORDER_LINES where po_line_id = l.po_line_id;
        select * into h from AFD_PUR_ORDERS where po_id = pl.po_id;
        if h.supplier_id <> i.supplier_id then exc(l.invoice_line_id, 'SUPPLIER_MISMATCH', h.supplier_id, i.supplier_id); end if;
        if h.currency_code <> i.currency_code then exc(l.invoice_line_id, 'CURRENCY_MISMATCH', null, null); end if;
        if h.doc_status not in ('ISSUED','CLOSED') or pl.line_status = 'CANCELLED' then exc(l.invoice_line_id, 'PO_NOT_OPEN', null, null); end if;
        l_avail := invoiceable(pl, i.match_type, i.invoice_id);
        if i.match_type in ('THREE_WAY','FOUR_WAY') and pl.received_qty = 0 then
          exc(l.invoice_line_id, 'NO_RECEIPT', 0, l.quantity);
        elsif l.quantity > l_avail * (1 + s.qty_tolerance_pct / 100) then
          exc(l.invoice_line_id, case i.match_type when 'TWO_WAY' then 'QTY_OVER_PO' when 'THREE_WAY' then 'QTY_OVER_RECEIPT'
                                 else 'QTY_OVER_ACCEPTED' end, l_avail, l.quantity);
        end if;
        l_po_price := round(pl.unit_price * (1 - pl.discount_pct / 100), 6);
        if abs(l.unit_price - l_po_price) > l_po_price * s.price_tolerance_pct / 100 then
          exc(l.invoice_line_id, 'PRICE_VARIANCE', l_po_price, l.unit_price);
        end if;
        if l.tax_rate <> pl.tax_rate then exc(l.invoice_line_id, 'TAX_VARIANCE', pl.tax_rate, l.tax_rate); end if;
      end if;
    end loop;
    if abs(i.total_amount - i.supplier_total) > s.amount_tolerance then
      exc(null, 'TOTAL_VARIANCE', i.total_amount, i.supplier_total);
    end if;
    update AFD_PUR_INVOICES set match_status = case when n = 0 then 'MATCHED' else 'EXCEPTION' end,
           doc_status = case when n = 0 then 'MATCHED' else 'EXCEPTION' end
     where invoice_id = i.invoice_id;
    AFD_CORE.history(i.company_id, c_inv, i.invoice_id, i.invoice_no, 'MATCHED_' || i.match_type, i.doc_status,
                     case when n = 0 then 'MATCHED' else 'EXCEPTION' end, n || ' exception(s)');
    if n > 0 then
      AFD_CORE.notify(i.company_id, 'INVOICE_EXCEPTION', 'Invoice exceptions: ' || i.invoice_no, n || ' matching exception(s) need review.',
                      p_capability => 'AP_CLERK', p_doc_type => c_inv, p_doc_id => i.invoice_id);
    end if;
    return case when n = 0 then 'MATCHED' else 'EXCEPTION' end;
  end;

  procedure exception_resolve(p_exception_id in number, p_status in varchar2, p_note in varchar2) is
    e AFD_PUR_MATCH_EXCEPTIONS%rowtype; i AFD_PUR_INVOICES%rowtype; n pls_integer;
  begin
    select * into e from AFD_PUR_MATCH_EXCEPTIONS where exception_id = p_exception_id for update;
    i := lock_inv(e.invoice_id);
    AFD_CORE.assert_access(i.company_id, 'AP_CLERK');
    if e.exc_status <> 'OPEN' then AFD_CORE.fail('This exception is already closed.'); end if;
    if p_status not in ('RESOLVED','WAIVED') then AFD_CORE.fail('Choose Resolved or Waived.'); end if;
    if trim(p_note) is null then AFD_CORE.fail('Enter a resolution note.'); end if;
    if e.exception_type in ('SUPPLIER_MISMATCH','CURRENCY_MISMATCH','PO_NOT_OPEN') and p_status = 'WAIVED' then
      AFD_CORE.fail('This exception cannot be waived; correct the invoice instead.');
    end if;
    if p_status = 'WAIVED' and e.exception_type in ('QTY_OVER_RECEIPT','QTY_OVER_ACCEPTED','NO_RECEIPT','QTY_OVER_PO')
       and not AFD_CORE.has_access(i.company_id, 'ADMIN') then
      AFD_CORE.fail('Only a Purchase administrator can waive a quantity exception.', -20100);
    end if;
    update AFD_PUR_MATCH_EXCEPTIONS set exc_status = p_status, resolved_by = AFD_CORE.app_user, resolved_at = systimestamp,
           resolution_note = p_note where exception_id = e.exception_id;
    if e.invoice_line_id is not null then
      select count(*) into n from AFD_PUR_MATCH_EXCEPTIONS where invoice_line_id = e.invoice_line_id and exc_status = 'OPEN';
      if n = 0 then update AFD_PUR_INVOICE_LINES set match_status = 'OVERRIDDEN' where invoice_line_id = e.invoice_line_id; end if;
    end if;
    select count(*) into n from AFD_PUR_MATCH_EXCEPTIONS where invoice_id = i.invoice_id and exc_status = 'OPEN';
    if n = 0 then
      update AFD_PUR_INVOICES set match_status = 'OVERRIDDEN', doc_status = 'MATCHED' where invoice_id = i.invoice_id;
    end if;
    AFD_CORE.history(i.company_id, c_inv, i.invoice_id, i.invoice_no, 'EXCEPTION_' || p_status, null, null, e.exception_type || ': ' || p_note);
  end;

  procedure invoice_submit(p_invoice_id in number, p_row_version in number default null, p_request_key in varchar2 default null) is
    i AFD_PUR_INVOICES%rowtype := lock_inv(p_invoice_id); s AFD_PUR_SETTINGS%rowtype; n pls_integer;
  begin
    AFD_CORE.assert_access(i.company_id, 'AP_CLERK');
    AFD_CORE.check_version(p_row_version, i.row_version);
    AFD_CORE.claim_request(p_request_key, 'INVOICE_SUBMIT');
    if i.doc_status <> 'MATCHED' or i.match_status not in ('MATCHED','OVERRIDDEN') then
      AFD_CORE.fail('Match the invoice and clear all exceptions before submitting.');
    end if;
    select count(*) into n from AFD_PUR_MATCH_EXCEPTIONS where invoice_id = i.invoice_id and exc_status = 'OPEN';
    if n > 0 then AFD_CORE.fail('Open matching exceptions remain.'); end if;
    s := settings(i.company_id);
    set_inv_status(i, 'SUBMITTED', 'SUBMITTED');
    AFD_CORE.approval_start(i.company_id, 'PURCHASE', c_inv, i.invoice_id, i.invoice_no, i.total_amount_base, s.base_currency, i.branch_id);
  end;

  procedure invoice_approved(i in AFD_PUR_INVOICES%rowtype) is
    h AFD_PUR_ORDERS%rowtype; l_res varchar2(20); l_payload clob;
  begin
    for l in (select * from AFD_PUR_INVOICE_LINES where invoice_id = i.invoice_id and po_line_id is not null) loop
      update AFD_PUR_ORDER_LINES set invoiced_qty = invoiced_qty + l.quantity, invoiced_amount = invoiced_amount + l.line_net
       where po_line_id = l.po_line_id;
      select * into h from AFD_PUR_ORDERS where po_id = (select po_id from AFD_PUR_ORDER_LINES where po_line_id = l.po_line_id);
      -- Budget: relieve the order commitment by the invoiced value and record actual spend.
      for pl in (select * from AFD_PUR_ORDER_LINES where po_line_id = l.po_line_id) loop
        declare l_commit number;
        begin
          select nvl(sum(amount), 0) into l_commit from AFD_BUDGET_CONSUMPTION
           where doc_type = AFD_PUR.c_po and doc_id = h.po_id and doc_line_id = pl.po_line_id and stage = 'COMMITTED';
          if l_commit > 0 then
            insert into AFD_BUDGET_CONSUMPTION (budget_id, company_id, doc_type, doc_id, doc_line_id, stage, amount)
            select c.budget_id, c.company_id, c.doc_type, c.doc_id, c.doc_line_id, 'COMMITTED',
                   -least(l_commit, round(l.line_net * AFD_CORE.fx_rate(i.company_id, i.currency_code, b.currency_code, i.invoice_date), 4))
              from (select budget_id, company_id, doc_type, doc_id, doc_line_id from AFD_BUDGET_CONSUMPTION
                     where doc_type = AFD_PUR.c_po and doc_id = h.po_id and doc_line_id = pl.po_line_id and stage = 'COMMITTED' and amount > 0
                     order by consumption_id desc fetch first 1 row only) c
              join AFD_BUDGETS b on b.budget_id = c.budget_id;
          end if;
          l_res := AFD_CORE.budget_consume(i.company_id, c_inv, i.invoice_id, l.invoice_line_id, i.invoice_date, pl.cost_center_id,
                                           pl.project_id, pl.account_ref_id, l.line_net, i.currency_code, 'ACTUAL', false);
        end;
      end loop;
      for rl in (select receipt_line_id from AFD_PUR_RECEIPT_LINES where po_line_id = l.po_line_id and line_status <> 'CANCELLED'
                  order by receipt_line_id fetch first 1 row only) loop
        update AFD_PUR_RECEIPT_LINES set invoiced_qty = invoiced_qty + l.quantity where receipt_line_id = rl.receipt_line_id;
      end loop;
      AFD_PUR.po_refresh_progress(h.po_id);
    end loop;
    select json_object('invoice_id' value i.invoice_id, 'invoice_no' value i.invoice_no, 'supplier_id' value i.supplier_id,
             'supplier_invoice_no' value i.supplier_invoice_no, 'invoice_date' value to_char(i.invoice_date, 'YYYY-MM-DD'),
             'due_date' value to_char(i.due_date, 'YYYY-MM-DD'), 'currency' value i.currency_code, 'exchange_rate' value i.exchange_rate,
             'subtotal' value i.subtotal, 'tax' value i.tax_amount, 'freight' value i.freight_amount, 'total' value i.total_amount,
             'advance_applied' value i.advance_applied, 'match_type' value i.match_type,
             'lines' value json_arrayagg(json_object('po_line_id' value po_line_id, 'net' value line_net, 'tax_rate' value tax_rate,
                                                     'tax_id' value tax_id) returning clob) returning clob)
      into l_payload from AFD_PUR_INVOICE_LINES where invoice_id = i.invoice_id;
    AFD_CORE.emit(i.company_id, 'FINANCE', 'AP_INVOICE_APPROVED', c_inv, i.invoice_id, i.invoice_no, 'AP_INVOICE:' || i.invoice_id, l_payload);
    set_inv_status(i, 'POSTING_PENDING', 'SENT_TO_FINANCE', 'Awaiting Accounts Payable integration; no ledger posting performed.');
  end;

  procedure invoice_hold(p_invoice_id in number, p_reason in varchar2) is
    i AFD_PUR_INVOICES%rowtype := lock_inv(p_invoice_id);
  begin
    AFD_CORE.assert_access(i.company_id, 'AP_CLERK');
    if trim(p_reason) is null then AFD_CORE.fail('Enter a reason for the hold.'); end if;
    if i.doc_status not in ('DRAFT','EXCEPTION','MATCHED') then AFD_CORE.fail('This invoice cannot be put on hold now.'); end if;
    set_inv_status(i, 'ON_HOLD', 'HOLD', p_reason);
  end;

  procedure invoice_release_hold(p_invoice_id in number) is
    i AFD_PUR_INVOICES%rowtype := lock_inv(p_invoice_id);
  begin
    AFD_CORE.assert_access(i.company_id, 'AP_CLERK');
    if i.doc_status <> 'ON_HOLD' then AFD_CORE.fail('The invoice is not on hold.'); end if;
    update AFD_PUR_INVOICES set match_status = 'NOT_MATCHED' where invoice_id = i.invoice_id;
    set_inv_status(i, 'DRAFT', 'HOLD_RELEASED');
  end;

  procedure invoice_cancel(p_invoice_id in number, p_reason in varchar2) is
    i AFD_PUR_INVOICES%rowtype := lock_inv(p_invoice_id);
  begin
    AFD_CORE.assert_access(i.company_id, 'AP_CLERK');
    if trim(p_reason) is null then AFD_CORE.fail('Enter a cancellation reason.'); end if;
    if i.doc_status not in ('DRAFT','EXCEPTION','MATCHED','REJECTED','ON_HOLD') then
      AFD_CORE.fail('An approved invoice cannot be cancelled; record a supplier credit note instead.');
    end if;
    update AFD_PUR_ADVANCE_APPLICATIONS set app_status = 'REVERSED' where invoice_id = i.invoice_id and app_status = 'ACTIVE';
    for a in (select advance_id, sum(amount) amt from AFD_PUR_ADVANCE_APPLICATIONS where invoice_id = i.invoice_id group by advance_id) loop
      update AFD_PUR_ADVANCES set applied_amount = greatest(applied_amount - a.amt, 0) where advance_id = a.advance_id;
    end loop;
    update AFD_PUR_INVOICES set advance_applied = 0 where invoice_id = i.invoice_id;
    update AFD_PUR_MATCH_EXCEPTIONS set exc_status = 'SUPERSEDED' where invoice_id = i.invoice_id and exc_status = 'OPEN';
    AFD_CORE.approval_cancel(c_inv, i.invoice_id);
    set_inv_status(i, 'CANCELLED', 'CANCELLED', p_reason);
  end;

  procedure advance_apply(p_invoice_id in number, p_advance_id in number, p_amount in number) is
    i AFD_PUR_INVOICES%rowtype := lock_inv(p_invoice_id); a AFD_PUR_ADVANCES%rowtype;
  begin
    AFD_CORE.assert_access(i.company_id, 'AP_CLERK');
    select * into a from AFD_PUR_ADVANCES where advance_id = p_advance_id and company_id = i.company_id for update;
    if i.doc_status not in ('DRAFT','EXCEPTION','MATCHED') then AFD_CORE.fail('Advances can be applied only before the invoice is submitted.'); end if;
    if a.supplier_id <> i.supplier_id or a.currency_code <> i.currency_code then AFD_CORE.fail('The advance belongs to another supplier or currency.'); end if;
    if a.doc_status <> 'PAID' then AFD_CORE.fail('Only advances confirmed as paid by Finance can be applied.'); end if;
    if p_amount <= 0 or p_amount > a.paid_amount - a.applied_amount then
      AFD_CORE.fail('Only ' || (a.paid_amount - a.applied_amount) || ' of this advance is available.');
    end if;
    if i.advance_applied + p_amount > i.total_amount then AFD_CORE.fail('Applied advances cannot exceed the invoice total.'); end if;
    insert into AFD_PUR_ADVANCE_APPLICATIONS (company_id, advance_id, invoice_id, amount) values (i.company_id, a.advance_id, i.invoice_id, p_amount);
    update AFD_PUR_ADVANCES set applied_amount = applied_amount + p_amount where advance_id = a.advance_id;
    update AFD_PUR_INVOICES set advance_applied = advance_applied + p_amount where invoice_id = i.invoice_id;
    AFD_CORE.history(i.company_id, c_inv, i.invoice_id, i.invoice_no, 'ADVANCE_APPLIED', null, null, a.advance_no || ': ' || p_amount);
  exception when no_data_found then AFD_CORE.fail('Advance not found for this company.', -20100);
  end;

  ------------------------------------------------------------------ notes
  function debit_note_from_return(p_return_id in number) return number is
    t AFD_PUR_RETURNS%rowtype; h AFD_PUR_ORDERS%rowtype; l_tax number := 0; l_net number := 0; l_id number;
  begin
    select * into t from AFD_PUR_RETURNS where return_id = p_return_id;
    AFD_CORE.assert_access(t.company_id, 'AP_CLERK');
    if t.doc_status <> 'POSTED' then AFD_CORE.fail('Post the return before raising a debit note.'); end if;
    select * into h from AFD_PUR_ORDERS where po_id = t.po_id;
    for l in (select x.line_amount, pl.tax_rate from AFD_PUR_RETURN_LINES x
                join AFD_PUR_RECEIPT_LINES rl on rl.receipt_line_id = x.receipt_line_id
                join AFD_PUR_ORDER_LINES pl on pl.po_line_id = rl.po_line_id
               where x.return_id = t.return_id) loop
      l_net := l_net + l.line_amount;
      l_tax := l_tax + AFD_CORE.round_amt(l.line_amount * l.tax_rate / 100, h.currency_code);
    end loop;
    insert into AFD_PUR_NOTES (company_id, note_type, supplier_id, return_id, currency_code, reason, net_amount, tax_amount)
    values (t.company_id, 'DEBIT', t.supplier_id, t.return_id, h.currency_code, 'Goods returned: ' || t.reason,
            AFD_CORE.round_amt(l_net, h.currency_code), l_tax)
    returning note_id into l_id;
    return l_id;
  exception when dup_val_on_index then AFD_CORE.fail('A debit note already exists for this return.', -20101);
  end;

  procedure note_submit(p_note_id in number) is
    n AFD_PUR_NOTES%rowtype; s AFD_PUR_SETTINGS%rowtype; l_dt varchar2(30);
  begin
    select * into n from AFD_PUR_NOTES where note_id = p_note_id for update;
    AFD_CORE.assert_access(n.company_id, 'AP_CLERK');
    if n.doc_status <> 'DRAFT' then AFD_CORE.fail('Only a draft note can be submitted.'); end if;
    if n.invoice_id is not null then
      declare i AFD_PUR_INVOICES%rowtype;
      begin
        select * into i from AFD_PUR_INVOICES where invoice_id = n.invoice_id;
        if i.supplier_id <> n.supplier_id or i.currency_code <> n.currency_code then AFD_CORE.fail('The note must match the invoice supplier and currency.'); end if;
        if n.note_type = 'CREDIT' and n.total_amount > i.total_amount then AFD_CORE.fail('A credit note cannot exceed the invoice total.'); end if;
      end;
    end if;
    s := settings(n.company_id);
    l_dt := case n.note_type when 'DEBIT' then c_dn else c_cn end;
    update AFD_PUR_NOTES set doc_status = 'SUBMITTED' where note_id = n.note_id;
    AFD_CORE.history(n.company_id, l_dt, n.note_id, n.note_no, 'SUBMITTED', 'DRAFT', 'SUBMITTED');
    AFD_CORE.approval_start(n.company_id, 'PURCHASE', l_dt, n.note_id, n.note_no,
                            AFD_CORE.round_amt(n.total_amount * AFD_CORE.fx_rate(n.company_id, n.currency_code, s.base_currency, n.note_date), s.base_currency),
                            s.base_currency);
  end;

  procedure note_cancel(p_note_id in number, p_reason in varchar2) is
    n AFD_PUR_NOTES%rowtype;
  begin
    select * into n from AFD_PUR_NOTES where note_id = p_note_id for update;
    AFD_CORE.assert_access(n.company_id, 'AP_CLERK');
    if n.doc_status not in ('DRAFT','SUBMITTED','REJECTED') then AFD_CORE.fail('An approved note cannot be cancelled.'); end if;
    AFD_CORE.approval_cancel(case n.note_type when 'DEBIT' then c_dn else c_cn end, n.note_id);
    update AFD_PUR_NOTES set doc_status = 'CANCELLED' where note_id = n.note_id;
    AFD_CORE.history(n.company_id, case n.note_type when 'DEBIT' then c_dn else c_cn end, n.note_id, n.note_no, 'CANCELLED', 'DRAFT', 'CANCELLED', p_reason);
  end;

  ------------------------------------------------------------------ advances and payment requests
  procedure advance_submit(p_advance_id in number) is
    a AFD_PUR_ADVANCES%rowtype; s AFD_PUR_SETTINGS%rowtype; h AFD_PUR_ORDERS%rowtype; l_pct number; l_other number;
  begin
    select * into a from AFD_PUR_ADVANCES where advance_id = p_advance_id for update;
    AFD_CORE.assert_any(a.company_id, 'AP_CLERK,BUYER');
    if a.doc_status <> 'DRAFT' then AFD_CORE.fail('Only a draft advance can be submitted.'); end if;
    AFD_PUR.assert_supplier_usable(a.company_id, a.supplier_id);
    if a.po_id is not null then
      select * into h from AFD_PUR_ORDERS where po_id = a.po_id;
      if h.supplier_id <> a.supplier_id or h.currency_code <> a.currency_code then AFD_CORE.fail('The advance must match the order supplier and currency.'); end if;
      if h.doc_status not in ('APPROVED','ISSUED') then AFD_CORE.fail('Advances need an approved purchase order.'); end if;
      select nvl(max(advance_pct), 100) into l_pct from AFD_PAYMENT_TERMS where term_id = h.payment_term_id;
      select nvl(sum(amount), 0) into l_other from AFD_PUR_ADVANCES where po_id = a.po_id and advance_id <> a.advance_id
         and doc_status not in ('CANCELLED','REJECTED');
      if l_other + a.amount > h.total_amount * nvl(l_pct, 100) / 100 then
        AFD_CORE.fail('Advances would exceed ' || l_pct || '% of the order value allowed by the payment terms.');
      end if;
    end if;
    s := settings(a.company_id);
    update AFD_PUR_ADVANCES set doc_status = 'SUBMITTED' where advance_id = a.advance_id;
    AFD_CORE.history(a.company_id, c_adv, a.advance_id, a.advance_no, 'SUBMITTED', 'DRAFT', 'SUBMITTED');
    AFD_CORE.approval_start(a.company_id, 'PURCHASE', c_adv, a.advance_id, a.advance_no,
      AFD_CORE.round_amt(a.amount * AFD_CORE.fx_rate(a.company_id, a.currency_code, s.base_currency, trunc(sysdate)), s.base_currency), s.base_currency);
  end;

  procedure advance_confirm_paid(p_advance_id in number, p_amount in number, p_payment_ref in varchar2) is
    a AFD_PUR_ADVANCES%rowtype;
  begin
    select * into a from AFD_PUR_ADVANCES where advance_id = p_advance_id for update;
    AFD_CORE.assert_access(a.company_id, 'ADMIN');
    if a.doc_status <> 'PAYMENT_PENDING' then AFD_CORE.fail('The advance is not awaiting payment.'); end if;
    if trim(p_payment_ref) is null or p_amount <= 0 or p_amount > a.amount then AFD_CORE.fail('Provide the Finance payment reference and a valid amount.'); end if;
    update AFD_PUR_ADVANCES set paid_amount = p_amount, payment_ref = p_payment_ref, doc_status = 'PAID' where advance_id = a.advance_id;
    AFD_CORE.history(a.company_id, c_adv, a.advance_id, a.advance_no, 'PAYMENT_CONFIRMED', a.doc_status, 'PAID', 'Finance reference ' || p_payment_ref);
  end;

  function payment_request_for_invoice(p_invoice_id in number, p_amount in number default null) return number is
    i AFD_PUR_INVOICES%rowtype; l_req number; l_amt number; l_id number;
  begin
    select * into i from AFD_PUR_INVOICES where invoice_id = p_invoice_id;
    AFD_CORE.assert_access(i.company_id, 'AP_CLERK');
    if i.doc_status not in ('APPROVED','POSTING_PENDING') then AFD_CORE.fail('Only an approved invoice can be requested for payment.'); end if;
    select nvl(sum(amount), 0) into l_req from AFD_PUR_PAYMENT_REQUESTS where invoice_id = i.invoice_id and doc_status not in ('CANCELLED','REJECTED');
    l_amt := nvl(p_amount, i.total_amount - i.advance_applied - l_req);
    if l_amt <= 0 or l_req + l_amt > i.total_amount - i.advance_applied then
      AFD_CORE.fail('Requested amount exceeds the unpaid balance of ' || (i.total_amount - i.advance_applied - l_req) || '.');
    end if;
    insert into AFD_PUR_PAYMENT_REQUESTS (company_id, supplier_id, invoice_id, currency_code, amount, requested_date)
    values (i.company_id, i.supplier_id, i.invoice_id, i.currency_code, l_amt, greatest(trunc(sysdate), nvl(i.due_date, trunc(sysdate))))
    returning pay_request_id into l_id;
    return l_id;
  end;

  function payment_request_for_advance(p_advance_id in number) return number is
    a AFD_PUR_ADVANCES%rowtype; l_id number; n pls_integer;
  begin
    select * into a from AFD_PUR_ADVANCES where advance_id = p_advance_id;
    AFD_CORE.assert_access(a.company_id, 'AP_CLERK');
    if a.doc_status <> 'APPROVED' then AFD_CORE.fail('Only an approved advance can be requested for payment.'); end if;
    select count(*) into n from AFD_PUR_PAYMENT_REQUESTS where advance_id = a.advance_id and doc_status not in ('CANCELLED','REJECTED');
    if n > 0 then AFD_CORE.fail('A payment request already exists for this advance.', -20101); end if;
    insert into AFD_PUR_PAYMENT_REQUESTS (company_id, supplier_id, advance_id, currency_code, amount)
    values (a.company_id, a.supplier_id, a.advance_id, a.currency_code, a.amount) returning pay_request_id into l_id;
    return l_id;
  end;

  procedure payment_request_submit(p_pay_request_id in number) is
    p AFD_PUR_PAYMENT_REQUESTS%rowtype; s AFD_PUR_SETTINGS%rowtype;
  begin
    select * into p from AFD_PUR_PAYMENT_REQUESTS where pay_request_id = p_pay_request_id for update;
    AFD_CORE.assert_access(p.company_id, 'AP_CLERK');
    if p.doc_status <> 'DRAFT' then AFD_CORE.fail('Only a draft payment request can be submitted.'); end if;
    AFD_PUR.assert_supplier_usable(p.company_id, p.supplier_id);
    s := settings(p.company_id);
    update AFD_PUR_PAYMENT_REQUESTS set doc_status = 'SUBMITTED' where pay_request_id = p.pay_request_id;
    AFD_CORE.history(p.company_id, c_pay, p.pay_request_id, p.request_no, 'SUBMITTED', 'DRAFT', 'SUBMITTED');
    AFD_CORE.approval_start(p.company_id, 'PURCHASE', c_pay, p.pay_request_id, p.request_no,
      AFD_CORE.round_amt(p.amount * AFD_CORE.fx_rate(p.company_id, p.currency_code, s.base_currency, trunc(sysdate)), s.base_currency), s.base_currency);
  end;

  procedure payment_request_send(p_pay_request_id in number) is
    p AFD_PUR_PAYMENT_REQUESTS%rowtype;
  begin
    select * into p from AFD_PUR_PAYMENT_REQUESTS where pay_request_id = p_pay_request_id for update;
    AFD_CORE.assert_access(p.company_id, 'AP_CLERK');
    if p.doc_status <> 'APPROVED' then AFD_CORE.fail('Only an approved payment request can be sent to Finance.'); end if;
    update AFD_PUR_PAYMENT_REQUESTS set doc_status = 'SENT_TO_FINANCE' where pay_request_id = p.pay_request_id;
    if p.advance_id is not null then update AFD_PUR_ADVANCES set doc_status = 'PAYMENT_PENDING' where advance_id = p.advance_id; end if;
    AFD_CORE.emit(p.company_id, 'FINANCE', 'PAYMENT_REQUESTED', c_pay, p.pay_request_id, p.request_no, 'PAYMENT_REQUEST:' || p.pay_request_id,
                  json_object('pay_request_id' value p.pay_request_id, 'supplier_id' value p.supplier_id, 'invoice_id' value p.invoice_id,
                              'advance_id' value p.advance_id, 'currency' value p.currency_code, 'amount' value p.amount,
                              'requested_date' value to_char(p.requested_date, 'YYYY-MM-DD')));
    AFD_CORE.history(p.company_id, c_pay, p.pay_request_id, p.request_no, 'SENT_TO_FINANCE', 'APPROVED', 'SENT_TO_FINANCE',
                     'Integration pending: no payment is executed by Purchase.');
  end;

  procedure payment_request_cancel(p_pay_request_id in number, p_reason in varchar2) is
    p AFD_PUR_PAYMENT_REQUESTS%rowtype;
  begin
    select * into p from AFD_PUR_PAYMENT_REQUESTS where pay_request_id = p_pay_request_id for update;
    AFD_CORE.assert_access(p.company_id, 'AP_CLERK');
    if p.doc_status not in ('DRAFT','SUBMITTED','APPROVED','REJECTED') then AFD_CORE.fail('A request sent to Finance can only be withdrawn by Finance.'); end if;
    AFD_CORE.approval_cancel(c_pay, p.pay_request_id);
    update AFD_PUR_PAYMENT_REQUESTS set doc_status = 'CANCELLED' where pay_request_id = p.pay_request_id;
    AFD_CORE.history(p.company_id, c_pay, p.pay_request_id, p.request_no, 'CANCELLED', p.doc_status, 'CANCELLED', p_reason);
  end;

  ------------------------------------------------------------------ approval outcomes
  procedure on_decision(p_doc_type in varchar2, p_doc_id in number, p_outcome in varchar2, p_comments in varchar2) is
  begin
    if p_doc_type = c_inv then
      declare i AFD_PUR_INVOICES%rowtype := lock_inv(p_doc_id);
      begin
        if i.doc_status <> 'SUBMITTED' then AFD_CORE.fail('The invoice is not awaiting approval.'); end if;
        if p_outcome = 'APPROVED' then
          set_inv_status(i, 'APPROVED', 'APPROVED', p_comments);
          select * into i from AFD_PUR_INVOICES where invoice_id = i.invoice_id;
          invoice_approved(i);
        else
          set_inv_status(i, 'REJECTED', 'REJECTED', p_comments);
        end if;
      end;
    elsif p_doc_type in (c_dn, c_cn) then
      declare n AFD_PUR_NOTES%rowtype;
      begin
        select * into n from AFD_PUR_NOTES where note_id = p_doc_id for update;
        if n.doc_status <> 'SUBMITTED' then AFD_CORE.fail('The note is not awaiting approval.'); end if;
        if p_outcome = 'APPROVED' then
          update AFD_PUR_NOTES set doc_status = 'POSTING_PENDING' where note_id = n.note_id;
          AFD_CORE.emit(n.company_id, 'FINANCE', case n.note_type when 'DEBIT' then 'AP_DEBIT_NOTE' else 'AP_CREDIT_NOTE' end, p_doc_type,
                        n.note_id, n.note_no, 'AP_NOTE:' || n.note_id,
                        json_object('note_id' value n.note_id, 'note_no' value n.note_no, 'type' value n.note_type, 'supplier_id' value n.supplier_id,
                                    'invoice_id' value n.invoice_id, 'return_id' value n.return_id, 'currency' value n.currency_code,
                                    'net' value n.net_amount, 'tax' value n.tax_amount, 'total' value n.total_amount));
        else
          update AFD_PUR_NOTES set doc_status = 'REJECTED' where note_id = n.note_id;
        end if;
        AFD_CORE.history(n.company_id, p_doc_type, n.note_id, n.note_no, p_outcome, n.doc_status,
                         case when p_outcome = 'APPROVED' then 'POSTING_PENDING' else 'REJECTED' end, p_comments);
      end;
    elsif p_doc_type = c_adv then
      declare a AFD_PUR_ADVANCES%rowtype;
      begin
        select * into a from AFD_PUR_ADVANCES where advance_id = p_doc_id for update;
        update AFD_PUR_ADVANCES set doc_status = case when p_outcome = 'APPROVED' then 'APPROVED' else 'REJECTED' end where advance_id = a.advance_id;
        AFD_CORE.history(a.company_id, c_adv, a.advance_id, a.advance_no, p_outcome, a.doc_status, p_outcome, p_comments);
      end;
    elsif p_doc_type = c_pay then
      declare p AFD_PUR_PAYMENT_REQUESTS%rowtype;
      begin
        select * into p from AFD_PUR_PAYMENT_REQUESTS where pay_request_id = p_doc_id for update;
        update AFD_PUR_PAYMENT_REQUESTS set doc_status = case when p_outcome = 'APPROVED' then 'APPROVED' else 'REJECTED' end where pay_request_id = p.pay_request_id;
        AFD_CORE.history(p.company_id, c_pay, p.pay_request_id, p.request_no, p_outcome, p.doc_status, p_outcome, p_comments);
      end;
    else
      AFD_CORE.fail('No approval handler for ' || p_doc_type || '.');
    end if;
  end;

  ------------------------------------------------------------------ supplier performance
  procedure refresh_scorecards(p_company_id in number, p_from in date, p_to in date) is
  begin
    AFD_CORE.assert_access(p_company_id, 'VIEWER');
    if p_to < p_from then AFD_CORE.fail('The period end is before its start.'); end if;
    merge into AFD_PUR_SCORECARDS t using (
      select s.supplier_id,
             (select count(*) from AFD_PUR_ORDERS o where o.supplier_id = s.supplier_id and o.po_date between p_from and p_to
                 and o.doc_status not in ('DRAFT','CANCELLED','REJECTED')) po_count,
             (select count(*) from AFD_PUR_RECEIPT_LINES rl join AFD_PUR_RECEIPTS r on r.receipt_id = rl.receipt_id
               where r.supplier_id = s.supplier_id and r.doc_status = 'POSTED' and r.receipt_date between p_from and p_to) rcv_lines,
             (select round(100 * avg(case when r.receipt_date <= nvl(pl.need_by_date, r.receipt_date) then 1 else 0 end), 2)
                from AFD_PUR_RECEIPT_LINES rl join AFD_PUR_RECEIPTS r on r.receipt_id = rl.receipt_id
                join AFD_PUR_ORDER_LINES pl on pl.po_line_id = rl.po_line_id
               where r.supplier_id = s.supplier_id and r.doc_status = 'POSTED' and r.receipt_date between p_from and p_to) on_time,
             (select round(100 * sum(rl.accepted_qty) / nullif(sum(rl.accepted_qty + rl.rejected_qty), 0), 2)
                from AFD_PUR_RECEIPT_LINES rl join AFD_PUR_RECEIPTS r on r.receipt_id = rl.receipt_id
               where r.supplier_id = s.supplier_id and r.doc_status = 'POSTED' and r.receipt_date between p_from and p_to) quality,
             (select round(100 * count(distinct case when e.exception_id is not null then i.invoice_id end) / nullif(count(distinct i.invoice_id), 0), 2)
                from AFD_PUR_INVOICES i left join AFD_PUR_MATCH_EXCEPTIONS e on e.invoice_id = i.invoice_id
               where i.supplier_id = s.supplier_id and i.invoice_date between p_from and p_to and i.doc_status <> 'CANCELLED') inv_exc,
             (select nvl(sum(o.total_amount_base), 0) from AFD_PUR_ORDERS o where o.supplier_id = s.supplier_id
                 and o.po_date between p_from and p_to and o.doc_status not in ('DRAFT','CANCELLED','REJECTED')) spend
        from AFD_PUR_SUPPLIERS s where s.company_id = p_company_id) x
    on (t.supplier_id = x.supplier_id and t.period_start = p_from and t.period_end = p_to)
    when matched then update set po_count = x.po_count, receipt_lines = x.rcv_lines, on_time_pct = x.on_time, quality_accept_pct = x.quality,
         invoice_exception_pct = x.inv_exc, spend_base = x.spend, computed_at = systimestamp,
         overall_score = case when x.rcv_lines > 0 then round(0.4 * nvl(x.on_time, 0) + 0.4 * nvl(x.quality, 0) + 0.2 * (100 - nvl(x.inv_exc, 0)), 2) end
    when not matched then insert (company_id, supplier_id, period_start, period_end, po_count, receipt_lines, on_time_pct, quality_accept_pct,
                                  invoice_exception_pct, spend_base, overall_score)
         values (p_company_id, x.supplier_id, p_from, p_to, x.po_count, x.rcv_lines, x.on_time, x.quality, x.inv_exc, x.spend,
                 case when x.rcv_lines > 0 then round(0.4 * nvl(x.on_time, 0) + 0.4 * nvl(x.quality, 0) + 0.2 * (100 - nvl(x.inv_exc, 0)), 2) end);
  end;
end AFD_PUR_AP;
/
