create or replace package saas_authz authid definer as
  /* Server-side authorization: role permissions with tenant/company/branch scope,
     deny policies, subscription write state, page access and anti-escalation rules. */
  function has_perm(p_resource in varchar2, p_action in varchar2,
                    p_company_id in number default null, p_branch_id in number default null) return varchar2;
  function can(p_resource in varchar2, p_action in varchar2) return boolean;          -- current company context
  function can_y(p_resource in varchar2, p_action in varchar2) return varchar2;       -- 'Y' / 'N' form of can (SQL, conditions)
  function is_owner(p_user_id in number default null) return varchar2;
  function tenant_wide_access return varchar2;
  function company_access(p_company_id in number) return varchar2;
  function branch_access(p_company_id in number, p_branch_id in number) return varchar2;
  function can_access_page(p_page_id in number) return boolean;
  function page_access_y(p_page_id in number) return varchar2;
  -- Y when the current user holds p_action on the resource that protects the page (page registry);
  -- used by the generic authorization schemes for create / edit / delete / export buttons
  function page_perm_y(p_page_id in number, p_action in varchar2) return varchar2;

  procedure assert_perm(p_resource in varchar2, p_action in varchar2);
  procedure assert_write(p_resource in varchar2, p_action in varchar2, p_tenant_id in number,
                         p_company_id in number, p_branch_id in number);
  procedure assert_ext_write(p_resource in varchar2, p_action in varchar2, p_tenant_id in number, p_company_id in number);
  procedure assert_platform_write(p_resource in varchar2);
  procedure assert_platform(p_min_role in varchar2 default 'READ_ONLY');

  procedure assert_company_member(p_tenant_id in number, p_user_id in number, p_company_id in number);
  procedure assert_can_grant_permission(p_permission_code in varchar2);
  procedure assert_role_perm_change(p_role_id in number, p_permission_code in varchar2);
  procedure assert_can_grant_role(p_role_id in number, p_user_id in number);
  procedure assert_owner_flag_change;
  procedure reset_cache;
