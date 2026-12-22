-- Reporting views. Each one is filtered to the companies the current user may view,
-- so reports, exports and dashboards cannot show another company's data.

create or replace view AFD_PUR_MY_COMPANIES_V as
select c.company_id, c.company_code, nvl(c.trading_name, c.legal_name) company_name, c.base_currency
  from AFD_SAAS_COMPANIES c
 where c.status = 'ACTIVE'
   and c.company_id in (select to_number(column_value) from table(apex_string.split(AFD_CORE.company_ids_csv('VIEWER'), ',')))
/
create or replace view AFD_APPROVAL_INBOX_V as
select t.task_id, t.company_id, t.module_code, t.doc_type, t.doc_id, t.doc_no, t.cycle_no, t.level_no, t.level_name,
       t.amount, t.currency_code, t.requested_by, t.created_at, t.due_at, t.status,
       initcap(replace(replace(t.doc_type, 'PURCHASE_', ''), '_', ' ')) doc_label,
       AFD_CORE.can_approve(t.task_id) can_act,
       case when t.due_at < systimestamp then 'Y' else 'N' end overdue
  from AFD_APPROVAL_TASKS t
 where t.status = 'PENDING' and t.module_code = 'PURCHASE'
   and t.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)
/
create or replace view AFD_PUR_SUPPLIERS_V as
select s.*, c.country_name,
       (select count(*) from AFD_PUR_ONBOARDING_CHECKS o where o.supplier_id = s.supplier_id and o.is_mandatory = 'Y' and o.check_status not in ('VERIFIED','WAIVED')) open_checks,
       (select max(risk_score) from AFD_PUR_SUPPLIER_RISKS r where r.supplier_id = s.supplier_id and r.risk_status = 'OPEN') max_open_risk,
       case when s.country_code <> co.country_code then 'Y' else 'N' end is_foreign
  from AFD_PUR_SUPPLIERS s
  join AFD_CFG_COUNTRIES c on c.country_code = s.country_code
  join AFD_SAAS_COMPANIES co on co.company_id = s.company_id
 where s.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)
/
create or replace view AFD_PUR_ASL_V as
select q.qualification_id, q.company_id, q.supplier_id, s.supplier_code, s.legal_name, q.category_id, c.category_name,
       q.item_id, i.item_code, i.item_name, q.qual_status, q.score, q.priority_rank, q.valid_from, q.valid_to,
       s.lifecycle_status, s.risk_rating
  from AFD_PUR_QUALIFICATIONS q
  join AFD_PUR_SUPPLIERS s on s.supplier_id = q.supplier_id
  left join AFD_ITEM_CATEGORIES c on c.category_id = q.category_id
  left join AFD_ITEMS i on i.item_id = q.item_id
 where q.qual_status in ('QUALIFIED','CONDITIONAL') and s.lifecycle_status = 'APPROVED'
   and trunc(sysdate) between q.valid_from and nvl(q.valid_to, trunc(sysdate))
   and q.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)
/
create or replace view AFD_PUR_REQ_V as
select r.*, d.department_name, cc.cost_center_name, p.project_name,
       (select count(*) from AFD_PUR_REQ_LINES l where l.req_id = r.req_id) line_count
  from AFD_PUR_REQUISITIONS r
  left join AFD_SAAS_DEPARTMENTS d on d.department_id = r.department_id
  left join AFD_COST_CENTERS cc on cc.cost_center_id = r.cost_center_id
  left join AFD_PROJECTS p on p.project_id = r.project_id
 where r.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)
