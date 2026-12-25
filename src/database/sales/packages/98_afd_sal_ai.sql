-- Read-only Sales tools for the AI assistant interface (AFD_AI). Every tool reads the Sales views, which apply the
-- company, role and representative restrictions of the current user; no tool writes, posts or sends anything.
-- The assistant provider stays NOT_CONNECTED: no model is called and nothing leaves the database.
create or replace package AFD_SAL_AI authid definer as
  function run(p_tool in varchar2, p_company_id in number, p_args in clob, p_max in pls_integer) return clob;
end AFD_SAL_AI;
/
create or replace package body AFD_SAL_AI as

  function arg_num(p_args in clob, p_name in varchar2) return number is
  begin
    return json_value(p_args, '$."' || p_name || '"' returning number null on error);
  end;

  function arg_str(p_args in clob, p_name in varchar2) return varchar2 is
  begin
    return json_value(p_args, '$."' || p_name || '"' returning varchar2(80) null on error);
  end;

  procedure only_keys(p_args in clob, p_allowed in varchar2) is
    k json_key_list := json_object_t.parse(nvl(p_args, '{}')).get_keys;
  begin
    for i in 1 .. k.count loop
      if instr(',' || p_allowed || ',', ',' || k(i) || ',') = 0 then
        raise_application_error(-20000, 'Unknown argument: ' || substr(k(i), 1, 40) || '.');
      end if;
    end loop;
  end;

  function req(p_args in clob, p_name in varchar2) return number is
    l number := arg_num(p_args, p_name);
  begin
    if l is null then raise_application_error(-20000, p_name || ' is required.'); end if;
    return l;
  end;

  function month_arg(p_args in clob) return date is
    l varchar2(80) := arg_str(p_args, 'month');
  begin
    if l is null then return trunc(sysdate, 'MM'); end if;
    if not regexp_like(l, '^[0-9]{4}-[0-9]{2}$') then raise_application_error(-20000, 'month must be YYYY-MM.'); end if;
    return to_date(l || '-01', 'YYYY-MM-DD');
  end;

  function nz(l in clob) return clob is begin return nvl(l, to_clob('[]')); end;

  procedure visible_customer(p_company_id in number, p_customer_id in number) is
    n pls_integer;
  begin
    select count(*) into n from AFD_SAL_CUSTOMERS_V where customer_id = p_customer_id and company_id = p_company_id;
    if n = 0 then raise_application_error(-20100, 'The customer is not available to you.'); end if;
  end;

  function run(p_tool in varchar2, p_company_id in number, p_args in clob, p_max in pls_integer) return clob is
    l clob; l_id number; l_n number; m date; l_unit number; l_cur varchar2(3);
  begin
    if not AFD_SAL.has_cap(p_company_id, 'VIEWER') then
      raise_application_error(-20100, 'You do not have Sales access to this company.');
    end if;
    case p_tool
    when 'SAL_CUSTOMER_SUMMARY' then
      only_keys(p_args, 'customer_id'); l_id := req(p_args, 'customer_id'); visible_customer(p_company_id, l_id);
      select json_object('customer' value c.customer_label, 'type' value c.customer_type, 'status' value c.lifecycle_status,
               'gstin' value c.gstin, 'state' value c.state_code, 'currency' value c.currency_code, 'representative' value c.rep_name,
               'territory' value c.territory_name, 'credit_limit_base' value r.credit_limit_base, 'exposure_base' value r.exposure_base,
               'available_base' value r.available_base,
               'revenue_12m_base' value (select nvl(sum(amount_base), 0) from AFD_SAL_REVENUE_V v where v.customer_id = c.customer_id
                                            and v.doc_date >= add_months(trunc(sysdate), -12)),
               'open_orders' value (select count(*) from AFD_SAL_ORDERS_V o where o.customer_id = c.customer_id
                                       and o.doc_status in ('CONFIRMED','PARTIALLY_DISPATCHED')),
               'note' value 'Exposure counts invoices as unpaid; payments are not recorded in Sales.' returning clob)
        into l from AFD_SAL_CUSTOMERS_V c join AFD_SAL_CREDIT_V r on r.customer_id = c.customer_id where c.customer_id = l_id;
    when 'SAL_OPEN_ORDERS' then
      only_keys(p_args, 'customer_id'); l_id := arg_num(p_args, 'customer_id');
      if l_id is not null then visible_customer(p_company_id, l_id); end if;
      select json_arrayagg(json_object('order' value order_no, 'date' value to_char(order_date, 'YYYY-MM-DD'), 'customer' value customer_label,
                'status' value doc_status, 'credit' value credit_status, 'total' value total_amount, 'currency' value currency_code,
                'ordered_qty' value ordered_qty, 'dispatched_qty' value dispatched_qty, 'invoiced_qty' value invoiced_qty)
                order by order_date returning clob)
        into l from (select * from AFD_SAL_ORDERS_V where company_id = p_company_id and (l_id is null or customer_id = l_id)
                        and doc_status in ('SUBMITTED','APPROVED','CONFIRMED','PARTIALLY_DISPATCHED') order by order_date)
       where rownum <= p_max;
    when 'SAL_BACKLOG' then
      only_keys(p_args, null);
      select json_arrayagg(json_object('order' value order_no, 'line' value line_no, 'customer' value customer_label, 'item' value item_label,
                'open' value open_qty, 'reserved' value reserved_qty, 'backorder' value backorder_qty, 'unit' value unit_code,
                'warehouse' value warehouse_code, 'free_stock_base' value free_base_qty,
                'requested' value to_char(requested_date, 'YYYY-MM-DD')) order by requested_date nulls last returning clob)
        into l from (select * from AFD_SAL_BACKLOG_V where company_id = p_company_id order by requested_date nulls last) where rownum <= p_max;
    when 'SAL_FORECAST' then
      only_keys(p_args, 'month'); m := month_arg(p_args);
      l := AFD_SAL_COM.forecast_json(p_company_id, m);
    when 'SAL_REVENUE_BY_REP' then
      only_keys(p_args, 'month'); m := month_arg(p_args);
      select json_arrayagg(json_object('representative' value nvl(r.rep_name, 'Unassigned'), 'net_revenue_base' value v.rev,
                'gross_margin_base' value v.margin) order by v.rev desc returning clob)
        into l from (select rep_id, sum(amount_base) rev, sum(amount_base - nvl(cogs_value_base, 0)) margin from AFD_SAL_REVENUE_V
                      where company_id = p_company_id and doc_date >= m and doc_date < add_months(m, 1) group by rep_id) v
        left join AFD_SAL_REPS r on r.rep_id = v.rep_id
       where rownum <= p_max;
    when 'SAL_TOP_CUSTOMERS' then
      only_keys(p_args, 'months'); l_n := nvl(arg_num(p_args, 'months'), 12);
      if l_n not between 1 and 36 then raise_application_error(-20000, 'months must be between 1 and 36.'); end if;
      select json_arrayagg(json_object('customer' value c.customer_label, 'net_revenue_base' value v.rev) order by v.rev desc returning clob)
        into l from (select * from (select customer_id, sum(amount_base) rev from AFD_SAL_REVENUE_V
                                     where company_id = p_company_id and doc_date >= add_months(trunc(sysdate), -l_n)
                                     group by customer_id order by 2 desc) where rownum <= p_max) v
        join AFD_SAL_CUSTOMERS_V c on c.customer_id = v.customer_id;
    when 'SAL_TOP_ITEMS' then
      only_keys(p_args, 'months'); l_n := nvl(arg_num(p_args, 'months'), 12);
      if l_n not between 1 and 36 then raise_application_error(-20000, 'months must be between 1 and 36.'); end if;
      select json_arrayagg(json_object('item' value i.item_code || ' - ' || i.item_name, 'quantity' value v.qty, 'net_revenue_base' value v.rev,
                'gross_margin_base' value v.margin) order by v.rev desc returning clob)
        into l from (select * from (select item_id, sum(quantity) qty, sum(amount_base) rev, sum(amount_base - nvl(cogs_value_base, 0)) margin
                                      from AFD_SAL_REVENUE_V where company_id = p_company_id and doc_date >= add_months(trunc(sysdate), -l_n)
                                     group by item_id order by 3 desc) where rownum <= p_max) v
        join AFD_ITEMS i on i.item_id = v.item_id;
    when 'SAL_EXPOSURE_AGEING' then
      only_keys(p_args, null);
      select json_arrayagg(json_object('customer' value customer_label, 'bucket' value ageing_bucket, 'invoiced_open_base' value amt,
                'invoices' value cnt) order by customer_label, ageing_bucket returning clob)
        into l from (select customer_label, ageing_bucket, sum(open_invoiced_base) amt, count(*) cnt from AFD_SAL_EXPOSURE_AGEING_V
                      where company_id = p_company_id group by customer_label, ageing_bucket order by customer_label) where rownum <= p_max;
    when 'SAL_PRICE_CHECK' then
      only_keys(p_args, 'customer_id,item_id,unit_id,quantity'); l_id := req(p_args, 'customer_id'); visible_customer(p_company_id, l_id);
      l_n := req(p_args, 'item_id');
      l_unit := arg_num(p_args, 'unit_id');
      select nvl(l_unit, nvl(i.sales_unit_id, i.base_unit_id)), c.currency_code into l_unit, l_cur
        from AFD_ITEMS i, AFD_SAL_CUSTOMERS c where i.item_id = l_n and i.company_id = p_company_id and c.customer_id = l_id;
      l := AFD_SAL_PRICE.quote_price_json(p_company_id, l_id, l_n, l_unit, nvl(arg_num(p_args, 'quantity'), 1), l_cur);
    when 'SAL_PENDING_APPROVALS' then
      only_keys(p_args, null);
      select json_arrayagg(json_object('document' value doc_label || ' ' || doc_no, 'level' value level_name, 'amount' value amount,
                'currency' value currency_code, 'requested_by' value requested_by, 'overdue' value overdue, 'you_can_act' value can_act)
                order by created_at returning clob)
        into l from (select * from AFD_SAL_APPROVALS_V where company_id = p_company_id order by created_at) where rownum <= p_max;
    when 'SAL_GST_SUMMARY' then
      only_keys(p_args, 'month'); m := month_arg(p_args);
      select json_arrayagg(json_object('kind' value doc_kind, 'supply' value supply_type, 'hsn_sac' value hsn_sac_code, 'rate' value tax_rate,
                'taxable' value round(taxable_amount, 2), 'cgst' value round(cgst_amount, 2), 'sgst' value round(sgst_amount, 2),
                'igst' value round(igst_amount, 2), 'cess' value round(cess_amount, 2)) order by doc_kind, hsn_sac_code returning clob)
        into l from (select * from AFD_SAL_GST_SUMMARY_V where company_id = p_company_id and period_month = m order by doc_kind, hsn_sac_code)
       where rownum <= p_max;
    when 'SAL_RETURNS_SUMMARY' then
      only_keys(p_args, null);
      select json_arrayagg(json_object('return' value return_no, 'customer' value customer_label, 'reason' value reason_code,
                'status' value doc_status, 'returned' value return_qty, 'received' value received_qty) order by return_id desc returning clob)
        into l from (select * from AFD_SAL_RETURNS_V where company_id = p_company_id order by return_id desc) where rownum <= p_max;
    else
      raise_application_error(-20000, 'Unknown Sales tool.');
    end case;
    return nz(l);
  end;
end AFD_SAL_AI;
/
