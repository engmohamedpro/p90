#!/usr/bin/env python3
"""Bake the glyph atlas the kit shader prints shirt numbers, names and sponsor text from.

8 x 5 cells of 96 x 128 px, red channel = coverage, white-on-black:
  cells 0-9 digits, 10-35 A-Z, 36 '.', 37 '-', 38 apostrophe, 39 space (blank).
Font: Poppins Bold (SIL Open Font License 1.1).

    python3 tools/kit_assets/make_kit_assets.py
"""
import os

from PIL import Image, ImageDraw, ImageFont

REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
FONT = "/usr/share/fonts/truetype/google-fonts/Poppins-Bold.ttf"
CHARS = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ.-' "
CW, CH, COLS, ROWS = 96, 128, 8, 5


def main():
    font = ImageFont.truetype(FONT, 118)
    atlas = Image.new("RGB", (CW * COLS, CH * ROWS), (0, 0, 0))
    d = ImageDraw.Draw(atlas)
    # cap height shared by every glyph so a name never wobbles
    top, bottom = font.getbbox("H")[1], font.getbbox("H")[3]
    for i, ch in enumerate(CHARS):
        if ch == " ":
            continue
        l, t, r, b = font.getbbox(ch)
        w = r - l
        scale = 1.0
        if w > CW - 8:
            scale = (CW - 8) / w
        glyph = Image.new("L", (CW * 2, CH * 2), 0)
        ImageDraw.Draw(glyph).text((CW // 2 - l, 8 - top), ch, font=font, fill=255)
        bbox = glyph.getbbox()
        if bbox:
            g = glyph.crop(bbox)
            if scale < 1.0:
                g = g.resize((max(1, int(g.width * scale)), g.height))
            cx, cy = (i % COLS) * CW, (i // COLS) * CH
            base = cy + 10 + (font.getbbox("H")[3] - font.getbbox("H")[1]) - g.height if ch in ",.'" else cy + 10
            if ch == "'":
                base = cy + 10
            elif ch == "-":
                base = cy + 10 + (bottom - top) // 2 - g.height // 2
            elif ch == ".":
                base = cy + 10 + (bottom - top) - g.height
            atlas.paste((255, 255, 255), (cx + (CW - g.width) // 2, base), g)
    out = os.path.join(REPO, "textures", "kit_glyphs.png")
    atlas.save(out)
    print("WROTE", os.path.relpath(out, REPO), atlas.size)


if __name__ == "__main__":
    main()