/
-- Requisition consolidation workbench: approved lines with open quantity.
create or replace view AFD_PUR_OPEN_REQ_LINES_V as
select l.req_line_id, l.company_id, r.req_id, r.req_no, r.req_date, r.priority, r.requester, l.line_no, l.item_id,
       i.item_code, nvl(i.item_name, l.description) item_name, l.description, u.unit_code, l.quantity, l.ordered_qty,
       l.quantity - l.ordered_qty open_qty, l.est_unit_price, r.currency_code,
       round((l.quantity - l.ordered_qty) * l.est_unit_price, 4) open_amount, nvl(l.need_by_date, r.need_by_date) need_by_date,
       l.line_status, l.suggested_supplier_id, s.legal_name suggested_supplier, c.category_name
  from AFD_PUR_REQ_LINES l
  join AFD_PUR_REQUISITIONS r on r.req_id = l.req_id
  join AFD_CFG_UNITS u on u.unit_id = l.unit_id
  left join AFD_ITEMS i on i.item_id = l.item_id
  left join AFD_ITEM_CATEGORIES c on c.category_id = i.category_id
  left join AFD_PUR_SUPPLIERS s on s.supplier_id = l.suggested_supplier_id
 where r.doc_status in ('APPROVED','PARTIALLY_ORDERED') and l.line_status in ('OPEN','SOURCING') and l.quantity > l.ordered_qty
   and l.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)
/
create or replace view AFD_PUR_PO_V as
select o.*, s.supplier_code, s.legal_name supplier_name, s.country_code supplier_country,
       (select round(100 * sum(least(received_qty - returned_qty, quantity)) / nullif(sum(quantity), 0), 1) from AFD_PUR_ORDER_LINES l where l.po_id = o.po_id and l.line_status <> 'CANCELLED') received_pct,
       (select round(100 * sum(invoiced_qty) / nullif(sum(quantity), 0), 1) from AFD_PUR_ORDER_LINES l where l.po_id = o.po_id and l.line_status <> 'CANCELLED') invoiced_pct,
       (select min(need_by_date) from AFD_PUR_ORDER_LINES l where l.po_id = o.po_id and l.line_status = 'OPEN' and l.received_qty < l.quantity) next_due,
       c.contract_no
  from AFD_PUR_ORDERS o
  join AFD_PUR_SUPPLIERS s on s.supplier_id = o.supplier_id
  left join AFD_PUR_CONTRACTS c on c.contract_id = o.contract_id
 where o.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)
/
create or replace view AFD_PUR_PO_LINES_V as
select l.*, o.po_no, o.doc_status po_status, o.supplier_id, o.currency_code, i.item_code, u.unit_code,
       l.quantity - l.received_qty + l.returned_qty open_qty, t.tax_code
  from AFD_PUR_ORDER_LINES l
  join AFD_PUR_ORDERS o on o.po_id = l.po_id
  join AFD_CFG_UNITS u on u.unit_id = l.unit_id
  left join AFD_ITEMS i on i.item_id = l.item_id
  left join AFD_CFG_TAX_CODES t on t.tax_id = l.tax_id
 where l.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)
/
-- Delivery scheduling workbench: open quantities by expected date.
create or replace view AFD_PUR_DELIVERY_V as
select o.company_id, o.po_id, o.po_no, s.legal_name supplier_name, l.po_line_id, l.line_no, nvl(i.item_name, l.description) item_name,
       nvl(sc.scheduled_date, l.need_by_date) due_date, nvl(sc.quantity, l.quantity) scheduled_qty,
       nvl(sc.received_qty, l.received_qty - l.returned_qty) received_qty,
       nvl(sc.quantity, l.quantity) - nvl(sc.received_qty, l.received_qty - l.returned_qty) open_qty,
       case when nvl(sc.scheduled_date, l.need_by_date) < trunc(sysdate) then 'LATE'
            when nvl(sc.scheduled_date, l.need_by_date) <= trunc(sysdate) + 7 then 'DUE_7_DAYS' else 'PLANNED' end delivery_state
  from AFD_PUR_ORDERS o
  join AFD_PUR_SUPPLIERS s on s.supplier_id = o.supplier_id
  join AFD_PUR_ORDER_LINES l on l.po_id = o.po_id and l.line_status = 'OPEN'
  left join AFD_ITEMS i on i.item_id = l.item_id
  left join AFD_PUR_ORDER_SCHEDULES sc on sc.po_line_id = l.po_line_id
 where o.doc_status = 'ISSUED'
   and nvl(sc.quantity, l.quantity) > nvl(sc.received_qty, l.received_qty - l.returned_qty)
   and o.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)
