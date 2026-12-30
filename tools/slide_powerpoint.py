"""Open one local presentation in a private working directory for Workbench.

The library never calls this reader when indexing files. Do not print Office
diagnostics, paths or extracted document data outside the result envelope.
"""
import json
import os
from pathlib import Path
import posixpath
import re
import shutil
import subprocess
import sys
import tempfile
from xml.etree import ElementTree as ET
from zipfile import BadZipFile, ZipFile
import zlib

# -IS excludes both the deck and the installed script directory. Only the
# latter owns code used by this worker.
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from slide_pictures import Pictures, unobscured, visible_picture
import slide_drawing

MAX_PAGES = 1500
MAX_XML = 64 * 1024 * 1024
MAX_INPUT = 512 * 1024 * 1024
SECURITY = """<?xml version="1.0" encoding="UTF-8"?>
<oor:items xmlns:oor="http://openoffice.org/2001/registry">
<item oor:path="/org.openoffice.Office.Common/Security/Scripting">
 <prop oor:name="DisableMacrosExecution" oor:op="fuse"><value>true</value></prop>
 <prop oor:name="MacroSecurityLevel" oor:op="fuse"><value>3</value></prop>
 <prop oor:name="BlockUntrustedRefererLinks" oor:op="fuse"><value>true</value></prop>
</item>
</oor:items>"""


class DeckError(Exception):
    """Fixed public error code, never a fragment of a private slide."""


def clean(text):
    return " ".join(text.split())


def paragraph_text(paragraph):
    """Join styled runs without creating spaces inside words."""
    parts = []
    for element in paragraph.iter():
        tag = element.tag.rsplit("}", 1)[-1]
        if tag == "t" and element.text:
            parts.append(element.text)
        elif tag == "br":
            parts.append(" ")
    return clean("".join(parts))


def paragraphs(node):
    return [text for p in node.iterfind(".//{*}p") if (text := paragraph_text(p))]


def table_text(table):
    """Keep column boundaries, including empty cells. Do not invent a header."""
    rows = [[" ".join(paragraphs(cell)) for cell in row.findall("./{*}tc")]
            for row in table.findall("./{*}tr")]
    lines = ["\t".join(row) for row in rows]
    simple = (2 <= len(rows) <= 6 and 2 <= len(rows[0]) <= 4
              and all(len(row) == len(rows[0]) for row in rows)
              and not any({"rowSpan", "gridSpan", "hMerge", "vMerge"} & cell.attrib.keys()
                          for cell in table.iterfind("./{*}tr/{*}tc")))
    if not simple:
        return lines, None
    props = table.find("./{*}tblPr")
    header = props is not None and props.get("firstRow") in ("1", "true", "on")
    return lines, "header" if header else "plain"


