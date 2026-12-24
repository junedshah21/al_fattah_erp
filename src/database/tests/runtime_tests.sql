-- =====================================================================================
-- AL FATTAH ERP - Phase 01 runtime tests (database layer)
-- Run as the application schema owner in a DEV or TEST installation only.
-- The script refuses to run when ENVIRONMENT_TYPE = PROD.
-- Test data uses example.com addresses and provisioning keys starting with TEST-, is
-- committed (several security functions use autonomous transactions) and is removed by
-- the cleanup at the start and the end of the run. No email is processed except one
-- synthetic message, and only when EMAIL_PROVIDER = LOG_ONLY.
-- Output: one line per test (PASS/FAIL/SKIP) and a summary; the last block raises
-- ORA-20999 when any test failed, so SQLcl/sqlplus can exit non-zero.
-- =====================================================================================
set define off
set verify off
set sqlblanklines on
set serveroutput on size unlimited

create or replace package aferp_test authid definer as
  procedure start_run;
  procedure ok(p_name in varchar2, p_cond in boolean, p_detail in varchar2 default null);
  procedure skip(p_name in varchar2, p_reason in varchar2);
  procedure expect_code(p_name in varchar2, p_sqlerrm in varchar2, p_code in varchar2);
  procedure fail_unexpected(p_name in varchar2, p_sqlerrm in varchar2);
  procedure no_error(p_name in varchar2);
  function  code_of(p_sqlerrm in varchar2) return varchar2;
  procedure summary;
  procedure cleanup;
  function  new_user(p_email in varchar2, p_name in varchar2, p_password in varchar2) return number;
  function  provision(p_email in varchar2, p_org in varchar2, p_password in varchar2, p_country in varchar2 default 'AE') return number;
  g_pass pls_integer := 0;
  g_fail pls_integer := 0;
  g_skip pls_integer := 0;
end aferp_test;
/
create or replace package body aferp_test as

  procedure line(p_status in varchar2, p_name in varchar2, p_detail in varchar2) is
  begin
    dbms_output.put_line(rpad(p_status, 5) || ' ' || p_name || case when p_detail is not null then '  -- ' || substr(p_detail, 1, 300) end);
  end line;

  procedure start_run is
  begin
    g_pass := 0; g_fail := 0; g_skip := 0;
    if upper(saas_util.setting('ENVIRONMENT_TYPE', 'DEV')) = 'PROD' then
      raise_application_error(-20998, 'Runtime tests are disabled in PROD installations.');
    end if;
    if saas_ctx.apex_session_id is not null then
      raise_application_error(-20998, 'Run the tests from SQLcl, SQL*Plus or SQL Workshop, not from an application page.');
    end if;
  end start_run;

  procedure ok(p_name in varchar2, p_cond in boolean, p_detail in varchar2 default null) is
  begin
    if p_cond then g_pass := g_pass + 1; line('PASS', p_name, null);
    else g_fail := g_fail + 1; line('FAIL', p_name, p_detail); end if;
  end ok;

  procedure skip(p_name in varchar2, p_reason in varchar2) is
  begin
    g_skip := g_skip + 1; line('SKIP', p_name, p_reason);
  end skip;

  function code_of(p_sqlerrm in varchar2) return varchar2 is
  begin
    return saas_util.error_code_of(p_sqlerrm);
  end code_of;

  procedure expect_code(p_name in varchar2, p_sqlerrm in varchar2, p_code in varchar2) is
  begin
    ok(p_name, code_of(p_sqlerrm) = p_code or (p_code like 'ORA-%' and instr(p_sqlerrm, p_code) > 0),
       'expected ' || p_code || ', got: ' || p_sqlerrm);
  end expect_code;

  procedure fail_unexpected(p_name in varchar2, p_sqlerrm in varchar2) is
  begin
    ok(p_name, false, 'unexpected error: ' || p_sqlerrm);
  end fail_unexpected;

  procedure no_error(p_name in varchar2) is
  begin
    ok(p_name, false, 'expected an error but the operation succeeded');
  end no_error;

  procedure summary is
  begin
    dbms_output.put_line('----------------------------------------------------------------');
    dbms_output.put_line('RESULT: ' || g_pass || ' passed, ' || g_fail || ' failed, ' || g_skip || ' skipped');
  end summary;

  function new_user(p_email in varchar2, p_name in varchar2, p_password in varchar2) return number is
    l_id number;
  begin
    saas_ctx.begin_system;
    insert into saas_users (email, email_canonical, full_name, password_hash, password_changed_at, email_verified_at,
                            failed_login_count, language_code, theme_pref, mfa_enabled, is_test_user, status)
    values (lower(p_email), saas_trial.canonical_email(p_email), p_name, saas_password.hash(p_password),
            saas_util.utc_now, saas_util.utc_now, 0, 'en', 'SYSTEM', 'N', 'Y', 'ACTIVE')
    returning user_id into l_id;
    saas_ctx.end_system;
    return l_id;
  exception when others then
    saas_ctx.end_system;
    raise;
  end new_user;

  function provision(p_email in varchar2, p_org in varchar2, p_password in varchar2, p_country in varchar2 default 'AE') return number is
    l_pid number;
    l_tid number;
  begin
    insert into saas_pending_registrations (apex_session_id, email, email_canonical, full_name, password_hash, org_name,
                                            company_name, country_code, industry_code, business_size, language_code,
                                            terms_accepted_at, privacy_accepted_at, terms_version, existing_account,
                                            current_step, expires_at, verified_at, created_at, status)
    values (900000000000 + trunc(dbms_random.value(1, 99999999)), lower(p_email), saas_trial.canonical_email(p_email),
            'Test ' || p_org, saas_password.hash(p_password), p_org, p_org || ' LLC', p_country, 'SERVICES', '1-10', 'en',
            saas_util.utc_now, saas_util.utc_now, '1.0', 'N', 4, saas_util.utc_now + interval '1' hour,
            saas_util.utc_now, saas_util.utc_now, 'VERIFIED')
    returning pending_id into l_pid;
    l_tid := saas_provisioning.provision(l_pid);
    saas_ctx.begin_system;
    update saas_tenants set provisioning_key = 'TEST-' || l_pid where tenant_id = l_tid;
    update saas_users set is_test_user = 'Y' where email = lower(p_email);
    saas_ctx.end_system;
    commit;
    return l_tid;
  exception when others then
    saas_ctx.end_system;
    raise;
  end provision;

  procedure delete_where(p_table in varchar2, p_where in varchar2, p_ok in out boolean) is
  begin
    execute immediate 'delete from ' || dbms_assert.simple_sql_name(p_table) || ' where ' || p_where;
  exception when others then
    if sqlcode = -2292 then p_ok := false; else raise; end if;   -- child rows remain: retry next pass
  end delete_where;

  procedure cleanup is
    l_ok boolean;
    l_tenants varchar2(4000);
    l_users varchar2(4000);
  begin
    saas_ctx.clear_test_context;
    saas_ctx.begin_system;
    saas_audit.suppress_for_install(true);
    select listagg(tenant_id, ',') within group (order by tenant_id) into l_tenants
      from saas_tenants where provisioning_key like 'TEST-%';
    select listagg(user_id, ',') within group (order by user_id) into l_users
      from saas_users where is_test_user = 'Y';
    if l_tenants is not null then
      update saas_tenants set owner_user_id = null where tenant_id in (select column_value from table(saas_util.split_ids(l_tenants)));
      for pass in 1 .. 12 loop
        l_ok := true;
        for t in (select c.table_name from user_tab_columns c join user_tables t on t.table_name = c.table_name
                   where c.column_name = 'TENANT_ID' and c.table_name not in ('SAAS_TENANTS')
                   order by c.table_name) loop
          delete_where(t.table_name, 'tenant_id in (' || l_tenants || ')', l_ok);
        end loop;
        exit when l_ok;
      end loop;
      delete from saas_deletion_history where tenant_ref in (select workspace_slug from saas_tenants
                                                              where tenant_id in (select column_value from table(saas_util.split_ids(l_tenants))));
      delete from saas_tenants where tenant_id in (select column_value from table(saas_util.split_ids(l_tenants)));
    end if;
    if l_users is not null then
      for pass in 1 .. 6 loop
        l_ok := true;
        for f in (select c.table_name, cc.column_name
                    from user_constraints c
                    join user_cons_columns cc on cc.constraint_name = c.constraint_name
                    join user_constraints p on p.constraint_name = c.r_constraint_name
                   where c.constraint_type = 'R' and p.table_name = 'SAAS_USERS' and c.table_name <> 'SAAS_USERS') loop
          delete_where(f.table_name, f.column_name || ' in (' || l_users || ')', l_ok);
        end loop;
        exit when l_ok;
      end loop;
      delete from saas_users where is_test_user = 'Y';
    end if;
    delete from saas_pending_registrations where email like '%@example.com' and apex_session_id >= 900000000000;
    delete from saas_admin_init_tokens where email like 'aferp.test.%@example.com';
    delete from saas_email_queue where to_address like 'aferp.test.%@example.com';
    delete from saas_trial_history where email_key in (saas_trial.email_key('aftester@gmail.com'));
    delete from saas_rate_limits where scope_code like 'TEST%';
    saas_audit.suppress_for_install(false);
    saas_ctx.end_system;
    commit;
  exception when others then
    saas_audit.suppress_for_install(false);
    saas_ctx.end_system;
    rollback;
    raise;
  end cleanup;

end aferp_test;
/
exec aferp_test.start_run
exec aferp_test.cleanup

prompt == 1. Cryptography ==========================================================
declare
  r1 raw(32); r2 raw(32);
  c raw(2000);
  l clob; e blob;
