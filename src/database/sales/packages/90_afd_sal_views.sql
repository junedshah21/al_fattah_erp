-- Sales reporting views. Every view is filtered to the companies the current user may view in Sales and, where the
-- company restricts representatives to their own customers, to the customers assigned to the representative.
-- Pages, reports, exports, AJAX lookups and the read-only AI tools read these views, never the base tables.
-- Receivable figures are "open invoiced exposure": invoices less credit notes plus debit notes. No payment is
-- recorded in Sales, so no figure here is a settled receivable or a bank balance.

create or replace view AFD_SAL_MY_COMPANIES_V as
select c.company_id, c.company_code, nvl(c.trading_name, c.legal_name) company_name, c.base_currency, c.country_code,
       AFD_SAL.has_cap_y(c.company_id, 'ADMIN') is_admin,
       AFD_SAL.has_cap_y(c.company_id, 'SALES_REP') is_rep,
       AFD_SAL.has_cap_y(c.company_id, 'CUSTOMER_MANAGER') is_customer_manager,
       AFD_SAL.has_cap_y(c.company_id, 'PRICING_MANAGER') is_pricing_manager,
       AFD_SAL.has_cap_y(c.company_id, 'APPROVER') is_approver,
       AFD_SAL.has_cap_y(c.company_id, 'CREDIT_CONTROLLER') is_credit_controller,
       AFD_SAL.has_cap_y(c.company_id, 'DISPATCHER') is_dispatcher,
       AFD_SAL.has_cap_y(c.company_id, 'BILLING_CLERK') is_billing_clerk
  from AFD_SAAS_COMPANIES c
 where c.status = 'ACTIVE'
   and c.company_id in (select to_number(column_value) from table(apex_string.split(AFD_SAL.company_ids_csv('VIEWER'), ',')))
/
create or replace view AFD_SAL_REPS_V as
select r.rep_id, r.company_id, r.rep_code, r.rep_name, r.rep_code || ' - ' || r.rep_name rep_label, r.rep_type, r.user_name, r.team_id,
       t.team_name, r.email, r.phone, r.max_discount_pct, r.default_commission_pct, r.status
  from AFD_SAL_REPS r
  left join AFD_SAL_TEAMS t on t.team_id = r.team_id
 where r.company_id in (select company_id from AFD_SAL_MY_COMPANIES_V)
/
create or replace view AFD_SAL_CUSTOMERS_V as
select c.customer_id, c.company_id, c.customer_code, c.legal_name, c.trading_name,
       nvl(c.customer_code, 'DRAFT-' || c.customer_id) || ' - ' || nvl(c.trading_name, c.legal_name) customer_label,
       c.customer_type, c.category_id, cat.category_name, c.group_id, grp.category_name group_name, c.country_code, c.state_code, c.state_name,
       c.gst_reg_type, c.gstin, c.pan, c.currency_code, c.payment_term_id, c.credit_limit, c.credit_days, c.risk_class,
       c.territory_id, ter.territory_name, c.rep_id, rep.rep_name, c.partner_rep_id, prt.rep_name partner_name, c.channel_id,
       ch.channel_name, c.price_list_id, pl.list_name price_list_name, c.email, c.phone, c.lifecycle_status, c.hold_reason,
       c.approved_by, c.approved_at, c.created_at, c.created_by, c.row_version
  from AFD_SAL_CUSTOMERS c
  left join AFD_SAL_CUST_CATEGORIES cat on cat.category_id = c.category_id
  left join AFD_SAL_CUST_CATEGORIES grp on grp.category_id = c.group_id
  left join AFD_SAL_TERRITORIES ter on ter.territory_id = c.territory_id
  left join AFD_SAL_REPS rep on rep.rep_id = c.rep_id
  left join AFD_SAL_REPS prt on prt.rep_id = c.partner_rep_id
  left join AFD_SAL_CHANNELS ch on ch.channel_id = c.channel_id
  left join AFD_SAL_PRICE_LISTS pl on pl.price_list_id = c.price_list_id
 where c.company_id in (select company_id from AFD_SAL_MY_COMPANIES_V)
   and AFD_SAL.customer_visible(c.customer_id) = 'Y'