/
-- Quotation comparison matrix, prices converted to the RFQ currency.
create or replace view AFD_PUR_COMPARISON_V as
select r.rfq_id, r.company_id, r.rfq_no, rl.rfq_line_id, rl.line_no, nvl(i.item_name, rl.description) item_name, rl.quantity rfq_qty,
       q.quote_id, q.supplier_id, s.legal_name supplier_name, q.quote_status, q.currency_code quote_currency, q.exchange_rate,
       ql.quote_line_id, ql.quantity quoted_qty, ql.unit_price, ql.discount_pct, ql.lead_time_days,
       round(ql.line_amount / ql.quantity * q.exchange_rate, 6) unit_price_rfq_cur,
       round(ql.line_amount * q.exchange_rate, 4) line_amount_rfq_cur,
       case when ql.line_amount / ql.quantity * q.exchange_rate =
                 min(ql.line_amount / ql.quantity * q.exchange_rate) over (partition by rl.rfq_line_id) then 'Y' else 'N' end is_lowest,
       q.technical_score, q.commercial_score, q.weighted_score, q.rank_no, ql.awarded_qty, q.valid_until
  from AFD_PUR_RFQS r
  join AFD_PUR_RFQ_LINES rl on rl.rfq_id = r.rfq_id
  left join AFD_ITEMS i on i.item_id = rl.item_id
  join AFD_PUR_QUOTE_LINES ql on ql.rfq_line_id = rl.rfq_line_id
  join AFD_PUR_QUOTATIONS q on q.quote_id = ql.quote_id and q.quote_status <> 'WITHDRAWN'
  join AFD_PUR_SUPPLIERS s on s.supplier_id = q.supplier_id
 where r.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)
/
create or replace view AFD_PUR_RECEIPTS_V as
select r.*, o.po_no, s.legal_name supplier_name, w.warehouse_name,
       (select sum(received_qty) from AFD_PUR_RECEIPT_LINES l where l.receipt_id = r.receipt_id and l.line_status <> 'CANCELLED') total_qty
  from AFD_PUR_RECEIPTS r
  join AFD_PUR_ORDERS o on o.po_id = r.po_id
  join AFD_PUR_SUPPLIERS s on s.supplier_id = r.supplier_id
  left join AFD_WAREHOUSES w on w.warehouse_id = r.warehouse_id
 where r.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)
/
create or replace view AFD_PUR_INSPECTION_QUEUE_V as
select rl.receipt_line_id, rl.company_id, r.receipt_id, r.receipt_no, r.receipt_date, o.po_no, s.legal_name supplier_name,
       pl.line_no, nvl(i.item_name, pl.description) item_name, rl.received_qty, rl.accepted_qty, rl.rejected_qty,
       rl.received_qty - rl.accepted_qty - rl.rejected_qty pending_qty, rl.lot_no
  from AFD_PUR_RECEIPT_LINES rl
  join AFD_PUR_RECEIPTS r on r.receipt_id = rl.receipt_id
  join AFD_PUR_ORDER_LINES pl on pl.po_line_id = rl.po_line_id
  join AFD_PUR_ORDERS o on o.po_id = r.po_id
  join AFD_PUR_SUPPLIERS s on s.supplier_id = r.supplier_id
  left join AFD_ITEMS i on i.item_id = pl.item_id
 where rl.line_status = 'INSPECTION' and r.doc_status = 'POSTED'
   and rl.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)
