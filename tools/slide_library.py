"""Index local decks. Only ambiguous text files need a bounded format probe."""
import hashlib
import json
import os
import re
import stat
import sys

TYPES = {".pptx", ".ppsx", ".ppt", ".pps"}
TEXT = {".org", ".md", ".markdown"}
EXPORT_SOURCES = TEXT | {".pptx", ".ppsx"}
IGNORE = {"node_modules", "__pycache__", "target", "build", "dist", "venv",
          "site-packages", "$RECYCLE.BIN"}
MAX_FILES = 20000
MAX_DIRECTORIES = 128  # notification budget only, never a traversal limit
PREFIX_BYTES = 16384
DECK_NAME = re.compile(r"(?:^|[._ -])(?:slides|slidev|deck|presentation)$", re.I)
ORG_MARKER = re.compile(
    r"^#\+(?:(?:slides?_art|slide_layout|slide_focus|slide_background|reveal_\w+|beamer_\w+):"
    r"|slides:\s*(?:true|yes|t|1)\b|latex_class:\s*beamer\b|filetags:.*:slides:)", re.I)
SLIDEV_KEY = re.compile(
    r"^(?:theme|slidev|workbenchArt|workbenchLayout|highlighter|transition|aspectRatio|"
    r"themeConfig|colorSchema|canvasWidth|exportFilename|slidevVersion|slidevConfig):"
    r"|^marp:\s*true\b|^src:\s*['\"]?[^ \t]+\.(?:md|markdown)\b"
    r"|^layout:\s*['\"]?(?:cover|intro|section|two-cols|statement|center|end|"
    r"image|fact|quote|iframe|full|default)\b")


def org_deck(lines):
    """Ignore example source and ordinary notes, including multi-heading agendas."""
    block = None
    for line in lines:
        line = line.lstrip().lower()
        if block:
            if line.startswith(block):
                block = None
        elif line.startswith("#+begin_"):
            block = "#+end_" + line[8:].split(" ", 1)[0]
        elif ORG_MARKER.match(line):
            return True
    return False


def slidev_deck(lines):
    """Recognise slide metadata or a break between peers, excluding code and notes."""
    fence = None
    heading = None
    comment = divider = setting = False
    header = bool(lines and lines[0].rstrip() == "---")
    for i, line in enumerate(lines):
        if header:
            if i and line.rstrip() == "---":
                if setting:
                    return True
                header = False
            elif SLIDEV_KEY.match(line):
                setting = True
            continue
        stripped = line.strip()
        if fence:
            if stripped.startswith(fence) and not stripped.strip(fence[0]):
                fence = None
        elif comment or stripped.startswith("<!--"):
            comment = "-->" not in line
        elif match := re.match(r"`{3,}|~{3,}", stripped):
            fence = match.group()
        elif match := re.match(r"^(#{1,2})[ \t]+", line):
            level = len(match[1])
            if divider and heading and level <= heading:
                return True
            heading = min(heading or level, level)
            divider = False
        elif line.rstrip() == "---":
            divider = True
        elif divider and SLIDEV_KEY.match(line):
            return True
        elif stripped:
            divider = False
    return False


def probe_text(path, attrs, ext):
    """Read a local prefix without following a replacement link or blocking on a pipe."""
    if (getattr(attrs, "st_flags", 0) & getattr(stat, "SF_DATALESS", 0x40000000)
            or getattr(attrs, "st_file_attributes", 0) & (0x1000 | 0x40000 | 0x400000)):
        return False  # known offline or recall-on-access placeholders
    fd = os.open(path, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0))
    try:
        live = os.fstat(fd)
        if not stat.S_ISREG(live.st_mode) or not os.path.samestat(attrs, live):
            raise OSError("Source changed")
        prefix = os.read(fd, PREFIX_BYTES)
    finally:
        os.close(fd)
    if b"\0" in prefix:
        return False
    lines = prefix.decode("utf-8-sig", errors="replace").splitlines()
    return org_deck(lines) if ext == ".org" else slidev_deck(lines)


def revision(path, attrs):
    """An opaque in-memory cache key. Never return a rejected filename or text."""
    stamp = attrs.st_dev, attrs.st_ino, attrs.st_size, attrs.st_mtime_ns, attrs.st_ctime_ns
    return hashlib.blake2s(path.encode() + repr(stamp).encode(), digest_size=16).hexdigest()


def paired_pdfs(pdfs, owners):
    """Match PDF names only against candidate sources in the same directory."""
    for name, pdf, stamp in pdfs:
        source_time = owners.get(name)
        if name.endswith("-export"):
            short = name[:-len("-export")]
            if short in owners:
                source_time = None if name in owners else owners[short]
        if source_time is not None and source_time <= stamp:
            yield pdf