/
-- Credit position per customer (function calls: use on filtered lists, not for bulk exports of every customer).
create or replace view AFD_SAL_CREDIT_V as
select c.customer_id, c.company_id, c.customer_label, c.lifecycle_status, c.risk_class, c.currency_code, c.credit_limit, c.credit_days,
       x.credit_limit_base,
       AFD_SAL.exposure(c.customer_id) exposure_base,
       x.credit_limit_base - AFD_SAL.exposure(c.customer_id) available_base,
       x.base_currency,
       case when x.credit_limit_base is null and c.currency_code <> x.base_currency
            then 'No exchange rate from ' || c.currency_code || ' to ' || x.base_currency || ': add it under Configuration > Exchange Rates' end rate_note
  from AFD_SAL_CUSTOMERS_V c
  cross apply (select AFD_SAL.credit_limit_base_or_null(c.customer_id) credit_limit_base,
                      (select co.base_currency from AFD_SAAS_COMPANIES co where co.company_id = c.company_id) base_currency
                 from dual) x
/
create or replace view AFD_SAL_PRICE_LINES_V as
select l.price_line_id, l.company_id, l.price_list_id, h.list_code, h.list_name, h.list_scope, h.currency_code, h.tax_inclusive,
       l.item_id, i.item_code, i.item_name, i.item_code || ' - ' || i.item_name item_label, l.unit_id, u.unit_code, l.min_qty,
       l.unit_price, l.min_price, l.max_discount_pct, l.valid_from, l.valid_to, l.status
  from AFD_SAL_PRICE_LINES l
  join AFD_SAL_PRICE_LISTS h on h.price_list_id = l.price_list_id
  join AFD_ITEMS i on i.item_id = l.item_id
  join AFD_CFG_UNITS u on u.unit_id = l.unit_id
 where l.company_id in (select company_id from AFD_SAL_MY_COMPANIES_V)
/
create or replace view AFD_SAL_ENQUIRIES_V as
select e.enquiry_id, e.company_id, e.enquiry_no, e.enquiry_date, e.customer_id, c.customer_label,
       nvl(c.customer_label, e.prospect_name) party_name, e.prospect_name, e.contact_name, e.source, e.rep_id, r.rep_name, e.requirement,
       e.required_by, e.currency_code, e.expected_value, e.probability_pct, e.expected_close, e.doc_status, e.lost_reason, e.created_by,
       (select count(*) from AFD_SAL_ENQUIRY_LINES l where l.enquiry_id = e.enquiry_id) line_count,
       (select max(q.quote_no) from AFD_SAL_QUOTES q where q.enquiry_id = e.enquiry_id) quote_no
  from AFD_SAL_ENQUIRIES e
  left join AFD_SAL_CUSTOMERS_V c on c.customer_id = e.customer_id
  left join AFD_SAL_REPS r on r.rep_id = e.rep_id
 where e.company_id in (select company_id from AFD_SAL_MY_COMPANIES_V)
   and (e.customer_id is null and (not AFD_SAL.restricted(e.company_id) or e.rep_id = AFD_SAL.my_rep_id(e.company_id))
        or c.customer_id is not null)
/
create or replace view AFD_SAL_QUOTES_V as
select q.quote_id, q.company_id, q.quote_no, q.revision_no, q.quote_no || case when q.revision_no > 0 then ' R' || q.revision_no end quote_ref,
       q.quote_date, q.valid_to, q.customer_id, c.customer_label, q.rep_id, r.rep_name, q.currency_code, q.supply_type, q.place_of_supply,
       q.doc_status, q.approval_reason, q.taxable_amount, q.tax_amount, q.total_amount, q.total_amount_base, q.accepted_at, q.acceptance_ref,
       q.enquiry_id, q.created_by, q.row_version,
       case when q.doc_status in ('APPROVED','ACCEPTED') and q.valid_to < trunc(sysdate) then 'Y' else 'N' end is_expired
  from AFD_SAL_QUOTES q
  join AFD_SAL_CUSTOMERS_V c on c.customer_id = q.customer_id
  left join AFD_SAL_REPS r on r.rep_id = q.rep_id
