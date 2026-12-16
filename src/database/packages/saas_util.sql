create or replace package saas_util authid definer as
  /* Shared utilities: centralized messages and errors, settings, validation guards. */
  c_err_business constant pls_integer := -20100;
  c_err_security constant pls_integer := -20200;

  function msg(p_code in varchar2, p1 in varchar2 default null, p2 in varchar2 default null,
               p_lang in varchar2 default null) return varchar2;
  procedure raise_error(p_code in varchar2, p1 in varchar2 default null, p2 in varchar2 default null);
  function error_code_of(p_sqlerrm in varchar2) return varchar2;
  function friendly_message(p_sqlerrm in varchar2) return varchar2;

  function setting(p_code in varchar2, p_default in varchar2 default null) return varchar2;
  function setting_num(p_code in varchar2, p_default in number default null) return number;
  function setting_bool(p_code in varchar2, p_default in boolean default false) return boolean;
  function tenant_setting(p_tenant_id in number, p_code in varchar2) return varchar2;

  function utc_now return timestamp;
  function mask_ip(p_ip in varchar2) return varchar2;
  function mask_tail(p_value in varchar2, p_visible in pls_integer default 4) return varchar2;
  function slugify(p_text in varchar2, p_max in pls_integer default 40) return varchar2;
  function is_valid_email(p_email in varchar2) return boolean;
  function split_ids(p_list in varchar2) return sys.odcinumberlist;

  procedure assert_no_cycle(p_table in varchar2, p_pk_col in varchar2, p_parent_col in varchar2, p_id in number);
  procedure assert_safe_template(p_text in clob);
  procedure assert_safe_webhook_url(p_url in varchar2);
  procedure assert_integration_allowed(p_type in varchar2);
  function render_placeholders(p_template in clob, p_params in json_object_t, p_html in boolean) return clob;
  function install_done(p_component in varchar2) return boolean;
  procedure mark_installed(p_component in varchar2, p_version in varchar2, p_notes in varchar2 default null);
  procedure note_seed_error(p_component in varchar2, p_error in varchar2);
  function seed_errors(p_component in varchar2) return pls_integer;
