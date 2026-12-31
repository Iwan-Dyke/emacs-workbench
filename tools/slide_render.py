"""Stage a local slide export. Only an explicit one-use approval runs Slidev."""
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from slide_library import export_revision
from slide_pictures import dimensions, MAX_PICTURE
from slide_powerpoint import (DeckError, MAX_INPUT, MAX_PAGES, pdf_count,
                              read_package, revision)


def check(path, stamp):
    attrs = path.lstat()
    if (not path.is_absolute() or not (stat.S_ISREG(attrs.st_mode) or stat.S_ISDIR(attrs.st_mode))
            or stamp != revision(attrs) or any(type(x) is not int for x in stamp)):
        raise DeckError("changed")
    return attrs


def copy_page(source, target, minimum, budget, png=False):
    """No links or special files, even if a synchronisation races the open."""
    fd = os.open(source, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as src:
        before = os.fstat(fd)
        if not stat.S_ISREG(before.st_mode) or before.st_mtime_ns < minimum:
            raise DeckError("stale")
        if not 0 < before.st_size <= budget:
            raise DeckError("limits")
        with target.open("xb") as dst:
            if png:
                data = src.read(before.st_size)
                w, h = dimensions(data, "png")
                if not (0 < w <= 8192 and 0 < h <= 8192 and w * h <= 16_777_216):
                    raise DeckError("invalid")
                dst.write(data)
            else:
                if src.read(5) != b"%PDF-":
                    raise DeckError("invalid")
                src.seek(0)
                left = before.st_size
                while left:
                    chunk = src.read(min(left, 1 << 20))
                    if not chunk:
                        raise DeckError("changed")
                    dst.write(chunk)
                    left -= len(chunk)
        check(source, revision(before))
        return before.st_size


def png_pages(folder, output, minimum):
    """Accept only complete, unambiguous, one-based sets of exported pages."""
    files = {}
    for file in folder.iterdir():
        if file.name.startswith("."):
            continue
        match = re.fullmatch(r"(?:slide[ _-]?)?(\d{1,6})\.png", file.name, re.I)
        if not match or int(match[1]) in files:
            raise DeckError("mismatch")
        files[int(match[1])] = file
        if len(files) > MAX_PAGES:
            raise DeckError("limits")
    if not files or set(files) != set(range(1, len(files) + 1)):
        raise DeckError("mismatch")
    budget = MAX_INPUT
    for i, page in files.items():
        budget -= copy_page(page, output / f"art-{i}.png", minimum, min(MAX_PICTURE, budget), True)
    return len(files)


def slidev_program(folder):
    """Prefer the installed project CLI. Do not run a package manager."""
    # Nested decks may share a repository-level install. In an unversioned
    # folder, stop at the first package root instead of using unrelated tools.
    candidates = (folder, *folder.parents)
    root = next((p for p in candidates if (p / ".git").exists()), None)
    if not root:
        root = next((p for p in candidates if (p / "package.json").is_file()), folder)
    for directory in candidates:
        local = directory / "node_modules/.bin/slidev"
        if local.is_file() and os.access(local, os.X_OK):
            return str(local)
        if directory == root:
            break
    return shutil.which("slidev")


def export_slidev(source, dest, kind, env):
    """Run trusted project code with a private output, never on open or refresh."""
    cli = slidev_program(source.parent)
    if not cli or not shutil.which("node"):
        raise DeckError("slidev-tools")
    args = [cli, "export", "./" + source.name, "--format", kind,
            "--output", str(dest), "--with-clicks=false"]
    # Prefer an existing browser where Playwright downloads are restricted.
    chrome = shutil.which("chromium") or shutil.which("google-chrome")
    if chrome:
        args.extend(("--executable-path", chrome))
    env.update(CI="1", npm_config_offline="true")
    # Emacs cancels with SIGKILL to the worker group. A detached CLI would
    # survive it, since the worker never gets to run a cleanup handler.
    job = subprocess.run(args, cwd=source.parent, env=env, timeout=75,
                         stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL)
    if job.returncode or not dest.exists():
        raise DeckError("slidev")


def prepare(request, output):
    source = Path(request["file"])
    stamp = request["revision"]
    before = check(source, stamp)
    if not stat.S_ISREG(before.st_mode) or before.st_size > MAX_INPUT:
        raise DeckError("limits")
    ext = source.suffix.lower()
    env = {k: os.environ[k] for k in ("HOME", "PATH") if k in os.environ}
    env.update(LC_ALL="C", TMPDIR=str(output))
    info = shutil.which("pdfinfo") if shutil.which("pdftoppm") else None
    expected = request.get("expected")
    pages = pages_id = None
    companion = request.get("companion")
    with tempfile.TemporaryDirectory(dir=output) as tmp:
        minimum = 0
        if companion:
            path = Path(companion["path"])
            if path.parent != source.parent or path == source:
                raise DeckError("invalid")
            attrs = check(path, companion["revision"])
            minimum = before.st_mtime_ns
            kind = "png" if stat.S_ISDIR(attrs.st_mode) else "pdf"
            if ext in (".pptx", ".ppsx"):
                pages, _ = read_package(source)
                expected = len(pages)
            if not expected:
                raise DeckError("mismatch")
        elif ext == ".pdf":
            path, kind = source, "pdf"
        elif ext in (".md", ".markdown") and request.get("approved") is True:
            kind = "pdf" if info else "png"
            path = Path(tmp) / ("deck.pdf" if info else "pages")
            export_slidev(source, path, kind, env)
            if path.is_symlink():
                raise DeckError("invalid")
        else:
            raise DeckError("trust")
        if kind == "pdf":
            if not info:
                raise DeckError("pdf-tools")
            pdf = output / "deck.pdf"
            copy_page(path, pdf, minimum, MAX_INPUT)
            count = pdf_count(pdf, info, env)
        else:
            if companion:
                pages_id = export_revision(path)
            try:
                count = png_pages(path, output, minimum)
                if companion and pages_id != export_revision(path):
                    raise DeckError("changed")
            except (DeckError, OSError) as exc:
                # An in-place repair changes the page stamp, not the folder.
                # Keep the attempted revision, never an OS message or filename.
                failure = DeckError(str(exc) if isinstance(exc, DeckError) else "invalid")
                failure.pages_id = pages_id
                raise failure from None
        if companion:
            check(path, companion["revision"])
        if expected and count != expected:
            raise DeckError("mismatch")
        check(source, stamp)
    return {"count": count, "kind": kind, "slides": pages, "pagesId": pages_id}


if __name__ == "__main__":
    try:
        result = prepare(json.load(sys.stdin), Path.cwd())
    except DeckError as exc:
        result = {"error": str(exc)}
        if getattr(exc, "pages_id", None):
            result["pagesId"] = exc.pages_id
    except subprocess.TimeoutExpired:
        result = {"error": "timeout"}
    except Exception:
        # Never forward project output, document metadata or local filenames.
        result = {"error": "invalid"}
    json.dump(result, sys.stdout, separators=(",", ":"))