/
create or replace view AFD_SAL_CONTRACTS_V as
select k.contract_id, k.company_id, k.contract_no, k.contract_type, k.revision_no, k.customer_id, c.customer_label, k.customer_reference,
       k.rep_id, k.currency_code, k.valid_from, k.valid_to, k.max_value, k.released_value, k.doc_status, k.row_version,
       (select nvl(sum(l.contract_qty), 0) from AFD_SAL_CONTRACT_LINES l where l.contract_id = k.contract_id) contract_qty,
       (select nvl(sum(l.released_qty), 0) from AFD_SAL_CONTRACT_LINES l where l.contract_id = k.contract_id) released_qty
  from AFD_SAL_CONTRACTS k
  join AFD_SAL_CUSTOMERS_V c on c.customer_id = k.customer_id
/
create or replace view AFD_SAL_ORDERS_V as
select o.order_id, o.company_id, o.branch_id, o.order_no, o.order_date, o.order_type, o.customer_id, c.customer_label, o.customer_po_no,
       o.rep_id, r.rep_name, o.currency_code, o.exchange_rate, o.supply_type, o.place_of_supply, o.warehouse_id, o.requested_date,
       o.doc_status, o.revision_no, o.approval_reason, o.credit_status, o.credit_exposure, o.credit_limit_at_check,
       o.taxable_amount, o.tax_amount, o.total_amount, o.total_amount_base, o.quote_id, o.contract_id, o.return_id,
       o.confirmed_at, o.created_by, o.row_version,
       (select nvl(sum(l.quantity - l.cancelled_qty), 0) from AFD_SAL_ORDER_LINES l where l.order_id = o.order_id) ordered_qty,
       (select nvl(sum(l.dispatched_qty), 0) from AFD_SAL_ORDER_LINES l where l.order_id = o.order_id) dispatched_qty,
       (select nvl(sum(l.invoiced_qty), 0) from AFD_SAL_ORDER_LINES l where l.order_id = o.order_id) invoiced_qty
  from AFD_SAL_ORDERS o
  join AFD_SAL_CUSTOMERS_V c on c.customer_id = o.customer_id
  left join AFD_SAL_REPS r on r.rep_id = o.rep_id
/
create or replace view AFD_SAL_ORDER_LINES_V as
select l.order_line_id, l.company_id, l.order_id, o.order_no, o.doc_status order_status, o.customer_id, o.customer_label, l.line_no,
       l.item_id, i.item_code, i.item_name, i.item_code || ' - ' || i.item_name item_label, l.description, l.unit_id, u.unit_code,
       l.quantity, l.qty_base, l.warehouse_id, w.warehouse_code, l.requested_date, l.price_source, l.list_price, l.unit_price,
       l.discount_pct, l.rule_discount_pct, l.taxable_amount, l.hsn_sac_code, l.tax_rate, l.tax_amount, l.line_total, l.needs_approval,
       l.approval_reason, l.is_stock, l.reserved_qty, l.picked_qty, l.dispatched_qty, l.invoiced_qty, l.returned_qty, l.cancelled_qty,
       l.line_status, l.quantity - l.cancelled_qty - l.dispatched_qty open_qty,
       case when l.is_stock = 'Y' and l.line_status in ('OPEN','PARTIAL')
            then greatest(l.quantity - l.cancelled_qty - l.dispatched_qty - l.reserved_qty, 0) else 0 end backorder_qty,
       l.row_version
  from AFD_SAL_ORDER_LINES l
  join AFD_SAL_ORDERS_V o on o.order_id = l.order_id
  join AFD_ITEMS i on i.item_id = l.item_id
  join AFD_CFG_UNITS u on u.unit_id = l.unit_id
  left join AFD_WAREHOUSES w on w.warehouse_id = l.warehouse_id
/
-- Open stock lines of confirmed orders with current free stock (base unit) for dispatch planning.
create or replace view AFD_SAL_BACKLOG_V as
select l.order_line_id, l.company_id, l.order_id, l.order_no, l.customer_label, l.line_no, l.item_id, l.item_label, l.unit_code,
       l.warehouse_id, l.warehouse_code, l.requested_date, l.open_qty, l.reserved_qty, l.picked_qty, l.backorder_qty,
       AFD_INV.free_qty(l.item_id, l.warehouse_id) free_base_qty
  from AFD_SAL_ORDER_LINES_V l
 where l.order_status in ('CONFIRMED','PARTIALLY_DISPATCHED') and l.is_stock = 'Y' and l.line_status in ('OPEN','PARTIAL') and l.open_qty > 0
