-- AFD_PRINT: shared document print renderer for every ERP module (Purchase is the first user).
-- Templates are the Configuration table AFD_CFG_DOCUMENT_TEMPLATES, maintained in
-- Configuration > Document Templates (pages 1360/1361); this package only reads them.
-- A module fills a t_doc with the document's data (after its own authorization check) and calls render.
--
-- Template text (header, body, footer) is PLAIN TEXT. It is HTML-escaped before use, so a template
-- cannot inject markup or script. Supported layout:
--   {{key}}        a document field (escaped), e.g. {{doc_no}}, {{supplier_name}}, {{total}}
--   {{details}}    the document's detail list        {{lines}}   the line table
--   {{totals}}     the totals table                   {{company}} the company name
--   a line "## Heading" starts a heading; a blank line starts a new paragraph.
-- Unknown placeholders render as nothing; placeholders_html lists the keys available for a document.
-- Template selection: ACTIVE templates of the document's company and type; exact language, then the
-- language's primary subtag, then English, then any language; highest version first.
-- Without a template the built-in layout "{{details}} {{lines}} {{totals}}" is used.
create or replace package AFD_PRINT authid definer as
  type t_kv is record (k varchar2(60), label varchar2(200), v varchar2(4000));
  type t_kvs is table of t_kv index by pls_integer;
  type t_row is table of varchar2(4000) index by varchar2(60);
  type t_rows is table of t_row index by pls_integer;
  type t_doc is record (
    company_id number, doc_type varchar2(30), title varchar2(200), doc_no varchar2(60), language varchar2(20),
    fields t_kvs, details t_kvs, cols t_kvs, rows t_rows, totals t_kvs, note varchar2(1000));

  -- Builders used by module providers.
  procedure field(d in out nocopy t_doc, p_key in varchar2, p_label in varchar2, p_value in varchar2, p_detail in boolean default true);
  procedure col(d in out nocopy t_doc, p_key in varchar2, p_label in varchar2, p_kind in varchar2 default 'text');
  procedure total(d in out nocopy t_doc, p_key in varchar2, p_label in varchar2, p_value in varchar2);
  procedure add_row(d in out nocopy t_doc, p_row in t_row);
  -- Joins the non-empty parts with ', ' (addresses).
  function join_parts(p1 in varchar2, p2 in varchar2 default null, p3 in varchar2 default null,
                      p4 in varchar2 default null, p5 in varchar2 default null, p6 in varchar2 default null) return varchar2;

  function template_id(p_company_id in number, p_doc_type in varchar2, p_language in varchar2) return number;
  function render(d in t_doc) return clob;
  function placeholders_html(d in t_doc) return clob;