begin
  r1 := saas_crypto.random_bytes(32); r2 := saas_crypto.random_bytes(32);
  aferp_test.ok('CRY-01 random_bytes returns 32 distinct bytes', utl_raw.length(r1) = 32 and r1 <> r2);
  aferp_test.ok('CRY-02 random_digits returns 6 digits', regexp_like(saas_crypto.random_digits(6), '^[0-9]{6}$'));
  aferp_test.ok('CRY-03 HMAC is deterministic per purpose',
                saas_crypto.hmac('T', 'x') = saas_crypto.hmac('T', 'x') and saas_crypto.hmac('T', 'x') <> saas_crypto.hmac('U', 'x'));
  aferp_test.ok('CRY-04 secure_equals', saas_crypto.secure_equals(r1, r1) and not saas_crypto.secure_equals(r1, r2));
  c := saas_crypto.encrypt_text('Sensitive value 123');
  aferp_test.ok('CRY-05 encrypt/decrypt text round trip', saas_crypto.decrypt_text(c) = 'Sensitive value 123'
                and utl_raw.cast_to_varchar2(c) not like '%Sensitive%');
  dbms_lob.createtemporary(l, true);
  for i in 1 .. 4000 loop dbms_lob.writeappend(l, 10, 'long text '); end loop;
  e := saas_crypto.encrypt_clob(l);
  aferp_test.ok('CRY-06 encrypt/decrypt clob round trip (40k chars)', dbms_lob.compare(saas_crypto.decrypt_clob(e), l) = 0);
  begin
    c := utl_raw.overlay(utl_raw.bit_xor(utl_raw.substr(c, 20, 1), hextoraw('01')), c, 20);
    aferp_test.ok('CRY-07 tampered ciphertext is rejected', saas_crypto.decrypt_text(c) is null);
  exception when others then
    aferp_test.ok('CRY-07 tampered ciphertext is rejected', true);
  end;
end;
/

prompt == 2. Password storage ======================================================
declare
  h varchar2(400);
  t number;
begin
  h := saas_password.hash('Correct-Horse-9');
  aferp_test.ok('PWD-01 versioned PBKDF2 format', h like '$pbkdf2-sha256$v=1$i=%$%$%');
  aferp_test.ok('PWD-02 correct password verifies', saas_password.verify('Correct-Horse-9', h));
  aferp_test.ok('PWD-03 wrong password rejected', not saas_password.verify('Correct-Horse-8', h));
  aferp_test.ok('PWD-04 unique salt per hash', h <> saas_password.hash('Correct-Horse-9'));
  aferp_test.ok('PWD-05 plain-text not contained in hash', instr(h, 'Correct') = 0);
  aferp_test.ok('PWD-06 short password rejected by policy', saas_password.policy_error('Ab1!') is not null);
  aferp_test.ok('PWD-07 common password rejected by policy', saas_password.policy_error('Password123!') is not null);
  aferp_test.ok('PWD-08 strong password accepted by policy', saas_password.policy_error('Teal-Harbor-Quartz-42') is null);
  aferp_test.ok('PWD-09 legacy/unknown format never verifies', not saas_password.verify('x', '5f4dcc3b5aa765d61d8327deb882cf99'));
  t := saas_password.benchmark(nvl(saas_util.setting_num('PASSWORD_PBKDF2_ITERATIONS'), 210000));
  dbms_output.put_line('INFO  PBKDF2 benchmark: ' || saas_util.setting_num('PASSWORD_PBKDF2_ITERATIONS') || ' iterations took ' || round(t, 3) || ' s on this server');
  aferp_test.ok('PWD-10 configured work factor completes within 5 s', t < 5, 'took ' || t || ' s');
end;
/

prompt == 3. CAPTCHA ===============================================================
declare
  l_id raw(16);
  l_ans varchar2(20);
  l_img blob;
  l_row saas_captcha_challenges%rowtype;
  l_sess number := 910000000001;
  l_ok boolean;
begin
  l_id := saas_captcha.issue_for_test('TEST', l_sess, l_ans);
  commit;
  select * into l_row from saas_captcha_challenges where challenge_id = l_id;
  aferp_test.ok('CAP-01 6-character answer from restricted alphabet', regexp_like(l_ans, '^[ABCDEFGHJKMNPQRSTUVWXYZ2-9]{6}$'));
  aferp_test.ok('CAP-02 PNG image generated', dbms_lob.getlength(l_row.image_blob) > 500
                and rawtohex(dbms_lob.substr(l_row.image_blob, 8, 1)) = '89504E470D0A1A0A');
  aferp_test.ok('CAP-03 answer stored only as HMAC', l_row.answer_hash is not null
                and rawtohex(l_row.answer_hash) not like '%' || rawtohex(utl_raw.cast_to_raw(l_ans)) || '%'
                and nvl(l_row.prompt_text, '-') not like '%' || l_ans || '%');
  aferp_test.ok('CAP-04 expiry set to 5 minutes', l_row.expires_at between saas_util.utc_now + interval '4' minute and saas_util.utc_now + interval '6' minute);
  aferp_test.ok('CAP-05 wrong answer rejected', not saas_captcha.verify_for_test('TEST', 'ZZZZZZ', l_sess));
  aferp_test.ok('CAP-06 wrong session rejected', not saas_captcha.verify_for_test('TEST', l_ans, l_sess + 1));
  aferp_test.ok('CAP-07 purpose binding (LOGIN answer not valid for TEST)', not saas_captcha.verify_for_test('LOGIN', l_ans, l_sess));
  aferp_test.ok('CAP-08 correct answer accepted (case-insensitive)', saas_captcha.verify_for_test('TEST', lower(l_ans), l_sess));
  aferp_test.ok('CAP-09 replay rejected (single use)', not saas_captcha.verify_for_test('TEST', l_ans, l_sess));
  select * into l_row from saas_captcha_challenges where challenge_id = l_id;
  aferp_test.ok('CAP-10 image purged after use', l_row.image_blob is null and l_row.status = 'CONSUMED');
  -- attempt exhaustion
  l_id := saas_captcha.issue_for_test('TEST', l_sess, l_ans);
  commit;
  for i in 1 .. 5 loop l_ok := saas_captcha.verify_for_test('TEST', 'WRONG' || i, l_sess); end loop;
  aferp_test.ok('CAP-11 correct answer rejected after 5 failed attempts', not saas_captcha.verify_for_test('TEST', l_ans, l_sess));
  -- expiry
  l_id := saas_captcha.issue_for_test('TEST', l_sess, l_ans);
  update saas_captcha_challenges set expires_at = saas_util.utc_now - interval '1' second where challenge_id = l_id;
  commit;
  aferp_test.ok('CAP-12 expired challenge rejected', not saas_captcha.verify_for_test('TEST', l_ans, l_sess));
end;
/

prompt == 4. Email OTP =============================================================
declare
  l_id number; l_code varchar2(10); l_row saas_otp_challenges%rowtype;
  l_sess number := 910000000002;
  l_ok boolean;
begin
  l_id := saas_otp.issue_for_test('TEST', 424242, 'aferp.test.otp@example.com', l_sess, l_code);
  commit;
  select * into l_row from saas_otp_challenges where otp_id = l_id;
  aferp_test.ok('OTP-01 6-digit numeric code', regexp_like(l_code, '^[0-9]{6}$'));
  aferp_test.ok('OTP-02 code stored only as keyed hash', utl_raw.length(l_row.code_hash) = 32
                and rawtohex(l_row.code_hash) not like '%' || rawtohex(utl_raw.cast_to_raw(l_code)) || '%');
  aferp_test.ok('OTP-03 5-minute expiry and 5 attempts', l_row.max_attempts = 5
                and l_row.expires_at between saas_util.utc_now + interval '4' minute and saas_util.utc_now + interval '6' minute);
  begin
    l_id := saas_otp.issue_for_test('TEST', 424242, 'aferp.test.otp@example.com', l_sess, l_code);
    aferp_test.no_error('OTP-04 resend within 60 s is refused');
  exception when others then aferp_test.expect_code('OTP-04 resend within 60 s is refused', sqlerrm, 'AUTH-011');
  end;
  aferp_test.ok('OTP-05 wrong code rejected', not saas_otp.verify_for_test('TEST', 424242, '000000', l_sess));
  aferp_test.ok('OTP-06 other session rejected', not saas_otp.verify_for_test('TEST', 424242, l_code, l_sess + 5));
  aferp_test.ok('OTP-07 correct code accepted', saas_otp.verify_for_test('TEST', 424242, l_code, l_sess));
  aferp_test.ok('OTP-08 code cannot be verified twice', not saas_otp.verify_for_test('TEST', 424242, l_code, l_sess));
  saas_otp.consume('TEST', 424242);
  select count(*) into l_id from saas_otp_challenges where subject_ref = 424242 and status = 'CONSUMED';
  aferp_test.ok('OTP-09 verified code is consumed (single use)', l_id = 1);
  -- attempts exhaustion on a fresh code
  update saas_otp_challenges set issued_at = issued_at - interval '2' minute where subject_ref = 424242;
  commit;
  l_id := saas_otp.issue_for_test('TEST', 424242, 'aferp.test.otp@example.com', l_sess, l_code);
  commit;
  for i in 1 .. 5 loop l_ok := saas_otp.verify_for_test('TEST', 424242, '999999', l_sess); end loop;
  aferp_test.ok('OTP-10 correct code rejected after 5 failed attempts', not saas_otp.verify_for_test('TEST', 424242, l_code, l_sess));
  delete from saas_otp_challenges where subject_ref = 424242;
  commit;
end;
/

prompt == 5. Trial eligibility and email canonicalisation ==========================
declare
  l_t number;
begin
  aferp_test.ok('TRL-01 Gmail dots and +tags canonicalised', saas_trial.canonical_email('A.F.Tester+promo@GoogleMail.com') = 'aftester@gmail.com');
  aferp_test.ok('TRL-02 Outlook +tag removed, dots kept', saas_trial.canonical_email('first.last+x@outlook.com') = 'first.last@outlook.com');
  aferp_test.ok('TRL-03 unknown providers keep aliases', saas_trial.canonical_email('first.last+x@example.com') = 'first.last+x@example.com');
  aferp_test.ok('TRL-04 disposable domain detected', saas_trial.is_disposable('a@mailinator.com'));
  aferp_test.ok('TRL-05 disposable sub-domain detected', saas_trial.is_disposable('a@inbox.mailinator.com'));
  aferp_test.ok('TRL-06 normal domain not disposable', not saas_trial.is_disposable('a@example.com'));
  saas_ctx.begin_system;
  insert into saas_trial_history (user_id, email_key, tenant_id, activated_at, expires_at, status)
  values (null, saas_trial.email_key('aftester@gmail.com'), null, saas_util.utc_now - 100, saas_util.utc_now - 10, 'DATA_DELETED');
  saas_ctx.end_system;
  aferp_test.ok('TRL-07 previous trial blocks a Gmail alias variant', saas_trial.trial_eligible('a.f.tester+again@googlemail.com') = 'N');
  aferp_test.ok('TRL-08 new address is eligible', saas_trial.trial_eligible('someone.new@example.com') = 'Y');
  rollback;