def slide_text(slide, number, picture=None, bounds=None, chart=None):
    """Take text from visible shapes and tables, never from notes or comments."""
    title = ""
    lines = []
    pictures = []
    grid = None
    page = {}
    colour = slide_drawing.literal(slide.find("./{*}cSld/{*}bg/{*}bgPr"))
    if colour:
        page["background"] = colour
    # Use the same heading for the preview, the text reader and a saved
    # or approved layout. Only the preview needs the boxes in its reply.
    dimensions = slide_drawing.frame(bounds)
    drawing = [] if dimensions else None
    if picture and dimensions:
        page["pageHeight"] = dimensions[1]
    if picture and slide.find("./{*}cSld/{*}bg/{*}bgPr/{*}blipFill") is not None:
        page["visualsOmitted"] = True

    def visit(node):
        nonlocal title, drawing, grid
        for index, shape in enumerate(node):
            name = shape.tag.rsplit("}", 1)[-1]
            if name not in ("grpSp", "sp", "graphicFrame", "cxnSp", "pic"):
                continue
            properties = shape.find("./*/{*}cNvPr")
            if properties is not None and properties.get("hidden", "").lower() in ("1", "true", "on"):
                continue
            if name != "sp":
                drawing = None
            if name == "grpSp":
                visit(shape)
                continue
            if name == "pic":
                # Nested groups have their own transforms. Bound the cost of
                # checking overlaps on complex slides, even for invalid media.
                if picture:
                    image = (node is tree and len(tree) <= 512 and len(pictures) < 4
                             and picture(shape, tree[index+1:]))
                    if image:
                        pictures.append(image)
                    else:
                        page["visualsOmitted"] = True
                continue
            if name == "graphicFrame":
                table = shape.find("./{*}graphic/{*}graphicData/{*}tbl")
                if table is not None:
                    rows, kind = table_text(table)
                    if kind:
                        grid = rows, kind
                    lines.extend(rows)
                    continue
            if picture and name == "graphicFrame":
                series = (chart and node is tree and len(tree) <= 512 and "chart" not in page
                          and unobscured(shape, bounds, tree[index+1:]) and chart(shape))
                if series:
                    page["chart"] = series
                else:
                    page["visualsOmitted"] = True
            if picture and shape.find("./{*}spPr/{*}blipFill") is not None:
                page["visualsOmitted"] = True
            parts = paragraphs(shape)
            ph = shape.find("./{*}nvSpPr/{*}nvPr/{*}ph")
            if drawing is not None:
                box = slide_drawing.element(shape, parts, dimensions)
                if box and len(drawing) < 64:
                    drawing.append(box)
                else:
                    drawing = None
            if not title and ph is not None and ph.get("type") in ("title", "ctrTitle"):
                title = " ".join(parts)
                if picture and dimensions and ph.get("type") == "ctrTitle":
                    page["layout"] = "cover"
            else:
                lines.extend(parts)

    tree = slide.find("./{*}cSld/{*}spTree")
    if tree is not None:
        visit(tree)
    if drawing:
        if picture and not page.get("visualsOmitted"):
            page["drawing"] = drawing
        # On slides without a title placeholder a small section label often
        # precedes the heading. Keep that label in the public text.
        if not title:
            top = [box for box in drawing if box["box"][1] < dimensions[1] / 3
                   and "text" in box and len(box["text"]) <= 100]
            if top:
                title = max(top, key=lambda box: box["size"])["text"]
                lines.remove(title)
    if not title and lines and len(lines[0]) <= 100 and "\t" not in lines[0]:
        title = lines.pop(0)
    if grid and lines == grid[0] and not pictures and "chart" not in page:
        page["table"] = grid[1]
    if "chart" in page:
        series = page["chart"]
        if pictures or lines or page.get("visualsOmitted"):
            del page["chart"]
        lines.append("Stored chart values" + (" · " + series["name"] if series["name"] else ""))
        lines.extend("  ".join(pair) for pair in series["points"])
    if pictures:
        page["pictures"] = pictures
        if not title and not lines:
            page["pictureOnly"] = True
    if not title and not lines and not page.get("visualsOmitted"):
        lines.append("No readable slide text. Use a rendered preview for this page.")
    return dict(page, title=title or f"Slide {number}", body="\n".join(lines))


