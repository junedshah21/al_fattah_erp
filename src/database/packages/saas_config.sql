create or replace package saas_config authid definer as
  /* Configuration operations that need more than row DML: organization profile, tenant settings,
     user invitations (hashed one-time tokens), API keys (shown once, stored hashed), encrypted bank
     numbers and support requests. Every entry point checks permissions here; the table triggers
     check them again (defence in depth). Errors are raised as [AF:CODE] (SAAS_MESSAGES). */

  -- A. organization profile (SAAS_TENANTS has no tenant-writable view)
  procedure update_org_profile(p_org_name in varchar2, p_industry in varchar2, p_org_size in varchar2,
                               p_website in varchar2, p_contact_name in varchar2, p_contact_email in varchar2,
                               p_contact_phone in varchar2, p_country in varchar2, p_language in varchar2,
                               p_time_zone in varchar2, p_currency in varchar2, p_date_format in varchar2,
                               p_number_format in varchar2, p_address1 in varchar2, p_address2 in varchar2,
                               p_city in varchar2, p_state in varchar2, p_postal_code in varchar2,
                               p_row_version in number);
  procedure set_org_logo(p_blob in blob, p_mime in varchar2, p_filename in varchar2);

  -- tenant settings (definition-driven, validated against SAAS_SETTING_DEFINITIONS)
  function  tenant_setting(p_code in varchar2) return varchar2;
  procedure set_tenant_setting(p_code in varchar2, p_value in varchar2);

  -- C. invitations
  function  invite_user(p_email in varchar2, p_full_name in varchar2, p_role_id in number,
                        p_company_ids in varchar2, p_branch_ids in varchar2) return number;
  procedure resend_invitation(p_invitation_id in number);
  procedure cancel_invitation(p_invitation_id in number);
  function  invitation_valid(p_token in varchar2) return varchar2;                 -- Y / N (no detail)
  function  invitation_org(p_token in varchar2) return varchar2;                   -- org name for a valid token
  function  invitation_needs_account(p_token in varchar2) return varchar2;         -- Y: create password
  procedure accept_invitation(p_token in varchar2, p_full_name in varchar2, p_password in varchar2,
                              p_confirm in varchar2);

  -- G. API keys: the full key is returned once and never stored
  function  create_api_client(p_name in varchar2, p_scopes in varchar2, p_expires in date) return varchar2;
  procedure revoke_api_client(p_client_id in number);

  -- E. bank account numbers: encrypted at rest, only the masked value is readable
  procedure set_bank_numbers(p_account_id in number, p_account_number in varchar2, p_iban in varchar2);

  -- J. support
  function  create_support_request(p_category in varchar2, p_subject in varchar2, p_description in clob,
                                   p_priority in varchar2) return number;
  procedure add_support_reply(p_request_id in number, p_body in clob);
  procedure close_support_request(p_request_id in number);
  -- C. membership status (owner and own account are protected)
  procedure set_member_status(p_user_id in number, p_status in varchar2);

  -- I. plan change: recorded as a billing request for the platform team (no online payment in this release)
  function  request_plan_change(p_plan_code in varchar2, p_period in varchar2, p_note in varchar2) return number;

  -- self service: the signed-in user's own profile and sessions (no workspace permission needed)
  procedure update_my_profile(p_full_name in varchar2, p_phone in varchar2, p_language in varchar2, p_theme in varchar2);
  procedure sign_out_other_sessions;