/
create or replace view AFD_SAL_PICK_LISTS_V as
select p.pick_list_id, p.company_id, p.pick_no, p.pick_date, p.order_id, o.order_no, o.customer_label, p.warehouse_id, w.warehouse_code,
       p.assigned_to, p.doc_status, p.row_version,
       (select count(*) from AFD_SAL_PICK_LINES x where x.pick_list_id = p.pick_list_id) line_count,
       (select count(*) from AFD_SAL_PICK_LINES x where x.pick_list_id = p.pick_list_id and x.exception_kind is not null) exception_count
  from AFD_SAL_PICK_LISTS p
  join AFD_SAL_ORDERS_V o on o.order_id = p.order_id
  join AFD_WAREHOUSES w on w.warehouse_id = p.warehouse_id
/
create or replace view AFD_SAL_DELIVERIES_V as
select d.delivery_id, d.company_id, d.delivery_no, d.delivery_date, d.order_id, o.order_no, d.customer_id, c.customer_label, d.warehouse_id,
       w.warehouse_code, d.pick_list_id, d.transporter_name, d.transport_mode, d.vehicle_no, d.lr_no, d.tracking_ref, d.distance_km,
       d.doc_status, d.dispatched_at, d.pod_received_by, d.pod_date, d.eway_bill_no, d.eway_status, d.total_value, d.cogs_value,
       d.row_version,
       (select count(*) from AFD_SAL_PACKAGES k where k.delivery_id = d.delivery_id) package_count,
       (select nvl(sum(x.quantity), 0) from AFD_SAL_DELIVERY_LINES x where x.delivery_id = d.delivery_id and x.line_status <> 'CANCELLED') total_qty
  from AFD_SAL_DELIVERIES d
  join AFD_SAL_CUSTOMERS_V c on c.customer_id = d.customer_id
  join AFD_SAL_ORDERS o on o.order_id = d.order_id
  join AFD_WAREHOUSES w on w.warehouse_id = d.warehouse_id
/
create or replace view AFD_SAL_INVOICES_V as
select i.invoice_id, i.company_id, nvl(i.invoice_no, 'Draft ' || i.invoice_id) invoice_ref, i.invoice_no, i.invoice_date, i.invoice_type,
       i.customer_id, c.customer_label, i.customer_gstin, i.order_id, o.order_no, i.currency_code, i.exchange_rate, i.supply_type,
       i.place_of_supply, i.due_date, i.doc_status, i.taxable_amount, i.cgst_amount, i.sgst_amount, i.igst_amount, i.cess_amount,
       i.vat_amount, i.tax_amount, i.round_off, i.total_amount, i.total_amount_base, i.cogs_value_base, i.credited_amount, i.debited_amount,
       case when i.doc_status = 'POSTED' then i.total_amount - i.credited_amount + i.debited_amount else 0 end open_invoiced_amount,
       i.einv_status, i.irn, i.ack_no, i.ack_date, i.posted_at, i.created_by, i.row_version
  from AFD_SAL_INVOICES i
  join AFD_SAL_CUSTOMERS_V c on c.customer_id = i.customer_id
  left join AFD_SAL_ORDERS o on o.order_id = i.order_id
/
create or replace view AFD_SAL_RETURNS_V as
select r.return_id, r.company_id, r.return_no, r.return_date, r.customer_id, c.customer_label, r.invoice_id, i.invoice_no, r.delivery_id,
       d.delivery_no, r.warehouse_id, w.warehouse_code, r.reason_code, r.reason_text, r.doc_status, r.replacement_order_id,
       (select order_no from AFD_SAL_ORDERS x where x.order_id = r.replacement_order_id) replacement_order_no, r.credit_note_id,
       (select note_no from AFD_SAL_NOTES x where x.note_id = r.credit_note_id) credit_note_no, r.row_version,
       (select nvl(sum(x.quantity), 0) from AFD_SAL_RETURN_LINES x where x.return_id = r.return_id) return_qty,
       (select nvl(sum(x.received_qty), 0) from AFD_SAL_RETURN_LINES x where x.return_id = r.return_id) received_qty
  from AFD_SAL_RETURNS r
  join AFD_SAL_CUSTOMERS_V c on c.customer_id = r.customer_id
  join AFD_WAREHOUSES w on w.warehouse_id = r.warehouse_id
  left join AFD_SAL_INVOICES i on i.invoice_id = r.invoice_id
  left join AFD_SAL_DELIVERIES d on d.delivery_id = r.delivery_id
