#!/usr/bin/env python3
"""Build the Al Fattah ERP brand kit.

Usage:  python tools/brand/build_brand.py <path-to-Inter-release-dir>

The Inter release (https://github.com/rsms/inter, SIL OFL 1.1) is only needed to
outline the wordmark text into SVG paths and to copy the self-hosted web font.
Outputs (all committed, all original artwork):

  brand/logo/*.svg          monogram and logo lock-ups (text converted to paths)
  brand/png/*.png           raster renders for documents, e-mail and app icons
  brand/favicon/*           favicon.svg, favicon.ico, apple-touch-icon, PWA icons
  brand/fonts/*             Inter variable web font + licence (self-hosted, no CDN)
  brand/tokens.json         colour and typography tokens (source of the CSS tokens)

Requires: fonttools, uharfbuzz, cairosvg, pillow.
"""
import io
import json
import pathlib
import shutil
import sys

import cairosvg
import uharfbuzz as hb
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont
from PIL import Image

ROOT = pathlib.Path(__file__).resolve().parents[2]
OUT = ROOT / "brand"

NAVY, EMERALD, MINT, GOLD, CLOUD, SLATE = "#101B2D", "#167E70", "#32C7AF", "#D1AB70", "#F4F7FA", "#334155"
WHITE = "#FFFFFF"
TAGLINE = "One Platform. Limitless Possibilities."

TOKENS = {
    "color": {
        "midnight-navy": NAVY, "deep-emerald": EMERALD, "signature-mint": MINT,
        "champagne-gold": GOLD, "cloud-white": CLOUD, "slate-grey": SLATE,
    },
    "font": {"family": "Inter", "features": "'cv05' 1", "fallback": "system-ui, -apple-system, 'Segoe UI', Roboto, 'Helvetica Neue', Arial, sans-serif"},
}


# --------------------------------------------------------------------------- monogram
# 64-unit grid. The A's right leg is the F's stem; the A's crossbar continues as the
# F's middle arm; the apex continues as the F's top arm. A gold point marks the base.
def mark_strokes(stroke, gold, width=6.0, gid="afg"):
    paint = f"url(#{gid})" if stroke == "gradient" else stroke
    defs = ""
    if stroke == "gradient":
        defs = (f'<defs><linearGradient id="{gid}" gradientUnits="userSpaceOnUse" x1="13" y1="49" x2="50" y2="15">'
                f'<stop offset="0" stop-color="{EMERALD}"/><stop offset="1" stop-color="{MINT}"/></linearGradient></defs>')
    g = (f'<g fill="none" stroke="{paint}" stroke-width="{width}" stroke-linecap="round" stroke-linejoin="round">'
         '<path d="M13 49 L31 15 L50 15"/>'
         '<path d="M31 15 L31 49"/>'
         '<path d="M20.4 35 L45 35"/>'
         '</g>')
    dot = f'<circle cx="48.5" cy="47.5" r="3.6" fill="{gold}"/>' if gold else ""
    return defs + g + dot


def mark_svg(variant, size=64, title="Al Fattah ERP"):
    """variant: tile | tile-small | tile-light | plain | mono-white | mono-navy | maskable"""
    head = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" width="{size}" height="{size}" '
            f'role="img" aria-label="{title}"><title>{title}</title>')
    if variant == "tile":
        body = f'<rect width="64" height="64" rx="14" fill="{NAVY}"/>' + mark_strokes("gradient", GOLD)
    elif variant == "tile-small":   # heavier strokes for 16-32 px favicons
        body = f'<rect width="64" height="64" rx="12" fill="{NAVY}"/>' + mark_strokes("gradient", GOLD, width=8.5, gid="afs")
    elif variant == "tile-light":
        body = f'<rect width="64" height="64" rx="14" fill="{CLOUD}"/>' + mark_strokes(EMERALD, GOLD, gid="afl")
    elif variant == "maskable":   # full-bleed square, artwork kept inside the 80% safe zone
        body = (f'<rect width="64" height="64" fill="{NAVY}"/>'
                f'<g transform="translate(6.4 6.4) scale(0.8)">' + mark_strokes("gradient", GOLD, gid="afm") + '</g>')
    elif variant == "plain":
        body = mark_strokes(EMERALD, GOLD, gid="afp")
    elif variant == "mono-white":
        body = mark_strokes(WHITE, WHITE)
    elif variant == "mono-navy":
        body = mark_strokes(NAVY, NAVY)
    else:
        raise ValueError(variant)
    return head + body + "</svg>\n"


