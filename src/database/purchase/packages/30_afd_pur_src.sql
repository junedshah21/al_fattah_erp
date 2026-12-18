create or replace package AFD_PUR_SRC authid definer as
  -- Sourcing: RFQ / RFP, supplier invitations, quotations, technical and commercial
  -- evaluation, comparison, award and purchase orders from awards.
  c_rfq constant varchar2(30) := 'PURCHASE_RFQ';

  function  rfq_from_req_lines(p_company_id in number, p_req_line_ids in varchar2, p_title in varchar2,
                               p_due_date in date, p_rfq_type in varchar2 default 'RFQ') return number;
  procedure rfq_invite(p_rfq_id in number, p_supplier_id in number);
  procedure rfq_issue(p_rfq_id in number);
  procedure rfq_close(p_rfq_id in number);
  procedure rfq_cancel(p_rfq_id in number, p_reason in varchar2);
  function  quote_create(p_rfq_id in number, p_supplier_id in number, p_quote_date in date, p_currency in varchar2,
                         p_valid_until in date default null, p_supplier_ref in varchar2 default null) return number;
  procedure quote_line(p_quote_id in number, p_rfq_line_id in number, p_unit_price in number,
                       p_qty in number default null, p_discount_pct in number default 0, p_tax_id in number default null,
                       p_lead_days in number default null);
  procedure quote_recalc(p_quote_id in number);
  procedure quote_score(p_quote_id in number, p_criterion_id in number, p_score in number, p_remarks in varchar2 default null);
  procedure quote_withdraw(p_quote_id in number, p_reason in varchar2);
  procedure rfq_evaluate(p_rfq_id in number);
  procedure award_line(p_rfq_line_id in number, p_quote_line_id in number, p_qty in number, p_justification in varchar2 default null);
  procedure award_best(p_rfq_id in number);
  procedure award_cancel(p_award_id in number, p_reason in varchar2);
  procedure rfq_finalize_award(p_rfq_id in number);
  function  po_from_awards(p_rfq_id in number, p_supplier_id in number) return number;