/
create or replace view AFD_SAL_NOTES_V as
select n.note_id, n.company_id, nvl(n.note_no, 'Draft ' || n.note_id) note_ref, n.note_no, n.note_kind, n.note_date, n.reason_code,
       n.customer_id, c.customer_label, n.invoice_id, i.invoice_no, n.return_id, n.currency_code, n.supply_type, n.doc_status,
       n.taxable_amount, n.tax_amount, n.total_amount, n.total_amount_base, n.posted_at, n.row_version
  from AFD_SAL_NOTES n
  join AFD_SAL_CUSTOMERS_V c on c.customer_id = n.customer_id
  join AFD_SAL_INVOICES i on i.invoice_id = n.invoice_id
/
create or replace view AFD_SAL_CREDIT_REQUESTS_V as
select r.request_id, r.company_id, r.request_no, r.request_kind, r.customer_id, c.customer_label, r.order_id, o.order_no, r.current_limit,
       r.requested_limit, r.current_days, r.requested_days, r.exposure, r.order_amount, r.reason, r.req_status, r.requested_by,
       r.decided_by, r.decided_at, r.decision_note, r.valid_to, r.created_at
  from AFD_SAL_CREDIT_REQUESTS r
  join AFD_SAL_CUSTOMERS_V c on c.customer_id = r.customer_id
  left join AFD_SAL_ORDERS o on o.order_id = r.order_id
/
-- Net revenue lines (taxable value, base currency): posted invoices, less posted credit notes, plus posted debit
-- notes. Used by targets, commission reports and the dashboard. Tax-only note lines carry no revenue.
create or replace view AFD_SAL_REVENUE_V as
select i.company_id, 'INVOICE' source_type, i.invoice_id doc_id, i.invoice_no doc_no, i.invoice_date doc_date, i.customer_id,
       o.rep_id, r.team_id, cu.territory_id, x.item_id, x.quantity, round(x.taxable_amount * i.exchange_rate, 4) amount_base,
       x.cogs_value_base
  from AFD_SAL_INVOICE_LINES x
  join AFD_SAL_INVOICES i on i.invoice_id = x.invoice_id
  join AFD_SAL_CUSTOMERS cu on cu.customer_id = i.customer_id
  left join AFD_SAL_ORDERS o on o.order_id = i.order_id
  left join AFD_SAL_REPS r on r.rep_id = nvl(o.rep_id, cu.rep_id)
 where i.doc_status = 'POSTED' and x.line_kind in ('GOODS','SERVICE')
   and i.company_id in (select company_id from AFD_SAL_MY_COMPANIES_V)
   and AFD_SAL.customer_visible(i.customer_id) = 'Y'
union all
select n.company_id, n.note_kind || '_NOTE', n.note_id, n.note_no, n.note_date, n.customer_id, o.rep_id, r.team_id, cu.territory_id,
       il.item_id, case n.note_kind when 'CREDIT' then -nvl(nl.quantity, 0) else 0 end,
       case n.note_kind when 'CREDIT' then -1 else 1 end * round(nl.taxable_amount * n.exchange_rate, 4),
       case when n.note_kind = 'CREDIT' and nl.quantity is not null and il.quantity <> 0
            then -round(il.cogs_value_base * nl.quantity / il.quantity, 4) else 0 end
  from AFD_SAL_NOTE_LINES nl
  join AFD_SAL_NOTES n on n.note_id = nl.note_id
  join AFD_SAL_INVOICE_LINES il on il.invoice_line_id = nl.invoice_line_id
  join AFD_SAL_INVOICES i on i.invoice_id = n.invoice_id
  join AFD_SAL_CUSTOMERS cu on cu.customer_id = n.customer_id
  left join AFD_SAL_ORDERS o on o.order_id = i.order_id
  left join AFD_SAL_REPS r on r.rep_id = nvl(o.rep_id, cu.rep_id)
 where n.doc_status = 'POSTED' and nl.tax_only = 'N' and il.line_kind in ('GOODS','SERVICE')
   and n.company_id in (select company_id from AFD_SAL_MY_COMPANIES_V)
   and AFD_SAL.customer_visible(n.customer_id) = 'Y'
