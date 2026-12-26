-- Al Fattah ERP — Finance views. Every view returns only rows of companies the current user may view in Finance
-- (AFD_FIN.company_ids_csv, evaluated once per query). Reports filter these views by date, period and company.
create or replace view AFD_FIN_MY_COMPANIES_V as
select c.company_id, c.company_code, c.legal_name, c.base_currency, s.finance_status, s.go_live_date
  from AFD_SAAS_COMPANIES c left join AFD_FIN_SETTINGS s on s.company_id = c.company_id
 where c.company_id in (select to_number(column_value) from table(apex_string.split(AFD_FIN.company_ids_csv('VIEWER'), ',')))
/
create or replace view AFD_FIN_ACCOUNTS_V as
select a.account_ref_id, a.company_id, a.account_code, a.account_name, a.account_code || ' ' || a.account_name account_label,
       a.account_class, a.account_type, a.normal_balance, a.posting_flag, a.control_type, a.cash_flow_category, a.contra_flag,
       a.allow_manual, a.status, a.parent_id, p.account_code parent_code, level account_level,
       sys_connect_by_path(a.account_code, ' / ') account_path
  from AFD_ACCOUNT_REFS a left join AFD_ACCOUNT_REFS p on p.account_ref_id = a.parent_id
 where a.company_id in (select to_number(column_value) from table(apex_string.split(AFD_FIN.company_ids_csv('VIEWER'), ',')))
 start with a.parent_id is null connect by prior a.account_ref_id = a.parent_id
/
-- Posted ledger lines (posted and later-reversed journals both count: the reversal is a journal of its own).
create or replace view AFD_FIN_LEDGER_V as
select l.line_id, l.journal_id, j.company_id, j.journal_no, j.journal_type, j.journal_date, j.period_id, j.currency_code, j.exchange_rate,
       j.description journal_description, j.source_module, j.source_doc_type, j.source_doc_id, j.source_doc_no, j.event_id,
       j.doc_status journal_status, l.line_no, l.account_ref_id, a.account_code, a.account_name, a.account_type, a.normal_balance,
       l.role_code, l.debit, l.credit, l.debit_base, l.credit_base, l.debit_base - l.credit_base net_base,
       l.branch_id, l.cost_center_id, l.department_id, l.project_id, l.party_type, l.party_id, l.tax_id, l.item_id, l.open_item_id,
       l.description, j.posted_by, j.posted_at
  from AFD_FIN_JOURNAL_LINES l
  join AFD_FIN_JOURNALS j on j.journal_id = l.journal_id
  join AFD_ACCOUNT_REFS a on a.account_ref_id = l.account_ref_id
 where j.doc_status in ('POSTED','REVERSED')
   and j.company_id in (select to_number(column_value) from table(apex_string.split(AFD_FIN.company_ids_csv('VIEWER'), ',')))
/
-- Movement per account and period (the trial balance, balance sheet and profit and loss are sums of it).
create or replace view AFD_FIN_PERIOD_BALANCES_V as
select j.company_id, j.period_id, p.fy_id, p.period_no, p.period_name, p.start_date, p.end_date, l.account_ref_id,
       a.account_code, a.account_name, a.account_type, a.normal_balance,
       sum(l.debit_base) debit_base, sum(l.credit_base) credit_base, sum(l.debit_base - l.credit_base) net_base
  from AFD_FIN_JOURNAL_LINES l
  join AFD_FIN_JOURNALS j on j.journal_id = l.journal_id
  join AFD_CFG_ACCOUNTING_PERIODS p on p.period_id = j.period_id
  join AFD_ACCOUNT_REFS a on a.account_ref_id = l.account_ref_id
 where j.doc_status in ('POSTED','REVERSED')
   and j.company_id in (select to_number(column_value) from table(apex_string.split(AFD_FIN.company_ids_csv('VIEWER'), ',')))
 group by j.company_id, j.period_id, p.fy_id, p.period_no, p.period_name, p.start_date, p.end_date, l.account_ref_id,
          a.account_code, a.account_name, a.account_type, a.normal_balance
