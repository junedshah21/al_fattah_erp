-- Al Fattah ERP — ERP-DEV-2.0 preservation snapshot for Application 165858 (READ ONLY).
-- Runs in SQL Workshop > SQL Scripts or SQL*Plus/SQLcl as the parsing schema. Changes nothing.
-- Run it before and after an installation step and compare the two outputs line by line
-- (any text-compare tool). Each line is a fingerprint:
--   APEX|<dictionary view>|<rows>|<hash>     application settings and every shared component type
--   PAGE|<page id>|<name>|<hash>              every page outside 50000-79999 (Configuration, platform, Purchase, Inventory and Sales pages)
--   DATA|<table>|<rows>|<hash>                every table of the parsing schema except the new Finance tables AFD_FIN_*
-- Ids and "last updated" audit columns are left out, so a line changes only when content changes.
-- Expected differences after the ERP-DEV-2.0 installation are listed in INSTALLATION.md (ERP-DEV-2.0 release).
set serveroutput on size unlimited
set feedback off
declare
  c_app constant number := 165858;
  type t_list is table of varchar2(128);
  v t_list := t_list('APEX_APPLICATIONS','APEX_APPLICATION_SUBSTITUTIONS','APEX_APPLICATION_ITEMS','APEX_APPLICATION_PROCESSES',
    'APEX_APPLICATION_COMPUTATIONS','APEX_APPLICATION_AUTHORIZATION','APEX_APPLICATION_AUTH','APEX_APPLICATION_LOVS',
    'APEX_APPLICATION_LOV_ENTRIES','APEX_APPLICATION_LISTS','APEX_APPLICATION_LIST_ENTRIES','APEX_APPLICATION_TEMP_PAGE',
    'APEX_APPLICATION_TEMP_REGION','APEX_APPLICATION_TEMP_BUTTON','APEX_APPLICATION_TEMP_LABEL','APEX_APPLICATION_TEMP_LIST',
    'APEX_APPLICATION_TEMP_REPORT','APEX_APPLICATION_TEMP_POPUPLOV','APEX_APPLICATION_TEMP_BC','APEX_APPLICATION_BUILD_OPTIONS',
    'APEX_APPLICATION_PAGE_GROUPS','APEX_APPLICATION_STATIC_FILES','APEX_APPLICATION_SETTINGS','APEX_APPLICATION_THEMES',
    'APEX_APPLICATION_THEME_STYLES','APEX_APPLICATION_SHORTCUTS','APEX_APPLICATION_BREADCRUMBS','APEX_APPLICATION_BC_ENTRIES',
    'APEX_APPL_ACL_ROLES','APEX_APPL_PLUGINS','APEX_APPLICATION_NAV_BAR','APEX_APPL_USER_INTERFACES','APEX_APPL_LOAD_TABLES',
    'APEX_APPL_WEB_SRC_MODULES','APEX_APPL_EMAIL_TEMPLATES');
  l_owner varchar2(128); l_cols clob; l_n number; l_sum number; l_tables pls_integer := 0;
  -- SQL Workshop runs scripts as APEX_PUBLIC_USER with the parsing schema as current schema: USER is not the schema.
  l_schema constant varchar2(128) := sys_context('userenv', 'current_schema');
  -- Order-independent hash of up to 64,000 characters of each row's JSON text. Chunks are 1,000
  -- characters so that multibyte text stays within the 4,000-byte SQL string limit.
  function hash_sql(p_cols clob, p_from varchar2) return clob is
    l clob := 'select count(*), nvl(sum(';
  begin
    for k in 0 .. 63 loop
      l := l || case when k > 0 then ' + ' end || (k + 1) || '*nvl(ora_hash(dbms_lob.substr(j,1000,' || (1 + 1000 * k) || ')),0)';
    end loop;
    return l || '),0) from (select json_object(' || p_cols || ' returning clob) j from ' || p_from || ')';
  end;
  function col_list(p_owner varchar2, p_table varchar2, p_skip_ids boolean) return clob is
    l clob;
  begin
    for r in (select column_name from all_tab_columns where owner = p_owner and table_name = p_table
               and data_type not in ('BLOB','LONG','LONG RAW','RAW','BFILE')
               and (not p_skip_ids or (column_name not like '%\_ID' escape '\' and column_name not like 'LAST\_UPDATE%' escape '\'
                    and column_name not like 'CREATED%' and column_name not like 'WORKSPACE%' and column_name not in
                    ('APPLICATION_NAME','COMPONENT_SIGNATURE','PAGES','APPLICATION_ID','ID','FILE_CHARSET','CHANGE_COUNT',
                     'TEMPLATE_COMPONENT_COUNT','REFERENCE_COUNT','PAGE_COUNT','REFERENCED_FROM')))
               order by column_id) loop
      l := l || case when l is not null then ',' end || '''' || r.column_name || ''' value "' || r.column_name || '"';
    end loop;
    return l;
  end;
