"""Synthetic presentations for both isolated unit and live Doom tests."""
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch
from zipfile import ZipFile
import zlib

TOOLS = Path(__file__).resolve().parents[1] / "tools"
sys.dont_write_bytecode = True
sys.path.insert(0, str(TOOLS))
import slide_library as library
import slide_pictures as pictures
import slide_powerpoint as powerpoint
import slide_render as render

REL = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
PKG = "http://schemas.openxmlformats.org/package/2006"
PRESENTATION = "http://schemas.openxmlformats.org/presentationml/2006/main"
DRAWING = "http://schemas.openxmlformats.org/drawingml/2006/main"
OFFICE = "application/vnd.openxmlformats-officedocument.presentationml"


def chart_png(width=480, height=270):
    """A tiny synthetic bar chart. Use the same bytes in Emacs and the reader."""
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    raw = b"".join(b"\0" + b"\x12\x27\x39" * 24 +
                   b"\x49\xcf\xb4" * span + b"\x12\x27\x39" * (456 - span)
                   for span in (0, 210, 0, 410, 0, 305, 0, 130, 0) for _ in range(30))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


def presentation(path, *, hidden=False, media=False, active=False, target="slides/slide1.xml",
                 picture=None, picture_target="../media/plot.png", crop="", hidden_picture=False,
                 overlay=""):
    """Create a synthetic OOXML deck for both the reader and real Impress."""
    path.parent.mkdir(exist_ok=True, parents=True)
    with ZipFile(path, "w") as deck:
        pages = "".join(f'<Override PartName="/ppt/slides/slide{i}.xml" '
                        f'ContentType="{OFFICE}.slide+xml"/>' for i in (1, 2, 3))
        deck.writestr("[Content_Types].xml", f"""
            <Types xmlns="{PKG}/content-types">
              <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
              <Default Extension="xml" ContentType="application/xml"/>
              <Default Extension="png" ContentType="image/png"/>
              <Override PartName="/ppt/presentation.xml" ContentType="{OFFICE}.presentation.main+xml"/>
              {pages}
            </Types>""")
        deck.writestr("_rels/.rels", f"""
            <Relationships xmlns="{PKG}/relationships"><Relationship Id="rId1"
              Target="ppt/presentation.xml" Type="{REL}/officeDocument"/></Relationships>""")
        deck.writestr("ppt/presentation.xml", f"""
            <p:presentation xmlns:p="{PRESENTATION}" xmlns:r="{REL}"><p:sldIdLst>
              <p:sldId id="256" r:id="B"/><p:sldId id="257" r:id="C"/><p:sldId id="258" r:id="A"/>
            </p:sldIdLst><p:sldSz cx="12192000" cy="6858000"/>
            <p:notesSz cx="6858000" cy="9144000"/></p:presentation>""")
        deck.writestr("ppt/_rels/presentation.xml.rels", f"""
            <Relationships xmlns="{PKG}/relationships">
              <Relationship Id="A" Target="{target}" Type="{REL}/slide"/>
              <Relationship Id="B" Target="/ppt/slides/slide2.xml" Type="{REL}/slide"/>
              <Relationship Id="C" Target="slides/slide3.xml" Type="{REL}/slide"/>
            </Relationships>""")
        if picture is not None:
            deck.writestr("ppt/media/plot.png", picture)
            deck.writestr("ppt/media/unused.png", b"Never extract unrelated media")
        for i, label in enumerate(["Platform", "Station", "Private rehearsal"], start=1):
            show = "0" if hidden or i == 3 else "1"
            art = ""
            if picture is not None:
                dest = picture_target if i != 3 else "../media/private.png"
                deck.writestr(f"ppt/slides/_rels/slide{i}.xml.rels", f"""
                    <Relationships xmlns="{PKG}/relationships">
                      <Relationship Id="Img" Target="{dest}" Type="{REL}/image"/>
                    </Relationships>""")
                if i == 3:
                    deck.writestr("ppt/media/private.png", chart_png())
                art = f"""<p:pic xmlns:r="{REL}">
                  <p:nvPicPr><p:cNvPr name="Chart" id="4" hidden="{int(hidden_picture)}"/>
                    <p:cNvPicPr/><p:nvPr/></p:nvPicPr>
                  <p:blipFill><a:blip r:embed="Img"/>{crop}<a:stretch><a:fillRect/></a:stretch></p:blipFill>
                  <p:spPr><a:xfrm><a:off x="5860000" y="1500000"/>
                    <a:ext cx="5400000" cy="3037500"/></a:xfrm>
                    <a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr></p:pic>"""
            deck.writestr(f"ppt/slides/slide{i}.xml", f"""
                <p:sld xmlns:p="{PRESENTATION}" xmlns:a="{DRAWING}" show="{show}"><p:cSld><p:spTree>
                  <p:sp><p:nvSpPr><p:cNvPr name="Title" id="1"/><p:cNvSpPr/>
                    <p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr>
                    <p:spPr><a:xfrm><a:off x="100000" y="100000"/>
                    <a:ext cx="5000000" cy="1300000"/></a:xfrm></p:spPr>
                    <p:txBody><a:bodyPr/><a:p><a:r><a:t>{label}</a:t></a:r></a:p></p:txBody></p:sp>
                  <p:grpSp><p:sp><p:txBody><a:p><a:r><a:t>Line </a:t></a:r>
                    <a:r><a:t>{i}</a:t></a:r></a:p></p:txBody></p:sp></p:grpSp>
                  <p:sp><p:nvSpPr><p:cNvPr hidden="1"/></p:nvSpPr>
                    <p:txBody><a:p><a:r><a:t>Private shape</a:t></a:r></a:p></p:txBody></p:sp>
                  {art}{overlay}
                </p:spTree></p:cSld></p:sld>""")
        deck.writestr("ppt/notesSlides/notesSlide2.xml", "<p><t>Speaker secret</t></p>")
        if media:
            deck.writestr("ppt/slides/_rels/slide1.xml.rels",
                          '<Relationships><Relationship Id="A" TargetMode="External" '
                          'Type="urn:r/image" Target="https://example.invalid/a"/></Relationships>')
        if active:
            deck.writestr("ppt/vbaProject.bin", "dummy")
    return path


