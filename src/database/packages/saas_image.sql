create or replace package saas_image authid definer as
  /* Minimal server-side raster canvas with an 8-bit grayscale PNG encoder.
     Used by the CAPTCHA renderer so challenges are delivered as pixels only. */
  procedure new_canvas(p_width in pls_integer, p_height in pls_integer, p_background in pls_integer default 255);
  procedure darken(p_x in pls_integer, p_y in pls_integer, p_value in pls_integer);
  procedure set_pixel(p_x in pls_integer, p_y in pls_integer, p_value in pls_integer);
  function get_pixel(p_x in pls_integer, p_y in pls_integer) return pls_integer;
  procedure stamp(p_x in number, p_y in number, p_radius in number, p_value in pls_integer);
  procedure line(p_x1 in number, p_y1 in number, p_x2 in number, p_y2 in number, p_radius in number, p_value in pls_integer);
  function width return pls_integer;
  function height return pls_integer;
  function to_png return blob;
end saas_image;
/
create or replace package body saas_image as
  type t_pixels is table of pls_integer index by pls_integer;
  type t_crc is table of number index by pls_integer;
  g_px  t_pixels;
  g_w   pls_integer;
  g_h   pls_integer;
  g_crc t_crc;

  function width return pls_integer is begin return g_w; end;
  function height return pls_integer is begin return g_h; end;

  procedure new_canvas(p_width in pls_integer, p_height in pls_integer, p_background in pls_integer default 255) is
  begin
    g_w := p_width; g_h := p_height;
    g_px.delete;
    for i in 0 .. p_width * p_height - 1 loop g_px(i) := p_background; end loop;
  end new_canvas;

  procedure set_pixel(p_x in pls_integer, p_y in pls_integer, p_value in pls_integer) is
  begin
    if p_x between 0 and g_w - 1 and p_y between 0 and g_h - 1 then
      g_px(p_y * g_w + p_x) := greatest(0, least(255, p_value));
    end if;
  end set_pixel;

  function get_pixel(p_x in pls_integer, p_y in pls_integer) return pls_integer is
  begin
    if p_x between 0 and g_w - 1 and p_y between 0 and g_h - 1 then
      return g_px(p_y * g_w + p_x);
    end if;
    return 255;
  end get_pixel;

  procedure darken(p_x in pls_integer, p_y in pls_integer, p_value in pls_integer) is
    l_i pls_integer;
  begin
    if p_x between 0 and g_w - 1 and p_y between 0 and g_h - 1 then
      l_i := p_y * g_w + p_x;
      if p_value < g_px(l_i) then g_px(l_i) := p_value; end if;
    end if;
  end darken;

  procedure stamp(p_x in number, p_y in number, p_radius in number, p_value in pls_integer) is
    l_r pls_integer := ceil(p_radius);
    l_cx pls_integer := round(p_x);
    l_cy pls_integer := round(p_y);
  begin
    for dy in -l_r .. l_r loop
      for dx in -l_r .. l_r loop
        if dx * dx + dy * dy <= p_radius * p_radius + 0.25 then
          darken(l_cx + dx, l_cy + dy, p_value);
        end if;
      end loop;
    end loop;
  end stamp;

  procedure line(p_x1 in number, p_y1 in number, p_x2 in number, p_y2 in number, p_radius in number, p_value in pls_integer) is
    l_len   number := sqrt(power(p_x2 - p_x1, 2) + power(p_y2 - p_y1, 2));
    l_steps pls_integer := greatest(1, ceil(l_len / 0.6));
  begin
    for i in 0 .. l_steps loop
      stamp(p_x1 + (p_x2 - p_x1) * i / l_steps, p_y1 + (p_y2 - p_y1) * i / l_steps, p_radius, p_value);
    end loop;
  end line;

  -- ---- PNG encoding -------------------------------------------------------
  function bxor(a in number, b in number) return number is
  begin
    return a + b - 2 * bitand(a, b);
  end bxor;

  procedure init_crc is
    c number;
  begin
    if g_crc.count = 256 then return; end if;
    for n in 0 .. 255 loop
      c := n;
      for k in 1 .. 8 loop
        if bitand(c, 1) = 1 then c := bxor(3988292384, trunc(c / 2)); else c := trunc(c / 2); end if;
      end loop;
      g_crc(n) := c;
    end loop;
  end init_crc;

  function crc32(p_data in raw) return raw is
    c   number := 4294967295;
    l_h varchar2(32767) := rawtohex(p_data);
    l_b pls_integer;
  begin
    init_crc;
    for i in 1 .. length(l_h) / 2 loop
      l_b := to_number(substr(l_h, 2 * i - 1, 2), 'XX');
      c := bxor(g_crc(bitand(bxor(c, l_b), 255)), trunc(c / 256));
    end loop;
    c := bxor(c, 4294967295);
    return hextoraw(lpad(to_char(c, 'FMXXXXXXXX'), 8, '0'));
  end crc32;

  function u32(p_n in number) return raw is
  begin
    return hextoraw(lpad(to_char(p_n, 'FMXXXXXXXX'), 8, '0'));
  end u32;

  procedure add_chunk(p_png in out nocopy blob, p_type in varchar2, p_data in raw) is
    l_type raw(4) := utl_raw.cast_to_raw(p_type);
    l_body raw(32767) := case when p_data is null then l_type else utl_raw.concat(l_type, p_data) end;
  begin
    dbms_lob.append(p_png, to_blob(u32(nvl(utl_raw.length(p_data), 0))));
    dbms_lob.append(p_png, to_blob(l_body));
    dbms_lob.append(p_png, to_blob(crc32(l_body)));
  end add_chunk;

  function to_png return blob is
    l_raw     blob;
    l_gz      blob;
    l_png     blob;
    l_row     raw(4000);
    l_hex     varchar2(8000);
    a         number := 1;
    b         number := 0;
    l_v       pls_integer;
    l_deflate raw(32767);
    l_gzlen   pls_integer;
    l_zlib    raw(32767);
  begin
    dbms_lob.createtemporary(l_raw, true);
    for y in 0 .. g_h - 1 loop
      l_hex := '00';                                   -- filter type 0 (none)
      a := mod(a + 0, 65521); b := mod(b + a, 65521);   -- adler32 over the filter byte
      for x in 0 .. g_w - 1 loop
        l_v := g_px(y * g_w + x);
        l_hex := l_hex || lpad(to_char(l_v, 'FMXX'), 2, '0');
        a := mod(a + l_v, 65521);
        b := mod(b + a, 65521);
      end loop;
      l_row := hextoraw(l_hex);
      dbms_lob.writeappend(l_raw, utl_raw.length(l_row), l_row);
    end loop;
    l_gz := utl_compress.lz_compress(l_raw, 9);
    -- gzip container: 10-byte header, raw DEFLATE stream, CRC32 + ISIZE (8 bytes)
    if dbms_lob.substr(l_gz, 1, 4) <> hextoraw('00') then
      raise_application_error(-20910, 'Unexpected gzip header flags from UTL_COMPRESS.');
    end if;
    l_gzlen := dbms_lob.getlength(l_gz);
    l_deflate := dbms_lob.substr(l_gz, l_gzlen - 18, 11);
    l_zlib := utl_raw.concat(hextoraw('78DA'), l_deflate, u32(b * 65536 + a));
    dbms_lob.createtemporary(l_png, true);
    dbms_lob.append(l_png, to_blob(hextoraw('89504E470D0A1A0A')));
    add_chunk(l_png, 'IHDR', utl_raw.concat(u32(g_w), u32(g_h), hextoraw('0800000000')));   -- 8-bit grayscale
    add_chunk(l_png, 'IDAT', l_zlib);
    add_chunk(l_png, 'IEND', null);
    return l_png;
  end to_png;

end saas_image;
/