def read_package(path, pictures=None):
    """Follow the presentation relationships in order, including re-ordered slides."""
    with ZipFile(path) as archive:
        entries = archive.infolist()
        if (len(entries) > 50000 or sum(i.file_size for i in entries) > 3 * MAX_INPUT
                or len(entries) != len(set(archive.namelist()))):
            raise DeckError("limits")
        budget = MAX_XML
        chart_budget = 2 * 1024 * 1024

        def xml(name, optional=False):
            nonlocal budget, chart_budget
            size = archive.getinfo(name).file_size
            if optional:
                if size > min(chart_budget, 192 * 1024):
                    raise DeckError("limits")
                chart_budget -= size
            else:
                budget -= size
                if size > 8 * 1024 * 1024 or budget < 0:
                    raise DeckError("limits")
            data = archive.read(name)
            # Also detect UTF-16/32 declarations before parsing Office XML.
            declarations = data.replace(b"\0", b"").upper()
            if b"<!DOCTYPE" in declarations or b"<!ENTITY" in declarations:
                raise DeckError("invalid")
            return ET.fromstring(data)

        # Ignore ordinary clickable web links. Skip Office conversion for
        # documents with active content or relationships to external media.
        safe = True
        targets = {}
        assets = {}
        for name in archive.namelist():
            if name.lower().endswith("vbaproject.bin"):
                safe = False
            if not name.lower().endswith(".rels"):
                continue
            for rel in xml(name):
                kind = rel.get("Type", "").rsplit("/", 1)[-1]
                target = rel.get("Target", "")
                if (rel.get("TargetMode", "").lower() == "external"
                        or re.match(r"^([a-zA-Z][\w+.-]*:|//|\\)", target)):
                    if kind != "hyperlink":
                        safe = False
                elif name == "ppt/_rels/presentation.xml.rels" and kind == "slide":
                    targets[rel.attrib["Id"]] = posixpath.normpath(
                        posixpath.join("/ppt", target)).lstrip("/")
                elif pictures and kind in ("image", "chart") and rel.get("Id"):
                    assets[name, kind, rel.get("Id")] = target

        pages = []
        drawing_budget = 2 * 1024 * 1024
        presentation = xml("ppt/presentation.xml")
        bounds = presentation.find("./{*}sldSz")
        order = presentation.findall("./{*}sldIdLst/{*}sldId")
        if not order or len(order) > MAX_PAGES:
            raise DeckError("limits" if order else "invalid")
        for entry in order:
            # The plain id is numeric. Only r:id names a relationship.
            rid = next((v for k, v in entry.items() if k.endswith("}id")), None)
            name = targets.get(rid, "")
            if not re.fullmatch(r"ppt/slides/[^/]+\.xml", name):
                raise DeckError("invalid")
            slide = xml(name)
            if slide.get("show", "1").lower() not in ("1", "true", "on"):
                continue
            rels = "ppt/slides/_rels/" + posixpath.basename(name) + ".rels"

            def picture(shape, above):
                key = visible_picture(shape, bounds, above)
                return pictures.copy(archive, assets.get((rels, "image", key), ""))

            def chart(shape):
                link = shape.find("./{*}graphic/{*}graphicData/{*}chart")
                if link is None or not safe:
                    return
                key = next((v for k, v in link.items() if k.endswith("}id")), None)
                target = assets.get((rels, "chart", key), "")
                match = re.fullmatch(r"(?:\.\./|/ppt/)(charts/chart[0-9]+\.xml)", target)
                if match:
                    try:
                        return slide_drawing.chart(xml("ppt/" + match[1], optional=True))
                    except (LookupError, DeckError, ET.ParseError, BadZipFile,
                            OSError, RuntimeError, ValueError, zlib.error):
                        return  # Optional artwork must never cost the readable slide.

            page = slide_text(slide, len(pages) + 1, picture if pictures else None, bounds, chart)
            if "drawing" in page and drawing_budget > 0:
                drawing_budget -= len(json.dumps(page["drawing"]))
            if drawing_budget <= 0:
                page.pop("drawing", None)
            pages.append(page)
        if not pages:
            raise DeckError("hidden")
        return pages, safe


def executable(name):
    tool = shutil.which(name)
    if tool:
        return tool
    if name == "soffice":
        for folder in (Path("/Applications"), Path.home() / "Applications"):
            app = folder / "LibreOffice.app/Contents/MacOS/soffice"
            if os.access(app, os.X_OK):
                return str(app)
    return None


def render(source, folder):
    """Create an Impress PDF with a disposable profile and no presenter notes."""
    office = executable("soffice") or executable("libreoffice")
    info = executable("pdfinfo")
    if not (office and info):
        raise DeckError("tools")
    user = folder / "profile" / "user"
    user.mkdir(parents=True)
    (user / "registrymodifications.xcu").write_text(SECURITY, encoding="utf-8")
    # Keep an Office process out of the user's existing session. It sees only
    # a fixed, private filename. Do not run it in the presentation's directory.
    options = {key: {"type": "boolean", "value": "false"}
               for key in ("ExportNotesPages", "ExportHiddenSlides", "ExportNotes")}
    # Preserve tool lookup and user fonts without forwarding editor secrets,
    # proxy credentials or SSH agent handles. This is not a process sandbox.
    env = {name: os.environ[name] for name in ("PATH", "HOME") if name in os.environ}
    env.update(LC_ALL="C", TMPDIR=str(folder))
    subprocess.run([office, "-env:UserInstallation=" + user.parent.as_uri(),
                    "--headless", "--norestore", "--nodefault", "--nofirststartwizard",
                    "--convert-to", "pdf:impress_pdf_Export:" + json.dumps(options),
                    "--outdir", str(folder), str(source)],
                   stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                   stderr=subprocess.DEVNULL, check=True, timeout=75, env=env)
    pdf = source.with_suffix(".pdf")
    return pdf_count(pdf, info, env), pdf


