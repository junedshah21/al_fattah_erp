-- Al Fattah ERP — Inventory: APEX preflight for Application 165858 (READ ONLY).
-- Runs in SQL Workshop > SQL Scripts or SQL*Plus/SQLcl as the parsing schema. Changes nothing.
-- It reports whether the hosted application matches the repository baseline before any Inventory
-- APEX component is imported, so nothing is assumed about the hosted application.
-- Expected values below come from the reference install built from the same commit
-- (tools/afgen/build_free_development.py): Configuration/platform pages plus the Purchase pages of
-- PURCHASE-DEV-1.1. Regenerate them when those pages change.
set serveroutput on size unlimited
declare
  c_app        constant number := 165858;
  c_base_pages constant number := 213;           -- pages below 40000 except page 2 (Configuration 112 + Purchase 101)
  c_base_sig   constant number := 492062232890;  -- signature of those pages in the repository build
  c_pur_pages  constant number := 101;
  l_alias varchar2(255); l_ver varchar2(30); l_pages number; l_inv number; l_pur number; l_n number; l_t number; l_sig number;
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
  verdict(to_number(regexp_substr(l_ver, '^\d+')) >= 26, 'APEX release 26 or later (component file format 2026.04.07)',
          'APEX release older than 26: the component file cannot be imported');

  -- Purchase must be installed first (Inventory pages link to Purchase pages and the requisition page).
  select count(*) into l_pur from apex_application_pages where application_id = c_app and page_id between 30000 and 39999;
  verdict(l_pur = c_pur_pages, 'Purchase pages present: ' || l_pur, 'Purchase pages: ' || l_pur || ' (expected ' || c_pur_pages
          || '); install PURCHASE-DEV-1.1 first');
  select count(*) into l_inv from apex_application_pages where application_id = c_app and page_id between 40000 and 49999;
  say('INFO  Inventory pages already present: ' || l_inv || case when l_inv = 0 then ' (first installation)' else ' (upgrade)' end);

  -- All pages below 40000 except page 2 must be exactly the repository baseline (detects manual App Builder edits).
  select count(*), nvl(sum(ora_hash(sig)), 0) into l_n, l_sig from (
    select p.page_id || '|' || (select count(*) || ':' || sum(ora_hash(dbms_lob.substr(r.region_source, 3000, 1))) from apex_application_page_regions r where r.application_id = p.application_id and r.page_id = p.page_id)
           || '|' || (select count(*) from apex_application_page_items i where i.application_id = p.application_id and i.page_id = p.page_id)
           || '|' || (select count(*) || ':' || sum(ora_hash(dbms_lob.substr(x.process_source, 3000, 1))) from apex_application_page_proc x where x.application_id = p.application_id and x.page_id = p.page_id) sig
      from apex_application_pages p where p.application_id = c_app and p.page_id < 40000 and p.page_id <> 2);
  say('INFO  Configuration, platform and Purchase pages (except page 2): ' || l_n || ', signature ' || l_sig
      || ' (repository: ' || c_base_pages || ', ' || c_base_sig || ')');
  verdict(l_n = c_base_pages and l_sig = c_base_sig, 'Configuration, platform and Purchase pages match the repository build',
          'Configuration/platform/Purchase pages differ from the repository build: send this output before importing');

  -- Shared components that the import replaces.
  select count(*), count(e.last_updated_on) into l_n, l_t from apex_application_list_entries e join apex_application_lists l on l.list_id = e.list_id
   where l.application_id = c_app and l.list_name = 'Navigation Menu';
  say('INFO  Navigation menu entries: ' || l_n || ' (repository: 120 with Purchase, 161 with Purchase and Inventory); edited in App Builder: ' || l_t);
  verdict(l_n in (120, 161) and l_t = 0, 'navigation menu matches a repository build', 'navigation menu was changed in App Builder: send this output before importing it');
  select count(*) into l_t from apex_application_pages where application_id = c_app and page_id = 2 and last_updated_on is not null;
  verdict(l_t = 0, 'page 2 (Modules) not edited in App Builder', 'page 2 was edited in App Builder: send this output before importing it');

  -- Components the Inventory pages reference.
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

  -- Database layer: the pages call AFD_INV_* packages and views.
  select count(*) into l_n from user_objects where object_name like 'AFD\_INV%' escape '\' and object_type = 'PACKAGE BODY' and status = 'VALID';
  verdict(l_n >= 9, 'Inventory database layer installed (' || l_n || ' valid package bodies)', 'Inventory database layer missing: run I10..I50 first');

  -- The stylesheet gains Inventory rules in this release; the file names stay the same.
  select count(*), max(dbms_lob.getlength(file_content)) into l_n, l_t from apex_application_static_files
   where application_id = c_app and file_name = 'css/aferp-modules.css';
  say('INFO  css/aferp-modules.css: ' || case when l_n = 0 then 'not uploaded' else l_t || ' bytes' end
      || ' (this release: 8875 bytes; upload the new files in the static-files step)');

  say(case when l_stop = 0 then 'RESULT: ready for the Inventory APEX import.'
           else 'RESULT: ' || l_stop || ' blocking difference(s). Do not import; send this output.' end);
end;
/
