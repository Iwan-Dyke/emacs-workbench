"""Find local PowerPoint files by metadata only. Never open a presentation."""
import json
import os
import sys

TYPES = {".pptx", ".ppsx", ".ppt", ".pps"}
IGNORE = {"node_modules", "__pycache__", "target", "build", "dist", "venv",
          "site-packages", "$RECYCLE.BIN"}
MAX_FILES = 20000


def scan(roots):
    # Keep the first matching root for nested and overlapping collections.
    seen, rows, unavailable = set(), [], 0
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
                with os.scandir(folder) as contents:
                    for entry in contents:
                        name = entry.name
                        if name.startswith((".", "~$")):
                            continue
                        try:
                            if entry.is_symlink():
                                continue
                            if entry.is_dir(follow_symlinks=False):
                                if name not in IGNORE:
                                    todo.append(entry.path)
                            elif (os.path.splitext(name)[1].lower() in TYPES
                                  and entry.is_file(follow_symlinks=False)):
                                stat = entry.stat(follow_symlinks=False)
                                entry.path.encode("utf-8")  # Reject unrepresentable file names.
                                if len(rows) >= MAX_FILES:
                                    return dict(rows=rows, unavailable=unavailable, limited=True)
                                rows.append(dict(path=entry.path, root=root, size=stat.st_size,
                                                 modified=int(stat.st_mtime)))
                        except (OSError, UnicodeError):
                            unavailable += 1
            except OSError:
                unavailable += 1
    return dict(rows=rows, unavailable=unavailable, limited=False)


if __name__ == "__main__":
    try:
        json.dump(scan(json.load(sys.stdin)["roots"]), sys.stdout, separators=(",", ":"))
    except (ValueError, OSError, KeyError, TypeError):
        sys.exit(1)
