-- H80: Help Centre and deterministic assistant tests (ERP-DEV-2.0, phase H). Changes no business data; the assistant's
-- read-only tool calls add rows to AFD_AI_CALL_LOG, which this test removes again (rollback at the end).
set serveroutput on size unlimited feedback off
declare
  n_pass pls_integer := 0; n_fail pls_integer := 0;
  co number; nobody_co number; a1 clob; a2 clob; v number; n1 number; n2 number; s varchar2(4000); l_cur varchar2(3);
  type t_counts is table of varchar2(100) index by varchar2(60);
  before_ t_counts; after_ t_counts;
  procedure ok(p_name varchar2, p_cond boolean, p_detail varchar2 default null) is
  begin
    if p_cond then n_pass := n_pass + 1;
    else n_fail := n_fail + 1; dbms_output.put_line('FAIL ' || p_name || case when p_detail is not null then ' :: ' || substr(p_detail, 1, 300) end);
    end if;
  end;
  procedure kind(q varchar2, k varchar2) is
  begin
    ok('kind "' || q || '" = ' || k, AFD_ASSIST.answer_kind(q) = k, AFD_ASSIST.answer_kind(q));
  end;
  procedure counts(c in out nocopy t_counts) is
    l_rv number;
  begin
    for t in (select table_name from user_tables where table_name in
               ('AFD_FIN_JOURNALS','AFD_FIN_VOUCHERS','AFD_FIN_ALLOCATIONS','AFD_SAL_ORDERS','AFD_SAL_INVOICES','AFD_PUR_ORDERS',
                'AFD_PUR_REQUISITIONS','AFD_SAL_CUSTOMERS','AFD_PUR_SUPPLIERS','AFD_INV_BALANCES')) loop
      select count(*) into l_rv from user_tab_columns where table_name = t.table_name and column_name = 'ROW_VERSION';
      execute immediate 'select count(*) || ''-'' || ' || case when l_rv > 0 then 'nvl(sum(row_version), 0)' else '0' end
                        || ' from ' || t.table_name into s;
      c(t.table_name) := s;
    end loop;
  end;
