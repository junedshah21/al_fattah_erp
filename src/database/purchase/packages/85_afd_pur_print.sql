-- Purchase document data for printing with the shared AFD_PRINT renderer and the Configuration
-- document templates. A document is read only when its company is one of the user's companies.
create or replace package AFD_PUR_PRINT authid definer as
  -- Document types that can be printed (comma-separated, for page conditions and LOVs).
  c_types constant varchar2(400) := 'PURCHASE_REQUISITION,PURCHASE_ORDER,PURCHASE_RFQ,PURCHASE_CONTRACT,GOODS_RECEIPT,'
                                  || 'SERVICE_ENTRY,PURCHASE_RETURN,PURCHASE_DEBIT_NOTE,PURCHASE_CREDIT_NOTE,SUPPLIER_INVOICE,'
                                  || 'SUPPLIER_ADVANCE,PAYMENT_REQUEST';
  function document(p_doc_type in varchar2, p_doc_id in number, p_language in varchar2 default null) return AFD_PRINT.t_doc;
  function html(p_doc_type in varchar2, p_doc_id in number, p_language in varchar2 default null) return clob;
  function placeholders_html(p_doc_type in varchar2, p_doc_id in number) return clob;
  -- Template that would be used ('built-in' when none is configured), for the print page.
  function template_label(p_doc_type in varchar2, p_doc_id in number, p_language in varchar2 default null) return varchar2;
  -- Print page body: a screen-only note naming the template, then the document. Errors are shown as a message.
  function page_html(p_doc_type in varchar2, p_doc_id in number, p_language in varchar2 default null) return clob;
