create or replace package saas_captcha authid definer as
  /* Original server-validated CAPTCHA (no third-party service).
     - answer generated with DBMS_CRYPTO randomness; only HMAC(answer) is stored
     - rendered server-side to a PNG (pixels only, no text/SVG in the page)
     - bound to the APEX session and purpose; single use; expiry; attempt limit
     - the plain answer exists only in PL/SQL memory during rendering            */
  function issue(p_purpose in varchar2, p_mode in varchar2 default 'IMAGE') return varchar2;  -- data URI or prompt text
  function current_image(p_purpose in varchar2) return varchar2;
  function current_prompt(p_purpose in varchar2) return varchar2;
  function verify(p_purpose in varchar2, p_answer in varchar2) return boolean;               -- consumes on success
  function seconds_left(p_purpose in varchar2) return number;
  procedure cleanup;
  -- test support (only callable outside APEX web requests)
  function issue_for_test(p_purpose in varchar2, p_session in number, p_answer out varchar2) return raw;
  function verify_for_test(p_purpose in varchar2, p_answer in varchar2, p_session in number) return boolean;
  function verify_for_test(p_purpose in varchar2, p_answer in varchar2, p_session in number) return boolean is
  begin
    if saas_ctx.apex_session_id is not null then
      raise_application_error(-20202, 'Test helpers are not available inside an APEX request.');
    end if;
    return verify_in_session(p_purpose, p_answer, p_session);
  end verify_for_test;

