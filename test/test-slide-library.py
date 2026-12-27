"""Synthetic presentations for both isolated unit and live Doom tests."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
from zipfile import ZipFile

TOOLS = Path(__file__).resolve().parents[1] / "tools"
sys.dont_write_bytecode = True
sys.path.insert(0, str(TOOLS))
import slide_library as library
import slide_powerpoint as powerpoint

REL = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
PKG = "http://schemas.openxmlformats.org/package/2006"
PRESENTATION = "http://schemas.openxmlformats.org/presentationml/2006/main"
DRAWING = "http://schemas.openxmlformats.org/drawingml/2006/main"
OFFICE = "application/vnd.openxmlformats-officedocument.presentationml"


def presentation(path, *, hidden=False, media=False, active=False, target="slides/slide1.xml"):
    """Create a synthetic OOXML deck for both the reader and real Impress."""
    path.parent.mkdir(exist_ok=True, parents=True)
    with ZipFile(path, "w") as deck:
        pages = "".join(f'<Override PartName="/ppt/slides/slide{i}.xml" '
                        f'ContentType="{OFFICE}.slide+xml"/>' for i in (1, 2, 3))
        deck.writestr("[Content_Types].xml", f"""
            <Types xmlns="{PKG}/content-types">
              <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
              <Default Extension="xml" ContentType="application/xml"/>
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
        for i, label in enumerate(["Platform", "Station", "Private rehearsal"], start=1):
            show = "0" if hidden or i == 3 else "1"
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
        with patch("builtins.open", side_effect=AssertionError):
            result = library.scan([str(self.root), str(self.source.parent)])
        self.assertCountEqual([row["path"] for row in result["rows"]], map(str, files))
        self.assertFalse(result["limited"])
        self.assertEqual(result["unavailable"], 0)

    def test_incomplete_scans_are_marked(self):
        self.assertEqual(library.scan([str(self.root / "missing")])["unavailable"], 1)
        presentation(self.source)
        with patch.object(library, "MAX_FILES", 0):
            self.assertTrue(library.scan([str(self.root)])["limited"])

    def test_text_respects_order_and_visibility_with_no_external_tools(self):
        presentation(self.source)
        with patch.object(powerpoint, "render", side_effect=AssertionError):
            reader = powerpoint.prepare(self.source, self.output, False)
        self.assertEqual(reader["slides"], [{"title": "Station", "body": "Line 2"},
                                           {"title": "Platform", "body": "Line 1"}])
        self.assertEqual(list(self.output.iterdir()), [])

    def test_graphics_preference_alone_never_starts_office(self):
        presentation(self.source)
        with patch.object(powerpoint, "render", side_effect=AssertionError):
            self.assertEqual(powerpoint.prepare(self.source, self.output, True)["fallback"], "trust")
            for ext in (".ppt", ".pps"):
                legacy = self.source.with_suffix(ext)
                legacy.write_bytes(bytes.fromhex("d0cf11e0a1b11ae1"))
                with self.assertRaisesRegex(powerpoint.DeckError, "trust"):
                    powerpoint.prepare(legacy, self.output, True)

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


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--fixture":
        directory = Path(sys.argv[2]).resolve()
        for name in ("Planning", "Reviews"):
            presentation(directory / name / "Evening service.pptx")
    else:
        unittest.main()