end AFD_PUR_PRINT;
/
create or replace package body AFD_PUR_PRINT as

  function d(p in date) return varchar2 is begin return to_char(p, 'YYYY-MM-DD'); end;
  function q(p in number) return varchar2 is begin return rtrim(rtrim(to_char(p, 'FM999G999G999G990D9999'), '0'), '.,'); end;
  function m(p in number, c in varchar2) return varchar2 is begin return AFD_PUR_UI.money(p, c); end;
  function st(p in varchar2) return varchar2 is begin return initcap(replace(p, '_', ' ')); end;

  function lang(p in varchar2) return varchar2 is
  begin
    return lower(coalesce(p, apex_util.get_session_lang, 'en'));
  end;

  -- The document's company, or an error when it is missing or outside the user's companies.
  procedure authorize(p_company_id in number) is
    n pls_integer;
  begin
    select count(*) into n from AFD_PUR_MY_COMPANIES_V where company_id = p_company_id;
    if p_company_id is null or n = 0 then
      raise_application_error(-20100, 'The document was not found or is not in your companies.');
    end if;
  end;

  procedure supplier(x in out nocopy AFD_PRINT.t_doc, p_supplier_id in number) is
  begin
    for s in (select supplier_code, legal_name, tax_registration_no, address_line1, address_line2, city_name, state_name, postal_code, country_code
                from AFD_PUR_SUPPLIERS where supplier_id = p_supplier_id) loop
      AFD_PRINT.field(x, 'supplier_name', 'Supplier', s.legal_name || ' (' || s.supplier_code || ')');
      AFD_PRINT.field(x, 'supplier_address', 'Supplier address',
                      AFD_PRINT.join_parts(s.address_line1, s.address_line2, s.city_name, s.state_name, s.postal_code, s.country_code));
      AFD_PRINT.field(x, 'supplier_tax_no', 'Supplier tax registration', s.tax_registration_no);
    end loop;
  end;

  function document(p_doc_type in varchar2, p_doc_id in number, p_language in varchar2 default null) return AFD_PRINT.t_doc is
    x AFD_PRINT.t_doc;
    r AFD_PRINT.t_row;
    procedure head(p_company in number, p_title in varchar2, p_no in varchar2) is
    begin
      authorize(p_company);
      x.company_id := p_company; x.doc_type := p_doc_type; x.title := p_title; x.doc_no := p_no; x.language := lang(p_language);
    end;
  begin
    case
    when p_doc_type = 'PURCHASE_ORDER' then
      for h in (select o.*, (select term_name from AFD_PAYMENT_TERMS t where t.term_id = o.payment_term_id) term_name
                  from AFD_PUR_PO_V o where po_id = p_doc_id) loop
        head(h.company_id, 'Purchase order', h.po_no);
        AFD_PRINT.field(x, 'po_date', 'Order date', d(h.po_date));
        AFD_PRINT.field(x, 'revision', 'Revision', h.revision_no);
        AFD_PRINT.field(x, 'status', 'Status', st(h.doc_status));
        AFD_PRINT.field(x, 'currency', 'Currency', h.currency_code);
        supplier(x, h.supplier_id);
        AFD_PRINT.field(x, 'supplier_reference', 'Supplier reference', h.supplier_reference);
        AFD_PRINT.field(x, 'incoterm', 'Delivery terms', trim(h.incoterm_code || ' ' || h.incoterm_place));
        AFD_PRINT.field(x, 'payment_terms', 'Payment terms', h.term_name);
        AFD_PRINT.field(x, 'buyer', 'Buyer', h.buyer);
        AFD_PRINT.field(x, 'contract_no', 'Contract', h.contract_no);
        AFD_PRINT.col(x, 'line', 'Line', 'num'); AFD_PRINT.col(x, 'item', 'Item'); AFD_PRINT.col(x, 'description', 'Description');
        AFD_PRINT.col(x, 'qty', 'Quantity', 'num'); AFD_PRINT.col(x, 'unit', 'Unit'); AFD_PRINT.col(x, 'price', 'Unit price', 'num');
        AFD_PRINT.col(x, 'disc', 'Discount %', 'num'); AFD_PRINT.col(x, 'tax', 'Tax'); AFD_PRINT.col(x, 'net', 'Net amount', 'num');
        AFD_PRINT.col(x, 'need_by', 'Needed by');
        for l in (select * from AFD_PUR_PO_LINES_V where po_id = h.po_id and line_status <> 'CANCELLED' order by line_no) loop
          r.delete;
          r('line') := l.line_no; r('item') := l.item_code; r('description') := l.description; r('qty') := q(l.quantity);
          r('unit') := l.unit_code; r('price') := to_char(l.unit_price, 'FM999G999G999G990D0099'); r('disc') := q(nvl(l.discount_pct, 0));
          r('tax') := l.tax_code; r('net') := to_char(l.line_net, 'FM999G999G999G990D00'); r('need_by') := d(l.need_by_date);
          AFD_PRINT.add_row(x, r);
        end loop;
        AFD_PRINT.total(x, 'subtotal', 'Subtotal', m(h.subtotal, h.currency_code));
        AFD_PRINT.total(x, 'tax_amount', 'Tax', m(h.tax_amount, h.currency_code));
        AFD_PRINT.total(x, 'total', 'Total', m(h.total_amount, h.currency_code));
      end loop;

    when p_doc_type = 'PURCHASE_REQUISITION' then
      for h in (select * from AFD_PUR_REQ_V where req_id = p_doc_id) loop
        head(h.company_id, 'Purchase requisition', h.req_no);
        AFD_PRINT.field(x, 'req_date', 'Date', d(h.req_date));
        AFD_PRINT.field(x, 'need_by', 'Needed by', d(h.need_by_date));
        AFD_PRINT.field(x, 'requester', 'Requester', h.requester);
        AFD_PRINT.field(x, 'department', 'Department', h.department_name);
        AFD_PRINT.field(x, 'cost_center', 'Cost centre', h.cost_center_name);
        AFD_PRINT.field(x, 'project', 'Project', h.project_name);
        AFD_PRINT.field(x, 'priority', 'Priority', st(h.priority));
        AFD_PRINT.field(x, 'status', 'Status', st(h.doc_status));
        AFD_PRINT.field(x, 'purpose', 'Purpose', h.purpose);
        AFD_PRINT.col(x, 'line', 'Line', 'num'); AFD_PRINT.col(x, 'item', 'Item'); AFD_PRINT.col(x, 'description', 'Description');
        AFD_PRINT.col(x, 'qty', 'Quantity', 'num'); AFD_PRINT.col(x, 'unit', 'Unit'); AFD_PRINT.col(x, 'price', 'Estimated price', 'num');
        AFD_PRINT.col(x, 'amount', 'Amount', 'num'); AFD_PRINT.col(x, 'need_by', 'Needed by');
        for l in (select l.*, i.item_code, u.unit_code from AFD_PUR_REQ_LINES l left join AFD_ITEMS i on i.item_id = l.item_id
                    left join AFD_CFG_UNITS u on u.unit_id = l.unit_id where l.req_id = h.req_id and l.line_status <> 'CANCELLED' order by l.line_no) loop
          r.delete;
          r('line') := l.line_no; r('item') := l.item_code; r('description') := l.description; r('qty') := q(l.quantity); r('unit') := l.unit_code;
          r('price') := to_char(l.est_unit_price, 'FM999G999G999G990D0099'); r('amount') := to_char(l.line_amount, 'FM999G999G999G990D00');
          r('need_by') := d(l.need_by_date);
          AFD_PRINT.add_row(x, r);
        end loop;
        AFD_PRINT.total(x, 'total', 'Estimated total', m(h.total_amount, h.currency_code));
      end loop;

    when p_doc_type = 'PURCHASE_RFQ' then
      for h in (select * from AFD_PUR_RFQS where rfq_id = p_doc_id) loop
        head(h.company_id, case h.rfq_type when 'RFP' then 'Request for proposal' else 'Request for quotation' end, h.rfq_no);
        AFD_PRINT.field(x, 'rfq_title', 'Title', h.title);
        AFD_PRINT.field(x, 'issue_date', 'Issued', d(h.issue_date));
        AFD_PRINT.field(x, 'response_due', 'Responses due', d(h.response_due_date));
        AFD_PRINT.field(x, 'currency', 'Quotation currency', h.currency_code);
        AFD_PRINT.field(x, 'incoterm', 'Delivery terms', h.incoterm_code);
        AFD_PRINT.field(x, 'evaluation', 'Evaluation', st(h.evaluation_method));
        AFD_PRINT.field(x, 'buyer', 'Buyer', h.buyer);
        AFD_PRINT.field(x, 'status', 'Status', st(h.doc_status));
        for s in (select listagg(p.legal_name, '; ') within group (order by p.legal_name) names
                    from AFD_PUR_RFQ_SUPPLIERS rs join AFD_PUR_SUPPLIERS p on p.supplier_id = rs.supplier_id where rs.rfq_id = h.rfq_id) loop
          AFD_PRINT.field(x, 'invited_suppliers', 'Invited suppliers', s.names);
        end loop;
        AFD_PRINT.col(x, 'line', 'Line', 'num'); AFD_PRINT.col(x, 'item', 'Item'); AFD_PRINT.col(x, 'description', 'Description');
        AFD_PRINT.col(x, 'qty', 'Quantity', 'num'); AFD_PRINT.col(x, 'unit', 'Unit'); AFD_PRINT.col(x, 'need_by', 'Needed by');
        for l in (select l.*, i.item_code, u.unit_code from AFD_PUR_RFQ_LINES l left join AFD_ITEMS i on i.item_id = l.item_id
                    left join AFD_CFG_UNITS u on u.unit_id = l.unit_id where l.rfq_id = h.rfq_id order by l.line_no) loop
          r.delete;
          r('line') := l.line_no; r('item') := l.item_code; r('description') := l.description; r('qty') := q(l.quantity);
          r('unit') := l.unit_code; r('need_by') := d(l.need_by_date);
          AFD_PRINT.add_row(x, r);
        end loop;
      end loop;

    when p_doc_type = 'PURCHASE_CONTRACT' then
      for h in (select c.*, (select term_name from AFD_PAYMENT_TERMS t where t.term_id = c.payment_term_id) term_name
                  from AFD_PUR_CONTRACTS c where contract_id = p_doc_id) loop
        head(h.company_id, 'Purchase contract', h.contract_no);
        AFD_PRINT.field(x, 'contract_title', 'Title', h.title);
        AFD_PRINT.field(x, 'contract_type', 'Type', st(h.contract_type));
        supplier(x, h.supplier_id);
        AFD_PRINT.field(x, 'start_date', 'Start', d(h.start_date));
        AFD_PRINT.field(x, 'end_date', 'End', d(h.end_date));
        AFD_PRINT.field(x, 'payment_terms', 'Payment terms', h.term_name);
        AFD_PRINT.field(x, 'incoterm', 'Delivery terms', h.incoterm_code);
        AFD_PRINT.field(x, 'notice_days', 'Notice period (days)', h.notice_days);
        AFD_PRINT.field(x, 'status', 'Status', st(h.doc_status));
        AFD_PRINT.col(x, 'line', 'Line', 'num'); AFD_PRINT.col(x, 'item', 'Item'); AFD_PRINT.col(x, 'description', 'Description');
        AFD_PRINT.col(x, 'unit', 'Unit'); AFD_PRINT.col(x, 'price', 'Agreed price', 'num'); AFD_PRINT.col(x, 'max_qty', 'Maximum quantity', 'num');
        AFD_PRINT.col(x, 'released', 'Released', 'num');
        for l in (select l.*, i.item_code, u.unit_code from AFD_PUR_CONTRACT_LINES l left join AFD_ITEMS i on i.item_id = l.item_id
                    left join AFD_CFG_UNITS u on u.unit_id = l.unit_id where l.contract_id = h.contract_id order by l.line_no) loop
          r.delete;
          r('line') := l.line_no; r('item') := l.item_code; r('description') := l.description; r('unit') := l.unit_code;
          r('price') := to_char(l.agreed_price, 'FM999G999G999G990D0099'); r('max_qty') := q(l.max_qty); r('released') := q(l.released_qty);
          AFD_PRINT.add_row(x, r);
        end loop;
        AFD_PRINT.total(x, 'released_amount', 'Released', m(h.released_amount, h.currency_code));
        AFD_PRINT.total(x, 'ceiling', 'Ceiling', m(h.ceiling_amount, h.currency_code));
      end loop;

    when p_doc_type in ('GOODS_RECEIPT', 'SERVICE_ENTRY') then
      for h in (select * from AFD_PUR_RECEIPTS_V where receipt_id = p_doc_id) loop
        head(h.company_id, case h.receipt_type when 'SERVICE' then 'Service entry' else 'Goods receipt' end, h.receipt_no);
        x.doc_type := case h.receipt_type when 'SERVICE' then 'SERVICE_ENTRY' else 'GOODS_RECEIPT' end;
        AFD_PRINT.field(x, 'receipt_date', 'Date', d(h.receipt_date));
        AFD_PRINT.field(x, 'po_no', 'Purchase order', h.po_no);
        supplier(x, h.supplier_id);
        AFD_PRINT.field(x, 'warehouse', 'Warehouse', h.warehouse_name);
        AFD_PRINT.field(x, 'delivery_note', 'Delivery note', h.delivery_note_no);
        AFD_PRINT.field(x, 'status', 'Status', st(h.doc_status));
        AFD_PRINT.field(x, 'inspection', 'Inspection', st(h.inspection_status));
        AFD_PRINT.field(x, 'remarks', 'Remarks', h.remarks);
        AFD_PRINT.col(x, 'line', 'Order line', 'num'); AFD_PRINT.col(x, 'item', 'Item'); AFD_PRINT.col(x, 'description', 'Description');
        AFD_PRINT.col(x, 'received', 'Received', 'num'); AFD_PRINT.col(x, 'accepted', 'Accepted', 'num'); AFD_PRINT.col(x, 'rejected', 'Rejected', 'num');
        AFD_PRINT.col(x, 'unit', 'Unit'); AFD_PRINT.col(x, 'lot', 'Lot'); AFD_PRINT.col(x, 'location', 'Location');
        for l in (select rl.*, pl.line_no, pl.item_code, pl.description, pl.unit_code, sl.location_code
                    from AFD_PUR_RECEIPT_LINES rl join AFD_PUR_PO_LINES_V pl on pl.po_line_id = rl.po_line_id
                    left join AFD_STORAGE_LOCATIONS sl on sl.location_id = rl.location_id
                   where rl.receipt_id = h.receipt_id order by pl.line_no) loop
          r.delete;
          r('line') := l.line_no; r('item') := l.item_code; r('description') := l.description; r('received') := q(l.received_qty);
          r('accepted') := q(l.accepted_qty); r('rejected') := q(l.rejected_qty); r('unit') := l.unit_code; r('lot') := l.lot_no;
          r('location') := l.location_code;
          AFD_PRINT.add_row(x, r);
        end loop;
        AFD_PRINT.total(x, 'total_qty', 'Total quantity received', q(h.total_qty));
      end loop;

    when p_doc_type = 'PURCHASE_RETURN' then
      for h in (select t.*, o.po_no, o.currency_code, g.receipt_no from AFD_PUR_RETURNS t left join AFD_PUR_ORDERS o on o.po_id = t.po_id
                  left join AFD_PUR_RECEIPTS g on g.receipt_id = t.receipt_id where t.return_id = p_doc_id) loop
        head(h.company_id, 'Purchase return', h.return_no);
        AFD_PRINT.field(x, 'return_date', 'Date', d(h.return_date));
        supplier(x, h.supplier_id);
        AFD_PRINT.field(x, 'po_no', 'Purchase order', h.po_no);
        AFD_PRINT.field(x, 'receipt_no', 'Receipt', h.receipt_no);
        AFD_PRINT.field(x, 'reason', 'Reason', h.reason);
        AFD_PRINT.field(x, 'status', 'Status', st(h.doc_status));
        AFD_PRINT.col(x, 'item', 'Item'); AFD_PRINT.col(x, 'description', 'Description'); AFD_PRINT.col(x, 'qty', 'Quantity', 'num');
        AFD_PRINT.col(x, 'unit', 'Unit'); AFD_PRINT.col(x, 'price', 'Unit price', 'num'); AFD_PRINT.col(x, 'amount', 'Amount', 'num');
        for l in (select tl.*, pl.item_code, pl.description, pl.unit_code from AFD_PUR_RETURN_LINES tl
                    join AFD_PUR_RECEIPT_LINES rl on rl.receipt_line_id = tl.receipt_line_id
                    join AFD_PUR_PO_LINES_V pl on pl.po_line_id = rl.po_line_id where tl.return_id = h.return_id order by pl.line_no) loop
          r.delete;
          r('item') := l.item_code; r('description') := l.description; r('qty') := q(l.quantity); r('unit') := l.unit_code;
          r('price') := to_char(l.unit_price, 'FM999G999G999G990D0099'); r('amount') := to_char(l.line_amount, 'FM999G999G999G990D00');
          AFD_PRINT.add_row(x, r);
        end loop;
        AFD_PRINT.total(x, 'total', 'Total', m(h.total_amount, h.currency_code));
      end loop;

    when p_doc_type in ('PURCHASE_DEBIT_NOTE', 'PURCHASE_CREDIT_NOTE') then
      for h in (select n.*, i.invoice_no, t.return_no from AFD_PUR_NOTES n left join AFD_PUR_INVOICES i on i.invoice_id = n.invoice_id
                  left join AFD_PUR_RETURNS t on t.return_id = n.return_id where n.note_id = p_doc_id) loop
        head(h.company_id, case h.note_type when 'DEBIT' then 'Debit note' else 'Credit note' end, h.note_no);
        x.doc_type := case h.note_type when 'DEBIT' then 'PURCHASE_DEBIT_NOTE' else 'PURCHASE_CREDIT_NOTE' end;
        AFD_PRINT.field(x, 'note_date', 'Date', d(h.note_date));
        supplier(x, h.supplier_id);
        AFD_PRINT.field(x, 'invoice_no', 'Invoice', h.invoice_no);
        AFD_PRINT.field(x, 'return_no', 'Return', h.return_no);
        AFD_PRINT.field(x, 'reason', 'Reason', h.reason);
        AFD_PRINT.field(x, 'currency', 'Currency', h.currency_code);
        AFD_PRINT.field(x, 'status', 'Status', st(h.doc_status));
        AFD_PRINT.total(x, 'net_amount', 'Net amount', m(h.net_amount, h.currency_code));
        AFD_PRINT.total(x, 'tax_amount', 'Tax', m(h.tax_amount, h.currency_code));
        AFD_PRINT.total(x, 'total', 'Total', m(h.total_amount, h.currency_code));
      end loop;

    when p_doc_type = 'SUPPLIER_INVOICE' then
      for h in (select i.*, o.po_no from AFD_PUR_INVOICES i left join AFD_PUR_ORDERS o on o.po_id = i.po_id where i.invoice_id = p_doc_id) loop
        head(h.company_id, 'Supplier invoice record', h.invoice_no);
        AFD_PRINT.field(x, 'supplier_invoice_no', 'Supplier invoice number', h.supplier_invoice_no);
        AFD_PRINT.field(x, 'invoice_date', 'Invoice date', d(h.invoice_date));
        AFD_PRINT.field(x, 'due_date', 'Due date', d(h.due_date));
        supplier(x, h.supplier_id);
        AFD_PRINT.field(x, 'po_no', 'Purchase order', h.po_no);
        AFD_PRINT.field(x, 'matching', 'Matching', st(h.match_type) || ' / ' || st(h.match_status));
        AFD_PRINT.field(x, 'status', 'Status', st(h.doc_status));
        AFD_PRINT.col(x, 'line', 'Line', 'num'); AFD_PRINT.col(x, 'description', 'Description'); AFD_PRINT.col(x, 'qty', 'Quantity', 'num');
        AFD_PRINT.col(x, 'price', 'Unit price', 'num'); AFD_PRINT.col(x, 'net', 'Net amount', 'num'); AFD_PRINT.col(x, 'match', 'Match');
        for l in (select * from AFD_PUR_INVOICE_LINES where invoice_id = h.invoice_id order by line_no) loop
          r.delete;
          r('line') := l.line_no; r('description') := l.description; r('qty') := q(l.quantity);
          r('price') := to_char(l.unit_price, 'FM999G999G999G990D0099'); r('net') := to_char(l.line_net, 'FM999G999G999G990D00');
          r('match') := st(l.match_status);
          AFD_PRINT.add_row(x, r);
        end loop;
        AFD_PRINT.total(x, 'subtotal', 'Subtotal', m(h.subtotal, h.currency_code));
        AFD_PRINT.total(x, 'tax_amount', 'Tax', m(h.tax_amount, h.currency_code));
        AFD_PRINT.total(x, 'freight', 'Freight', m(h.freight_amount, h.currency_code));
        AFD_PRINT.total(x, 'advance_applied', 'Advance applied', m(h.advance_applied, h.currency_code));
        AFD_PRINT.total(x, 'total', 'Total', m(h.total_amount, h.currency_code));
        x.note := 'Internal record of a supplier invoice in the development edition. Not a tax invoice.';
      end loop;

    when p_doc_type = 'SUPPLIER_ADVANCE' then
      for h in (select a.*, o.po_no from AFD_PUR_ADVANCES a left join AFD_PUR_ORDERS o on o.po_id = a.po_id where a.advance_id = p_doc_id) loop
        head(h.company_id, 'Supplier advance', h.advance_no);
        supplier(x, h.supplier_id);
        AFD_PRINT.field(x, 'po_no', 'Purchase order', h.po_no);
        AFD_PRINT.field(x, 'reason', 'Reason', h.reason);
        AFD_PRINT.field(x, 'status', 'Status', st(h.doc_status));
        AFD_PRINT.field(x, 'payment_ref', 'Finance confirmation reference', h.payment_ref);
        AFD_PRINT.total(x, 'paid', 'Confirmed paid by Finance', m(h.paid_amount, h.currency_code));
        AFD_PRINT.total(x, 'applied', 'Applied to invoices', m(h.applied_amount, h.currency_code));
        AFD_PRINT.total(x, 'total', 'Advance amount', m(h.amount, h.currency_code));
        x.note := 'Advance request record. Payments are made by Finance, not by this edition.';
      end loop;

    when p_doc_type = 'PAYMENT_REQUEST' then
      for h in (select p.*, i.invoice_no, a.advance_no from AFD_PUR_PAYMENT_REQUESTS p left join AFD_PUR_INVOICES i on i.invoice_id = p.invoice_id
                  left join AFD_PUR_ADVANCES a on a.advance_id = p.advance_id where p.pay_request_id = p_doc_id) loop
        head(h.company_id, 'Payment request', h.request_no);
        AFD_PRINT.field(x, 'requested_date', 'Requested', d(h.requested_date));
        supplier(x, h.supplier_id);
        AFD_PRINT.field(x, 'invoice_no', 'Invoice', h.invoice_no);
        AFD_PRINT.field(x, 'advance_no', 'Advance', h.advance_no);
        AFD_PRINT.field(x, 'status', 'Status', st(h.doc_status));
        AFD_PRINT.field(x, 'remarks', 'Remarks', h.remarks);
        AFD_PRINT.total(x, 'total', 'Amount requested', m(h.amount, h.currency_code));
        x.note := 'Request to Finance. No payment is made by this edition.';
      end loop;

    else
      raise_application_error(-20000, 'This document type cannot be printed: ' || p_doc_type);
    end case;
    if x.company_id is null then
      raise_application_error(-20100, 'The document was not found or is not in your companies.');
    end if;
    return x;
  end;

  function html(p_doc_type in varchar2, p_doc_id in number, p_language in varchar2 default null) return clob is
  begin
    return AFD_PRINT.render(document(p_doc_type, p_doc_id, p_language));
  end;

  function placeholders_html(p_doc_type in varchar2, p_doc_id in number) return clob is
  begin
    return AFD_PRINT.placeholders_html(document(p_doc_type, p_doc_id));
  end;

  function template_label(p_doc_type in varchar2, p_doc_id in number, p_language in varchar2 default null) return varchar2 is
    x AFD_PRINT.t_doc := document(p_doc_type, p_doc_id, p_language);
    l_id number := AFD_PRINT.template_id(x.company_id, x.doc_type, x.language);
    l varchar2(400);
  begin
    if l_id is null then return 'Built-in layout (no active template for this document type)'; end if;
    select template_name || ' (' || template_code || ', version ' || version_no || ', ' || language_code || ')' into l
      from AFD_CFG_DOCUMENT_TEMPLATES where doc_template_id = l_id;
    return l;
  end;

  function page_html(p_doc_type in varchar2, p_doc_id in number, p_language in varchar2 default null) return clob is
    x AFD_PRINT.t_doc;
  begin
    x := document(p_doc_type, p_doc_id, p_language);
    return '<p class="af-print-template af-no-print">Layout: ' || apex_escape.html(template_label(p_doc_type, p_doc_id, p_language))
        || '. Templates are maintained in Configuration, Document templates, for the document type '
        || apex_escape.html(x.doc_type) || '.</p>' || AFD_PRINT.render(x);
  exception
    when others then
      if sqlcode in (-20100, -20000) then
        return '<div class="af-callout af-callout--warning"><div>'
            || apex_escape.html(regexp_replace(sqlerrm, '^ORA-[0-9]+: ', '')) || '</div></div>';
      end if;
      raise;
  end;
end AFD_PUR_PRINT;
/
