create or replace package saas_auth authid definer as
  /* Authentication for the APEX "Custom" authentication scheme plus password-reset and session lifecycle.
     All failures return the same generic outcome (no account enumeration); timing for unknown
     accounts is equalised with a dummy PBKDF2 evaluation. */
  function authenticate(p_username in varchar2, p_password in varchar2) return boolean;   -- scheme authentication function
  procedure post_auth;                                                                   -- scheme post-authentication procedure
  function session_valid return boolean;                                                 -- scheme session verify (sentry) function
  procedure on_logout;                                                                   -- scheme pre-logout procedure
  function user_id_for(p_email in varchar2) return number;
  function auto_select_workspace return varchar2;   -- 'Y' when a workspace could be restored safely
  procedure revoke_user_sessions(p_user_id in number, p_reason in varchar2, p_except_current in boolean default false);
  procedure change_password(p_current in varchar2, p_new in varchar2, p_confirm in varchar2);

  -- forgot password (state is bound to the current APEX session; nothing identifying is returned to the page)
  procedure reset_request(p_email in varchar2);
  function  reset_verify_code(p_code in varchar2) return boolean;
  procedure reset_resend;
  procedure reset_complete(p_new in varchar2, p_confirm in varchar2);
  function  reset_state return varchar2;           -- NONE / OTP_PENDING / AUTHORIZED / COMPLETED
  function  reset_seconds_left return number;
  function  reset_resend_wait return number;
