-- H82: page guides, workflows, glossary and A-Z index (AFD_HELP). Read-only; changes nothing.
-- For every page of Application 165858 the guide is built and compared with the APEX dictionary: every visible
-- field has a row, every required field is marked, every button is described, the guide has a purpose and a
-- troubleshooting section. Workflow and glossary links must point to existing pages; the A-Z index must list
-- every page once; search must find guides; the package must contain no statement that writes.
-- Prints PASS / FAIL lines and a summary. Run in the application schema.
set serveroutput on size unlimited feedback off
declare
  c_app constant number := 165858;
  n_pass pls_integer := 0; n_fail pls_integer := 0;
  f varchar2(4000); g clob; n number; k number; t0 number; worst number := 0; worst_page number; total_ms number := 0; pages number := 0;
  bad_fields pls_integer := 0; bad_req pls_integer := 0; bad_act pls_integer := 0; bad_purpose pls_integer := 0; bad_trouble pls_integer := 0;
  procedure ok(p_name varchar2, p_cond boolean, p_detail varchar2 default null) is
  begin
    if p_cond then n_pass := n_pass + 1;
    else n_fail := n_fail + 1; dbms_output.put_line('FAIL ' || p_name || case when p_detail is not null then ' :: ' || p_detail end);
    end if;
  end;
  function v(p_facts varchar2, p_key varchar2) return varchar2 is
  begin
    return regexp_substr(p_facts, '(^|;)' || p_key || '=([^;]*)', 1, 1, null, 2);
  end;