begin
  dbms_output.put_line('SNAPSHOT|application ' || c_app || '|' || to_char(systimestamp at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'));
  select table_owner into l_owner from all_synonyms where synonym_name = 'APEX_APPLICATIONS' and owner = 'PUBLIC';
  for i in 1 .. v.count loop
    l_cols := col_list(l_owner, v(i), true);
    if l_cols is null then continue; end if;
    begin
      execute immediate to_char(hash_sql(l_cols, l_owner || '.' || v(i) || ' where application_id = ' || c_app)) into l_n, l_sum;
      dbms_output.put_line('APEX|' || v(i) || '|' || l_n || '|' || l_sum);
    exception when others then dbms_output.put_line('APEX|' || v(i) || '|not readable here (' || sqlcode || ')');
    end;
  end loop;

  for p in (
    select p.page_id, p.page_name,
           ora_hash(p.page_name || '|' || p.page_mode || '|' || p.page_template || '|' || p.authorization_scheme || '|' || p.page_access_protection || '|' ||
             (select count(*) || ':' || sum(ora_hash(r.region_name || '~' || r.source_type || '~' || r.template || '~' || dbms_lob.substr(r.region_source, 3000, 1)))
                from apex_application_page_regions r where r.application_id = p.application_id and r.page_id = p.page_id) || '|' ||
             (select count(*) || ':' || sum(ora_hash(i.item_name || '~' || i.display_as || '~' || i.item_source || '~' || i.item_default))
                from apex_application_page_items i where i.application_id = p.application_id and i.page_id = p.page_id) || '|' ||
             (select count(*) || ':' || sum(ora_hash(b.button_name || '~' || b.button_action || '~' || b.condition_type))
                from apex_application_page_buttons b where b.application_id = p.application_id and b.page_id = p.page_id) || '|' ||
             (select count(*) || ':' || sum(ora_hash(x.process_name || '~' || x.process_type || '~' || dbms_lob.substr(x.process_source, 3000, 1)))
                from apex_application_page_proc x where x.application_id = p.application_id and x.page_id = p.page_id) || '|' ||
             (select count(*) || ':' || sum(ora_hash(d.dynamic_action_name || '~' || d.when_event_name))
                from apex_application_page_da d where d.application_id = p.application_id and d.page_id = p.page_id)) h
      from apex_application_pages p where p.application_id = c_app and p.page_id not between 50000 and 79999 order by p.page_id) loop
    dbms_output.put_line('PAGE|' || p.page_id || '|' || p.page_name || '|' || p.h);
  end loop;

  for t in (select table_name from user_tables where table_name not like 'AFD\_FIN\_%' escape '\'
              and table_name not like 'DR$%' and table_name not like 'BIN$%' and nvl(temporary, 'N') = 'N' order by table_name) loop
    l_cols := col_list(l_schema, t.table_name, false);
    if l_cols is null then continue; end if;
    begin
      execute immediate to_char(hash_sql(l_cols, '"' || t.table_name || '"')) into l_n, l_sum;
      dbms_output.put_line('DATA|' || t.table_name || '|' || l_n || '|' || l_sum);
      l_tables := l_tables + 1;
    exception when others then dbms_output.put_line('DATA|' || t.table_name || '|not readable (' || sqlcode || ')');
    end;
  end loop;
  if l_tables = 0 then
    raise_application_error(-20001, 'No table of schema ' || l_schema || ' could be fingerprinted: the snapshot is incomplete.');
  end if;
  dbms_output.put_line('END|snapshot complete');
end;
/