end saas_config;
/
create or replace package body saas_config as

  -- ------------------------------------------------------------------ organization profile
  procedure update_org_profile(p_org_name in varchar2, p_industry in varchar2, p_org_size in varchar2,
                               p_website in varchar2, p_contact_name in varchar2, p_contact_email in varchar2,
                               p_contact_phone in varchar2, p_country in varchar2, p_language in varchar2,
                               p_time_zone in varchar2, p_currency in varchar2, p_date_format in varchar2,
                               p_number_format in varchar2, p_address1 in varchar2, p_address2 in varchar2,
                               p_city in varchar2, p_state in varchar2, p_postal_code in varchar2,
                               p_row_version in number) is
    l_t   saas_tenants%rowtype;
    l_cnt pls_integer;
  begin
    saas_authz.assert_perm('ORG.PROFILE', 'EDIT');
    select * into l_t from saas_tenants where tenant_id = saas_ctx.tenant_id for update;
    if p_row_version is not null and l_t.row_version <> p_row_version then saas_util.raise_error('VAL-009'); end if;
    if l_t.status <> 'ACTIVE' then saas_util.raise_error('SUB-002'); end if;
    if trim(p_org_name) is null then saas_util.raise_error('VAL-001', 'Organization name'); end if;
    if p_contact_email is not null and not saas_util.is_valid_email(p_contact_email) then saas_util.raise_error('VAL-002'); end if;
    if p_website is not null and not regexp_like(p_website, '^https://[^ ]+$') then saas_util.raise_error('VAL-012'); end if;
    if p_org_size is not null and p_org_size not in ('1-10', '11-50', '51-200', '201-1000', '1000+') then
      saas_util.raise_error('VAL-015', 'Organization size');
    end if;
    select count(*) into l_cnt from cfg_countries where country_code = p_country and status = 'ACTIVE';
    if l_cnt = 0 then saas_util.raise_error('VAL-015', 'Country'); end if;
    select count(*) into l_cnt from cfg_currencies where currency_code = p_currency and status = 'ACTIVE';
    if l_cnt = 0 then saas_util.raise_error('VAL-015', 'Currency'); end if;
    select count(*) into l_cnt from cfg_time_zones where tz_name = p_time_zone and status = 'ACTIVE';
    if l_cnt = 0 and p_time_zone <> 'UTC' then saas_util.raise_error('VAL-015', 'Time zone'); end if;
    select count(*) into l_cnt from cfg_languages where language_code = p_language and status = 'ACTIVE';
    if l_cnt = 0 then saas_util.raise_error('VAL-015', 'Language'); end if;

    saas_ctx.begin_system;
    begin
      update saas_tenants
         set org_name = trim(p_org_name), industry_code = p_industry, org_size = p_org_size, website = p_website,
             contact_name = p_contact_name, contact_email = lower(trim(p_contact_email)), contact_phone = p_contact_phone,
             country_code = p_country, language_code = p_language, time_zone = p_time_zone, currency_code = p_currency,
             date_format = p_date_format, number_format = p_number_format, address_line1 = p_address1,
             address_line2 = p_address2, city_name = p_city, state_name = p_state, postal_code = p_postal_code,
             updated_at = saas_util.utc_now, updated_by = saas_ctx.user_id, row_version = row_version + 1
       where tenant_id = l_t.tenant_id;
      saas_ctx.end_system;
    exception when others then
      saas_ctx.end_system;
      raise;
    end;
    saas_audit.log_activity('ORG_PROFILE_UPDATED', 'Organization profile updated');
  end update_org_profile;

  procedure set_org_logo(p_blob in blob, p_mime in varchar2, p_filename in varchar2) is
  begin
    saas_authz.assert_perm('ORG.PROFILE', 'EDIT');
    if p_blob is null then return; end if;
    if lower(p_mime) not in ('image/png', 'image/jpeg', 'image/webp') then saas_util.raise_error('VAL-015', 'Logo file type'); end if;
    if dbms_lob.getlength(p_blob) > 1024 * 1024 then saas_util.raise_error('VAL-015', 'Logo size (max 1 MB)'); end if;
    saas_ctx.begin_system;
    begin
      update saas_tenants set logo_blob = p_blob, logo_mime = lower(p_mime), logo_filename = substr(p_filename, 1, 200),
                              updated_at = saas_util.utc_now, updated_by = saas_ctx.user_id
       where tenant_id = saas_ctx.tenant_id;
      saas_ctx.end_system;
    exception when others then
      saas_ctx.end_system;
      raise;
    end;
  end set_org_logo;

  -- ------------------------------------------------------------------ tenant settings
  function tenant_setting(p_code in varchar2) return varchar2 is
  begin
    return saas_util.tenant_setting(saas_ctx.tenant_id, p_code);
  end tenant_setting;

  procedure set_tenant_setting(p_code in varchar2, p_value in varchar2) is
    l_def saas_setting_definitions%rowtype;
    l_num number;
  begin
    select * into l_def from saas_setting_definitions where setting_code = p_code;
    saas_authz.assert_perm(case when l_def.category = 'Security' then 'USR.SECURITY' else 'SYS.GENERAL' end, 'EDIT');
    if l_def.data_type = 'BOOLEAN' and nvl(p_value, 'x') not in ('Y', 'N') then saas_util.raise_error('VAL-015', l_def.label); end if;
    if l_def.data_type = 'NUMBER' then
      begin l_num := to_number(p_value); exception when value_error then saas_util.raise_error('VAL-015', l_def.label); end;
      if l_num < 0 or l_num > 100000 then saas_util.raise_error('VAL-015', l_def.label); end if;
    end if;
    if l_def.data_type = 'LIST' and instr(',' || l_def.allowed_values || ',', ',' || p_value || ',') = 0 then
      saas_util.raise_error('VAL-015', l_def.label);
    end if;
    merge into saas_tenant_settings t
    using (select saas_ctx.tenant_id tenant_id, p_code setting_code from dual) s
       on (t.tenant_id = s.tenant_id and t.setting_code = s.setting_code)
     when matched then update set t.setting_value = p_value
     when not matched then insert (tenant_id, setting_code, setting_value) values (s.tenant_id, s.setting_code, p_value);
  exception when no_data_found then
    saas_util.raise_error('VAL-003');
  end set_tenant_setting;

  -- ------------------------------------------------------------------ invitations
  function token_of(p_token in varchar2) return raw is
  begin
    return saas_crypto.hmac('INVITE', p_token);
  end token_of;

  procedure send_invitation(p_inv in saas_user_invitations%rowtype, p_token in varchar2) is
    l_params json_object_t := json_object_t();
    l_org    saas_tenants.org_name%type;
    l_id     number;
  begin
    select org_name into l_org from saas_tenants where tenant_id = p_inv.tenant_id;
    l_params.put('INVITER_NAME', nvl(sys_context('APEX$SESSION', 'APP_USER'), 'A colleague'));
    for u in (select full_name from saas_users where user_id = saas_ctx.user_id) loop
      l_params.put('INVITER_NAME', u.full_name);
    end loop;
    l_params.put('ORG_NAME', l_org);
    l_params.put('EXPIRY_DATE', to_char(p_inv.expires_at, 'DD Mon YYYY HH24:MI') || ' UTC');
    l_params.put('ACTION_URL', rtrim(saas_util.setting('APP_BASE_URL', 'https://example.invalid/'), '/')
                               || '/accept-invitation?p9130_token=' || p_token);
    l_id := saas_email.enqueue('USER_INVITATION', p_inv.email, l_params, 'en', p_inv.tenant_id, null,
                               'INV-' || p_inv.invitation_id || '-' || p_inv.send_count, 3, 60 * 24 * 30);
  end send_invitation;

  function invite_user(p_email in varchar2, p_full_name in varchar2, p_role_id in number,
                       p_company_ids in varchar2, p_branch_ids in varchar2) return number is
    l_token varchar2(100) := saas_crypto.random_token(32);
    l_inv   saas_user_invitations%rowtype;
    l_cnt   pls_integer;
    l_days  number := nvl(to_number(saas_util.tenant_setting(saas_ctx.tenant_id, 'INVITATION_EXPIRY_DAYS')), 7);
    l_hash  raw(32) := token_of(l_token);
  begin
    saas_authz.assert_perm('USR.INVITATION', 'CREATE');
    if not saas_util.is_valid_email(p_email) then saas_util.raise_error('VAL-002'); end if;
    if p_role_id is null then saas_util.raise_error('VAL-001', 'Role'); end if;
    saas_authz.assert_can_grant_role(p_role_id, null);
    -- already a member?
    select count(*) into l_cnt from saas_tenant_users tu join saas_users u on u.user_id = tu.user_id
     where tu.tenant_id = saas_ctx.tenant_id and u.email = lower(trim(p_email)) and tu.status in ('ACTIVE', 'INVITED');
    if l_cnt > 0 then saas_util.raise_error('VAL-004'); end if;
    -- seats: pending invitations count against the plan limit
    select count(*) into l_cnt from saas_user_invitations where tenant_id = saas_ctx.tenant_id and status = 'PENDING';
    saas_subscription.assert_can_add(saas_ctx.tenant_id, 'USERS', 1 + l_cnt);
    update saas_user_invitations set status = 'CANCELLED'
     where tenant_id = saas_ctx.tenant_id and lower(email) = lower(trim(p_email)) and status = 'PENDING';
    insert into saas_user_invitations (tenant_id, email, full_name, role_id, company_ids, branch_ids, token_hash,
                                       expires_at, invited_by_user_id, send_count, last_sent_at, status)
    values (saas_ctx.tenant_id, lower(trim(p_email)), trim(p_full_name), p_role_id, p_company_ids, p_branch_ids,
            l_hash, saas_util.utc_now + numtodsinterval(l_days, 'DAY'), saas_ctx.user_id, 1,
            saas_util.utc_now, 'PENDING')
    returning invitation_id into l_inv.invitation_id;
    select * into l_inv from saas_user_invitations where invitation_id = l_inv.invitation_id;
    send_invitation(l_inv, l_token);
    saas_audit.log_activity('USER_INVITED', 'Invitation sent to ' || saas_util.mask_tail(l_inv.email, 12));
    return l_inv.invitation_id;
  end invite_user;

  procedure resend_invitation(p_invitation_id in number) is
    l_token varchar2(100) := saas_crypto.random_token(32);
    l_hash  raw(32) := token_of(l_token);
    l_inv   saas_user_invitations%rowtype;
  begin
    saas_authz.assert_perm('USR.INVITATION', 'CREATE');
    select * into l_inv from saas_user_invitations
     where invitation_id = p_invitation_id and tenant_id = saas_ctx.tenant_id for update;
    if l_inv.status <> 'PENDING' then saas_util.raise_error('VAL-003'); end if;
    if l_inv.send_count >= 5 then saas_util.raise_error('AUTH-012'); end if;
    update saas_user_invitations
       set token_hash = l_hash, send_count = send_count + 1, last_sent_at = saas_util.utc_now,
           expires_at = greatest(expires_at, saas_util.utc_now + interval '2' day)
     where invitation_id = l_inv.invitation_id
    returning send_count, expires_at into l_inv.send_count, l_inv.expires_at;
    send_invitation(l_inv, l_token);
  exception when no_data_found then
    saas_util.raise_error('VAL-003');
  end resend_invitation;

  procedure cancel_invitation(p_invitation_id in number) is
  begin
    saas_authz.assert_perm('USR.INVITATION', 'DEACTIVATE');
    update saas_user_invitations set status = 'CANCELLED', token_hash = null
     where invitation_id = p_invitation_id and tenant_id = saas_ctx.tenant_id and status = 'PENDING';
    if sql%rowcount = 0 then saas_util.raise_error('VAL-003'); end if;
  end cancel_invitation;

  function find_invitation(p_token in varchar2) return saas_user_invitations%rowtype is
    l_inv  saas_user_invitations%rowtype;
    l_hash raw(32);
  begin
    if p_token is null or length(p_token) > 100 then return null; end if;
    l_hash := token_of(p_token);
    select * into l_inv from saas_user_invitations
     where token_hash = l_hash and status = 'PENDING' and expires_at > saas_util.utc_now;
    return l_inv;
  exception when no_data_found or too_many_rows then
    return null;
  end find_invitation;

  function invitation_valid(p_token in varchar2) return varchar2 is
  begin
    return case when find_invitation(p_token).invitation_id is not null then 'Y' else 'N' end;
  end invitation_valid;

  function invitation_org(p_token in varchar2) return varchar2 is
    l_inv saas_user_invitations%rowtype := find_invitation(p_token);
    l_org saas_tenants.org_name%type;
  begin
    if l_inv.invitation_id is null then return null; end if;
    select org_name into l_org from saas_tenants where tenant_id = l_inv.tenant_id;
    return l_org;
  end invitation_org;

  function invitation_needs_account(p_token in varchar2) return varchar2 is
    l_inv saas_user_invitations%rowtype := find_invitation(p_token);
    l_cnt pls_integer;
  begin
    if l_inv.invitation_id is null then return 'Y'; end if;
    select count(*) into l_cnt from saas_users where email = l_inv.email and status = 'ACTIVE';
    return case when l_cnt = 0 then 'Y' else 'N' end;
  end invitation_needs_account;

  procedure accept_invitation(p_token in varchar2, p_full_name in varchar2, p_password in varchar2,
                              p_confirm in varchar2) is
    l_inv    saas_user_invitations%rowtype := find_invitation(p_token);
    l_user   saas_users%rowtype;
    l_first  number;
    l_params json_object_t := json_object_t();
    l_mail   number;
    l_org    saas_tenants.org_name%type;
  begin
    if l_inv.invitation_id is null then saas_util.raise_error('AUTH-013'); end if;
    begin
      select * into l_user from saas_users where email = l_inv.email;
    exception when no_data_found then
      l_user.user_id := null;
    end;
    saas_ctx.begin_system;
    begin
      select * into l_inv from saas_user_invitations where invitation_id = l_inv.invitation_id for update;
      if l_user.user_id is null then
        -- new account: the invitation email proves control of the mailbox
        saas_password.assert_policy(p_password, p_confirm, l_inv.email, nvl(p_full_name, l_inv.full_name));
        if trim(nvl(p_full_name, l_inv.full_name)) is null then saas_util.raise_error('VAL-001', 'Full name'); end if;
        insert into saas_users (email, email_canonical, full_name, password_hash, password_changed_at, email_verified_at,
                                failed_login_count, language_code, theme_pref, mfa_enabled, is_test_user, status)
        values (l_inv.email, saas_trial.canonical_email(l_inv.email), trim(nvl(p_full_name, l_inv.full_name)),
                saas_password.hash(p_password), saas_util.utc_now, saas_util.utc_now, 0, 'en', 'SYSTEM', 'N', 'N', 'ACTIVE')
        returning user_id into l_user.user_id;
        l_user.full_name := trim(nvl(p_full_name, l_inv.full_name));
      elsif l_user.status <> 'ACTIVE' then
        saas_util.raise_error('AUTH-013');
      end if;
      saas_subscription.assert_can_add(l_inv.tenant_id, 'USERS', 1);
      merge into saas_tenant_users t
      using (select l_inv.tenant_id tenant_id, l_user.user_id user_id from dual) s
         on (t.tenant_id = s.tenant_id and t.user_id = s.user_id)
       when matched then update set t.status = 'ACTIVE', t.joined_at = saas_util.utc_now
       when not matched then insert (tenant_id, user_id, is_owner, joined_at, status)
                             values (s.tenant_id, s.user_id, 'N', saas_util.utc_now, 'ACTIVE');
      insert into saas_user_roles (tenant_id, user_id, role_id, valid_from, granted_by, status)
      select l_inv.tenant_id, l_user.user_id, l_inv.role_id, trunc(sysdate), 'INVITATION', 'ACTIVE' from dual
       where not exists (select 1 from saas_user_roles where tenant_id = l_inv.tenant_id and user_id = l_user.user_id
                            and role_id = l_inv.role_id and status = 'ACTIVE');
      for c in (select c.company_id, rownum rn from saas_companies c
                 where c.tenant_id = l_inv.tenant_id and c.status = 'ACTIVE'
                   and (l_inv.company_ids is null
                        or c.company_id in (select column_value from table(saas_util.split_ids(l_inv.company_ids))))) loop
        insert into saas_user_companies (tenant_id, user_id, company_id, is_default, status)
        select l_inv.tenant_id, l_user.user_id, c.company_id, case when c.rn = 1 then 'Y' else 'N' end, 'ACTIVE' from dual
         where not exists (select 1 from saas_user_companies where tenant_id = l_inv.tenant_id and user_id = l_user.user_id
                              and company_id = c.company_id);
        l_first := nvl(l_first, c.company_id);
      end loop;
      for b in (select b.branch_id, b.company_id from saas_branches b
                 where b.tenant_id = l_inv.tenant_id and b.status = 'ACTIVE' and l_inv.branch_ids is not null
                   and b.branch_id in (select column_value from table(saas_util.split_ids(l_inv.branch_ids)))) loop
        insert into saas_user_branches (tenant_id, user_id, company_id, branch_id, is_default, status)
        select l_inv.tenant_id, l_user.user_id, b.company_id, b.branch_id, 'N', 'ACTIVE' from dual
         where not exists (select 1 from saas_user_branches where tenant_id = l_inv.tenant_id
                              and user_id = l_user.user_id and branch_id = b.branch_id);
      end loop;
      update saas_user_invitations
         set status = 'ACCEPTED', accepted_user_id = l_user.user_id, accepted_at = saas_util.utc_now, token_hash = null
       where invitation_id = l_inv.invitation_id;
      if l_user.last_tenant_id is null then
        update saas_users set last_tenant_id = l_inv.tenant_id, last_company_id = l_first where user_id = l_user.user_id;
      end if;
      -- tell the inviter
      select org_name into l_org from saas_tenants where tenant_id = l_inv.tenant_id;
      for i in (select email, full_name from saas_users where user_id = l_inv.invited_by_user_id and status = 'ACTIVE') loop
        l_params.put('USER_NAME', i.full_name);
        l_params.put('INVITEE_NAME', l_user.full_name);
        l_params.put('ORG_NAME', l_org);
        l_mail := saas_email.enqueue('INVITATION_ACCEPTED', i.email, l_params, 'en', l_inv.tenant_id,
                                     l_inv.invited_by_user_id, 'INV-ACC-' || l_inv.invitation_id);
      end loop;
      saas_ctx.end_system;
    exception when others then
      saas_ctx.end_system;
      raise;
    end;
    saas_audit.security_event('INVITATION_ACCEPTED', 'INFO', 'Invitation accepted', l_inv.tenant_id, l_user.user_id);
  end accept_invitation;

  -- ------------------------------------------------------------------ API keys
  function create_api_client(p_name in varchar2, p_scopes in varchar2, p_expires in date) return varchar2 is
    l_prefix varchar2(20) := 'afk_' || lower(substr(rawtohex(saas_crypto.random_bytes(4)), 1, 8));
    l_secret varchar2(100) := saas_crypto.random_token(32);
    l_id     number;
  begin
    saas_authz.assert_perm('INT.API', 'CREATE');
    if trim(p_name) is null then saas_util.raise_error('VAL-001', 'Name'); end if;
    if p_scopes is null then saas_util.raise_error('VAL-001', 'Scopes'); end if;
    if p_expires is not null and p_expires <= trunc(sysdate) then saas_util.raise_error('VAL-015', 'Expiry date'); end if;
    insert into cfg_api_clients (tenant_id, client_name, client_key_prefix, secret_hash, scopes, expires_at, status)
    values (saas_ctx.tenant_id, trim(p_name), l_prefix, saas_crypto.hmac('APIKEY', l_secret), p_scopes,
            nvl(p_expires, add_months(trunc(sysdate), 12)), 'ACTIVE')
    returning api_client_id into l_id;
    saas_audit.security_event('API_KEY_CREATED', 'INFO', 'API key ' || l_prefix || ' created');
    return l_prefix || '.' || l_secret;
  end create_api_client;

  procedure revoke_api_client(p_client_id in number) is
  begin
    saas_authz.assert_perm('INT.API', 'DEACTIVATE');
    update cfg_api_clients set status = 'REVOKED', revoked_at = saas_util.utc_now, secret_hash = null
     where api_client_id = p_client_id and tenant_id = saas_ctx.tenant_id and status = 'ACTIVE';
    if sql%rowcount = 0 then saas_util.raise_error('VAL-003'); end if;
    saas_audit.security_event('API_KEY_REVOKED', 'INFO', 'API key revoked');
  end revoke_api_client;

  -- ------------------------------------------------------------------ bank numbers
  procedure set_bank_numbers(p_account_id in number, p_account_number in varchar2, p_iban in varchar2) is
    l_iban varchar2(50) := upper(replace(p_iban, ' '));
  begin
    if p_account_number is null and p_iban is null then return; end if;
    saas_authz.assert_perm('FIN.BANK_ACCOUNT', 'EDIT');
    if l_iban is not null and not regexp_like(l_iban, '^[A-Z]{2}[0-9]{2}[A-Z0-9]{10,30}$') then
      saas_util.raise_error('VAL-015', 'IBAN');
    end if;
    if p_account_number is not null and not regexp_like(p_account_number, '^[A-Za-z0-9 -]{4,40}$') then
      saas_util.raise_error('VAL-015', 'Account number');
    end if;
    update cfg_company_bank_accounts
       set account_number_enc = case when p_account_number is not null then saas_crypto.encrypt_text(p_account_number) else account_number_enc end,
           account_number_masked = case when p_account_number is not null then saas_util.mask_tail(p_account_number, 4) else account_number_masked end,
           iban_enc = case when l_iban is not null then saas_crypto.encrypt_text(l_iban) else iban_enc end,
           iban_masked = case when l_iban is not null then saas_util.mask_tail(l_iban, 4) else iban_masked end
     where bank_account_id = p_account_id and tenant_id = saas_ctx.tenant_id and company_id = saas_ctx.company_id;
    if sql%rowcount = 0 then saas_util.raise_error('VAL-003'); end if;
  end set_bank_numbers;

  -- ------------------------------------------------------------------ support
  function create_support_request(p_category in varchar2, p_subject in varchar2, p_description in clob,
                                  p_priority in varchar2) return number is
    l_id     number;
    l_no     varchar2(30);
    l_params json_object_t := json_object_t();
    l_mail   number;
  begin
    saas_authz.assert_perm('HLP.SUPPORT', 'CREATE');
    if trim(p_subject) is null then saas_util.raise_error('VAL-001', 'Subject'); end if;
    if p_description is null or dbms_lob.getlength(p_description) = 0 then saas_util.raise_error('VAL-001', 'Description'); end if;
    l_no := 'SR-' || to_char(saas_util.utc_now, 'YYMMDD') || '-' || upper(substr(rawtohex(saas_crypto.random_bytes(3)), 1, 6));
    insert into saas_support_requests (tenant_id, ticket_no, company_id, requester_user_id, category, subject,
                                       description, priority, status)
    values (saas_ctx.tenant_id, l_no, saas_ctx.company_id, saas_ctx.user_id, p_category, trim(p_subject),
            p_description, nvl(p_priority, 'NORMAL'), 'OPEN')
    returning ticket_id into l_id;
    for u in (select email, full_name, language_code from saas_users where user_id = saas_ctx.user_id) loop
      l_params.put('USER_NAME', u.full_name);
      l_params.put('TICKET_NO', l_no);
      l_params.put('TICKET_SUBJECT', trim(p_subject));
      l_mail := saas_email.enqueue('SUPPORT_REQUEST_RECEIVED', u.email, l_params, u.language_code,
                                   saas_ctx.tenant_id, saas_ctx.user_id, 'SR-' || l_id);
    end loop;
    return l_id;
  end create_support_request;

  procedure add_support_reply(p_request_id in number, p_body in clob) is
    l_status saas_support_requests.status%type;
  begin
    saas_authz.assert_perm('HLP.SUPPORT', 'CREATE');
    if p_body is null or dbms_lob.getlength(p_body) = 0 then saas_util.raise_error('VAL-001', 'Message'); end if;
    select status into l_status from saas_support_requests
     where ticket_id = p_request_id and tenant_id = saas_ctx.tenant_id for update;
    if l_status = 'CLOSED' then saas_util.raise_error('VAL-003'); end if;
    insert into saas_support_replies (tenant_id, ticket_id, author_user_id, is_staff, is_internal, body)
    values (saas_ctx.tenant_id, p_request_id, saas_ctx.user_id, 'N', 'N', p_body);
    update saas_support_requests set status = case when status in ('WAITING_CUSTOMER', 'RESOLVED') then 'OPEN' else status end
     where ticket_id = p_request_id;
  exception when no_data_found then
    saas_util.raise_error('VAL-003');
  end add_support_reply;

  procedure close_support_request(p_request_id in number) is
  begin
    saas_authz.assert_perm('HLP.SUPPORT', 'EDIT');
    update saas_support_requests set status = 'CLOSED'
     where ticket_id = p_request_id and tenant_id = saas_ctx.tenant_id and status <> 'CLOSED';
    if sql%rowcount = 0 then saas_util.raise_error('VAL-003'); end if;
  end close_support_request;

  -- ------------------------------------------------------------------ membership status
  procedure set_member_status(p_user_id in number, p_status in varchar2) is
    l_tu saas_tenant_users%rowtype;
  begin
    saas_authz.assert_perm('USR.USER', 'DEACTIVATE');
    if p_status not in ('ACTIVE', 'SUSPENDED') then saas_util.raise_error('VAL-015', 'Status'); end if;
    select * into l_tu from saas_tenant_users
     where tenant_id = saas_ctx.tenant_id and user_id = p_user_id for update;
    if p_user_id = saas_ctx.user_id then saas_util.raise_error('SEC-014'); end if;
    if l_tu.is_owner = 'Y' then saas_util.raise_error('SEC-016'); end if;
    if l_tu.status not in ('ACTIVE', 'SUSPENDED') then saas_util.raise_error('VAL-003'); end if;
    if l_tu.status = p_status then return; end if;
    update saas_tenant_users set status = p_status where membership_id = l_tu.membership_id;
    if p_status = 'SUSPENDED' then
      -- end the member's sessions in this workspace; sessions bound to other workspaces are not affected
      update saas_user_sessions set status = 'REVOKED', revoked_at = saas_util.utc_now, revoke_reason = 'MEMBERSHIP_SUSPENDED'
       where user_id = p_user_id and tenant_id = saas_ctx.tenant_id and status = 'ACTIVE';
    end if;
    saas_audit.security_event(case p_status when 'SUSPENDED' then 'MEMBER_SUSPENDED' else 'MEMBER_REACTIVATED' end,
                              'INFO', 'Membership ' || l_tu.membership_id || ' set to ' || p_status,
                              saas_ctx.tenant_id, p_user_id);
  exception when no_data_found then
    saas_util.raise_error('VAL-003');
  end set_member_status;

  -- ------------------------------------------------------------------ plan change request
  function request_plan_change(p_plan_code in varchar2, p_period in varchar2, p_note in varchar2) return number is
    l_name saas_plans.plan_name%type;
  begin
    saas_authz.assert_perm('SUB.SUBSCRIPTION', 'MANAGE');
    select plan_name into l_name from saas_plans where plan_code = p_plan_code and status = 'ACTIVE' and is_public = 'Y';
    if p_period not in ('MONTHLY', 'YEARLY', 'NONE') then saas_util.raise_error('VAL-015', 'Billing period'); end if;
    return create_support_request('BILLING', 'Plan change request: ' || l_name
                                  || case p_period when 'NONE' then null else ' (' || initcap(p_period) || ')' end,
                                  'Requested plan: ' || p_plan_code || chr(10) || 'Billing period: ' || p_period
                                  || chr(10) || 'Current plan: ' || saas_subscription.current_plan_code(saas_ctx.tenant_id)
                                  || chr(10) || chr(10) || nvl(trim(p_note), '(no note)'), 'NORMAL');
  exception when no_data_found then
    saas_util.raise_error('VAL-015', 'Plan');
  end request_plan_change;
  -- ------------------------------------------------------------------ self service
  procedure update_my_profile(p_full_name in varchar2, p_phone in varchar2, p_language in varchar2, p_theme in varchar2) is
    l_cnt pls_integer;
  begin
    if saas_ctx.user_id is null then saas_util.raise_error('SEC-001'); end if;
    if trim(p_full_name) is null then saas_util.raise_error('VAL-001', 'Full name'); end if;
    if length(trim(p_full_name)) > 200 or length(p_phone) > 40 then saas_util.raise_error('VAL-006'); end if;
    if p_phone is not null and not regexp_like(p_phone, '^[+0-9 ().-]{4,40}$') then saas_util.raise_error('VAL-015', 'Phone'); end if;
    select count(*) into l_cnt from cfg_languages where language_code = p_language and status = 'ACTIVE';
    if l_cnt = 0 then saas_util.raise_error('VAL-015', 'Language'); end if;
    if p_theme not in ('LIGHT', 'DARK', 'SYSTEM') then saas_util.raise_error('VAL-015', 'Theme'); end if;
    saas_ctx.begin_system;
    begin
      update saas_users set full_name = trim(p_full_name), phone = p_phone, language_code = p_language, theme_pref = p_theme,
                            updated_at = saas_util.utc_now, updated_by = saas_ctx.user_id
       where user_id = saas_ctx.user_id;
      saas_ctx.end_system;
    exception when others then
      saas_ctx.end_system;
      raise;
    end;
  end update_my_profile;

  procedure sign_out_other_sessions is
  begin
    if saas_ctx.user_id is null then saas_util.raise_error('SEC-001'); end if;
    saas_auth.revoke_user_sessions(saas_ctx.user_id, 'Signed out by the user', p_except_current => true);
    saas_audit.security_event('SESSIONS_REVOKED', 'INFO', 'Other sessions signed out by the user', saas_ctx.tenant_id, saas_ctx.user_id);
  end sign_out_other_sessions;
end saas_config;
/