/
create or replace view AFD_FIN_JOURNALS_V as
select j.journal_id, j.company_id, j.journal_no, j.journal_type, j.journal_date, j.period_id, p.period_name, p.status period_status,
       j.currency_code, j.exchange_rate, j.description, j.source_module, j.source_doc_type, j.source_doc_id, j.source_doc_no, j.event_id,
       j.doc_status, j.total_debit_base, j.total_credit_base, j.reversal_of, j.reversed_by, j.auto_reverse_date,
       (select count(*) from AFD_FIN_JOURNAL_LINES l where l.journal_id = j.journal_id) line_count,
       (select nvl(sum(debit_base), 0) from AFD_FIN_JOURNAL_LINES l where l.journal_id = j.journal_id) draft_debit_base,
       (select nvl(sum(credit_base), 0) from AFD_FIN_JOURNAL_LINES l where l.journal_id = j.journal_id) draft_credit_base,
       j.created_by, j.created_at, j.submitted_by, j.approved_by, j.posted_by, j.posted_at, j.row_version
  from AFD_FIN_JOURNALS j left join AFD_CFG_ACCOUNTING_PERIODS p on p.period_id = j.period_id
 where j.company_id in (select to_number(column_value) from table(apex_string.split(AFD_FIN.company_ids_csv('VIEWER'), ',')))
/
-- Open items with party names and ageing (days past due on the current date).
create or replace view AFD_FIN_OPEN_ITEMS_V as
select i.open_item_id, i.company_id, i.party_type, i.party_id,
       case i.party_type when 'SUPPLIER' then s.supplier_code else c.customer_code end party_code,
       case i.party_type when 'SUPPLIER' then s.legal_name else c.legal_name end party_name,
       i.item_kind, i.doc_type, i.doc_id, i.doc_no, i.doc_date, i.due_date, i.currency_code, i.exchange_rate, i.amount, i.amount_base,
       i.open_amount, i.open_amount_base, i.item_status, i.account_ref_id, i.journal_id,
       greatest(trunc(sysdate) - i.due_date, 0) days_overdue,
       case when i.open_amount = 0 then 'SETTLED' when trunc(sysdate) <= i.due_date then 'NOT_DUE'
            when trunc(sysdate) - i.due_date <= 30 then '1-30' when trunc(sysdate) - i.due_date <= 60 then '31-60'
            when trunc(sysdate) - i.due_date <= 90 then '61-90' else '90+' end ageing_bucket
  from AFD_FIN_OPEN_ITEMS i
  left join AFD_PUR_SUPPLIERS s on i.party_type = 'SUPPLIER' and s.supplier_id = i.party_id
  left join AFD_SAL_CUSTOMERS c on i.party_type = 'CUSTOMER' and c.customer_id = i.party_id
 where i.item_status <> 'CANCELLED'
   and i.company_id in (select to_number(column_value) from table(apex_string.split(AFD_FIN.company_ids_csv('VIEWER'), ',')))
/
create or replace view AFD_FIN_ALLOCATIONS_V as
select a.allocation_id, a.company_id, a.allocation_date, a.amount, a.pos_base, a.neg_base, a.fx_difference_base, a.alloc_status, a.journal_id,
       p.party_type, p.party_id, p.currency_code, p.doc_no settled_doc_no, n.doc_no settling_doc_no, a.pos_item_id, a.neg_item_id
  from AFD_FIN_ALLOCATIONS a join AFD_FIN_OPEN_ITEMS p on p.open_item_id = a.pos_item_id join AFD_FIN_OPEN_ITEMS n on n.open_item_id = a.neg_item_id
 where a.company_id in (select to_number(column_value) from table(apex_string.split(AFD_FIN.company_ids_csv('VIEWER'), ',')))
/
-- Financial Integration Monitor: every business event addressed to Finance with its Finance state.
create or replace view AFD_FIN_EVENT_MONITOR_V as
select x.event_id, x.company_id, x.source_module, x.event_type, x.source_doc_type, x.source_doc_id, x.source_doc_no, x.created_at,
       x.status outbox_status, nvl(l.fin_status, 'NOT_SYNCED') fin_status, l.attempts, l.last_error, l.journal_id, j.journal_no,
       l.voucher_id, l.amount_base, l.handled_note, l.processed_by, l.processed_at
  from AFD_INTEGRATION_EVENTS x
  left join AFD_FIN_EVENT_LOG l on l.event_id = x.event_id
  left join AFD_FIN_JOURNALS j on j.journal_id = l.journal_id
 where x.target_module = 'FINANCE'
   and x.company_id in (select to_number(column_value) from table(apex_string.split(AFD_FIN.company_ids_csv('VIEWER'), ',')))