end;
/

prompt == 6. Provisioning ==========================================================
declare
  l_a number; l_b number; l_cnt number; l_owner number; l_plan varchar2(30); l_sub saas_subscriptions%rowtype;
begin
  l_a := aferp_test.provision('aferp.test.owner.a@example.com', 'Test Alpha Trading', 'Teal-Harbor-Quartz-42', 'AE');
  select owner_user_id into l_owner from saas_tenants where tenant_id = l_a;
  aferp_test.ok('PRV-01 tenant provisioned and active', l_a is not null and l_owner is not null);
  select count(*) into l_cnt from saas_companies where tenant_id = l_a;
  aferp_test.ok('PRV-02 one company created', l_cnt = 1);
  select count(*) into l_cnt from saas_branches where tenant_id = l_a and is_head_office = 'Y';
  aferp_test.ok('PRV-03 head-office branch created', l_cnt = 1);
  select count(*) into l_cnt from saas_roles where tenant_id = l_a and is_system = 'Y';
  aferp_test.ok('PRV-04 role templates copied (7)', l_cnt = 7);
  select count(*) into l_cnt from saas_user_roles ur join saas_roles r on r.role_id = ur.role_id
   where ur.tenant_id = l_a and ur.user_id = l_owner and r.role_code = 'TENANT_OWNER';
  aferp_test.ok('PRV-05 owner holds TENANT_OWNER role', l_cnt = 1);
  l_plan := saas_subscription.current_plan_code(l_a);
  select * into l_sub from saas_subscriptions where tenant_id = l_a and is_current = 'Y';
  aferp_test.ok('PRV-06 eligible account receives the 90-day trial', l_plan = 'TRIAL' and l_sub.end_date - l_sub.start_date = 90);
  select count(*) into l_cnt from saas_trial_history where tenant_id = l_a;
  aferp_test.ok('PRV-07 trial recorded in trial history (keyed email only)', l_cnt = 1);
  select count(*) into l_cnt from saas_email_queue where tenant_id = l_a and template_code = 'TRIAL_STARTED' and status = 'QUEUED';
  aferp_test.ok('PRV-08 trial welcome email queued (not sent)', l_cnt = 1);
  select count(*) into l_cnt from saas_pending_registrations where provisioned_tenant_id = l_a and password_hash is null and status = 'PROVISIONED';
  aferp_test.ok('PRV-09 pending registration closed and password hash removed', l_cnt = 1);
  -- second tenant for isolation tests
  l_b := aferp_test.provision('aferp.test.owner.b@example.com', 'Test Beta Services', 'Teal-Harbor-Quartz-43', 'DE');
  aferp_test.ok('PRV-10 second tenant provisioned', l_b is not null and l_b <> l_a);
  select count(*) into l_cnt from saas_companies where tenant_id = l_b and base_currency = 'EUR';
  aferp_test.ok('PRV-11 company currency derived from country (DE -> EUR)', l_cnt = 1);
  select count(*) into l_cnt from saas_tenants where tenant_id = l_b and time_zone = 'Europe/Berlin';
  aferp_test.ok('PRV-12 time zone derived from country (DE -> Europe/Berlin)', l_cnt = 1);
exception when others then
  aferp_test.fail_unexpected('PRV provisioning', sqlerrm || ' ' || dbms_utility.format_error_backtrace);
end;
/

prompt == 7. Authentication ========================================================
declare
  l_u number;
begin
  aferp_test.ok('AUT-01 correct credentials authenticate', saas_auth.authenticate('aferp.test.owner.a@example.com', 'Teal-Harbor-Quartz-42'));
  aferp_test.ok('AUT-02 email is case-insensitive', saas_auth.authenticate('AFERP.Test.Owner.A@Example.com', 'Teal-Harbor-Quartz-42'));
  aferp_test.ok('AUT-03 wrong password rejected', not saas_auth.authenticate('aferp.test.owner.a@example.com', 'wrong-password'));
  aferp_test.ok('AUT-04 unknown account rejected', not saas_auth.authenticate('aferp.test.nobody@example.com', 'Teal-Harbor-Quartz-42'));
  for i in 1 .. 5 loop
    if saas_auth.authenticate('aferp.test.owner.b@example.com', 'bad-' || i) then null; end if;
  end loop;
  aferp_test.ok('AUT-05 account locked after 5 failures (correct password refused)',
                not saas_auth.authenticate('aferp.test.owner.b@example.com', 'Teal-Harbor-Quartz-43'));
  select count(*) into l_u from saas_users where email = 'aferp.test.owner.b@example.com' and locked_until > saas_util.utc_now;
  aferp_test.ok('AUT-06 lock recorded with expiry', l_u = 1);
  select count(*) into l_u from saas_login_history h join saas_users u on u.user_id = h.user_id
   where u.email = 'aferp.test.owner.b@example.com' and h.event_type = 'LOCKED';
  aferp_test.ok('AUT-07 lock written to login history', l_u >= 1);
  saas_ctx.begin_system;
  update saas_users set locked_until = null, failed_login_count = 0 where email = 'aferp.test.owner.b@example.com';
  saas_ctx.end_system;
  commit;
  saas_ratelimit.reset('LOGIN_EMAIL', 'aferp.test.owner.b@example.com');
  aferp_test.ok('AUT-08 unlocked account can sign in again', saas_auth.authenticate('aferp.test.owner.b@example.com', 'Teal-Harbor-Quartz-43'));
end;
/

prompt == 8. Tenant isolation ======================================================
declare
  l_a number; l_b number; l_ua number; l_ca number; l_cb number; l_bb number; l_cnt number; l_x number;
begin
  select tenant_id, owner_user_id into l_a, l_ua from saas_tenants where contact_email = 'aferp.test.owner.a@example.com';
  select tenant_id into l_b from saas_tenants where contact_email = 'aferp.test.owner.b@example.com';
  select company_id into l_ca from saas_companies where tenant_id = l_a;
  select company_id into l_cb from saas_companies where tenant_id = l_b;
  select branch_id into l_bb from saas_branches where tenant_id = l_b and rownum = 1;
  saas_ctx.set_test_context(l_ua, l_a, l_ca);
  select count(*) into l_cnt from saas_companies_v;
  aferp_test.ok('ISO-01 secure view shows only own tenant companies', l_cnt = 1);
  select count(*) into l_cnt from saas_branches_v where tenant_id = l_b;
  aferp_test.ok('ISO-02 other tenant branches invisible through views', l_cnt = 0);
  begin
    insert into saas_departments (tenant_id, company_id, department_code, department_name) values (l_b, l_cb, 'X1', 'Intruder');
    aferp_test.no_error('ISO-03 insert into another tenant refused');
  exception when others then aferp_test.expect_code('ISO-03 insert into another tenant refused', sqlerrm, 'SEC-002');
  end;
  begin
    update saas_branches set branch_name = 'Hijacked' where branch_id = l_bb;
    aferp_test.no_error('ISO-04 update of another tenant row refused');
  exception when others then aferp_test.expect_code('ISO-04 update of another tenant row refused', sqlerrm, 'SEC-002');
  end;
  begin
    delete from saas_branches where branch_id = l_bb;
    aferp_test.no_error('ISO-05 delete of another tenant row refused');
  exception when others then aferp_test.expect_code('ISO-05 delete of another tenant row refused', sqlerrm, 'SEC-002');
  end;
  begin
    saas_ctx.set_workspace(l_b, l_cb);
    aferp_test.no_error('ISO-06 workspace switch to non-member tenant refused');
  exception when others then aferp_test.expect_code('ISO-06 workspace switch to non-member tenant refused', sqlerrm, 'SEC-002');
  end;
  begin
    insert into cfg_countries (country_code, iso3_code, country_name, requires_subdivision) values ('QZ', 'QZZ', 'Test Land', 'N');
    aferp_test.no_error('ISO-07 tenant cannot write global reference data');
  exception when others then aferp_test.expect_code('ISO-07 tenant cannot write global reference data', sqlerrm, 'SEC-005');
  end;
  begin
    insert into cfg_cities (country_code, city_name) values ('AE', 'Test Extension City') returning city_id into l_x;
    select count(*) into l_cnt from cfg_cities where city_id = l_x and tenant_id = l_a;
    aferp_test.ok('ISO-08 tenant extension row stamped with own tenant', l_cnt = 1);
  exception when others then aferp_test.fail_unexpected('ISO-08 tenant extension row', sqlerrm);
  end;
  saas_ctx.set_test_context(null, null, null);
  begin
    insert into saas_departments (company_id, department_code, department_name) values (l_ca, 'X2', 'No context');
    aferp_test.no_error('ISO-09 write without workspace context refused');
  exception when others then aferp_test.expect_code('ISO-09 write without workspace context refused', sqlerrm, 'SEC-001');
  end;
  aferp_test.ok('ISO-10 unregistered page denied', not saas_authz.can_access_page(987654));
  saas_ctx.clear_test_context;
  rollback;
end;
/

prompt == 9. Authorization and privilege escalation ================================
declare
  l_a number; l_ua number; l_ca number; l_u2 number; l_u3 number; l_role_std number; l_role_adm number; l_role_own number;
  l_custom number; l_cnt number;