/
create or replace view AFD_PUR_REJECTED_GOODS_V as
select rl.receipt_line_id, rl.company_id, r.receipt_id, r.receipt_no, o.po_no, s.supplier_id, s.legal_name supplier_name,
       nvl(i.item_name, pl.description) item_name, rl.rejected_qty, least(rl.returned_qty, rl.rejected_qty) returned_qty,
       rl.rejected_qty - least(rl.returned_qty, rl.rejected_qty) awaiting_return,
       (select max(disposition) keep (dense_rank last order by inspection_id) from AFD_PUR_INSPECTIONS x where x.receipt_line_id = rl.receipt_line_id) disposition,
       (select max(rejection_reason) keep (dense_rank last order by inspection_id) from AFD_PUR_INSPECTIONS x where x.receipt_line_id = rl.receipt_line_id) rejection_reason
  from AFD_PUR_RECEIPT_LINES rl
  join AFD_PUR_RECEIPTS r on r.receipt_id = rl.receipt_id
  join AFD_PUR_ORDER_LINES pl on pl.po_line_id = rl.po_line_id
  join AFD_PUR_ORDERS o on o.po_id = r.po_id
  join AFD_PUR_SUPPLIERS s on s.supplier_id = r.supplier_id
  left join AFD_ITEMS i on i.item_id = pl.item_id
 where rl.rejected_qty > 0 and r.doc_status = 'POSTED'
   and rl.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)
/
create or replace view AFD_PUR_INVOICES_V as
select i.*, s.supplier_code, s.legal_name supplier_name, o.po_no,
       (select count(*) from AFD_PUR_MATCH_EXCEPTIONS e where e.invoice_id = i.invoice_id and e.exc_status = 'OPEN') open_exceptions,
       i.total_amount - i.advance_applied net_payable
  from AFD_PUR_INVOICES i
  join AFD_PUR_SUPPLIERS s on s.supplier_id = i.supplier_id
  left join AFD_PUR_ORDERS o on o.po_id = i.po_id
 where i.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)
/
create or replace view AFD_PUR_EXCEPTIONS_V as
select e.*, i.invoice_no, i.supplier_invoice_no, i.match_type, s.legal_name supplier_name, l.line_no, l.description,
       initcap(replace(e.exception_type, '_', ' ')) exception_label
  from AFD_PUR_MATCH_EXCEPTIONS e
  join AFD_PUR_INVOICES i on i.invoice_id = e.invoice_id
  join AFD_PUR_SUPPLIERS s on s.supplier_id = i.supplier_id
  left join AFD_PUR_INVOICE_LINES l on l.invoice_line_id = e.invoice_line_id
 where e.exc_status <> 'SUPERSEDED'
   and e.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)
/
create or replace view AFD_PUR_CONTRACTS_V as
select c.*, s.legal_name supplier_name, c.end_date - trunc(sysdate) days_to_expiry,
       case when c.ceiling_amount > 0 then round(100 * c.released_amount / c.ceiling_amount, 1) end consumed_pct,
       case when c.doc_status = 'ACTIVE' and c.end_date < trunc(sysdate) then 'OVERDUE_EXPIRY'
            when c.doc_status = 'ACTIVE' and c.end_date <= trunc(sysdate) + c.notice_days then 'IN_NOTICE'
            when c.doc_status = 'ACTIVE' then 'CURRENT' else c.doc_status end expiry_state
  from AFD_PUR_CONTRACTS c
  join AFD_PUR_SUPPLIERS s on s.supplier_id = c.supplier_id
 where c.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)
/
create or replace view AFD_PUR_BUDGET_V as
select b.budget_id, b.company_id, b.budget_code, y.fy_code, b.cost_center_id, cc.cost_center_name, b.project_id, p.project_name,
       b.account_ref_id, b.currency_code, b.budget_amount, b.control_mode, b.status,
       nvl(sum(case when c.stage = 'RESERVED' then c.amount end), 0) reserved,
       nvl(sum(case when c.stage = 'COMMITTED' then c.amount end), 0) committed,
       nvl(sum(case when c.stage = 'ACTUAL' then c.amount end), 0) actual,
       b.budget_amount - nvl(sum(c.amount), 0) available
  from AFD_BUDGETS b
  join AFD_CFG_FINANCIAL_YEARS y on y.fy_id = b.fy_id
  left join AFD_COST_CENTERS cc on cc.cost_center_id = b.cost_center_id
  left join AFD_PROJECTS p on p.project_id = b.project_id
  left join AFD_BUDGET_CONSUMPTION c on c.budget_id = b.budget_id
 where b.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)
 group by b.budget_id, b.company_id, b.budget_code, y.fy_code, b.cost_center_id, cc.cost_center_name, b.project_id, p.project_name,
          b.account_ref_id, b.currency_code, b.budget_amount, b.control_mode, b.status
