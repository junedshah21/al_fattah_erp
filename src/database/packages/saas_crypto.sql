create or replace package saas_crypto authid definer as
  /* Cryptographic primitives built only on DBMS_CRYPTO.
     Keys live in SAAS_SECRETS (generated at install, never exported). */
  function random_bytes(p_len in pls_integer) return raw;
  function random_int(p_low in pls_integer, p_high in pls_integer) return pls_integer;
  function random_digits(p_len in pls_integer) return varchar2;
  function random_token(p_bytes in pls_integer default 32) return varchar2;     -- base64url
  function sha256(p_data in raw) return raw;
  function sha256_text(p_text in varchar2) return raw;
  function hmac(p_purpose in varchar2, p_text in varchar2) return raw;          -- keyed by purpose-derived key
  function hmac_raw(p_key in raw, p_data in raw) return raw;
  function secure_equals(p_a in raw, p_b in raw) return boolean;                -- constant time for equal lengths
  function b64url_encode(p_raw in raw) return varchar2;
  function b64url_decode(p_text in varchar2) return raw;
  function blob_to_base64(p_blob in blob) return clob;
  function encrypt_text(p_text in varchar2) return raw;                          -- AES-256-CBC + HMAC-SHA256
  function decrypt_text(p_cipher in raw) return varchar2;
  function encrypt_clob(p_text in clob) return blob;
  function decrypt_clob(p_cipher in blob) return clob;
  procedure ensure_secrets;