def approval(path):
    stat = path.stat()
    return [stat.st_ino, stat.st_dev, stat.st_size, stat.st_mtime_ns, stat.st_ctime_ns]


class Slides(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.source = self.root / "Café" / "Roadmap.pptx"
        self.output = self.root / "cache"
        self.output.mkdir()

    def test_scan_handles_overlap_symlinks_locks_duplicates_without_deck_reads(self):
        files = [self.source, self.root / "Notes" / "Roadmap.pptx", self.root / "A.PPT",
                 self.root / "b.PPSX", self.root / "b.pps"]
        for path in files + [self.root / "~$A.pptx", self.root / ".hidden" / "B.pptx",
                             self.root / "node_modules" / "C.ppt", self.root / "D.pptm",
                             self.root / ".tmp.pptx", self.root / "README.md"]:
            path.parent.mkdir(exist_ok=True)
            path.write_text("not a real presentation")
        (self.root / "cycle").symlink_to(self.root)
        (self.root / "linked.pptx").symlink_to(self.source)
        with patch("builtins.open", side_effect=AssertionError), \
                patch.object(library.os, "open", wraps=library.os.open) as reads:
            result = library.scan([str(self.root), str(self.source.parent)])
        self.assertEqual([Path(call.args[0]).name for call in reads.call_args_list], ["README.md"])
        self.assertCountEqual([row["path"] for row in result["rows"]], map(str, files))
        self.assertFalse(result["limited"])
        self.assertEqual(result["unavailable"], 0)

    def test_incomplete_scans_are_marked(self):
        self.assertEqual(library.scan([str(self.root / "missing")])["unavailable"], 1)
        presentation(self.source)
        with patch.object(library, "MAX_FILES", 0):
            self.assertTrue(library.scan([str(self.root)])["limited"])

    def test_discovers_mixed_decks_without_collecting_notes_or_source_text(self):
        talks = self.root / "Talks" / "2026" / "Week 4"
        talks.mkdir(parents=True)
        decks = {
            "slides.org": "* Intro\n* Summary\n",
            "Safety.slides.ORG": "* One\n",
            "Project.ORG": "#+TITLE: Example\n* Start\n#+SLIDE_LAYOUT: center\n",
            "Review.org": "#+slides: true\n* Review\nPrivate text",
            "Dev.org": "#+REVEAL_THEME: dark\n* One",
            "Slides.MD": "# Plain\n",
            "Design.slidev.markdown": "# A slide",
            "Planning.md": "\ufeff---\r\ntheme: default\r\n---\r\n# Planning\r\n",
            "Roadmap.markdown": "# Now\n\n---\n\n# Next\n",
            "Intro.md": "---\nworkbenchArt: rail\n---\n# First",
            "Demo.pptx": "Office bytes",
        }
        notes = {
            "Daily.org": "#+TITLE: Meetings\n* TODO Act\n* Another note\n",
            "notes.org": "#+begin_src org\n#+slide_art: rail\n#+end_src",
            "README.md": "# Project\n\n```md\n# Start\n---\n# End\n```",
            "Draft.md": "---\ntitle: Notes\n---\n# Draft\n\n---\n\nParagraph",
            "binary.org": "\0\n#+slides_art: layers",
            "Research.md": "<!--\n# Notes\n---\n# More\n-->",
            "Unfinished.md": "---\ntheme: default\n",
            "Code.md": "````md\n```\n# Example\n---\n# More\n```\n````",
            "document.md": "# One\n## Two\n---\n## Three",
            ".slides.md": "# Ignore", "~$slides.org": "* Ignore",
        }
        for name, body in {**decks, **notes}.items():
            (talks / name).write_text(body, encoding="utf-8")
        (talks / "linked.slides.org").symlink_to(talks / "slides.org")
        result = library.scan([str(self.root), str(talks)])
        self.assertCountEqual([Path(row["path"]).name for row in result["rows"]], decks)
        self.assertNotIn("Private text", json.dumps(result))
        self.assertNotIn("Daily.org", json.dumps(result))
        self.assertIn(str(self.output), result["directories"])  # even empty folders
        self.assertEqual(len(result["directories"]), len(set(result["directories"])))

    def test_finds_slidev_variants_and_lets_the_user_reveal_unmarked_documents(self):
        decks = {
            "Lab.md": "## First\n\n---\n\n## Second",
            "Map.md": "# First\n---\nlayout: two-cols-header\n---\n# Second",
            "Meetup.md": "---\nmarp: true\n---\n# Start",
            "Split.md": "---\nsrc: ./chapters/first.md\n---\n",
            "Demo.md": "---\ncolorSchema: dark\n---\nHello",
            "Talk.slides.pdf": "export",
            "Report.org": "#+REVEAL_ROOT: local\n* Start",
            "Brief.org": "#+SLIDE_BACKGROUND: #112233\n* Start",
        }
        other = {"Personal.org": "* Ordinary document", "Notes.md": "No deck markers",
                 "Pitch.PDF": "pdf", "Page.markdown": "No markers"}
        for name, data in {**decks, **other, "Thumb.jpg": "image"}.items():
            (self.root / name).write_text(data)
        normal = library.scan([str(self.root)])
        self.assertCountEqual([Path(r["path"]).name for r in normal["rows"]], decks)
        with patch.object(library, "probe_text", side_effect=AssertionError):
            all_files = library.scan([str(self.root)], unmarked=True,
                                     known=normal["signature"], probes=normal["probes"])
        self.assertCountEqual([Path(r["path"]).name for r in all_files["rows"]],
                              [*decks, *other])
        self.assertNotIn("Ordinary document", json.dumps(all_files))

    def test_paired_pdfs_appear_once_and_can_still_be_opened_separately(self):
        files = ["Talk.slides.org", "Talk.slides.pdf", "Lab.md", "Lab-export.pdf",
                 "Standalone-export.pdf", "Other.slides.pdf", "Mix.slides.md",
                 "Mix.slides.org", "Mix.slides.pdf"]
        for name in files:
            (self.root / name).write_text("---\ntheme: default\n---\n# Hi")
        normal = library.scan([str(self.root)])
        self.assertCountEqual([Path(r["path"]).name for r in normal["rows"]],
                              set(files) - {"Talk.slides.pdf", "Lab-export.pdf"})
        visible = library.scan([str(self.root)], unmarked=True, known=normal["signature"])
        self.assertCountEqual([Path(r["path"]).name for r in visible["rows"]], files)
        # Even if the only difference is deduplication, switching modes must
        # refresh the list. A modified companion also invalidates the scan.
        (self.root / "Talk.slides.pdf").write_text("newer")
        self.assertFalse(library.scan([str(self.root)], known=normal["signature"]).get("unchanged"))

    def test_hidden_source_clashes_reveal_a_pdf_even_on_a_quiet_scan(self):
        roots = [str(self.root)]
        (self.root / "Talk.pptx").write_bytes(b"PowerPoint")
        pdf = self.root / "Talk-export.pdf"
        pdf.write_bytes(b"Shared")
        old = library.scan(roots)
        self.assertEqual(len(old["rows"]), 1)
        for name in ("Talk.md", "Talk-export.ORG"):
            note = self.root / name
            note.write_text("Ordinary project note")
            for probe in (True, False):
                result = library.scan(roots, known=old["signature"], probe=probe)
                self.assertCountEqual([Path(r["path"]).name for r in result["rows"]],
                                      ["Talk.pptx", pdf.name])
                self.assertNotIn(name, json.dumps(result))
            note.unlink()
            self.assertEqual(len(library.scan(roots, known=result["signature"])["rows"]), 1)

    def test_unrelated_folders_do_not_exhaust_the_pdf_owner_index(self):
        notes = self.root / "notes"
        notes.mkdir()
        for i in range(4):
            (notes / f"{i}.md").write_text("Not a deck")
        (self.root / "Plan.pptx").write_bytes(b"Source")
        (self.root / "Plan-export.pdf").write_bytes(b"Newer")
        with patch.object(library, "MAX_FILES", 3):
            result = library.scan([str(self.root)])
        self.assertFalse(result["limited"])
        self.assertEqual([Path(row["path"]).name for row in result["rows"]], ["Plan.pptx"])

    def test_pdf_freshness_matches_the_renderers_nanosecond_check(self):
        source, pdf = self.root / "Plan.pptx", self.root / "Plan-export.pdf"
        stamp = 1700000000000000000
        for file, modified in ((source, stamp + 1), (pdf, stamp)):
            file.write_bytes(b"Example")
            os.utime(file, ns=(modified, modified))
        if source.stat().st_mtime_ns == pdf.stat().st_mtime_ns:
            self.skipTest("Filesystem cannot distinguish nanoseconds")
        result = library.scan([str(self.root)])
        self.assertCountEqual([Path(row["path"]).name for row in result["rows"]],
                              [source.name, pdf.name])

    def test_probes_skip_offline_files_and_refuse_replacements_before_reading(self):
        source = self.root / "outline.org"
        source.write_text("* Original")
        with patch.object(library.os, "open", side_effect=AssertionError):
            for offline in (SimpleNamespace(st_flags=0x40000000),
                            SimpleNamespace(st_file_attributes=0x1000)):
                self.assertFalse(library.probe_text(source, offline, ".org"))
        original = source.stat()
        replacement = self.root / "replacement.org"
        replacement.write_text("#+slides: true\n* Other")
        replacement.replace(source)
        with patch.object(library.os, "read", side_effect=AssertionError):
            with self.assertRaises(OSError):
                library.probe_text(source, original, ".org")

    def test_own_examples_are_discoverable(self):
        result = library.scan([str(TOOLS.parent / "doom" / "examples")])
        self.assertTrue({"after-hours.org", "pipeline.md"} <=
                        {Path(r["path"]).name for r in result["rows"]})

    def test_metadata_only_skips_all_probes_and_keeps_explicit_decks(self):
        for name in ("slides.md", "Intro.slidev.md", "Talk.slides.org", "deck.ppsx", "ordinary.org"):
            (self.root / name).write_text("#+slides_art: layers")
        with patch.object(library.os, "open", side_effect=AssertionError):
            result = library.scan([str(self.root)], probe=False)
        self.assertCountEqual([Path(row["path"]).name for row in result["rows"]],
                              ["slides.md", "Intro.slidev.md", "Talk.slides.org", "deck.ppsx"])

    def test_automatic_pass_reuses_positive_and_negative_probes_until_saved_or_renamed(self):
        roots = [str(self.root)]
        talk, note = self.root / "Talk.org", self.root / "Note.md"
        talk.write_text("#+slides_art: rail\n* One")
        note.write_text("# One")
        result = library.scan(roots)
        self.assertEqual(len(result["rows"]), 1)
        with patch.object(library.os, "open", side_effect=AssertionError):
            same = library.scan(roots, probes=result["probes"], known=result["signature"])
        self.assertTrue(same["unchanged"])
        self.assertNotIn("rows", same)
        self.assertNotIn("probes", same)
        note.write_text("# One\n---\n# Two")
        talk.write_text("* A normal note")
        changed = library.scan(roots, probes=result["probes"], known=result["signature"])
        self.assertEqual([row["path"] for row in changed["rows"]], [str(note)])
        note.rename(self.root / "New.md")
        renamed = library.scan(roots, probes=changed["probes"], known=changed["signature"])
        self.assertEqual([row["path"] for row in renamed["rows"]], [str(self.root / "New.md")])
        (self.root / "New.md").unlink()
        self.assertEqual(library.scan(roots, known=renamed["signature"])["rows"], [])

    def test_probe_and_watch_budgets_do_not_limit_recursion_or_read_the_tail(self):
        root = self.root / "deep" / "nested"
        root.mkdir(parents=True)
        (root / "notes.org").write_bytes(b"a" * library.PREFIX_BYTES + b"\n#+slides_art: rail\n")
        (root / "Talk.pptx").touch()
        with patch.object(library, "MAX_DIRECTORIES", 1), \
                patch.object(library.os, "read", wraps=library.os.read) as read:
            result = library.scan([str(self.root)])
        read.assert_called_once_with(unittest.mock.ANY, library.PREFIX_BYTES)
        self.assertEqual(result["directories"], [str(self.root)])
        self.assertEqual(len(result["rows"]), 1)
        self.assertTrue(result["rows"][0]["path"].endswith("Talk.pptx"))

    def test_text_respects_order_and_visibility_with_no_external_tools(self):
        presentation(self.source)
        with patch.object(powerpoint, "render", side_effect=AssertionError):
            reader = powerpoint.prepare(self.source, self.output, False)
        self.assertEqual(reader["slides"], [{"title": "Station", "body": "Line 2"},
                                           {"title": "Platform", "body": "Line 1"}])
        self.assertEqual(list(self.output.iterdir()), [])

    def test_preserves_only_unmodified_literal_powerpoint_backgrounds(self):
        for attributes, expected in [('val="004A4F"/>', "#004A4F"),
                                     ('val="BAD"/>', None),
                                     ('val="FFFFFF"><a:alpha val="50000"/></a:srgbClr>', None)]:
            slide = powerpoint.ET.fromstring(f"""
              <p:sld xmlns:p="{PRESENTATION}" xmlns:a="{DRAWING}"><p:cSld>
                <p:bg><p:bgPr><a:solidFill><a:srgbClr {attributes}</a:solidFill></p:bgPr></p:bg>
                <p:spTree/>
              </p:cSld></p:sld>""")
            self.assertEqual(powerpoint.slide_text(slide, 1).get("background"), expected)

    def test_graphics_preference_alone_never_starts_office(self):
        presentation(self.source)
        with patch.object(powerpoint, "render", side_effect=AssertionError):
            self.assertEqual(powerpoint.prepare(self.source, self.output, True)["fallback"], "trust")
            for ext in (".ppt", ".pps"):
                legacy = self.source.with_suffix(ext)
                legacy.write_bytes(bytes.fromhex("d0cf11e0a1b11ae1"))
                with self.assertRaisesRegex(powerpoint.DeckError, "trust"):
                    powerpoint.prepare(legacy, self.output, True)

    def test_preview_keeps_positioned_text_and_bars_without_office(self):
        bounds = powerpoint.ET.fromstring('<size cx="12192000" cy="6858000"/>')
        shape = """<sp><spPr>
            <xfrm><off x="952500" y="476250"/><ext cx="3810000" cy="952500"/></xfrm>
            <prstGeom prst="rect"/><solidFill><srgbClr val="215057"/></solidFill></spPr>
            <txBody><p><pPr><defRPr sz="3600" b="1">
            <solidFill><srgbClr val="BCE575"/></solidFill></defRPr></pPr>
            <r><t>72%</t></r></p></txBody></sp>"""
        bar = """<sp><spPr><xfrm><off x="5715000" y="952500"/>
            <ext cx="476250" cy="1905000"/></xfrm><prstGeom prst="rect"/>
            <solidFill><srgbClr val="68D1C1"/></solidFill></spPr></sp>"""
        hidden = '<sp><nvSpPr><cNvPr hidden="1"/></nvSpPr><txBody><p><t>secret</t></p></txBody></sp>'

        def page(shapes, preview=True):
            slide = powerpoint.ET.fromstring(f"<sld><cSld><spTree>{shapes}</spTree></cSld></sld>")
            return powerpoint.slide_text(slide, 1, self.fail if preview else None, bounds)

        result = page(shape + hidden + bar)
        self.assertNotIn("secret", repr(result))
        label, block = result["drawing"]
        self.assertEqual((label["box"], label["size"], label["bold"]), ([100, 50, 400, 100], 48, True))
        self.assertEqual((label["text"], label["ink"]), ("72%", "#BCE575"))
        self.assertEqual((block["box"], block["fill"]), ([600, 100, 50, 200], "#68D1C1"))
        section = (shape.replace("72%", "Summary").replace("3600", "1500") +
                   shape.replace("72%", "Capacity").replace('y="476250"', 'y="1905000"'))
        heading = page(section)
        self.assertEqual((heading["title"], heading["body"]), ("Capacity", "Summary"))
        # The saved PDF, Office and text-only paths all request just the outline.
        self.assertEqual(page(section, preview=False), {"title": "Capacity", "body": "Summary"})
        for unsupported in (bar.replace("<xfrm>", '<xfrm rot="60000">'),
                            bar.replace("68D1C1", "invalid"), bar * 100, "<grpSp/>"):
            partial = page(shape + unsupported)
            self.assertNotIn("drawing", partial)
            self.assertEqual(partial["title"], "72%")

    def test_cover_keeps_subtitle_and_source_aspect(self):
        slide = powerpoint.ET.fromstring("""<sld><cSld><spTree>
            <sp><nvSpPr><nvPr><ph type="ctrTitle"/></nvPr></nvSpPr><p><t>Service</t></p></sp>
            <sp><nvSpPr><nvPr><ph type="subTitle"/></nvPr></nvSpPr><p><t>June</t></p></sp>
            </spTree></cSld></sld>""")
        size = powerpoint.ET.fromstring('<size cx="9144000" cy="6858000"/>')
        result = powerpoint.slide_text(slide, 1, self.fail, size)
        self.assertEqual((result["layout"], result["pageHeight"], result["body"]), ("cover", 960, "June"))
        self.assertNotIn("drawing", result)
        size.set("cx", "0")
        self.assertNotIn("pageHeight", powerpoint.slide_text(slide, 1, self.fail, size))

    def test_embedded_preview_uses_only_visible_slide_pictures_without_office(self):
        png = chart_png()
        presentation(self.source, picture=png)
        with patch.object(powerpoint, "render", side_effect=AssertionError):
            deck = powerpoint.prepare(self.source, self.output, True, pictures=True)
        self.assertEqual(deck["fallback"], "trust")
        self.assertEqual([s["body"] for s in deck["slides"]], ["Line 2", "Line 1"])
        self.assertEqual([s["pictures"] for s in deck["slides"]], [["art-1.png"], ["art-1.png"]])
        self.assertEqual(list(self.output.iterdir()), [self.output / "art-1.png"])
        self.assertEqual((self.output / "art-1.png").read_bytes(), png)

    def test_unsupported_pictures_cannot_escape_or_replace_text(self):
        for options in [dict(picture=b"<svg/>"), dict(picture=chart_png()[:-8]),
                        dict(picture=chart_png(40000, 40000)),
                        dict(crop='<a:srcRect l="1000"/>'), dict(hidden_picture=True),
                        dict(picture_target="../media/missing.jpeg"),
                        dict(overlay="<p:grpSp/>"),
                        dict(overlay='<p:sp><p:spPr><a:xfrm><a:off x="6000000" y="1600000"/>'
                                     '<a:ext cx="700000" cy="200000"/></a:xfrm></p:spPr></p:sp>'),
                        dict(picture_target="../../ppt/media/plot.png"),
                        dict(picture_target="https://example.invalid/plot.png"),
                        dict(picture_target="file:///tmp/plot.png")]:
            with self.subTest(options=list(options)):
                presentation(self.source, **dict({"picture": chart_png()}, **options))
                deck = powerpoint.prepare(self.source, self.output, True, pictures=True)
                self.assertFalse(any(s.get("pictures") for s in deck["slides"]))
                self.assertEqual(deck["slides"][0]["body"], "Line 2")
                self.assertEqual(list(self.output.iterdir()), [])

    def test_picture_only_page_and_missing_art_have_distinct_results(self):
        slide = powerpoint.ET.fromstring("<sld><cSld><spTree><pic/></spTree></cSld></sld>")
        first = powerpoint.slide_text(slide, 1, lambda *_: "art-1.png")
        self.assertTrue(first["pictureOnly"])
        self.assertEqual(first["pictures"], ["art-1.png"])
        self.assertNotIn("visualsOmitted", first)
        self.assertTrue(powerpoint.slide_text(slide, 1, lambda *_: None)["visualsOmitted"])

    def test_native_chart_and_background_need_layout_but_text_table_does_not(self):
        def preview(shape="", background="", pictures=True):
            slide = powerpoint.ET.fromstring(f"""
              <sld><cSld>{background}<spTree>
                <sp><txBody><p><t>Journey times</t></p></txBody></sp>
                {shape}
              </spTree></cSld></sld>""")
            return powerpoint.slide_text(slide, 1, self.fail if pictures else None)

        chart = "<graphicFrame><graphic><graphicData><chart/></graphicData></graphic></graphicFrame>"
        for result in [preview(chart), preview("<sp><spPr><blipFill/></spPr></sp>"),
                       preview(background="<bg><bgPr><blipFill/></bgPr></bg>")]:
            self.assertEqual(result["title"], "Journey times")
            self.assertTrue(result["visualsOmitted"])
        self.assertNotIn("visualsOmitted", preview(chart, pictures=False))
        table = preview(chart.replace("<chart/>", "<tbl><tr><tc><p><t>45</t></p></tc></tr></tbl>"))
        self.assertNotIn("visualsOmitted", table)
        self.assertEqual(table["body"], "45")

    def test_office_tables_keep_rows_and_do_not_promote_the_first_cell_to_title(self):
        table = """<graphicFrame><graphic><graphicData><tbl><tblPr firstRow="1"/>
            <tr><tc><p><t>Route</t></p></tc><tc><p><t>Departure</t></p></tc></tr>
            <tr><tc><p><t>North</t></p></tc><tc><p><t>05:20</t></p></tc></tr>
            <tr><tc><p><t>West</t></p></tc><tc/></tr>
            </tbl></graphicData></graphic></graphicFrame>"""

        def preview(content):
            slide = powerpoint.ET.fromstring(f"<sld><cSld><spTree>{content}</spTree></cSld></sld>")
            return powerpoint.slide_text(slide, 3, self.fail)

        page = preview(table)
        self.assertEqual(page["title"], "Slide 3")
        self.assertEqual(page["body"], "Route\tDeparture\nNorth\t05:20\nWest\t")
        self.assertEqual(page["table"], "header")
        self.assertEqual(preview(table.replace('firstRow="1"', ""))["table"], "plain")
        mixed = preview("<sp><p><t>Plan</t></p><p><t>Note</t></p></sp>" + table)
        self.assertNotIn("table", mixed)
        self.assertIn("Note\nRoute\tDeparture", mixed["body"])
        self.assertNotIn("table", preview(table.replace("<tc/>", '<tc hMerge="1"/>')))
        self.assertNotIn("table", preview(table.replace("<tc/>", "")))
        self.assertNotIn("North", repr(preview(table.replace(
            "<graphic>", '<nvGraphicFramePr><cNvPr hidden="1"/></nvGraphicFramePr><graphic>'))))

    def test_only_preview_complete_visible_local_chart_values(self):
        self.source.parent.mkdir()
        chart = """<chartSpace><chart><plotArea><barChart><barDir val="col"/>
            <grouping val="clustered"/><ser><tx><v>Entries</v></tx>
            <cat><strRef><f>private sheet</f><strCache><ptCount val="2"/>
            <pt idx="1"><v>May</v></pt><pt idx="0"><v>April</v></pt></strCache></strRef></cat>
            <val><numRef><f>private values</f><numCache><formatCode>General</formatCode>
            <ptCount val="2"/><pt idx="0"><v>2</v></pt><pt idx="1"><v>7</v></pt>
            </numCache></numRef></val></ser></barChart></plotArea></chart></chartSpace>"""

        def preview(data=chart, target="../charts/chart1.xml", overlay="", hidden=False):
            with ZipFile(self.source, "w") as deck:
                deck.writestr("ppt/presentation.xml", f"""<presentation xmlns:r="{REL}">
                  <sldIdLst><sldId r:id="A"/></sldIdLst><sldSz cx="12192000" cy="6858000"/></presentation>""")
                deck.writestr("ppt/_rels/presentation.xml.rels", f"""<Relationships>
                  <Relationship Id="A" Type="{REL}/slide" Target="slides/slide1.xml"/></Relationships>""")
                deck.writestr("ppt/slides/_rels/slide1.xml.rels", f"""<Relationships>
                  <Relationship Id="B" Type="{REL}/chart" Target="{target}"/></Relationships>""")
                deck.writestr("ppt/slides/slide1.xml", f"""<sld xmlns:r="{REL}"><cSld><spTree>
                  <sp><nvSpPr><nvPr><ph type="title"/></nvPr></nvSpPr><p><t>Footfall</t></p></sp>
                  <graphicFrame><nvGraphicFramePr><cNvPr hidden="{int(hidden)}"/></nvGraphicFramePr>
                  <xfrm><off x="0" y="1000000"/><ext cx="8000000" cy="4000000"/></xfrm>
                  <graphic><graphicData><chart r:id="B"/></graphicData></graphic>
                  </graphicFrame>{overlay}</spTree></cSld></sld>""")
                deck.writestr("ppt/charts/chart1.xml", data)
            return powerpoint.prepare(self.source, self.output, pictures=True)["slides"][0]

        with patch.object(powerpoint, "render", side_effect=AssertionError):
            page = preview()
            self.assertEqual(page["chart"]["points"], [["April", "2"], ["May", "7"]])
            self.assertEqual(page["chart"]["name"], "Entries")
            self.assertIn("May", page["body"])
            self.assertNotIn("private", repr(page))
            for rejected in [preview(chart.replace("General", "0%")), preview("bad XML"),
                             preview('<?xml version="1.0" encoding="unsupported"?>' + chart),
                             preview(" " * (192 * 1024) + chart),
                             preview(chart.replace("idx=\"1\"", "idx=\"0\"")),
                             preview(chart.replace("<ser>", "<ser/><ser>")),
                             preview(chart.replace("clustered", "stacked")),
                             preview(target="https://example.invalid/chart1.xml"),
                             preview(target="../notesSlides/notesSlide1.xml"),
                             preview(overlay="<sp/>"), preview(hidden=True)]:
                self.assertEqual(rejected["title"], "Footfall")
                self.assertNotIn("April", repr(rejected))
                self.assertNotIn("chart", rejected)

    def test_jpeg_header_and_total_picture_budget(self):
        # APP0 and a progressive frame, with dimensions in height/width order.
        header = bytes.fromhex("ffd8 ffe0 0004 0000 ffc2 000b 08 00c0 0140 01 011100 ffda 0008 010100003f00 00 ffd9")
        self.assertEqual(pictures.dimensions(header, "jpg"), (320, 192))
        self.assertEqual(pictures.dimensions(header[:-2], "jpeg"), (0, 0))
        with ZipFile(self.root / "images.zip", "w") as archive:
            archive.writestr("ppt/media/file.JPG", header)
            archive.writestr("ppt/media/another.JPG", header)
            store = pictures.Pictures(self.output)
            store.remaining = len(header)
            self.assertEqual(store.copy(archive, "/ppt/media/file.JPG"), "art-1.jpg")
            self.assertEqual(store.copy(archive, "../media/file.JPG"), "art-1.jpg")
            self.assertIsNone(store.copy(archive, "../media/another.JPG"))
            self.assertEqual(store.remaining, 0)

    def test_failed_trusted_upgrade_preserves_local_art_and_body(self):
        presentation(self.source, picture=chart_png())
        with patch.object(powerpoint, "render", side_effect=powerpoint.DeckError("render")):
            deck = powerpoint.prepare(self.source, self.output, True, approval(self.source), True)
        self.assertEqual(deck["fallback"], "render")
        self.assertEqual(deck["slides"][0]["pictures"], ["art-1.png"])
        self.assertEqual(deck["slides"][0]["body"], "Line 2")
        self.assertEqual(list(self.output.iterdir()), [self.output / "art-1.png"])

    def test_picture_reads_require_a_graphical_client(self):
        presentation(self.source, picture=chart_png())
        deck = powerpoint.prepare(self.source, self.output, True)
        self.assertNotIn("pictures", deck["slides"][0])
        self.assertEqual(list(self.output.iterdir()), [])

    def test_only_the_confirmed_revision_can_run_office(self):
        presentation(self.source)
        previous = approval(self.source)
        presentation(self.source.with_name("other.pptx"))
        self.source.with_name("other.pptx").replace(self.source)
        with patch.object(powerpoint, "render", side_effect=AssertionError):
            for grant in (previous, True, "true"):
                with self.assertRaisesRegex(powerpoint.DeckError, "changed"):
                    powerpoint.prepare(self.source, self.output, True, grant)
            self.assertEqual(powerpoint.prepare(self.source, self.output, False,
                                                approval(self.source))["fallback"], "tools")

    def test_external_media_and_active_content_skip_office(self):
        for options in (dict(active=True), dict(media=True)):
            presentation(self.source, **options)
            with patch.object(powerpoint, "render", side_effect=AssertionError):
                self.assertEqual(powerpoint.prepare(self.source, self.output, True,
                                                    approval(self.source))["fallback"], "linked")

    def test_soft_breaks_and_hidden_groups(self):
        slide = powerpoint.ET.fromstring("""
            <sld><cSld><spTree>
              <grpSp><nvGrpSpPr><cNvPr hidden="on"/></nvGrpSpPr>
                <sp><txBody><p><t>Offstage</t></p></txBody></sp>
              </grpSp>
              <sp><txBody><p><t>Next</t><br/><t>stop</t></p></txBody></sp>
            </spTree></cSld></sld>""")
        self.assertEqual(powerpoint.slide_text(slide, 1), {"title": "Next stop", "body": ""})

    def test_declared_entities_are_rejected_before_xml_parsing(self):
        presentation(self.source)
        with ZipFile(self.source, "a") as deck:
            deck.writestr("ppt/_rels/x.rels", '<!DOCTYPE a [<!ENTITY b "word">]><a/>'.encode("utf-16"))
        with self.assertRaisesRegex(powerpoint.DeckError, "invalid"):
            powerpoint.read_package(self.source)

    def test_hidden_only_and_unrelated_targets_are_rejected(self):
        for options, code in ((dict(hidden=True), "hidden"),
                              (dict(target="../ppt/notesSlides/notesSlide2.xml"), "invalid")):
            presentation(self.source, **options)
            with self.assertRaisesRegex(powerpoint.DeckError, code):
                powerpoint.prepare(self.source, self.output, False)

    def test_legacy_without_renderer_explains_optional_dependencies(self):
        old = self.root / "Talk.ppt"
        old.write_bytes(bytes.fromhex("d0cf11e0a1b11ae1"))
        with self.assertRaisesRegex(powerpoint.DeckError, "tools"):
            powerpoint.prepare(old, self.output, False)

    def test_failed_office_and_inconsistent_page_counts_keep_text(self):
        presentation(self.source)
        for result, reason in ((subprocess.TimeoutExpired([], 1), "render"),
                               ((3, self.output / "other.pdf"), "mismatch")):
            with patch.object(powerpoint, "render", side_effect=[result]):
                deck = powerpoint.prepare(self.source, self.output, True, approval(self.source))
                self.assertEqual(deck["fallback"], reason)
                self.assertEqual(len(deck["slides"]), 2)
                self.assertEqual(list(self.output.iterdir()), [])

    def test_renderers_do_not_inherit_editor_or_agent_secrets(self):
        source = presentation(self.source)
        environment = {"PATH": "/usr/bin", "HOME": str(self.root),
                       "JIRA_API_TOKEN": "fixture", "SSH_AUTH_SOCK": "fixture",
                       "KNOT_CONFIG": "fixture", "AGENT_KEY": "fixture"}
        with patch.object(powerpoint.os, "environ", environment), \
                patch.object(powerpoint, "executable", side_effect=lambda name: name), \
                patch.object(subprocess, "run") as convert, \
                patch.object(subprocess, "check_output", return_value=b"Pages: 2") as info:
            self.assertEqual(powerpoint.render(source, self.output)[0], 2)
        for command in (convert, info):
            self.assertEqual(command.call_args.kwargs["env"],
                             {"PATH": "/usr/bin", "HOME": str(self.root),
                              "LC_ALL": "C", "TMPDIR": str(self.output)})

    def test_replaced_deck_cannot_be_published(self):
        presentation(self.source)

        def change(source, _folder):
            self.source.write_bytes(b"changed")
            raise OSError

        with patch.object(powerpoint, "render", side_effect=change):
            with self.assertRaisesRegex(powerpoint.DeckError, "changed"):
                powerpoint.prepare(self.source, self.output, True, approval(self.source))

    def test_stop_before_opening_a_changed_snapshot_in_office(self):
        presentation(self.source)
        with patch.object(powerpoint.shutil, "copyfile",
                          side_effect=lambda source, _: source.write_bytes(b"changed")), \
                patch.object(powerpoint, "render", side_effect=AssertionError):
            with self.assertRaisesRegex(powerpoint.DeckError, "changed"):
                powerpoint.prepare(self.source, self.output, True, approval(self.source))

    def test_bounded_input_and_private_errors(self):
        presentation(self.source)
        with patch.object(powerpoint, "MAX_XML", 50):
            with self.assertRaisesRegex(powerpoint.DeckError, "limits"):
                powerpoint.read_package(self.source)
        self.source.write_bytes(b"Private")
        result = subprocess.run([sys.executable, "-IS", TOOLS / "slide_powerpoint.py"],
                                input=json.dumps(dict(file=str(self.source), graphics=False)),
                                capture_output=True, text=True, check=True, cwd=self.output)
        self.assertEqual(json.loads(result.stdout), {"error": "invalid"})
        self.assertEqual(result.stderr, "")


class RenderedDecks(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.output = self.root / "stage"
        self.output.mkdir()
        self.source = self.root / "Signal test.md"
        self.source.write_text("# Alpha\n---\n# Beta")

    def request(self, companion=None, **options):
        if companion:
            options["companion"] = dict(path=str(companion), revision=approval(companion))
        return dict(file=str(self.source), revision=approval(self.source), **options)

    def test_stages_numbered_pngs_without_project_code_or_exposing_source_paths(self):
        folder = self.root / "Signal test-export"
        folder.mkdir()
        for i in (2, 1):
            (folder / f"{i:02d}.png").write_bytes(chart_png() + bytes([i]))
        with patch.object(render, "export_slidev", side_effect=AssertionError):
            reply = render.prepare(self.request(folder, expected=2), self.output)
        self.assertEqual((reply["count"], reply["kind"], reply["slides"]), (2, "png", None))
        for i in (1, 2):
            self.assertEqual((self.output / f"art-{i}.png").read_bytes(),
                             (folder / f"{i:02d}.png").read_bytes())
        # Replacing the contents of a single slide need not touch the folder.
        first = library.scan([str(self.root)], selected=str(self.source))
        self.assertEqual(first["export"]["id"], reply["pagesId"])
        stamp = approval(folder)
        (folder / "02.png").write_bytes(chart_png())
        self.assertEqual(approval(folder), stamp)
        changed = library.scan([str(self.root)], selected=str(self.source), known=first["signature"])
        self.assertTrue(changed["unchanged"])
        self.assertNotEqual(changed["export"]["id"], reply["pagesId"])
        self.assertNotIn("export", library.scan([str(self.root)]))

    def test_rejected_png_export_can_recover_after_in_place_sync(self):
        folder = self.root / "Signal test-export"
        folder.mkdir()
        page = folder / "1.png"
        page.write_bytes(b"incomplete")
        before = approval(folder)
        reply = subprocess.run([sys.executable, "-IS", str(TOOLS / "slide_render.py")],
                               cwd=self.output, text=True, capture_output=True, check=True,
                               input=json.dumps(self.request(folder, expected=1)), timeout=10)
        result = json.loads(reply.stdout)
        self.assertEqual(result["error"], "invalid")
        self.assertNotIn(str(self.root), reply.stdout + reply.stderr)
        self.assertEqual(result.get("pagesId"), library.export_revision(folder))
        page.write_bytes(chart_png())
        self.assertEqual(approval(folder), before)
        self.assertNotEqual(result.get("pagesId"), library.export_revision(folder))

    def test_ignores_incomplete_duplicate_old_invalid_and_linked_renders(self):
        folder = self.root / "Signal test-export"
        folder.mkdir()
        page = folder / "1.png"
        page.write_bytes(chart_png())
        other = folder / "3.png"
        other.write_bytes(chart_png())
        with self.assertRaisesRegex(powerpoint.DeckError, "mismatch"):
            render.prepare(self.request(folder, expected=2), self.output)
        other.rename(folder / "01.png")
        with self.assertRaisesRegex(powerpoint.DeckError, "mismatch"):
            render.prepare(self.request(folder, expected=2), self.output)
        (folder / "01.png").unlink()
        os.utime(page, (1, 1))
        with self.assertRaisesRegex(powerpoint.DeckError, "stale"):
            render.prepare(self.request(folder, expected=1), self.output)
        page.unlink()
        page.symlink_to(self.source)
        with self.assertRaises((powerpoint.DeckError, OSError)):
            render.prepare(self.request(folder, expected=1), self.output)
        page.unlink()
        page.write_bytes(chart_png(8193))
        with self.assertRaisesRegex(powerpoint.DeckError, "invalid"):
            render.prepare(self.request(folder, expected=1), self.output)

    def test_pdf_requires_matching_public_page_count_and_an_unchanged_source(self):
        self.source = presentation(self.root / "Brief.pptx")
        pdf = self.root / "Brief.pdf"
        pdf.write_bytes(b"%PDF-synthetic")
        with patch.object(render.shutil, "which", return_value="mock"), \
                patch.object(render, "pdf_count", return_value=3) as count, \
                patch.object(powerpoint, "render", side_effect=AssertionError):
            with self.assertRaisesRegex(powerpoint.DeckError, "mismatch"):
                render.prepare(self.request(pdf), self.output)
            (self.output / "deck.pdf").unlink()
            count.return_value = 2
            reply = render.prepare(self.request(pdf), self.output)
        self.assertEqual(reply["kind"], "pdf")
        self.assertEqual(reply["slides"][0]["title"], "Station")
        self.assertNotIn("secret", json.dumps(reply))
        self.assertNotIn("Private", json.dumps(reply))
        self.assertEqual((self.output / "deck.pdf").read_bytes(), pdf.read_bytes())

    def test_standalone_pdf_and_missing_poppler(self):
        self.source = self.root / "Talk.pdf"
        self.source.write_bytes(b"%PDF-synthetic")
        with patch.object(render.shutil, "which", return_value=None):
            with self.assertRaisesRegex(powerpoint.DeckError, "pdf-tools"):
                render.prepare(self.request(), self.output)
        with patch.object(render.shutil, "which", return_value="mock"), \
                patch.object(render, "pdf_count", return_value=4):
            self.assertEqual(render.prepare(self.request(), self.output)["count"], 4)

    def test_slidev_only_runs_for_approved_current_source_and_rechecks_after_export(self):
        with patch.object(render, "export_slidev", side_effect=AssertionError):
            for flag in (None, 1, "true", False):
                with self.assertRaisesRegex(powerpoint.DeckError, "trust"):
                    render.prepare(self.request(approved=flag), self.output)
            request = self.request(approved=True)
            self.source.write_text("# New")
            with self.assertRaisesRegex(powerpoint.DeckError, "changed"):
                render.prepare(request, self.output)

        def changed(source, dest, kind, env):
            self.assertEqual(kind, "png")
            source.write_text("# Replaced")
            dest.mkdir()
            (dest / "1.png").write_bytes(chart_png())

        with patch.object(render.shutil, "which", return_value=None), \
                patch.object(render, "export_slidev", side_effect=changed):
            with self.assertRaisesRegex(powerpoint.DeckError, "changed"):
                render.prepare(self.request(approved=True), self.output)

    def test_nested_deck_uses_installed_project_cli_with_minimal_environment(self):
        (self.root / ".git").mkdir()
        cli = self.root / "node_modules/.bin/slidev"
        cli.parent.mkdir(parents=True)
        cli.write_text("""#!/bin/sh
set -eu
test "$1" = export
test "$2" = './Signal test.md'
test "$3 $4 $5" = '--format png --output'
test "$7" = '--with-clicks=false'
test -z "${EDITOR_SECRET-}"
test "$npm_config_offline" = true
mkdir "$6"
cp chart.png "$6/1.png"
""")
        cli.chmod(0o700)
        nested = self.root / "talks/session"
        nested.mkdir(parents=True)
        self.source = self.source.rename(nested / self.source.name)
        (nested / "chart.png").write_bytes(chart_png())
        with patch.dict(os.environ, {"EDITOR_SECRET": "not for the project"}), \
                patch.object(render.shutil, "which", side_effect=lambda k: k if k == "node" else None):
            reply = render.prepare(self.request(approved=True), self.output)
        self.assertEqual(reply["count"], 1)
        self.assertEqual(reply["kind"], "png")

    def test_cli_reports_missing_dependencies_without_local_paths_or_raw_errors(self):
        request = self.request(approved=True)
        with patch.dict(os.environ, {"PATH": ""}):
            response = subprocess.run([sys.executable, "-IS", str(TOOLS / "slide_render.py")],
                                      cwd=self.output, input=json.dumps(request), text=True,
                                      capture_output=True, check=True, timeout=10)
        self.assertEqual(json.loads(response.stdout), {"error": "slidev-tools"})
        self.assertEqual(response.stderr, "")


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--fixture":
        directory = Path(sys.argv[2]).resolve()
        for name in ("Planning", "Reviews"):
            presentation(directory / name / "Evening service.pptx", picture=chart_png())
        (directory / "chart.png").write_bytes(chart_png())
    else:
        unittest.main()
