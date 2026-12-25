-- Sales print documents through the shared AFD_PRINT renderer (templates from Configuration > Document templates;
-- template text is escaped, so a template cannot inject markup). Data is read through the Sales views, so a user
-- can print only documents of their companies and, for restricted representatives, their customers.
-- Tax invoices carry the GST particulars of the invoice; the IRN and QR content are shown only when an IRN was
-- recorded after an authorized external submission, and the page states clearly when no IRN exists.
create or replace package AFD_SAL_PRINT authid definer as
  c_types constant varchar2(300) := 'SALES_QUOTATION,SALES_ORDER,PICK_LIST,DELIVERY_NOTE,PACKING_LIST,SALES_INVOICE,CREDIT_NOTE,SALES_DEBIT_NOTE,SALES_RETURN';
  function document(p_doc_type in varchar2, p_doc_id in number, p_language in varchar2 default null) return AFD_PRINT.t_doc;
  function html(p_doc_type in varchar2, p_doc_id in number, p_language in varchar2 default null) return clob;
  function page_html(p_doc_type in varchar2, p_doc_id in number, p_language in varchar2 default null) return clob;
end AFD_SAL_PRINT;
/
create or replace package body AFD_SAL_PRINT as
  function d(p in date) return varchar2 is begin return to_char(p, 'YYYY-MM-DD'); end;
  function q(p in number) return varchar2 is begin return AFD_SAL_UI.qty(p); end;
  function m(p in number, c in varchar2) return varchar2 is begin return AFD_SAL_UI.money(p, c); end;
  function n2(p in number) return varchar2 is begin return to_char(p, 'FM999G999G999G990D00'); end;
  function st(p in varchar2) return varchar2 is begin return initcap(replace(p, '_', ' ')); end;
  function lang(p in varchar2) return varchar2 is begin return lower(coalesce(p, apex_util.get_session_lang, 'en')); end;

  function addr(p_address_id in number) return varchar2 is
    l varchar2(1000);
  begin
    for a in (select * from AFD_SAL_CUST_ADDRESSES where address_id = p_address_id) loop
      l := AFD_PRINT.join_parts(a.address_line1, a.address_line2, a.city_name, a.state_name || nvl2(a.state_code, ' (' || a.state_code || ')', ''),
                                a.postal_code, a.country_code);
    end loop;
    return l;
  end;

  function supply_label(p in varchar2) return varchar2 is
  begin
    return case p when 'INTRA' then 'Intra-state (CGST + SGST)' when 'INTER' then 'Inter-state (IGST)'
                  when 'EXPORT_LUT' then 'Export under LUT (zero-rated, without payment of IGST)'
                  when 'EXPORT_PAY' then 'Export with payment of IGST' when 'SEZ_LUT' then 'Supply to SEZ under LUT'
                  when 'SEZ_PAY' then 'Supply to SEZ with payment of IGST' when 'VAT' then 'VAT' else 'No tax' end;
  end;

  procedure tax_totals(x in out nocopy AFD_PRINT.t_doc, p_cur in varchar2, p_taxable number, p_cgst number, p_sgst number, p_igst number,
                       p_cess number, p_vat number, p_round number, p_total number) is
  begin
    AFD_PRINT.total(x, 'taxable', 'Taxable value', m(p_taxable, p_cur));
    if p_cgst <> 0 then AFD_PRINT.total(x, 'cgst', 'CGST', m(p_cgst, p_cur)); end if;
    if p_sgst <> 0 then AFD_PRINT.total(x, 'sgst', 'SGST / UTGST', m(p_sgst, p_cur)); end if;
    if p_igst <> 0 then AFD_PRINT.total(x, 'igst', 'IGST', m(p_igst, p_cur)); end if;
    if p_cess <> 0 then AFD_PRINT.total(x, 'cess', 'Cess', m(p_cess, p_cur)); end if;
    if p_vat <> 0 then AFD_PRINT.total(x, 'vat', 'VAT', m(p_vat, p_cur)); end if;
    if nvl(p_round, 0) <> 0 then AFD_PRINT.total(x, 'round_off', 'Round-off', m(p_round, p_cur)); end if;
    AFD_PRINT.total(x, 'total', 'Total', m(p_total, p_cur));
  end;

  function document(p_doc_type in varchar2, p_doc_id in number, p_language in varchar2 default null) return AFD_PRINT.t_doc is
    x AFD_PRINT.t_doc; r AFD_PRINT.t_row; l_found boolean := false; s AFD_SAL_SETTINGS%rowtype;
    procedure head(p_company in number, p_type in varchar2, p_title in varchar2, p_no in varchar2) is
    begin
      x.company_id := p_company; x.doc_type := p_type; x.title := p_title; x.doc_no := p_no; x.language := lang(p_language);
      l_found := true;
      s := AFD_SAL.settings(p_company);
      AFD_PRINT.field(x, 'company_gstin', 'Our GSTIN', s.company_gstin);
    end;
  begin
    if p_doc_type = 'SALES_QUOTATION' then
      for h in (select v.*, k.bill_to_id, k.ship_to_id, k.delivery_terms, k.commercial_terms, k.customer_reference, k.cgst_amount, k.sgst_amount,
                       k.igst_amount, k.cess_amount, k.vat_amount, k.price_includes_tax
                  from AFD_SAL_QUOTES_V v join AFD_SAL_QUOTES k on k.quote_id = v.quote_id where v.quote_id = p_doc_id) loop
        head(h.company_id, p_doc_type, 'Quotation', h.quote_ref);
        AFD_PRINT.field(x, 'doc_date', 'Date', d(h.quote_date));
        AFD_PRINT.field(x, 'valid_to', 'Valid until', d(h.valid_to));
        AFD_PRINT.field(x, 'customer_name', 'Customer', h.customer_label);
        AFD_PRINT.field(x, 'bill_to', 'Bill to', addr(h.bill_to_id));
        AFD_PRINT.field(x, 'reference', 'Your reference', h.customer_reference);
        AFD_PRINT.field(x, 'supply', 'Tax treatment', supply_label(h.supply_type));
        AFD_PRINT.field(x, 'prices', 'Prices', case h.price_includes_tax when 'Y' then 'Inclusive of tax' else 'Exclusive of tax' end);
        AFD_PRINT.field(x, 'delivery_terms', 'Delivery terms', h.delivery_terms);
        AFD_PRINT.field(x, 'terms', 'Terms', h.commercial_terms);
        AFD_PRINT.field(x, 'status', 'Status', st(h.doc_status));
        AFD_PRINT.col(x, 'line', 'Line', 'num'); AFD_PRINT.col(x, 'item', 'Item'); AFD_PRINT.col(x, 'hsn', 'HSN/SAC');
        AFD_PRINT.col(x, 'qty', 'Quantity', 'num'); AFD_PRINT.col(x, 'unit', 'Unit'); AFD_PRINT.col(x, 'price', 'Unit price', 'num');
        AFD_PRINT.col(x, 'disc', 'Discount %', 'num'); AFD_PRINT.col(x, 'taxable', 'Taxable', 'num'); AFD_PRINT.col(x, 'rate', 'Tax %', 'num');
        AFD_PRINT.col(x, 'total', 'Amount', 'num');
        for l in (select ql.*, i.item_code, u.unit_code from AFD_SAL_QUOTE_LINES ql join AFD_ITEMS i on i.item_id = ql.item_id
                    join AFD_CFG_UNITS u on u.unit_id = ql.unit_id where ql.quote_id = h.quote_id order by ql.line_no) loop
          r.delete;
          r('line') := l.line_no; r('item') := l.item_code || ' ' || l.description; r('hsn') := l.hsn_sac_code; r('qty') := q(l.quantity);
          r('unit') := l.unit_code; r('price') := n2(l.unit_price);
          r('disc') := to_char(AFD_SAL_PRICE.effective_discount(l.discount_pct, l.rule_discount_pct), 'FM990D99');
          r('taxable') := n2(l.taxable_amount); r('rate') := to_char(l.tax_rate, 'FM990D99'); r('total') := n2(l.line_total);
          AFD_PRINT.add_row(x, r);
        end loop;
        tax_totals(x, h.currency_code, h.taxable_amount, h.cgst_amount, h.sgst_amount, h.igst_amount, h.cess_amount, h.vat_amount, 0, h.total_amount);
      end loop;
    elsif p_doc_type = 'SALES_ORDER' then
      for h in (select v.*, k.bill_to_id, k.ship_to_id, k.delivery_terms, k.cgst_amount, k.sgst_amount, k.igst_amount, k.cess_amount, k.vat_amount,
                       k.customer_po_date
                  from AFD_SAL_ORDERS_V v join AFD_SAL_ORDERS k on k.order_id = v.order_id where v.order_id = p_doc_id) loop
        head(h.company_id, p_doc_type, case when h.doc_status in ('CONFIRMED','PARTIALLY_DISPATCHED','DISPATCHED','CLOSED')
                                            then 'Order confirmation' else 'Sales order (not confirmed)' end, h.order_no);
        AFD_PRINT.field(x, 'doc_date', 'Date', d(h.order_date));
        AFD_PRINT.field(x, 'customer_name', 'Customer', h.customer_label);
        AFD_PRINT.field(x, 'customer_po', 'Your order', h.customer_po_no || nvl2(h.customer_po_date, ' of ' || d(h.customer_po_date), ''));
        AFD_PRINT.field(x, 'bill_to', 'Bill to', addr(h.bill_to_id));
        AFD_PRINT.field(x, 'ship_to', 'Ship to', addr(h.ship_to_id));
        AFD_PRINT.field(x, 'requested', 'Requested delivery', d(h.requested_date));
        AFD_PRINT.field(x, 'supply', 'Tax treatment', supply_label(h.supply_type));
        AFD_PRINT.field(x, 'delivery_terms', 'Delivery terms', h.delivery_terms);
        AFD_PRINT.field(x, 'status', 'Status', st(h.doc_status));
        AFD_PRINT.col(x, 'line', 'Line', 'num'); AFD_PRINT.col(x, 'item', 'Item'); AFD_PRINT.col(x, 'hsn', 'HSN/SAC');
        AFD_PRINT.col(x, 'qty', 'Quantity', 'num'); AFD_PRINT.col(x, 'unit', 'Unit'); AFD_PRINT.col(x, 'price', 'Unit price', 'num');
        AFD_PRINT.col(x, 'taxable', 'Taxable', 'num'); AFD_PRINT.col(x, 'rate', 'Tax %', 'num'); AFD_PRINT.col(x, 'total', 'Amount', 'num');
        for l in (select * from AFD_SAL_ORDER_LINES_V where order_id = h.order_id and line_status <> 'CANCELLED' order by line_no) loop
          r.delete;
          r('line') := l.line_no; r('item') := l.item_code || ' ' || nvl(l.description, l.item_name); r('hsn') := l.hsn_sac_code;
          r('qty') := q(l.quantity - l.cancelled_qty); r('unit') := l.unit_code; r('price') := n2(l.unit_price); r('taxable') := n2(l.taxable_amount);
          r('rate') := to_char(l.tax_rate, 'FM990D99'); r('total') := n2(l.line_total);
          AFD_PRINT.add_row(x, r);
        end loop;
        tax_totals(x, h.currency_code, h.taxable_amount, h.cgst_amount, h.sgst_amount, h.igst_amount, h.cess_amount, h.vat_amount, 0, h.total_amount);
      end loop;
    elsif p_doc_type = 'PICK_LIST' then
      for h in (select * from AFD_SAL_PICK_LISTS_V where pick_list_id = p_doc_id) loop
        head(h.company_id, p_doc_type, 'Pick list', h.pick_no);
        AFD_PRINT.field(x, 'doc_date', 'Date', d(h.pick_date));
        AFD_PRINT.field(x, 'order', 'Order', h.order_no);
        AFD_PRINT.field(x, 'customer_name', 'Customer', h.customer_label);
        AFD_PRINT.field(x, 'warehouse', 'Warehouse', h.warehouse_code);
        AFD_PRINT.field(x, 'assigned_to', 'Picker', h.assigned_to);
        AFD_PRINT.col(x, 'item', 'Item'); AFD_PRINT.col(x, 'qty', 'To pick', 'num'); AFD_PRINT.col(x, 'unit', 'Unit');
        AFD_PRINT.col(x, 'picked', 'Picked', 'num'); AFD_PRINT.col(x, 'location', 'Suggested locations');
        for l in (select p.*, ol.item_id, ol.item_label, ol.unit_code, ol.warehouse_id from AFD_SAL_PICK_LINES p
                    join AFD_SAL_ORDER_LINES_V ol on ol.order_line_id = p.order_line_id
                   where p.pick_list_id = h.pick_list_id order by ol.line_no) loop
          r.delete;
          r('item') := l.item_label; r('qty') := q(l.qty_to_pick); r('unit') := l.unit_code; r('picked') := q(l.picked_qty);
          select substr(listagg(distinct b.location_code || nvl2(b.batch_no, ' [' || b.batch_no || ']', ''), ', ')
                          within group (order by b.location_code), 1, 400)
            into r('location')
            from AFD_INV_BALANCES_V b
           where b.item_id = l.item_id and b.warehouse_id = l.warehouse_id and b.stock_status = 'AVAILABLE' and b.qty_on_hand > 0;
          AFD_PRINT.add_row(x, r);
        end loop;
      end loop;
    elsif p_doc_type in ('DELIVERY_NOTE','PACKING_LIST') then
      for h in (select v.*, k.ship_to_id, k.vehicle_no vno, k.lr_no lrn, k.lr_date, k.transporter_id from AFD_SAL_DELIVERIES_V v
                  join AFD_SAL_DELIVERIES k on k.delivery_id = v.delivery_id where v.delivery_id = p_doc_id) loop
        head(h.company_id, p_doc_type, case p_doc_type when 'PACKING_LIST' then 'Packing list' else 'Delivery challan' end, h.delivery_no);
        AFD_PRINT.field(x, 'doc_date', 'Date', d(h.delivery_date));
        AFD_PRINT.field(x, 'order', 'Order', h.order_no);
        AFD_PRINT.field(x, 'customer_name', 'Customer', h.customer_label);
        AFD_PRINT.field(x, 'ship_to', 'Ship to', addr(h.ship_to_id));
        AFD_PRINT.field(x, 'warehouse', 'From warehouse', h.warehouse_code);
        AFD_PRINT.field(x, 'transport', 'Transport', trim(st(h.transport_mode) || ' ' || h.transporter_name || nvl2(h.transporter_id, ' (' || h.transporter_id || ')', '')));
        AFD_PRINT.field(x, 'vehicle', 'Vehicle', h.vno);
        AFD_PRINT.field(x, 'lr', 'LR / AWB', h.lrn || nvl2(h.lr_date, ' of ' || d(h.lr_date), ''));
        AFD_PRINT.field(x, 'eway', 'E-way bill', case when h.eway_bill_no is not null then h.eway_bill_no || ' (recorded manually)'
                                                      when h.eway_status = 'REQUIRED' then 'Required - not yet recorded' end);
        AFD_PRINT.field(x, 'status', 'Status', st(h.doc_status));
        if p_doc_type = 'PACKING_LIST' then
          AFD_PRINT.col(x, 'package', 'Package'); AFD_PRINT.col(x, 'item', 'Item'); AFD_PRINT.col(x, 'qty', 'Quantity', 'num');
          AFD_PRINT.col(x, 'dims', 'Dimensions (cm)'); AFD_PRINT.col(x, 'weight', 'Gross kg', 'num');
          for p in (select pk.*, pl.quantity, i.item_code || ' ' || i.item_name item_label
                      from AFD_SAL_PACKAGES pk join AFD_SAL_PACKAGE_LINES pl on pl.package_id = pk.package_id
                      join AFD_SAL_DELIVERY_LINES dl on dl.delivery_line_id = pl.delivery_line_id join AFD_ITEMS i on i.item_id = dl.item_id
                     where pk.delivery_id = h.delivery_id order by pk.package_no, dl.line_no) loop
            r.delete;
            r('package') := p.package_no || ' ' || st(p.package_type); r('item') := p.item_label; r('qty') := q(p.quantity);
            r('dims') := case when p.length_cm is not null then p.length_cm || ' x ' || p.width_cm || ' x ' || p.height_cm end;
            r('weight') := to_char(p.gross_weight_kg, 'FM999G990D000');
            AFD_PRINT.add_row(x, r);
          end loop;
        else
          AFD_PRINT.col(x, 'line', 'Line', 'num'); AFD_PRINT.col(x, 'item', 'Item'); AFD_PRINT.col(x, 'qty', 'Quantity', 'num');
          AFD_PRINT.col(x, 'unit', 'Unit'); AFD_PRINT.col(x, 'batch', 'Batch / serials');
          for l in (select dl.*, i.item_code || ' ' || i.item_name item_label, u.unit_code from AFD_SAL_DELIVERY_LINES dl
                      join AFD_ITEMS i on i.item_id = dl.item_id join AFD_CFG_UNITS u on u.unit_id = dl.unit_id
                     where dl.delivery_id = h.delivery_id and dl.line_status <> 'CANCELLED' order by dl.line_no) loop
            r.delete;
            r('line') := l.line_no; r('item') := l.item_label; r('qty') := q(l.quantity); r('unit') := l.unit_code;
            r('batch') := trim(l.batch_numbers || case when l.serial_numbers is not null then ' ' || replace(l.serial_numbers, chr(10), ', ') end);
            AFD_PRINT.add_row(x, r);
          end loop;
        end if;
        x.note := 'Received the goods in good order. Receiver''s signature, name and date:';
      end loop;
    elsif p_doc_type = 'SALES_INVOICE' then
      for h in (select v.*, k.bill_to_id, k.ship_to_id, k.reverse_charge, k.export_port, k.shipping_bill_no, k.shipping_bill_date, k.terms
                  from AFD_SAL_INVOICES_V v join AFD_SAL_INVOICES k on k.invoice_id = v.invoice_id where v.invoice_id = p_doc_id) loop
        head(h.company_id, p_doc_type,
             case when h.doc_status <> 'POSTED' then 'Draft invoice - not a tax invoice'
                  when h.invoice_type = 'EXPORT' then 'Export invoice'
                  when h.invoice_type = 'TAX_INVOICE' then 'Tax invoice' else 'Invoice' end, h.invoice_ref);
        AFD_PRINT.field(x, 'doc_date', 'Invoice date', d(h.invoice_date));
        AFD_PRINT.field(x, 'due_date', 'Due date', d(h.due_date));
        AFD_PRINT.field(x, 'customer_name', 'Bill to', h.customer_label);
        AFD_PRINT.field(x, 'bill_to', 'Billing address', addr(h.bill_to_id));
        AFD_PRINT.field(x, 'ship_to', 'Shipping address', addr(h.ship_to_id));
        AFD_PRINT.field(x, 'customer_gstin', 'Customer GSTIN', nvl(h.customer_gstin, case when s.tax_regime = 'GST_IN' then 'Unregistered' end));
        AFD_PRINT.field(x, 'place_of_supply', 'Place of supply', h.place_of_supply);
        AFD_PRINT.field(x, 'supply', 'Tax treatment', supply_label(h.supply_type));
        AFD_PRINT.field(x, 'reverse_charge', 'Tax payable on reverse charge', case h.reverse_charge when 'Y' then 'Yes' else 'No' end);
        AFD_PRINT.field(x, 'order', 'Order', h.order_no);
        if h.supply_type like 'EXPORT%' then
          AFD_PRINT.field(x, 'lut', 'LUT', case when h.supply_type = 'EXPORT_LUT' then s.lut_reference end);
          AFD_PRINT.field(x, 'export_port', 'Port of loading', h.export_port);
          AFD_PRINT.field(x, 'shipping_bill', 'Shipping bill', h.shipping_bill_no || nvl2(h.shipping_bill_date, ' of ' || d(h.shipping_bill_date), ''));
          AFD_PRINT.field(x, 'currency', 'Currency', h.currency_code || ' (rate ' || h.exchange_rate || ')');
        end if;
        AFD_PRINT.field(x, 'irn', 'IRN', case when h.irn is not null then h.irn || ' · Ack ' || h.ack_no || ' of ' || d(h.ack_date)
                                               when s.einvoice_enabled = 'Y' and h.customer_gstin is not null then 'Not registered - no IRN recorded' end);
        AFD_PRINT.col(x, 'line', 'Line', 'num'); AFD_PRINT.col(x, 'item', 'Description'); AFD_PRINT.col(x, 'hsn', 'HSN/SAC');
        AFD_PRINT.col(x, 'qty', 'Quantity', 'num'); AFD_PRINT.col(x, 'unit', 'Unit'); AFD_PRINT.col(x, 'price', 'Rate', 'num');
        AFD_PRINT.col(x, 'disc', 'Discount', 'num'); AFD_PRINT.col(x, 'taxable', 'Taxable value', 'num');
        AFD_PRINT.col(x, 'rate', 'Tax %', 'num'); AFD_PRINT.col(x, 'tax', 'Tax', 'num'); AFD_PRINT.col(x, 'total', 'Amount', 'num');
        for l in (select il.*, u.unit_code from AFD_SAL_INVOICE_LINES il left join AFD_CFG_UNITS u on u.unit_id = il.unit_id
                   where il.invoice_id = h.invoice_id order by il.line_no) loop
          r.delete;
          r('line') := l.line_no; r('item') := l.description; r('hsn') := l.hsn_sac_code; r('qty') := q(l.quantity); r('unit') := l.unit_code;
          r('price') := n2(l.unit_price); r('disc') := n2(l.discount_amount); r('taxable') := n2(l.taxable_amount);
          r('rate') := to_char(l.tax_rate, 'FM990D99'); r('tax') := n2(l.tax_amount); r('total') := n2(l.line_total);
          AFD_PRINT.add_row(x, r);
        end loop;
        tax_totals(x, h.currency_code, h.taxable_amount, h.cgst_amount, h.sgst_amount, h.igst_amount, h.cess_amount, h.vat_amount, h.round_off, h.total_amount);
        x.note := substr(case when h.doc_status <> 'POSTED' then 'DRAFT - this document is not a tax invoice. ' end
                         || case when h.supply_type = 'EXPORT_LUT' then 'Supply meant for export under LUT without payment of integrated tax. ' end
                         || h.terms, 1, 1000);
      end loop;
    elsif p_doc_type in ('CREDIT_NOTE','SALES_DEBIT_NOTE') then
      for h in (select v.*, k.cgst_amount, k.sgst_amount, k.igst_amount, k.cess_amount, k.vat_amount, k.place_of_supply, k.remarks,
                       i.invoice_date, i.customer_gstin
                  from AFD_SAL_NOTES_V v join AFD_SAL_NOTES k on k.note_id = v.note_id join AFD_SAL_INVOICES i on i.invoice_id = v.invoice_id
                 where v.note_id = p_doc_id) loop
        head(h.company_id, case h.note_kind when 'CREDIT' then 'CREDIT_NOTE' else 'SALES_DEBIT_NOTE' end,
             case when h.doc_status <> 'POSTED' then 'Draft ' || lower(h.note_kind) || ' note' else initcap(h.note_kind) || ' note' end, h.note_ref);
        AFD_PRINT.field(x, 'doc_date', 'Date', d(h.note_date));
        AFD_PRINT.field(x, 'customer_name', 'Customer', h.customer_label);
        AFD_PRINT.field(x, 'customer_gstin', 'Customer GSTIN', h.customer_gstin);
        AFD_PRINT.field(x, 'invoice', 'Original invoice', h.invoice_no || ' of ' || d(h.invoice_date));
        AFD_PRINT.field(x, 'reason', 'Reason', st(h.reason_code));
        AFD_PRINT.field(x, 'place_of_supply', 'Place of supply', h.place_of_supply);
        AFD_PRINT.field(x, 'remarks', 'Remarks', h.remarks);
        AFD_PRINT.col(x, 'line', 'Line', 'num'); AFD_PRINT.col(x, 'item', 'Description'); AFD_PRINT.col(x, 'qty', 'Quantity', 'num');
        AFD_PRINT.col(x, 'taxable', 'Taxable value', 'num'); AFD_PRINT.col(x, 'rate', 'Tax %', 'num'); AFD_PRINT.col(x, 'tax', 'Tax', 'num');
        AFD_PRINT.col(x, 'total', 'Amount', 'num');
        for l in (select * from AFD_SAL_NOTE_LINES where note_id = h.note_id order by line_no) loop
          r.delete;
          r('line') := l.line_no; r('item') := l.description || case when l.tax_only = 'Y' then ' (tax adjustment)' end;
          r('qty') := case when l.quantity is not null then q(l.quantity) end; r('taxable') := n2(l.taxable_amount);
          r('rate') := to_char(l.tax_rate, 'FM990D99'); r('tax') := n2(l.tax_amount); r('total') := n2(l.line_total);
          AFD_PRINT.add_row(x, r);
        end loop;
        tax_totals(x, h.currency_code, h.taxable_amount, h.cgst_amount, h.sgst_amount, h.igst_amount, h.cess_amount, h.vat_amount, 0, h.total_amount);
      end loop;
    elsif p_doc_type = 'SALES_RETURN' then
      for h in (select * from AFD_SAL_RETURNS_V where return_id = p_doc_id) loop
        head(h.company_id, p_doc_type, 'Sales return', h.return_no);
        AFD_PRINT.field(x, 'doc_date', 'Date', d(h.return_date));
        AFD_PRINT.field(x, 'customer_name', 'Customer', h.customer_label);
        AFD_PRINT.field(x, 'invoice', 'Invoice', h.invoice_no);
        AFD_PRINT.field(x, 'delivery', 'Delivery', h.delivery_no);
        AFD_PRINT.field(x, 'warehouse', 'Receiving warehouse', h.warehouse_code);
        AFD_PRINT.field(x, 'reason', 'Reason', st(h.reason_code) || nvl2(h.reason_text, ': ' || h.reason_text, ''));
        AFD_PRINT.field(x, 'status', 'Status', st(h.doc_status));
        AFD_PRINT.col(x, 'line', 'Line', 'num'); AFD_PRINT.col(x, 'item', 'Item'); AFD_PRINT.col(x, 'qty', 'Returned', 'num');
        AFD_PRINT.col(x, 'received', 'Received', 'num'); AFD_PRINT.col(x, 'accepted', 'Restocked', 'num');
        AFD_PRINT.col(x, 'damaged', 'Damaged', 'num'); AFD_PRINT.col(x, 'rejected', 'Rejected', 'num'); AFD_PRINT.col(x, 'disposition', 'Disposition');
        for l in (select rl.*, i.item_code || ' ' || i.item_name item_label from AFD_SAL_RETURN_LINES rl join AFD_ITEMS i on i.item_id = rl.item_id
                   where rl.return_id = h.return_id order by rl.line_no) loop
          r.delete;
          r('line') := l.line_no; r('item') := l.item_label || nvl2(l.batch_no, ' [' || l.batch_no || ']', ''); r('qty') := q(l.quantity);
          r('received') := q(l.received_qty); r('accepted') := q(l.accepted_qty); r('damaged') := q(l.damaged_qty);
          r('rejected') := q(l.rejected_qty); r('disposition') := st(l.disposition);
          AFD_PRINT.add_row(x, r);
        end loop;
      end loop;
    else
      raise_application_error(-20000, 'Unknown Sales print document.');
    end if;
    if not l_found then
      raise_application_error(-20100, 'The document was not found or is not in your companies or customers.');
    end if;
    return x;
  end;

  function html(p_doc_type in varchar2, p_doc_id in number, p_language in varchar2 default null) return clob is
  begin
    return AFD_PRINT.render(document(p_doc_type, p_doc_id, p_language));
  end;

  function page_html(p_doc_type in varchar2, p_doc_id in number, p_language in varchar2 default null) return clob is
    x AFD_PRINT.t_doc; l_id number; l_label varchar2(400);
  begin
    x := document(p_doc_type, p_doc_id, p_language);
    l_id := AFD_PRINT.template_id(x.company_id, x.doc_type, x.language);
    if l_id is null then
      l_label := 'Built-in layout (no active template for this document type)';
    else
      select template_name || ' (' || template_code || ', version ' || version_no || ')' into l_label
        from AFD_CFG_DOCUMENT_TEMPLATES where doc_template_id = l_id;
    end if;
    return '<p class="af-print-template af-no-print">Layout: ' || apex_escape.html(l_label)
        || '. Templates are maintained in Configuration, Document templates, for the document type ' || apex_escape.html(x.doc_type)
        || '. Use the browser''s Print command to print or save as PDF.</p>' || AFD_PRINT.render(x);
  exception
    when others then
      if sqlcode in (-20100, -20000) then
        return '<div class="af-callout af-callout--warning"><div>' || apex_escape.html(regexp_replace(sqlerrm, '^ORA-[0-9]+: ', '')) || '</div></div>';
      end if;
      raise;
  end;
end AFD_SAL_PRINT;
/