# --------------------------------------------------------------------------- text to paths
class Outliner:
    def __init__(self, path):
        self.path = path
        self.font = TTFont(path)
        self.upem = self.font["head"].unitsPerEm
        self.gs = self.font.getGlyphSet()
        blob = hb.Blob.from_file_path(str(path))
        self.hbfont = hb.Font(hb.Face(blob))

    def run(self, text, px, x, y, fill, tracking=0.0):
        """Return (svg <path>, advance width in px) for text with its baseline at y."""
        buf = hb.Buffer()
        buf.add_str(text)
        buf.guess_segment_properties()
        hb.shape(self.hbfont, buf, {"kern": True, "liga": True, "cv05": True})   # cv05: l with tail, so "Al" never reads "AI"
        order = self.font.getGlyphOrder()
        s = px / self.upem
        pen_x = 0.0
        parts = []
        for info, pos in zip(buf.glyph_infos, buf.glyph_positions):
            name = order[info.codepoint]
            sp = SVGPathPen(self.gs)
            tp = TransformPen(sp, (s, 0, 0, -s, x + (pen_x + pos.x_offset) * s, y - pos.y_offset * s))
            self.gs[name].draw(tp)
            d = sp.getCommands()
            if d:
                parts.append(d)
            pen_x += pos.x_advance + tracking * self.upem
        width = pen_x * s - tracking * px
        return f'<path fill="{fill}" d="{" ".join(parts)}"/>', width


def r2(v):
    return round(v, 2)


def lockup(kind, theme, fonts):
    """kind: horizontal | stacked | wordmark ; theme: dark | light."""
    bold, semi, med = fonts
    name_fill = WHITE if theme == "dark" else NAVY
    erp_fill = MINT if theme == "dark" else EMERALD
    tag_fill = "#C9D4E2" if theme == "dark" else SLATE
    mark_variant = "tile" if theme == "dark" else "tile-light"
    title = "Al Fattah ERP"
    if kind == "horizontal":
        h = 96
        name, w1 = bold.run("Al Fattah", 40, 100, 52, name_fill, -0.01)
        erp, w2 = semi.run("ERP", 40, 100 + w1 + 12, 52, erp_fill, 0.02)
        tag, w3 = med.run(TAGLINE, 15.5, 101, 78, tag_fill, 0.0)
        w = 100 + max(w1 + 12 + w2, w3) + 8
        mark = _inline_mark(mark_variant, 8, 12, 72)
        bg = f'<rect width="{r2(w)}" height="{h}" fill="{NAVY}"/>' if theme == "dark" else ""
        return _svg(w, h, title, bg + mark + name + erp + tag)
    if kind == "wordmark":
        h = 48
        name, w1 = bold.run("Al Fattah", 40, 0, 38, name_fill, -0.01)
        erp, w2 = semi.run("ERP", 40, w1 + 12, 38, erp_fill, 0.02)
        return _svg(w1 + 12 + w2, h, title, name + erp)
    if kind == "stacked":
        name_b, w1 = bold.run("Al Fattah", 44, 0, 0, name_fill, -0.01)
        erp_b, w2 = semi.run("ERP", 44, 0, 0, erp_fill, 0.02)
        tag_b, w3 = med.run(TAGLINE, 17, 0, 0, tag_fill, 0.0)
        w = max(w1 + 12 + w2, w3) + 64
        cx = w / 2
        name, _ = bold.run("Al Fattah", 44, cx - (w1 + 12 + w2) / 2, 186, name_fill, -0.01)
        erp, _ = semi.run("ERP", 44, cx - (w1 + 12 + w2) / 2 + w1 + 12, 186, erp_fill, 0.02)
        tag, _ = med.run(TAGLINE, 17, cx - w3 / 2, 222, tag_fill, 0.0)
        mark = _inline_mark(mark_variant, cx - 52, 24, 104)
        h = 252
        bg = f'<rect width="{r2(w)}" height="{h}" fill="{NAVY}"/>' if theme == "dark" else ""
        return _svg(w, h, title, bg + mark + name + erp + tag)
    raise ValueError(kind)


_mark_seq = [0]


def _inline_mark(variant, x, y, size):
    _mark_seq[0] += 1
    gid = f"afg{_mark_seq[0]}"
    s = size / 64
    if variant == "tile":
        inner = f'<rect width="64" height="64" rx="14" fill="{NAVY}" stroke="#22324A" stroke-width="1"/>' + mark_strokes("gradient", GOLD, gid=gid)
    else:
        inner = f'<rect width="64" height="64" rx="14" fill="{NAVY}"/>' + mark_strokes("gradient", GOLD, gid=gid)
    return f'<g transform="translate({r2(x)} {r2(y)}) scale({r2(s)})">{inner}</g>'


def _svg(w, h, title, body):
    w = r2(w)
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" width="{w}" height="{h}" role="img" '
            f'aria-label="{title}"><title>{title}</title>{body}</svg>\n')