end saas_authz;
/
create or replace package body saas_authz as
  type t_cache is table of varchar2(1) index by varchar2(400);
  g_cache     t_cache;
  g_cache_key varchar2(200);

  procedure reset_cache is
  begin
    g_cache.delete;
    g_cache_key := null;
  end reset_cache;

  procedure check_cache_scope is
    l_key varchar2(200) := saas_ctx.apex_session_id || '|' || saas_ctx.user_id || '|' || saas_ctx.tenant_id;
  begin
    if g_cache_key is null or g_cache_key <> l_key then
      g_cache.delete;
      g_cache_key := l_key;
    end if;
  end check_cache_scope;

  function is_owner(p_user_id in number default null) return varchar2 is
    l_cnt pls_integer;
  begin
    select count(*) into l_cnt
      from saas_user_roles ur join saas_roles r on r.role_id = ur.role_id
     where ur.tenant_id = saas_ctx.tenant_id and ur.user_id = coalesce(p_user_id, saas_ctx.user_id)
       and ur.status = 'ACTIVE' and r.status = 'ACTIVE' and r.is_owner_role = 'Y';
    return case when l_cnt > 0 then 'Y' else 'N' end;
  end is_owner;

  function denied_by_policy(p_resource in varchar2, p_action in varchar2) return boolean is
    l_cnt pls_integer;
  begin
    select count(*) into l_cnt
      from saas_access_policies p
     where p.tenant_id = saas_ctx.tenant_id
       and p.status = 'ACTIVE'
       and trunc(sysdate) between nvl(p.valid_from, date '1900-01-01') and nvl(p.valid_to, date '9999-12-31')
       and (p.resource_code is null or p.resource_code = p_resource)
       and ( (p.policy_type = 'DENY_RESOURCE')
          or (p.policy_type = 'DENY_EXPORT' and p_action = 'EXPORT')
          or (p.policy_type = 'READ_ONLY' and p_action not in ('VIEW', 'EXPORT')) )
       and ( (p.target_type = 'USER' and p.target_user_id = saas_ctx.user_id)
          or (p.target_type = 'ROLE' and p.target_role_id in
                (select ur.role_id from saas_user_roles ur
                  where ur.tenant_id = p.tenant_id and ur.user_id = saas_ctx.user_id and ur.status = 'ACTIVE')) );
    return l_cnt > 0;
  end denied_by_policy;

  function eval_perm(p_resource in varchar2, p_action in varchar2, p_company_id in number, p_branch_id in number) return varchar2 is
    l_cnt pls_integer;
  begin
    select count(*) into l_cnt
      from saas_user_roles ur
      join saas_roles r on r.role_id = ur.role_id and r.tenant_id = ur.tenant_id
     where ur.tenant_id = saas_ctx.tenant_id
       and ur.user_id = saas_ctx.user_id
       and ur.status = 'ACTIVE' and r.status = 'ACTIVE'
       and trunc(sysdate) between nvl(ur.valid_from, date '1900-01-01') and nvl(ur.valid_to, date '9999-12-31')
       and (ur.company_id is null or ur.company_id = p_company_id)
       and (ur.branch_id is null or ur.branch_id = p_branch_id)
       and ( r.is_owner_role = 'Y'
          or exists (select 1 from saas_role_permissions rp join saas_permissions p on p.permission_code = rp.permission_code
                      where rp.role_id = r.role_id and p.resource_code = p_resource
                        and (p.action_code = p_action
                             or p.action_code = 'ADMIN'
                             or (p.action_code = 'MANAGE' and p_action in ('VIEW', 'CREATE', 'EDIT', 'DEACTIVATE', 'EXPORT')))) );
    if l_cnt = 0 then return 'N'; end if;
    if denied_by_policy(p_resource, p_action) then return 'N'; end if;
    return 'Y';
  end eval_perm;

  function has_perm(p_resource in varchar2, p_action in varchar2,
                    p_company_id in number default null, p_branch_id in number default null) return varchar2 is
    l_key varchar2(400);
    l_res varchar2(1);
  begin
    if saas_ctx.is_system then return 'Y'; end if;
    if saas_ctx.user_id is null or saas_ctx.tenant_id is null then return 'N'; end if;
    check_cache_scope;
    l_key := p_resource || ':' || p_action || ':' || p_company_id || ':' || p_branch_id;
    if g_cache.exists(l_key) then return g_cache(l_key); end if;
    l_res := eval_perm(p_resource, p_action, p_company_id, p_branch_id);
    g_cache(l_key) := l_res;
    return l_res;
  end has_perm;

  function can(p_resource in varchar2, p_action in varchar2) return boolean is
  begin
    return has_perm(p_resource, p_action, saas_ctx.company_id, saas_ctx.branch_id) = 'Y'
        or has_perm(p_resource, p_action, saas_ctx.company_id, null) = 'Y';
  end can;

  function can_y(p_resource in varchar2, p_action in varchar2) return varchar2 is
  begin
    return case when can(p_resource, p_action) then 'Y' else 'N' end;
  end can_y;

  function tenant_wide_access return varchar2 is
    l_cnt pls_integer;
  begin
    if saas_ctx.is_system then return 'Y'; end if;
    select count(*) into l_cnt
      from saas_user_roles ur join saas_roles r on r.role_id = ur.role_id
     where ur.tenant_id = saas_ctx.tenant_id and ur.user_id = saas_ctx.user_id
       and ur.status = 'ACTIVE' and r.status = 'ACTIVE' and ur.company_id is null and ur.branch_id is null
       and trunc(sysdate) between nvl(ur.valid_from, date '1900-01-01') and nvl(ur.valid_to, date '9999-12-31');
    return case when l_cnt > 0 then 'Y' else 'N' end;
  end tenant_wide_access;

  function company_access(p_company_id in number) return varchar2 is
    l_cnt pls_integer;
  begin
    if saas_ctx.is_system then return 'Y'; end if;
    if p_company_id is null or saas_ctx.tenant_id is null then return 'N'; end if;
    if tenant_wide_access = 'Y' then
      select count(*) into l_cnt from saas_companies where tenant_id = saas_ctx.tenant_id and company_id = p_company_id;
      return case when l_cnt > 0 then 'Y' else 'N' end;
    end if;
    select count(*) into l_cnt from dual
     where exists (select 1 from saas_user_companies uc
                    where uc.tenant_id = saas_ctx.tenant_id and uc.user_id = saas_ctx.user_id
                      and uc.company_id = p_company_id and uc.status = 'ACTIVE')
        or exists (select 1 from saas_user_roles ur
                    where ur.tenant_id = saas_ctx.tenant_id and ur.user_id = saas_ctx.user_id
                      and ur.company_id = p_company_id and ur.status = 'ACTIVE');
    return case when l_cnt > 0 then 'Y' else 'N' end;
  end company_access;

  function branch_access(p_company_id in number, p_branch_id in number) return varchar2 is
    l_cnt pls_integer;
  begin
    if saas_ctx.is_system then return 'Y'; end if;
    if company_access(p_company_id) <> 'Y' then return 'N'; end if;
    if tenant_wide_access = 'Y' then return 'Y'; end if;
    select count(*) into l_cnt from dual
     where exists (select 1 from saas_user_roles ur
                    where ur.tenant_id = saas_ctx.tenant_id and ur.user_id = saas_ctx.user_id and ur.status = 'ACTIVE'
                      and ur.company_id = p_company_id and (ur.branch_id is null or ur.branch_id = p_branch_id))
        or exists (select 1 from saas_user_branches ub
                    where ub.tenant_id = saas_ctx.tenant_id and ub.user_id = saas_ctx.user_id
                      and ub.company_id = p_company_id and ub.branch_id = p_branch_id and ub.status = 'ACTIVE');
    return case when l_cnt > 0 then 'Y' else 'N' end;
  end branch_access;

  function can_access_page(p_page_id in number) return boolean is
    l_access saas_page_registry.access_type%type;
    l_perm   saas_page_registry.permission_code%type;
  begin
    begin
      select access_type, permission_code into l_access, l_perm from saas_page_registry where page_id = p_page_id;
    exception when no_data_found then
      return false;   -- unregistered pages are denied (fail closed)
    end;
    case l_access
      when 'PUBLIC' then return true;
      when 'AUTHENTICATED' then return saas_ctx.user_id is not null;
      when 'WORKSPACE' then return saas_ctx.has_workspace = 'Y';
      when 'PLATFORM' then return nvl(saas_ctx.platform_role, 'NONE') = 'SUPER_ADMIN';
      when 'PERMISSION' then
        return saas_ctx.has_workspace = 'Y'
           and can(regexp_substr(l_perm, '^[^:]+'), nvl(regexp_substr(l_perm, '[^:]+$'), 'VIEW'));
      else return false;
    end case;
  end can_access_page;

  function page_access_y(p_page_id in number) return varchar2 is
  begin
    return case when can_access_page(p_page_id) then 'Y' else 'N' end;
  end page_access_y;

  function page_perm_y(p_page_id in number, p_action in varchar2) return varchar2 is
    l_perm saas_page_registry.permission_code%type;
  begin
    select permission_code into l_perm from saas_page_registry where page_id = p_page_id and access_type = 'PERMISSION';
    return case when saas_ctx.has_workspace = 'Y' and can(regexp_substr(l_perm, '^[^:]+'), p_action) then 'Y' else 'N' end;
  exception when no_data_found then
    return 'N';
  end page_perm_y;

  procedure deny(p_code in varchar2, p_detail in varchar2, p_severity in varchar2 default 'LOW') is
  begin
    saas_audit.security_event('ACCESS_DENIED', p_severity, p_detail);
    saas_util.raise_error(p_code);
  end deny;

  procedure assert_perm(p_resource in varchar2, p_action in varchar2) is
  begin
    if saas_ctx.is_system then return; end if;
    if not can(p_resource, p_action) then
      deny('SEC-003', p_resource || ':' || p_action);
    end if;
  end assert_perm;

  procedure assert_write(p_resource in varchar2, p_action in varchar2, p_tenant_id in number,
                         p_company_id in number, p_branch_id in number) is
  begin
    if saas_ctx.is_system then return; end if;
    if saas_ctx.tenant_id is null or p_tenant_id is null or p_tenant_id <> saas_ctx.tenant_id then
      deny('SEC-002', 'Cross-tenant ' || p_action || ' on ' || p_resource, 'HIGH');
    end if;
    if has_perm(p_resource, p_action, p_company_id, p_branch_id) <> 'Y'
       and (p_branch_id is null or has_perm(p_resource, p_action, p_company_id, null) <> 'Y') then
      deny('SEC-003', p_resource || ':' || p_action);
    end if;
    if p_resource not like 'SUB.%' and p_resource not like 'HLP.%'
       and saas_subscription.is_writable(p_tenant_id) <> 'Y' then
      saas_util.raise_error('SUB-002');
    end if;
  end assert_write;

  procedure assert_ext_write(p_resource in varchar2, p_action in varchar2, p_tenant_id in number, p_company_id in number) is
  begin
    if saas_ctx.is_system then return; end if;
    if p_tenant_id is null then
      assert_platform_write(p_resource);
    else
      assert_write(p_resource, p_action, p_tenant_id, p_company_id, null);
    end if;
  end assert_ext_write;

  procedure assert_platform(p_min_role in varchar2 default 'READ_ONLY') is
    l_role varchar2(20) := saas_ctx.platform_role;
  begin
    if saas_ctx.is_system then return; end if;
    if l_role is null
       or (p_min_role = 'SUPER_ADMIN' and l_role <> 'SUPER_ADMIN')
       or (p_min_role = 'SUPPORT' and l_role not in ('SUPER_ADMIN', 'SUPPORT'))
       or (p_min_role = 'BILLING' and l_role not in ('SUPER_ADMIN', 'BILLING')) then
      deny('SEC-004', 'Platform role ' || p_min_role || ' required', 'MEDIUM');
    end if;
  end assert_platform;

  procedure assert_platform_write(p_resource in varchar2) is
  begin
    if saas_ctx.is_system then return; end if;
    if saas_ctx.platform_role is null and saas_ctx.tenant_id is not null then
      deny('SEC-005', 'Tenant write to platform-managed ' || p_resource, 'HIGH');
    end if;
    case
      when p_resource in ('PLT.SUPPORT', 'PLT.CONTENT') then assert_platform('SUPPORT');
      when p_resource in ('PLT.PLANS', 'PLT.BILLING') then assert_platform('BILLING');
      else assert_platform('SUPER_ADMIN');
    end case;
  end assert_platform_write;

  procedure assert_owner_flag_change is
  begin
    -- ownership is set at provisioning and moved only by the audited ownership-transfer procedure (system context)
    if saas_ctx.is_system then return; end if;
    deny('SEC-015', 'Ownership flag change attempt', 'HIGH');
  end assert_owner_flag_change;

  procedure assert_company_member(p_tenant_id in number, p_user_id in number, p_company_id in number) is
    l_cnt pls_integer;
  begin
    select count(*) into l_cnt from saas_user_companies
     where tenant_id = p_tenant_id and user_id = p_user_id and company_id = p_company_id and status = 'ACTIVE';
    if l_cnt = 0 then saas_util.raise_error('SEC-006'); end if;
  end assert_company_member;

  procedure assert_can_grant_permission(p_permission_code in varchar2) is
    l_res      saas_permissions.resource_code%type;
    l_act      saas_permissions.action_code%type;
    l_platform saas_permissions.is_platform%type;
  begin
    if saas_ctx.is_system then return; end if;
    select resource_code, action_code, is_platform into l_res, l_act, l_platform
      from saas_permissions where permission_code = p_permission_code;
    if l_platform = 'Y' then deny('SEC-009', 'Platform permission grant attempt ' || p_permission_code, 'HIGH'); end if;
    if is_owner = 'Y' then return; end if;
    if has_perm(l_res, l_act, null, null) <> 'Y' then
      deny('SEC-009', 'Escalation attempt: grant ' || p_permission_code, 'HIGH');
    end if;
  end assert_can_grant_permission;

  procedure assert_role_perm_change(p_role_id in number, p_permission_code in varchar2) is
    pragma autonomous_transaction;   -- reads committed role data (safe during cascaded deletes)
    l_system varchar2(1);
  begin
    if saas_ctx.is_system then commit; return; end if;
    begin
      select is_system into l_system from saas_roles where role_id = p_role_id;
    exception when no_data_found then
      l_system := 'N';
    end;
    commit;
    if l_system = 'Y' then saas_util.raise_error('SEC-008'); end if;
    assert_can_grant_permission(p_permission_code);
  end assert_role_perm_change;

  procedure assert_can_grant_role(p_role_id in number, p_user_id in number) is
    l_owner_role varchar2(1);
    l_missing    pls_integer;
  begin
    if saas_ctx.is_system then return; end if;
    select is_owner_role into l_owner_role from saas_roles where role_id = p_role_id and tenant_id = saas_ctx.tenant_id;
    if l_owner_role = 'Y' and is_owner <> 'Y' then deny('SEC-015', 'Owner role grant by non-owner', 'HIGH'); end if;
    if p_user_id = saas_ctx.user_id and is_owner <> 'Y' then deny('SEC-014', 'Self role change', 'HIGH'); end if;
    if is_owner = 'Y' then return; end if;
    select count(*) into l_missing
      from saas_role_permissions rp join saas_permissions p on p.permission_code = rp.permission_code
     where rp.role_id = p_role_id
       and has_perm(p.resource_code, p.action_code, null, null) <> 'Y';
    if l_missing > 0 then deny('SEC-009', 'Escalation attempt: role ' || p_role_id, 'HIGH'); end if;
  exception when no_data_found then
    saas_util.raise_error('SEC-013', 'ROLE');
  end assert_can_grant_role;

end saas_authz;
/
