create or replace package saas_audit authid definer as
  /* Row change audit, security events, login history, abuse signals and genuine activity tracking.
     Passwords, OTPs, secrets and other sensitive columns are never passed to this package. */
  procedure add(p_chg in out nocopy json_object_t, p_col in varchar2, p_old in varchar2, p_new in varchar2, p_op in varchar2);
  procedure add(p_chg in out nocopy json_object_t, p_col in varchar2, p_old in number, p_new in number, p_op in varchar2);
  procedure add(p_chg in out nocopy json_object_t, p_col in varchar2, p_old in date, p_new in date, p_op in varchar2);
  procedure add(p_chg in out nocopy json_object_t, p_col in varchar2, p_old in timestamp, p_new in timestamp, p_op in varchar2);
  procedure add_lob_flag(p_chg in out nocopy json_object_t, p_col in varchar2, p_old in boolean, p_new in boolean, p_op in varchar2);
  procedure write_change(p_entity in varchar2, p_entity_id in varchar2, p_op in varchar2, p_tenant_id in number,
                         p_company_id in number, p_branch_id in number, p_chg in out nocopy json_object_t);

  function client_ip return varchar2;
  function ip_hash(p_ip in varchar2 default null) return raw;
  function user_agent return varchar2;

  procedure security_event(p_type in varchar2, p_severity in varchar2, p_detail in varchar2,
                           p_tenant_id in number default null, p_user_id in number default null);
  procedure login_event(p_event in varchar2, p_user_id in number, p_email in varchar2,
                        p_reason in varchar2 default null, p_tenant_id in number default null);
  procedure abuse_event(p_type in varchar2, p_subject in varchar2, p_detail in varchar2, p_score in number default 1);
  procedure log_activity(p_type in varchar2, p_description in varchar2 default null, p_page_id in number default null);
  -- installation only: bulk reference-data loads are recorded once in SAAS_INSTALL_INFO instead of row by row
  procedure suppress_for_install(p_on in boolean);
