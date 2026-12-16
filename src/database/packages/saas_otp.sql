create or replace package saas_otp authid definer as
  /* Email one-time passcodes: 6 digits from the CSPRNG, keyed hash only (HMAC over challenge id and code),
     5-minute expiry, 5 attempts, 60-second resend cooldown, daily cap per address and per IP,
     purpose + APEX session binding, constant-time comparison, single use.
     The plain code exists only in memory long enough to render the encrypted email. */
  function issue(p_purpose in varchar2, p_subject_ref in number, p_email in varchar2,
                 p_template in varchar2, p_params in json_object_t default null,
                 p_language in varchar2 default 'en') return number;
  function verify(p_purpose in varchar2, p_subject_ref in number, p_code in varchar2) return boolean;
  procedure consume(p_purpose in varchar2, p_subject_ref in number);
  function is_verified(p_purpose in varchar2, p_subject_ref in number) return boolean;
  function resend_wait_seconds(p_purpose in varchar2, p_subject_ref in number) return number;
  function seconds_left(p_purpose in varchar2, p_subject_ref in number) return number;
  procedure cleanup;
  -- test support (refused inside APEX requests)
  function issue_for_test(p_purpose in varchar2, p_subject_ref in number, p_email in varchar2,
                          p_session in number, p_code out varchar2) return number;
  function verify_for_test(p_purpose in varchar2, p_subject_ref in number, p_code in varchar2, p_session in number) return boolean;