def pdf_count(pdf, info, env):
    """Check the page budget before handing a private PDF to the viewer."""
    count = subprocess.check_output([info, str(pdf)], env=env, timeout=10,
                                    stdin=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    match = re.search(rb"^Pages:\s+([0-9]+)", count, re.M)
    if not match or not 1 <= int(match[1]) <= MAX_PAGES:
        raise DeckError("render")
    return int(match[1])


def revision(attrs):
    """Match Workbench's one-open approval, including a replacement at the same path."""
    return [attrs.st_ino, attrs.st_dev, attrs.st_size, attrs.st_mtime_ns, attrs.st_ctime_ns]


def prepare(file, output, graphics=False, approved=None, pictures=False):
    """Extract text by default. Only a one-open approval can launch Office."""
    path = Path(file)
    ext = path.suffix.lower()
    if (not path.is_absolute() or not path.is_file() or path.is_symlink()
            or ext not in (".pptx", ".ppsx", ".ppt", ".pps")):
        raise DeckError("missing")
    before = path.stat()
    if before.st_size > MAX_INPUT:
        raise DeckError("limits")
    # The library, old clients and a profile preference cannot grant trust.
    # Check before invoking Office, including for legacy binary presentations.
    if approved is not None and (approved != revision(before) or
                                 any(type(value) is not int for value in approved)):
        raise DeckError("changed")

    def verify_source():
        if revision(path.lstat()) != revision(before):
            raise DeckError("changed")

    pages, safe = None, True
    if ext in (".pptx", ".ppsx"):
        # A request for pictures never grants Office permissions. Full renders
        # supply their own images and need no additional copies of the media.
        previews = Pictures(output) if pictures is True and approved is None else None
        pages, safe = read_package(path, previews)
    else:
        with path.open("rb") as source:
            if source.read(8) != bytes.fromhex("d0cf11e0a1b11ae1"):
                raise DeckError("invalid")

    fallback = "linked" if not safe else "tools"
    if graphics is True and safe and approved is None:
        fallback = "trust"
    elif graphics is True and safe:
        try:
            with tempfile.TemporaryDirectory(dir=output) as scratch:
                folder = Path(scratch).resolve()
                source = folder / ("deck" + ext)
                shutil.copyfile(path, source)
                verify_source()
                count, pdf = render(source, folder)
                if pages and count != len(pages):
                    raise DeckError("mismatch")
                if pages is None:
                    pages = [dict(title=f"Slide {i+1}", body="Legacy PowerPoint preview.")
                             for i in range(count)]
                pdf.rename(output / "deck.pdf")
                fallback = None
        except DeckError as exc:
            if str(exc) == "changed":
                raise
            fallback = str(exc)
        except (OSError, subprocess.SubprocessError):
            fallback = "render"
    if not pages:
        raise DeckError(fallback)
    verify_source()
    if fallback and approved is not None and pictures is True:
        # A failed upgrade must not turn a useful picture preview into titles.
        # Only this exceptional path reads the package twice.
        pages, _ = read_package(path, Pictures(output))
        verify_source()
    return {"slides": pages, "fallback": fallback}


if __name__ == "__main__":
    try:
        request = json.load(sys.stdin)
        result = prepare(request["file"], Path.cwd(), request.get("graphics"), request.get("approved"),
                         request.get("pictures"))
    except DeckError as exc:
        result = {"error": str(exc)}
    except (BadZipFile, ET.ParseError, ValueError, TypeError, RuntimeError, LookupError,
            OSError, zlib.error):
        result = {"error": "invalid"}
    json.dump(result, sys.stdout, separators=(",", ":"))