/
-- GRNI per purchase order line: quantity and value received and not yet invoiced (base currency).
create or replace view AFD_FIN_GRNI_V as
select g.company_id, g.po_line_id, po.po_id, po.po_no, pl.line_no, pl.item_id, g.supplier_id, s.supplier_code, s.legal_name supplier_name,
       sum(case when g.entry_kind not in ('DIRECT','DIRECT_MATCH') then g.quantity end) open_qty,
       sum(g.value_base) open_value_base, min(g.entry_date) first_date, max(g.entry_date) last_date,
       trunc(sysdate) - min(g.entry_date) age_days
  from AFD_FIN_GRNI_LEDGER g
  join AFD_FIN_JOURNALS j on j.journal_id = g.journal_id and j.doc_status in ('POSTED','REVERSED')
  join AFD_PUR_ORDER_LINES pl on pl.po_line_id = g.po_line_id
  join AFD_PUR_ORDERS po on po.po_id = pl.po_id
  left join AFD_PUR_SUPPLIERS s on s.supplier_id = g.supplier_id
 where g.company_id in (select to_number(column_value) from table(apex_string.split(AFD_FIN.company_ids_csv('VIEWER'), ',')))
 group by g.company_id, g.po_line_id, po.po_id, po.po_no, pl.line_no, pl.item_id, g.supplier_id, s.supplier_code, s.legal_name
/
create or replace view AFD_FIN_VOUCHERS_V as
select v.voucher_id, v.company_id, v.voucher_no, v.voucher_type, v.purpose, v.voucher_date, v.bank_account_id, b.account_code bank_code,
       b.account_name bank_name, v.to_bank_account_id, v.party_type, v.party_id, AFD_FIN_APAR.party_label(v.party_type, v.party_id) party_label,
       v.currency_code, v.exchange_rate, v.amount, v.wht_amount, v.amount - v.wht_amount net_amount, v.reference_no, v.narration,
       v.source_module, v.source_doc_type, v.source_doc_id, v.source_event_id, v.doc_status, v.journal_id, v.target_open_item_id,
       v.created_by, v.created_at, v.posted_by, v.posted_at, v.row_version
  from AFD_FIN_VOUCHERS v left join AFD_FIN_BANK_ACCOUNTS b on b.bank_account_id = v.bank_account_id
 where v.company_id in (select to_number(column_value) from table(apex_string.split(AFD_FIN.company_ids_csv('VIEWER'), ',')))
/
create or replace view AFD_FIN_BANK_LINES_V as
select s.stmt_line_id, s.statement_id, t.bank_account_id, b.account_code bank_code, s.company_id, s.line_no, s.txn_date, s.description,
       s.reference_no, s.amount, s.match_status, s.matched_line_id, l.journal_id matched_journal_id, j.journal_no matched_journal_no,
       s.matched_by, s.matched_at, s.match_note, t.statement_ref, t.stmt_status
  from AFD_FIN_BANK_STMT_LINES s
  join AFD_FIN_BANK_STATEMENTS t on t.statement_id = s.statement_id
  join AFD_FIN_BANK_ACCOUNTS b on b.bank_account_id = t.bank_account_id
  left join AFD_FIN_JOURNAL_LINES l on l.line_id = s.matched_line_id
  left join AFD_FIN_JOURNALS j on j.journal_id = l.journal_id
 where s.company_id in (select to_number(column_value) from table(apex_string.split(AFD_FIN.company_ids_csv('VIEWER'), ',')))
/
-- Tax ledger: output and input tax postings by role and period (for GST / VAT summaries; not a statutory return).
create or replace view AFD_FIN_TAX_LEDGER_V as
select j.company_id, j.period_id, j.journal_date, j.journal_no, j.source_module, j.source_doc_type, j.source_doc_no, l.role_code, l.tax_id,
       a.account_code, a.account_name, l.debit_base, l.credit_base,
       case when l.role_code like 'OUTPUT%' or l.role_code in ('RCM_PAYABLE','TDS_PAYABLE','TCS_PAYABLE') then l.credit_base - l.debit_base
            else l.debit_base - l.credit_base end tax_base_amount
  from AFD_FIN_JOURNAL_LINES l join AFD_FIN_JOURNALS j on j.journal_id = l.journal_id join AFD_ACCOUNT_REFS a on a.account_ref_id = l.account_ref_id
 where j.doc_status in ('POSTED','REVERSED') and a.control_type = 'TAX'
   and j.company_id in (select to_number(column_value) from table(apex_string.split(AFD_FIN.company_ids_csv('VIEWER'), ',')))