end AFD_PRINT;
/
create or replace package body AFD_PRINT as
  c_max_text constant pls_integer := 32000;

  procedure field(d in out nocopy t_doc, p_key in varchar2, p_label in varchar2, p_value in varchar2, p_detail in boolean default true) is
    i pls_integer := d.fields.count + 1;
  begin
    d.fields(i).k := lower(p_key); d.fields(i).label := p_label; d.fields(i).v := p_value;
    if p_detail then
      i := d.details.count + 1;
      d.details(i).k := lower(p_key); d.details(i).label := p_label; d.details(i).v := p_value;
    end if;
  end;

  procedure col(d in out nocopy t_doc, p_key in varchar2, p_label in varchar2, p_kind in varchar2 default 'text') is
    i pls_integer := d.cols.count + 1;
  begin
    d.cols(i).k := lower(p_key); d.cols(i).label := p_label; d.cols(i).v := lower(p_kind);
  end;

  procedure total(d in out nocopy t_doc, p_key in varchar2, p_label in varchar2, p_value in varchar2) is
    i pls_integer := d.totals.count + 1;
  begin
    d.totals(i).k := lower(p_key); d.totals(i).label := p_label; d.totals(i).v := p_value;
    field(d, p_key, p_label, p_value, false);
  end;

  procedure add_row(d in out nocopy t_doc, p_row in t_row) is
  begin
    d.rows(d.rows.count + 1) := p_row;
  end;

  function join_parts(p1 in varchar2, p2 in varchar2 default null, p3 in varchar2 default null,
                      p4 in varchar2 default null, p5 in varchar2 default null, p6 in varchar2 default null) return varchar2 is
    l varchar2(4000);
    procedure a(p varchar2) is begin if trim(p) is not null then l := l || case when l is not null then ', ' end || trim(p); end if; end;
  begin
    a(p1); a(p2); a(p3); a(p4); a(p5); a(p6);
    return l;
  end;

  function esc(p in varchar2) return varchar2 is
  begin
    return apex_escape.html(p);
  end;

  function template_id(p_company_id in number, p_doc_type in varchar2, p_language in varchar2) return number is
    l_lang varchar2(20) := lower(nvl(p_language, 'en'));
    l_id number;
  begin
    select max(doc_template_id) keep (dense_rank first order by
             case when lower(language_code) = l_lang then 1
                  when lower(language_code) = regexp_substr(l_lang, '^[a-z]+') then 2
                  when lower(language_code) in ('en', 'en-us', 'en-gb') then 3 else 4 end,
             version_no desc, doc_template_id desc)
      into l_id
      from AFD_CFG_DOCUMENT_TEMPLATES
     where company_id = p_company_id and template_type = p_doc_type and status = 'ACTIVE';
    return l_id;
  end;

  function details_html(d in t_doc) return varchar2 is
    l varchar2(32767);
  begin
    if d.details.count = 0 then return null; end if;
    l := '<dl class="af-print-details">';
    for i in 1 .. d.details.count loop
      l := l || '<div><dt>' || esc(d.details(i).label) || '</dt><dd>' || nvl(esc(d.details(i).v), '-') || '</dd></div>';
    end loop;
    return l || '</dl>';
  end;

  function lines_html(d in t_doc) return clob is
    l clob;
    function cls(k varchar2) return varchar2 is begin return case when k = 'num' then ' class="af-num"' end; end;
  begin
    if d.cols.count = 0 then return null; end if;
    l := '<table class="af-print-table"><thead><tr>';
    for c in 1 .. d.cols.count loop
      l := l || '<th' || cls(d.cols(c).v) || '>' || esc(d.cols(c).label) || '</th>';
    end loop;
    l := l || '</tr></thead><tbody>';
    if d.rows.count = 0 then
      l := l || '<tr><td colspan="' || d.cols.count || '">No lines.</td></tr>';
    end if;
    for r in 1 .. d.rows.count loop
      l := l || '<tr>';
      for c in 1 .. d.cols.count loop
        l := l || '<td' || cls(d.cols(c).v) || '>'
               || case when d.rows(r).exists(d.cols(c).k) then esc(d.rows(r)(d.cols(c).k)) end || '</td>';
      end loop;
      l := l || '</tr>';
    end loop;
    return l || '</tbody></table>';
  end;

  function totals_html(d in t_doc) return varchar2 is
    l varchar2(32767);
  begin
    if d.totals.count = 0 then return null; end if;
    l := '<table class="af-print-totals"><tbody>';
    for i in 1 .. d.totals.count loop
      l := l || '<tr><th>' || esc(d.totals(i).label) || '</th><td class="af-num">'
             || case when i = d.totals.count then '<strong>' || esc(d.totals(i).v) || '</strong>' else esc(d.totals(i).v) end || '</td></tr>';
    end loop;
    return l || '</tbody></table>';
  end;

  function value_of(d in t_doc, p_key in varchar2, p_company in varchar2) return clob is
  begin
    case p_key
      when 'details' then return details_html(d);
      when 'lines'   then return lines_html(d);
      when 'totals'  then return totals_html(d);
      when 'company' then return esc(p_company);
      when 'title'   then return esc(d.title);
      when 'doc_no'  then return esc(d.doc_no);
      else
        for i in 1 .. d.fields.count loop
          if d.fields(i).k = p_key then return esc(d.fields(i).v); end if;
        end loop;
        return null;
    end case;
  end;

  -- Escape the template text, then lay out paragraphs and headings and fill placeholders.
  function fill(p_text in clob, d in t_doc, p_company in varchar2) return clob is
    l_src varchar2(32767) := dbms_lob.substr(p_text, c_max_text, 1);
    l_out clob := null;
    l_par varchar2(32767);
    l_n   pls_integer;
    function placeholders(p varchar2) return clob is
      r clob := null; s varchar2(32767) := p; pos pls_integer; m varchar2(200);
    begin
      loop
        exit when s is null;
        pos := regexp_instr(s, '\{\{\s*[a-z0-9_]+\s*\}\}', 1, 1, 0, 'i');
        exit when nvl(pos, 0) = 0;
        m := regexp_substr(s, '\{\{\s*([a-z0-9_]+)\s*\}\}', pos, 1, 'i', 1);
        r := r || substr(s, 1, pos - 1) || value_of(d, lower(m), p_company);
        s := substr(s, pos + length(regexp_substr(s, '\{\{\s*[a-z0-9_]+\s*\}\}', pos, 1, 'i')));
      end loop;
      return r || s;
    end;
  begin
    if l_src is null then return null; end if;
    l_src := replace(replace(l_src, chr(13) || chr(10), chr(10)), chr(13), chr(10));
    -- Paragraphs are separated by one or more blank lines; mark each separator with chr(1) and split.
    l_src := regexp_replace(replace(l_src, chr(1)), chr(10) || '[ ' || chr(9) || ']*' || chr(10) || '(\s*' || chr(10) || ')*', chr(1)) || chr(1);
    loop
      l_n := instr(l_src, chr(1));
      exit when nvl(l_n, 0) = 0;
      l_par := trim(both chr(10) from trim(substr(l_src, 1, l_n - 1)));
      l_src := substr(l_src, l_n + 1);
      continue when l_par is null;
      if regexp_like(l_par, '^\{\{\s*(details|lines|totals)\s*\}\}$', 'i') then
        l_out := l_out || placeholders(l_par);                                  -- block element, no paragraph
      elsif l_par like '## %' then
        l_out := l_out || '<h2>' || placeholders(esc(substr(l_par, 4))) || '</h2>';
      else
        l_out := l_out || '<p>' || replace(placeholders(esc(l_par)), chr(10), '<br>') || '</p>';
      end if;
    end loop;
    return l_out;
  end;

  function render(d in t_doc) return clob is
    t AFD_CFG_DOCUMENT_TEMPLATES%rowtype;
    l_tid number := template_id(d.company_id, d.doc_type, d.language);
    c AFD_SAAS_COMPANIES%rowtype;
    l clob;
    l_addr varchar2(4000);
  begin
    if l_tid is not null then
      select * into t from AFD_CFG_DOCUMENT_TEMPLATES where doc_template_id = l_tid;
    else
      t.use_company_branding := 'Y';
      t.body_template := '{{details}}' || chr(10) || chr(10) || '{{lines}}' || chr(10) || chr(10) || '{{totals}}';
    end if;
    select * into c from AFD_SAAS_COMPANIES where company_id = d.company_id;
    l := '<article class="af-print-doc" data-template="'
      || esc(case when l_tid is null then 'built-in' else t.template_code || ' v' || t.version_no || ' ' || t.language_code end) || '">'
      || '<header class="af-print-doc__head"><div><h1>' || esc(d.title) || ' ' || esc(d.doc_no) || '</h1>';
    if t.use_company_branding = 'Y' then
      l_addr := join_parts(c.address_line1, c.address_line2, c.city_name, c.state_name, c.postal_code, c.country_code);
      l := l || '<p class="af-print-doc__company"><strong>' || esc(c.legal_name) || '</strong>'
             || case when l_addr is not null then '<br>' || esc(l_addr) end
             || case when c.tax_registration_no is not null then '<br>Tax registration ' || esc(c.tax_registration_no) end || '</p>';
    end if;
    l := l || '</div></header>';
    if t.header_text is not null then
      l := l || '<section class="af-print-doc__header-text">' || fill(t.header_text, d, c.legal_name) || '</section>';
    end if;
    l := l || '<section class="af-print-doc__body">' || fill(nvl(t.body_template, '{{details}}' || chr(10) || chr(10) || '{{lines}}' || chr(10) || chr(10) || '{{totals}}'), d, c.legal_name) || '</section>';
    if t.footer_text is not null then
      l := l || '<footer class="af-print-doc__footer">' || fill(t.footer_text, d, c.legal_name) || '</footer>';
    end if;
    return l || '<p class="af-print-note">' || esc(nvl(d.note, 'Generated from the development edition with synthetic data. Not a tax invoice.')) || '</p></article>';
  end;

  function placeholders_html(d in t_doc) return clob is
    l clob := '<table class="af-print-table"><thead><tr><th>Placeholder</th><th>Meaning</th></tr></thead><tbody>'
      || '<tr><td>{{title}} {{doc_no}} {{company}}</td><td>Document title, number and company name</td></tr>'
      || '<tr><td>{{details}}</td><td>Detail list of the document</td></tr>'
      || '<tr><td>{{lines}}</td><td>Line table</td></tr><tr><td>{{totals}}</td><td>Totals table</td></tr>';
  begin
    for i in 1 .. d.fields.count loop
      l := l || '<tr><td>{{' || esc(d.fields(i).k) || '}}</td><td>' || esc(d.fields(i).label) || '</td></tr>';
    end loop;
    return l || '</tbody></table>';
  end;
end AFD_PRINT;
/