/
-- GST summary for returns preparation: posted invoices and notes by month, supply type, HSN/SAC and rate.
create or replace view AFD_SAL_GST_SUMMARY_V as
select company_id, trunc(doc_date, 'MM') period_month, doc_kind, supply_type, hsn_sac_code, tax_rate,
       sum(quantity) quantity, sum(taxable_amount) taxable_amount, sum(cgst_amount) cgst_amount, sum(sgst_amount) sgst_amount,
       sum(igst_amount) igst_amount, sum(cess_amount) cess_amount, sum(vat_amount) vat_amount, count(distinct doc_id) documents
  from (select i.company_id, i.invoice_date doc_date, 'INVOICE' doc_kind, i.invoice_id doc_id, i.supply_type, x.hsn_sac_code, x.tax_rate,
               x.quantity, x.taxable_amount * i.exchange_rate taxable_amount, x.cgst_amount * i.exchange_rate cgst_amount,
               x.sgst_amount * i.exchange_rate sgst_amount, x.igst_amount * i.exchange_rate igst_amount,
               x.cess_amount * i.exchange_rate cess_amount, x.vat_amount * i.exchange_rate vat_amount
          from AFD_SAL_INVOICE_LINES x join AFD_SAL_INVOICES i on i.invoice_id = x.invoice_id
         where i.doc_status = 'POSTED'
        union all
        select n.company_id, n.note_date, n.note_kind || '_NOTE', n.note_id, n.supply_type, il.hsn_sac_code, nl.tax_rate,
               case n.note_kind when 'CREDIT' then -1 else 1 end * nvl(nl.quantity, 0),
               case n.note_kind when 'CREDIT' then -1 else 1 end * nl.taxable_amount * n.exchange_rate,
               case n.note_kind when 'CREDIT' then -1 else 1 end * nl.cgst_amount * n.exchange_rate,
               case n.note_kind when 'CREDIT' then -1 else 1 end * nl.sgst_amount * n.exchange_rate,
               case n.note_kind when 'CREDIT' then -1 else 1 end * nl.igst_amount * n.exchange_rate,
               case n.note_kind when 'CREDIT' then -1 else 1 end * nl.cess_amount * n.exchange_rate,
               case n.note_kind when 'CREDIT' then -1 else 1 end * nl.vat_amount * n.exchange_rate
          from AFD_SAL_NOTE_LINES nl join AFD_SAL_NOTES n on n.note_id = nl.note_id
          join AFD_SAL_INVOICE_LINES il on il.invoice_line_id = nl.invoice_line_id
         where n.doc_status = 'POSTED')
 where company_id in (select company_id from AFD_SAL_MY_COMPANIES_V)
 group by company_id, trunc(doc_date, 'MM'), doc_kind, supply_type, hsn_sac_code, tax_rate
/
-- Ageing of open invoiced exposure by due date. Payments are not recorded in Sales, so "open" means invoiced and
-- not credited; it is NOT a statement of what the customer still owes.
create or replace view AFD_SAL_EXPOSURE_AGEING_V as
select i.company_id, i.customer_id, i.customer_label, i.invoice_id, i.invoice_no, i.invoice_date, i.due_date, i.currency_code,
       i.open_invoiced_amount, round(i.open_invoiced_amount * i.exchange_rate, 2) open_invoiced_base,
       greatest(trunc(sysdate) - i.due_date, 0) days_past_due,
       case when trunc(sysdate) <= i.due_date then 'NOT_DUE'
            when trunc(sysdate) - i.due_date <= 30 then '1-30'
            when trunc(sysdate) - i.due_date <= 60 then '31-60'
            when trunc(sysdate) - i.due_date <= 90 then '61-90' else '90+' end ageing_bucket
  from AFD_SAL_INVOICES_V i
 where i.doc_status = 'POSTED' and i.open_invoiced_amount <> 0