begin
  select tenant_id, owner_user_id into l_a, l_ua from saas_tenants where contact_email = 'aferp.test.owner.a@example.com';
  select company_id into l_ca from saas_companies where tenant_id = l_a;
  select role_id into l_role_std from saas_roles where tenant_id = l_a and role_code = 'STANDARD_USER';
  select role_id into l_role_adm from saas_roles where tenant_id = l_a and role_code = 'TENANT_ADMIN';
  select role_id into l_role_own from saas_roles where tenant_id = l_a and role_code = 'TENANT_OWNER';
  l_u2 := aferp_test.new_user('aferp.test.user2@example.com', 'Test User Two', 'Teal-Harbor-Quartz-44');
  l_u3 := aferp_test.new_user('aferp.test.user3@example.com', 'Test User Three', 'Teal-Harbor-Quartz-45');
  saas_ctx.set_test_context(l_ua, l_a, l_ca);
  insert into saas_tenant_users (user_id, is_owner, joined_at, status) values (l_u2, 'N', saas_util.utc_now, 'ACTIVE');
  insert into saas_tenant_users (user_id, is_owner, joined_at, status) values (l_u3, 'N', saas_util.utc_now, 'ACTIVE');
  insert into saas_user_companies (user_id, company_id, is_default, status) values (l_u2, l_ca, 'Y', 'ACTIVE');
  insert into saas_user_companies (user_id, company_id, is_default, status) values (l_u3, l_ca, 'Y', 'ACTIVE');
  insert into saas_user_roles (user_id, role_id, company_id, valid_from, status) values (l_u2, l_role_std, l_ca, trunc(sysdate), 'ACTIVE');
  aferp_test.ok('AZ-01 owner can add members and assign roles', true);
  commit;
  saas_authz.reset_cache;
  saas_ctx.set_test_context(l_u2, l_a, l_ca);
  aferp_test.ok('AZ-02 standard user can view companies', saas_authz.can('ORG.COMPANY', 'VIEW'));
  aferp_test.ok('AZ-03 standard user cannot create departments', not saas_authz.can('ORG.DEPARTMENT', 'CREATE'));
  begin
    insert into saas_departments (department_code, department_name) values ('D1', 'Not allowed');
    aferp_test.no_error('AZ-04 database refuses unauthorized insert');
  exception when others then aferp_test.expect_code('AZ-04 database refuses unauthorized insert', sqlerrm, 'SEC-003');
  end;
  begin
    insert into saas_user_roles (user_id, role_id, valid_from, status) values (l_u2, l_role_adm, trunc(sysdate), 'ACTIVE');
    aferp_test.no_error('AZ-05 user cannot grant a role to themselves');
  exception when others then aferp_test.ok('AZ-05 user cannot grant a role to themselves', aferp_test.code_of(sqlerrm) in ('SEC-014', 'SEC-003', 'SEC-009'), sqlerrm);
  end;
  -- promote user2 to TENANT_ADMIN (as owner) and test escalation boundaries
  saas_ctx.set_test_context(l_ua, l_a, l_ca);
  insert into saas_user_roles (user_id, role_id, valid_from, status) values (l_u2, l_role_adm, trunc(sysdate), 'ACTIVE');
  commit;
  saas_authz.reset_cache;
  saas_ctx.set_test_context(l_u2, l_a, l_ca);
  begin
    insert into saas_user_roles (user_id, role_id, valid_from, status) values (l_u3, l_role_own, trunc(sysdate), 'ACTIVE');
    aferp_test.no_error('AZ-06 administrator cannot assign the owner role');
  exception when others then aferp_test.expect_code('AZ-06 administrator cannot assign the owner role', sqlerrm, 'SEC-015');
  end;
  begin
    insert into saas_role_permissions (role_id, permission_code) values (l_role_std, 'ORG.COMPANY:MANAGE');
    aferp_test.no_error('AZ-07 system role permissions are immutable');
  exception when others then aferp_test.expect_code('AZ-07 system role permissions are immutable', sqlerrm, 'SEC-008');
  end;
  insert into saas_roles (role_code, role_name, scope_level, is_system, is_owner_role, status)
  values ('TEST_CUSTOM', 'Test Custom Role', 'COMPANY', 'N', 'N', 'ACTIVE') returning role_id into l_custom;
  begin
    insert into saas_role_permissions (role_id, permission_code) values (l_custom, 'PLT.TENANTS:VIEW');
    aferp_test.no_error('AZ-08 platform permissions cannot be granted by tenants');
  exception when others then aferp_test.expect_code('AZ-08 platform permissions cannot be granted by tenants', sqlerrm, 'SEC-009');
  end;
  begin
    insert into saas_role_permissions (role_id, permission_code) values (l_custom, 'SUB.SUBSCRIPTION:MANAGE');
    aferp_test.no_error('AZ-09 cannot grant a permission the administrator does not hold');
  exception when others then aferp_test.expect_code('AZ-09 cannot grant a permission the administrator does not hold', sqlerrm, 'SEC-009');
  end;
  insert into saas_role_permissions (role_id, permission_code) values (l_custom, 'ORG.DEPARTMENT:MANAGE');
  aferp_test.ok('AZ-10 administrator can grant a permission they hold', true);
  begin
    update saas_tenant_users set is_owner = 'Y' where user_id = l_u2 and tenant_id = l_a;
    select count(*) into l_cnt from saas_tenant_users where user_id = l_u2 and tenant_id = l_a and is_owner = 'Y';
    aferp_test.ok('AZ-11 administrator cannot make themselves owner', l_cnt = 0, 'is_owner changed');
  exception when others then aferp_test.expect_code('AZ-11 administrator cannot make themselves owner', sqlerrm, 'SEC-015');
  end;
  saas_ctx.clear_test_context;
  commit;
exception when others then
  saas_ctx.clear_test_context;
  aferp_test.fail_unexpected('AZ authorization block', sqlerrm || ' ' || dbms_utility.format_error_backtrace);
  rollback;
end;
/

prompt == 10. Subscription limits and read-only ====================================
declare
  l_a number; l_ua number; l_ca number; l_f number; l_uf number; l_cf number; l_cnt number;
begin
  select tenant_id, owner_user_id into l_a, l_ua from saas_tenants where contact_email = 'aferp.test.owner.a@example.com';
  select company_id into l_ca from saas_companies where tenant_id = l_a;
  saas_ctx.set_test_context(l_ua, l_a, l_ca);
  insert into saas_branches (branch_code, branch_name, branch_type, is_head_office, status) values ('B2', 'Second', 'OFFICE', 'N', 'ACTIVE');
  insert into saas_branches (branch_code, branch_name, branch_type, is_head_office, status) values ('B3', 'Third', 'OFFICE', 'N', 'ACTIVE');
  aferp_test.ok('SUB-01 trial allows 3 branches', true);
  begin
    insert into saas_branches (branch_code, branch_name, branch_type, is_head_office, status) values ('B4', 'Fourth', 'OFFICE', 'N', 'ACTIVE');
    aferp_test.no_error('SUB-02 4th branch refused on trial');
  exception when others then aferp_test.expect_code('SUB-02 4th branch refused on trial', sqlerrm, 'SUB-001');
  end;
  begin
    insert into saas_companies (company_code, legal_name, country_code, base_currency, fy_start_month, status) values ('C2', 'Second Co', 'AE', 'AED', 1, 'ACTIVE');
    aferp_test.no_error('SUB-03 2nd company refused on trial');
  exception when others then aferp_test.expect_code('SUB-03 2nd company refused on trial', sqlerrm, 'SUB-001');
  end;
  commit;
  aferp_test.ok('SUB-04 usage counted from live data (3 branches)', saas_subscription.usage_value(l_a, 'BRANCHES') = 3);
  aferp_test.ok('SUB-05 trial days remaining = 90', saas_subscription.days_remaining(l_a) between 89 and 90);
  -- read-only enforcement
  saas_ctx.begin_system;
  update saas_subscriptions set status = 'READ_ONLY' where tenant_id = l_a and is_current = 'Y';
  saas_ctx.end_system;
  saas_ctx.set_test_context(l_ua, l_a, l_ca);
  begin
    insert into saas_departments (department_code, department_name) values ('RO', 'Read only test');
    aferp_test.no_error('SUB-06 read-only workspace blocks changes');
  exception when others then aferp_test.expect_code('SUB-06 read-only workspace blocks changes', sqlerrm, 'SUB-002');
  end;
  saas_ctx.begin_system;
  update saas_subscriptions set status = 'TRIAL' where tenant_id = l_a and is_current = 'Y';
  saas_ctx.end_system;
  commit;
  -- free plan for a returning trial user
  saas_ctx.clear_test_context;
  saas_ctx.begin_system;
  insert into saas_trial_history (email_key, activated_at, expires_at, status)
  values (saas_trial.email_key('aferp.test.owner.f@example.com'), saas_util.utc_now - 200, saas_util.utc_now - 110, 'DATA_DELETED');
  saas_ctx.end_system;
  commit;
  l_f := aferp_test.provision('aferp.test.owner.f@example.com', 'Test Free Workshop', 'Teal-Harbor-Quartz-46', 'GB');
  aferp_test.ok('SUB-07 returning trial user receives Free Forever (no second trial)', saas_subscription.current_plan_code(l_f) = 'FREE');
  select owner_user_id into l_uf from saas_tenants where tenant_id = l_f;
  select company_id into l_cf from saas_companies where tenant_id = l_f;
  saas_ctx.set_test_context(l_uf, l_f, l_cf);
  begin
    insert into saas_branches (branch_code, branch_name, branch_type, is_head_office, status) values ('B2', 'Second', 'OFFICE', 'N', 'ACTIVE');
    aferp_test.no_error('SUB-08 Free plan allows a single branch');
  exception when others then aferp_test.expect_code('SUB-08 Free plan allows a single branch', sqlerrm, 'SUB-001');
  end;
  aferp_test.ok('SUB-09 Free plan limit values from catalogue', saas_subscription.limit_value(l_f, 'MONTHLY_TXN') = 50
                and saas_subscription.limit_value(l_f, 'LIFETIME_TXN') = 1000 and saas_subscription.limit_value(l_f, 'STORAGE_MB') = 100);
  aferp_test.ok('SUB-10 unreleased module cannot be enabled', true);
  begin
    insert into cfg_module_settings (module_code, is_enabled) values ('INVENTORY', 'Y');
    aferp_test.no_error('SUB-10 unreleased module cannot be enabled');
  exception when others then aferp_test.expect_code('SUB-10 unreleased module cannot be enabled', sqlerrm, 'VAL-007');
  end;
  saas_ctx.clear_test_context;
  rollback;
end;
/

prompt == 11. Finance, numbering and approvals =====================================
declare
  l_a number; l_ua number; l_ca number; l_u2 number; l_fy number; l_n number; l_doc varchar2(50); l_doc2 varchar2(50);
  l_wf number; l_lv number; l_req number; l_cnt number; l_period number;