begin
  -- every page that help documents (a page protected by its own authorization scheme is restricted: checked below)
  for p in (select page_id from apex_application_pages where application_id = c_app and page_id <> 0 and authorization_scheme is null
             order by page_id) loop
    t0 := dbms_utility.get_time;
    begin
      f := AFD_HELP.facts(p.page_id, c_app);
    exception when others then
      f := null; ok('guide of page ' || p.page_id || ' builds', false, sqlerrm);
    end;
    total_ms := total_ms + (dbms_utility.get_time - t0) * 10; pages := pages + 1;
    if (dbms_utility.get_time - t0) * 10 > worst then worst := (dbms_utility.get_time - t0) * 10; worst_page := p.page_id; end if;
    if f is not null then
      if v(f, 'fields') <> v(f, 'field_rows') then bad_fields := bad_fields + 1; dbms_output.put_line('INFO fields ' || p.page_id || ' ' || f); end if;
      if v(f, 'required') <> v(f, 'required_rows') then bad_req := bad_req + 1; dbms_output.put_line('INFO required ' || p.page_id || ' ' || f); end if;
      if v(f, 'buttons') <> v(f, 'action_rows') then bad_act := bad_act + 1; dbms_output.put_line('INFO actions ' || p.page_id || ' ' || f); end if;
      if v(f, 'purpose') <> 'Y' then bad_purpose := bad_purpose + 1; dbms_output.put_line('INFO purpose ' || p.page_id); end if;
      if v(f, 'troubleshooting') <> 'Y' then bad_trouble := bad_trouble + 1; end if;
    end if;
  end loop;
  dbms_output.put_line('INFO ' || pages || ' guides built; average ' || round(total_ms / greatest(pages, 1)) || ' ms; slowest ' || worst || ' ms (page ' || worst_page || ')');
  select count(*) into n from apex_application_pages where application_id = c_app and page_id <> 0 and authorization_scheme is null;
  ok('a guide for every page (' || n || ')', pages = n, pages);
  -- restricted pages: help never describes, lists or links them
  k := 0;
  for p in (select page_id, page_name from apex_application_pages where application_id = c_app and authorization_scheme is not null) loop
    k := k + 1;
    g := AFD_HELP.page_guide_html(p.page_id, c_app);
    ok('restricted page ' || p.page_id || ': no guide, only the prompt', g like '%Choose a page%' and g not like '%<h3>%');
    g := lower(AFD_HELP.search_pages_html(p.page_name, c_app));
    ok('restricted page ' || p.page_id || ': the guide search does not link it',
       nvl(dbms_lob.instr(g, 'p70002_page=' || p.page_id), 0) = 0 and nvl(dbms_lob.instr(g, 'p70002_page:' || p.page_id), 0) = 0);
  end loop;
  dbms_output.put_line('INFO pages protected by their own authorization scheme: ' || k);
  ok('every visible field has a row in its guide', bad_fields = 0, bad_fields || ' pages differ');
  ok('every required field is marked required', bad_req = 0, bad_req || ' pages differ');
  ok('every button is described', bad_act = 0, bad_act || ' pages differ');
  ok('every guide states the purpose of its page', bad_purpose = 0, bad_purpose || ' pages without');
  ok('every guide has a troubleshooting section', bad_trouble = 0, bad_trouble || ' pages without');

  -- content of one known guide (Supplier, 30021)
  g := AFD_HELP.page_guide_html(30021, c_app);
  ok('supplier guide: opened from the Suppliers list', g like '%Where it opens from%Suppliers%');
  ok('supplier guide: prerequisites before the fields', instr(g, 'Before you start') between 1 and instr(g, '<h3>Fields</h3>'));
  ok('supplier guide: required legal name', g like '%>Legal name</th><td>Required<%');
  ok('supplier guide: list values explained', g like '%Choose one of: Goods, Services, Both.%');
  ok('supplier guide: approval only for onboarding suppliers (matches the package rule)', g like '%Approve supplier</strong>:%Available when the status is onboarding.%');
  ok('supplier guide: confirmation text shown', g like '%Asks you to confirm: “Approve this supplier for purchasing?”%');
  ok('supplier guide: package checks listed', g like '%Segregation of duties: the person who created the supplier cannot approve it%');
  ok('supplier guide: needs payment terms (page 30123)', g like '%Needs the payment terms%');
  ok('no script in any guide markup', dbms_lob.instr(g, '<script') = 0);
  ok('unknown page: a prompt, not an error', AFD_HELP.page_guide_html(123456, c_app) like '%Choose a page%');
  ok('page 0 has no guide', AFD_HELP.page_guide_html(0, c_app) like '%Choose a page%');

  -- workflows: every step opens an existing page
  for s in (select to_number(column_value) pid from table(apex_string.split(AFD_HELP.workflow_steps, ','))) loop
    select count(*) into n from apex_application_pages where application_id = c_app and page_id = s.pid;
    ok('workflow step page ' || s.pid || ' exists', n = 1);
  end loop;
  ok('six workflows (Configuration, Purchase, Sales, Inventory, Finance, Analytics)', AFD_HELP.workflow_count = 6, AFD_HELP.workflow_count);
  g := AFD_HELP.workflows_html(null, c_app);
  ok('workflows link every step to its guide', regexp_count(g, 'page guide</a>') = regexp_count(AFD_HELP.workflow_steps, '\d+'),
     regexp_count(g, 'page guide</a>') || ' of ' || regexp_count(AFD_HELP.workflow_steps, '\d+'));

  -- glossary and A-Z
  ok('glossary has at least 50 terms', AFD_HELP.glossary_count >= 50, AFD_HELP.glossary_count);
  k := 0;
  for c in (select chr(64 + level) x from dual connect by level <= 26) loop
    g := AFD_HELP.az_html(c.x, c_app);
    k := k + regexp_count(g, '<li><a [^>]*P70002_PAGE|<li><a href="[^"]*70002[^"]*">');
  end loop;
  select count(*) into n from apex_application_pages where application_id = c_app and page_id not in (0, 9999) and authorization_scheme is null;
  ok('the A-Z index lists every page once', k = n, k || ' entries for ' || n || ' pages');
  g := AFD_HELP.az_html('Q', c_app);
  ok('A-Z: letter bar on every letter', regexp_count(g, '<a href=') >= 26);
  ok('A-Z: a value that is not a letter shows only the bar and a summary', AFD_HELP.az_html('<x>', c_app) like '%Choose a letter%');

  -- search
  g := AFD_HELP.search_pages_html('supplier invoice', c_app);
  ok('search finds the supplier invoice guides', g like '%Supplier invoice%');
  ok('search with no matching word returns nothing', AFD_HELP.search_pages_html('zzqqxx', c_app) is null);
  -- the Help Centre search runs in an APEX session of the application (it reads APP_ID)
  apex_session.create_session(p_app_id => c_app, p_page_id => 70000, p_username => 'AFERP_DEV_OWNER');
  g := AFD_ASSIST.help_search_html('bank reconciliation');
  ok('Help Centre search lists articles and page guides', g like '%Help articles%' and g like '%Page guides%' and g like '%Bank reconciliation%');
  -- the assistant answers "what is" questions from the glossary and offers page guides with how-to answers
  -- (in the APEX session of AFERP_DEV_OWNER opened above; test-user switching is refused inside a session)
  select min(company_id) into k from AFD_BI_COMPANIES_V;
  ok('assistant: "what is a three-way match" is a glossary question', AFD_ASSIST.answer_kind('what is a three-way match') = 'GLOSSARY',
     AFD_ASSIST.answer_kind('what is a three-way match'));
  g := AFD_ASSIST.answer_html('What is a three-way match?', k);
  ok('assistant: glossary answer names its source', g like '%Three-way match%' and g like '%Source: Help Centre glossary.%');
  ok('assistant: a figure question is still a figure', AFD_ASSIST.answer_kind('what is the cash balance') = 'METRIC',
     AFD_ASSIST.answer_kind('what is the cash balance'));
  g := AFD_ASSIST.answer_html('how do I receive goods against an order', k);
  ok('assistant: how-to answer offers page guides', g like '%<h3>Page guides</h3>%' and g like '%page guide · page%');
  g := AFD_ASSIST.answer_html('putaway', k);
  ok('assistant: a single word (putaway) leads to the Putaway page', g like '%Putaway%');
  apex_session.delete_session;

  -- read-only: no statement that writes, no dynamic SQL, no network
  select count(*) into n from user_source where name = 'AFD_HELP'
     and regexp_like(text, '(^|\s)(insert\s+into|update\s+\w+\s+set|delete\s+from|merge\s+into)\s|execute\s+immediate|dbms_sql|utl_http|apex_web_service|(^|\s)(commit|rollback)\s*;', 'i')
     and not regexp_like(text, '^\s*--');
  ok('AFD_HELP contains no write, dynamic SQL or network call', n = 0, n);
  dbms_output.put_line('H82 SUMMARY: ' || n_pass || ' passed, ' || n_fail || ' failed');
end;
/
