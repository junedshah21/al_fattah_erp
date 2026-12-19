-- Al Fattah ERP — Purchase: APEX preflight for Application 165858 (READ ONLY).
-- Runs in SQL Workshop > SQL Scripts or SQL*Plus/SQLcl as the parsing schema. Changes nothing.
-- It reports whether the hosted application matches the repository baseline before any Purchase
-- APEX component is imported, so nothing is assumed about the hosted application.
-- Expected values below come from the reference install built from the same commit
-- (tools/afgen/build_free_development.py); regenerate them when Configuration pages change.
set serveroutput on size unlimited
declare
  c_app        constant number := 165858;
  c_cfg_pages  constant number := 112;          -- pages below 30000 except page 2, repository build
  c_cfg_sig    constant number := 260243159375; -- signature of those pages in the repository build
  l_alias varchar2(255); l_ver varchar2(30); l_pages number; l_pur number; l_n number; l_t number; l_sig number;
  l_stop pls_integer := 0;
  procedure say(p varchar2) is begin dbms_output.put_line(p); end;
  procedure verdict(p_ok boolean, p_ok_text varchar2, p_stop_text varchar2) is
  begin
    if p_ok then say('OK    ' || p_ok_text); else say('STOP  ' || p_stop_text); l_stop := l_stop + 1; end if;
  end;
begin
  select max(alias), max(pages) into l_alias, l_pages from apex_applications where application_id = c_app;
  select version_no into l_ver from apex_release;
  say('Application ' || c_app || ' alias ' || nvl(l_alias, '(missing)') || ', ' || l_pages || ' page(s); APEX ' || l_ver);
  verdict(l_alias is not null, 'application ' || c_app || ' found', 'application ' || c_app || ' not found in this workspace');
  verdict(to_number(regexp_substr(l_ver, '^\d+')) >= 26, 'APEX release 26 or later (component file format 2026.04.07)', 'APEX release older than 26: the component file cannot be imported');

  select count(*) into l_pur from apex_application_pages where application_id = c_app and page_id between 30000 and 39999;
  say('INFO  Purchase pages already present: ' || l_pur || case when l_pur = 0 then ' (first installation)' else ' (upgrade)' end);

  -- Non-Purchase pages must be exactly the repository baseline (detects manual App Builder edits).
  select count(*), nvl(sum(ora_hash(sig)), 0) into l_n, l_sig from (
    select p.page_id || '|' || (select count(*) || ':' || sum(ora_hash(dbms_lob.substr(r.region_source, 3000, 1))) from apex_application_page_regions r where r.application_id = p.application_id and r.page_id = p.page_id)
           || '|' || (select count(*) from apex_application_page_items i where i.application_id = p.application_id and i.page_id = p.page_id)
           || '|' || (select count(*) || ':' || sum(ora_hash(dbms_lob.substr(x.process_source, 3000, 1))) from apex_application_page_proc x where x.application_id = p.application_id and x.page_id = p.page_id) sig
      from apex_application_pages p where p.application_id = c_app and p.page_id < 30000 and p.page_id <> 2);
  say('INFO  Non-Purchase pages (except page 2): ' || l_n || ', signature ' || l_sig || ' (repository: ' || c_cfg_pages || ', ' || c_cfg_sig || ')');
  verdict(l_n = c_cfg_pages and l_sig = c_cfg_sig, 'Configuration and platform pages match the repository build',
          'Configuration/platform pages differ from the repository build: send this output before importing');

  -- Shared components that the import replaces.
  select count(*), count(e.last_updated_on) into l_n, l_t from apex_application_list_entries e join apex_application_lists l on l.list_id = e.list_id
   where l.application_id = c_app and l.list_name = 'Navigation Menu';
  say('INFO  Navigation menu entries: ' || l_n || ' (repository: 97 before Purchase, 120 with Purchase); edited in App Builder: ' || l_t);
  verdict(l_n in (97, 120) and l_t = 0, 'navigation menu matches a repository build', 'navigation menu was changed in App Builder: send this output before importing it');
  select count(*) into l_t from apex_application_pages where application_id = c_app and page_id = 2 and last_updated_on is not null;
  verdict(l_t = 0, 'page 2 (Modules) not edited in App Builder', 'page 2 was edited in App Builder: send this output before importing it');

  -- Components the Purchase pages reference.
  select count(*) into l_n from apex_application_page_groups where application_id = c_app and page_group_name = 'Workspace';
  verdict(l_n = 1, 'page group Workspace present', 'page group Workspace missing');
  select count(*) into l_n from apex_application_authorization where application_id = c_app and static_id = 'page-export';
  verdict(l_n = 1, 'authorization page-export present', 'authorization page-export missing');
  select count(*) into l_n from apex_application_temp_page where application_id = c_app and internal_name in ('STANDARD','MODAL_DIALOG','MINIMAL_NO_NAVIGATION');
  verdict(l_n = 3, 'page templates present', 'Universal Theme page templates missing');
  select count(*) into l_n from apex_application_temp_region where application_id = c_app and internal_name in ('STANDARD','BUTTONS_CONTAINER','BLANK_WITH_ATTRIBUTES','BLANK_WITH_ATTRIBUTES_NO_GRID');
  verdict(l_n = 4, 'region templates present', 'Universal Theme region templates missing');
  select count(*) into l_n from apex_application_temp_label where application_id = c_app and internal_name in ('REQUIRED_FLOATING','OPTIONAL_FLOATING');
  verdict(l_n = 2, 'label templates present', 'Universal Theme label templates missing');
  select count(*) into l_n from apex_application_temp_button where application_id = c_app and internal_name in ('TEXT','TEXT_WITH_ICON');
  verdict(l_n = 2, 'button templates present', 'Universal Theme button templates missing');

  select count(*) into l_n from apex_application_static_files where application_id = c_app and file_name in ('css/aferp-modules.css','css/aferp-modules.min.css');
  say('INFO  Module stylesheets uploaded: ' || l_n || ' of 2' || case when l_n < 2 then ' (upload them in step 5)' end);

  say(case when l_stop = 0 then 'RESULT: ready for the Purchase APEX import.'
           else 'RESULT: ' || l_stop || ' blocking difference(s). Do not import; send this output.' end);
end;
/