begin
  select tenant_id, owner_user_id into l_a, l_ua from saas_tenants where contact_email = 'aferp.test.owner.a@example.com';
  select company_id into l_ca from saas_companies where tenant_id = l_a;
  select user_id into l_u2 from saas_users where email = 'aferp.test.user2@example.com';
  saas_ctx.set_test_context(l_ua, l_a, l_ca);
  insert into cfg_financial_years (fy_code, fy_name, start_date, end_date, status)
  values ('FY2026', 'Financial Year 2026', date '2026-01-01', date '2026-12-31', 'OPEN') returning fy_id into l_fy;
  l_n := saas_finance.generate_periods(l_fy);
  aferp_test.ok('FIN-01 twelve monthly periods generated', l_n = 12);
  begin
    insert into cfg_financial_years (fy_code, fy_name, start_date, end_date, status)
    values ('FY2026B', 'Overlap', date '2026-07-01', date '2027-06-30', 'DRAFT');
    aferp_test.no_error('FIN-02 overlapping financial year refused');
  exception when others then aferp_test.expect_code('FIN-02 overlapping financial year refused', sqlerrm, 'FIN-003');
  end;
  select period_id into l_period from cfg_accounting_periods where fy_id = l_fy and period_no = 1;
  update cfg_accounting_periods set status = 'CLOSED' where period_id = l_period;
  select count(*) into l_cnt from cfg_period_close_history where period_id = l_period and to_status = 'CLOSED';
  aferp_test.ok('FIN-03 period closing recorded in history', l_cnt = 1);
  insert into cfg_document_sequences (document_type, prefix, format_mask, padding, reset_rule, current_value, status)
  values ('SALES_INVOICE', 'INV-', '{PREFIX}{YYYY}-{NUM}', 5, 'CALENDAR_YEAR', 0, 'ACTIVE');
  l_doc := saas_docnum.next_number('SALES_INVOICE', null, date '2026-06-15');
  l_doc2 := saas_docnum.next_number('SALES_INVOICE', null, date '2026-06-16');
  aferp_test.ok('DOC-01 formatted sequential numbers', l_doc = 'INV-2026-00001' and l_doc2 = 'INV-2026-00002', l_doc || ' / ' || l_doc2);
  aferp_test.ok('DOC-02 calendar-year reset', saas_docnum.next_number('SALES_INVOICE', null, date '2027-01-02') = 'INV-2027-00001');
  -- approvals
  insert into cfg_approval_workflows (workflow_code, workflow_name, document_type, routing_mode, allow_self_approval, effective_from, status)
  values ('PO_STD', 'Purchase orders', 'PURCHASE_ORDER', 'SEQUENTIAL', 'N', date '2026-01-01', 'ACTIVE') returning workflow_id into l_wf;
  insert into cfg_approval_levels (workflow_id, level_no, level_name, approval_type, required_approvers, status)
  values (l_wf, 1, 'Manager', 'ANY_ONE', 1, 'ACTIVE') returning level_id into l_lv;
  insert into cfg_approver_assignments (workflow_id, level_id, approver_type, user_id, valid_from, status)
  values (l_wf, l_lv, 'USER', l_u2, date '2026-01-01', 'ACTIVE');
  l_req := saas_approval.submit('PURCHASE_ORDER', 'TEST-PO-1', 1500, 'AED');
  aferp_test.ok('APR-01 requester cannot approve own request', saas_approval.can_approve(l_req) = 'N');
  saas_ctx.set_test_context(l_u2, l_a, l_ca);
  aferp_test.ok('APR-02 assigned approver can approve', saas_approval.can_approve(l_req) = 'Y');
  saas_approval.act(l_req, 'APPROVE', 'Looks good');
  select count(*) into l_cnt from saas_approval_requests where request_id = l_req and status = 'APPROVED';
  aferp_test.ok('APR-03 single-level request approved', l_cnt = 1);
  begin
    saas_approval.act(l_req, 'APPROVE');
    aferp_test.no_error('APR-04 completed request cannot be approved again');
  exception when others then aferp_test.expect_code('APR-04 completed request cannot be approved again', sqlerrm, 'SEC-003');
  end;
  saas_ctx.clear_test_context;
  commit;
exception when others then
  saas_ctx.clear_test_context;
  aferp_test.fail_unexpected('FIN/DOC/APR block', sqlerrm || ' ' || dbms_utility.format_error_backtrace);
  rollback;
end;
/

prompt == 12. Audit trail and data protection ======================================
declare
  l_a number; l_ua number; l_ca number; l_cnt number; l_chg clob;
begin
  select tenant_id, owner_user_id into l_a, l_ua from saas_tenants where contact_email = 'aferp.test.owner.a@example.com';
  select company_id into l_ca from saas_companies where tenant_id = l_a;
  saas_ctx.set_test_context(l_ua, l_a, l_ca);
  update saas_companies set legal_name = 'Test Alpha Trading FZ-LLC', registration_no = 'REG-123' where company_id = l_ca;
  select changed_fields into l_chg from (select changed_fields from saas_audit_log
                                          where entity_name = 'SAAS_COMPANIES' and entity_id = to_char(l_ca) and operation = 'U'
                                          order by audit_id desc) where rownum = 1;
  aferp_test.ok('AUD-01 field-level change captured', dbms_lob.instr(l_chg, 'LEGAL_NAME') > 0 and dbms_lob.instr(l_chg, 'REG-123') > 0);
  select count(*) into l_cnt from saas_audit_log where dbms_lob.instr(changed_fields, 'PASSWORD_HASH') > 0 or dbms_lob.instr(changed_fields, '$pbkdf2') > 0;
  aferp_test.ok('AUD-02 password hashes never written to the audit trail', l_cnt = 0);
  select count(*) into l_cnt from saas_companies where company_id = l_ca and row_version = 2 and updated_by is not null;
  aferp_test.ok('AUD-03 row version and updated_by stamped', l_cnt = 1);
  select count(*) into l_cnt from user_tab_columns where table_name = 'SAAS_TENANT_USER_DIRECTORY_V' and column_name like '%PASSWORD%';
  aferp_test.ok('AUD-04 user directory view exposes no password columns', l_cnt = 0);
  saas_ctx.clear_test_context;
  commit;
end;
/

prompt == 13. Email queue ==========================================================
declare
  l_id1 number; l_id2 number; l_row saas_email_queue%rowtype; l_p json_object_t := json_object_t();
begin
  l_p.put('USER_NAME', '<script>alert(1)</script>Sam');
  l_id1 := saas_email.enqueue('WELCOME', 'aferp.test.mail@example.com', l_p, 'en', p_idempotency_key => 'TEST-IDEMP-1');
  l_id2 := saas_email.enqueue('WELCOME', 'aferp.test.mail@example.com', l_p, 'en', p_idempotency_key => 'TEST-IDEMP-1');
  aferp_test.ok('EML-01 idempotency key returns the same message', l_id1 = l_id2);
  select * into l_row from saas_email_queue where email_id = l_id1;
  aferp_test.ok('EML-02 bodies encrypted at rest', dbms_lob.instr(l_row.body_html_enc, utl_raw.cast_to_raw('Sam')) = 0);
  aferp_test.ok('EML-03 placeholder values HTML-escaped', dbms_lob.instr(saas_crypto.decrypt_clob(l_row.body_html_enc), '<script>') = 0
                and dbms_lob.instr(saas_crypto.decrypt_clob(l_row.body_html_enc), '&lt;script&gt;') > 0);
  aferp_test.ok('EML-04 plain-text alternative present', dbms_lob.getlength(saas_crypto.decrypt_clob(l_row.body_text_enc)) > 20);
  commit;
  if saas_email.provider = 'LOG_ONLY' then
    update saas_email_queue set priority = 0 where email_id = l_id1;
    update saas_email_queue set next_attempt_at = saas_util.utc_now + interval '1' day
     where status = 'QUEUED' and email_id <> l_id1 and to_address like 'aferp.test.%';
    commit;
    saas_email.process_queue(1);
    select * into l_row from saas_email_queue where email_id = l_id1;
    aferp_test.ok('EML-05 LOG_ONLY provider marks SIMULATED (never "delivered")', l_row.status = 'SIMULATED');
  else
    aferp_test.skip('EML-05 LOG_ONLY processing', 'EMAIL_PROVIDER is ' || saas_email.provider || '; not sending test mail');
  end if;
end;
/

prompt == 14. Lifecycle policies and guarded deletion ==============================
declare
  l_a number; l_n number; l_n2 number; l_status varchar2(30); l_q number; l_rep clob; l_cnt number; l_owner number; l_company number; l_draft number;