def export_revision(folder):
    """Catch in-place page replacements without reading any image content."""
    entries = []
    with os.scandir(folder) as files:
        for item in files:
            if item.name.startswith("."):
                continue
            if len(entries) >= MAX_FILES:
                return None
            entries.append(revision(item.name, item.stat(follow_symlinks=False)))
    return hashlib.blake2s("".join(sorted(entries)).encode(), digest_size=16).hexdigest()


def scan(roots, *, probe=True, probes=(), known=None, unmarked=False, selected=None):
    # Keep the first matching root for nested and overlapping collections.
    seen, rows, unavailable = set(), [], 0
    directories, decisions, hidden = [], [], set()
    prior = {s[1:]: s[0] == "+" for s in probes}
    signature = hashlib.blake2s()
    signature.update(b"all" if unmarked else b"decks")
    watched = os.path.splitext(selected)[0] + "-export" if selected else None
    export = None

    def finish(limited):
        result = dict(unavailable=unavailable, limited=limited, directories=directories,
                      signature=signature.hexdigest())
        if export:
            result["export"] = export
        if not known or decisions != probes:
            result["probes"] = decisions
        if result["signature"] == known:
            result["unchanged"] = True
        else:
            result["rows"] = [row for row in rows if row["path"] not in hidden]
        return result

    for root in roots:
        if not os.path.isabs(root):
            raise ValueError("expected a local absolute path")
        root = os.path.realpath(root)
        todo = [root]
        while todo:
            folder = todo.pop()
            if folder in seen:
                continue
            seen.add(folder)
            try:
                if folder == watched:
                    export = dict(path=folder, id=export_revision(folder))
                with os.scandir(folder) as contents:
                    if len(directories) < MAX_DIRECTORIES:
                        folder.encode("utf-8")
                        directories.append(folder)
                    owners, pdfs = {}, []
                    for entry in contents:
                        name = entry.name
                        if name.startswith((".", "~$")):
                            continue
                        try:
                            stem, ext = os.path.splitext(name)
                            ext = ext.lower()
                            # Reserve even an unlisted name. Only a visible,
                            # unique source gets a time and can own an export.
                            unique = False
                            if not unmarked and ext in EXPORT_SOURCES and len(owners) < MAX_FILES:
                                unique = stem not in owners
                                owners[stem] = None
                            if entry.is_symlink():
                                continue
                            if entry.is_dir(follow_symlinks=False):
                                if name not in IGNORE:
                                    todo.append(entry.path)
                                continue
                            named = DECK_NAME.search(stem)
                            if ext == ".pdf":
                                if not (named or unmarked or stem.lower().endswith("-export")):
                                    continue
                            elif ext not in TYPES and ext not in TEXT:
                                continue
                            if not entry.is_file(follow_symlinks=False):
                                continue
                            attrs = entry.stat(follow_symlinks=False)
                            key = revision(entry.path, attrs)
                            if ext in TEXT and not named and not unmarked:
                                if not probe:
                                    continue
                                deck = prior.get(key)
                                if deck is None:
                                    deck = probe_text(entry.path, attrs, ext)
                                if len(decisions) < MAX_FILES:
                                    decisions.append(("+" if deck else "-") + key)
                                if not deck:
                                    continue
                            if len(rows) >= MAX_FILES:
                                return finish(True)
                            if unique:
                                owners[stem] = attrs.st_mtime_ns
                            elif ext == ".pdf" and not unmarked:
                                pdfs.append((stem, entry.path, attrs.st_mtime_ns))
                            signature.update(key.encode())
                            rows.append(dict(path=entry.path, root=root, size=attrs.st_size,
                                             modified=attrs.st_mtime))
                        except (OSError, UnicodeError):
                            unavailable += 1
                    # Never fold exports when this folder exceeded the name budget.
                    if pdfs and len(owners) < MAX_FILES:
                        for pdf in paired_pdfs(pdfs, owners):
                            hidden.add(pdf)
                            signature.update(b"\0" + os.fsencode(pdf))
            except (OSError, UnicodeError):
                unavailable += 1
    return finish(False)


if __name__ == "__main__":
    try:
        request = json.load(sys.stdin)
        result = scan(request["roots"], probe=request.get("probe", True),
                      selected=request.get("selected"),
                      unmarked=request.get("unmarked") is True,
                      probes=request.get("probes", ()), known=request.get("known"))
        json.dump(result, sys.stdout, separators=(",", ":"), ensure_ascii=False)
    except (ValueError, OSError, KeyError, TypeError):
        sys.exit(1)
