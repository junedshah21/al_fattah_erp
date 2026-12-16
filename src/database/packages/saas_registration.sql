create or replace package saas_registration authid definer as
  /* Four-step self-service registration bound to the current APEX session.
       1 account   -> step1_account
       2 business  -> step2_business
       3 security  -> step3_send_code (terms, privacy, CAPTCHA validated by the page) / step3_verify_code
       4 activate  -> step4_provision (idempotent; nothing is created before the email is verified)
     When the address already has an account, the flow continues without revealing it: instead of a
     code, the mailbox owner receives a notice, so the wizard cannot be used to discover accounts. */
  procedure step1_account(p_email in varchar2, p_full_name in varchar2, p_password in varchar2, p_confirm in varchar2);
  procedure step2_business(p_org_name in varchar2, p_company_name in varchar2, p_country in varchar2,
                           p_industry in varchar2, p_size in varchar2, p_language in varchar2 default 'en');
  procedure step3_send_code(p_terms in varchar2, p_privacy in varchar2);
  procedure resend_code;
  function  step3_verify_code(p_code in varchar2) return boolean;
  function  step4_provision return number;           -- tenant id
  function  current_step return number;
  function  current_email_masked return varchar2;
  function  code_seconds_left return number;
  function  resend_wait return number;
  function  plan_offer return varchar2;               -- TRIAL / FREE (what activation will create)
  procedure cancel;
  procedure cleanup;
end saas_registration;
/
create or replace package saas_provisioning authid definer as
  function provision(p_pending_id in number) return number;
  function unique_slug(p_name in varchar2) return varchar2;
  procedure copy_role_templates(p_tenant_id in number);
