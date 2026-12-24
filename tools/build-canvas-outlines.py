"""Build the small, data-only fonts used by Canvas presentations.

Maintainer tool. See doom/fonts/open-sans/NOTICE and doom/fonts/mono/NOTICE.
Uses fontTools on the Debian fonts-open-sans and fonts-liberation packages.
"""

import gzip
import json
from pathlib import Path
import sys

from fontTools.pens.basePen import BasePen
from fontTools.ttLib import TTFont


DEST = Path(__file__).resolve().parents[1] / "doom/fonts"
EXTRA = set(map(ord, "–—‘’“”•…€−×÷→←↑↓↔≥≤≠±≈∑∞★✓☐☑‰™"))


class Outline(BasePen):
    """Resolve component glyphs and implied off-curve points at build time."""

    def __init__(self, glyphs, ascent):
        super().__init__(glyphs)
        self.ascent = ascent
        self.contours = []

    def point(self, xy):
        return [round(xy[0]), self.ascent - round(xy[1])]

    def _moveTo(self, xy):
        self.contours.append([self.point(xy)])

    def _lineTo(self, xy):
        self.contours[-1].append(self.point(xy))

    def _qCurveToOne(self, control, xy):
        self.contours[-1].append(self.point(control) + self.point(xy))


def build(path, out):
    """Save [em, height, [[code point, advance, contours], ...]]."""
    with TTFont(path) as font:
        glyphs = font.getGlyphSet()
        ascent = font["hhea"].ascent
        rows = []
        for code, name in sorted(font.getBestCmap().items()):
            if not (32 <= code < 127 or 160 <= code <= 0x24F
                    or 0x370 <= code <= 0x4FF or code in EXTRA):
                continue
            glyph = glyphs[name]
            pen = Outline(glyphs, ascent)
            glyph.draw(pen)
            rows.append([code, glyph.width, pen.contours])
        data = [font["head"].unitsPerEm, ascent - font["hhea"].descent, rows]
    encoded = json.dumps(data, separators=(",", ":")).encode("ascii")
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(gzip.compress(encoded, compresslevel=9, mtime=0))


if __name__ == "__main__":
    base = Path(sys.argv[1] if len(sys.argv) > 1 else "/usr/share/fonts/truetype")
    for weight in ("Regular", "Bold"):
        build(base / "open-sans" / f"OpenSans-{weight}.ttf",
              DEST / "open-sans" / f"{weight.lower()}.json.gz")
    build(base / "liberation/LiberationMono-Regular.ttf", DEST / "mono/regular.json.gz")
