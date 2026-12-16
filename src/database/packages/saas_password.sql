create or replace package saas_password authid definer as
  /* Password storage: PBKDF2-HMAC-SHA256 (DBMS_CRYPTO), 16-byte random salt,
     configurable work factor, server-side pepper and a versioned format:
         $pbkdf2-sha256$v=1$i=<iterations>$<salt b64url>$<hash b64url>
     Plain SHA-256/MD5 are never used for passwords. */
  function hash(p_password in varchar2) return varchar2;
  function verify(p_password in varchar2, p_stored in varchar2) return boolean;
  function needs_rehash(p_stored in varchar2) return boolean;
  function policy_error(p_password in varchar2, p_email in varchar2 default null, p_name in varchar2 default null) return varchar2;
  procedure assert_policy(p_password in varchar2, p_confirm in varchar2, p_email in varchar2 default null, p_name in varchar2 default null);
  function strength_score(p_password in varchar2) return pls_integer;   -- 0..4 for the UI meter
  function benchmark(p_iterations in pls_integer) return number;        -- seconds
  procedure dummy_verify;                                               -- equalizes timing for unknown users
end saas_password;
/
create or replace package body saas_password as
  c_prefix constant varchar2(30) := '$pbkdf2-sha256$v=1$i=';

  function iterations return pls_integer is
  begin
    return greatest(nvl(saas_util.setting_num('PASSWORD_PBKDF2_ITERATIONS'), 100000), 10000);
  end iterations;

  function pbkdf2(p_password in varchar2, p_salt in raw, p_iter in pls_integer) return raw is
    l_key raw(64);
    l_u   raw(32);
    l_t   raw(32);
  begin
    -- pepper: the password is first keyed with a secret that never leaves the database
    l_key := saas_crypto.hmac('PASSWORD-PEPPER', p_password);
    l_u := dbms_crypto.mac(utl_raw.concat(p_salt, hextoraw('00000001')), dbms_crypto.hmac_sh256, l_key);
    l_t := l_u;
    for i in 2 .. p_iter loop
      l_u := dbms_crypto.mac(l_u, dbms_crypto.hmac_sh256, l_key);
      l_t := utl_raw.bit_xor(l_t, l_u);
    end loop;
    return l_t;
  end pbkdf2;

  function hash(p_password in varchar2) return varchar2 is
    l_salt raw(16) := saas_crypto.random_bytes(16);
    l_iter pls_integer := iterations;
  begin
    return c_prefix || l_iter || '$' || saas_crypto.b64url_encode(l_salt) || '$'
           || saas_crypto.b64url_encode(pbkdf2(p_password, l_salt, l_iter));
  end hash;

  function verify(p_password in varchar2, p_stored in varchar2) return boolean is
    l_iter pls_integer;
    l_salt raw(64);
    l_hash raw(64);
  begin
    if p_password is null or p_stored is null or p_stored not like c_prefix || '%' then
      return false;
    end if;
    l_iter := to_number(regexp_substr(p_stored, 'i=([0-9]+)\$', 1, 1, null, 1));
    l_salt := saas_crypto.b64url_decode(regexp_substr(p_stored, '\$([A-Za-z0-9_-]+)\$([A-Za-z0-9_-]+)$', 1, 1, null, 1));
    l_hash := saas_crypto.b64url_decode(regexp_substr(p_stored, '\$([A-Za-z0-9_-]+)$', 1, 1, null, 1));
    return saas_crypto.secure_equals(l_hash, pbkdf2(p_password, l_salt, l_iter));
  end verify;

  function needs_rehash(p_stored in varchar2) return boolean is
  begin
    return p_stored is null or p_stored not like c_prefix || '%'
        or to_number(regexp_substr(p_stored, 'i=([0-9]+)\$', 1, 1, null, 1)) < iterations;
  end needs_rehash;

  procedure dummy_verify is
    l_dummy raw(32);
  begin
    l_dummy := pbkdf2('timing-equalizer', hextoraw('00112233445566778899AABBCCDDEEFF'), iterations);
  end dummy_verify;

  function policy_error(p_password in varchar2, p_email in varchar2 default null, p_name in varchar2 default null) return varchar2 is
    l_min   pls_integer := nvl(saas_util.setting_num('PASSWORD_MIN_LENGTH'), 10);
    l_lower varchar2(400) := lower(p_password);
    l_local varchar2(320) := lower(regexp_substr(p_email, '^[^@]+'));
    l_classes pls_integer := 0;
  begin
    if p_password is null or length(p_password) < l_min then return saas_util.msg('PWD-001', l_min); end if;
    if length(p_password) > 128 then return saas_util.msg('PWD-002'); end if;
    if regexp_like(p_password, '[a-z]') then l_classes := l_classes + 1; end if;
    if regexp_like(p_password, '[A-Z]') then l_classes := l_classes + 1; end if;
    if regexp_like(p_password, '[0-9]') then l_classes := l_classes + 1; end if;
    if regexp_like(p_password, '[^A-Za-z0-9]') then l_classes := l_classes + 1; end if;
    if l_classes < 3 and length(p_password) < 16 then return saas_util.msg('PWD-003'); end if;
    if l_local is not null and length(l_local) >= 4 and instr(l_lower, l_local) > 0 then return saas_util.msg('PWD-004'); end if;
    if regexp_like(l_lower, '(password|passw0rd|qwerty|letmein|welcome|admin|alfattah|123456|abcdef|iloveyou|monkey|dragon|sunshine|football)')
       or regexp_like(p_password, '(.)\1{3,}') then
      return saas_util.msg('PWD-005');
    end if;
    return null;
  end policy_error;

  procedure assert_policy(p_password in varchar2, p_confirm in varchar2, p_email in varchar2 default null, p_name in varchar2 default null) is
    l_err varchar2(1000);
  begin
    if p_password is null or p_confirm is null or p_password <> p_confirm then
      saas_util.raise_error('PWD-006');
    end if;
    l_err := policy_error(p_password, p_email, p_name);
    if l_err is not null then
      raise_application_error(saas_util.c_err_business, '[AF:PWD-000] ' || l_err);
    end if;
  end assert_policy;

  function strength_score(p_password in varchar2) return pls_integer is
    l_score pls_integer := 0;
  begin
    if p_password is null then return 0; end if;
    if length(p_password) >= 10 then l_score := l_score + 1; end if;
    if length(p_password) >= 14 then l_score := l_score + 1; end if;
    if regexp_like(p_password, '[a-z]') and regexp_like(p_password, '[A-Z]') then l_score := l_score + 1; end if;
    if regexp_like(p_password, '[0-9]') and regexp_like(p_password, '[^A-Za-z0-9]') then l_score := l_score + 1; end if;
    if policy_error(p_password) is not null then l_score := least(l_score, 1); end if;
    return least(l_score, 4);
  end strength_score;

  function benchmark(p_iterations in pls_integer) return number is
    l_start timestamp := systimestamp;
    l_r raw(32);
  begin
    l_r := pbkdf2('benchmark-password', saas_crypto.random_bytes(16), p_iterations);
    return extract(second from (systimestamp - l_start)) + extract(minute from (systimestamp - l_start)) * 60;
  end benchmark;

end saas_password;
/