/
create or replace view AFD_SAL_COMMISSIONS_V as
select c.commission_id, c.company_id, c.rep_id, r.rep_code, r.rep_name, r.rep_type, c.rule_id, m.rule_code, c.source_type, c.source_id,
       c.invoice_id, i.invoice_no, c.basis_amount_base, c.quantity, c.commission_base, c.entry_kind, c.entry_status, c.period_month,
       c.approved_by, c.approved_at, c.remarks, c.created_at
  from AFD_SAL_COMMISSIONS c
  join AFD_SAL_REPS r on r.rep_id = c.rep_id
  left join AFD_SAL_COMMISSION_RULES m on m.rule_id = c.rule_id
  left join AFD_SAL_INVOICES i on i.invoice_id = c.invoice_id
 where c.company_id in (select company_id from AFD_SAL_MY_COMPANIES_V)
   and (not AFD_SAL.restricted(c.company_id) or c.rep_id = AFD_SAL.my_rep_id(c.company_id))
/
create or replace view AFD_SAL_TARGETS_V as
select t.target_id, t.company_id, t.period_type, t.period_start, t.dimension, t.rep_id, r.rep_name, t.team_id, tm.team_name, t.territory_id,
       ter.territory_name, t.item_id, i.item_code || ' - ' || i.item_name item_label,
       coalesce(r.rep_name, tm.team_name, ter.territory_name, i.item_code || ' - ' || i.item_name, 'Company') dimension_label,
       t.target_amount_base, AFD_SAL_COM.target_actual(t.target_id) actual_amount_base,
       case when t.target_amount_base > 0 then round(100 * AFD_SAL_COM.target_actual(t.target_id) / t.target_amount_base, 1) end achievement_pct,
       t.target_qty, AFD_SAL_COM.target_actual_qty(t.target_id) actual_qty, t.remarks, t.row_version
  from AFD_SAL_TARGETS t
  left join AFD_SAL_REPS r on r.rep_id = t.rep_id
  left join AFD_SAL_TEAMS tm on tm.team_id = t.team_id
  left join AFD_SAL_TERRITORIES ter on ter.territory_id = t.territory_id
  left join AFD_ITEMS i on i.item_id = t.item_id
 where t.company_id in (select company_id from AFD_SAL_MY_COMPANIES_V)
   and (not AFD_SAL.restricted(t.company_id) or t.rep_id = AFD_SAL.my_rep_id(t.company_id))
/
create or replace view AFD_SAL_GST_REQUESTS_V as
select g.request_id, g.company_id, g.request_kind, g.doc_type, g.doc_id, g.doc_no, g.attempt_no, g.schema_version, g.req_status,
       g.error_count, g.reference_no, g.reference_date, g.recorded_by, g.recorded_at, g.created_at, g.created_by,
       (select listagg(l.message, '; ') within group (order by l.log_id) from AFD_SAL_GST_LOG l
         where l.request_id = g.request_id and l.log_kind = 'ERROR') errors
  from AFD_SAL_GST_REQUESTS g
 where g.company_id in (select company_id from AFD_SAL_MY_COMPANIES_V)
   and (AFD_SAL.has_cap_y(g.company_id, 'BILLING_CLERK') = 'Y' or AFD_SAL.has_cap_y(g.company_id, 'DISPATCHER') = 'Y')
/
-- Pending Sales approval tasks of the user's companies (customer, quotation, contract, order, invoice, note, return).
create or replace view AFD_SAL_APPROVALS_V as
select t.task_id, t.company_id, t.doc_type, t.doc_id, t.doc_no, t.cycle_no, t.level_no, t.level_name, t.amount, t.currency_code,
       t.requested_by, t.created_at, t.due_at, t.status,
       initcap(replace(replace(t.doc_type, 'SALES_', ''), '_', ' ')) doc_label,
       AFD_CORE.can_approve(t.task_id) can_act,
       case when t.due_at < systimestamp then 'Y' else 'N' end overdue
  from AFD_APPROVAL_TASKS t
 where t.status = 'PENDING' and t.module_code = 'SALES'
   and t.company_id in (select company_id from AFD_SAL_MY_COMPANIES_V)
/
create or replace view AFD_SAL_HISTORY_V as
select h.history_id, h.company_id, h.doc_type, h.doc_id, h.doc_no, h.action, h.from_status, h.to_status, h.remarks, h.performed_by,
       h.performed_at
  from AFD_DOC_HISTORY h
 where h.module_code = 'SALES' and h.company_id in (select company_id from AFD_SAL_MY_COMPANIES_V)
/