begin
  select tenant_id,owner_user_id into l_a,l_owner from saas_tenants where contact_email = 'aferp.test.owner.a@example.com';
  select company_id into l_company from saas_companies where tenant_id=l_a;
  saas_ctx.set_test_context(l_owner,l_a,l_company);
  begin
    l_n:=saas_lifecycle.run_policies(p_dry_run=>true);
    aferp_test.no_error('LC-10 authenticated tenant cannot run global lifecycle');
  exception when others then
    aferp_test.ok('LC-10 authenticated tenant cannot run global lifecycle',sqlcode=-20001);
  end;
  saas_ctx.clear_test_context;
  saas_ctx.begin_system;
  insert into saas_email_templates(template_code,language_code,version_no,template_name,category,subject,
    heading,body_html,body_text,cta_label,is_sensitive,status)
  select template_code,language_code,version_no+1,template_name,category,'QA UNPUBLISHED DRAFT',
    heading,body_html,body_text,cta_label,is_sensitive,'DRAFT'
    from saas_email_templates where template_code='TRIAL_REMINDER' and language_code='en' and status='ACTIVE'
    order by version_no desc fetch first 1 row only;
  select template_id into l_draft from saas_email_templates where subject='QA UNPUBLISHED DRAFT' and status='DRAFT';

  update saas_subscriptions set start_date = trunc(sysdate) - 91, end_date = trunc(sysdate) - 1
   where tenant_id = l_a and is_current = 'Y';
  saas_ctx.end_system;
  commit;
  l_n := saas_lifecycle.run_policies(p_dry_run => true);
  select status into l_status from saas_tenants where tenant_id = l_a;
  aferp_test.ok('LC-01 dry run changes nothing', l_n >= 5 and l_status = 'ACTIVE', 'steps ' || l_n || ', status ' || l_status);
  l_n := saas_lifecycle.run_policies;
  select status into l_status from saas_tenants where tenant_id = l_a;
  aferp_test.ok('LC-02 day-90 expiry makes the workspace read-only', l_status = 'READ_ONLY');
  select count(*) into l_cnt from saas_email_queue where tenant_id = l_a and template_code in ('TRIAL_REMINDER', 'SUBSCRIPTION_EXPIRED');
  aferp_test.ok('LC-03 reminder and expiry emails queued once per step', l_cnt = 5, l_cnt || ' messages');
  select count(*) into l_cnt from saas_notifications where tenant_id=l_a and title='QA UNPUBLISHED DRAFT';
  aferp_test.ok('LC-11 unpublished draft cannot become a customer notification',l_cnt=0);
  saas_ctx.begin_system;
  delete from saas_email_templates where template_id=l_draft and status='DRAFT';
  saas_ctx.end_system;
  l_n2 := saas_lifecycle.run_policies;
  select count(*) into l_cnt from saas_policy_executions where tenant_id = l_a;
  aferp_test.ok('LC-04 policies are idempotent per cycle', l_cnt = 5, l_cnt || ' executions');
  saas_ctx.begin_system;
  update saas_subscriptions set start_date = trunc(sysdate) - 106, end_date = trunc(sysdate) - 16
   where tenant_id = l_a and is_current = 'Y';
  saas_ctx.end_system;
  commit;
  l_n := saas_lifecycle.run_policies;
  select max(deletion_id), count(*) into l_q, l_cnt from saas_deletion_queue where tenant_id = l_a and status = 'PENDING_REVIEW';
  aferp_test.ok('LC-05 day-105 queues deletion for review (no automatic deletion)', l_cnt = 1);
  saas_ctx.begin_system;
  l_rep := saas_lifecycle.dry_run(l_q);
  saas_ctx.end_system;
  aferp_test.ok('LC-06 dry-run report lists tenant tables', dbms_lob.instr(l_rep, 'saas_companies') > 0);
  saas_ctx.begin_system;
  saas_lifecycle.approve_deletion(l_q);
  saas_ctx.end_system;
  begin
    saas_ctx.begin_system;
    saas_lifecycle.execute_deletion(l_q);
    saas_ctx.end_system;
    aferp_test.no_error('LC-07 execution refused while destructive jobs are disabled');
  exception when others then
    saas_ctx.end_system;
    aferp_test.expect_code('LC-07 execution refused while destructive jobs are disabled', sqlerrm, 'DEL-003');
  end;
  select count(*) into l_cnt from saas_companies where tenant_id = l_a;
  aferp_test.ok('LC-08 tenant data still present', l_cnt = 1);
  select count(*) into l_cnt from user_scheduler_jobs where job_name = 'AFERP_DELETION' and enabled = 'TRUE';
  aferp_test.ok('LC-09 destructive scheduler job not enabled', l_cnt = 0);
  commit;
end;
/

prompt == 15. Platform administrator initialization ================================
declare
  l_tok varchar2(100); l_cnt number;
begin
  l_tok := saas_platform.issue_admin_init_token('aferp.test.admin@example.com');
  commit;
  aferp_test.ok('ADM-01 token issued once (database only)', length(l_tok) >= 30 and saas_platform.admin_init_open = 'Y');
  select count(*) into l_cnt from saas_admin_init_tokens where token_hash = utl_raw.cast_to_raw(l_tok);
  aferp_test.ok('ADM-02 token stored only as HMAC', l_cnt = 0);
  begin
    saas_platform.redeem_admin_init_token('aferp.test.admin@example.com', 'wrong-token', 'Test Admin', 'Teal-Harbor-Quartz-47', 'Teal-Harbor-Quartz-47');
    aferp_test.no_error('ADM-03 wrong token refused');
  exception when others then aferp_test.expect_code('ADM-03 wrong token refused', sqlerrm, 'SEC-011');
  end;
  saas_platform.redeem_admin_init_token('aferp.test.admin@example.com', l_tok, 'Test Admin', 'Teal-Harbor-Quartz-47', 'Teal-Harbor-Quartz-47');
  update saas_users set is_test_user = 'Y' where email = 'aferp.test.admin@example.com';
  commit;
  select count(*) into l_cnt from saas_platform_admins pa join saas_users u on u.user_id = pa.user_id
   where u.email = 'aferp.test.admin@example.com' and pa.admin_role = 'SUPER_ADMIN' and pa.status = 'ACTIVE';
  aferp_test.ok('ADM-04 valid token creates a super administrator', l_cnt = 1);
  begin
    saas_platform.redeem_admin_init_token('aferp.test.admin@example.com', l_tok, 'Test Admin', 'Teal-Harbor-Quartz-48', 'Teal-Harbor-Quartz-48');
    aferp_test.no_error('ADM-05 token cannot be reused');
  exception when others then aferp_test.expect_code('ADM-05 token cannot be reused', sqlerrm, 'SEC-011');
  end;
  select count(*) into l_cnt from saas_users where password_hash like '$pbkdf2%' and email = 'aferp.test.admin@example.com';
  aferp_test.ok('ADM-06 no public/default administrator password exists', l_cnt = 1);
  select count(*) into l_cnt from saas_platform_admins pa join saas_users u on u.user_id = pa.user_id where u.is_test_user = 'N';
  dbms_output.put_line('INFO  non-test platform administrators present: ' || l_cnt);
end;
/

prompt == 16. Rate limiting ========================================================
declare
  l_ok boolean := true;
begin
  for i in 1 .. 3 loop
    l_ok := l_ok and saas_ratelimit.hit('TEST_RL', 'subject-1', 3, 60);
  end loop;
  aferp_test.ok('RL-01 requests within the limit allowed', l_ok);
  aferp_test.ok('RL-02 request over the limit refused', not saas_ratelimit.hit('TEST_RL', 'subject-1', 3, 60));
  aferp_test.ok('RL-03 buckets are independent per subject', saas_ratelimit.hit('TEST_RL', 'subject-2', 3, 60));
end;
/

prompt == 17. Installation integrity ===============================================
declare
  l_cnt number;
begin
  select count(*) into l_cnt from user_objects where status <> 'VALID' and object_type in ('PACKAGE', 'PACKAGE BODY', 'TRIGGER', 'VIEW')
     and object_name not in ('AFERP_TEST');
  aferp_test.ok('INS-01 all packages, triggers and views are VALID', l_cnt = 0, l_cnt || ' invalid');
  select count(*) into l_cnt from saas_system_settings where setting_code in ('DESTRUCTIVE_JOBS_ENABLED', 'LIVE_PAYMENTS_ENABLED', 'AI_PAID_USAGE_ENABLED') and setting_value <> 'N';
  aferp_test.ok('INS-02 destructive jobs, live payments and paid AI disabled', l_cnt = 0);
  select count(*) into l_cnt from saas_payment_providers where status = 'LIVE';
  aferp_test.ok('INS-03 no live payment provider', l_cnt = 0);
  select count(*) into l_cnt from saas_secrets where secret_code in ('MASTER_KEY', 'ENCRYPTION_KEY');
  aferp_test.ok('INS-04 installation keys generated in the database', l_cnt = 2);
end;
/

prompt == 18. Platform administration continuation =================================
declare
  l_admin number; l_regular number; l_plan number; l_ver number; l_cnt number;
  l_event number; l_abuse number; l_price_count number; l_name varchar2(100);
begin
  select user_id into l_admin from saas_users where email='aferp.test.admin@example.com' and is_test_user='Y';
  select user_id into l_regular from saas_users where email='aferp.test.user2@example.com';
  select plan_id,row_version,plan_name into l_plan,l_ver,l_name from saas_plans where plan_code='STARTER';
  saas_ctx.set_test_context(l_regular);
  begin
    saas_admin_ops.update_plan_copy(l_plan,l_ver,'Not permitted',null);
    aferp_test.no_error('PA-01 regular user cannot edit platform plan');
  exception when others then
    aferp_test.ok('PA-01 regular user cannot edit platform plan',sqlcode in (-20001,-20202) or instr(sqlerrm,'SEC-004')>0);
  end;
  saas_ctx.set_test_context(l_admin);
  savepoint admin_ops;
  saas_admin_ops.update_plan_copy(l_plan,l_ver,'QA Starter','QA tagline');
  select count(*) into l_cnt from saas_plans where plan_id=l_plan and plan_name='QA Starter' and row_version=l_ver+1;
  aferp_test.ok('PA-02 super administrator updates metadata',l_cnt=1);
  begin
    saas_admin_ops.update_plan_copy(l_plan,l_ver,'Stale version',null);
    aferp_test.no_error('PA-03 stale version rejected');
  exception when others then
    aferp_test.ok('PA-03 stale version rejected',sqlcode=-20001);
  end;
  select count(*) into l_price_count from saas_plan_prices where plan_id=l_plan and status='ACTIVE';
  saas_admin_ops.create_price_draft(l_plan,'MONTHLY','19.95',
    to_char(trunc(cast(saas_util.utc_now as date))+1,'YYYY-MM-DD'));
  select count(*) into l_cnt from saas_plan_prices where plan_id=l_plan and status='DRAFT' and amount=19.95;
  aferp_test.ok('PA-04 price saved as draft only',l_cnt>=1);
  select count(*) into l_cnt from saas_plan_prices where plan_id=l_plan and status='ACTIVE';
  aferp_test.ok('PA-05 active prices unchanged',l_cnt=l_price_count);
  insert into saas_security_events(event_type,severity,status) values('QA_REVIEW','INFO','OPEN') returning event_id into l_event;
  insert into saas_abuse_events(event_type,score,status) values('RATE_LIMIT',1,'NEW') returning abuse_id into l_abuse;
  saas_admin_ops.acknowledge_security(l_event);
  saas_admin_ops.review_abuse(l_abuse);
  select count(*) into l_cnt from saas_security_events where event_id=l_event and status='ACKNOWLEDGED';
  aferp_test.ok('PA-06 security acknowledgment',l_cnt=1);
  select count(*) into l_cnt from saas_abuse_events where abuse_id=l_abuse and status='REVIEWED';
  aferp_test.ok('PA-07 abuse review',l_cnt=1);
  select count(*) into l_cnt from saas_audit_log where operation='U' and
    ((entity_name='SAAS_SECURITY_EVENTS' and entity_id=to_char(l_event)) or
     (entity_name='SAAS_ABUSE_EVENTS' and entity_id=to_char(l_abuse)));
  aferp_test.ok('PA-08 review changes audited',l_cnt=2);
  rollback to admin_ops;
  saas_ctx.clear_test_context;
  select count(*) into l_cnt from saas_plans where plan_id=l_plan and plan_name=l_name and row_version=l_ver;
  aferp_test.ok('PA-09 QA metadata change rolled back',l_cnt=1);