end saas_provisioning;
/
create or replace package body saas_registration as

  function pending(p_lock in boolean default false) return saas_pending_registrations%rowtype is
    l_row saas_pending_registrations%rowtype;
    l_sess number := saas_ctx.apex_session_id;
  begin
    if l_sess is null then saas_util.raise_error('SEC-001'); end if;
    if p_lock then
      select * into l_row from saas_pending_registrations
       where pending_id = (select max(pending_id) from saas_pending_registrations
                            where apex_session_id = l_sess and status not in ('CANCELLED', 'EXPIRED'))
         for update;
    else
      select * into l_row from saas_pending_registrations
       where pending_id = (select max(pending_id) from saas_pending_registrations
                            where apex_session_id = l_sess and status not in ('CANCELLED', 'EXPIRED'));
    end if;
    if l_row.expires_at < saas_util.utc_now and l_row.status <> 'PROVISIONED' then
      saas_util.raise_error('REG-001');
    end if;
    return l_row;
  exception when no_data_found then
    return null;
  end pending;

  procedure step1_account(p_email in varchar2, p_full_name in varchar2, p_password in varchar2, p_confirm in varchar2) is
    l_row   saas_pending_registrations%rowtype := pending(true);
    l_email varchar2(320) := lower(trim(p_email));
    l_ip    varchar2(100) := saas_audit.client_ip;
    l_exists pls_integer;
  begin
    if not saas_util.setting_bool('REGISTRATION_ENABLED', true) then saas_util.raise_error('REG-002'); end if;
    if l_row.status in ('OTP_SENT', 'VERIFIED', 'PROVISIONED') then saas_util.raise_error('REG-003'); end if;
    if not saas_util.is_valid_email(l_email) then saas_util.raise_error('VAL-002'); end if;
    if trim(p_full_name) is null or length(trim(p_full_name)) < 2 then saas_util.raise_error('VAL-001', 'Full name'); end if;
    if saas_trial.is_disposable(l_email) then
      saas_audit.abuse_event('DISPOSABLE_EMAIL', saas_trial.email_domain(l_email), 'registration blocked');
      saas_util.raise_error('REG-004');
    end if;
    if l_ip is not null and not saas_ratelimit.hit('REGISTER_IP', l_ip, nvl(saas_util.setting_num('REGISTER_LIMIT_PER_IP_DAY'), 10), 86400) then
      saas_audit.abuse_event('REGISTER_RATE_LIMIT', l_ip, 'registration throttled');
      saas_util.raise_error('AUTH-012');
    end if;
    saas_password.assert_policy(p_password, p_confirm, l_email, p_full_name);
    select count(*) into l_exists from saas_users where email = l_email;
    if l_row.pending_id is null then
      insert into saas_pending_registrations (apex_session_id, email, email_canonical, full_name, password_hash,
                                              existing_account, current_step, expires_at, ip_hash, created_at, status)
      values (saas_ctx.apex_session_id, l_email, saas_trial.canonical_email(l_email), trim(p_full_name),
              saas_password.hash(p_password), case when l_exists > 0 then 'Y' else 'N' end, 2,
              saas_util.utc_now + numtodsinterval(nvl(saas_util.setting_num('REGISTRATION_TTL_MINUTES'), 60), 'MINUTE'),
              saas_audit.ip_hash, saas_util.utc_now, 'DRAFT');
    else
      update saas_pending_registrations
         set email = l_email, email_canonical = saas_trial.canonical_email(l_email), full_name = trim(p_full_name),
             password_hash = saas_password.hash(p_password), existing_account = case when l_exists > 0 then 'Y' else 'N' end,
             current_step = greatest(current_step, 2)
       where pending_id = l_row.pending_id;
    end if;
  end step1_account;

  procedure step2_business(p_org_name in varchar2, p_company_name in varchar2, p_country in varchar2,
                           p_industry in varchar2, p_size in varchar2, p_language in varchar2 default 'en') is
    l_row saas_pending_registrations%rowtype := pending(true);
    l_cnt pls_integer;
  begin
    if l_row.pending_id is null or l_row.status <> 'DRAFT' then saas_util.raise_error('REG-003'); end if;
    if trim(p_org_name) is null then saas_util.raise_error('VAL-001', 'Organization name'); end if;
    select count(*) into l_cnt from cfg_countries where country_code = upper(p_country) and status = 'ACTIVE';
    if l_cnt = 0 then saas_util.raise_error('VAL-001', 'Country'); end if;
    -- the page offers fixed lists; the server re-checks them (page LOVs are not a security control)
    if p_size is not null and p_size not in ('1-10', '11-50', '51-200', '201-1000', '1000+') then
      saas_util.raise_error('VAL-015', 'Team size');
    end if;
    if p_industry is not null and p_industry not in ('AGRICULTURE', 'AUTOMOTIVE', 'CONSTRUCTION', 'DISTRIBUTION', 'EDUCATION',
        'FOOD', 'HEALTHCARE', 'HOSPITALITY', 'LOGISTICS', 'MANUFACTURING', 'NON_PROFIT', 'SERVICES', 'REAL_ESTATE',
        'RETAIL', 'TECHNOLOGY', 'TRADING', 'OTHER') then
      saas_util.raise_error('VAL-015', 'Industry');
    end if;
    update saas_pending_registrations
       set org_name = trim(p_org_name), company_name = coalesce(trim(p_company_name), trim(p_org_name)),
           country_code = upper(p_country), industry_code = p_industry, business_size = p_size,
           language_code = nvl(p_language, 'en'), current_step = greatest(current_step, 3)
     where pending_id = l_row.pending_id;
  end step2_business;

  procedure send_code(p_row in saas_pending_registrations%rowtype) is
    l_params json_object_t := json_object_t();
    l_id number;
  begin
    l_params.put('USER_NAME', p_row.full_name);
    if p_row.existing_account = 'Y' then
      -- do not disclose the account to the requester; tell the mailbox owner instead
      l_id := saas_email.enqueue('ACCOUNT_EXISTS', p_row.email, l_params, p_row.language_code,
                                 p_idempotency_key => 'REGX-' || p_row.pending_id || '-' || to_char(saas_util.utc_now, 'YYYYMMDDHH24MI'));
      saas_audit.abuse_event('REGISTER_EXISTING_EMAIL', p_row.email_canonical, 'registration attempted for existing account', 0);
    else
      l_id := saas_otp.issue('REGISTRATION', p_row.pending_id, p_row.email, 'REGISTRATION_OTP', l_params, p_row.language_code);
    end if;
  end send_code;

  procedure step3_send_code(p_terms in varchar2, p_privacy in varchar2) is
    l_row saas_pending_registrations%rowtype := pending(true);
  begin
    if l_row.pending_id is null or l_row.status <> 'DRAFT' or l_row.org_name is null then saas_util.raise_error('REG-003'); end if;
    if nvl(p_terms, 'N') <> 'Y' or nvl(p_privacy, 'N') <> 'Y' then saas_util.raise_error('REG-005'); end if;
    update saas_pending_registrations
       set terms_accepted_at = saas_util.utc_now, privacy_accepted_at = saas_util.utc_now,
           terms_version = saas_util.setting('TERMS_VERSION', '1.0'), status = 'OTP_SENT', current_step = 3
     where pending_id = l_row.pending_id;
    send_code(l_row);
  end step3_send_code;

  procedure resend_code is
    l_row saas_pending_registrations%rowtype := pending(true);
  begin
    if l_row.pending_id is null or l_row.status <> 'OTP_SENT' then saas_util.raise_error('REG-003'); end if;
    if resend_wait > 0 then saas_util.raise_error('AUTH-011', resend_wait); end if;
    if l_row.existing_account = 'Y' then
      if not saas_ratelimit.hit('REGX_RESEND', l_row.email_canonical, 3, 86400) then return; end if;
      update saas_pending_registrations set verified_at = null where pending_id = l_row.pending_id;  -- touch for cooldown timing
    end if;
    send_code(l_row);
  end resend_code;

  function step3_verify_code(p_code in varchar2) return boolean is
    l_row saas_pending_registrations%rowtype := pending(true);
  begin
    if l_row.pending_id is null or l_row.status <> 'OTP_SENT' then return false; end if;
    if l_row.existing_account = 'Y' then return false; end if;
    if saas_otp.verify('REGISTRATION', l_row.pending_id, p_code) then
      update saas_pending_registrations
         set status = 'VERIFIED', verified_at = saas_util.utc_now, current_step = 4
       where pending_id = l_row.pending_id;
      return true;
    end if;
    return false;
  end step3_verify_code;

  function step4_provision return number is
    l_row saas_pending_registrations%rowtype := pending;
  begin
    if l_row.pending_id is null or l_row.status not in ('VERIFIED', 'PROVISIONED') then saas_util.raise_error('REG-003'); end if;
    return saas_provisioning.provision(l_row.pending_id);
  end step4_provision;

  function current_step return number is
    l_row saas_pending_registrations%rowtype;
  begin
    l_row := pending;
    return nvl(l_row.current_step, 1);
  exception when others then
    return 1;
  end current_step;

  function current_email_masked return varchar2 is
    l_row saas_pending_registrations%rowtype := pending;
    l_local varchar2(320) := regexp_substr(l_row.email, '^[^@]+');
  begin
    if l_row.email is null then return null; end if;
    return substr(l_local, 1, 2) || rpad('*', least(greatest(length(l_local) - 2, 1), 6), '*') || '@' || saas_trial.email_domain(l_row.email);
  end current_email_masked;

  function code_seconds_left return number is
    l_row saas_pending_registrations%rowtype := pending;
  begin
    if l_row.pending_id is null then return 0; end if;
    if l_row.existing_account = 'Y' then return nvl(saas_util.setting_num('OTP_TTL_SECONDS'), 300); end if;
    return saas_otp.seconds_left('REGISTRATION', l_row.pending_id);
  end code_seconds_left;

  function resend_wait return number is
    l_row saas_pending_registrations%rowtype := pending;
  begin
    if l_row.pending_id is null then return 0; end if;
    return saas_otp.resend_wait_seconds('REGISTRATION', l_row.pending_id);
  end resend_wait;

  function plan_offer return varchar2 is
    l_row saas_pending_registrations%rowtype := pending;
  begin
    if l_row.email is null then return 'TRIAL'; end if;
    if l_row.provisioned_tenant_id is not null then
      -- after activation, report what was actually created (the trial history now contains this account)
      for s in (select p.plan_type from saas_subscriptions s join saas_plans p on p.plan_id = s.plan_id
                 where s.tenant_id = l_row.provisioned_tenant_id and s.is_current = 'Y') loop
        return case when s.plan_type = 'TRIAL' then 'TRIAL' else 'FREE' end;
      end loop;
    end if;
    return case when saas_trial.trial_eligible(l_row.email) = 'Y' then 'TRIAL' else 'FREE' end;
  end plan_offer;

  procedure cancel is
  begin
    update saas_pending_registrations set status = 'CANCELLED', password_hash = null
     where apex_session_id = saas_ctx.apex_session_id and status in ('DRAFT', 'OTP_SENT', 'VERIFIED');
  end cancel;

  procedure cleanup is
  begin
    update saas_pending_registrations set status = 'EXPIRED', password_hash = null
     where status in ('DRAFT', 'OTP_SENT', 'VERIFIED') and expires_at < saas_util.utc_now;
    delete from saas_pending_registrations
     where status in ('EXPIRED', 'CANCELLED', 'PROVISIONED')
       and created_at < saas_util.utc_now - numtodsinterval(nvl(saas_util.setting_num('REGISTRATION_RETENTION_DAYS'), 30), 'DAY');
  end cleanup;

