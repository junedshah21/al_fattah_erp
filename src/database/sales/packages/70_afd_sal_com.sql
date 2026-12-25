-- Al Fattah ERP — Sales commission and targets.
-- Commission is accrued per posted invoice line for the order's sales representative and, when present, the
-- channel partner (agent / broker / dealer / distributor). Credit notes and cancellations create negative
-- adjustments, so the commission always follows the net invoiced value. Payment of commission is NOT performed
-- here: approved commission is published to Finance as a COMMISSION_LIABILITY event only.
-- Targets compare posted (confirmed) revenue with the target. The forecast separates confirmed revenue (posted
-- invoices), committed backlog (confirmed orders not yet invoiced) and unconfirmed pipeline (open approved
-- quotations); pipeline is never added to revenue.
create or replace package AFD_SAL_COM authid definer as
  procedure accrue_invoice(p_invoice_id in number) accessible by (package AFD_SAL_BILL);
  procedure reverse_invoice(p_invoice_id in number) accessible by (package AFD_SAL_BILL);
  procedure adjust_note(p_note_id in number) accessible by (package AFD_SAL_BILL);
  -- Approves calculated entries of one representative and month (APPROVER; never one's own commission).
  procedure approve_period(p_company_id in number, p_rep_id in number, p_month in date);
  function  rule_for(p_company_id in number, p_rep_id in number, p_item_id in number, p_customer_id in number, p_date in date) return number;
  function  target_actual(p_target_id in number) return number;
  function  target_actual_qty(p_target_id in number) return number;
  function  forecast_json(p_company_id in number, p_month in date) return clob;
end AFD_SAL_COM;
/
create or replace package body AFD_SAL_COM as
  procedure enter is begin AFD_SAL.enter; end;
  procedure leave is begin AFD_SAL.leave; end;

  function rule_for(p_company_id in number, p_rep_id in number, p_item_id in number, p_customer_id in number, p_date in date) return number is
    l number; l_type varchar2(12); l_cat number;
  begin
    select rep_type into l_type from AFD_SAL_REPS where rep_id = p_rep_id;
    select max(category_id) into l_cat from AFD_ITEMS where item_id = p_item_id;
    select max(rule_id) keep (dense_rank first order by
             case scope when 'CUSTOMER' then 1 when 'ITEM' then 2 when 'CATEGORY' then 3 else 4 end,
             case when rep_id is not null then 0 else 1 end, priority, rule_id)
      into l
      from AFD_SAL_COMMISSION_RULES
     where company_id = p_company_id and status = 'ACTIVE' and p_date between valid_from and nvl(valid_to, p_date)
       and (rep_id = p_rep_id or (rep_id is null and beneficiary_type = l_type))
       and (scope = 'ALL' or (scope = 'ITEM' and item_id = p_item_id) or (scope = 'CATEGORY' and category_id = l_cat)
            or (scope = 'CUSTOMER' and customer_id = p_customer_id));
    return l;
  end;

  procedure accrue_one(i in AFD_SAL_INVOICES%rowtype, p_rep_id in number) is
    r AFD_SAL_COMMISSION_RULES%rowtype; l_rule number; l_amt number; l_basis number; l_pct number; l_status varchar2(20);
    l_cur varchar2(3);
  begin
    if p_rep_id is null then return; end if;
    l_cur := AFD_CORE.base_currency(i.company_id);
    select status, default_commission_pct into l_status, l_pct from AFD_SAL_REPS where rep_id = p_rep_id;
    for x in (select * from AFD_SAL_INVOICE_LINES where invoice_id = i.invoice_id and line_kind in ('GOODS','SERVICE')) loop
      l_rule := rule_for(i.company_id, p_rep_id, x.item_id, i.customer_id, i.invoice_date);
      l_basis := AFD_CORE.round_amt(x.taxable_amount * i.exchange_rate, l_cur);
      if l_rule is not null then
        select * into r from AFD_SAL_COMMISSION_RULES where rule_id = l_rule;
        l_amt := case r.calc_method when 'PERCENT' then l_basis * r.rate / 100 else nvl(x.quantity, 0) * r.rate end;
      else
        l_amt := l_basis * nvl(l_pct, 0) / 100;
      end if;
      l_amt := AFD_CORE.round_amt(l_amt, l_cur);   -- commission in the base currency's minor unit
      if l_amt <> 0 then
        begin
          insert into AFD_SAL_COMMISSIONS (company_id, rep_id, rule_id, source_type, source_id, source_line_id, invoice_id, basis_amount_base,
                                           quantity, commission_base, entry_kind, period_month)
          values (i.company_id, p_rep_id, l_rule, 'INVOICE', i.invoice_id, x.invoice_line_id, i.invoice_id, l_basis, x.quantity, l_amt,
                  'ACCRUAL', trunc(i.invoice_date, 'MM'));
        exception when dup_val_on_index then null;   -- idempotent: accrued once per line and beneficiary
        end;
      end if;
    end loop;
  end;

  procedure accrue_invoice(p_invoice_id in number) accessible by (package AFD_SAL_BILL) is
    i AFD_SAL_INVOICES%rowtype; l_rep number; l_partner number;
  begin
    select * into i from AFD_SAL_INVOICES where invoice_id = p_invoice_id;
    if i.doc_status <> 'POSTED' then return; end if;
    select max(o.rep_id), max(o.partner_rep_id) into l_rep, l_partner from AFD_SAL_ORDERS o where o.order_id = i.order_id;
    if l_rep is null then select rep_id, partner_rep_id into l_rep, l_partner from AFD_SAL_CUSTOMERS where customer_id = i.customer_id; end if;
    enter;
    begin
      accrue_one(i, l_rep);
      if l_partner is not null and l_partner <> nvl(l_rep, -1) then accrue_one(i, l_partner); end if;
    exception when others then leave; raise;
    end;
    leave;
  end;

  procedure reverse_invoice(p_invoice_id in number) accessible by (package AFD_SAL_BILL) is
  begin
    enter;
    begin
      insert into AFD_SAL_COMMISSIONS (company_id, rep_id, rule_id, source_type, source_id, source_line_id, invoice_id, basis_amount_base,
                                       quantity, commission_base, entry_kind, period_month, remarks)
      select c.company_id, c.rep_id, c.rule_id, 'INVOICE_CANCEL', c.invoice_id, c.source_line_id, c.invoice_id, -c.basis_amount_base,
             -c.quantity, -c.commission_base, 'ADJUSTMENT', trunc(sysdate, 'MM'), 'Invoice cancelled'
        from AFD_SAL_COMMISSIONS c
       where c.invoice_id = p_invoice_id and c.source_type = 'INVOICE'
         and not exists (select 1 from AFD_SAL_COMMISSIONS z where z.source_type = 'INVOICE_CANCEL' and z.source_id = c.invoice_id
                            and z.source_line_id = c.source_line_id and z.rep_id = c.rep_id);
    exception when others then leave; raise;
    end;
    leave;
  end;

  procedure adjust_note(p_note_id in number) accessible by (package AFD_SAL_BILL) is
    n AFD_SAL_NOTES%rowtype; l_cur varchar2(3);
  begin
    select * into n from AFD_SAL_NOTES where note_id = p_note_id;
    l_cur := AFD_CORE.base_currency(n.company_id);
    if n.note_kind <> 'CREDIT' or n.doc_status <> 'POSTED' then return; end if;
    enter;
    begin
      -- proportional to the credited taxable value of each invoice line (tax-only lines carry no commission)
      insert into AFD_SAL_COMMISSIONS (company_id, rep_id, rule_id, source_type, source_id, source_line_id, invoice_id, basis_amount_base,
                                       quantity, commission_base, entry_kind, period_month, remarks)
      select c.company_id, c.rep_id, c.rule_id, 'CREDIT_NOTE', n.note_id, nl.note_line_id, c.invoice_id,
             -AFD_CORE.round_amt(nl.taxable_amount * n.exchange_rate, l_cur), -nl.quantity,
             -AFD_CORE.round_amt(c.commission_base * nl.taxable_amount / nullif(il.taxable_amount, 0), l_cur), 'ADJUSTMENT', trunc(n.note_date, 'MM'),
             'Credit note'
        from AFD_SAL_NOTE_LINES nl
        join AFD_SAL_INVOICE_LINES il on il.invoice_line_id = nl.invoice_line_id
        join AFD_SAL_COMMISSIONS c on c.source_type = 'INVOICE' and c.source_line_id = il.invoice_line_id
       where nl.note_id = n.note_id and nl.tax_only = 'N' and il.taxable_amount <> 0
         and not exists (select 1 from AFD_SAL_COMMISSIONS z where z.source_type = 'CREDIT_NOTE' and z.source_id = n.note_id
                            and z.source_line_id = nl.note_line_id and z.rep_id = c.rep_id);
    exception when others then leave; raise;
    end;
    leave;
  end;

  procedure approve_period(p_company_id in number, p_rep_id in number, p_month in date) is
    l_user varchar2(255); n pls_integer;
  begin
    AFD_SAL.assert_cap(p_company_id, 'APPROVER');
    select upper(user_name) into l_user from AFD_SAL_REPS where rep_id = p_rep_id and company_id = p_company_id;
    if l_user = upper(AFD_CORE.app_user) then AFD_CORE.fail('You cannot approve your own commission.'); end if;
    enter;
    begin
      update AFD_SAL_COMMISSIONS set entry_status = 'APPROVED', approved_by = AFD_CORE.app_user, approved_at = systimestamp
       where company_id = p_company_id and rep_id = p_rep_id and period_month = trunc(p_month, 'MM') and entry_status = 'CALCULATED';
      n := sql%rowcount;
    exception when others then leave; raise;
    end;
    leave;
    if n = 0 then AFD_CORE.fail('No calculated commission is waiting for approval for this representative and month.'); end if;
    AFD_SAL_FIN.commission_approved(p_company_id, p_rep_id, trunc(p_month, 'MM'));
  exception when no_data_found then AFD_CORE.fail('Sales representative not found.');
  end;

  -- Net posted revenue (taxable value in base currency, invoices less credit notes plus debit notes) for a target.
  function target_actual(p_target_id in number) return number is
    t AFD_SAL_TARGETS%rowtype; l_to date; l number;
  begin
    select * into t from AFD_SAL_TARGETS where target_id = p_target_id;
    l_to := case t.period_type when 'MONTH' then add_months(t.period_start, 1) else add_months(t.period_start, 12) end;
    select nvl(sum(v.amount_base), 0) into l
      from AFD_SAL_REVENUE_V v
     where v.company_id = t.company_id and v.doc_date >= t.period_start and v.doc_date < l_to
       and (t.dimension = 'COMPANY'
            or (t.dimension = 'REP' and v.rep_id = t.rep_id)
            or (t.dimension = 'TEAM' and v.team_id = t.team_id)
            or (t.dimension = 'TERRITORY' and v.territory_id in (select territory_id from AFD_SAL_TERRITORIES
                                                                  start with territory_id = t.territory_id
                                                                  connect by prior territory_id = parent_territory_id))
            or (t.dimension = 'ITEM' and v.item_id = t.item_id));
    return l;
  end;

  function target_actual_qty(p_target_id in number) return number is
    t AFD_SAL_TARGETS%rowtype; l_to date; l number;
  begin
    select * into t from AFD_SAL_TARGETS where target_id = p_target_id;
    if t.dimension <> 'ITEM' then return null; end if;
    l_to := case t.period_type when 'MONTH' then add_months(t.period_start, 1) else add_months(t.period_start, 12) end;
    select nvl(sum(v.quantity), 0) into l from AFD_SAL_REVENUE_V v
     where v.company_id = t.company_id and v.item_id = t.item_id and v.doc_date >= t.period_start and v.doc_date < l_to;
    return l;
  end;

  function forecast_json(p_company_id in number, p_month in date) return clob is
    l clob; m date := trunc(p_month, 'MM');
  begin
    AFD_SAL.assert_cap(p_company_id, 'VIEWER');
    select json_object(
             'month' value to_char(m, 'YYYY-MM'),
             'currency' value AFD_CORE.base_currency(p_company_id),
             'confirmed_revenue' value (select nvl(sum(amount_base), 0) from AFD_SAL_REVENUE_V
                                         where company_id = p_company_id and doc_date >= m and doc_date < add_months(m, 1)),
             'committed_backlog' value (select nvl(sum(round(l.taxable_amount * (l.quantity - l.cancelled_qty - l.invoiced_qty) / l.quantity
                                                              * o.exchange_rate, 2)), 0)
                                          from AFD_SAL_ORDER_LINES l join AFD_SAL_ORDERS o on o.order_id = l.order_id
                                         where o.company_id = p_company_id and o.doc_status in ('CONFIRMED','PARTIALLY_DISPATCHED','DISPATCHED')
                                           and l.line_status <> 'CANCELLED'),
             'unconfirmed_pipeline' value (select nvl(sum(round(ql.taxable_amount * (ql.quantity - ql.ordered_qty) / ql.quantity
                                                                 * q.exchange_rate, 2)), 0)
                                             from AFD_SAL_QUOTE_LINES ql join AFD_SAL_QUOTES q on q.quote_id = ql.quote_id
                                            where q.company_id = p_company_id and q.doc_status in ('APPROVED','ACCEPTED','PARTIALLY_ORDERED')
                                              and q.valid_to >= trunc(sysdate) and ql.quantity > ql.ordered_qty),
             'note' value 'Only confirmed_revenue is revenue. Backlog is ordered but not invoiced; pipeline is open quotations and is not revenue.'
             returning clob)
      into l from dual;
    return l;
  end;
end AFD_SAL_COM;
/