exception when others then
  rollback;
  saas_ctx.clear_test_context;
  aferp_test.fail_unexpected('PA-10 administration continuation',sqlerrm);
end;
/


prompt == 19. Ticket consent isolation ============================================
declare
  l_tenant number; l_owner number; l_company number;
  l_other_tenant number; l_other_owner number; l_other_company number;
  l_admin number; l_ticket number; l_other_ticket number; l_grant number; l_n number;
begin
  select tenant_id,owner_user_id into l_tenant,l_owner from saas_tenants
   where contact_email='aferp.test.owner.a@example.com';
  select company_id into l_company from saas_companies where tenant_id=l_tenant and rownum=1;
  select tenant_id,owner_user_id into l_other_tenant,l_other_owner from saas_tenants
   where contact_email='aferp.test.owner.b@example.com';
  select company_id into l_other_company from saas_companies where tenant_id=l_other_tenant and rownum=1;
  select user_id into l_admin from saas_users where email='aferp.test.admin@example.com' and is_test_user='Y';
  savepoint consent_test;
  saas_ctx.begin_system;
  insert into saas_support_requests (tenant_id,ticket_no,company_id,requester_user_id,category,subject,description,status)
  values(l_tenant,'QA-CONSENT-A',l_company,l_owner,'GENERAL','Synthetic ticket A','Synthetic content','OPEN')
  returning ticket_id into l_ticket;
  insert into saas_support_requests (tenant_id,ticket_no,company_id,requester_user_id,category,subject,description,status)
  values(l_other_tenant,'QA-CONSENT-B',l_other_company,l_other_owner,'GENERAL','Synthetic ticket B','Synthetic content','OPEN')
  returning ticket_id into l_other_ticket;
  insert into saas_support_replies(tenant_id,ticket_id,author_user_id,is_staff,is_internal,body)
  values(l_tenant,l_ticket,l_owner,'N','N','Shared synthetic reply');
  insert into saas_support_replies(tenant_id,ticket_id,author_user_id,is_staff,is_internal,body)
  -- The author FK requires a member of this tenant. Use the synthetic owner for
  -- the internal-note fixture; never add a platform administrator to the workspace.
  values(l_tenant,l_ticket,l_owner,'Y','Y','Internal synthetic note');
  insert into saas_support_replies(tenant_id,ticket_id,author_user_id,is_staff,is_internal,body)
  values(l_other_tenant,l_other_ticket,l_other_owner,'N','N','Unshared synthetic reply');
  saas_ctx.end_system;
  saas_ctx.set_test_context(l_admin);
  select count(*) into l_n from saas_consented_ticket_replies_v where ticket_id in (l_ticket,l_other_ticket);
  aferp_test.ok('CONS-09 conversation hidden before grant',l_n=0);
  aferp_test.ok('CONS-01 admin without grant denied',saas_platform.ticket_access_y(l_ticket)='N');
  saas_ctx.set_test_context(l_owner,l_tenant,l_company);
  l_grant:=saas_platform.grant_ticket_access(l_tenant,l_ticket,l_admin,'Synthetic QA consent',1);
  select count(*) into l_n from saas_support_access
   where grant_id=l_grant and admin_user_id=l_admin and tenant_id=l_tenant and ticket_id=l_ticket
     and access_scope='READ_ONLY' and status='APPROVED';
  aferp_test.ok('CONS-02 named ticket grant stored',l_n=1);
  begin
    l_n:=saas_platform.grant_ticket_access(l_tenant,l_other_ticket,l_admin,'Wrong tenant',1);
    aferp_test.no_error('CONS-03 cross-tenant ticket refused');
  exception when no_data_found then
    aferp_test.ok('CONS-03 cross-tenant ticket refused',true);
  end;
  saas_ctx.set_test_context(l_admin);
  aferp_test.ok('CONS-04 only shared ticket visible',saas_platform.ticket_access_y(l_ticket)='Y'
    and saas_platform.ticket_access_y(l_other_ticket)='N');
  select count(*) into l_n from saas_consented_ticket_replies_v where ticket_id in (l_ticket,l_other_ticket);
  aferp_test.ok('CONS-10 only customer-visible reply from shared ticket exposed',l_n=1);
  select count(*) into l_n from saas_consented_ticket_replies_v where ticket_id=l_ticket and body='Shared synthetic reply';
  aferp_test.ok('CONS-11 shared customer reply visible',l_n=1);
  saas_ctx.set_test_context(l_other_owner,l_other_tenant,l_other_company);
  begin
    saas_platform.revoke_support_access(l_grant);
    aferp_test.no_error('CONS-05 other workspace cannot revoke');
  exception when others then
    aferp_test.ok('CONS-05 other workspace cannot revoke',sqlcode=-20001);
  end;
  saas_ctx.set_test_context(l_owner,l_tenant,l_company);
  saas_platform.revoke_support_access(l_grant);
  saas_ctx.set_test_context(l_admin);
  aferp_test.ok('CONS-06 revoked access denied',saas_platform.ticket_access_y(l_ticket)='N');
  select count(*) into l_n from saas_consented_ticket_replies_v where ticket_id=l_ticket;
  aferp_test.ok('CONS-12 conversation hidden immediately after revocation',l_n=0);
  saas_ctx.set_test_context(l_owner,l_tenant,l_company);
  l_grant:=saas_platform.grant_ticket_access(l_tenant,l_ticket,l_admin,'Synthetic expiry test',1);
  saas_ctx.begin_system;
  update saas_support_access set expires_at=saas_util.utc_now-numtodsinterval(1,'SECOND') where grant_id=l_grant;
  saas_ctx.end_system;
  saas_ctx.set_test_context(l_admin);
  aferp_test.ok('CONS-07 expired access denied',saas_platform.ticket_access_y(l_ticket)='N');
  rollback to consent_test;
  saas_ctx.clear_test_context;
exception when others then
  rollback;
  saas_ctx.clear_test_context;
  aferp_test.fail_unexpected('CONS-08 ticket consent continuation',sqlerrm);
end;
/


prompt == 20. International catalog maintenance and error triage ===================
declare
  l_admin number; l_ver number; l_minor number; l_name varchar2(200);
  l_error number; l_n number;
begin
  select user_id into l_admin from saas_users
    where email='aferp.test.admin@example.com' and is_test_user='Y';
  select currency_name,row_version,minor_units into l_name,l_ver,l_minor
    from cfg_currencies where currency_code='JPY';
  saas_ctx.set_test_context(l_admin);
  savepoint international_admin_test;
  saas_admin_ops.update_reference_label('CURRENCY','JPY',l_ver,'QA Japanese Yen');
  select count(*) into l_n from cfg_currencies where currency_code='JPY'
    and currency_name='QA Japanese Yen' and minor_units=l_minor and row_version=l_ver+1;
  aferp_test.ok('INTADM-01 catalog edit preserves currency precision and code',l_n=1);
  begin
    saas_admin_ops.update_reference_label('CURRENCY','JPY',l_ver,'Stale label');
    aferp_test.no_error('INTADM-02 stale catalog version rejected');
  exception when others then
    aferp_test.ok('INTADM-02 stale catalog version rejected',sqlcode=-20001);
  end;
  insert into saas_error_log(reference_code,severity,status)
    values('QA-TRIAGE-01','ERROR','OPEN') returning error_id into l_error;
  saas_admin_ops.investigate_error(l_error);
  select count(*) into l_n from saas_error_log where error_id=l_error and status='INVESTIGATING';
  aferp_test.ok('INTADM-03 error investigation recorded',l_n=1);
  select count(*) into l_n from saas_audit_log where entity_name='SAAS_ERROR_LOG'
    and entity_id=to_char(l_error) and operation='U';
  aferp_test.ok('INTADM-04 error status change audited',l_n=1);
  rollback to international_admin_test;
  saas_ctx.clear_test_context;
  select count(*) into l_n from cfg_currencies where currency_code='JPY'
    and currency_name=l_name and row_version=l_ver;
  aferp_test.ok('INTADM-05 synthetic catalog edits rolled back',l_n=1);
exception when others then
  rollback;
  saas_ctx.clear_test_context;
  aferp_test.fail_unexpected('INTADM-06 catalog continuation',sqlerrm);
end;
/


prompt == 21. Preservation and customer session controls ==========================
declare
  l_admin number; l_customer number; l_tenant number; l_n number; l_hold varchar2(1);
begin
  select user_id into l_admin from saas_users where email='aferp.test.admin@example.com';
  select user_id into l_customer from saas_users where email='aferp.test.user2@example.com';
  select tenant_id,legal_hold into l_tenant,l_hold from saas_tenants
    where contact_email='aferp.test.owner.a@example.com';
  saas_ctx.set_test_context(l_admin);
  savepoint protection_test;
  saas_ctx.begin_system;
  update saas_tenants set legal_hold='N',legal_hold_reason=null where tenant_id=l_tenant;
  insert into saas_user_sessions(apex_session_id,user_id,status) values(987654321011,l_customer,'ACTIVE');
  saas_ctx.end_system;
  saas_admin_ops.place_legal_hold(l_tenant,'Synthetic preservation check');
  select count(*) into l_n from saas_tenants where tenant_id=l_tenant and legal_hold='Y';
  aferp_test.ok('PROT-01 tenant preservation flag applied',l_n=1);
  begin
    saas_admin_ops.place_legal_hold(l_tenant,'Duplicate');
    aferp_test.no_error('PROT-02 existing hold protected from overwrite');
  exception when others then
    aferp_test.ok('PROT-02 existing hold protected from overwrite',sqlcode=-20001);
  end;
  saas_admin_ops.revoke_customer_sessions(l_customer,'Synthetic session security check');
  select count(*) into l_n from saas_user_sessions where apex_session_id=987654321011 and status='REVOKED';
  aferp_test.ok('PROT-03 customer session revoked',l_n=1);
  select count(*) into l_n from saas_users where user_id=l_customer and status='ACTIVE';
  aferp_test.ok('PROT-04 account remains active',l_n=1);
  begin
    saas_admin_ops.revoke_customer_sessions(l_admin,'Self revocation');
    aferp_test.no_error('PROT-05 own admin session protected');
  exception when others then
    aferp_test.ok('PROT-05 own admin session protected',sqlcode=-20001);
  end;
  rollback to protection_test;
  saas_ctx.clear_test_context;
  select count(*) into l_n from saas_tenants where tenant_id=l_tenant and legal_hold=l_hold;
  aferp_test.ok('PROT-06 QA preservation changes rolled back',l_n=1);