end saas_auth;
/
create or replace package body saas_auth as

  function norm(p_email in varchar2) return varchar2 is
  begin
    return lower(trim(p_email));
  end norm;

  function user_id_for(p_email in varchar2) return number is
    l_id number;
    l_email varchar2(320) := norm(p_email);
  begin
    select user_id into l_id from saas_users where email = l_email;
    return l_id;
  exception when no_data_found then
    return null;
  end user_id_for;

  procedure set_user_state(p_user_id in number, p_failed in pls_integer, p_locked_until in timestamp,
                           p_success in boolean, p_new_hash in varchar2 default null) is
    pragma autonomous_transaction;   -- failure counters must persist even though APEX rolls back the failed login
  begin
    update saas_users
       set failed_login_count = p_failed,
           locked_until = p_locked_until,
           last_login_at = case when p_success then saas_util.utc_now else last_login_at end,
           password_hash = coalesce(p_new_hash, password_hash)
     where user_id = p_user_id;
    commit;
  end set_user_state;

  function authenticate(p_username in varchar2, p_password in varchar2) return boolean is
    l_user saas_users%rowtype;
    l_ip   varchar2(100) := saas_audit.client_ip;
    l_max  pls_integer := nvl(saas_util.setting_num('LOGIN_MAX_FAILURES'), 5);
    l_lock pls_integer := nvl(saas_util.setting_num('LOGIN_LOCK_MINUTES'), 15);
    l_ok   boolean;
    l_mail number;
    l_params json_object_t := json_object_t();
    l_login varchar2(320) := norm(p_username);
  begin
    if (l_ip is not null and not saas_ratelimit.hit('LOGIN_IP', l_ip, nvl(saas_util.setting_num('LOGIN_LIMIT_PER_IP_15M'), 30), 900))
       or not saas_ratelimit.hit('LOGIN_EMAIL', norm(p_username), nvl(saas_util.setting_num('LOGIN_LIMIT_PER_EMAIL_15M'), 10), 900) then
      saas_audit.login_event('THROTTLED', null, p_username, 'RATE_LIMIT');
      saas_password.dummy_verify;
      return false;
    end if;
    begin
      select * into l_user from saas_users where email = l_login;
    exception when no_data_found then
      saas_password.dummy_verify;
      saas_audit.login_event('FAILURE', null, p_username, 'UNKNOWN_ACCOUNT');
      return false;
    end;
    if l_user.status <> 'ACTIVE' or (l_user.locked_until is not null and l_user.locked_until > saas_util.utc_now) then
      saas_password.dummy_verify;
      saas_audit.login_event(case when l_user.locked_until > saas_util.utc_now then 'LOCKED' else 'FAILURE' end,
                             l_user.user_id, p_username, 'ACCOUNT_' || l_user.status);
      return false;
    end if;
    l_ok := saas_password.verify(p_password, l_user.password_hash);
    if not l_ok then
      if nvl(l_user.failed_login_count, 0) + 1 >= l_max then
        set_user_state(l_user.user_id, 0, saas_util.utc_now + numtodsinterval(l_lock, 'MINUTE'), false);
        saas_audit.login_event('LOCKED', l_user.user_id, p_username, 'TOO_MANY_FAILURES');
        saas_audit.security_event('ACCOUNT_LOCKED', 'MEDIUM', 'Temporary lock after repeated failures', null, l_user.user_id);
        begin
          l_params.put('USER_NAME', l_user.full_name);
          l_params.put('LOCK_MINUTES', to_char(l_lock));
          l_mail := saas_email.enqueue('ACCOUNT_LOCKED', l_user.email, l_params, l_user.language_code,
                      p_user_id => l_user.user_id, p_idempotency_key => 'LOCK-' || l_user.user_id || '-' || to_char(saas_util.utc_now, 'YYYYMMDDHH24MI'));
        exception when others then null;   -- notification failure must not change the login outcome
        end;
      else
        set_user_state(l_user.user_id, nvl(l_user.failed_login_count, 0) + 1, null, false);
        saas_audit.login_event('FAILURE', l_user.user_id, p_username, 'BAD_PASSWORD');
      end if;
      return false;
    end if;
    set_user_state(l_user.user_id, 0, null, true,
                   case when saas_password.needs_rehash(l_user.password_hash) then saas_password.hash(p_password) end);
    return true;
  end authenticate;

  function auto_select_workspace return varchar2 is
    l_user   saas_users%rowtype;
    l_count  pls_integer;
    l_tenant number;
    l_company number;
  begin
    select * into l_user from saas_users where user_id = saas_ctx.user_id;
    -- 1) remembered workspace, re-validated by set_workspace (membership, status, company/branch access)
    if l_user.last_tenant_id is not null and l_user.last_company_id is not null then
      begin
        saas_ctx.set_workspace(l_user.last_tenant_id, l_user.last_company_id, l_user.last_branch_id);
        return 'Y';
      exception when others then
        begin
          saas_ctx.set_workspace(l_user.last_tenant_id, l_user.last_company_id, null);
          return 'Y';
        exception when others then null;
        end;
      end;
    end if;
    -- 2) exactly one tenant and one accessible company: select it
    select count(*), max(tu.tenant_id) into l_count, l_tenant
      from saas_tenant_users tu join saas_tenants t on t.tenant_id = tu.tenant_id
     where tu.user_id = l_user.user_id and tu.status = 'ACTIVE' and t.status in ('ACTIVE', 'READ_ONLY');
    if l_count = 1 then
      select count(*), max(c.company_id) into l_count, l_company
        from saas_companies c where c.tenant_id = l_tenant and c.status = 'ACTIVE';
      if l_count = 1 then
        begin
          saas_ctx.set_workspace(l_tenant, l_company, null);
          return 'Y';
        exception when others then null;
        end;
      end if;
    end if;
    return 'N';
  end auto_select_workspace;

  procedure post_auth is
    l_user_id number := user_id_for(sys_context('APEX$SESSION', 'APP_USER'));
  begin
    saas_ctx.bind_session(l_user_id);
    update saas_user_sessions
       set ip_hash = saas_audit.ip_hash, created_at = nvl(created_at, saas_util.utc_now)
     where apex_session_id = saas_ctx.apex_session_id;
    saas_audit.login_event('SUCCESS', l_user_id, sys_context('APEX$SESSION', 'APP_USER'));
    saas_ratelimit.reset('LOGIN_EMAIL', norm(sys_context('APEX$SESSION', 'APP_USER')));
    -- restore the remembered workspace (re-validated); otherwise the user picks one on the workspace selector
    if auto_select_workspace = 'N' then
      null;
    end if;
  end post_auth;

  function session_valid return boolean is
    l_status varchar2(20);
    l_idle   pls_integer := nvl(saas_util.setting_num('SESSION_IDLE_MINUTES'), 60);
    l_seen   timestamp;
  begin
    select status, last_seen_at into l_status, l_seen
      from saas_user_sessions where apex_session_id = saas_ctx.apex_session_id;
    if l_status <> 'ACTIVE' then
      return false;
    end if;
    if l_seen < saas_util.utc_now - numtodsinterval(1, 'MINUTE') then   -- throttle writes
      update saas_user_sessions set last_seen_at = saas_util.utc_now where apex_session_id = saas_ctx.apex_session_id;
    end if;
    return saas_ctx.user_id is not null;
  exception when no_data_found then
    return true;   -- not yet bound (between authentication and post-authentication)
  end session_valid;

  procedure on_logout is
  begin
    update saas_user_sessions set status = 'ENDED', revoked_at = saas_util.utc_now, revoke_reason = 'Logout'
     where apex_session_id = saas_ctx.apex_session_id and status = 'ACTIVE';
    saas_audit.login_event('LOGOUT', saas_ctx.user_id, sys_context('APEX$SESSION', 'APP_USER'));
  end on_logout;

  procedure revoke_user_sessions(p_user_id in number, p_reason in varchar2, p_except_current in boolean default false) is
    l_current number := case when p_except_current then saas_ctx.apex_session_id end;
  begin
    update saas_user_sessions
       set status = 'REVOKED', revoked_at = saas_util.utc_now, revoke_reason = substr(p_reason, 1, 200)
     where user_id = p_user_id and status = 'ACTIVE'
       and (l_current is null or apex_session_id <> l_current);
    if sql%rowcount > 0 then
      saas_audit.login_event('SESSION_REVOKED', p_user_id, null, substr(p_reason, 1, 60));
    end if;
  end revoke_user_sessions;

  procedure change_password(p_current in varchar2, p_new in varchar2, p_confirm in varchar2) is
    l_user saas_users%rowtype;
    l_mail number;
  begin
    select * into l_user from saas_users where user_id = saas_ctx.user_id for update;
    if not saas_password.verify(p_current, l_user.password_hash) then
      saas_util.raise_error('PWD-007');
    end if;
    saas_password.assert_policy(p_new, p_confirm, l_user.email, l_user.full_name);
    if saas_password.verify(p_new, l_user.password_hash) then
      saas_util.raise_error('PWD-008');
    end if;
    update saas_users set password_hash = saas_password.hash(p_new), password_changed_at = saas_util.utc_now
     where user_id = l_user.user_id;
    revoke_user_sessions(l_user.user_id, 'Password changed', p_except_current => true);
    l_mail := saas_email.enqueue('PASSWORD_CHANGED', l_user.email, null, l_user.language_code, p_user_id => l_user.user_id);
    saas_audit.security_event('PASSWORD_CHANGED', 'INFO', 'Password changed by user', null, l_user.user_id);
  end change_password;

  ------------------------------------------------------------------ forgot password
  function current_reset(p_lock in boolean default false) return saas_password_reset%rowtype is
    l_row saas_password_reset%rowtype;
  begin
    if p_lock then
      select * into l_row from saas_password_reset
       where reset_id = (select max(reset_id) from saas_password_reset where apex_session_id = saas_ctx.apex_session_id)
         for update;
    else
      select * into l_row from saas_password_reset
       where reset_id = (select max(reset_id) from saas_password_reset where apex_session_id = saas_ctx.apex_session_id);
    end if;
    return l_row;
  exception when no_data_found then
    return null;
  end current_reset;

  procedure send_reset_code(p_row in saas_password_reset%rowtype) is
    l_user saas_users%rowtype;
    l_id   number;
    l_params json_object_t := json_object_t();
  begin
    if p_row.user_id is null then
      return;   -- unknown address: behave identically but send nothing
    end if;
    select * into l_user from saas_users where user_id = p_row.user_id;
    if l_user.status not in ('ACTIVE', 'LOCKED') then
      return;
    end if;
    l_params.put('USER_NAME', l_user.full_name);
    l_id := saas_otp.issue('PASSWORD_RESET', p_row.reset_id, l_user.email, 'PASSWORD_RESET_OTP', l_params, l_user.language_code);
  end send_reset_code;

  procedure reset_request(p_email in varchar2) is
    l_row saas_password_reset%rowtype;
    l_ip  varchar2(100) := saas_audit.client_ip;
  begin
    if saas_ctx.apex_session_id is null then saas_util.raise_error('SEC-001'); end if;
    if not saas_util.is_valid_email(p_email) then saas_util.raise_error('VAL-002'); end if;
    if not saas_ratelimit.hit('RESET_EMAIL', norm(p_email), nvl(saas_util.setting_num('RESET_LIMIT_PER_EMAIL_DAY'), 5), 86400)
       or (l_ip is not null and not saas_ratelimit.hit('RESET_IP', l_ip, nvl(saas_util.setting_num('RESET_LIMIT_PER_IP_DAY'), 20), 86400)) then
      saas_audit.abuse_event('RESET_RATE_LIMIT', norm(p_email), 'password reset throttled');
      saas_util.raise_error('AUTH-012');
    end if;
    update saas_password_reset set status = 'CANCELLED'
     where apex_session_id = saas_ctx.apex_session_id and status in ('OTP_PENDING', 'AUTHORIZED');
    insert into saas_password_reset (user_id, email_hash, apex_session_id, requested_at, ip_hash, status)
    values (user_id_for(p_email), saas_crypto.hmac('EMAIL', saas_trial.canonical_email(p_email)), saas_ctx.apex_session_id,
            saas_util.utc_now, saas_audit.ip_hash, 'OTP_PENDING')
    returning reset_id into l_row.reset_id;
    l_row := current_reset;
    send_reset_code(l_row);
    if l_row.user_id is null then
      saas_password.dummy_verify;     -- similar latency for unknown addresses
    end if;
  end reset_request;

  procedure reset_resend is
    l_row saas_password_reset%rowtype := current_reset;
  begin
    if l_row.reset_id is null or l_row.status <> 'OTP_PENDING' then saas_util.raise_error('AUTH-013'); end if;
    if saas_otp.resend_wait_seconds('PASSWORD_RESET', l_row.reset_id) > 0 then
      saas_util.raise_error('AUTH-011', saas_otp.resend_wait_seconds('PASSWORD_RESET', l_row.reset_id));
    end if;
    send_reset_code(l_row);
  end reset_resend;

  function reset_verify_code(p_code in varchar2) return boolean is
    l_row saas_password_reset%rowtype := current_reset(true);
  begin
    if l_row.reset_id is null or l_row.status <> 'OTP_PENDING' then
      return false;
    end if;
    if l_row.user_id is null then
      return false;                   -- no code exists for unknown addresses
    end if;
    if saas_otp.verify('PASSWORD_RESET', l_row.reset_id, p_code) then
      saas_otp.consume('PASSWORD_RESET', l_row.reset_id);
      update saas_password_reset
         set status = 'AUTHORIZED', authorized_at = saas_util.utc_now,
             auth_expires_at = saas_util.utc_now + numtodsinterval(nvl(saas_util.setting_num('RESET_AUTH_MINUTES'), 10), 'MINUTE')
       where reset_id = l_row.reset_id;
      return true;
    end if;
    return false;
  end reset_verify_code;

  procedure reset_complete(p_new in varchar2, p_confirm in varchar2) is
    l_row  saas_password_reset%rowtype := current_reset(true);
    l_user saas_users%rowtype;
    l_mail number;
  begin
    if l_row.reset_id is null or l_row.status <> 'AUTHORIZED' or l_row.auth_expires_at < saas_util.utc_now then
      saas_util.raise_error('AUTH-013');
    end if;
    select * into l_user from saas_users where user_id = l_row.user_id for update;
    saas_password.assert_policy(p_new, p_confirm, l_user.email, l_user.full_name);
    update saas_users
       set password_hash = saas_password.hash(p_new), password_changed_at = saas_util.utc_now,
           failed_login_count = 0, locked_until = null,
           status = case when status = 'LOCKED' then 'ACTIVE' else status end
     where user_id = l_user.user_id;
    update saas_password_reset set status = 'COMPLETED', completed_at = saas_util.utc_now where reset_id = l_row.reset_id;
    revoke_user_sessions(l_user.user_id, 'Password reset');
    l_mail := saas_email.enqueue('PASSWORD_RESET_DONE', l_user.email, null, l_user.language_code, p_user_id => l_user.user_id);
    saas_audit.security_event('PASSWORD_RESET', 'INFO', 'Password reset completed; all sessions revoked', null, l_user.user_id);
  end reset_complete;

  function reset_state return varchar2 is
    l_row saas_password_reset%rowtype := current_reset;
  begin
    if l_row.reset_id is null then return 'NONE'; end if;
    if l_row.status = 'AUTHORIZED' and l_row.auth_expires_at < saas_util.utc_now then return 'EXPIRED'; end if;
    return l_row.status;
  end reset_state;

  function reset_seconds_left return number is
    l_row saas_password_reset%rowtype := current_reset;
  begin
    if l_row.reset_id is null then return 0; end if;
    if l_row.user_id is null then
      return greatest(0, nvl(saas_util.setting_num('OTP_TTL_SECONDS'), 300)
                         - round((cast(saas_util.utc_now as date) - cast(l_row.requested_at as date)) * 86400));
    end if;
    return saas_otp.seconds_left('PASSWORD_RESET', l_row.reset_id);
  end reset_seconds_left;

  function reset_resend_wait return number is
    l_row saas_password_reset%rowtype := current_reset;
  begin
    if l_row.reset_id is null then return 0; end if;
    if l_row.user_id is null then
      return greatest(0, nvl(saas_util.setting_num('OTP_RESEND_COOLDOWN_SECONDS'), 60)
                         - round((cast(saas_util.utc_now as date) - cast(l_row.requested_at as date)) * 86400));
    end if;
    return saas_otp.resend_wait_seconds('PASSWORD_RESET', l_row.reset_id);
  end reset_resend_wait;

end saas_auth;
/