end saas_captcha;
/
create or replace package body saas_captcha as
  c_alphabet constant varchar2(40) := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  type t_glyphs is table of varchar2(400) index by varchar2(1);
  g_glyph t_glyphs;

  procedure init_glyphs is
  begin
    if g_glyph.count > 0 then return; end if;
    g_glyph('A') := '0,10 3,0 6,10|1,6.5 5,6.5';
    g_glyph('B') := '0,0 0,10 4,10 6,8.5 6,6.5 4,5 0,5|0,0 4,0 5.5,1.2 5.5,3.8 4,5';
    g_glyph('C') := '6,1.5 4.5,0 1.5,0 0,2 0,8 1.5,10 4.5,10 6,8.5';
    g_glyph('D') := '0,0 0,10 3.5,10 6,7.5 6,2.5 3.5,0 0,0';
    g_glyph('E') := '6,0 0,0 0,10 6,10|0,5 4.5,5';
    g_glyph('F') := '6,0 0,0 0,10|0,5 4.5,5';
    g_glyph('G') := '6,1.5 4.5,0 1.5,0 0,2 0,8 1.5,10 4.5,10 6,8.5 6,5.5 3.5,5.5';
    g_glyph('H') := '0,0 0,10|6,0 6,10|0,5 6,5';
    g_glyph('J') := '6,0 6,8 4.5,10 1.5,10 0,8';
    g_glyph('K') := '0,0 0,10|6,0 0,6|2,4.5 6,10';
    g_glyph('M') := '0,10 0,0 3,6 6,0 6,10';
    g_glyph('N') := '0,10 0,0 6,10 6,0';
    g_glyph('P') := '0,10 0,0 4.5,0 6,1.5 6,3.5 4.5,5 0,5';
    g_glyph('Q') := '1.5,0 4.5,0 6,2 6,8 4.5,10 1.5,10 0,8 0,2 1.5,0|3.5,7 6.5,10.5';
    g_glyph('R') := '0,10 0,0 4.5,0 6,1.5 6,3.5 4.5,5 0,5|3,5 6,10';
    g_glyph('S') := '6,1.5 4.5,0 1.5,0 0,1.5 0,3.5 1.5,5 4.5,5 6,6.5 6,8.5 4.5,10 1.5,10 0,8.5';
    g_glyph('T') := '0,0 6,0|3,0 3,10';
    g_glyph('U') := '0,0 0,8 1.5,10 4.5,10 6,8 6,0';
    g_glyph('V') := '0,0 3,10 6,0';
    g_glyph('W') := '0,0 1.5,10 3,4 4.5,10 6,0';
    g_glyph('X') := '0,0 6,10|6,0 0,10';
    g_glyph('Y') := '0,0 3,5 6,0|3,5 3,10';
    g_glyph('Z') := '0,0 6,0 0,10 6,10';
    g_glyph('2') := '0,2 1.5,0 4.5,0 6,2 6,4 0,10 6,10';
    g_glyph('3') := '0,1.5 1.5,0 4.5,0 6,1.5 6,3.5 4.5,5 2,5|4.5,5 6,6.5 6,8.5 4.5,10 1.5,10 0,8.5';
    g_glyph('4') := '4.5,10 4.5,0 0,7 6,7';
    g_glyph('5') := '6,0 0.5,0 0,4.5 4.5,4.5 6,6 6,8.5 4.5,10 1.5,10 0,8.5';
    g_glyph('6') := '5.5,0.5 3,0 1,1.5 0,4 0,8.5 1.5,10 4.5,10 6,8.5 6,6.5 4.5,5 1.5,5 0,6.5';
    g_glyph('7') := '0,0 6,0 2,10';
    g_glyph('8') := '1.5,5 0,3.5 0,1.5 1.5,0 4.5,0 6,1.5 6,3.5 4.5,5 1.5,5 0,6.5 0,8.5 1.5,10 4.5,10 6,8.5 6,6.5 4.5,5';
    g_glyph('9') := '6,4 4.5,5 1.5,5 0,3.5 0,1.5 1.5,0 4.5,0 6,1.5 6,6 5,8.5 3,10 0.5,9.5';
  end init_glyphs;

  function rnd return number is   -- uniform [0,1) from the CSPRNG
  begin
    return saas_crypto.random_int(0, 999999) / 1000000;
  end rnd;

  function answer_hash(p_id in raw, p_answer in varchar2) return raw is
  begin
    return saas_crypto.hmac('CAPTCHA', rawtohex(p_id) || ':' || upper(regexp_replace(p_answer, '\s', '')));
  end answer_hash;

  function render(p_text in varchar2) return blob is
    l_w constant pls_integer := 220;
    l_h constant pls_integer := 72;
    l_cell number;
    l_amp number := 2 + rnd * 2.5;            -- wave distortion
    l_per number := 28 + rnd * 30;
    l_phase number := rnd * 6.283;
    l_strokes varchar2(400);
    l_poly varchar2(400);
    l_pt varchar2(40);
    l_px number; l_py number; l_x number; l_y number; l_ox number; l_oy number;
    l_ang number; l_sx number; l_sy number; l_cx number; l_cy number; l_col pls_integer; l_rad number;
    l_first boolean;

    procedure warp(p_x in number, p_y in number, o_x out number, o_y out number) is
    begin
      o_x := p_x + l_amp * sin(p_y / l_per * 6.283 + l_phase);
      o_y := p_y + (l_amp * 0.6) * sin(p_x / (l_per * 1.7) * 6.283 + l_phase / 2);
    end warp;

    procedure seg(p_x1 number, p_y1 number, p_x2 number, p_y2 number, p_r number, p_v pls_integer) is
      l_len number := sqrt(power(p_x2 - p_x1, 2) + power(p_y2 - p_y1, 2));
      l_n pls_integer := greatest(1, ceil(l_len / 0.7));
      l_wx number; l_wy number;
    begin
      for i in 0 .. l_n loop
        warp(p_x1 + (p_x2 - p_x1) * i / l_n, p_y1 + (p_y2 - p_y1) * i / l_n, l_wx, l_wy);
        saas_image.stamp(l_wx, l_wy, p_r, p_v);
      end loop;
    end seg;
  begin
    init_glyphs;
    saas_image.new_canvas(l_w, l_h, 250);
    -- background texture
    for i in 1 .. 900 loop
      saas_image.set_pixel(saas_crypto.random_int(0, l_w - 1), saas_crypto.random_int(0, l_h - 1), 170 + saas_crypto.random_int(0, 70));
    end loop;
    -- noise curves behind the text
    for i in 1 .. 4 loop
      seg(-5, rnd * l_h, l_w + 5, rnd * l_h, 0.8, 120 + saas_crypto.random_int(0, 60));
    end loop;
    l_cell := (l_w - 24) / length(p_text);
    for c in 1 .. length(p_text) loop
      l_strokes := g_glyph(substr(p_text, c, 1));
      l_ang := (rnd - 0.5) * 0.75;                 -- about +/- 21 degrees
      l_sx := 2.9 + rnd * 0.9;
      l_sy := 4.0 + rnd * 0.9;
      l_cx := 12 + l_cell * (c - 0.5) + (rnd - 0.5) * 6;
      l_cy := l_h / 2 + (rnd - 0.5) * 10;
      l_col := 10 + saas_crypto.random_int(0, 60);
      l_rad := 1.3 + rnd * 0.9;
      for s in 1 .. regexp_count(l_strokes, '[^|]+') loop
        l_poly := regexp_substr(l_strokes, '[^|]+', 1, s);
        l_first := true;
        for p in 1 .. regexp_count(l_poly, '[^ ]+') loop
          l_pt := regexp_substr(l_poly, '[^ ]+', 1, p);
          l_px := (to_number(regexp_substr(l_pt, '[^,]+', 1, 1), '9999D99', 'NLS_NUMERIC_CHARACTERS=''.,''') - 3) * l_sx
                  + (rnd - 0.5) * 1.6;
          l_py := (to_number(regexp_substr(l_pt, '[^,]+', 1, 2), '9999D99', 'NLS_NUMERIC_CHARACTERS=''.,''') - 5) * l_sy
                  + (rnd - 0.5) * 1.6;
          l_x := l_cx + l_px * cos(l_ang) - l_py * sin(l_ang);
          l_y := l_cy + l_px * sin(l_ang) + l_py * cos(l_ang);
          if not l_first then seg(l_ox, l_oy, l_x, l_y, l_rad, l_col); end if;
          l_ox := l_x; l_oy := l_y; l_first := false;
        end loop;
      end loop;
    end loop;
    -- foreground noise crossing the glyphs
    for i in 1 .. 3 loop
      seg(rnd * 40, rnd * l_h, l_w - rnd * 40, rnd * l_h, 0.6 + rnd * 0.5, 40 + saas_crypto.random_int(0, 80));
    end loop;
    for i in 1 .. 160 loop
      saas_image.stamp(saas_crypto.random_int(0, l_w - 1), saas_crypto.random_int(0, l_h - 1), 0.6, saas_crypto.random_int(30, 160));
    end loop;
    return saas_image.to_png;
  end render;

  function number_words(p_n in pls_integer) return varchar2 is
    type t_w is table of varchar2(20) index by pls_integer;
    l_u t_w; l_t t_w;
  begin
    l_u(0) := 'zero'; l_u(1) := 'one'; l_u(2) := 'two'; l_u(3) := 'three'; l_u(4) := 'four'; l_u(5) := 'five';
    l_u(6) := 'six'; l_u(7) := 'seven'; l_u(8) := 'eight'; l_u(9) := 'nine'; l_u(10) := 'ten'; l_u(11) := 'eleven';
    l_u(12) := 'twelve'; l_u(13) := 'thirteen'; l_u(14) := 'fourteen'; l_u(15) := 'fifteen'; l_u(16) := 'sixteen';
    l_u(17) := 'seventeen'; l_u(18) := 'eighteen'; l_u(19) := 'nineteen';
    l_t(2) := 'twenty'; l_t(3) := 'thirty'; l_t(4) := 'forty'; l_t(5) := 'fifty'; l_t(6) := 'sixty';
    l_t(7) := 'seventy'; l_t(8) := 'eighty'; l_t(9) := 'ninety';
    if p_n < 20 then return l_u(p_n); end if;
    return l_t(trunc(p_n / 10)) || case when mod(p_n, 10) > 0 then '-' || l_u(mod(p_n, 10)) end;
  end number_words;

  function create_challenge(p_purpose in varchar2, p_mode in varchar2, p_session in number, p_answer out varchar2) return raw is
    l_id     raw(16) := saas_crypto.random_bytes(16);
    l_len    pls_integer := nvl(saas_util.setting_num('CAPTCHA_LENGTH', 6), 6);
    l_ttl    pls_integer := nvl(saas_util.setting_num('CAPTCHA_TTL_SECONDS', 300), 300);
    l_max    pls_integer := nvl(saas_util.setting_num('CAPTCHA_MAX_ATTEMPTS', 5), 5);
    l_img    blob;
    l_prompt varchar2(400);
    l_a      pls_integer; l_b pls_integer;
  begin
    if p_purpose not in ('LOGIN', 'REGISTER', 'FORGOT_PASSWORD', 'TEST') then
      raise_application_error(-20920, 'Invalid CAPTCHA purpose.');
    end if;
    update saas_captcha_challenges set status = 'SUPERSEDED', image_blob = null
     where apex_session_id = p_session and purpose = p_purpose and status = 'ISSUED';
    if p_mode = 'ACCESSIBLE' then
      l_a := saas_crypto.random_int(11, 49);
      l_b := saas_crypto.random_int(2, 9);
      p_answer := to_char(l_a + l_b);
      l_prompt := 'What is ' || number_words(l_a) || ' plus ' || number_words(l_b) || '? Type the answer using digits.';
      l_max := least(l_max, 3);
    else
      for i in 1 .. l_len loop
        p_answer := p_answer || substr(c_alphabet, saas_crypto.random_int(1, length(c_alphabet)), 1);
      end loop;
      l_img := render(p_answer);
    end if;
    insert into saas_captcha_challenges (challenge_id, purpose, mode_code, apex_session_id, answer_hash, image_blob,
                                         prompt_text, max_attempts, expires_at, ip_hash)
    values (l_id, p_purpose, p_mode, p_session, answer_hash(l_id, p_answer), l_img, l_prompt, l_max,
            sys_extract_utc(systimestamp) + numtodsinterval(l_ttl, 'SECOND'), saas_audit.ip_hash);
    return l_id;
  end create_challenge;

  function issue(p_purpose in varchar2, p_mode in varchar2 default 'IMAGE') return varchar2 is
    l_answer varchar2(20);
    l_id     raw(16);
    l_sess   number := saas_ctx.apex_session_id;
    l_ip     varchar2(100) := saas_audit.client_ip;
  begin
    if l_sess is null then raise_application_error(-20921, 'CAPTCHA requires an APEX session.'); end if;
    if not saas_ratelimit.hit('CAPTCHA_ISSUE_IP', nvl(l_ip, 'unknown'),
                              nvl(saas_util.setting_num('CAPTCHA_ISSUE_PER_IP_PER_10MIN'), 60), 600)
       or not saas_ratelimit.hit('CAPTCHA_ISSUE_SESSION', to_char(l_sess), 25, 600) then
      saas_audit.abuse_event('CAPTCHA_BURST', null, 'CAPTCHA refresh rate exceeded');
      saas_util.raise_error('AUTH-010');
    end if;
    l_id := create_challenge(p_purpose, p_mode, l_sess, l_answer);
    l_answer := null;   -- discard plain answer immediately
    if p_mode = 'ACCESSIBLE' then
      return current_prompt(p_purpose);
    end if;
    return current_image(p_purpose);
  end issue;

  function current_image(p_purpose in varchar2) return varchar2 is
    l_img blob;
  begin
    select image_blob into l_img from saas_captcha_challenges
     where apex_session_id = saas_ctx.apex_session_id and purpose = p_purpose and status = 'ISSUED'
       and mode_code = 'IMAGE' and expires_at > sys_extract_utc(systimestamp);
    return 'data:image/png;base64,' || dbms_lob.substr(saas_crypto.blob_to_base64(l_img), 32000, 1);
  exception when no_data_found then
    return null;
  end current_image;

  function current_prompt(p_purpose in varchar2) return varchar2 is
    l_p varchar2(400);
  begin
    select prompt_text into l_p from saas_captcha_challenges
     where apex_session_id = saas_ctx.apex_session_id and purpose = p_purpose and status = 'ISSUED'
       and mode_code = 'ACCESSIBLE' and expires_at > sys_extract_utc(systimestamp);
    return l_p;
  exception when no_data_found then
    return null;
  end current_prompt;

  function seconds_left(p_purpose in varchar2) return number is
    l_exp timestamp;
  begin
    select expires_at into l_exp from saas_captcha_challenges
     where apex_session_id = saas_ctx.apex_session_id and purpose = p_purpose and status = 'ISSUED';
    return greatest(0, round(extract(day from (l_exp - sys_extract_utc(systimestamp))) * 86400
                       + extract(hour from (l_exp - sys_extract_utc(systimestamp))) * 3600
                       + extract(minute from (l_exp - sys_extract_utc(systimestamp))) * 60
                       + extract(second from (l_exp - sys_extract_utc(systimestamp)))));
  exception when no_data_found then
    return 0;
  end seconds_left;

  function verify_in_session(p_purpose in varchar2, p_answer in varchar2, p_session in number) return boolean is
    pragma autonomous_transaction;   -- attempt counters must persist even when the caller rolls back
    l_row saas_captcha_challenges%rowtype;
    l_ok  boolean;
  begin
    begin
      select * into l_row from saas_captcha_challenges
       where apex_session_id = p_session and purpose = p_purpose and status = 'ISSUED'
       for update;
    exception when no_data_found then
      saas_audit.security_event('CAPTCHA_NO_CHALLENGE', 'LOW', 'No active challenge (possible replay) for ' || p_purpose);
      commit;
      return false;
    end;
    if l_row.expires_at <= sys_extract_utc(systimestamp) then
      update saas_captcha_challenges set status = 'EXPIRED', image_blob = null where challenge_id = l_row.challenge_id;
      commit;
      return false;
    end if;
    l_ok := p_answer is not null and length(p_answer) <= 20
            and saas_crypto.secure_equals(l_row.answer_hash, answer_hash(l_row.challenge_id, p_answer));
    if l_ok then
      update saas_captcha_challenges
         set status = 'CONSUMED', passed_at = sys_extract_utc(systimestamp), consumed_at = sys_extract_utc(systimestamp),
             image_blob = null, attempts = attempts + 1
       where challenge_id = l_row.challenge_id;
    else
      update saas_captcha_challenges
         set attempts = attempts + 1,
             status = case when attempts + 1 >= max_attempts then 'FAILED' else status end,
             image_blob = case when attempts + 1 >= max_attempts then null else image_blob end
       where challenge_id = l_row.challenge_id;
      if l_row.attempts + 1 >= l_row.max_attempts then
        saas_audit.security_event('CAPTCHA_MAX_ATTEMPTS', 'LOW', 'CAPTCHA attempts exhausted for ' || p_purpose);
      end if;
    end if;
    commit;
    return l_ok;
  end verify_in_session;

  function verify(p_purpose in varchar2, p_answer in varchar2) return boolean is
  begin
    if saas_ctx.apex_session_id is null then return false; end if;
    return verify_in_session(p_purpose, p_answer, saas_ctx.apex_session_id);
  end verify;

  procedure cleanup is
  begin
    update saas_captcha_challenges set status = 'EXPIRED', image_blob = null
     where status = 'ISSUED' and expires_at < sys_extract_utc(systimestamp);
    delete from saas_captcha_challenges where issued_at < sys_extract_utc(systimestamp) - interval '2' day;
  end cleanup;

  function issue_for_test(p_purpose in varchar2, p_session in number, p_answer out varchar2) return raw is
  begin
    if saas_ctx.apex_session_id is not null then
      raise_application_error(-20202, 'Test helpers are not available inside an APEX request.');
    end if;
    return create_challenge(p_purpose, 'IMAGE', p_session, p_answer);
  end issue_for_test;

  function verify_for_test(p_purpose in varchar2, p_answer in varchar2, p_session in number) return boolean is
  begin
    if saas_ctx.apex_session_id is not null then
      raise_application_error(-20202, 'Test helpers are not available inside an APEX request.');
    end if;
    return verify_in_session(p_purpose, p_answer, p_session);
  end verify_for_test;

end saas_captcha;
/
