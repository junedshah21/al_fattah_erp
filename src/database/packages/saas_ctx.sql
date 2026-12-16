create or replace package saas_ctx authid definer as
  /* Trusted request context.
     The tenant/company/branch of a request is NEVER taken from the browser.
     It is loaded from SAAS_USER_SESSIONS, keyed by the APEX engine's own
     APEX$SESSION context, and re-validated against live membership data on
     every request.  Writes are stamped from here by the generated triggers. */

  procedure init_request;                    -- APEX "Initialization PL/SQL Code"
  procedure clear;                           -- APEX "Cleanup PL/SQL Code"

  function apex_session_id return number;
  function user_id return number;
  function tenant_id return number;
  function company_id return number;
  function branch_id return number;
  function app_user return varchar2;
  function is_platform_admin return varchar2;  -- 'Y' / 'N'
  function platform_role return varchar2;
  function platform_read_allowed return varchar2;
  function is_system return boolean;
  function has_workspace return varchar2;      -- 'Y' when tenant + company are selected

  -- workspace selection (values are validated server-side)
  procedure bind_session(p_user_id in number);
  procedure set_workspace(p_tenant_id in number, p_company_id in number, p_branch_id in number default null);
  procedure clear_workspace;

  -- write resolution used by generated triggers
  function resolve_write_tenant(p_tenant_id in number) return number;
  function resolve_write_company(p_company_id in number) return number;
  function resolve_ext_tenant(p_tenant_id in number) return number;

  -- trusted internal operations (provisioning, scheduled jobs)
  procedure begin_system;
  procedure end_system;

  -- test harness only: refuses to run inside an APEX web request
  procedure set_test_context(p_user_id in number, p_tenant_id in number default null,
                             p_company_id in number default null, p_branch_id in number default null);
  procedure clear_test_context;