def social_card(fonts):
    bold, semi, med = fonts
    w, h = 1200, 630
    name, w1 = bold.run("Al Fattah", 88, 0, 0, WHITE, -0.015)
    erp, w2 = semi.run("ERP", 88, 0, 0, MINT, 0.02)
    tw = w1 + 24 + w2
    name, _ = bold.run("Al Fattah", 88, (w - tw) / 2, 400, WHITE, -0.015)
    erp, _ = semi.run("ERP", 88, (w - tw) / 2 + w1 + 24, 400, MINT, 0.02)
    tag, w3 = med.run(TAGLINE, 34, 0, 0, "#C9D4E2")
    tag, _ = med.run(TAGLINE, 34, (w - w3) / 2, 470, "#C9D4E2")
    bg = (f'<defs><radialGradient id="glow" cx="0.5" cy="0.32" r="0.7"><stop offset="0" stop-color="#16314A"/>'
          f'<stop offset="1" stop-color="{NAVY}"/></radialGradient></defs><rect width="{w}" height="{h}" fill="url(#glow)"/>'
          f'<rect x="0" y="{h - 8}" width="{w}" height="8" fill="{EMERALD}"/>'
          f'<rect x="{w / 2 - 60}" y="{h - 8}" width="120" height="8" fill="{GOLD}"/>')
    mark = _inline_mark("tile", (w - 168) / 2, 120, 168)
    return _svg(w, h, "Al Fattah ERP", bg + mark + name + erp + tag)


# --------------------------------------------------------------------------- output
def png(svg_text, path, width, height=None):
    path.parent.mkdir(parents=True, exist_ok=True)
    cairosvg.svg2png(bytestring=svg_text.encode(), write_to=str(path), output_width=width,
                     output_height=height)


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    inter = pathlib.Path(sys.argv[1])
    ttf = inter / "extras" / "ttf"
    fonts = (Outliner(ttf / "InterDisplay-Bold.ttf"), Outliner(ttf / "InterDisplay-SemiBold.ttf"),
             Outliner(ttf / "Inter-Medium.ttf"))

    logo, pngd, fav, fontd = OUT / "logo", OUT / "png", OUT / "favicon", OUT / "fonts"
    for d in (logo, pngd, fav, fontd):
        d.mkdir(parents=True, exist_ok=True)

    files = {}
    for v in ("tile", "tile-small", "tile-light", "plain", "mono-white", "mono-navy", "maskable"):
        files[f"af-mark-{v}.svg"] = mark_svg(v)
    for kind in ("horizontal", "stacked", "wordmark"):
        for theme in ("dark", "light"):
            files[f"af-logo-{kind}-{theme}.svg"] = lockup(kind, theme, fonts)
    files["af-social-card.svg"] = social_card(fonts)
    for name, text in files.items():
        (logo / name).write_text(text)

    # rasters
    png(files["af-mark-tile.svg"], pngd / "af-mark-512.png", 512)
    png(files["af-mark-tile.svg"], pngd / "af-mark-256.png", 256)
    png(files["af-mark-tile.svg"], pngd / "af-mark-email-96.png", 96)
    png(files["af-logo-horizontal-dark.svg"], pngd / "af-logo-horizontal-dark.png", 1200)
    png(files["af-logo-horizontal-light.svg"], pngd / "af-logo-horizontal-light.png", 1200)
    png(files["af-logo-stacked-dark.svg"], pngd / "af-logo-stacked-dark.png", 900)
    png(files["af-logo-stacked-light.svg"], pngd / "af-logo-stacked-light.png", 900)
    png(files["af-logo-horizontal-light.svg"], pngd / "af-logo-email-480.png", 480)
    png(files["af-social-card.svg"], pngd / "af-social-card-1200x630.png", 1200, 630)

    # favicons and app icons
    (fav / "favicon.svg").write_text(files["af-mark-tile.svg"])
    png(files["af-mark-tile.svg"], fav / "apple-touch-icon.png", 180)
    png(files["af-mark-tile.svg"], fav / "icon-192.png", 192)
    png(files["af-mark-tile.svg"], fav / "icon-512.png", 512)
    png(files["af-mark-maskable.svg"], fav / "icon-maskable-512.png", 512)
    imgs = []
    for sz in (16, 32, 48):
        b = io.BytesIO()
        src = files["af-mark-tile-small.svg"] if sz <= 32 else files["af-mark-tile.svg"]
        cairosvg.svg2png(bytestring=src.encode(), write_to=b, output_width=sz, output_height=sz)
        imgs.append(Image.open(io.BytesIO(b.getvalue())).convert("RGBA"))
    imgs[-1].save(fav / "favicon.ico", sizes=[(16, 16), (32, 32), (48, 48)], append_images=imgs[:-1])
    (fav / "site.webmanifest").write_text(json.dumps({
        "name": "Al Fattah ERP", "short_name": "Al Fattah", "theme_color": NAVY, "background_color": CLOUD,
        "display": "standalone",
        "icons": [{"src": "icon-192.png", "sizes": "192x192", "type": "image/png"},
                  {"src": "icon-512.png", "sizes": "512x512", "type": "image/png"},
                  {"src": "icon-maskable-512.png", "sizes": "512x512", "type": "image/png", "purpose": "maskable"}]},
        indent=2) + "\n")

    # self-hosted font (no third-party font CDN at runtime)
    shutil.copy(inter / "web" / "InterVariable.woff2", fontd / "InterVariable.woff2")
    shutil.copy(inter / "LICENSE.txt", fontd / "Inter-LICENSE.txt")

    (OUT / "tokens.json").write_text(json.dumps(TOKENS, indent=2) + "\n")
    print("brand kit written to", OUT.relative_to(ROOT), "-", len(files), "SVG files")


if __name__ == "__main__":
    main()