end AFD_PUR_SRC;
/
create or replace package body AFD_PUR_SRC as

  function lock_rfq(p_id in number) return AFD_PUR_RFQS%rowtype is
    r AFD_PUR_RFQS%rowtype;
  begin
    select * into r from AFD_PUR_RFQS where rfq_id = p_id for update;
    AFD_CORE.assert_access(r.company_id, 'BUYER');
    return r;
  exception when no_data_found then AFD_CORE.fail('RFQ not found.');
  end;

  procedure set_status(r in AFD_PUR_RFQS%rowtype, p_to in varchar2, p_action in varchar2, p_remarks in varchar2 default null) is
  begin
    update AFD_PUR_RFQS set doc_status = p_to where rfq_id = r.rfq_id;
    AFD_CORE.history(r.company_id, c_rfq, r.rfq_id, r.rfq_no, p_action, r.doc_status, p_to, p_remarks);
  end;

  function rfq_from_req_lines(p_company_id in number, p_req_line_ids in varchar2, p_title in varchar2,
                              p_due_date in date, p_rfq_type in varchar2 default 'RFQ') return number is
    l_rfq number; l_line number; n pls_integer := 0;
  begin
    AFD_CORE.assert_access(p_company_id, 'BUYER');
    if p_due_date is null or p_due_date < trunc(sysdate) then AFD_CORE.fail('Enter a response due date in the future.'); end if;
    insert into AFD_PUR_RFQS (company_id, rfq_type, title, response_due_date, currency_code, buyer)
    values (p_company_id, nvl(p_rfq_type, 'RFQ'), p_title, p_due_date, AFD_CORE.base_currency(p_company_id), AFD_CORE.app_user)
    returning rfq_id into l_rfq;
    for g in (select l.item_id, l.unit_id, min(l.description) description, sum(l.quantity - l.ordered_qty) qty,
                     min(nvl(l.need_by_date, r.need_by_date)) need_by, listagg(l.req_line_id, ':') within group (order by l.req_line_id) ids
                from AFD_PUR_REQ_LINES l join AFD_PUR_REQUISITIONS r on r.req_id = l.req_id
               where l.req_line_id in (select to_number(column_value) from table(apex_string.split(p_req_line_ids, ':')))
                 and l.company_id = p_company_id and r.doc_status in ('APPROVED','PARTIALLY_ORDERED')
                 and l.quantity > l.ordered_qty and l.line_status = 'OPEN'
               group by l.item_id, l.unit_id, case when l.item_id is null then l.description end) loop
      n := n + 1;
      insert into AFD_PUR_RFQ_LINES (rfq_id, company_id, line_no, item_id, description, unit_id, quantity, need_by_date)
      values (l_rfq, p_company_id, n * 10, g.item_id, g.description, g.unit_id, g.qty, g.need_by)
      returning rfq_line_id into l_line;
      for x in (select to_number(column_value) id from table(apex_string.split(g.ids, ':'))) loop
        insert into AFD_PUR_LINE_SOURCES (company_id, target_doc_type, target_line_id, req_line_id, quantity)
        select p_company_id, 'RFQ', l_line, req_line_id, quantity - ordered_qty from AFD_PUR_REQ_LINES where req_line_id = x.id;
        update AFD_PUR_REQ_LINES set line_status = 'SOURCING' where req_line_id = x.id;
      end loop;
    end loop;
    if n = 0 then AFD_CORE.fail('Select open lines from approved requisitions.'); end if;
    for r in (select rfq_no from AFD_PUR_RFQS where rfq_id = l_rfq) loop
      AFD_CORE.history(p_company_id, c_rfq, l_rfq, r.rfq_no, 'CREATED_FROM_REQUISITIONS', null, 'DRAFT', n || ' consolidated line(s)');
    end loop;
    return l_rfq;
  end;

  procedure rfq_invite(p_rfq_id in number, p_supplier_id in number) is
    r AFD_PUR_RFQS%rowtype := lock_rfq(p_rfq_id);
  begin
    if r.doc_status not in ('DRAFT','ISSUED') then AFD_CORE.fail('Suppliers can be invited only before the RFQ closes.'); end if;
    AFD_PUR.assert_supplier_usable(r.company_id, p_supplier_id);
    insert into AFD_PUR_RFQ_SUPPLIERS (rfq_id, company_id, supplier_id) values (r.rfq_id, r.company_id, p_supplier_id);
  exception when dup_val_on_index then AFD_CORE.fail('This supplier is already invited.');
  end;

  procedure rfq_issue(p_rfq_id in number) is
    r AFD_PUR_RFQS%rowtype := lock_rfq(p_rfq_id); n pls_integer; w number;
  begin
    if r.doc_status <> 'DRAFT' then AFD_CORE.fail('Only a draft RFQ can be issued.'); end if;
    select count(*) into n from AFD_PUR_RFQ_LINES where rfq_id = r.rfq_id;
    if n = 0 then AFD_CORE.fail('Add at least one line.'); end if;
    select count(*) into n from AFD_PUR_RFQ_SUPPLIERS where rfq_id = r.rfq_id;
    if n = 0 then AFD_CORE.fail('Invite at least one approved supplier.'); end if;
    if r.response_due_date < trunc(sysdate) then AFD_CORE.fail('The response due date has passed.'); end if;
    if r.evaluation_method = 'WEIGHTED' and r.technical_weight > 0 then
      select nvl(sum(weight_pct), 0) into w from AFD_PUR_RFQ_CRITERIA where rfq_id = r.rfq_id and criterion_type = 'TECHNICAL';
      if w <> 100 then AFD_CORE.fail('Technical criteria weights must total 100% (currently ' || w || '%).'); end if;
    end if;
    update AFD_PUR_RFQS set issue_date = trunc(sysdate) where rfq_id = r.rfq_id;
    set_status(r, 'ISSUED', 'ISSUED');
  end;

  procedure rfq_close(p_rfq_id in number) is
    r AFD_PUR_RFQS%rowtype := lock_rfq(p_rfq_id);
  begin
    if r.doc_status <> 'ISSUED' then AFD_CORE.fail('Only an issued RFQ can be closed.'); end if;
    update AFD_PUR_RFQ_SUPPLIERS s set response_status = 'NO_RESPONSE'
     where rfq_id = r.rfq_id and response_status = 'INVITED';
    set_status(r, 'CLOSED', 'CLOSED');
  end;

  procedure release_sources(r in AFD_PUR_RFQS%rowtype) is
  begin
    for s in (select s.source_id, s.req_line_id from AFD_PUR_LINE_SOURCES s join AFD_PUR_RFQ_LINES l on l.rfq_line_id = s.target_line_id
               where s.target_doc_type = 'RFQ' and l.rfq_id = r.rfq_id and s.status = 'ACTIVE') loop
      update AFD_PUR_LINE_SOURCES set status = 'REVERSED' where source_id = s.source_id;
      update AFD_PUR_REQ_LINES set line_status = case when ordered_qty > 0 then 'SOURCING' else 'OPEN' end
       where req_line_id = s.req_line_id and line_status = 'SOURCING' and ordered_qty < quantity;
    end loop;
  end;

  procedure rfq_cancel(p_rfq_id in number, p_reason in varchar2) is
    r AFD_PUR_RFQS%rowtype := lock_rfq(p_rfq_id); n pls_integer;
  begin
    if trim(p_reason) is null then AFD_CORE.fail('Enter a cancellation reason.'); end if;
    select count(*) into n from AFD_PUR_AWARDS where rfq_id = r.rfq_id and award_status = 'PO_CREATED';
    if n > 0 or r.doc_status = 'CANCELLED' then AFD_CORE.fail('This RFQ already has orders or is cancelled.'); end if;
    update AFD_PUR_AWARDS set award_status = 'CANCELLED' where rfq_id = r.rfq_id and award_status = 'AWARDED';
    release_sources(r);
    set_status(r, 'CANCELLED', 'CANCELLED', p_reason);
  end;

  function quote_create(p_rfq_id in number, p_supplier_id in number, p_quote_date in date, p_currency in varchar2,
                        p_valid_until in date default null, p_supplier_ref in varchar2 default null) return number is
    r AFD_PUR_RFQS%rowtype := lock_rfq(p_rfq_id); n pls_integer; l_id number;
  begin
    if r.doc_status <> 'ISSUED' then AFD_CORE.fail('Quotations can be recorded only while the RFQ is issued.'); end if;
    select count(*) into n from AFD_PUR_RFQ_SUPPLIERS where rfq_id = r.rfq_id and supplier_id = p_supplier_id;
    if n = 0 then AFD_CORE.fail('This supplier was not invited to the RFQ.', -20100); end if;
    if p_valid_until is not null and p_valid_until < p_quote_date then AFD_CORE.fail('The validity date is before the quotation date.'); end if;
    declare sup AFD_PUR_SUPPLIERS%rowtype;
    begin
      select * into sup from AFD_PUR_SUPPLIERS where supplier_id = p_supplier_id;
      insert into AFD_PUR_QUOTATIONS (company_id, rfq_id, supplier_id, supplier_quote_ref, quote_date, valid_until, currency_code, exchange_rate,
                                      payment_term_id, incoterm_code)
      values (r.company_id, r.rfq_id, p_supplier_id, p_supplier_ref, p_quote_date, p_valid_until, p_currency,
              AFD_CORE.fx_rate(r.company_id, p_currency, r.currency_code, p_quote_date), sup.payment_term_id, sup.incoterm_code)
      returning quote_id into l_id;
    end;
    update AFD_PUR_RFQ_SUPPLIERS set response_status = 'RESPONDED' where rfq_id = r.rfq_id and supplier_id = p_supplier_id;
    return l_id;
  exception when dup_val_on_index then AFD_CORE.fail('A quotation from this supplier is already recorded for the RFQ.', -20101);
  end;

  procedure quote_recalc(p_quote_id in number) is
  begin
    update AFD_PUR_QUOTATIONS q
       set total_amount = (select nvl(sum(line_amount), 0) from AFD_PUR_QUOTE_LINES l where l.quote_id = q.quote_id),
           total_amount_base = round((select nvl(sum(line_amount), 0) from AFD_PUR_QUOTE_LINES l where l.quote_id = q.quote_id) * exchange_rate, 4)
     where quote_id = p_quote_id;
  end;

  procedure quote_line(p_quote_id in number, p_rfq_line_id in number, p_unit_price in number,
                       p_qty in number default null, p_discount_pct in number default 0, p_tax_id in number default null,
                       p_lead_days in number default null) is
    q AFD_PUR_QUOTATIONS%rowtype; rl AFD_PUR_RFQ_LINES%rowtype; r AFD_PUR_RFQS%rowtype;
  begin
    select * into q from AFD_PUR_QUOTATIONS where quote_id = p_quote_id for update;
    r := lock_rfq(q.rfq_id);
    if r.doc_status <> 'ISSUED' or q.quote_status <> 'RECEIVED' then AFD_CORE.fail('This quotation can no longer be changed.'); end if;
    select * into rl from AFD_PUR_RFQ_LINES where rfq_line_id = p_rfq_line_id and rfq_id = q.rfq_id;
    if p_tax_id is not null then declare x number := AFD_CORE.tax_rate(q.company_id, p_tax_id, q.quote_date); begin null; end; end if;
    merge into AFD_PUR_QUOTE_LINES t using (select p_quote_id qid, p_rfq_line_id rid from dual) s
       on (t.quote_id = s.qid and t.rfq_line_id = s.rid)
     when matched then update set unit_price = p_unit_price, quantity = nvl(p_qty, rl.quantity), discount_pct = nvl(p_discount_pct, 0),
                                  tax_id = p_tax_id, lead_time_days = p_lead_days
     when not matched then insert (quote_id, company_id, rfq_line_id, quantity, unit_price, discount_pct, tax_id, lead_time_days)
                           values (p_quote_id, q.company_id, p_rfq_line_id, nvl(p_qty, rl.quantity), p_unit_price, nvl(p_discount_pct, 0), p_tax_id, p_lead_days);
    quote_recalc(p_quote_id);
  exception when no_data_found then AFD_CORE.fail('The line does not belong to this RFQ.');
  end;

  procedure quote_score(p_quote_id in number, p_criterion_id in number, p_score in number, p_remarks in varchar2 default null) is
    q AFD_PUR_QUOTATIONS%rowtype; c AFD_PUR_RFQ_CRITERIA%rowtype;
  begin
    select * into q from AFD_PUR_QUOTATIONS where quote_id = p_quote_id;
    AFD_CORE.assert_any(q.company_id, 'BUYER,INSPECTOR');
    select * into c from AFD_PUR_RFQ_CRITERIA where criterion_id = p_criterion_id and rfq_id = q.rfq_id;
    if p_score < 0 or p_score > c.max_score then AFD_CORE.fail('Score must be between 0 and ' || c.max_score || '.'); end if;
    if q.quote_status not in ('RECEIVED','UNDER_EVALUATION') then AFD_CORE.fail('This quotation is no longer under evaluation.'); end if;
    merge into AFD_PUR_QUOTE_SCORES t using (select p_quote_id qid, p_criterion_id cid, AFD_CORE.app_user ev from dual) s
       on (t.quote_id = s.qid and t.criterion_id = s.cid and t.evaluator = s.ev)
     when matched then update set score = p_score, remarks = p_remarks
     when not matched then insert (quote_id, company_id, criterion_id, score, evaluator, remarks)
                           values (p_quote_id, q.company_id, p_criterion_id, p_score, s.ev, p_remarks);
  exception when no_data_found then AFD_CORE.fail('The criterion does not belong to this RFQ.');
  end;

  procedure quote_withdraw(p_quote_id in number, p_reason in varchar2) is
    q AFD_PUR_QUOTATIONS%rowtype;
  begin
    select * into q from AFD_PUR_QUOTATIONS where quote_id = p_quote_id for update;
    AFD_CORE.assert_access(q.company_id, 'BUYER');
    if q.quote_status in ('AWARDED','PARTIALLY_AWARDED') then AFD_CORE.fail('An awarded quotation cannot be withdrawn; cancel the award first.'); end if;
    update AFD_PUR_QUOTATIONS set quote_status = 'WITHDRAWN' where quote_id = p_quote_id;
    AFD_CORE.history(q.company_id, c_rfq, q.rfq_id, null, 'QUOTE_WITHDRAWN', null, null, p_reason);
  end;

  procedure rfq_evaluate(p_rfq_id in number) is
    r AFD_PUR_RFQS%rowtype := lock_rfq(p_rfq_id); l_min number; n pls_integer; l_lines pls_integer;
  begin
    if r.doc_status not in ('CLOSED','EVALUATED') then AFD_CORE.fail('Close the RFQ before evaluating quotations.'); end if;
    select count(*) into l_lines from AFD_PUR_RFQ_LINES where rfq_id = r.rfq_id;
    for q in (select quote_id from AFD_PUR_QUOTATIONS where rfq_id = r.rfq_id and quote_status not in ('WITHDRAWN')) loop
      quote_recalc(q.quote_id);
    end loop;
    -- Technical score: weighted average of evaluators' scores, normalised to 0..100.
    update AFD_PUR_QUOTATIONS q set technical_score = (
      select round(sum(c.weight_pct * nvl((select avg(sc.score) from AFD_PUR_QUOTE_SCORES sc
                                             where sc.quote_id = q.quote_id and sc.criterion_id = c.criterion_id), 0) / c.max_score), 2)
        from AFD_PUR_RFQ_CRITERIA c
       where c.rfq_id = q.rfq_id and c.criterion_type = 'TECHNICAL')
     where rfq_id = r.rfq_id and quote_status not in ('WITHDRAWN');
    -- Commercial score compares complete quotations on total value in RFQ currency.
    select min(total_amount_base) into l_min from AFD_PUR_QUOTATIONS q
     where rfq_id = r.rfq_id and quote_status not in ('WITHDRAWN') and total_amount_base > 0
       and (select count(*) from AFD_PUR_QUOTE_LINES l where l.quote_id = q.quote_id) = l_lines;
    update AFD_PUR_QUOTATIONS q
       set commercial_score = case when l_min is not null and total_amount_base > 0
                                    and (select count(*) from AFD_PUR_QUOTE_LINES l where l.quote_id = q.quote_id) = l_lines
                                   then round(l_min / total_amount_base * 100, 2) end,
           quote_status = case when r.evaluation_method = 'WEIGHTED' and r.technical_weight > 0
                                    and nvl(technical_score, 0) < r.min_technical_score then 'TECH_REJECTED' else 'UNDER_EVALUATION' end
     where rfq_id = r.rfq_id and quote_status not in ('WITHDRAWN','AWARDED','PARTIALLY_AWARDED');
    update AFD_PUR_QUOTATIONS
       set weighted_score = case when r.evaluation_method = 'WEIGHTED'
                                 then round(nvl(technical_score, 0) * r.technical_weight / 100 + nvl(commercial_score, 0) * r.commercial_weight / 100, 2)
                                 else commercial_score end
     where rfq_id = r.rfq_id and quote_status not in ('WITHDRAWN');
    merge into AFD_PUR_QUOTATIONS t using (
      select quote_id, rank() over (order by weighted_score desc nulls last, total_amount_base) rk
        from AFD_PUR_QUOTATIONS where rfq_id = r.rfq_id and quote_status not in ('WITHDRAWN','TECH_REJECTED')) s
       on (t.quote_id = s.quote_id) when matched then update set rank_no = s.rk;
    select count(*) into n from AFD_PUR_QUOTATIONS where rfq_id = r.rfq_id and quote_status = 'UNDER_EVALUATION';
    if n = 0 then AFD_CORE.fail('No eligible quotation to evaluate.'); end if;
    if r.doc_status <> 'EVALUATED' then set_status(r, 'EVALUATED', 'EVALUATED', n || ' eligible quotation(s)'); end if;
  end;

  procedure award_line(p_rfq_line_id in number, p_quote_line_id in number, p_qty in number, p_justification in varchar2 default null) is
    rl AFD_PUR_RFQ_LINES%rowtype; r AFD_PUR_RFQS%rowtype; ql AFD_PUR_QUOTE_LINES%rowtype; q AFD_PUR_QUOTATIONS%rowtype;
    l_awarded number; l_best number; l_rank number;
  begin
    select * into rl from AFD_PUR_RFQ_LINES where rfq_line_id = p_rfq_line_id;
    r := lock_rfq(rl.rfq_id);
    if r.doc_status <> 'EVALUATED' then AFD_CORE.fail('Evaluate the quotations before awarding.'); end if;
    select * into ql from AFD_PUR_QUOTE_LINES where quote_line_id = p_quote_line_id and rfq_line_id = p_rfq_line_id;
    select * into q from AFD_PUR_QUOTATIONS where quote_id = ql.quote_id;
    if q.quote_status not in ('UNDER_EVALUATION','AWARDED','PARTIALLY_AWARDED') then AFD_CORE.fail('This quotation is not eligible for award.'); end if;
    if q.valid_until is not null and q.valid_until < trunc(sysdate) then AFD_CORE.fail('The quotation validity has expired.'); end if;
    AFD_PUR.assert_supplier_usable(r.company_id, q.supplier_id);
    select nvl(sum(awarded_qty), 0) into l_awarded from AFD_PUR_AWARDS where rfq_line_id = p_rfq_line_id and award_status <> 'CANCELLED';
    if p_qty <= 0 or l_awarded + p_qty > rl.quantity then AFD_CORE.fail('Only ' || (rl.quantity - l_awarded) || ' remain to be awarded on this line.'); end if;
    if p_qty > ql.quantity then AFD_CORE.fail('The supplier quoted only ' || ql.quantity || '.'); end if;
    -- Awarding away from the best evaluated offer needs a written justification.
    select min(l.line_amount / l.quantity * x.exchange_rate) into l_best
      from AFD_PUR_QUOTE_LINES l join AFD_PUR_QUOTATIONS x on x.quote_id = l.quote_id
     where l.rfq_line_id = p_rfq_line_id and x.quote_status in ('UNDER_EVALUATION','AWARDED','PARTIALLY_AWARDED');
    l_rank := q.rank_no;
    if (r.evaluation_method = 'LOWEST_PRICE' and ql.line_amount / ql.quantity * q.exchange_rate > l_best)
       or (r.evaluation_method = 'WEIGHTED' and nvl(l_rank, 99) > 1) then
      if trim(p_justification) is null then
        AFD_CORE.fail('Enter a justification: this is not the best evaluated offer for the line.');
      end if;
    end if;
    insert into AFD_PUR_AWARDS (company_id, rfq_id, rfq_line_id, quote_line_id, supplier_id, awarded_qty, unit_price, justification)
    values (r.company_id, r.rfq_id, p_rfq_line_id, p_quote_line_id, q.supplier_id, p_qty,
            round(ql.unit_price * (1 - ql.discount_pct / 100), 6), p_justification);
    update AFD_PUR_QUOTE_LINES set awarded_qty = awarded_qty + p_qty where quote_line_id = p_quote_line_id;
    AFD_CORE.history(r.company_id, c_rfq, r.rfq_id, r.rfq_no, 'LINE_AWARDED', null, null,
                     'Line ' || rl.line_no || ': ' || p_qty || ' to supplier ' || q.supplier_id || nvl2(p_justification, ' (' || p_justification || ')', ''));
  exception when no_data_found then AFD_CORE.fail('The quotation line does not belong to this RFQ line.');
  end;

  procedure award_best(p_rfq_id in number) is
    r AFD_PUR_RFQS%rowtype := lock_rfq(p_rfq_id); l_rem number;
  begin
    for rl in (select * from AFD_PUR_RFQ_LINES where rfq_id = r.rfq_id order by line_no) loop
      select rl.quantity - nvl(sum(awarded_qty), 0) into l_rem from AFD_PUR_AWARDS where rfq_line_id = rl.rfq_line_id and award_status <> 'CANCELLED';
      if l_rem > 0 then
        for b in (select l.quote_line_id, l.quantity from AFD_PUR_QUOTE_LINES l join AFD_PUR_QUOTATIONS q on q.quote_id = l.quote_id
                   where l.rfq_line_id = rl.rfq_line_id and q.quote_status in ('UNDER_EVALUATION','AWARDED','PARTIALLY_AWARDED')
                     and (q.valid_until is null or q.valid_until >= trunc(sysdate))
                   order by case when r.evaluation_method = 'WEIGHTED' then q.rank_no end nulls last,
                            l.line_amount / l.quantity * q.exchange_rate
                   fetch first 1 row only) loop
          award_line(rl.rfq_line_id, b.quote_line_id, least(l_rem, b.quantity), null);
        end loop;
      end if;
    end loop;
    rfq_finalize_award(p_rfq_id);
  end;

  procedure award_cancel(p_award_id in number, p_reason in varchar2) is
    a AFD_PUR_AWARDS%rowtype; r AFD_PUR_RFQS%rowtype;
  begin
    select * into a from AFD_PUR_AWARDS where award_id = p_award_id for update;
    r := lock_rfq(a.rfq_id);
    if a.award_status <> 'AWARDED' then AFD_CORE.fail('Only an award without a purchase order can be cancelled.'); end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter a reason.'); end if;
    update AFD_PUR_AWARDS set award_status = 'CANCELLED' where award_id = p_award_id;
    update AFD_PUR_QUOTE_LINES set awarded_qty = awarded_qty - a.awarded_qty where quote_line_id = a.quote_line_id;
    if r.doc_status = 'AWARDED' then set_status(r, 'EVALUATED', 'AWARD_CANCELLED', p_reason);
    else AFD_CORE.history(r.company_id, c_rfq, r.rfq_id, r.rfq_no, 'AWARD_CANCELLED', null, null, p_reason); end if;
  end;

  procedure rfq_finalize_award(p_rfq_id in number) is
    r AFD_PUR_RFQS%rowtype := lock_rfq(p_rfq_id); n pls_integer;
  begin
    select count(*) into n from AFD_PUR_AWARDS where rfq_id = r.rfq_id and award_status <> 'CANCELLED';
    if n = 0 then AFD_CORE.fail('Nothing has been awarded.'); end if;
    update AFD_PUR_QUOTATIONS q set quote_status = case
        when (select nvl(sum(awarded_qty), 0) from AFD_PUR_QUOTE_LINES l where l.quote_id = q.quote_id) = 0 then 'NOT_AWARDED'
        when (select count(*) from AFD_PUR_QUOTE_LINES l where l.quote_id = q.quote_id and l.awarded_qty < l.quantity) = 0 then 'AWARDED'
        else 'PARTIALLY_AWARDED' end
     where rfq_id = r.rfq_id and quote_status in ('UNDER_EVALUATION','AWARDED','PARTIALLY_AWARDED');
    if r.doc_status <> 'AWARDED' then set_status(r, 'AWARDED', 'AWARDED'); end if;
  end;

  function po_from_awards(p_rfq_id in number, p_supplier_id in number) return number is
    r AFD_PUR_RFQS%rowtype := lock_rfq(p_rfq_id); l_po number; l_line number; n pls_integer := 0; q AFD_PUR_QUOTATIONS%rowtype;
    l_left number;
  begin
    if r.doc_status <> 'AWARDED' then AFD_CORE.fail('Finalize the award before creating orders.'); end if;
    AFD_PUR.assert_supplier_usable(r.company_id, p_supplier_id);
    begin
      select * into q from AFD_PUR_QUOTATIONS where rfq_id = r.rfq_id and supplier_id = p_supplier_id;
    exception when no_data_found then AFD_CORE.fail('The supplier has no quotation on this RFQ.');
    end;
    declare sup AFD_PUR_SUPPLIERS%rowtype; l_ctry varchar2(2);
    begin
      select * into sup from AFD_PUR_SUPPLIERS where supplier_id = p_supplier_id;
      select country_code into l_ctry from AFD_SAAS_COMPANIES where company_id = r.company_id;
      insert into AFD_PUR_ORDERS (company_id, supplier_id, rfq_id, currency_code, exchange_rate, payment_term_id, incoterm_code, buyer, po_type, is_import)
      values (r.company_id, p_supplier_id, r.rfq_id, q.currency_code,
              AFD_CORE.fx_rate(r.company_id, q.currency_code, AFD_CORE.base_currency(r.company_id), trunc(sysdate)),
              q.payment_term_id, nvl(q.incoterm_code, r.incoterm_code), AFD_CORE.app_user,
              case when sup.supplier_type = 'SERVICES' then 'SERVICE' else 'STANDARD' end,
              case when sup.country_code <> l_ctry then 'Y' else 'N' end)
      returning po_id into l_po;
    end;
    for a in (select a.*, rl.item_id, rl.description, rl.unit_id, rl.need_by_date, ql.tax_id
                from AFD_PUR_AWARDS a join AFD_PUR_RFQ_LINES rl on rl.rfq_line_id = a.rfq_line_id
                join AFD_PUR_QUOTE_LINES ql on ql.quote_line_id = a.quote_line_id
               where a.rfq_id = r.rfq_id and a.supplier_id = p_supplier_id and a.award_status = 'AWARDED' and a.po_line_id is null
               order by rl.line_no for update of a.po_line_id) loop
      n := n + 1;
      insert into AFD_PUR_ORDER_LINES (po_id, company_id, line_no, item_id, description, unit_id, quantity, unit_price, tax_id,
                                       need_by_date, quote_line_id, inspection_required)
      values (l_po, r.company_id, n * 10, a.item_id, a.description, a.unit_id, a.awarded_qty, a.unit_price, a.tax_id, a.need_by_date,
              a.quote_line_id, nvl((select inspection_required from AFD_ITEMS where item_id = a.item_id), 'N'))
      returning po_line_id into l_line;
      update AFD_PUR_AWARDS set po_line_id = l_line where award_id = a.award_id;
      -- Carry requisition sources across, first come first served, up to the awarded quantity.
      l_left := a.awarded_qty;
      for s in (select s.req_line_id, least(rl.quantity - rl.ordered_qty, s.quantity) open_qty
                  from AFD_PUR_LINE_SOURCES s join AFD_PUR_REQ_LINES rl on rl.req_line_id = s.req_line_id
                 where s.target_doc_type = 'RFQ' and s.target_line_id = a.rfq_line_id and s.status = 'ACTIVE'
                 order by s.source_id) loop
        exit when l_left <= 0;
        if s.open_qty > 0 then
          AFD_PUR.po_add_source(l_line, s.req_line_id, least(s.open_qty, l_left));
          l_left := l_left - least(s.open_qty, l_left);
        end if;
      end loop;
      -- Cost objects follow the first requisition line.
      update AFD_PUR_ORDER_LINES pl set (cost_center_id, project_id, account_ref_id, warehouse_id) = (
          select nvl(rl.cost_center_id, r.cost_center_id), nvl(rl.project_id, r.project_id), rl.account_ref_id,
                 nvl(rl.warehouse_id, pl.warehouse_id)
            from AFD_PUR_LINE_SOURCES s join AFD_PUR_REQ_LINES rl on rl.req_line_id = s.req_line_id
            join AFD_PUR_REQUISITIONS r on r.req_id = rl.req_id
           where s.target_doc_type = 'PO' and s.target_line_id = pl.po_line_id and s.status = 'ACTIVE'
           order by s.source_id fetch first 1 row only)
       where po_line_id = l_line and exists (select 1 from AFD_PUR_LINE_SOURCES s where s.target_doc_type = 'PO' and s.target_line_id = l_line);
    end loop;
    if n = 0 then AFD_CORE.fail('No open award for this supplier.'); end if;
    AFD_PUR.po_recalc(l_po);
    for p in (select po_no from AFD_PUR_ORDERS where po_id = l_po) loop
      AFD_CORE.history(r.company_id, AFD_PUR.c_po, l_po, p.po_no, 'CREATED_FROM_AWARD', null, 'DRAFT', 'RFQ ' || r.rfq_no);
    end loop;
    return l_po;
  end;
end AFD_PUR_SRC;
/