/
-- Analytics fact (also the AI-ready spend dataset): one row per order line in base currency.
create or replace view AFD_PUR_SPEND_V as
select o.company_id, o.po_id, o.po_no, o.po_date, trunc(o.po_date, 'MM') po_month, o.doc_status, o.po_type, o.is_import,
       o.supplier_id, s.legal_name supplier_name, s.country_code supplier_country, s.risk_rating,
       l.po_line_id, l.item_id, i.item_code, nvl(i.item_name, l.description) item_name, c.category_id, c.category_name,
       l.cost_center_id, l.project_id, l.quantity, l.received_qty, l.invoiced_qty, o.currency_code,
       l.line_net line_net_doc, round(l.line_net * o.exchange_rate, 4) line_net_base
  from AFD_PUR_ORDERS o
  join AFD_PUR_ORDER_LINES l on l.po_id = o.po_id and l.line_status <> 'CANCELLED'
  join AFD_PUR_SUPPLIERS s on s.supplier_id = o.supplier_id
  left join AFD_ITEMS i on i.item_id = l.item_id
  left join AFD_ITEM_CATEGORIES c on c.category_id = i.category_id
 where o.doc_status in ('APPROVED','ISSUED','CLOSED','AMENDMENT','AMEND_SUBMITTED')
   and o.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)
/
-- Related-document navigation for any Purchase document.
create or replace view AFD_PUR_DOC_LINKS_V as
select distinct 'PURCHASE_ORDER' from_type, l.po_id from_id, 'PURCHASE_REQUISITION' to_type, r.req_id to_id, r.req_no to_no, r.doc_status to_status, r.company_id
  from AFD_PUR_LINE_SOURCES s join AFD_PUR_ORDER_LINES l on l.po_line_id = s.target_line_id
  join AFD_PUR_REQ_LINES rl on rl.req_line_id = s.req_line_id join AFD_PUR_REQUISITIONS r on r.req_id = rl.req_id
 where s.target_doc_type = 'PO' and s.status = 'ACTIVE'
union all
select distinct 'PURCHASE_REQUISITION', r.req_id, 'PURCHASE_ORDER', o.po_id, o.po_no, o.doc_status, o.company_id
  from AFD_PUR_LINE_SOURCES s join AFD_PUR_ORDER_LINES l on l.po_line_id = s.target_line_id join AFD_PUR_ORDERS o on o.po_id = l.po_id
  join AFD_PUR_REQ_LINES rl on rl.req_line_id = s.req_line_id join AFD_PUR_REQUISITIONS r on r.req_id = rl.req_id
 where s.target_doc_type = 'PO' and s.status = 'ACTIVE'
union all
select distinct 'PURCHASE_REQUISITION', r.req_id, 'PURCHASE_RFQ', q.rfq_id, q.rfq_no, q.doc_status, q.company_id
  from AFD_PUR_LINE_SOURCES s join AFD_PUR_RFQ_LINES l on l.rfq_line_id = s.target_line_id join AFD_PUR_RFQS q on q.rfq_id = l.rfq_id
  join AFD_PUR_REQ_LINES rl on rl.req_line_id = s.req_line_id join AFD_PUR_REQUISITIONS r on r.req_id = rl.req_id
 where s.target_doc_type = 'RFQ'
union all
select 'PURCHASE_ORDER', o.po_id, 'PURCHASE_RFQ', q.rfq_id, q.rfq_no, q.doc_status, q.company_id
  from AFD_PUR_ORDERS o join AFD_PUR_RFQS q on q.rfq_id = o.rfq_id
union all
select 'PURCHASE_ORDER', o.po_id, 'PURCHASE_CONTRACT', c.contract_id, c.contract_no, c.doc_status, c.company_id
  from AFD_PUR_ORDERS o join AFD_PUR_CONTRACTS c on c.contract_id = o.contract_id
union all
select 'PURCHASE_ORDER', r.po_id, case r.receipt_type when 'SERVICE' then 'SERVICE_ENTRY' else 'GOODS_RECEIPT' end, r.receipt_id, r.receipt_no, r.doc_status, r.company_id
  from AFD_PUR_RECEIPTS r
