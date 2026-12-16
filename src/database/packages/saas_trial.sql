create or replace package saas_trial authid definer as
  /* Trial abuse prevention: provider-aware email canonicalisation, disposable-domain detection,
     keyed (HMAC) trial history so that one mailbox gets at most one 90-day trial. */
  function email_domain(p_email in varchar2) return varchar2;
  function canonical_email(p_email in varchar2) return varchar2;
  function email_key(p_email in varchar2) return raw;
  function is_disposable(p_email in varchar2) return boolean;
  function trial_eligible(p_email in varchar2) return varchar2;    -- 'Y' / 'N'
  procedure record_trial(p_user_id in number, p_email in varchar2, p_tenant_id in number, p_expires_at in timestamp);
  procedure mark_status(p_tenant_id in number, p_status in varchar2, p_plan_code in varchar2 default null);
end saas_trial;
/
create or replace package body saas_trial as

  function email_domain(p_email in varchar2) return varchar2 is
  begin
    return lower(trim(regexp_substr(trim(p_email), '@(.+)$', 1, 1, null, 1)));
  end email_domain;

  function canonical_email(p_email in varchar2) return varchar2 is
    l_email  varchar2(320) := lower(trim(p_email));
    l_local  varchar2(320) := regexp_substr(l_email, '^([^@]+)@', 1, 1, null, 1);
    l_domain varchar2(320) := email_domain(l_email);
  begin
    if l_local is null or l_domain is null then
      return l_email;
    end if;
    if l_domain in ('gmail.com', 'googlemail.com') then
      -- Gmail ignores dots and anything after "+" in the local part
      l_local := replace(regexp_replace(l_local, '\+.*$', ''), '.', '');
      l_domain := 'gmail.com';
    elsif l_domain in ('outlook.com', 'hotmail.com', 'live.com', 'msn.com', 'icloud.com', 'me.com', 'mac.com',
                       'fastmail.com', 'proton.me', 'protonmail.com', 'pm.me', 'yandex.com', 'zoho.com') then
      l_local := regexp_replace(l_local, '\+.*$', '');      -- documented sub-addressing
    end if;
    return l_local || '@' || l_domain;
  end canonical_email;

  function email_key(p_email in varchar2) return raw is
  begin
    return saas_crypto.hmac('TRIAL-EMAIL', canonical_email(p_email));
  end email_key;

  function is_disposable(p_email in varchar2) return boolean is
    l_domain varchar2(320) := email_domain(p_email);
    l_count  pls_integer;
  begin
    if l_domain is null then return false; end if;
    -- exact domain or any parent domain (sub.mailinator.com -> mailinator.com)
    select count(*) into l_count
      from saas_disposable_domains d
     where (l_domain = d.domain_name or l_domain like '%.' || d.domain_name);
    return l_count > 0;
  end is_disposable;

  function trial_eligible(p_email in varchar2) return varchar2 is
    l_count pls_integer;
  begin
    if not saas_util.setting_bool('TRIAL_ENABLED', true) then
      return 'N';
    end if;
    select count(*) into l_count from saas_trial_history where email_key = saas_trial.email_key(p_email);
    return case when l_count = 0 then 'Y' else 'N' end;
  end trial_eligible;

  procedure record_trial(p_user_id in number, p_email in varchar2, p_tenant_id in number, p_expires_at in timestamp) is
  begin
    insert into saas_trial_history (user_id, email_key, tenant_id, activated_at, expires_at, status)
    values (p_user_id, email_key(p_email), p_tenant_id, saas_util.utc_now, p_expires_at, 'ACTIVE');
  end record_trial;

  procedure mark_status(p_tenant_id in number, p_status in varchar2, p_plan_code in varchar2 default null) is
  begin
    update saas_trial_history
       set status = p_status,
           converted_at = case when p_status = 'CONVERTED' then saas_util.utc_now else converted_at end,
           converted_plan_code = case when p_status = 'CONVERTED' then p_plan_code else converted_plan_code end,
           data_deleted_at = case when p_status = 'DATA_DELETED' then saas_util.utc_now else data_deleted_at end
     where tenant_id = p_tenant_id
       and status in ('ACTIVE', 'EXPIRED', 'DOWNGRADED');
  end mark_status;

end saas_trial;
/
