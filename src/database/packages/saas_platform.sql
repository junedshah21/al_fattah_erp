create or replace package saas_platform authid definer as
  /* Platform administration bootstrap without any seeded password.
     1. The DBA runs 05_ADMIN_INITIALIZATION.sql in SQL Workshop / SQLcl:
          saas_platform.issue_admin_init_token('owner@example.com')  -> prints a one-time token (shown once)
        The token is stored only as an HMAC, expires after ADMIN_INIT_TOKEN_MINUTES (default 30) and is single use.
     2. The administrator opens the public "Initialize Administrator" page (9900), enters the email, the token
        and a new password. The account is created (or promoted) as SUPER_ADMIN.
     3. After the first successful initialization the page refuses further use unless a new token is issued
        directly in the database by the schema owner. */
  function  issue_admin_init_token(p_email in varchar2) return varchar2;
  procedure redeem_admin_init_token(p_email in varchar2, p_token in varchar2, p_full_name in varchar2,
                                    p_password in varchar2, p_confirm in varchar2);
  function  admin_init_open return varchar2;           -- 'Y' when an unexpired token exists
  procedure grant_admin(p_user_id in number, p_role in varchar2);
  procedure revoke_admin(p_user_id in number);
  function  grant_support_access(p_tenant_id in number, p_reason in varchar2, p_hours in pls_integer default 4) return number;
  -- Explicit consent binds one ticket to one named administrator; no workspace impersonation.
  function grant_ticket_access(p_tenant_id in number, p_ticket_id in number, p_admin_user_id in number,
                               p_reason in varchar2, p_hours in pls_integer default 4) return number;
  function ticket_access_y(p_ticket_id in number) return varchar2;
  procedure revoke_support_access(p_grant_id in number);