end saas_util;
/
create or replace package body saas_util as
  type t_err is table of pls_integer index by varchar2(100);
  g_seed_err t_err;

  function msg(p_code in varchar2, p1 in varchar2 default null, p2 in varchar2 default null,
               p_lang in varchar2 default null) return varchar2 is
    l_text saas_messages.message_text%type;
    l_lang varchar2(20) := coalesce(p_lang, 'en');
  begin
    begin
      select message_text into l_text
        from (select message_text from saas_messages
               where message_code = p_code and language_code in (l_lang, 'en')
               order by case when language_code = l_lang then 0 else 1 end)
       where rownum = 1;
    exception when no_data_found then
      l_text := 'An unexpected condition occurred (' || p_code || ').';
    end;
    return replace(replace(l_text, '%1', p1), '%2', p2);
  end msg;

  procedure raise_error(p_code in varchar2, p1 in varchar2 default null, p2 in varchar2 default null) is
    l_num pls_integer := case when p_code like 'SEC-%' then c_err_security else c_err_business end;
  begin
    raise_application_error(l_num, '[AF:' || p_code || '] ' || msg(p_code, p1, p2));
  end raise_error;

  function error_code_of(p_sqlerrm in varchar2) return varchar2 is
  begin
    return regexp_substr(p_sqlerrm, '\[AF:([A-Z]+-[0-9]+)\]', 1, 1, null, 1);
  end error_code_of;

  function friendly_message(p_sqlerrm in varchar2) return varchar2 is
    l_text varchar2(4000);
  begin
    l_text := regexp_substr(p_sqlerrm, '\[AF:[A-Z]+-[0-9]+\] ([^' || chr(10) || ']*)', 1, 1, null, 1);
    return l_text;
  end friendly_message;

  function setting(p_code in varchar2, p_default in varchar2 default null) return varchar2 is
    l_val saas_system_settings.setting_value%type;
  begin
    select setting_value into l_val from saas_system_settings where setting_code = upper(p_code);
    return coalesce(l_val, p_default);
  exception when no_data_found then
    return p_default;
  end setting;

  function setting_num(p_code in varchar2, p_default in number default null) return number is
  begin
    return coalesce(to_number(setting(p_code)), p_default);
  exception when value_error then
    return p_default;
  end setting_num;

  function setting_bool(p_code in varchar2, p_default in boolean default false) return boolean is
    l_v varchar2(10) := upper(setting(p_code));
  begin
    if l_v in ('Y', 'YES', 'TRUE', '1') then return true; end if;
    if l_v in ('N', 'NO', 'FALSE', '0') then return false; end if;
    return p_default;
  end setting_bool;

  function tenant_setting(p_tenant_id in number, p_code in varchar2) return varchar2 is
    l_val varchar2(4000);
  begin
    select coalesce(ts.setting_value, d.default_value) into l_val
      from saas_setting_definitions d
      left join saas_tenant_settings ts on ts.setting_code = d.setting_code and ts.tenant_id = p_tenant_id
     where d.setting_code = upper(p_code);
    return l_val;
  exception when no_data_found then
    return null;
  end tenant_setting;

  function utc_now return timestamp is
  begin
    return sys_extract_utc(systimestamp);
  end utc_now;

  function mask_ip(p_ip in varchar2) return varchar2 is
  begin
    if p_ip is null then return null; end if;
    if instr(p_ip, ':') > 0 then  -- IPv6: keep first 3 hextets
      return regexp_substr(p_ip, '^([0-9a-fA-F]*:){0,3}[0-9a-fA-F]*') || ':x:x:x:x';
    end if;
    return regexp_replace(p_ip, '\.[0-9]+$', '.x');
  end mask_ip;

  function mask_tail(p_value in varchar2, p_visible in pls_integer default 4) return varchar2 is
    l_clean varchar2(100) := regexp_replace(p_value, '\s', '');
  begin
    if l_clean is null then return null; end if;
    if length(l_clean) <= p_visible then return rpad('*', length(l_clean), '*'); end if;
    return '**** ' || substr(l_clean, -p_visible);
  end mask_tail;

  function slugify(p_text in varchar2, p_max in pls_integer default 40) return varchar2 is
    l_s varchar2(4000);
  begin
    l_s := lower(convert(p_text, 'US7ASCII'));
    l_s := regexp_replace(l_s, '[^a-z0-9]+', '-');
    l_s := trim(both '-' from l_s);
    l_s := substr(l_s, 1, p_max);
    l_s := trim(both '-' from l_s);
    if l_s is null or length(l_s) < 3 then
      l_s := 'org-' || lower(rawtohex(dbms_crypto.randombytes(3)));
    end if;
    return l_s;
  end slugify;

  function is_valid_email(p_email in varchar2) return boolean is
  begin
    return p_email is not null and length(p_email) <= 320
       and regexp_like(p_email, '^[A-Za-z0-9.!#$%&''*+/=?^_`{|}~-]+@[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)+$')
       and substr(p_email, 1, 1) <> '.' and instr(p_email, '.@') = 0
       and instr(p_email, '..') = 0;
  end is_valid_email;

  function split_ids(p_list in varchar2) return sys.odcinumberlist is
    l_out sys.odcinumberlist := sys.odcinumberlist();
    l_tok varchar2(100);
    i     pls_integer := 1;
  begin
    loop
      l_tok := regexp_substr(p_list, '[^:,]+', 1, i);
      exit when l_tok is null;
      l_out.extend; l_out(l_out.count) := to_number(trim(l_tok));
      i := i + 1;
    end loop;
    return l_out;
  end split_ids;

  procedure assert_no_cycle(p_table in varchar2, p_pk_col in varchar2, p_parent_col in varchar2, p_id in number) is
    l_tab    varchar2(130) := dbms_assert.simple_sql_name(p_table);
    l_pk     varchar2(130) := dbms_assert.simple_sql_name(p_pk_col);
    l_par    varchar2(130) := dbms_assert.simple_sql_name(p_parent_col);
    l_cur    number := p_id;
    l_next   number;
    l_tenant number;
    l_ptenant number;
    l_steps  pls_integer := 0;
  begin
    execute immediate 'select tenant_id from ' || l_tab || ' where ' || l_pk || ' = :1' into l_tenant using p_id;
    loop
      execute immediate 'select ' || l_par || ' from ' || l_tab || ' where ' || l_pk || ' = :1' into l_next using l_cur;
      exit when l_next is null;
      if l_next = p_id then raise_error('VAL-011'); end if;
      -- a parent must belong to the same tenant (or be a platform row for extension tables)
      execute immediate 'select tenant_id from ' || l_tab || ' where ' || l_pk || ' = :1' into l_ptenant using l_next;
      if l_ptenant is not null and (l_tenant is null or l_ptenant <> l_tenant) then
        raise_error('SEC-002');
      end if;
      l_cur := l_next;
      l_steps := l_steps + 1;
      if l_steps > 100 then raise_error('VAL-011'); end if;
    end loop;
  exception when no_data_found then
    null; -- row deleted in the same statement
  end assert_no_cycle;

  procedure assert_safe_template(p_text in clob) is
  begin
    if p_text is null then return; end if;
    if regexp_like(p_text, '<\s*(script|style|iframe|object|embed|link|meta|form|base|svg)', 'i')
       or regexp_like(p_text, '\son[a-z]+\s*=', 'i')
       or regexp_like(p_text, '(javascript|vbscript|data)\s*:', 'i')
       or regexp_like(p_text, '&[A-Z0-9_$]+\.', 'i')      -- APEX substitution syntax
       or regexp_like(p_text, '#(APP|APEX|THEME|WORKSPACE)_[A-Z_]*#', 'i') then
      raise_error('VAL-013');
    end if;
  end assert_safe_template;

  procedure assert_safe_webhook_url(p_url in varchar2) is
    l_host varchar2(400);
  begin
    if not regexp_like(p_url, '^https://[^/?#@\s]+(/[^\s]*)?$', 'i') then
      raise_error('VAL-012');
    end if;
    l_host := lower(regexp_substr(p_url, '^https://([^/:?#]+)', 1, 1, 'i', 1));
    if l_host in ('localhost', 'metadata.google.internal')
       or l_host like '%.local' or l_host like '%.internal' or l_host like '%.localhost'
       or regexp_like(l_host, '^[0-9.]+$')        -- raw IPv4 literals are not allowed
       or instr(l_host, '[') > 0 or instr(l_host, ':') > 0 then
      raise_error('VAL-012');
    end if;
    if regexp_like(p_url, '^https://[^/]+:([0-9]+)') and
       to_number(regexp_substr(p_url, '^https://[^/]+:([0-9]+)', 1, 1, null, 1)) not in (443, 8443) then
      raise_error('VAL-012');
    end if;
  end assert_safe_webhook_url;

  procedure assert_integration_allowed(p_type in varchar2) is
  begin
    if p_type = 'AI' and not setting_bool('AI_PAID_USAGE_ENABLED') then
      raise_error('VAL-014');
    elsif p_type = 'PAYMENT' and not setting_bool('LIVE_PAYMENTS_ENABLED') then
      raise_error('SUB-004');
    elsif p_type not in ('AI', 'PAYMENT') and not setting_bool('EXTERNAL_INTEGRATIONS_ENABLED') then
      raise_error('VAL-014');
    end if;
  end assert_integration_allowed;

  function render_placeholders(p_template in clob, p_params in json_object_t, p_html in boolean) return clob is
    l_out  clob := p_template;
    l_keys json_key_list;
    l_val  varchar2(32767);
  begin
    if p_params is null then return l_out; end if;
    l_keys := p_params.get_keys;
    if l_keys is not null then
      for i in 1 .. l_keys.count loop
        l_val := p_params.get_string(l_keys(i));
        if p_html and l_keys(i) not like '%\_URL' escape '\' then
          l_val := dbms_xmlgen.convert(l_val);   -- XML/HTML entity escaping
        elsif p_html then
          if not regexp_like(l_val, '^https://', 'i') then l_val := '#'; end if;
          l_val := dbms_xmlgen.convert(l_val);
        end if;
        l_out := replace(l_out, '#' || upper(l_keys(i)) || '#', l_val);
      end loop;
    end if;
    return l_out;
  end render_placeholders;

  function install_done(p_component in varchar2) return boolean is
    l_cnt pls_integer;
  begin
    select count(*) into l_cnt from saas_install_info where component_code = p_component;
    return l_cnt > 0;
  end install_done;

  procedure note_seed_error(p_component in varchar2, p_error in varchar2) is
  begin
    g_seed_err(p_component) := case when g_seed_err.exists(p_component) then g_seed_err(p_component) else 0 end + 1;
    dbms_output.put_line('SEED ERROR in ' || p_component || ': ' || substr(p_error, 1, 400));
  end note_seed_error;

  function seed_errors(p_component in varchar2) return pls_integer is
  begin
    return case when g_seed_err.exists(p_component) then g_seed_err(p_component) else 0 end;
  end seed_errors;

  procedure mark_installed(p_component in varchar2, p_version in varchar2, p_notes in varchar2 default null) is
  begin
    insert into saas_install_info (component_code, component_version, installed_at, installed_by, notes)
    values (p_component, p_version, sys_extract_utc(systimestamp), sys_context('USERENV', 'SESSION_USER'), p_notes);
  end mark_installed;

end saas_util;
/