/
-- Budget against actual: budgets of the company with Purchase commitments and actual consumption (Purchase and Finance).
create or replace view AFD_FIN_BUDGET_V as
select b.budget_id, b.company_id, b.budget_code, b.fy_id, y.fy_code, b.cost_center_id, b.project_id, b.account_ref_id, b.currency_code,
       b.budget_amount, b.control_mode, b.status,
       nvl(sum(case when c.stage = 'RESERVED' then c.amount end), 0) reserved_amount,
       nvl(sum(case when c.stage = 'COMMITTED' then c.amount end), 0) committed_amount,
       nvl(sum(case when c.stage = 'ACTUAL' then c.amount end), 0) actual_amount,
       b.budget_amount - nvl(sum(c.amount), 0) available_amount,
       case when b.budget_amount > 0 then round(nvl(sum(case when c.stage = 'ACTUAL' then c.amount end), 0) / b.budget_amount * 100, 1) end actual_pct
  from AFD_BUDGETS b join AFD_CFG_FINANCIAL_YEARS y on y.fy_id = b.fy_id left join AFD_BUDGET_CONSUMPTION c on c.budget_id = b.budget_id
 where b.company_id in (select to_number(column_value) from table(apex_string.split(AFD_FIN.company_ids_csv('VIEWER'), ',')))
 group by b.budget_id, b.company_id, b.budget_code, b.fy_id, y.fy_code, b.cost_center_id, b.project_id, b.account_ref_id, b.currency_code,
          b.budget_amount, b.control_mode, b.status
/
-- Finance approval inbox (journals and vouchers waiting for a decision).
create or replace view AFD_FIN_APPROVALS_V as
select t.task_id, t.company_id, t.doc_type, t.doc_id, t.doc_no, t.cycle_no, t.level_no, t.level_name, t.amount, t.currency_code,
       t.requested_by, t.created_at, t.due_at, t.status,
       case t.doc_type when 'JOURNAL' then 'Journal' when 'FIN_PAYMENT' then 'Payment' when 'FIN_RECEIPT' then 'Receipt'
                       when 'FIN_CONTRA' then 'Contra' when 'PETTY_CASH' then 'Petty cash' else initcap(replace(t.doc_type, '_', ' ')) end doc_label,
       AFD_CORE.can_approve(t.task_id) can_act,
       case when t.due_at < systimestamp then 'Y' else 'N' end overdue
  from AFD_APPROVAL_TASKS t
 where t.status = 'PENDING' and t.module_code = 'FINANCE'
   and t.company_id in (select to_number(column_value) from table(apex_string.split(AFD_FIN.company_ids_csv('VIEWER'), ',')))
/
create or replace view AFD_FIN_HISTORY_V as
select h.history_id, h.company_id, h.doc_type, h.doc_id, h.doc_no, h.action, h.from_status, h.to_status, h.remarks, h.performed_by,
       h.performed_at
  from AFD_DOC_HISTORY h
 where h.module_code = 'FINANCE'
   and h.company_id in (select to_number(column_value) from table(apex_string.split(AFD_FIN.company_ids_csv('VIEWER'), ',')))
/
-- Accounting periods of the user's Finance companies with their journal activity.
create or replace view AFD_FIN_PERIODS_V as
select p.period_id, p.company_id, p.fy_id, y.fy_code, y.status fy_status, p.period_no, p.period_name, p.start_date, p.end_date, p.status,
       (select count(*) from AFD_FIN_JOURNALS j where j.period_id = p.period_id and j.doc_status in ('POSTED','REVERSED')) posted_journals,
       (select count(*) from AFD_FIN_JOURNALS j where j.period_id = p.period_id and j.doc_status in ('DRAFT','SUBMITTED','APPROVED')) open_journals,
       (select count(*) from AFD_FIN_CLOSE_CHECKS c where c.period_id = p.period_id and c.check_result = 'BLOCKING') blocking_checks
  from AFD_CFG_ACCOUNTING_PERIODS p join AFD_CFG_FINANCIAL_YEARS y on y.fy_id = p.fy_id
 where p.company_id in (select to_number(column_value) from table(apex_string.split(AFD_FIN.company_ids_csv('VIEWER'), ',')))
/
