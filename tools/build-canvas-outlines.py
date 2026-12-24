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


def symbols():
    """Original diagram marks on a 100-unit grid for missing glyphs."""
    tip = [(74, 44), (54, 24), (62, 16), (96, 50), (62, 84), (54, 76), (74, 56)]
    arrow = [(4, 44)] + tip + [(4, 56)]
    for char in "→↓←↑":
        yield char, [arrow]
        arrow = [(100 - y, x) for x, y in arrow]
    yield "↔", [tip + [(100 - x, 100 - y) for x, y in tip]]
    check = [(5, 53), (16, 42), (38, 64), (84, 13), (95, 24), (39, 86)]
    yield "✓", [check]
    square = [[(n, n), (100 - n, n), (100 - n, 100 - n), (n, 100 - n)]
              for n in (5, 14)]
    yield "☐", square
    yield "☑", square + [[(19 + x * .62, 19 + y * .62) for x, y in check]]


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
        em, height = font["head"].unitsPerEm, ascent - font["hhea"].descent
        advance = font["hmtx"]["space"][0] if font["post"].isFixedPitch else em
        existing = {row[0] for row in rows}
        for char, contours in symbols():
            if ord(char) not in existing:
                paths = [[[round(x * advance / 100), round(height / 2 + (y - 50) * advance / 100)]
                          for x, y in contour] for contour in contours]
                rows.append([ord(char), advance, paths])
        data = [em, height, sorted(rows)]
    encoded = json.dumps(data, separators=(",", ":")).encode("ascii")
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(gzip.compress(encoded, compresslevel=9, mtime=0))


if __name__ == "__main__":
    base = Path(sys.argv[1] if len(sys.argv) > 1 else "/usr/share/fonts/truetype")
    for weight in ("Regular", "Bold"):
        build(base / "open-sans" / f"OpenSans-{weight}.ttf",
              DEST / "open-sans" / f"{weight.lower()}.json.gz")
    build(base / "liberation/LiberationMono-Regular.ttf", DEST / "mono/regular.json.gz")