exception when others then
  rollback;
  saas_ctx.clear_test_context;
  aferp_test.fail_unexpected('PROT-07 protective admin continuation',sqlerrm);
end;
/


prompt == 22. Non-activating template and catalogue maintenance ===================
declare
  l_admin number; l_source number; l_before number; l_after number; l_n number;
  l_feature number; l_fversion number; l_included varchar2(1);
  l_step number; l_pversion number; l_offset number; l_action varchar2(30);
begin
  select user_id into l_admin from saas_users where email='aferp.test.admin@example.com';
  saas_ctx.set_test_context(l_admin);
  savepoint catalogue_maintenance;
  select template_id into l_source from saas_email_templates
   where template_code='WELCOME' and language_code='en' and status='ACTIVE'
   order by version_no desc fetch first 1 row only;
  select count(*) into l_before from saas_email_queue;
  saas_admin_ops.create_email_template_draft(l_source,'QA draft subject','QA draft heading');
  select count(*) into l_n from saas_email_templates d join saas_email_templates a
    on a.template_id=l_source and d.template_code=a.template_code and d.language_code=a.language_code
   where d.status='DRAFT' and a.status='ACTIVE' and d.subject='QA draft subject'
     and d.version_no>a.version_no and d.is_sensitive=a.is_sensitive
     and dbms_lob.compare(d.body_html,a.body_html)=0 and dbms_lob.compare(d.body_text,a.body_text)=0;
  aferp_test.ok('CAT-01 draft preserves active body and security classification',l_n=1);
  select count(*) into l_after from saas_email_queue;
  aferp_test.ok('CAT-02 draft does not enqueue email',l_before=l_after);
  begin
    saas_admin_ops.create_email_template_draft(l_source,'Bad'||chr(10)||'header','Heading');
    aferp_test.no_error('CAT-03 multiline email subject rejected');
  exception when others then
    aferp_test.ok('CAT-03 multiline email subject rejected',sqlcode=-20001);
  end;
  select plan_feature_id,row_version,included into l_feature,l_fversion,l_included
   from saas_plan_features order by plan_feature_id fetch first 1 row only;
  saas_admin_ops.update_feature_note(l_feature,l_fversion,'QA feature note');
  select count(*) into l_n from saas_plan_features where plan_feature_id=l_feature
   and included=l_included and row_version=l_fversion+1 and note='QA feature note';
  aferp_test.ok('CAT-04 documentation leaves feature entitlement unchanged',l_n=1);
  select policy_step_id,row_version,day_offset,action_code into l_step,l_pversion,l_offset,l_action
   from saas_retention_policy order by policy_step_id fetch first 1 row only;
  saas_admin_ops.update_policy_description(l_step,l_pversion,'QA explanation');
  select count(*) into l_n from saas_retention_policy where policy_step_id=l_step
   and day_offset=l_offset and action_code=l_action and row_version=l_pversion+1 and description='QA explanation';
  aferp_test.ok('CAT-05 description leaves retention schedule unchanged',l_n=1);
  begin
    saas_admin_ops.update_policy_description(l_step,l_pversion,'Stale version');
    aferp_test.no_error('CAT-06 stale policy version refused');
  exception when others then
    aferp_test.ok('CAT-06 stale policy version refused',sqlcode=-20001);
  end;
  rollback to catalogue_maintenance;
  saas_ctx.clear_test_context;
exception when others then
  rollback;
  saas_ctx.clear_test_context;
  aferp_test.fail_unexpected('CAT-07 catalogue maintenance continuation',sqlerrm);
end;
/


prompt == 23. International reference integrity ==================================
declare
  l_n number;
begin
  select count(*) into l_n from cfg_countries where status='ACTIVE';
  aferp_test.ok('INTREF-01 country reference coverage',l_n>=249);
  select count(*) into l_n from cfg_currencies
    where (currency_code='JPY' and minor_units=0) or (currency_code='KWD' and minor_units=3)
       or (currency_code in ('INR','USD','EUR','AED') and minor_units=2);
  aferp_test.ok('INTREF-02 zero two and three decimal currency precision',l_n=6);
  select count(*) into l_n from cfg_countries
    where (country_code='AE' and default_currency='AED' and postal_code_regex is null)
       or (country_code='IN' and default_currency='INR' and regexp_like('400076',postal_code_regex));
  aferp_test.ok('INTREF-03 UAE flexible address and Indian PIN rule',l_n=2);
  select count(*) into l_n from cfg_languages where
    (language_code='en' and ui_available='Y' and text_direction='LTR')
    or (language_code='ar' and ui_available='N' and text_direction='RTL');
  aferp_test.ok('INTREF-04 honest English UI and Arabic RTL metadata',l_n=2);
  select count(*) into l_n from cfg_time_zones
   where (tz_name='Asia/Kolkata' and country_code='IN' and utc_offset='+05:30')
      or (tz_name='Asia/Dubai' and country_code='AE' and utc_offset='+04:00')
      or tz_name in ('America/New_York','Europe/London');
  aferp_test.ok('INTREF-05 international time zone catalogue',l_n=4);
  select count(*) into l_n from cfg_cities where tenant_id is null;
  aferp_test.ok('INTREF-06 global city reference coverage',l_n>=1282);
end;
/


prompt == 24. Subscription transition security =================================
declare
  l_tenant number; l_owner number; l_company number; l_other number; l_admin number;
  l_sub number; l_n number; l_new number;
begin
  l_tenant:=aferp_test.provision('aferp.test.owner.downgrade@example.com','QA Downgrade','Synthetic-Teal-QA-48','GB');
  select owner_user_id into l_owner from saas_tenants where tenant_id=l_tenant;
  select company_id into l_company from saas_companies where tenant_id=l_tenant;
  select tenant_id into l_other from saas_tenants where contact_email='aferp.test.owner.b@example.com';
  select user_id into l_admin from saas_users where email='aferp.test.admin@example.com';
  l_sub:=saas_subscription.current_subscription_id(l_tenant);
  savepoint transition_test;
  saas_ctx.set_test_context(l_owner,l_tenant,l_company);
  begin
    l_new:=saas_subscription.create_subscription(l_tenant,'FREE','NONE','SIGNUP');
    aferp_test.no_error('TRANS-01 direct subscription creation denied');
  exception when others then aferp_test.ok('TRANS-01 direct subscription creation denied',sqlcode=-20001);
  end;
  begin
    saas_subscription.downgrade_to_free(l_other);
    aferp_test.no_error('TRANS-02 foreign workspace downgrade denied');
  exception when others then aferp_test.ok('TRANS-02 foreign workspace downgrade denied',sqlcode=-20001);
  end;
  saas_ctx.set_test_context(l_admin);
  begin
    saas_subscription.change_plan(l_tenant,'STARTER','MONTHLY');
    aferp_test.no_error('TRANS-03 paid activation held while live payments disabled');
  exception when others then aferp_test.ok('TRANS-03 paid activation held while live payments disabled',sqlcode=-20001);
  end;
  begin
    saas_subscription.change_plan(l_tenant,'TRIAL','NONE');
    aferp_test.no_error('TRANS-04 existing workspace cannot restart trial');
  exception when others then aferp_test.ok('TRANS-04 existing workspace cannot restart trial',sqlcode=-20001);
  end;
  saas_ctx.set_test_context(l_owner,l_tenant,l_company);
  saas_ctx.begin_system;
  insert into saas_usage(tenant_id,metric_code,period_key,used_value)
   values(l_tenant,'TXN','LIFETIME',1001);
  saas_ctx.end_system;
  aferp_test.ok('TRANS-05 lifetime limit included in downgrade blockers',
    instr(saas_subscription.downgrade_blockers(l_tenant,'FREE'),'Lifetime Txn')>0);
  begin
    saas_subscription.downgrade_to_free(l_tenant);
    aferp_test.no_error('TRANS-06 over-limit free downgrade denied');
  exception when others then aferp_test.expect_code('TRANS-06 over-limit free downgrade denied',sqlerrm,'SUB-003');
  end;
  saas_ctx.begin_system;
  delete from saas_usage where tenant_id=l_tenant and metric_code='TXN' and period_key='LIFETIME';
  saas_ctx.end_system;
  saas_subscription.downgrade_to_free(l_tenant);
  l_new:=saas_subscription.current_subscription_id(l_tenant);
  aferp_test.ok('TRANS-07 eligible owner explicitly moves to Free Forever',
    saas_subscription.current_plan_code(l_tenant)='FREE' and l_new<>l_sub);
  saas_subscription.downgrade_to_free(l_tenant);
  aferp_test.ok('TRANS-08 repeated free downgrade is idempotent',
    saas_subscription.current_subscription_id(l_tenant)=l_new);
  select count(*) into l_n from saas_companies where tenant_id=l_tenant;
  aferp_test.ok('TRANS-09 downgrade preserves workspace data',l_n=1);
  rollback to transition_test;
  saas_ctx.clear_test_context;
exception when others then
  rollback;
  saas_ctx.clear_test_context;
  aferp_test.fail_unexpected('TRANS-10 subscription transition continuation',sqlerrm);
end;
/


exec aferp_test.cleanup
exec aferp_test.summary
begin
  if aferp_test.g_fail > 0 then
    raise_application_error(-20999, aferp_test.g_fail || ' runtime test(s) failed.');
  end if;
end;
/
drop package aferp_test;
