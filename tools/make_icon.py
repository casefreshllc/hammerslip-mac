"""Draws HammerSlip's app icon (packaging/AppIcon.icns) in the style of current macOS icons:
a dark rounded-square tile on Apple's icon grid, with a glowing honey-colored label printer.

    pip install cairocffi pillow
    python3 tools/make_icon.py
"""
import math
import sys
from pathlib import Path

import cairocffi as cairo
from PIL import Image, ImageFilter

S = 1024
ROOT = Path(__file__).resolve().parent.parent


def hexrgb(h, a=1.0):
    h = h.lstrip("#")
    return tuple(int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)) + (a,)


def squircle(ctx, x, y, w, h, n=5.0, steps=720):
    """Apple's icon shape (a superellipse), x,y = top-left."""
    cx, cy, a, b = x + w / 2, y + h / 2, w / 2, h / 2
    for i in range(steps + 1):
        t = 2 * math.pi * i / steps
        c, s = math.cos(t), math.sin(t)
        px = cx + a * math.copysign(abs(c) ** (2 / n), c)
        py = cy + b * math.copysign(abs(s) ** (2 / n), s)
        ctx.line_to(px, py) if i else ctx.move_to(px, py)
    ctx.close_path()


def rrect(ctx, x, y, w, h, r):
    ctx.new_sub_path()
    ctx.arc(x + w - r, y + r, r, -math.pi / 2, 0)
    ctx.arc(x + w - r, y + h - r, r, 0, math.pi / 2)
    ctx.arc(x + r, y + h - r, r, math.pi / 2, math.pi)
    ctx.arc(x + r, y + r, r, math.pi, 3 * math.pi / 2)
    ctx.close_path()


def lin(x0, y0, x1, y1, stops):
    g = cairo.LinearGradient(x0, y0, x1, y1)
    for off, col in stops:
        g.add_color_stop_rgba(off, *col)
    return g


def surface_to_pil(surf):
    w, h = surf.get_width(), surf.get_height()
    im = Image.frombuffer("RGBA", (w, h), bytes(surf.get_data()), "raw", "BGRa", surf.get_stride(), 1)
    return im.copy()


GLYPH_SCALE = 1.12      # the printer drawing, a little bigger, centered on the tile


def layer(draw, glyph=False):
    surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, S, S)
    ctx = cairo.Context(surf)
    ctx.set_antialias(cairo.ANTIALIAS_BEST)
    if glyph:
        ctx.translate(512, 512)
        ctx.scale(GLYPH_SCALE, GLYPH_SCALE)
        ctx.translate(-512, -513)
    draw(ctx)
    return surface_to_pil(surf)


# Apple's macOS icon grid: an 824 x 824 tile centered in 1024, with room for the shadow.
TX, TY, TW = 100, 100, 824


def tile_shadow(ctx):
    squircle(ctx, TX, TY + 12, TW, TW)
    ctx.set_source_rgba(0, 0, 0, 0.45)
    ctx.fill()


def tile(ctx):
    squircle(ctx, TX, TY, TW, TW)
    ctx.set_source(lin(0, TY, 0, TY + TW, [(0, hexrgb("323236")), (0.5, hexrgb("1f1f22")), (1, hexrgb("141416"))]))
    ctx.fill_preserve()
    # thin glassy rim: bright at the top, fading out
    ctx.set_line_width(5)
    ctx.set_source(lin(0, TY, 0, TY + TW, [(0, hexrgb("ffffff", 0.30)), (0.35, hexrgb("ffffff", 0.07)),
                                           (1, hexrgb("ffffff", 0.03))]))
    ctx.clip_preserve()
    ctx.stroke()
    ctx.reset_clip()
    # soft sheen on the upper half
    squircle(ctx, TX, TY, TW, TW)
    ctx.clip()
    ctx.set_source(cairo.RadialGradient(512, 60, 0, 512, 60, 640))
    g = ctx.get_source()
    g.add_color_stop_rgba(0, 1, 1, 1, 0.10)
    g.add_color_stop_rgba(1, 1, 1, 1, 0.0)
    ctx.paint()


# The printer glyph
PX, PY, PW, PH, PR = 262, 528, 500, 236, 72          # printer body
LX, LY, LW, LH = 352, 262, 320, 330                  # label coming out of it


def glow(ctx):
    rrect(ctx, PX + 20, PY + 30, PW - 40, PH - 20, PR)
    ctx.set_source_rgba(*hexrgb("ffb21f", 0.55))
    ctx.fill()


def label(ctx):
    rrect(ctx, LX, LY, LW, LH, 30)
    ctx.set_source(lin(0, LY, 0, LY + LH, [(0, hexrgb("ffffff")), (1, hexrgb("e9e9ee"))]))
    ctx.fill()
    # "@buyer" line and two item lines
    rrect(ctx, LX + 48, LY + 70, LW - 96, 44, 22)
    ctx.set_source_rgba(*hexrgb("1d1d22"))
    ctx.fill()
    for i, w in enumerate((LW - 140, LW - 190)):
        rrect(ctx, LX + (LW - w) / 2, LY + 150 + i * 50, w, 22, 11)
        ctx.set_source_rgba(*hexrgb("f3a712", 0.85))
        ctx.fill()


def printer(ctx):
    rrect(ctx, PX, PY, PW, PH, PR)
    ctx.set_source(lin(0, PY, 0, PY + PH, [(0, hexrgb("ffd45c")), (0.5, hexrgb("fbb928")), (1, hexrgb("ef9a0b"))]))
    ctx.fill_preserve()
    ctx.set_line_width(4)
    ctx.set_source(lin(0, PY, 0, PY + PH, [(0, hexrgb("fff2c4", 0.9)), (0.3, hexrgb("ffffff", 0.0))]))
    ctx.stroke()
    # paper slot
    rrect(ctx, PX + 64, PY + 52, PW - 128, 30, 15)
    ctx.set_source_rgba(*hexrgb("3a2400", 0.85))
    ctx.fill()
    # status light
    ctx.arc(PX + PW - 82, PY + PH - 66, 22, 0, 2 * math.pi)
    ctx.set_source_rgba(*hexrgb("2fd27a"))
    ctx.fill()
    ctx.arc(PX + PW - 82, PY + PH - 66, 22, 0, 2 * math.pi)
    ctx.set_source_rgba(1, 1, 1, 0.0)
    ctx.fill()


def build():
    out = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    out.alpha_composite(layer(tile_shadow).filter(ImageFilter.GaussianBlur(18)))
    out.alpha_composite(layer(tile))
    # the label sits behind the printer; its bottom is hidden in the slot
    lab = layer(label, True)
    cut = Image.new("L", (S, S), 255)
    cut.paste(0, (0, round(512 + (PY + 66 - 513) * GLYPH_SCALE), S, S))
    lab.putalpha(Image.composite(lab.getchannel("A"), Image.new("L", (S, S), 0), cut))
    out.alpha_composite(layer(glow, True).filter(ImageFilter.GaussianBlur(40)))
    out.alpha_composite(lab)
    out.alpha_composite(layer(printer, True))
    return out


if __name__ == "__main__":
    icon = build()
    png = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "packaging" / "AppIcon.png"
    icon.save(png)
    icon.save(ROOT / "packaging" / "AppIcon.icns",
              append_images=[icon.resize((s, s), Image.LANCZOS) for s in (16, 32, 64, 128, 256, 512)])
    print("wrote", png, "and packaging/AppIcon.icns")