end saas_otp;
/
create or replace package body saas_otp as

  function code_hash(p_otp_id in number, p_code in varchar2) return raw is
  begin
    return saas_crypto.hmac('OTP', p_otp_id || ':' || p_code);
  end code_hash;

  function session_id return number is
  begin
    return saas_ctx.apex_session_id;
  end session_id;

  function issue_in_session(p_purpose in varchar2, p_subject_ref in number, p_email in varchar2, p_session in number,
                            p_template in varchar2, p_params in json_object_t, p_language in varchar2,
                            p_code out varchar2) return number is
    l_len    pls_integer := 6;
    l_ttl    pls_integer := nvl(saas_util.setting_num('OTP_TTL_SECONDS'), 300);
    l_max    pls_integer := nvl(saas_util.setting_num('OTP_MAX_ATTEMPTS'), 5);
    l_cool   pls_integer := nvl(saas_util.setting_num('OTP_RESEND_COOLDOWN_SECONDS'), 60);
    l_last   timestamp;
    l_id     number;
    l_email_id number;
    l_params json_object_t := coalesce(p_params, json_object_t());
    l_ip     varchar2(100) := saas_audit.client_ip;
    l_hash   raw(32);
  begin
    if p_session is null then
      saas_util.raise_error('SEC-001');
    end if;
    select max(issued_at) into l_last
      from saas_otp_challenges
     where purpose = p_purpose and subject_ref = p_subject_ref and apex_session_id = p_session;
    if l_last is not null and l_last > saas_util.utc_now - numtodsinterval(l_cool, 'SECOND') then
      saas_util.raise_error('AUTH-011', ceil(l_cool - (extract(second from (saas_util.utc_now - l_last))
                                                      + extract(minute from (saas_util.utc_now - l_last)) * 60)));
    end if;
    if not saas_ratelimit.hit('OTP_EMAIL_DAY', saas_trial.canonical_email(p_email),
                              nvl(saas_util.setting_num('OTP_DAILY_LIMIT_PER_EMAIL'), 10), 86400)
       or (l_ip is not null and not saas_ratelimit.hit('OTP_IP_DAY', l_ip,
                              nvl(saas_util.setting_num('OTP_DAILY_LIMIT_PER_IP'), 30), 86400)) then
      saas_audit.abuse_event('OTP_DAILY_LIMIT', saas_trial.canonical_email(p_email), p_purpose);
      saas_util.raise_error('AUTH-012');
    end if;

    update saas_otp_challenges set status = 'SUPERSEDED'
     where purpose = p_purpose and subject_ref = p_subject_ref and status = 'ISSUED';

    p_code := saas_crypto.random_digits(l_len);
    insert into saas_otp_challenges (purpose, subject_ref, apex_session_id, email_hash, code_hash, attempts, max_attempts,
                                     issued_at, expires_at, status)
    values (p_purpose, p_subject_ref, p_session, saas_crypto.hmac('EMAIL', saas_trial.canonical_email(p_email)),
            saas_crypto.random_bytes(32), 0, l_max, saas_util.utc_now,
            saas_util.utc_now + numtodsinterval(l_ttl, 'SECOND'), 'ISSUED')
    returning otp_id into l_id;
    l_hash := code_hash(l_id, p_code);
    update saas_otp_challenges set code_hash = l_hash where otp_id = l_id;

    if p_template is not null then
      l_params.put('OTP_CODE', p_code);
      l_params.put('EXPIRY_MINUTES', to_char(ceil(l_ttl / 60)));
      l_email_id := saas_email.enqueue(p_template, p_email, l_params, p_language,
                                       p_idempotency_key => 'OTP-' || l_id, p_priority => 1,
                                       p_ttl_minutes => ceil(l_ttl / 60));
      update saas_otp_challenges set email_id = l_email_id where otp_id = l_id;
    end if;
    return l_id;
  end issue_in_session;

  function issue(p_purpose in varchar2, p_subject_ref in number, p_email in varchar2,
                 p_template in varchar2, p_params in json_object_t default null,
                 p_language in varchar2 default 'en') return number is
    l_code varchar2(10);
    l_id   number;
  begin
    l_id := issue_in_session(p_purpose, p_subject_ref, p_email, session_id, p_template, p_params, p_language, l_code);
    l_code := null;   -- never returned, logged or stored in clear
    return l_id;
  end issue;

  function verify_in_session(p_purpose in varchar2, p_subject_ref in number, p_code in varchar2, p_session in number) return boolean is
    pragma autonomous_transaction;
    l_row saas_otp_challenges%rowtype;
    l_ok  boolean;
  begin
    begin
      select * into l_row
        from saas_otp_challenges
       where otp_id = (select max(otp_id) from saas_otp_challenges
                        where purpose = p_purpose and subject_ref = p_subject_ref and status = 'ISSUED')
         for update;
    exception when no_data_found then
      commit;
      return false;
    end;
    if l_row.apex_session_id <> p_session then
      saas_audit.security_event('OTP_SESSION_MISMATCH', 'MEDIUM', 'purpose=' || p_purpose);
      commit;
      return false;
    end if;
    if l_row.expires_at < saas_util.utc_now then
      update saas_otp_challenges set status = 'EXPIRED' where otp_id = l_row.otp_id;
      commit;
      return false;
    end if;
    l_ok := p_code is not null and regexp_like(p_code, '^[0-9]{6}$')
            and saas_crypto.secure_equals(code_hash(l_row.otp_id, p_code), l_row.code_hash);
    if l_ok then
      update saas_otp_challenges
         set status = 'VERIFIED', verified_at = saas_util.utc_now, attempts = attempts + 1
       where otp_id = l_row.otp_id;
    else
      update saas_otp_challenges
         set attempts = attempts + 1,
             status = case when attempts + 1 >= max_attempts then 'FAILED' else status end
       where otp_id = l_row.otp_id;
      if l_row.attempts + 1 >= l_row.max_attempts then
        saas_audit.security_event('OTP_ATTEMPTS_EXHAUSTED', 'MEDIUM', 'purpose=' || p_purpose);
      end if;
    end if;
    commit;
    return l_ok;
  end verify_in_session;

  function verify(p_purpose in varchar2, p_subject_ref in number, p_code in varchar2) return boolean is
  begin
    return verify_in_session(p_purpose, p_subject_ref, trim(p_code), session_id);
  end verify;

  function is_verified(p_purpose in varchar2, p_subject_ref in number) return boolean is
    l_count pls_integer;
    l_sess  number := session_id;
  begin
    select count(*) into l_count
      from saas_otp_challenges
     where purpose = p_purpose and subject_ref = p_subject_ref and status = 'VERIFIED'
       and apex_session_id = nvl(l_sess, apex_session_id)
       and verified_at > saas_util.utc_now - numtodsinterval(nvl(saas_util.setting_num('OTP_VERIFIED_VALID_SECONDS'), 900), 'SECOND');
    return l_count > 0;
  end is_verified;

  procedure consume(p_purpose in varchar2, p_subject_ref in number) is
  begin
    update saas_otp_challenges set status = 'CONSUMED', consumed_at = saas_util.utc_now
     where purpose = p_purpose and subject_ref = p_subject_ref and status = 'VERIFIED';
  end consume;

  function resend_wait_seconds(p_purpose in varchar2, p_subject_ref in number) return number is
    l_last timestamp;
    l_cool pls_integer := nvl(saas_util.setting_num('OTP_RESEND_COOLDOWN_SECONDS'), 60);
  begin
    select max(issued_at) into l_last from saas_otp_challenges where purpose = p_purpose and subject_ref = p_subject_ref;
    if l_last is null then return 0; end if;
    return greatest(0, ceil(l_cool - ((cast(saas_util.utc_now as date) - cast(l_last as date)) * 86400)));
  end resend_wait_seconds;

  function seconds_left(p_purpose in varchar2, p_subject_ref in number) return number is
    l_exp timestamp;
  begin
    select max(expires_at) into l_exp from saas_otp_challenges
     where purpose = p_purpose and subject_ref = p_subject_ref and status = 'ISSUED';
    if l_exp is null then return 0; end if;
    return greatest(0, round((cast(l_exp as date) - cast(saas_util.utc_now as date)) * 86400));
  end seconds_left;

  procedure cleanup is
  begin
    update saas_otp_challenges set status = 'EXPIRED' where status = 'ISSUED' and expires_at < saas_util.utc_now;
    delete from saas_otp_challenges
     where issued_at < saas_util.utc_now - numtodsinterval(nvl(saas_util.setting_num('OTP_RETENTION_DAYS'), 30), 'DAY');
  end cleanup;

  procedure assert_not_web is
  begin
    if session_id is not null then
      raise_application_error(-20202, 'Test helpers are not available inside an APEX request.');
    end if;
  end assert_not_web;

  function issue_for_test(p_purpose in varchar2, p_subject_ref in number, p_email in varchar2,
                          p_session in number, p_code out varchar2) return number is
  begin
    assert_not_web;
    return issue_in_session(p_purpose, p_subject_ref, p_email, p_session, null, null, 'en', p_code);
  end issue_for_test;

  function verify_for_test(p_purpose in varchar2, p_subject_ref in number, p_code in varchar2, p_session in number) return boolean is
  begin
    assert_not_web;
    return verify_in_session(p_purpose, p_subject_ref, p_code, p_session);
  end verify_for_test;

end saas_otp;
/