end saas_audit;
/
create or replace package body saas_audit as
  g_suppress boolean := false;

  procedure suppress_for_install(p_on in boolean) is
  begin
    if saas_ctx.apex_session_id is not null then
      raise_application_error(-20202, 'Not available inside an APEX request.');
    end if;
    g_suppress := p_on;
  end suppress_for_install;

  function changed(p_old in varchar2, p_new in varchar2) return boolean is
  begin
    return (p_old is null and p_new is not null) or (p_old is not null and p_new is null) or p_old <> p_new;
  end changed;

  procedure put_pair(p_chg in out nocopy json_object_t, p_col in varchar2, p_old in varchar2, p_new in varchar2, p_op in varchar2) is
    l_pair json_object_t;
  begin
    if p_op = 'I' then
      if p_new is not null then p_chg.put(p_col, p_new); end if;
    elsif p_op = 'D' then
      if p_old is not null then p_chg.put(p_col, p_old); end if;
    elsif changed(p_old, p_new) then
      l_pair := json_object_t();
      l_pair.put('old', p_old);
      l_pair.put('new', p_new);
      p_chg.put(p_col, l_pair);
    end if;
  end put_pair;

  procedure add(p_chg in out nocopy json_object_t, p_col in varchar2, p_old in varchar2, p_new in varchar2, p_op in varchar2) is
  begin
    put_pair(p_chg, p_col, substr(p_old, 1, 1000), substr(p_new, 1, 1000), p_op);
  end add;

  procedure add(p_chg in out nocopy json_object_t, p_col in varchar2, p_old in number, p_new in number, p_op in varchar2) is
  begin
    put_pair(p_chg, p_col, to_char(p_old, 'TM9', 'NLS_NUMERIC_CHARACTERS=''.,'''),
             to_char(p_new, 'TM9', 'NLS_NUMERIC_CHARACTERS=''.,'''), p_op);
  end add;

  procedure add(p_chg in out nocopy json_object_t, p_col in varchar2, p_old in date, p_new in date, p_op in varchar2) is
  begin
    put_pair(p_chg, p_col, to_char(p_old, 'YYYY-MM-DD"T"HH24:MI:SS'), to_char(p_new, 'YYYY-MM-DD"T"HH24:MI:SS'), p_op);
  end add;

  procedure add(p_chg in out nocopy json_object_t, p_col in varchar2, p_old in timestamp, p_new in timestamp, p_op in varchar2) is
  begin
    put_pair(p_chg, p_col, to_char(p_old, 'YYYY-MM-DD"T"HH24:MI:SS.FF3'), to_char(p_new, 'YYYY-MM-DD"T"HH24:MI:SS.FF3'), p_op);
  end add;

  procedure add_lob_flag(p_chg in out nocopy json_object_t, p_col in varchar2, p_old in boolean, p_new in boolean, p_op in varchar2) is
  begin
    if p_op = 'I' and p_new then p_chg.put(p_col, '(file)');
    elsif p_op = 'U' and nvl(p_old, false) <> nvl(p_new, false) then
      p_chg.put(p_col, case when p_new then '(file added)' else '(file removed)' end);
    end if;
  end add_lob_flag;

  procedure write_change(p_entity in varchar2, p_entity_id in varchar2, p_op in varchar2, p_tenant_id in number,
                         p_company_id in number, p_branch_id in number, p_chg in out nocopy json_object_t) is
    l_doc clob;
  begin
    if g_suppress and saas_ctx.is_system then
      return;
    end if;
    if p_op = 'U' and p_chg.get_size = 0 then
      return;   -- nothing meaningful changed
    end if;
    l_doc := p_chg.to_clob;   -- object methods cannot be called inside SQL
    insert into saas_audit_log (tenant_id, company_id, branch_id, entity_name, entity_id, operation,
                                changed_fields, performed_by, apex_session_id)
    values (p_tenant_id, p_company_id, p_branch_id, p_entity, p_entity_id, p_op,
            l_doc, saas_ctx.app_user, saas_ctx.apex_session_id);
  end write_change;

  function client_ip return varchar2 is
    l_ip varchar2(200);
    l_fwd varchar2(4000);
  begin
    -- Outside an ORDS/APEX web request the OWA CGI environment is not initialized.
    begin
      l_ip := owa_util.get_cgi_env('REMOTE_ADDR');
      if saas_util.setting_bool('TRUST_X_FORWARDED_FOR') then
        l_fwd := owa_util.get_cgi_env('X-FORWARDED-FOR');
        if l_fwd is not null then l_ip := trim(regexp_substr(l_fwd, '[^,]+', 1, 1)); end if;
      end if;
    exception when value_error then
      l_ip := null;
    end;
    return substr(l_ip, 1, 60);
  end client_ip;

  function ip_hash(p_ip in varchar2 default null) return raw is
    l_ip varchar2(200) := coalesce(p_ip, client_ip);
  begin
    if l_ip is null then return null; end if;
    return saas_crypto.hmac('IP', l_ip);
  end ip_hash;

  function user_agent return varchar2 is
  begin
    return substr(owa_util.get_cgi_env('HTTP_USER_AGENT'), 1, 400);
  exception when value_error then
    return null;
  end user_agent;

  procedure security_event(p_type in varchar2, p_severity in varchar2, p_detail in varchar2,
                           p_tenant_id in number default null, p_user_id in number default null) is
    pragma autonomous_transaction;
  begin
    insert into saas_security_events (tenant_id, user_id, event_type, severity, detail, ip_hash)
    values (coalesce(p_tenant_id, saas_ctx.tenant_id), coalesce(p_user_id, saas_ctx.user_id), p_type, p_severity,
            substr(p_detail, 1, 2000), ip_hash);
    commit;
  end security_event;

  procedure login_event(p_event in varchar2, p_user_id in number, p_email in varchar2,
                        p_reason in varchar2 default null, p_tenant_id in number default null) is
    pragma autonomous_transaction;
    l_ip varchar2(200) := client_ip;
  begin
    insert into saas_login_history (user_id, tenant_id, email_hash, event_type, failure_reason, ip_hash, ip_masked,
                                    user_agent, apex_session_id)
    values (p_user_id, p_tenant_id, case when p_email is not null then saas_crypto.hmac('EMAIL', lower(trim(p_email))) end,
            p_event, p_reason, ip_hash(l_ip), saas_util.mask_ip(l_ip), user_agent, saas_ctx.apex_session_id);
    commit;
  end login_event;

  procedure abuse_event(p_type in varchar2, p_subject in varchar2, p_detail in varchar2, p_score in number default 1) is
    pragma autonomous_transaction;
  begin
    insert into saas_abuse_events (event_type, subject_hash, ip_hash, score, detail)
    values (p_type, case when p_subject is not null then saas_crypto.hmac('EMAIL', lower(trim(p_subject))) end,
            ip_hash, p_score, substr(p_detail, 1, 1000));
    commit;
  end abuse_event;

  procedure log_activity(p_type in varchar2, p_description in varchar2 default null, p_page_id in number default null) is
    l_tenant number := saas_ctx.tenant_id;
    l_user   number := saas_ctx.user_id;
  begin
    if l_user is null then return; end if;   -- only genuine authenticated activity counts
    insert into saas_activity_log (tenant_id, company_id, user_id, activity_type, page_id, description)
    values (l_tenant, saas_ctx.company_id, l_user, p_type, p_page_id, substr(p_description, 1, 1000));
    if l_tenant is not null then
      saas_ctx.begin_system;   -- activity stamping is a platform action, not a user edit
      update saas_tenants set last_activity_at = sys_extract_utc(systimestamp)
       where tenant_id = l_tenant
         and (last_activity_at is null or last_activity_at < sys_extract_utc(systimestamp) - interval '5' minute);
      update saas_tenant_users set last_activity_at = sys_extract_utc(systimestamp)
       where tenant_id = l_tenant and user_id = l_user
         and (last_activity_at is null or last_activity_at < sys_extract_utc(systimestamp) - interval '5' minute);
      saas_ctx.end_system;
    end if;
  exception
    when others then
      saas_ctx.end_system;   -- restore the caller's privilege level, then re-raise unchanged
      raise;
  end log_activity;

end saas_audit;
/