end saas_registration;
/
create or replace package body saas_provisioning as

  function unique_slug(p_name in varchar2) return varchar2 is
    l_base varchar2(63) := nvl(saas_util.slugify(p_name, 40), 'workspace');
    l_slug varchar2(63) := l_base;
    l_cnt  pls_integer;
  begin
    for i in 1 .. 20 loop
      select count(*) into l_cnt from saas_tenants where workspace_slug = l_slug;
      exit when l_cnt = 0;
      l_slug := l_base || '-' || lower(substr(rawtohex(saas_crypto.random_bytes(3)), 1, 5));
    end loop;
    return l_slug;
  end unique_slug;

  procedure copy_role_templates(p_tenant_id in number) is
    l_role_id number;
  begin
    for t in (select * from saas_roles where tenant_id is null and status = 'ACTIVE' order by role_id) loop
      insert into saas_roles (tenant_id, role_code, role_name, scope_level, description, is_system, is_owner_role, status)
      values (p_tenant_id, t.role_code, t.role_name, t.scope_level, t.description, 'Y', t.is_owner_role, 'ACTIVE')
      returning role_id into l_role_id;
      insert into saas_role_permissions (tenant_id, role_id, permission_code)
      select p_tenant_id, l_role_id, rp.permission_code
        from saas_role_permissions rp
       where rp.role_id = t.role_id and rp.tenant_id is null;
    end loop;
  end copy_role_templates;

  function provision(p_pending_id in number) return number is
    l_p        saas_pending_registrations%rowtype;
    l_user_id  number;
    l_tenant   number;
    l_company  number;
    l_branch   number;
    l_currency varchar2(3);
    l_tz       varchar2(64);
    l_plan     varchar2(30);
    l_sub      number;
    l_role     number;
    l_mail     number;
    l_params   json_object_t := json_object_t();
    l_trial_end timestamp;
  begin
    select * into l_p from saas_pending_registrations where pending_id = p_pending_id for update;
    if l_p.status = 'PROVISIONED' then
      return l_p.provisioned_tenant_id;              -- idempotent re-entry (double click, retry)
    end if;
    if l_p.status <> 'VERIFIED' or l_p.verified_at is null or l_p.existing_account = 'Y' then
      saas_util.raise_error('REG-003');
    end if;

    saas_ctx.begin_system;
    begin
      insert into saas_users (email, email_canonical, full_name, password_hash, password_changed_at, email_verified_at,
                              failed_login_count, language_code, theme_pref, mfa_enabled, is_test_user, status)
      values (l_p.email, l_p.email_canonical, l_p.full_name, l_p.password_hash, saas_util.utc_now, l_p.verified_at,
              0, l_p.language_code, 'SYSTEM', 'N', 'N', 'ACTIVE')
      returning user_id into l_user_id;

      select max(default_currency) into l_currency from cfg_countries where country_code = l_p.country_code;
      select min(tz_name) keep (dense_rank first order by case when is_primary = 'Y' then 0 else 1 end, tz_name) into l_tz
        from cfg_time_zones where country_code = l_p.country_code and status = 'ACTIVE';

      insert into saas_tenants (workspace_slug, org_name, industry_code, org_size, contact_name, contact_email, country_code,
                                language_code, time_zone, currency_code, owner_user_id, provisioning_key,
                                last_activity_at, legal_hold, status)
      values (unique_slug(l_p.org_name), l_p.org_name, l_p.industry_code, l_p.business_size, l_p.full_name, l_p.email,
              l_p.country_code, l_p.language_code, nvl(l_tz, 'UTC'), nvl(l_currency, 'USD'), l_user_id,
              'REG-' || l_p.pending_id, saas_util.utc_now, 'N', 'ACTIVE')
      returning tenant_id into l_tenant;

      -- subscription first: limit hooks on companies/branches/users are checked against it
      l_plan := case when saas_trial.trial_eligible(l_p.email) = 'Y' then 'TRIAL' else 'FREE' end;
      l_sub := saas_subscription.create_subscription(l_tenant, l_plan, 'NONE', 'SIGNUP');
      if l_plan = 'TRIAL' then
        select cast(end_date as timestamp) into l_trial_end from saas_subscriptions where subscription_id = l_sub;
        saas_trial.record_trial(l_user_id, l_p.email, l_tenant, l_trial_end);
      end if;

      insert into saas_tenant_users (tenant_id, user_id, is_owner, joined_at, status)
      values (l_tenant, l_user_id, 'Y', saas_util.utc_now, 'ACTIVE');

      insert into saas_companies (tenant_id, company_code, legal_name, trading_name, country_code, base_currency,
                                  fy_start_month, time_zone, email, status)
      values (l_tenant, 'HQ', nvl(l_p.company_name, l_p.org_name), nvl(l_p.company_name, l_p.org_name), l_p.country_code,
              nvl(l_currency, 'USD'), 1, nvl(l_tz, 'UTC'), l_p.email, 'ACTIVE')
      returning company_id into l_company;

      insert into saas_branches (tenant_id, company_id, branch_code, branch_name, branch_type, country_code, time_zone,
                                 is_head_office, status)
      values (l_tenant, l_company, 'MAIN', 'Main Office', 'OFFICE', l_p.country_code, nvl(l_tz, 'UTC'), 'Y', 'ACTIVE')
      returning branch_id into l_branch;

      copy_role_templates(l_tenant);
      select role_id into l_role from saas_roles where tenant_id = l_tenant and role_code = 'TENANT_OWNER';
      insert into saas_user_roles (tenant_id, user_id, role_id, valid_from, granted_by, status)
      values (l_tenant, l_user_id, l_role, trunc(sysdate), 'SYSTEM', 'ACTIVE');
      insert into saas_user_companies (tenant_id, user_id, company_id, is_default, status)
      values (l_tenant, l_user_id, l_company, 'Y', 'ACTIVE');
      insert into saas_user_branches (tenant_id, user_id, company_id, branch_id, is_default, status)
      values (l_tenant, l_user_id, l_company, l_branch, 'Y', 'ACTIVE');

      insert into saas_onboarding (tenant_id, current_step, started_at, status)
      values (l_tenant, 1, saas_util.utc_now, 'IN_PROGRESS');

      update saas_users set last_tenant_id = l_tenant, last_company_id = l_company, last_branch_id = l_branch
       where user_id = l_user_id;
      update saas_pending_registrations
         set status = 'PROVISIONED', provisioned_tenant_id = l_tenant, provisioned_user_id = l_user_id,
             provisioning_key = 'REG-' || l_p.pending_id, password_hash = null
       where pending_id = l_p.pending_id;

      l_params.put('USER_NAME', l_p.full_name);
      l_params.put('ORG_NAME', l_p.org_name);
      l_params.put('PLAN_NAME', case l_plan when 'TRIAL' then '90-day Premium Trial' else 'Free Forever' end);
      l_mail := saas_email.enqueue(case l_plan when 'TRIAL' then 'TRIAL_STARTED' else 'WELCOME' end, l_p.email, l_params,
                                   l_p.language_code, l_tenant, l_user_id, 'WELCOME-' || l_tenant);
      saas_ctx.end_system;
    exception when others then
      saas_ctx.end_system;
      raise;
    end;
    saas_audit.security_event('TENANT_PROVISIONED', 'INFO', 'Workspace provisioned with plan ' || l_plan, l_tenant, l_user_id);
    return l_tenant;
  end provision;

end saas_provisioning;
/