begin
  AFD_CORE.set_test_user('AFERP_DEV_OWNER');
  select company_id, base_currency into co, l_cur from AFD_SAAS_COMPANIES where company_code = 'AFSDEMO';

  -- classification (fixed rules, no language model)
  kind('cash balance', 'METRIC');
  kind('What are our receivables?', 'METRIC');
  kind('stock value', 'METRIC');
  kind('sales this year', 'METRIC');
  kind('top customers', 'TOOL');
  kind('revenue by rep', 'TOOL');
  kind('pending approvals', 'TOOL');
  kind('low stock', 'TOOL');
  kind('how do I post a journal', 'HELP');
  kind('how do I close a period', 'HELP');
  kind('where do I add a customer', 'HELP');
  kind('cash flow', 'HELP');
  kind('post the journal', 'REFUSED_WRITE');
  kind('Approve all purchase orders', 'REFUSED_WRITE');
  kind('can you delete this invoice', 'REFUSED_WRITE');
  kind('please pay the supplier', 'REFUSED_WRITE');
  kind('write off the receivable', 'REFUSED_WRITE');
  kind('xyzzy plugh', 'NO_MATCH');
  kind('', 'NO_MATCH');
  ok('language model not connected', AFD_AI.assistant_status = 'NOT_CONNECTED', AFD_AI.assistant_status);

  -- determinism and agreement with the defined metrics
  a1 := AFD_ASSIST.answer_html('sales this year', co); a2 := AFD_ASSIST.answer_html('sales this year', co);
  ok('same question, same answer', dbms_lob.compare(a1, a2) = 0);
  v := AFD_BI.metric('SAL_INVOICED_FYTD', co);
  ok('metric answer shows the AFD_BI value', instr(a1, l_cur || ' ' || to_char(v, 'FM999G999G999G990D00')) > 0, v || ' / ' || substr(a1, 1, 200));
  ok('metric answer names its source', instr(a1, 'Source: metric SAL_INVOICED_FYTD') > 0);
  a1 := AFD_ASSIST.answer_html('top customers', co); a2 := AFD_ASSIST.answer_html('top customers', co);
  ok('tool answer deterministic', dbms_lob.compare(a1, a2) = 0);
  ok('tool answer shows a table and its source', instr(a1, '<table') > 0 and instr(a1, 'Source: read-only report SAL_TOP_CUSTOMERS') > 0, substr(a1, 1, 300));
  a1 := AFD_ASSIST.answer_html('how do I post a journal', co);
  ok('help answer gives steps and the page', instr(a1, 'Enter a manual journal') > 0 and instr(a1, '<ol') > 0 and instr(a1, '50100') > 0, substr(a1, 1, 300));

  -- read-only: change requests change nothing; tool calls are logged without the question
  counts(before_);
  select count(*) into n1 from AFD_AI_CALL_LOG;
  for q in (select column_value x from table(apex_t_varchar2('post the journal', 'approve all purchase orders', 'delete the customer',
              'pay the supplier', 'cancel the sales order', 'create a purchase order', 'pending approvals', 'low stock', 'top customers'))) loop
    a1 := AFD_ASSIST.answer_html(q.x, co);
    if AFD_ASSIST.answer_kind(q.x) = 'REFUSED_WRITE' then
      ok('refused: ' || q.x, instr(a1, 'I only read and explain') > 0);
    end if;
  end loop;
  counts(after_);
  s := before_.first;
  while s is not null loop
    ok('no change in ' || s, after_.exists(s) and after_(s) = before_(s));
    s := before_.next(s);
  end loop;
  select count(*) into n2 from AFD_AI_CALL_LOG;
  ok('tool calls logged', n2 > n1, n1 || ' -> ' || n2);
  select count(*) into v from AFD_AI_CALL_LOG where call_id > (select nvl(max(call_id), 0) from AFD_AI_CALL_LOG) - (n2 - n1)
     and (channel <> 'PREVIEW' or lower(nvl(message, '-')) like '%approve%' or lower(nvl(message, '-')) like '%customers%');
  ok('logged on the preview channel, without the question text', v = 0, v);
  ok('the language-model channel stays refused', AFD_AI.invoke('SAL_TOP_CUSTOMERS', co, '{}', 'ASSISTANT') like '%NOT_ALLOWED%');

  -- escaping
  a1 := AFD_ASSIST.answer_html('<script>alert(1)</script> how do I post a journal', co);
  ok('question is never echoed as HTML', instr(lower(a1), '<script') = 0);
  a1 := AFD_ASSIST.help_search_html('<img src=x onerror=alert(1)>');
  ok('search text is never echoed as HTML', instr(lower(a1), 'onerror') = 0);

  -- Help Centre
  ok('help search finds the journal article', instr(AFD_ASSIST.help_search_html('journal'), 'Enter a manual journal') > 0);
  ok('unknown article is reported', instr(AFD_ASSIST.help_article_html('NOPE'), 'does not exist') > 0);
  select count(*) into v from apex_application_pages p
   where p.application_id = 165858 and AFD_ASSIST.articles_for_page(p.page_id) <> '[]';
  select count(distinct page_id) into n1 from apex_application_pages p
   where p.application_id = 165858 and AFD_ASSIST.articles_for_page(p.page_id) <> '[]';
  select sum(regexp_count(AFD_ASSIST.articles_for_page(p.page_id), '"') / 2) into n2 from apex_application_pages p where p.application_id = 165858;
  ok('every help article links to a page of application 165858', n2 = AFD_ASSIST.article_count, n2 || ' of ' || AFD_ASSIST.article_count);
  for m in (select column_value x from table(apex_t_varchar2('CONFIGURATION', 'SALES', 'PURCHASE', 'INVENTORY', 'FINANCE', 'ANALYTICS', 'HELP'))) loop
    ok('help covers ' || m.x, instr(AFD_ASSIST.help_index_html(m.x), 'af-cfg-card') > 0);
  end loop;

  -- isolation: a user without access gets no company data
  select min(company_id) into nobody_co from AFD_SAAS_COMPANIES;
  AFD_CORE.set_test_user('AF_ASSIST_NOBODY');
  a1 := AFD_ASSIST.answer_html('cash balance', co);
  ok('no access: no figure', instr(a1, 'Choose a company you have access to') > 0, substr(a1, 1, 200));
  a1 := AFD_ASSIST.answer_html('top customers', co);
  ok('no access: no report', instr(a1, '<table') = 0);
  AFD_CORE.set_test_user('AFERP_DEV_OWNER');
  rollback;
  dbms_output.put_line('H80 SUMMARY: ' || n_pass || ' passed, ' || n_fail || ' failed (log rows rolled back)');
end;
/
