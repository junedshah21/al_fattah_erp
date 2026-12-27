-- AFD_HELP: page guides, module workflows, glossary and the A-Z index of the Help Centre (ERP-DEV-2.0, phase H2).
-- Read-only. A page guide is built when it is asked for, from the APEX dictionary of the installed application
-- (page, regions, items, buttons, processes, branches and links) and from the messages that the procedures a page
-- calls can raise, so it always describes the pages as installed. Workflows and glossary terms are written by hand
-- and only link to pages that exist. No table, no DML, no dynamic SQL, no external call.
create or replace package AFD_HELP authid definer as
  -- Full guide of one page (purpose, prerequisites, fields, actions, next steps, checks, troubleshooting).
  function page_guide_html(p_page_id in number, p_app_id in number default null) return clob;
  -- A-Z of pages, help articles and glossary terms; p_letter null = the letter bar and a summary.
  function az_html(p_letter in varchar2 default null, p_app_id in number default null) return clob;
  -- Module workflows, in order; p_module null = all.
  function workflows_html(p_module in varchar2 default null, p_app_id in number default null) return clob;
  -- Page guides whose title, purpose or field labels match the words of the query (up to p_max).
  function search_pages_html(p_query in varchar2, p_app_id in number default null, p_max in pls_integer default 8) return clob;
  -- The glossary entry whose term appears in the question (longest term wins), or null.
  function term_html(p_query in varchar2, p_app_id in number default null) return clob;
  -- Module of a page (CONFIGURATION, SALES, PURCHASE, INVENTORY, FINANCE, ANALYTICS, HELP, ADMIN, ACCOUNT).
  function module_of(p_page_id in number) return varchar2;
  -- Counts used by the tests and the coverage report.
  function facts(p_page_id in number, p_app_id in number default null) return varchar2;
  function workflow_steps(p_module in varchar2 default null) return varchar2;  -- comma-separated page ids
  function glossary_count return number;
  function workflow_count return number;
end AFD_HELP;
/