end saas_crypto;
/
create or replace package body saas_crypto as
  type t_key_cache is table of raw(64) index by varchar2(100);
  g_keys t_key_cache;
  c_enc constant pls_integer := dbms_crypto.encrypt_aes256 + dbms_crypto.chain_cbc + dbms_crypto.pad_pkcs5;

  function master(p_code in varchar2) return raw is
    l_val raw(64);
  begin
    if g_keys.exists(p_code) then return g_keys(p_code); end if;
    select secret_value into l_val from saas_secrets where secret_code = p_code;
    g_keys(p_code) := l_val;
    return l_val;
  exception when no_data_found then
    raise_application_error(-20900, 'Security keys are not initialized. Run the installation script.');
  end master;

  function derived(p_purpose in varchar2) return raw is
    l_cache varchar2(100) := 'D:' || p_purpose;
  begin
    if not g_keys.exists(l_cache) then
      g_keys(l_cache) := dbms_crypto.mac(utl_i18n.string_to_raw('AFERP-KDF:' || p_purpose, 'AL32UTF8'),
                                         dbms_crypto.hmac_sh256, master('MASTER_KEY'));
    end if;
    return g_keys(l_cache);
  end derived;

  procedure ensure_secrets is
  begin
    merge into saas_secrets s
    using (select 'MASTER_KEY' code from dual union all select 'ENCRYPTION_KEY' from dual) src
       on (s.secret_code = src.code)
     when not matched then insert (secret_code, secret_value) values (src.code, dbms_crypto.randombytes(32));
  end ensure_secrets;

  function random_bytes(p_len in pls_integer) return raw is
  begin
    return dbms_crypto.randombytes(p_len);
  end random_bytes;

  function random_int(p_low in pls_integer, p_high in pls_integer) return pls_integer is
    l_range number := p_high - p_low + 1;
    l_limit number := floor(4294967296 / l_range) * l_range;   -- rejection sampling, no modulo bias
    l_val   number;
  begin
    loop
      l_val := to_number(rawtohex(dbms_crypto.randombytes(4)), 'XXXXXXXX');
      exit when l_val < l_limit;
    end loop;
    return p_low + mod(l_val, l_range);
  end random_int;

  function random_digits(p_len in pls_integer) return varchar2 is
    l_out varchar2(100);
  begin
    for i in 1 .. p_len loop
      l_out := l_out || to_char(random_int(0, 9));
    end loop;
    return l_out;
  end random_digits;

  function b64url_encode(p_raw in raw) return varchar2 is
    l_s varchar2(32767);
  begin
    l_s := utl_raw.cast_to_varchar2(utl_encode.base64_encode(p_raw));
    l_s := replace(replace(replace(l_s, chr(13)), chr(10)), '=');
    return translate(l_s, '+/', '-_');
  end b64url_encode;

  function b64url_decode(p_text in varchar2) return raw is
    l_s varchar2(32767) := translate(p_text, '-_', '+/');
  begin
    while mod(length(l_s), 4) <> 0 loop l_s := l_s || '='; end loop;
    return utl_encode.base64_decode(utl_raw.cast_to_raw(l_s));
  end b64url_decode;

  function random_token(p_bytes in pls_integer default 32) return varchar2 is
  begin
    return b64url_encode(dbms_crypto.randombytes(p_bytes));
  end random_token;

  function sha256(p_data in raw) return raw is
  begin
    return dbms_crypto.hash(p_data, dbms_crypto.hash_sh256);
  end sha256;

  function sha256_text(p_text in varchar2) return raw is
  begin
    return dbms_crypto.hash(utl_i18n.string_to_raw(p_text, 'AL32UTF8'), dbms_crypto.hash_sh256);
  end sha256_text;

  function hmac_raw(p_key in raw, p_data in raw) return raw is
  begin
    return dbms_crypto.mac(p_data, dbms_crypto.hmac_sh256, p_key);
  end hmac_raw;

  function hmac(p_purpose in varchar2, p_text in varchar2) return raw is
  begin
    return dbms_crypto.mac(utl_i18n.string_to_raw(nvl(p_text, ' '), 'AL32UTF8'), dbms_crypto.hmac_sh256, derived(p_purpose));
  end hmac;

  function secure_equals(p_a in raw, p_b in raw) return boolean is
    l_x   raw(2000);
    l_acc pls_integer := 0;
  begin
    if p_a is null or p_b is null or utl_raw.length(p_a) <> utl_raw.length(p_b) then
      return false;
    end if;
    l_x := utl_raw.bit_xor(p_a, p_b);
    for i in 1 .. utl_raw.length(l_x) loop
      l_acc := l_acc + to_number(rawtohex(utl_raw.substr(l_x, i, 1)), 'XX');  -- always scans full length
    end loop;
    return l_acc = 0;
  end secure_equals;

  function blob_to_base64(p_blob in blob) return clob is
    l_out   clob;
    l_chunk pls_integer := 23808;   -- multiple of 3 (keeps base64 chunks aligned)
    l_len   pls_integer := dbms_lob.getlength(p_blob);
    l_pos   pls_integer := 1;
    l_piece varchar2(32767);
  begin
    dbms_lob.createtemporary(l_out, true);
    while l_pos <= l_len loop
      l_piece := utl_raw.cast_to_varchar2(utl_encode.base64_encode(dbms_lob.substr(p_blob, l_chunk, l_pos)));
      l_piece := replace(replace(l_piece, chr(13)), chr(10));
      dbms_lob.writeappend(l_out, length(l_piece), l_piece);
      l_pos := l_pos + l_chunk;
    end loop;
    return l_out;
  end blob_to_base64;

  function encrypt_raw(p_plain in raw) return raw is
    l_iv  raw(16) := dbms_crypto.randombytes(16);
    l_ct  raw(32767);
    l_tag raw(32);
  begin
    l_ct := dbms_crypto.encrypt(src => p_plain, typ => c_enc, key => derived('ENC-AES'), iv => l_iv);
    l_tag := dbms_crypto.mac(utl_raw.concat(l_iv, l_ct), dbms_crypto.hmac_sh256, derived('ENC-MAC'));
    return utl_raw.concat(hextoraw('01'), l_iv, l_ct, l_tag);   -- version 1 | iv | ciphertext | tag
  end encrypt_raw;

  function decrypt_raw(p_cipher in raw) return raw is
    l_len pls_integer := utl_raw.length(p_cipher);
    l_iv  raw(16);
    l_ct  raw(32767);
    l_tag raw(32);
  begin
    if p_cipher is null then return null; end if;
    if utl_raw.substr(p_cipher, 1, 1) <> hextoraw('01') then
      raise_application_error(-20901, 'Unsupported ciphertext version.');
    end if;
    l_iv  := utl_raw.substr(p_cipher, 2, 16);
    l_ct  := utl_raw.substr(p_cipher, 18, l_len - 17 - 32);
    l_tag := utl_raw.substr(p_cipher, l_len - 31, 32);
    if not secure_equals(l_tag, dbms_crypto.mac(utl_raw.concat(l_iv, l_ct), dbms_crypto.hmac_sh256, derived('ENC-MAC'))) then
      raise_application_error(-20902, 'Ciphertext integrity check failed.');
    end if;
    return dbms_crypto.decrypt(src => l_ct, typ => c_enc, key => derived('ENC-AES'), iv => l_iv);
  end decrypt_raw;

  function encrypt_text(p_text in varchar2) return raw is
  begin
    if p_text is null then return null; end if;
    return encrypt_raw(utl_i18n.string_to_raw(p_text, 'AL32UTF8'));
  end encrypt_text;

  function decrypt_text(p_cipher in raw) return varchar2 is
  begin
    if p_cipher is null then return null; end if;
    return utl_i18n.raw_to_char(decrypt_raw(p_cipher), 'AL32UTF8');
  end decrypt_text;

  function encrypt_clob(p_text in clob) return blob is
    l_src blob;
    l_dst blob;
    l_iv  raw(16) := dbms_crypto.randombytes(16);
    l_tag raw(32);
    l_dest_off integer := 1; l_src_off integer := 1; l_ctx integer := 0; l_warn integer;
    l_head raw(17);
  begin
    if p_text is null then return null; end if;
    dbms_lob.createtemporary(l_src, true);
    dbms_lob.createtemporary(l_dst, true);
    dbms_lob.converttoblob(l_src, p_text, dbms_lob.lobmaxsize, l_dest_off, l_src_off,
                           nls_charset_id('AL32UTF8'), l_ctx, l_warn);
    dbms_crypto.encrypt(dst => l_dst, src => l_src, typ => c_enc, key => derived('ENC-AES'), iv => l_iv);
    l_head := utl_raw.concat(hextoraw('01'), l_iv);
    -- tag over iv || ciphertext (hash of ciphertext keeps this streaming-safe)
    l_tag := dbms_crypto.mac(utl_raw.concat(l_iv, dbms_crypto.hash(l_dst, dbms_crypto.hash_sh256)),
                             dbms_crypto.hmac_sh256, derived('ENC-MAC'));
    dbms_lob.createtemporary(l_src, true);
    dbms_lob.trim(l_src, 0);
    dbms_lob.writeappend(l_src, 17, l_head);
    dbms_lob.append(l_src, l_dst);
    dbms_lob.writeappend(l_src, 32, l_tag);
    return l_src;
  end encrypt_clob;

  function decrypt_clob(p_cipher in blob) return clob is
    l_len integer;
    l_iv  raw(16);
    l_tag raw(32);
    l_ct  blob;
    l_pl  blob;
    l_out clob;
    l_dest_off integer := 1; l_src_off integer := 1; l_ctx integer := 0; l_warn integer;
  begin
    if p_cipher is null then return null; end if;
    l_len := dbms_lob.getlength(p_cipher);
    if dbms_lob.substr(p_cipher, 1, 1) <> hextoraw('01') then
      raise_application_error(-20901, 'Unsupported ciphertext version.');
    end if;
    l_iv  := dbms_lob.substr(p_cipher, 16, 2);
    l_tag := dbms_lob.substr(p_cipher, 32, l_len - 31);
    dbms_lob.createtemporary(l_ct, true);
    dbms_lob.copy(l_ct, p_cipher, l_len - 17 - 32, 1, 18);
    if not secure_equals(l_tag, dbms_crypto.mac(utl_raw.concat(l_iv, dbms_crypto.hash(l_ct, dbms_crypto.hash_sh256)),
                                                dbms_crypto.hmac_sh256, derived('ENC-MAC'))) then
      raise_application_error(-20902, 'Ciphertext integrity check failed.');
    end if;
    dbms_lob.createtemporary(l_pl, true);
    dbms_crypto.decrypt(dst => l_pl, src => l_ct, typ => c_enc, key => derived('ENC-AES'), iv => l_iv);
    dbms_lob.createtemporary(l_out, true);
    dbms_lob.converttoclob(l_out, l_pl, dbms_lob.lobmaxsize, l_dest_off, l_src_off,
                           nls_charset_id('AL32UTF8'), l_ctx, l_warn);
    return l_out;
  end decrypt_clob;

end saas_crypto;
/
