#!/usr/bin/env python3
"""Moves Lucide's glyphs down so icons sit centred on Inter's text.

Lucide draws every icon around the middle of a 1000-unit em (y = 500). Merged
into Inter at the same pixel height (gui/theme.goose), that middle lands 2.9 px
above the middle of Inter's capitals at the UI's 12 px text, so every icon
looked high. Inter's capitals reach 1490 of its 2478-unit line (ascent minus
descent); the icon middle belongs at half of that, in Lucide's units:
745 * 1000 / 2478 = 300.65, so the outlines move down 500 - 300.65 = 199
units. The line metrics stay as they are, so the icons keep their size.

Run on an unmodified lucide.ttf (lucide-static), with fontTools installed:
    python3 tools/fonts/center_lucide.py lucide.ttf gui/fonts/lucide.ttf
"""
import sys

from fontTools.ttLib import TTFont

SHIFT = round(500 - (1490 / 2) * 1000 / 2478)


def main(src, dst):
    font = TTFont(src)
    glyf = font["glyf"]
    for name in font.getGlyphOrder():
        glyph = glyf[name]
        if glyph.isComposite():
            continue  # its components move with their own glyphs
        if glyph.numberOfContours > 0:
            glyph.coordinates.translate((0, -SHIFT))
    font.save(dst)  # recalculates the glyph boxes
    print(f"moved {len(font.getGlyphOrder())} glyphs down {SHIFT} units -> {dst}")


if __name__ == "__main__":
    main(*sys.argv[1:3])