end saas_ctx;
/
create or replace package body saas_ctx as
  g_loaded_session number;
  g_loaded         boolean := false;
  g_user_id        number;
  g_tenant_id      number;
  g_company_id     number;
  g_branch_id      number;
  g_user_email     varchar2(320);
  g_platform_role  varchar2(20);
  g_system_depth   pls_integer := 0;
  g_test_mode      boolean := false;

  function apex_session_id return number is
  begin
    return to_number(sys_context('APEX$SESSION', 'APP_SESSION'));
  exception when value_error then
    return null;
  end apex_session_id;

  procedure reset_state is
  begin
    g_loaded_session := null; g_loaded := false;
    g_user_id := null; g_tenant_id := null; g_company_id := null; g_branch_id := null;
    g_user_email := null; g_platform_role := null;
  end reset_state;

  procedure load_platform_role is
  begin
    select pa.admin_role into g_platform_role
      from saas_platform_admins pa
     where pa.user_id = g_user_id and pa.status = 'ACTIVE';
  exception when no_data_found then
    g_platform_role := null;
  end load_platform_role;

  procedure load(p_session in number) is
    l_user_status   saas_users.status%type;
    l_tenant_status saas_tenants.status%type;
    l_member_status saas_tenant_users.status%type;
    l_ok            varchar2(1);
  begin
    reset_state;
    g_loaded_session := p_session;
    g_loaded := true;
    begin
      select s.user_id, s.tenant_id, s.company_id, s.branch_id
        into g_user_id, g_tenant_id, g_company_id, g_branch_id
        from saas_user_sessions s
       where s.apex_session_id = p_session
         and s.status = 'ACTIVE';
    exception when no_data_found then
      return;   -- public or unbound session: no identity, no tenant
    end;
    select u.status, u.email into l_user_status, g_user_email from saas_users u where u.user_id = g_user_id;
    if l_user_status <> 'ACTIVE' then
      reset_state; g_loaded_session := p_session; g_loaded := true;
      return;
    end if;
    load_platform_role;
    if g_tenant_id is not null then
      begin
        select t.status, tu.status into l_tenant_status, l_member_status
          from saas_tenants t
          join saas_tenant_users tu on tu.tenant_id = t.tenant_id and tu.user_id = g_user_id
         where t.tenant_id = g_tenant_id;
      exception when no_data_found then
        l_member_status := 'NONE';
      end;
      if l_member_status <> 'ACTIVE' or l_tenant_status not in ('ACTIVE', 'READ_ONLY') then
        g_tenant_id := null; g_company_id := null; g_branch_id := null;
      elsif g_company_id is not null then
        l_ok := saas_authz.company_access(g_company_id);
        if l_ok <> 'Y' then
          g_company_id := null; g_branch_id := null;
        elsif g_branch_id is not null and saas_authz.branch_access(g_company_id, g_branch_id) <> 'Y' then
          g_branch_id := null;
        end if;
      end if;
    end if;
  end load;

  procedure ensure_loaded is
    l_sess number;
  begin
    if g_test_mode then return; end if;
    l_sess := apex_session_id;
    if l_sess is null then
      if g_loaded_session is not null then reset_state; end if;
      return;
    end if;
    if not g_loaded or g_loaded_session <> l_sess then
      load(l_sess);
    end if;
  end ensure_loaded;

  procedure init_request is
    l_sess number := apex_session_id;
  begin
    g_system_depth := 0;
    if l_sess is not null and not g_test_mode then
      load(l_sess);
      if g_user_id is not null then
        update saas_user_sessions set last_seen_at = sys_extract_utc(systimestamp)
         where apex_session_id = l_sess
           and (last_seen_at is null or last_seen_at < sys_extract_utc(systimestamp) - interval '1' minute);
      end if;
    end if;
  end init_request;

  procedure clear is
  begin
    if not g_test_mode then reset_state; end if;
    g_system_depth := 0;
  end clear;

  function user_id return number is begin ensure_loaded; return g_user_id; end;
  function tenant_id return number is begin ensure_loaded; return g_tenant_id; end;
  function company_id return number is begin ensure_loaded; return g_company_id; end;
  function branch_id return number is begin ensure_loaded; return g_branch_id; end;
  function platform_role return varchar2 is begin ensure_loaded; return g_platform_role; end;

  function is_platform_admin return varchar2 is
  begin
    ensure_loaded;
    return case when g_platform_role is not null then 'Y' else 'N' end;
  end is_platform_admin;

  function platform_read_allowed return varchar2 is
  begin
    return case when is_system or is_platform_admin = 'Y' then 'Y' else 'N' end;
  end platform_read_allowed;

  function has_workspace return varchar2 is
  begin
    ensure_loaded;
    return case when g_tenant_id is not null and g_company_id is not null then 'Y' else 'N' end;
  end has_workspace;

  function app_user return varchar2 is
  begin
    ensure_loaded;
    return coalesce(sys_context('APEX$SESSION', 'APP_USER'), g_user_email,
                    'SYSTEM:' || sys_context('USERENV', 'SESSION_USER'));
  end app_user;

  function is_system return boolean is
  begin
    return g_system_depth > 0;
  end is_system;

  procedure begin_system is begin g_system_depth := g_system_depth + 1; end;
  procedure end_system is begin g_system_depth := greatest(g_system_depth - 1, 0); end;

  procedure bind_session(p_user_id in number) is
    l_sess number := apex_session_id;
  begin
    if l_sess is null then
      raise_application_error(-20201, 'bind_session requires an APEX session.');
    end if;
    update saas_user_sessions
       set status = 'ENDED', revoke_reason = 'Superseded'
     where apex_session_id = l_sess and user_id <> p_user_id and status = 'ACTIVE';
    merge into saas_user_sessions s
    using (select l_sess sid from dual) src on (s.apex_session_id = src.sid)
     when matched then update set s.user_id = p_user_id, s.status = 'ACTIVE', s.last_seen_at = sys_extract_utc(systimestamp)
     when not matched then insert (apex_session_id, app_id, user_id, status, last_seen_at, user_agent)
          values (l_sess, to_number(sys_context('APEX$SESSION', 'APP_ID')), p_user_id, 'ACTIVE',
                  sys_extract_utc(systimestamp), substr(owa_util.get_cgi_env('HTTP_USER_AGENT'), 1, 400));
    g_loaded := false;
  end bind_session;

  procedure set_workspace(p_tenant_id in number, p_company_id in number, p_branch_id in number default null) is
    l_cnt pls_integer;
    l_sess number := apex_session_id;
  begin
    ensure_loaded;
    if g_user_id is null then saas_util.raise_error('SEC-001'); end if;
    -- membership and tenant state
    select count(*) into l_cnt
      from saas_tenant_users tu join saas_tenants t on t.tenant_id = tu.tenant_id
     where tu.tenant_id = p_tenant_id and tu.user_id = g_user_id and tu.status = 'ACTIVE'
       and t.status in ('ACTIVE', 'READ_ONLY');
    if l_cnt = 0 then
      saas_audit.security_event('WORKSPACE_DENIED', 'MEDIUM', 'Workspace selection rejected for tenant ' || p_tenant_id, p_tenant_id);
      saas_util.raise_error('SEC-002');
    end if;
    -- temporarily adopt the tenant to evaluate company/branch access with the same rules as everywhere else
    g_tenant_id := p_tenant_id; g_company_id := null; g_branch_id := null;
    select count(*) into l_cnt from saas_companies where tenant_id = p_tenant_id and company_id = p_company_id and status = 'ACTIVE';
    if l_cnt = 0 or saas_authz.company_access(p_company_id) <> 'Y' then
      g_tenant_id := null;
      saas_util.raise_error('SEC-006');
    end if;
    if p_branch_id is not null then
      select count(*) into l_cnt from saas_branches
       where tenant_id = p_tenant_id and company_id = p_company_id and branch_id = p_branch_id and status = 'ACTIVE';
      if l_cnt = 0 or saas_authz.branch_access(p_company_id, p_branch_id) <> 'Y' then
        g_tenant_id := null;
        saas_util.raise_error('SEC-007');
      end if;
    end if;
    if g_test_mode then
      g_tenant_id := p_tenant_id; g_company_id := p_company_id; g_branch_id := p_branch_id;
      return;
    end if;
    update saas_user_sessions
       set tenant_id = p_tenant_id, company_id = p_company_id, branch_id = p_branch_id
     where apex_session_id = l_sess and user_id = g_user_id and status = 'ACTIVE';
    update saas_users set last_tenant_id = p_tenant_id, last_company_id = p_company_id, last_branch_id = p_branch_id
     where user_id = g_user_id;
    g_loaded := false;
    ensure_loaded;
  end set_workspace;

  procedure clear_workspace is
    l_sess number := saas_ctx.apex_session_id;
  begin
    update saas_user_sessions s set s.tenant_id = null, s.company_id = null, s.branch_id = null
     where s.apex_session_id = l_sess;
    g_loaded := false;
  end clear_workspace;

  function resolve_write_tenant(p_tenant_id in number) return number is
  begin
    if is_system then
      if p_tenant_id is null then saas_util.raise_error('SEC-001'); end if;
      return p_tenant_id;
    end if;
    ensure_loaded;
    if g_tenant_id is null then saas_util.raise_error('SEC-001'); end if;
    if p_tenant_id is not null and p_tenant_id <> g_tenant_id then
      saas_audit.security_event('CROSS_TENANT_WRITE', 'HIGH',
        'Write attempted for tenant ' || p_tenant_id || ' from tenant ' || g_tenant_id, g_tenant_id);
      saas_util.raise_error('SEC-002');
    end if;
    return g_tenant_id;
  end resolve_write_tenant;

  function resolve_write_company(p_company_id in number) return number is
  begin
    if is_system then
      if p_company_id is null then saas_util.raise_error('SEC-006'); end if;
      return p_company_id;
    end if;
    ensure_loaded;
    if g_company_id is null then saas_util.raise_error('SEC-001'); end if;
    if p_company_id is not null and p_company_id <> g_company_id then
      if saas_authz.company_access(p_company_id) <> 'Y' then
        saas_audit.security_event('CROSS_COMPANY_WRITE', 'HIGH', 'Write attempted for company ' || p_company_id, g_tenant_id);
        saas_util.raise_error('SEC-006');
      end if;
      return p_company_id;
    end if;
    return g_company_id;
  end resolve_write_company;

  function resolve_ext_tenant(p_tenant_id in number) return number is
  begin
    if is_system then return p_tenant_id; end if;
    ensure_loaded;
    if g_tenant_id is null and g_platform_role is not null then
      return null;   -- platform-owned row created from the platform administration area
    end if;
    return resolve_write_tenant(p_tenant_id);
  end resolve_ext_tenant;

  procedure set_test_context(p_user_id in number, p_tenant_id in number default null,
                             p_company_id in number default null, p_branch_id in number default null) is
  begin
    if apex_session_id is not null then
      raise_application_error(-20202, 'Test context is not available inside an APEX request.');
    end if;
    reset_state;
    g_test_mode := true;
    g_loaded := true;
    g_user_id := p_user_id; g_tenant_id := p_tenant_id; g_company_id := p_company_id; g_branch_id := p_branch_id;
    if p_user_id is not null then
      select email into g_user_email from saas_users where user_id = p_user_id;
      load_platform_role;
    end if;
  end set_test_context;

  procedure clear_test_context is
  begin
    g_test_mode := false;
    reset_state;
    g_system_depth := 0;
  end clear_test_context;

end saas_ctx;
/
