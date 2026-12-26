-- Al Fattah ERP — target component ids for an incremental APEX component import (READ ONLY). Any module (Purchase, Inventory, Sales, ...).
-- Runs in SQL Workshop > SQL Scripts, or in SQL*Plus/SQLcl as the parsing schema. Changes nothing.
--
-- Why this exists: a native Oracle APEX component export refers to shared components (navigation
-- lists, page groups, authorization schemes, LOVs, build options) by internal id, and those ids are
-- different in every APEX instance. It also lists the theme templates the application can use, so the
-- generator can confirm that every template the file uses exists in the target. The component-file generator (APEX_COMPONENT_RETARGET.html or
-- tools/apex-retarget/apex_retarget.js) reads this output and writes a component file whose header
-- and references carry this workspace's and this application's real ids, so App Builder accepts it as
-- an import for this application without creating duplicates.
--
-- Copy everything from the first AFTARGET line to the END line and paste it into the generator.
-- The output holds component names and ids only: no data, no credentials, no session details.
set serveroutput on size unlimited
set feedback off
declare
  c_app          constant number         := 165858;   -- the application that receives the components
  c_detail_pages constant varchar2(4000) := ':2:';    -- existing pages whose regions/items are listed
  l_n pls_integer := 0;
  procedure out(p varchar2) is begin dbms_output.put_line(p); l_n := l_n + 1; end;
  function f(p varchar2) return varchar2 is begin return replace(replace(replace(p, '|', '/'), chr(10), ' '), chr(13), ' '); end;
begin
  out('AFTARGET|1');
  for a in (select a.workspace_id, a.workspace, a.application_id, a.alias, a.owner, a.application_name, a.pages
              from apex_applications a where a.application_id = c_app) loop
    out('APP|WORKSPACE_ID|' || a.workspace_id);
    out('APP|WORKSPACE|' || f(a.workspace));
    out('APP|APPLICATION_ID|' || a.application_id);
    out('APP|ALIAS|' || f(a.alias));
    out('APP|OWNER|' || f(a.owner));
    out('APP|PAGES|' || a.pages);
    out('APP|NAME|' || f(a.application_name));
  end loop;
  for r in (select version_no from apex_release) loop out('APP|APEX_VERSION|' || r.version_no); end loop;
  for r in (select list_id, static_id, list_name from apex_application_lists where application_id = c_app order by list_name) loop
    out('LIST|' || r.list_id || '|' || f(r.static_id) || '|' || f(r.list_name));
  end loop;
  for r in (select e.list_id, e.list_entry_id, e.list_entry_parent_id, e.display_sequence, e.static_id, e.entry_target, e.entry_text
              from apex_application_list_entries e
             where e.application_id = c_app
               and e.list_id in (select l.list_id from apex_application_lists l
                                  where l.application_id = c_app and (l.static_id = 'navigation-menu' or l.list_name = 'Navigation Menu'))
             order by e.display_sequence, e.list_entry_id) loop
    out('LISTENTRY|' || r.list_id || '|' || r.list_entry_id || '|' || r.list_entry_parent_id || '|' || r.display_sequence || '|'
        || f(r.static_id) || '|' || f(r.entry_target) || '|' || f(r.entry_text));
  end loop;
  for r in (select group_id, static_id, page_group_name from apex_application_page_groups where application_id = c_app order by page_group_name) loop
    out('PAGEGROUP|' || r.group_id || '|' || f(r.static_id) || '|' || f(r.page_group_name));
  end loop;
  for r in (select authorization_scheme_id, static_id, authorization_scheme_name from apex_application_authorization
             where application_id = c_app order by authorization_scheme_name) loop
    out('AUTHZ|' || r.authorization_scheme_id || '|' || f(r.static_id) || '|' || f(r.authorization_scheme_name));
  end loop;
  for r in (select build_option_id, static_id, build_option_name from apex_application_build_options
             where application_id = c_app order by build_option_name) loop
    out('BUILDOPT|' || r.build_option_id || '|' || f(r.static_id) || '|' || f(r.build_option_name));
  end loop;
  for r in (select lov_id, static_id, list_of_values_name from apex_application_lovs where application_id = c_app order by list_of_values_name) loop
    out('LOV|' || r.lov_id || '|' || f(r.static_id) || '|' || f(r.list_of_values_name));
  end loop;
  for r in (select template_id, template_type, internal_name, static_id from apex_application_templates
             where application_id = c_app order by template_type, internal_name, template_id) loop
    out('TEMPLATE|' || r.template_id || '|' || f(nvl(r.static_id, r.internal_name)) || '|' || f(r.template_type));
  end loop;
  for r in (select page_id, page_name from apex_application_pages where application_id = c_app order by page_id) loop
    out('PAGE|' || r.page_id || '|' || f(r.page_name));
  end loop;
  for r in (select page_id, region_name from apex_application_page_regions
             where application_id = c_app and instr(c_detail_pages, ':' || page_id || ':') > 0 order by page_id, display_sequence, region_name) loop
    out('REGION|' || r.page_id || '|' || f(r.region_name));
  end loop;
  for r in (select page_id, item_name from apex_application_page_items
             where application_id = c_app and instr(c_detail_pages, ':' || page_id || ':') > 0 order by page_id, item_name) loop
    out('ITEM|' || r.page_id || '|' || f(r.item_name));
  end loop;
  for r in (select page_id, button_name from apex_application_page_buttons
             where application_id = c_app and instr(c_detail_pages, ':' || page_id || ':') > 0 order by page_id, button_name) loop
    out('BUTTON|' || r.page_id || '|' || f(r.button_name));
  end loop;
  out('DETAIL|' || c_detail_pages);
  if l_n <= 1 then out('ERROR|application ' || c_app || ' is not visible to this schema'); end if;
  dbms_output.put_line('END|' || (l_n + 1));
end;
/