create or replace package body AFD_HELP as

  c_guide_page constant number := 70002;
  type t_vc is table of varchar2(4000);
  type t_src is record (phrase varchar2(200), page number);
  type t_term is record (term varchar2(80), definition varchar2(600), page number);
  type t_terms is table of t_term;
  type t_step is record (module varchar2(20), title varchar2(120), page number, text varchar2(600));
  type t_steps is table of t_step;
  -- the pages of the application, read once per call of a public function (one dictionary query)
  type t_pages is table of varchar2(400) index by pls_integer;
  g_title t_pages; g_mode t_pages; g_app number;

  ---------------------------------------------------------------- small helpers
  function app(p_app_id in number) return number is
  begin
    return coalesce(p_app_id, nv('APP_ID'));
  end;

  function h(p in varchar2) return varchar2 is begin return apex_escape.html(p); end;

  -- append to a CLOB without the 32 KB limit that a long "clob := clob || ..." expression can hit
  procedure put(p_l in out nocopy clob, p in varchar2) is
  begin
    if p is null then return; end if;
    if p_l is null then dbms_lob.createtemporary(p_l, true, dbms_lob.call); end if;
    dbms_lob.writeappend(p_l, length(p), p);
  end;

  -- text of HTML markup, without tags and with the common entities decoded (escaped again on output)
  function plain(p in varchar2) return varchar2 is
  begin
    return trim(regexp_replace(replace(replace(replace(replace(replace(replace(
             regexp_replace(p, '<[^>]+>', ' '), '&nbsp;', ' '), '&lt;', '<'), '&gt;', '>'), '&quot;', '"'), '&#39;', ''''),
             '&amp;', '&'), '\s+', ' '));
  end;

  function page_url(p_page in number) return varchar2 is
  begin
    return apex_page.get_url(p_page => p_page);
  exception when others then
    return 'f?p=&APP_ID.:' || p_page || ':&SESSION.';
  end;

  function guide_url(p_page in number) return varchar2 is
  begin
    return apex_page.get_url(p_page => c_guide_page, p_items => 'P70002_PAGE', p_values => to_char(p_page));
  exception when others then
    return 'f?p=&APP_ID.:' || c_guide_page || ':&SESSION.::NO::P70002_PAGE:' || p_page;
  end;

  function link(p_page in number, p_text in varchar2) return varchar2 is
  begin
    return '<a href="' || apex_escape.html_attribute(page_url(p_page)) || '">' || h(p_text) || '</a>';
  end;

  function guide_link(p_page in number, p_text in varchar2) return varchar2 is
  begin
    return '<a href="' || apex_escape.html_attribute(guide_url(p_page)) || '">' || h(p_text) || '</a>';
  end;

  -- The pages of the application, read once per call of a public function (one dictionary query).

  procedure load(p_app in number) is
  begin
    g_title.delete; g_mode.delete; g_app := p_app;
    -- A page protected by its own authorization scheme is restricted: help never lists, describes or links it.
    for r in (select page_id, page_name, page_mode from apex_application_pages where application_id = p_app and authorization_scheme is null) loop
      g_title(r.page_id) := r.page_name; g_mode(r.page_id) := r.page_mode;
    end loop;
  end;

  function exists_page(p_app in number, p_page in number) return boolean is
  begin
    return p_page is not null and g_app = p_app and g_title.exists(p_page);
  end;

  function title_of(p_app in number, p_page in number) return varchar2 is
  begin
    return case when exists_page(p_app, p_page) then g_title(p_page) end;
  end;

  function is_dialog(p_app in number, p_page in number) return boolean is
  begin
    return exists_page(p_app, p_page) and g_mode(p_page) like '%Dialog%';
  end;

  -- the page id of an f?p= URL (null when it is not a page of this application)
  function target_page(p_url in varchar2) return number is
  begin
    return to_number(regexp_substr(p_url, '^f\?p=&APP_ID\.:(\d+):', 1, 1, null, 1));
  exception when others then return null;
  end;

  function module_of(p_page_id in number) return varchar2 is
  begin
    return case
      when p_page_id between 20000 and 29999 then 'SALES'
      when p_page_id between 30000 and 39999 then 'PURCHASE'
      when p_page_id between 40000 and 49999 then 'INVENTORY'
      when p_page_id between 50000 and 59999 then 'FINANCE'
      when p_page_id between 60000 and 69999 then 'ANALYTICS'
      when p_page_id between 70000 and 79999 then 'HELP'
      when p_page_id between 8000 and 8999 then 'ADMIN'
      when p_page_id in (9000, 9999) then 'ACCOUNT'
      else 'CONFIGURATION' end;
  end;

  function module_name(p_module in varchar2) return varchar2 is
  begin
    return case p_module when 'ADMIN' then 'Admin preview' when 'ACCOUNT' then 'Account' else initcap(p_module) end;
  end;

  -- the page where a user is given access to a module, and the module's setup page
  function access_page(p_module in varchar2) return number is
  begin
    return case p_module when 'SALES' then 20192 when 'PURCHASE' then 30131 when 'INVENTORY' then 40117
                         when 'FINANCE' then 50080 else 1160 end;
  end;

  function setup_page(p_module in varchar2) return number is
  begin
    return case p_module when 'SALES' then 20150 when 'PURCHASE' then 30110 when 'INVENTORY' then 40100
                         when 'FINANCE' then 50010 when 'CONFIGURATION' then 1000 end;
  end;

  ---------------------------------------------------------------- list sources
  -- What a list of values offers, in words, and where its entries are maintained (the prerequisite).
  function src(p_lov in varchar2) return t_src is
    l t_src;
    s varchar2(128) := upper(regexp_substr(p_lov, '\sfrom\s+([A-Za-z0-9_$#]+)', 1, 1, 'i', 1));
    procedure r(p_phrase varchar2, p_page number) is begin l.phrase := p_phrase; l.page := p_page; end;
  begin
    case s
      when 'AFD_SAL_MY_COMPANIES_V' then r('the companies where you have Sales access', 20192);
      when 'AFD_PUR_MY_COMPANIES_V' then r('the companies where you have Purchase access', 30131);
      when 'AFD_INV_MY_COMPANIES_V' then r('the companies where you have Inventory access', 40117);
      when 'AFD_FIN_MY_COMPANIES_V' then r('the companies where you have Finance access', 50080);
      when 'AFD_BI_COMPANIES_V' then r('the companies you can see in at least one module', 1160);
      when 'AFD_CFG_CURRENCIES' then r('the currencies of the reference data', 1600);
      when 'AFD_CFG_UNITS' then r('the units of measurement', 1120);
      when 'AFD_ACCOUNT_REFS' then r('the ledger accounts of the company', 50020);
      when 'AFD_ITEMS' then r('the items of the company', 40101);
      when 'AFD_INV_ITEMS_V' then r('the stock items of the company', 40101);
      when 'AFD_WAREHOUSES' then r('the warehouses of the company', 40109);
      when 'AFD_INV_MY_WAREHOUSES_V' then r('the warehouses you may use', 40109);
      when 'AFD_INV_LOCATIONS_V' then r('the storage locations (bins) of the warehouse', 40111);
      when 'AFD_STORAGE_LOCATIONS' then r('the storage locations of the warehouse', 30117);
      when 'AFD_SAL_CUSTOMERS_V' then r('the customers of the company', 20100);
      when 'AFD_SAL_REPS_V' then r('the sales representatives', 20157);
      when 'AFD_SAL_TERRITORIES' then r('the sales territories', 20159);
      when 'AFD_SAL_CUST_CATEGORIES' then r('the customer categories', 20151);
      when 'AFD_SAL_CUST_ADDRESSES' then r('the addresses recorded on the customer', 20100);
      when 'AFD_SAL_CUST_CONTACTS' then r('the contacts recorded on the customer', 20100);
      when 'AFD_SAL_PRICE_LISTS' then r('the price lists', 20201);
      when 'AFD_SAL_TEAMS' then r('the sales teams', 20155);
      when 'AFD_SAL_ORGS' then r('the sales organisations', 20153);
      when 'AFD_SAL_CHANNELS' then r('the sales channels', 20163);
      when 'AFD_PUR_SUPPLIERS' then r('the suppliers of the company', 30020);
      when 'AFD_PAYMENT_TERMS' then r('the payment terms', 30123);
      when 'AFD_CFG_TAX_CODES' then r('the tax codes', 1270);
      when 'AFD_INCOTERMS' then r('the Incoterms delivery terms', null);
      when 'AFD_COST_CENTERS' then r('the cost centres', 30119);
      when 'AFD_PROJECTS' then r('the projects', 30121);
      when 'AFD_PURCHASING_ORGS' then r('the purchasing organisations', 30127);
      when 'AFD_ITEM_CATEGORIES' then r('the item categories', 30113);
      when 'AFD_INV_BRANDS' then r('the brands', 40103);
      when 'AFD_INV_PRODUCT_GROUPS' then r('the product groups', 40105);
      when 'AFD_SAAS_BRANCHES' then r('the branches of the company', 1030);
      when 'AFD_SAAS_DEPARTMENTS' then r('the departments', 1040);
      when 'AFD_SAAS_ROLES' then r('the roles', 1150);
      when 'AFD_CFG_COUNTRIES' then r('the countries', 1060);
      when 'AFD_CFG_SUBDIVISIONS' then r('the states and provinces of the country', 1070);
      when 'AFD_CFG_CITIES' then r('the cities', 1080);
      when 'AFD_CFG_TIME_ZONES' then r('the time zones', 1610);
      when 'AFD_SAAS_COMPANIES' then r('the companies', 1020);
      when 'AFD_SAAS_BUSINESS_UNITS' then r('the business units', 1050);
      when 'AFD_CFG_DOCUMENT_TYPES' then r('the document types', 1630);
      when 'AFD_CFG_REGIONS' then r('the regions and zones', 1090);
      when 'AFD_CFG_LANGUAGES' then r('the languages', 1110);
      when 'AFD_CFG_APPROVAL_WORKFLOWS' then r('the approval workflows', 1190);
      when 'AFD_AI_TOOLS' then r('the read-only assistant tools', null);
      when 'AFD_PUR_ORDERS' then r('the purchase orders', 30050);
      when 'AFD_PUR_PO_V' then r('the purchase orders', 30050);
      when 'AFD_PUR_RECEIPTS_V' then r('the goods receipts', 30070);
      when 'AFD_PUR_INVOICES' then r('the supplier invoices', 30080);
      when 'AFD_PUR_ADVANCES' then r('the advances and payment requests', 30087);
      when 'AFD_PUR_RETURNS' then r('the purchase returns', 30075);
      when 'AFD_PUR_SHIPMENTS' then r('the import shipments', 30057);
      when 'AFD_PUR_AWARDS' then r('the RFQ awards', 30040);
      when 'AFD_PUR_RFQ_SUPPLIERS' then r('the suppliers invited to the RFQ', null);
      when 'AFD_PUR_OPEN_REQ_LINES_V' then r('the approved requisition lines not yet ordered', 30030);
      when 'AFD_SAL_ORDERS_V' then r('the sales orders', 20400);
      when 'AFD_SAL_DELIVERIES_V' then r('the deliveries', 20510);
      when 'AFD_SAL_INVOICES_V' then r('the sales invoices', 20600);
      when 'AFD_SAL_PICK_LISTS_V' then r('the pick lists', 20500);
      when 'AFD_SAL_PACKAGES' then r('the packages of the delivery', null);
      when 'AFD_FIN_OPEN_ITEMS_V' then r('the open items (unsettled invoices and payments)', 50210);
      when 'AFD_FIN_ROLE_CATALOG' then r('the account roles', 50030);
      when 'AFD_INV_PUR_RECON_V' then r('the Purchase receipts not yet reconciled with Inventory', 40800);
      when 'AFD_INV_REPLENISHMENT_V' then r('the items below their reorder level', 40700);
      when 'APEX_APPLICATION_PAGES' then r('the pages of the application', null);
      when 'AFD_CFG_BANKS' then r('the banks and financial institutions', 1290);
      when 'AFD_CFG_FINANCIAL_YEARS' then r('the financial years', 1250);
      when 'AFD_CFG_DOCUMENT_TEMPLATES' then r('the document templates', 1360);
      when 'AFD_FIN_BANK_ACCOUNTS' then r('the bank and cash accounts', 50300);
      when 'AFD_FIN_WHT_SECTIONS' then r('the withholding tax sections', 50057);
      when 'AFD_FIN_ASSET_CATEGORIES' then r('the asset categories', 50060);
      else r(case when s like '%LINES%' then 'the lines of the document'
                  when s like 'AFD_%' then 'the matching records you can see' else 'the list' end, null);
    end case;
    return l;
  end;

  -- the display values of a static list: STATIC2:Goods;GOODS,Services;SERVICES -> Goods, Services
  function static_values(p_lov in varchar2) return varchar2 is
    l varchar2(4000); v apex_t_varchar2 := apex_string.split(regexp_replace(p_lov, '^STATIC2?:'), ',');
  begin
    for i in 1 .. least(v.count, 12) loop
      put(l, case when i > 1 then ', ' end || regexp_replace(v(i), ';.*$'));
    end loop;
    return l || case when v.count > 12 then ', …' end;
  end;

  -- the statuses named by a condition such as ":P1_STATUS in ('DRAFT','REJECTED')" in words
  function statuses(p_cond in varchar2) return varchar2 is
    l varchar2(1000);
    s varchar2(1000) := regexp_substr(p_cond, '_STATUS\w*\s+in\s*\(([^)]*)\)', 1, 1, 'i', 1);
    v apex_t_varchar2 := apex_t_varchar2();
  begin
    if p_cond is null or regexp_like(p_cond, '_STATUS\w*\s+not\s+in|_STATUS\w*\s*(<>|!=)', 'i') then return null; end if;
    if s is not null then
      v := apex_string.split(replace(s, '''', ''), ',');
    else
      -- every alternative of the form :Pn_X_STATUS = 'VALUE'
      for k in 1 .. nvl(regexp_count(p_cond, '_STATUS\w*\s*=\s*''[A-Z_]+''', 1, 'i'), 0) loop
        v.extend; v(v.count) := regexp_substr(p_cond, '_STATUS\w*\s*=\s*''([A-Z_]+)''', 1, k, 'i', 1);
      end loop;
    end if;
    for i in 1 .. v.count loop
      put(l, case when i = v.count and i > 1 then ' or ' when i > 1 then ', ' end || lower(replace(trim(v(i)), '_', ' ')));
    end loop;
    return l;
  end;

  -- a shared (named) list of values as an inline definition: its query, its table, or its static entries
  function named_lov(p_app in number, p_name in varchar2) return varchar2 is
    l varchar2(4000);
  begin
    if p_name is null then return null; end if;
    select max(coalesce(dbms_lob.substr(list_of_values_query, 3900, 1), case when table_name is not null then 'select x from ' || table_name end))
      into l from apex_application_lovs where application_id = p_app and list_of_values_name = p_name;
    if l is null then
      select 'STATIC2:' || listagg(replace(replace(display_value, ',', ' '), ';', ' ') || ';' || return_value, ',') within group (order by display_sequence)
        into l from apex_application_lov_entries where application_id = p_app and list_of_values_name = p_name;
      if l = 'STATIC2:' then l := null; end if;
    end if;
    return l;
  end;

  ---------------------------------------------------------------- field explanations
  function how_to_fill(p_type in varchar2, p_lov in varchar2, p_len in number, p_fmt in varchar2, p_label in varchar2) return varchar2 is
    s t_src;
  begin
    if p_type = 'Display Only' then
      return case when lower(p_label) like '%automatic%' then 'Filled in by the system when you save; you cannot type it.'
                  else 'Shown for information; you cannot change it here.' end;
    elsif p_type in ('Select List', 'Popup LOV', 'Radio Group') then
      if p_lov like 'STATIC%' then return 'Choose one of: ' || static_values(p_lov) || '.'; end if;
      if regexp_like(p_lov, '\sfrom\s+dual(\s|\)|$)', 'i') then
        if instr(upper(p_lov), '''MM''') > 0 then return 'Choose a month.'; end if;
        declare v varchar2(4000); k pls_integer := nvl(regexp_count(p_lov, 'select\s+''[^'']+''', 1, 'i'), 0); begin
          for j in 1 .. least(k, 12) loop
            v := v || case when j > 1 then ', ' end || regexp_substr(p_lov, 'select\s+''([^'']+)''', 1, j, 'i', 1);
          end loop;
          if v is not null then return 'Choose one of: ' || v || case when k > 12 then ', …' end || '.'; end if;
        end;
      end if;
      s := src(p_lov);
      return 'Choose from ' || s.phrase || '.';
    elsif p_type in ('Select Many', 'Shuttle', 'Checkbox Group') then
      if p_lov like 'STATIC%' then return 'Choose one or more of: ' || static_values(p_lov) || '.'; end if;
      return 'Choose one or more from ' || src(p_lov).phrase || '.';
    elsif p_type = 'Switch' then
      return 'On or off.';
    elsif p_type = 'Date Picker' then
      return 'A date: pick it from the calendar or type it' || case when p_fmt is not null then ' as ' || p_fmt end || '.';
    elsif p_type = 'Number Field' then
      return 'A number' || case when lower(p_label) like '%rate%' or lower(p_label) like '%percent%' or p_label like '%\%%' escape '\'
                                 then ' (a rate or percentage as labelled)' end || '.';
    elsif p_type = 'Textarea' then
      return 'Free text' || case when p_len > 0 then ', up to ' || p_len || ' characters' end || '.';
    elsif p_type = 'File Upload' then
      return 'Choose a file from your device.';
    elsif p_type = 'Password' then
      return 'Typed hidden; it is never shown again or stored in plain text.';
    else
      return 'Text' || case when p_len > 0 then ', up to ' || p_len || ' characters' end || '.';
    end if;
  end;

  ---------------------------------------------------------------- page facts
  function purpose(p_app in number, p_page in number) return varchar2 is
    l varchar2(4000); t varchar2(400); f varchar2(400);
  begin
    for r in (select dbms_lob.substr(region_source, 4000, 1) s from apex_application_page_regions
               where application_id = p_app and page_id = p_page and region_name = 'Header' order by display_sequence) loop
      l := plain(regexp_substr(r.s, '<p>(.*?)</p>', 1, 1, 'n', 1));
      exit when l is not null;
    end loop;
    if l is not null then return l; end if;
    t := lower(title_of(p_app, p_page));
    select max(region_name) into f from apex_application_page_regions
     where application_id = p_app and page_id = p_page and source_type_code = 'NATIVE_FORM';
    if is_dialog(p_app, p_page) then
      return case
        when t like '%decision%' or t like '%approv%' then 'Record your decision on a document waiting for your approval, with a reason where it is needed.'
        when f is not null then 'Enter a new ' || t || ' or change an existing one, then save. Opens as a dialog over the list it belongs to.'
        else 'A dialog for ' || t || '.' end;
    end if;
    return case when f is not null then 'Enter and maintain ' || t || '.' else 'Shows ' || t || '.' end;
  end;

  function nav_path(p_app in number, p_page in number) return varchar2 is
    l varchar2(400);
  begin
    select max(nvl2(p.entry_text, p.entry_text || ' › ', null) || e.entry_text) keep (dense_rank first order by e.display_sequence)
      into l
      from apex_application_list_entries e left join apex_application_list_entries p on p.list_entry_id = e.list_entry_parent_id
     where e.application_id = p_app and e.list_name = 'Navigation Menu' and e.entry_target like 'f?p=&APP_ID.:' || p_page || ':%';
    return l;
  end;

  -- pages that open this one: buttons, report rows and links, list entries (ids, comma-separated, distinct)
  function parents(p_app in number, p_page in number) return apex_t_number is
    l apex_t_number;
    k varchar2(20) := ':' || p_page || ':';
  begin
    select distinct page_id bulk collect into l from (
      select page_id from apex_application_page_buttons where application_id = p_app and redirect_url like '%' || k || '%'
      union all select page_id from apex_application_page_ir where application_id = p_app and detail_link_target like '%' || k || '%'
      union all select page_id from apex_application_page_ir_col where application_id = p_app and column_link like '%' || k || '%'
      union all select page_id from apex_application_page_rpt_cols where application_id = p_app and column_link_url like '%' || k || '%'
      union all select page_id from apex_application_page_regions where application_id = p_app
                   and (dbms_lob.instr(region_source, 'p_page => ' || p_page) > 0 or dbms_lob.instr(region_source, k) > 0))
     where page_id not in (0, p_page)
     order by 1;
    return l;
  end;

  -- messages raised (AFD_CORE.fail / raise_application_error literals) by the procedures a page's processes call
  function messages(p_app in number, p_page in number) return t_vc is
    l t_vc := t_vc();
    procedure add(m varchar2) is
    begin
      if m is null or length(m) < 12 or l.count >= 14 then return; end if;
      for i in 1 .. l.count loop if l(i) = m then return; end if; end loop;
      l.extend; l(l.count) := m;
    end;
  begin
    for c in (select distinct upper(regexp_substr(s, '(AFD_[A-Z0-9_]+)\.', 1, n, 'i', 1)) pkg,
                              upper(regexp_substr(s, 'AFD_[A-Z0-9_]+\.([A-Z0-9_]+)', 1, n, 'i', 1)) prc
                from (select dbms_lob.substr(process_source, 4000, 1) s from apex_application_page_proc
                       where application_id = p_app and page_id = p_page and process_source is not null),
                     lateral (select level n from dual connect by level <= least(regexp_count(s, 'AFD_[A-Z0-9_]+\.[A-Z0-9_]+', 1, 'i'), 6)))
    loop
      exit when l.count >= 14;
      continue when c.pkg in ('AFD_CORE', 'AFD_HELP', 'AFD_ASSIST') or c.prc is null;
      declare
        type t_lines is table of user_source%rowtype;
        src_lines t_lines; inside boolean := false; m varchar2(4000);
      begin
        select * bulk collect into src_lines from user_source
         where name = c.pkg and type = 'PACKAGE BODY'
           and regexp_like(text, '^\s{2}(procedure|function|end\s)|AFD_CORE\.fail\(|raise_application_error\(', 'i')
         order by line;
        for k in 1 .. src_lines.count loop
          if regexp_like(src_lines(k).text, '^\s{2}(procedure|function|end\s)', 'i') then
            inside := regexp_like(src_lines(k).text, '^\s{2}(procedure|function)\s+' || c.prc || '(\W|$)', 'i');
          elsif inside then
            m := regexp_substr(src_lines(k).text, '(AFD_CORE\.fail|raise_application_error)\(\s*(-?\d+\s*,\s*)?''([^'']+)''', 1, 1, 'i', 3);
            add(rtrim(trim(m), ' :.'));
          end if;
        end loop;
      end;
    end loop;
    return l;
  end;

  ---------------------------------------------------------------- page guide
  function page_guide_html(p_page_id in number, p_app_id in number default null) return clob is
    a number := app(p_app_id); l clob; md varchar2(20); dlg boolean; t varchar2(400); x varchar2(32767);
    prereq t_vc := t_vc(); req varchar2(4000); nreq pls_integer := 0; par apex_t_number; msgs t_vc;
    region_now varchar2(400); has_ir boolean := false; has_date boolean := false; has_form boolean := false;
    protect varchar2(100); n pls_integer := 0; np varchar2(400); hd clob; rest clob; lv varchar2(4000);
    procedure pre(p varchar2) is
    begin
      for i in 1 .. prereq.count loop if prereq(i) = p then return; end if; end loop;
      prereq.extend; prereq(prereq.count) := p;
    end;
    procedure sec(p_title varchar2) is begin l := l || '<section class="af-guide__sec"><h3>' || h(p_title) || '</h3>'; end;
  begin
    load(a);
    if p_page_id is null or a is null or p_page_id = 0 or not exists_page(a, p_page_id) then
      return '<p class="af-muted">Choose a page to read its guide.</p>';
    end if;
    md := module_of(p_page_id); dlg := is_dialog(a, p_page_id); t := title_of(a, p_page_id);
    select max(page_access_protection) into protect from apex_application_pages where application_id = a and page_id = p_page_id;
    par := parents(a, p_page_id);
    np := nav_path(a, p_page_id);

    l := '<article class="af-guide"><p class="af-muted">' || h(module_name(md)) || ' · '
      || h(coalesce(np, case when par.count > 0 then 'opened from ' || title_of(a, par(1)) end, 'page'))
      || ' · page ' || p_page_id || case when dlg then ' · dialog' end || '</p><h2>' || h(t) || '</h2>'
      || '<p class="af-guide__purpose">' || h(purpose(a, p_page_id)) || '</p>';
    if not dlg and p_page_id <> 9999 then
      put(l, '<p><a class="t-Button t-Button--hot" href="' || apex_escape.html_attribute(page_url(p_page_id)) || '">Open the page</a></p>');
    end if;

    -- where it opens from (dialogs and detail pages)
    if par.count > 0 and (dlg or np is null) then
      sec('Where it opens from');
      put(l, '<ul>');
      for i in 1 .. least(par.count, 8) loop
        put(l, '<li>' || guide_link(par(i), title_of(a, par(i))) || ' (page ' || par(i) || ')</li>');
      end loop;
      put(l, '</ul>' || case when dlg then '<p>Open it with the button or the row link on that page; it needs the record it was opened for.</p>' end || '</section>');
    end if;

    -- fields, lists and actions are built first (they collect the prerequisites), then placed after "Before you start"
    hd := l; l := null;
    -- fields, grouped by region in page order
    for f in (select i.label, i.display_as, i.is_required, i.item_element_max_length len, i.lov_definition lov, i.format_mask fmt,
                     coalesce(i.inline_help_text, i.item_help_text) help, r.region_name, i.condition_type, i.lov_named_lov named
                from apex_application_page_items i left join apex_application_page_regions r on r.region_id = i.region_id
               where i.application_id = a and i.page_id = p_page_id and i.display_as <> 'Hidden'
               order by r.display_sequence nulls first, i.display_sequence) loop
      if n = 0 then
        sec('Fields');
        put(l, '<p>Required fields are marked; a field without a value is refused on save.</p>');
      end if;
      if n = 0 or nvl(f.region_name, '-') <> nvl(region_now, '-') then
        put(l, case when n > 0 then '</tbody></table>' end
          || case when f.region_name is not null then '<h4>' || h(f.region_name) || '</h4>' end
          || '<table class="af-fin-table af-guide__fields"><thead><tr><th scope="col">Field</th><th scope="col">Required</th>'
          || '<th scope="col">How to fill it</th></tr></thead><tbody>');
        region_now := f.region_name;
      end if;
      n := n + 1;
      if f.is_required = 'Yes' then nreq := nreq + 1; req := req || case when req is not null then ', ' end || f.label; end if;
      if f.display_as = 'Date Picker' then has_date := true; end if;
      if f.display_as <> 'Display Only' then has_form := true; end if;
      lv := coalesce(f.lov, named_lov(a, f.named));
      x := how_to_fill(f.display_as, lv, f.len, f.fmt, f.label);
      if f.help is not null then x := x || ' ' || plain(f.help); end if;
      if f.condition_type is not null then x := x || ' Shown only when it applies.'; end if;
      if lv is not null and lv not like 'STATIC%' then
        declare s t_src := src(lv); begin
          if s.page is not null and s.page <> p_page_id and s.phrase not like 'the companies%' and exists_page(a, s.page) then
            pre('Needs ' || s.phrase || ' — ' || s.page);
          end if;
        end;
      end if;
      put(l, '<tr><th scope="row">' || h(f.label) || '</th><td>' || case when f.is_required = 'Yes' then 'Required' else 'Optional' end
             || '</td><td>' || h(x) || '</td></tr>');
    end loop;
    if n > 0 then l := l || '</tbody></table></section>'; end if;

    -- lists (reports) on the page
    x := null;
    for r in (select region_name, source_type from apex_application_page_regions
               where application_id = a and page_id = p_page_id and source_type_code = 'DYNAMIC_QUERY' order by display_sequence) loop
      x := x || '<li><strong>' || h(r.region_name) || '</strong>'
             || case when r.source_type = 'Interactive Report' then ': search, filter, sort and download (CSV, Excel) from the Actions menu; select a row to open it.'
                     else '.' end || '</li>';
      if r.source_type = 'Interactive Report' then has_ir := true; end if;
    end loop;
    for r in (select region_name from apex_application_page_regions
               where application_id = a and page_id = p_page_id and source_type_code = 'NATIVE_JET_CHART' order by display_sequence) loop
      x := x || '<li><strong>' || h(r.region_name) || '</strong>: a chart; its table beside it shows the same figures. Select a point to open the documents behind it.</li>';
    end loop;
    if x is not null then sec('Lists and charts'); l := l || '<ul>' || x || '</ul></section>'; end if;

    -- actions
    x := null;
    for b in (select b.button_name, b.label, b.button_action_code act, b.redirect_url, b.condition_type, b.condition_expression1 cond,
                     b.confirm_message,
                     (select listagg(distinct p.process_name, ', ') within group (order by p.process_name) from apex_application_page_proc p
                       where p.application_id = b.application_id and p.page_id = b.page_id
                         and (p.when_button_pressed = b.button_name
                              or (p.condition_type like 'Request Is Contained%' and ',' || p.condition_expression1 || ',' like '%,' || b.button_name || ',%'))) procs
                from apex_application_page_buttons b
               where b.application_id = a and b.page_id = p_page_id and nvl(b.condition_expression1, 'x') <> '(1 = 1) and (1 = 0)'
               order by b.button_sequence) loop
      declare tp number := target_page(b.redirect_url); st varchar2(1000) := statuses(b.cond); begin
        x := x || '<li><strong>' || h(b.label) || '</strong>: '
          || h(case
               when b.act = 'REDIRECT_PAGE' and tp is not null then 'opens ' || nvl(title_of(a, tp), 'page ' || tp) || '.'
               when b.act = 'DEFINED_BY_DA' and lower(b.label) in ('cancel', 'close') then 'closes without saving.'
               when b.act = 'DEFINED_BY_DA' then 'works on this page without reloading it.'
               when b.procs is not null and lower(b.label) in ('save', 'create', 'apply changes') then 'checks the fields and saves (' || lower(b.procs) || ').'
               when b.procs is not null then 'checks the fields, saves them and runs “' || b.procs || '”.'
               when lower(b.label) in ('save', 'create', 'apply changes') then 'checks the fields and saves.'
               else 'submits the page.' end)
          || case when st is not null then ' Available when the status is ' || h(st) || '.'
                  when regexp_like(b.cond, '^:P\d+_\w+_ID is null$') then ' Shown for a new record.'
                  when regexp_like(b.cond, '^:P\d+_\w+_ID is not null$') then ' Shown once the record is saved.'
                  when b.condition_type is not null and b.cond not like '(1 = 1)%' then ' Shown only when it applies to the record and to your rights.' end
          || case when b.confirm_message is not null then ' Asks you to confirm: “' || h(b.confirm_message) || '”' end || '</li>';
      end;
    end loop;
    if x is not null then sec('Actions'); l := l || '<ul>' || x || '</ul></section>'; end if;

    -- before you start
    rest := l; l := hd;
    if md in ('SALES', 'PURCHASE', 'INVENTORY', 'FINANCE') then
      pre('The module must be enabled for the company, and your user given ' || initcap(md) || ' access — ' || access_page(md));
      if md = 'FINANCE' and p_page_id not in (50000, 50010, 50011, 50080, 50081) then
        pre('Finance must be set up and activated for the company — 50010');
      end if;
    end if;
    if prereq.count > 0 then
      sec('Before you start');
      put(l, '<ul>');
      for i in 1 .. prereq.count loop
        declare pg number := to_number(regexp_substr(prereq(i), '(\d+)$')); txt varchar2(1000) := regexp_replace(prereq(i), ' — \d+$'); begin
          put(l, '<li>' || h(txt) || case when pg is not null and exists_page(a, pg) then ': ' || link(pg, title_of(a, pg))
                                                 || ' (' || guide_link(pg, 'guide') || ')' end || '</li>');
        end;
      end loop;
      put(l, '</ul></section>');
    end if;
    if rest is not null then dbms_lob.append(l, rest); end if;

    -- next steps: pages this page opens
    x := null; n := 0;
    for nx in (select distinct to_number(regexp_substr(u, '^f\?p=&APP_ID\.:(\d+):', 1, 1, null, 1)) tp from (
                 select redirect_url u from apex_application_page_buttons where application_id = a and page_id = p_page_id
                 union all select branch_action from apex_application_page_branches where application_id = a and page_id = p_page_id
                 union all select detail_link_target from apex_application_page_ir where application_id = a and page_id = p_page_id
                 union all select column_link from apex_application_page_ir_col where application_id = a and page_id = p_page_id)
                where regexp_like(u, '^f\?p=&APP_ID\.:\d+:') and to_number(regexp_substr(u, '^f\?p=&APP_ID\.:(\d+):', 1, 1, null, 1)) not in (0, p_page_id)
                order by 1) loop
      n := n + 1; exit when n > 10;
      x := x || '<li>' || case when is_dialog(a, nx.tp) then guide_link(nx.tp, title_of(a, nx.tp)) || ' (opens from this page)'
                               else link(nx.tp, title_of(a, nx.tp)) || ' (' || guide_link(nx.tp, 'guide') || ')' end || '</li>';
    end loop;
    if x is not null then sec('Next steps'); l := l || '<ul>' || x || '</ul></section>'; end if;

    -- messages from the procedures the page calls
    msgs := messages(a, p_page_id);
    if msgs.count > 0 then
      sec('Checks made when you save or act');
      put(l, '<p>The application refuses the action and shows the message when a check fails. Messages this page can show include:</p><ul>');
      for i in 1 .. msgs.count loop l := l || '<li>“' || h(msgs(i)) || '”</li>'; end loop;
      put(l, '</ul><p>Correct the field or the record named in the message, or ask the person who can (for example an approver), then try again.</p></section>');
    end if;

    -- troubleshooting
    sec('Troubleshooting');
    put(l, '<ul>');
    if nreq > 0 then l := l || '<li>“Value required”: fill in ' || h(req) || '.</li>'; end if;
    if md in ('SALES', 'PURCHASE', 'INVENTORY', 'FINANCE') then
      put(l, '<li>The company you need is not in the list: the company needs ' || h(initcap(md)) || ' enabled, and your user needs access to it — see '
             || link(access_page(md), title_of(a, access_page(md))) || '.</li>'
             || '<li>A button you expect is missing: buttons appear only for the statuses they apply to and for users with the right role. '
             || 'Nobody approves their own submission.</li>');
    end if;
    if md = 'FINANCE' then
      put(l, '<li>A posting is refused: the date must fall in an open accounting period (' || link(50500, 'Period close')
             || ') and journals must balance in the base currency.</li>');
    elsif md in ('SALES', 'PURCHASE', 'INVENTORY') then
      put(l, '<li>A document posted here but its accounting is not in Finance: Finance creates postings only for companies where it is active; see the '
             || link(50400, 'Integration monitor') || '.</li>');
    end if;
    if has_date then l := l || '<li>A date is refused: use the calendar, or type it in the format the field shows.</li>'; end if;
    if has_ir then l := l || '<li>Rows seem to be missing: a saved filter or search may be applied; use Actions › Reset.</li>'; end if;
    if dlg and has_form then l := l || '<li>Closing the dialog without saving discards your changes.</li>'; end if;
    if protect like '%Checksum%' then
      put(l, '<li>“Checksum” or “not authorized” after following a link you typed or edited: open the page from the menu or a link in the application; edited links are refused for security.</li>');
    end if;
    if md = 'ANALYTICS' then l := l || '<li>A figure differs from a report: check the company and read how it is calculated in '
             || link(60900, 'Metric definitions') || '.</li>'; end if;
    put(l, '<li>Still stuck: ask the ' || link(70100, 'Assistant') || ' or search the ' || link(70000, 'Help Centre') || '.</li></ul></section>');

    -- related help articles
    x := AFD_ASSIST.article_links_for_page(p_page_id);
    if x is not null then sec('Related help'); l := l || x || '</section>'; end if;
    return l || '</article>';
  end;

  ---------------------------------------------------------------- search
  function search_pages_html(p_query in varchar2, p_app_id in number default null, p_max in pls_integer default 8) return clob is
    a number := app(p_app_id); w apex_t_varchar2; l clob; n pls_integer := 0;
  begin
    w := apex_string.split(trim(regexp_replace(lower(substr(p_query, 1, 200)), '[^a-z0-9]+', ' ')), ' ');
    for r in (select page_id, page_name, sc from (
                select p.page_id, p.page_name,
                       (select sum(case when instr(' ' || lower(p.page_name) || ' ', ' ' || column_value) > 0 then 3
                                        when instr(lower(lbl.labels), column_value) > 0 then 1 else 0 end)
                          from table(w) where length(column_value) >= 3
                           and column_value not in ('the','and','how','what','where','can','for','with','does','into','from','this','that','your','page','help')) sc
                  from apex_application_pages p,
                       lateral (select listagg(label, ' ') within group (order by display_sequence) labels from apex_application_page_items i
                                 where i.application_id = p.application_id and i.page_id = p.page_id and i.label is not null) lbl
                 where p.application_id = a and p.page_id not in (0, 9999) and p.authorization_scheme is null)
               where sc > 0 order by sc desc, case when page_id < 60000 then 0 else 1 end, page_id) loop
      n := n + 1; exit when n > p_max;
      put(l, '<a class="af-cfg-card" href="' || apex_escape.html_attribute(guide_url(r.page_id)) || '"><span class="af-cfg-card__body"><strong>'
             || h(r.page_name) || '</strong><span>' || h(module_name(module_of(r.page_id))) || ' · page guide · page ' || r.page_id
             || '</span></span><span class="fa fa-angle-right af-cfg-card__go" aria-hidden="true"></span></a>');
    end loop;
    return case when l is not null then '<div class="af-cfg-grid">' || l || '</div>' end;
  end;

  ---------------------------------------------------------------- glossary
  function terms return t_terms is
    l t_terms := t_terms();
    procedure t(p_term varchar2, p_page number, p_def varchar2) is
    begin l.extend; l(l.count).term := p_term; l(l.count).page := p_page; l(l.count).definition := p_def; end;
  begin
    t('Accounting period', 1260, 'A part of the financial year (usually a month) into which Finance posts. A closed or locked period accepts no new postings.');
    t('Advance', 30087, 'A payment made to a supplier, or received from a customer, before the invoice. It is settled against the invoice later.');
    t('Ageing', 50806, 'Open receivables or payables grouped by how many days they are past their due date.');
    t('Approval workflow', 1190, 'The rules that decide which documents need approval, by whom and up to what amount.');
    t('Approved supplier list', 30027, 'Suppliers qualified to supply particular items or categories.');
    t('Backorder', 20403, 'The quantity of a confirmed sales order that could not be delivered yet.');
    t('Balance sheet', 50804, 'Assets, liabilities and equity of the company on a date.');
    t('Base currency', 1020, 'The currency of the company in which the ledger and all reports are kept. Documents in other currencies are converted at the exchange rate.');
    t('Batch', 40204, 'A quantity of an item made or received together, with its own number and, where relevant, expiry date.');
    t('Bank reconciliation', 50310, 'Matching the bank statement lines with the bank entries in the ledger, so that differences are explained.');
    t('Branch', 1030, 'A location of a company (office, shop, plant). Documents and warehouses can belong to a branch.');
    t('Chart of accounts', 50020, 'The list of ledger accounts of a company, each with its type (asset, liability, equity, revenue, expense).');
    t('Company', 1020, 'A legal entity with its own base currency, masters and documents. Users see only the companies they are given.');
    t('Cost centre', 30119, 'A part of the organisation to which costs are assigned for reporting.');
    t('Credit limit', 20406, 'The most a customer may owe; orders above it need credit approval.');
    t('Credit note', 20610, 'A document that reduces what a customer owes (Sales) or what the company owes a supplier (Purchase).');
    t('Debit note', 30085, 'A document that increases an amount owed, for example a supplier charge for returned goods.');
    t('Delegation', 1230, 'Passing approval rights to another user for a period, for example during leave.');
    t('Delivery', 20510, 'Goods leaving the warehouse for a customer against a sales order; dispatching it reduces stock.');
    t('Drill-down', 60000, 'Opening the documents or report behind a figure, chart point or table row.');
    t('E-invoice', 20620, 'The electronic form of a tax invoice prepared for a tax authority. In this edition nothing is submitted to any authority.');
    t('Enquiry', 20300, 'A customer''s request for prices or availability; it can become a quotation.');
    t('Exchange rate', 1280, 'The rate used to convert an amount in another currency into the base currency.');
    t('Financial year', 1250, 'The twelve-month reporting year of the company, divided into accounting periods.');
    t('Goods receipt', 30070, 'Recording goods received from a supplier against a purchase order; posting it adds stock.');
    t('Incoterms', null, 'Standard delivery terms that say where risk and costs pass from seller to buyer (for example FOB, CIF).');
    t('Integration monitor', 50400, 'Finance page that shows the accounting events received from Sales, Purchase and Inventory and whether each was posted.');
    t('Interactive report', null, 'A list you can search, filter, sort and download from its Actions menu.');
    t('Item', 40101, 'A product or material the company buys, stocks or sells, with its unit of measurement.');
    t('Journal', 50100, 'An accounting entry with debit and credit lines of equal total.');
    t('Landed cost', 30078, 'Freight, duty and other costs added to the cost of goods received.');
    t('Material request', 40405, 'An internal request for stock to be issued or transferred.');
    t('Open item', 50210, 'An invoice, credit note or payment not yet fully settled.');
    t('Payment terms', 30123, 'When an invoice falls due, for example 30 days from the invoice date.');
    t('Pick list', 20500, 'The list of items and quantities to collect from storage for a delivery.');
    t('Price list', 20201, 'Selling prices of items for a period, currency or customer group.');
    t('Profit and loss', 50803, 'Revenue, cost of sales and expenses over a period, and the resulting profit.');
    t('Purchase order', 30050, 'An order to a supplier; once approved and issued it commits the company to buy.');
    t('Putaway', 40401, 'Moving received goods into their storage locations.');
    t('Quotation', 20310, 'An offer of prices to a customer; an accepted quotation can become a sales order.');
    t('Reorder level', 40700, 'The stock quantity at which an item should be replenished.');
    t('Requisition', 30030, 'An internal request to buy goods or services; once approved it can be ordered.');
    t('Reservation', 40500, 'Stock set aside for an order so that it is not used for anything else.');
    t('Reversal', 40324, 'A document that cancels the effect of a posted document by posting the opposite entry; the original stays for audit.');
    t('RFQ', 30040, 'Request for quotation: asking several suppliers for prices before ordering.');
    t('Segregation of duties', 1190, 'The person who submits a document does not approve it.');
    t('Serial number', 40206, 'A number that identifies one single unit of an item.');
    t('Settlement', 50210, 'Allocating a payment to the invoices it pays, so that both are closed.');
    t('Stock ledger', 40203, 'Every movement of stock in and out, with quantity and value.');
    t('Stock valuation', 40210, 'The value of stock on hand at the company''s costing.');
    t('Tax code', 1270, 'A tax rate and its rules (for example GST) applied to document lines.');
    t('Three-way match', 30080, 'Checking a supplier invoice against the purchase order and the goods receipt before it is paid.');
    t('Trial balance', 50801, 'The balance of every ledger account on a date; total debits equal total credits.');
    t('Withholding tax', 50057, 'Tax deducted from a payment to a supplier and paid to the tax authority.');
    t('Write-off', 40318, 'Removing damaged, lost or expired stock from the books.');
    return l;
  end;

  function glossary_count return number is begin return terms().count; end;

  function term_html(p_query in varchar2, p_app_id in number default null) return clob is
    a number := app(p_app_id); d t_terms := terms; q varchar2(400); best pls_integer;
    function nz(p varchar2) return varchar2 is begin return ' ' || trim(regexp_replace(lower(p), '[^a-z0-9]+', ' ')) || ' '; end;
  begin
    q := nz(substr(p_query, 1, 300));
    for i in 1 .. d.count loop
      if instr(q, nz(d(i).term)) > 0 or instr(q, nz(regexp_replace(d(i).term, 's$')) ) > 0
         or (d(i).term like '%y' and instr(q, nz(regexp_replace(d(i).term, 'y$', 'ies'))) > 0) or instr(q, nz(d(i).term || 's')) > 0 then
        if best is null or length(d(i).term) > length(d(best).term) then best := i; end if;
      end if;
    end loop;
    if best is null then return null; end if;
    load(a);
    return '<h3>' || h(d(best).term) || '</h3><p>' || h(d(best).definition) || '</p>'
        || case when d(best).page is not null and exists_page(a, d(best).page)
                then '<p>' || link(d(best).page, 'Open ' || title_of(a, d(best).page)) || ' · ' || guide_link(d(best).page, 'page guide') || '</p>' end;
  end;

  ---------------------------------------------------------------- workflows
  function steps return t_steps is
    l t_steps := t_steps();
    procedure s(p_module varchar2, p_page number, p_title varchar2, p_text varchar2) is
    begin l.extend; l(l.count).module := p_module; l(l.count).page := p_page; l(l.count).title := p_title; l(l.count).text := p_text; end;
  begin
    -- Configuration: set up a company
    s('CONFIGURATION', 1010, 'Organization profile', 'Review the organisation the companies belong to.');
    s('CONFIGURATION', 1020, 'Companies', 'Add the legal entity with its country and base currency.');
    s('CONFIGURATION', 1030, 'Branches & locations', 'Add the branches and locations of the company.');
    s('CONFIGURATION', 1040, 'Departments', 'Add departments (optional; used for cost centres and approvals).');
    s('CONFIGURATION', 1250, 'Financial years', 'Add the financial year; its accounting periods follow (1260).');
    s('CONFIGURATION', 1270, 'Tax configuration', 'Add the tax codes the company uses.');
    s('CONFIGURATION', 1280, 'Exchange rates', 'Add rates for any foreign currency the company trades in.');
    s('CONFIGURATION', 1300, 'Company bank accounts', 'Record the company''s bank accounts.');
    s('CONFIGURATION', 1330, 'Document numbering', 'Review how document numbers are generated.');
    s('CONFIGURATION', 1130, 'Users', 'Add or invite the users.');
    s('CONFIGURATION', 1150, 'Roles & permissions', 'Review the roles and what each may do.');
    s('CONFIGURATION', 1160, 'Company & branch access', 'Give each user the companies and branches they work in.');
    s('CONFIGURATION', 1190, 'Approval workflows', 'Decide which documents need approval; set levels (1200), limits (1210) and approvers (1220).');
    s('CONFIGURATION', 1320, 'Module settings', 'Enable the modules the company uses; each module then has its own setup and access page.');
    -- Purchase: procure to pay
    s('PURCHASE', 30110, 'Purchase setup', 'Check warehouses, item categories, payment terms and account references.');
    s('PURCHASE', 30131, 'Purchase access', 'Give users Purchase access and roles for the company.');
    s('PURCHASE', 30020, 'Suppliers', 'Add the supplier, complete the onboarding checks and have it approved.');
    s('PURCHASE', 30030, 'Requisitions', 'Raise a requisition for what is needed and submit it for approval.');
    s('PURCHASE', 30033, 'Sourcing workbench', 'Turn approved requisition lines into RFQs or purchase orders.');
    s('PURCHASE', 30040, 'RFQs and RFPs', 'Ask suppliers for quotations, compare them and award.');
    s('PURCHASE', 30050, 'Purchase orders', 'Create the order, submit it, have it approved and issue it to the supplier.');
    s('PURCHASE', 30069, 'Receive against order', 'Record the goods received against the order.');
    s('PURCHASE', 30073, 'Inspection queue', 'Accept or reject goods that need quality inspection.');
    s('PURCHASE', 30080, 'Supplier invoices', 'Register the supplier invoice and match it to the order and receipt.');
    s('PURCHASE', 30083, 'Invoice exceptions', 'Resolve invoices that did not match (price, quantity or tax differences).');
    s('PURCHASE', 30087, 'Advances and payment requests', 'Request payment of matched invoices or advances.');
    s('PURCHASE', 50200, 'Payments (Finance)', 'Finance pays the supplier and settles the invoice.');
    s('PURCHASE', 30200, 'Purchase reports', 'Review spend, delivery performance and open orders.');
    -- Sales: order to cash
    s('SALES', 20150, 'Sales setup', 'Check sales organisations, teams, territories and settings.');
    s('SALES', 20192, 'Sales access', 'Give users Sales access and roles for the company.');
    s('SALES', 20100, 'Customers', 'Add the customer with addresses, contacts, payment terms and credit limit.');
    s('SALES', 20200, 'Pricing', 'Set up price lists and discount rules.');
    s('SALES', 20300, 'Enquiries', 'Record the customer''s enquiry.');
    s('SALES', 20310, 'Quotations', 'Send a quotation; once accepted it becomes a sales order.');
    s('SALES', 20400, 'Sales orders', 'Create or convert the order, submit it for approval and confirm it.');
    s('SALES', 20500, 'Picking', 'Pick the goods for confirmed orders.');
    s('SALES', 20510, 'Deliveries', 'Pack and dispatch the delivery; stock is reduced on dispatch.');
    s('SALES', 20600, 'Invoices', 'Prepare and post the invoice for what was delivered.');
    s('SALES', 20700, 'Returns', 'Receive returned goods; credit notes follow (20610).');
    s('SALES', 50200, 'Receipts (Finance)', 'Finance records the customer''s payment and settles the invoice (50210).');
    s('SALES', 20900, 'Sales reports', 'Review backlog, exposure, tax and returns.');
    -- Inventory
    s('INVENTORY', 40100, 'Inventory setup', 'Check items (40101), warehouses (40109) and storage locations (40111).');
    s('INVENTORY', 40117, 'Inventory access', 'Give users Inventory access and their warehouses.');
    s('INVENTORY', 40310, 'Opening stock', 'Record the stock on hand when you start.');
    s('INVENTORY', 40312, 'Goods receipts from Purchase', 'Review stock received through Purchase.');
    s('INVENTORY', 40401, 'Putaway', 'Move received goods into their locations.');
    s('INVENTORY', 40313, 'Material issues', 'Issue stock to departments, projects or production.');
    s('INVENTORY', 40315, 'Stock transfers', 'Move stock between warehouses.');
    s('INVENTORY', 40600, 'Stock counts', 'Count the stock; differences become adjustments (40317).');
    s('INVENTORY', 40700, 'Replenishment', 'Review items below their reorder level.');
    s('INVENTORY', 40200, 'Stock availability', 'Check what is on hand, reserved and available.');
    s('INVENTORY', 40210, 'Stock valuation', 'Review the value of stock on hand.');
    s('INVENTORY', 40900, 'Inventory reports', 'Review ageing, slow movers, expiry and exceptions.');
    -- Finance: record to report
    s('FINANCE', 50010, 'Finance setup', 'Set up the chart of accounts (50020) and account roles (50030), then activate Finance.');
    s('FINANCE', 50080, 'Finance access', 'Give users Finance access and roles.');
    s('FINANCE', 50100, 'Journals', 'Enter manual journals; recurring ones are on 50070.');
    s('FINANCE', 50050, 'Approval inbox', 'Approve journals and payments waiting for you.');
    s('FINANCE', 50400, 'Integration monitor', 'Check that Sales, Purchase and Inventory events were posted.');
    s('FINANCE', 50200, 'Payments and receipts', 'Pay suppliers and record receipts from customers.');
    s('FINANCE', 50210, 'Receivables and payables', 'Settle open items against payments.');
    s('FINANCE', 50305, 'Bank statements', 'Import or enter bank statements.');
    s('FINANCE', 50310, 'Bank reconciliation', 'Match statement lines with ledger entries.');
    s('FINANCE', 50600, 'Fixed assets', 'Register assets and run depreciation.');
    s('FINANCE', 50500, 'Period close', 'Run the close checks, then close and lock the period.');
    s('FINANCE', 50800, 'Financial reports', 'Trial balance, profit and loss, balance sheet, ageing and tax summary.');
    -- Analytics and help
    s('ANALYTICS', 60000, 'Executive dashboard', 'Key figures and trends of every module you can see.');
    s('ANALYTICS', 60100, 'Module analytics', 'Sales (60100), Purchase (60200), Inventory (60300) and Finance (60400): trends, pipelines and rankings with drill-down.');
    s('ANALYTICS', 60900, 'Metric definitions', 'How every figure is calculated.');
    s('ANALYTICS', 70100, 'Assistant', 'Ask for a figure, a report or how to do something; the assistant only reads.');
    return l;
  end;

  function workflow_count return number is
    d t_steps := steps; n number := 0; m varchar2(20);
  begin
    for i in 1 .. d.count loop if m is null or m <> d(i).module then n := n + 1; m := d(i).module; end if; end loop;
    return n;
  end;

  function workflow_steps(p_module in varchar2 default null) return varchar2 is
    d t_steps := steps; l varchar2(4000);
  begin
    for i in 1 .. d.count loop
      if p_module is null or d(i).module = upper(p_module) then l := l || case when l is not null then ',' end || d(i).page; end if;
    end loop;
    return l;
  end;

  function workflows_html(p_module in varchar2 default null, p_app_id in number default null) return clob is
    a number := app(p_app_id); d t_steps := steps; l clob; m varchar2(20);
  begin
    load(a);
    for i in 1 .. d.count loop
      continue when p_module is not null and d(i).module <> upper(p_module);
      if m is null or m <> d(i).module then
        put(l, case when m is not null then '</ol></section>' end || '<section class="af-help-group" id="wf-' || lower(d(i).module) || '"><h2>'
               || h(case d(i).module when 'CONFIGURATION' then 'Configuration: set up a company'
                                     when 'PURCHASE' then 'Purchase: procure to pay'
                                     when 'SALES' then 'Sales: order to cash'
                                     when 'INVENTORY' then 'Inventory: receive, store, move and count'
                                     when 'FINANCE' then 'Finance: record to report'
                                     else 'Analytics and help' end) || '</h2><ol class="af-help-steps">');
        m := d(i).module;
      end if;
      put(l, '<li><strong>' || case when exists_page(a, d(i).page) then link(d(i).page, d(i).title) else h(d(i).title) end || '</strong> — '
             || h(d(i).text) || case when exists_page(a, d(i).page) then ' <span class="af-muted">(' || guide_link(d(i).page, 'page guide') || ')</span>' end
             || '</li>');
    end loop;
    return l || case when m is not null then '</ol></section>' end;
  end;

  ---------------------------------------------------------------- A-Z
  function az_html(p_letter in varchar2 default null, p_app_id in number default null) return clob is
    a number := app(p_app_id); l clob; c varchar2(1) := upper(substr(p_letter, 1, 1)); d t_terms := terms; n pls_integer;
  begin
    load(a);
    l := '<nav class="af-az" aria-label="Letters">';
    for i in 0 .. 25 loop
      put(l, '<a href="' || apex_escape.html_attribute(apex_page.get_url(p_page => 70003, p_items => 'P70003_LETTER', p_values => chr(65 + i)))
             || '"' || case when c = chr(65 + i) then ' aria-current="true" class="is-current"' end || '>' || chr(65 + i) || '</a>');
    end loop;
    put(l, '</nav>');
    if c is null or not regexp_like(c, '^[A-Z]$') then
      select count(*) into n from apex_application_pages where application_id = a and page_id not in (0, 9999) and authorization_scheme is null;
      return l || '<p>Choose a letter. The index lists ' || n || ' page guides, ' || AFD_ASSIST.article_count || ' help articles and '
               || d.count || ' glossary terms.</p>';
    end if;
    -- glossary
    n := 0;
    for i in 1 .. d.count loop
      if upper(substr(d(i).term, 1, 1)) = c then
        if n = 0 then l := l || '<section class="af-help-group"><h2>Glossary</h2><dl class="af-glossary">'; end if;
        n := n + 1;
        put(l, '<dt>' || h(d(i).term) || '</dt><dd>' || h(d(i).definition)
               || case when d(i).page is not null and exists_page(a, d(i).page) then ' ' || link(d(i).page, 'Open ' || title_of(a, d(i).page)) end || '</dd>');
      end if;
    end loop;
    if n > 0 then l := l || '</dl></section>'; end if;
    -- help articles
    put(l, AFD_ASSIST.article_links_by_letter(c));
    -- pages
    n := 0;
    for p in (select page_id, page_name, page_mode from apex_application_pages
               where application_id = a and page_id not in (0, 9999) and authorization_scheme is null and upper(substr(page_name, 1, 1)) = c
               order by upper(page_name), page_id) loop
      if n = 0 then l := l || '<section class="af-help-group"><h2>Pages</h2><ul class="af-az-list">'; end if;
      n := n + 1;
      put(l, '<li>' || guide_link(p.page_id, p.page_name) || ' <span class="af-muted">' || h(module_name(module_of(p.page_id)))
             || ' · page ' || p.page_id || case when p.page_mode like '%Dialog%' then ' · dialog' end || '</span>'
             || case when p.page_mode not like '%Dialog%' then ' · ' || link(p.page_id, 'open') end || '</li>');
    end loop;
    if n > 0 then l := l || '</ul></section>'; end if;
    return l;
  end;

  ---------------------------------------------------------------- facts for tests
  function facts(p_page_id in number, p_app_id in number default null) return varchar2 is
    a number := app(p_app_id); g clob := page_guide_html(p_page_id, p_app_id); f number; r number; b number;
  begin
    select count(*), count(case when is_required = 'Yes' then 1 end) into f, r from apex_application_page_items
     where application_id = a and page_id = p_page_id and display_as <> 'Hidden';
    select count(*) into b from apex_application_page_buttons
     where application_id = a and page_id = p_page_id and nvl(condition_expression1, 'x') <> '(1 = 1) and (1 = 0)';
    return 'fields=' || f || ';field_rows=' || regexp_count(g, '<tr><th scope="row">') || ';required=' || r
        || ';required_rows=' || regexp_count(g, '</th><td>Required</td>') || ';buttons=' || b
        || ';action_rows=' || case when b = 0 then 0 else regexp_count(substr(g, instr(g, '<h3>Actions</h3>'),
                                  instr(g || '<section', '<section', instr(g, '<h3>Actions</h3>')) - instr(g, '<h3>Actions</h3>')), '<li>') end
        || ';purpose=' || case when regexp_like(g, '<p class="af-guide__purpose">[^<]{12,}') then 'Y' else 'N' end
        || ';troubleshooting=' || case when instr(g, '<h3>Troubleshooting</h3>') > 0 then 'Y' else 'N' end
        || ';length=' || dbms_lob.getlength(g);
  end;
end AFD_HELP;
/
