-- Purchase read-only tools for the AI assistant interface (AFD_AI). Called only through AFD_AI.invoke,
-- which has already checked the tool's capability for the company. Every query is also restricted to
-- the caller's companies through the Purchase views, and to the requested company.
-- Bank details, contact details and attachments are never returned.
create or replace package AFD_PUR_AI authid definer as
  function run(p_tool in varchar2, p_company_id in number, p_args in clob, p_max in pls_integer) return clob;
end AFD_PUR_AI;
/
create or replace package body AFD_PUR_AI as

  function arg_num(p_args in clob, p_name in varchar2) return number is
  begin
    return json_value(p_args, '$."' || p_name || '"' returning number null on error);
  end;

  function arg_str(p_args in clob, p_name in varchar2) return varchar2 is
  begin
    return json_value(p_args, '$."' || p_name || '"' returning varchar2(60) null on error);
  end;

  procedure only_keys(p_args in clob, p_allowed in varchar2) is
    k json_key_list := json_object_t.parse(p_args).get_keys;
  begin
    for i in 1 .. k.count loop
      if instr(',' || p_allowed || ',', ',' || k(i) || ',') = 0 then
        raise_application_error(-20000, 'Unknown argument: ' || substr(k(i), 1, 40) || '.');
      end if;
    end loop;
  end;

  function open_approvals(p_company_id in number, p_max in pls_integer) return clob is
    l clob;
  begin
    select json_arrayagg(json_object('doc_type' value doc_type, 'doc_no' value doc_no, 'level' value level_name,
                                     'amount' value amount, 'currency' value currency_code, 'requested_by' value requested_by,
                                     'due_at' value to_char(due_at, 'YYYY-MM-DD"T"HH24:MI'), 'overdue' value overdue)
                         order by due_at nulls last returning clob)
      into l
      from (select * from AFD_APPROVAL_INBOX_V where company_id = p_company_id and status = 'PENDING' order by due_at nulls last)
     where rownum <= p_max;
    return nvl(l, to_clob('[]'));
  end;

  function document_summary(p_company_id in number, p_args in clob) return clob is
    d AFD_PRINT.t_doc;
    a json_array_t := json_array_t();
    o json_object_t;
    k varchar2(60);
  begin
    if arg_str(p_args, 'doc_type') is null or arg_num(p_args, 'doc_id') is null then
      raise_application_error(-20000, 'doc_type and doc_id are required.');
    end if;
    d := AFD_PUR_PRINT.document(upper(arg_str(p_args, 'doc_type')), arg_num(p_args, 'doc_id'));
    if d.company_id <> p_company_id then
      raise_application_error(-20100, 'The document is not in the requested company.');
    end if;
    o := json_object_t(); o.put('part', 'header'); o.put('title', d.title); o.put('doc_no', d.doc_no); a.append(o);
    for i in 1 .. d.fields.count loop
      o := json_object_t(); o.put('part', 'field'); o.put('key', d.fields(i).k); o.put('label', d.fields(i).label);
      o.put('value', d.fields(i).v); a.append(o);
    end loop;
    for r in 1 .. d.rows.count loop
      o := json_object_t(); o.put('part', 'line');
      for c in 1 .. d.cols.count loop
        k := d.cols(c).k;
        if d.rows(r).exists(k) then o.put(k, d.rows(r)(k)); end if;
      end loop;
      a.append(o);
    end loop;
    return a.to_clob;
  end;

  function supplier_overview(p_company_id in number, p_args in clob) return clob is
    l clob;
    l_id number := arg_num(p_args, 'supplier_id');
  begin
    if l_id is null then raise_application_error(-20000, 'supplier_id is required.'); end if;
    select json_arrayagg(json_object('supplier_code' value s.supplier_code, 'legal_name' value s.legal_name,
                                     'supplier_type' value s.supplier_type, 'country' value s.country_code,
                                     'currency' value s.currency_code, 'lifecycle_status' value s.lifecycle_status,
                                     'risk_rating' value s.risk_rating,
                                     'open_orders' value (select count(*) from AFD_PUR_PO_V o where o.supplier_id = s.supplier_id
                                                           and o.doc_status in ('APPROVED','ISSUED')),
                                     'open_order_value_base' value (select nvl(sum(o.total_amount_base), 0) from AFD_PUR_PO_V o
                                                                     where o.supplier_id = s.supplier_id and o.doc_status in ('APPROVED','ISSUED')),
                                     'base_currency' value (select base_currency from AFD_SAAS_COMPANIES c where c.company_id = s.company_id))
                         returning clob)
      into l
      from AFD_PUR_SUPPLIERS s
     where s.supplier_id = l_id and s.company_id = p_company_id
       and s.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V);
    if l is null then raise_application_error(-20100, 'The supplier was not found in the requested company.'); end if;
    return l;
  end;

  function spend_summary(p_company_id in number, p_args in clob, p_max in pls_integer) return clob is
    l_days number := nvl(arg_num(p_args, 'days'), 90);
    l clob;
  begin
    if l_days not between 1 and 730 or l_days <> trunc(l_days) then raise_application_error(-20000, 'days must be a whole number from 1 to 730.'); end if;
    select json_arrayagg(json_object('supplier_code' value supplier_code, 'supplier_name' value supplier_name, 'orders' value n,
                                     'value_base' value v, 'base_currency' value bc) order by v desc returning clob)
      into l
      from (select o.supplier_code, o.supplier_name, count(*) n, sum(o.total_amount_base) v,
                   max((select base_currency from AFD_SAAS_COMPANIES c where c.company_id = o.company_id)) bc
              from AFD_PUR_PO_V o
             where o.company_id = p_company_id and o.doc_status in ('ISSUED','CLOSED') and o.po_date >= trunc(sysdate) - l_days
             group by o.supplier_code, o.supplier_name
             order by v desc fetch first p_max rows only);
    return nvl(l, to_clob('[]'));
  end;

  function overdue_deliveries(p_company_id in number, p_max in pls_integer) return clob is
    l clob;
  begin
    select json_arrayagg(json_object('po_no' value po_no, 'supplier_name' value supplier_name, 'line_no' value line_no,
                                     'item' value item_name, 'due_date' value to_char(due_date, 'YYYY-MM-DD'),
                                     'open_qty' value open_qty, 'days_late' value cast(trunc(sysdate) - due_date as number))
                         order by due_date returning clob)
      into l
      from (select * from AFD_PUR_DELIVERY_V where company_id = p_company_id and open_qty > 0 and due_date < trunc(sysdate)
             order by due_date fetch first p_max rows only);
    return nvl(l, to_clob('[]'));
  end;

  function run(p_tool in varchar2, p_company_id in number, p_args in clob, p_max in pls_integer) return clob is
  begin
    -- Defence in depth: the company must be one of the caller's companies even if called directly.
    if not AFD_CORE.has_access(p_company_id, 'VIEWER') then
      raise_application_error(-20100, 'You do not have access to this company.');
    end if;
    case p_tool
      when 'PUR_OPEN_APPROVALS' then only_keys(p_args, null); return open_approvals(p_company_id, p_max);
      when 'PUR_DOCUMENT_SUMMARY' then only_keys(p_args, 'doc_type,doc_id'); return document_summary(p_company_id, p_args);
      when 'PUR_SUPPLIER_OVERVIEW' then only_keys(p_args, 'supplier_id'); return supplier_overview(p_company_id, p_args);
      when 'PUR_SPEND_SUMMARY' then only_keys(p_args, 'days'); return spend_summary(p_company_id, p_args, p_max);
      when 'PUR_OVERDUE_DELIVERIES' then only_keys(p_args, null); return overdue_deliveries(p_company_id, p_max);
      else raise_application_error(-20000, 'Unknown Purchase tool.');
    end case;
  end;
end AFD_PUR_AI;
/