end saas_platform;
/
create or replace package body saas_platform as

  function token_hash(p_email in varchar2, p_token in varchar2) return raw is
  begin
    return saas_crypto.hmac('ADMIN-INIT', lower(trim(p_email)) || ':' || p_token);
  end token_hash;

  function issue_admin_init_token(p_email in varchar2) return varchar2 is
    l_token varchar2(100);
    l_hash  raw(32);
  begin
    if saas_ctx.apex_session_id is not null then
      saas_util.raise_error('SEC-010');      -- database-only operation; never from a web request
    end if;
    if not saas_util.is_valid_email(p_email) then saas_util.raise_error('VAL-002'); end if;
    update saas_admin_init_tokens set status = 'EXPIRED' where status = 'ISSUED';
    l_token := saas_crypto.random_token(24);
    l_hash := token_hash(p_email, l_token);
    insert into saas_admin_init_tokens (email, token_hash, issued_at, expires_at, status)
    values (lower(trim(p_email)), l_hash, saas_util.utc_now,
            saas_util.utc_now + numtodsinterval(nvl(saas_util.setting_num('ADMIN_INIT_TOKEN_MINUTES'), 30), 'MINUTE'), 'ISSUED');
    saas_audit.security_event('ADMIN_INIT_TOKEN_ISSUED', 'HIGH', 'Administrator initialization token issued');
    return l_token;
  end issue_admin_init_token;

  function admin_init_open return varchar2 is
    l_cnt pls_integer;
  begin
    select count(*) into l_cnt from saas_admin_init_tokens where status = 'ISSUED' and expires_at > saas_util.utc_now;
    return case when l_cnt > 0 then 'Y' else 'N' end;
  end admin_init_open;

  procedure redeem_admin_init_token(p_email in varchar2, p_token in varchar2, p_full_name in varchar2,
                                    p_password in varchar2, p_confirm in varchar2) is
    l_row  saas_admin_init_tokens%rowtype;
    l_user number;
    l_ip   varchar2(100) := saas_audit.client_ip;
  begin
    if l_ip is not null and not saas_ratelimit.hit('ADMIN_INIT_IP', l_ip, 5, 3600) then
      saas_util.raise_error('AUTH-012');
    end if;
    begin
      select * into l_row from saas_admin_init_tokens
       where status = 'ISSUED' and expires_at > saas_util.utc_now and email = lower(trim(p_email))
         for update;
    exception when no_data_found then
      saas_audit.security_event('ADMIN_INIT_REJECTED', 'HIGH', 'No valid initialization token');
      saas_util.raise_error('SEC-011');
    end;
    if not saas_crypto.secure_equals(token_hash(p_email, trim(p_token)), l_row.token_hash) then
      saas_audit.security_event('ADMIN_INIT_REJECTED', 'HIGH', 'Initialization token mismatch');
      saas_util.raise_error('SEC-011');
    end if;
    saas_password.assert_policy(p_password, p_confirm, p_email, p_full_name);
    saas_ctx.begin_system;
    begin
      select user_id into l_user from saas_users where email = lower(trim(p_email));
      update saas_users set password_hash = saas_password.hash(p_password), password_changed_at = saas_util.utc_now,
                            status = 'ACTIVE', email_verified_at = nvl(email_verified_at, saas_util.utc_now),
                            failed_login_count = 0, locked_until = null
       where user_id = l_user;
    exception when no_data_found then
      insert into saas_users (email, email_canonical, full_name, password_hash, password_changed_at, email_verified_at,
                              failed_login_count, language_code, theme_pref, mfa_enabled, is_test_user, status)
      values (lower(trim(p_email)), saas_trial.canonical_email(p_email), nvl(trim(p_full_name), 'Platform Administrator'),
              saas_password.hash(p_password), saas_util.utc_now, saas_util.utc_now, 0, 'en', 'SYSTEM', 'N', 'N', 'ACTIVE')
      returning user_id into l_user;
    end;
    merge into saas_platform_admins a using (select l_user usr_id from dual) s on (a.user_id = s.usr_id)
     when matched then update set a.admin_role = 'SUPER_ADMIN', a.status = 'ACTIVE', a.granted_by = 'ADMIN-INIT'
     when not matched then insert (user_id, admin_role, mfa_required, granted_by, status)
                           values (l_user, 'SUPER_ADMIN', 'N', 'ADMIN-INIT', 'ACTIVE');
    update saas_admin_init_tokens set status = 'USED', used_at = saas_util.utc_now where token_id = l_row.token_id;
    saas_ctx.end_system;
    saas_audit.security_event('ADMIN_INITIALIZED', 'HIGH', 'Platform administrator initialized', null, l_user);
  exception when others then
    saas_ctx.end_system;
    raise;
  end redeem_admin_init_token;

  procedure grant_admin(p_user_id in number, p_role in varchar2) is
  begin
    saas_authz.assert_platform('SUPER_ADMIN');
    if p_user_id = saas_ctx.user_id then saas_util.raise_error('SEC-014'); end if;
    merge into saas_platform_admins a using (select p_user_id usr_id from dual) s on (a.user_id = s.usr_id)
     when matched then update set a.admin_role = p_role, a.status = 'ACTIVE', a.granted_by = saas_ctx.app_user
     when not matched then insert (user_id, admin_role, mfa_required, granted_by, status)
                           values (p_user_id, p_role, 'N', saas_ctx.app_user, 'ACTIVE');
    saas_audit.security_event('PLATFORM_ADMIN_GRANTED', 'HIGH', 'Role ' || p_role || ' granted', null, p_user_id);
  end grant_admin;

  procedure revoke_admin(p_user_id in number) is
    l_cnt pls_integer;
  begin
    saas_authz.assert_platform('SUPER_ADMIN');
    select count(*) into l_cnt from saas_platform_admins
     where admin_role = 'SUPER_ADMIN' and status = 'ACTIVE' and user_id <> p_user_id;
    if l_cnt = 0 then saas_util.raise_error('SEC-012'); end if;     -- never remove the last super admin
    update saas_platform_admins set status = 'INACTIVE' where user_id = p_user_id;
    saas_audit.security_event('PLATFORM_ADMIN_REVOKED', 'HIGH', 'Platform role revoked', null, p_user_id);
  end revoke_admin;

  function grant_support_access(p_tenant_id in number, p_reason in varchar2, p_hours in pls_integer default 4) return number is
  begin
    -- Old ambiguous API deliberately fails closed; a named administrator and ticket are required.
    raise_application_error(-20001, 'Select a specific support ticket and administrator.');
  end grant_support_access;

  procedure require_support_owner(p_tenant_id in number) is
  begin
    if saas_ctx.user_id is null or saas_ctx.tenant_id is null or p_tenant_id is null
       or p_tenant_id <> saas_ctx.tenant_id or nvl(saas_authz.is_owner,'N') <> 'Y' then
      saas_util.raise_error('SEC-002');
    end if;
    saas_authz.assert_perm('USR.SUPPORT_ACCESS', 'MANAGE');
  end require_support_owner;

  function grant_ticket_access(p_tenant_id in number, p_ticket_id in number, p_admin_user_id in number,
                               p_reason in varchar2, p_hours in pls_integer default 4) return number is
    l_id number; l_ticket number; l_admin number; l_count number; l_system boolean := false;
  begin
    require_support_owner(p_tenant_id);
    if p_ticket_id is null or p_admin_user_id is null or trim(p_reason) is null or length(p_reason)>1000
       or p_hours is null or p_hours < 1 or p_hours > 72 then
      raise_application_error(-20001, 'Select a ticket, a named administrator, a reason and 1 to 72 hours.');
    end if;
    select ticket_id into l_ticket from saas_support_requests
     where ticket_id=p_ticket_id and tenant_id=p_tenant_id and status <> 'CLOSED' for update;
    -- The current administration UI is intentionally restricted to SUPER_ADMIN.
    select pa.user_id into l_admin from saas_platform_admins pa join saas_users u on u.user_id=pa.user_id
     where pa.user_id=p_admin_user_id and pa.status='ACTIVE' and pa.admin_role='SUPER_ADMIN' and u.status='ACTIVE';
    select count(*) into l_count from saas_support_access
     where tenant_id=p_tenant_id and ticket_id=l_ticket and admin_user_id=l_admin
       and status='APPROVED' and expires_at>saas_util.utc_now;
    if l_count>0 then raise_application_error(-20001,'An active grant already exists for this ticket and administrator.'); end if;
    saas_ctx.begin_system; l_system:=true;
    insert into saas_support_access (tenant_id,admin_user_id,ticket_id,reason,access_scope,approved_by,expires_at,status)
    values(p_tenant_id,l_admin,l_ticket,trim(p_reason),'READ_ONLY',saas_ctx.app_user,
           saas_util.utc_now+numtodsinterval(p_hours,'HOUR'),'APPROVED')
    returning grant_id into l_id;
    saas_ctx.end_system; l_system:=false;
    return l_id;
  exception when others then
    if l_system then saas_ctx.end_system; end if;
    raise;
  end grant_ticket_access;

  function ticket_access_y(p_ticket_id in number) return varchar2 is
    l_count number;
  begin
    if saas_ctx.user_id is null or nvl(saas_ctx.platform_role,'NONE')<>'SUPER_ADMIN' then return 'N'; end if;
    select count(*) into l_count
      from saas_support_access g
      join saas_support_requests t on t.ticket_id=g.ticket_id and t.tenant_id=g.tenant_id
      join saas_platform_admins a on a.user_id=g.admin_user_id
      join saas_users u on u.user_id=a.user_id
     where g.ticket_id=p_ticket_id and g.admin_user_id=saas_ctx.user_id
       and g.access_scope='READ_ONLY' and g.status='APPROVED' and g.expires_at>saas_util.utc_now
       and t.status<>'CLOSED' and a.status='ACTIVE' and a.admin_role='SUPER_ADMIN' and u.status='ACTIVE';
    return case when l_count>0 then 'Y' else 'N' end;
  end ticket_access_y;

  procedure revoke_support_access(p_grant_id in number) is
    l_system boolean := false;
  begin
    require_support_owner(saas_ctx.tenant_id);
    saas_ctx.begin_system; l_system:=true;
    update saas_support_access set status='REVOKED',revoked_at=saas_util.utc_now
     where grant_id=p_grant_id and tenant_id=saas_ctx.tenant_id and status='APPROVED';
    if sql%rowcount<>1 then raise_application_error(-20001,'No revocable grant in this workspace.'); end if;
    saas_ctx.end_system; l_system:=false;
  exception when others then
    if l_system then saas_ctx.end_system; end if;
    raise;
  end revoke_support_access;
end saas_platform;
/