union all
select 'PURCHASE_ORDER', i.po_id, 'SUPPLIER_INVOICE', i.invoice_id, i.invoice_no, i.doc_status, i.company_id
  from AFD_PUR_INVOICES i where i.po_id is not null
union all
select 'PURCHASE_ORDER', t.po_id, 'PURCHASE_RETURN', t.return_id, t.return_no, t.doc_status, t.company_id
  from AFD_PUR_RETURNS t
union all
select 'PURCHASE_ORDER', a.po_id, 'SUPPLIER_ADVANCE', a.advance_id, a.advance_no, a.doc_status, a.company_id
  from AFD_PUR_ADVANCES a where a.po_id is not null
union all
select 'SUPPLIER_INVOICE', p.invoice_id, 'PAYMENT_REQUEST', p.pay_request_id, p.request_no, p.doc_status, p.company_id
  from AFD_PUR_PAYMENT_REQUESTS p where p.invoice_id is not null
union all
select 'PURCHASE_RETURN', n.return_id, 'PURCHASE_DEBIT_NOTE', n.note_id, n.note_no, n.doc_status, n.company_id
  from AFD_PUR_NOTES n where n.return_id is not null
/
create or replace view AFD_PUR_DASHBOARD_V as
select c.company_id,
       (select count(*) from AFD_PUR_REQUISITIONS r where r.company_id = c.company_id and r.doc_status = 'SUBMITTED') pr_pending,
       (select count(*) from AFD_PUR_OPEN_REQ_LINES_V v where v.company_id = c.company_id) pr_lines_to_source,
       (select count(*) from AFD_PUR_ORDERS o where o.company_id = c.company_id and o.doc_status in ('SUBMITTED','AMEND_SUBMITTED')) po_pending,
       (select count(*) from AFD_PUR_ORDERS o where o.company_id = c.company_id and o.doc_status = 'ISSUED' and o.receipt_status <> 'FULL') po_open,
       (select count(*) from AFD_PUR_DELIVERY_V d where d.company_id = c.company_id and d.delivery_state = 'LATE') late_lines,
       (select count(*) from AFD_PUR_INSPECTION_QUEUE_V q where q.company_id = c.company_id) inspections,
       (select count(*) from AFD_PUR_MATCH_EXCEPTIONS e where e.company_id = c.company_id and e.exc_status = 'OPEN') invoice_exceptions,
       (select count(*) from AFD_PUR_CONTRACTS k where k.company_id = c.company_id and k.doc_status = 'ACTIVE' and k.end_date <= trunc(sysdate) + k.notice_days) contracts_expiring,
       (select nvl(sum(line_net_base), 0) from AFD_PUR_SPEND_V s where s.company_id = c.company_id and s.po_date >= trunc(sysdate, 'YYYY')) spend_ytd,
       (select count(*) from AFD_APPROVAL_INBOX_V a where a.company_id = c.company_id and a.can_act = 'Y') my_approvals,
       (select count(*) from AFD_INTEGRATION_EVENTS ie where ie.company_id = c.company_id and ie.status = 'PENDING') integration_pending,
       c.base_currency
  from AFD_PUR_MY_COMPANIES_V c
/
create or replace view AFD_PUR_HISTORY_V as
select h.* from AFD_DOC_HISTORY h
 where h.module_code = 'PURCHASE' and h.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)
/
create or replace view AFD_PUR_NOTIFICATIONS_V as
select n.* from AFD_NOTIFICATIONS n
 where n.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)
   and (n.user_name = AFD_CORE.app_user or (n.user_name is null and AFD_CORE.has_access_y(n.company_id, n.capability) = 'Y'))
/
create or replace view AFD_PUR_INTEGRATION_V as
select e.event_id, e.company_id, e.source_module, e.target_module, e.event_type, e.source_doc_type, e.source_doc_no,
       e.status, e.created_at, e.created_by, e.payload
  from AFD_INTEGRATION_EVENTS e
 where e.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)
/
