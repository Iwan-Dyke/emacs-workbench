"""Run a trusted Python script once. Export only calls between mapped definitions."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile


def collect(graph, script, args):
    """Use Python's immediate caller, never the nearest mapped ancestor."""
    locations = {}
    for i, (file, line, name, _, _) in enumerate(graph["nodes"]):
        key = (os.path.abspath(graph["scope"][file]), line, name)
        locations[key] = None if key in locations else i
    pairs = set()
    full = False

    def lookup(frame):
        code = frame.f_code
        return locations.get((code.co_filename, code.co_firstlineno, code.co_name))

    def record(frame, event, _):
        nonlocal full
        if event == "call" and frame.f_back and not full:
            target = lookup(frame)
            if target is not None:
                source = lookup(frame.f_back)
                if source is not None and source != target:
                    pairs.add((source, target))
                    full = len(pairs) > 100_000

    if sys.getprofile() is not None:
        sys.exit("A profiler is already active. Run separately.")
    sys.argv = [script, *args]
    sys.path.insert(0, os.path.dirname(script))
    sys.setprofile(record)
    try:
        try:
            runpy.run_path(script, run_name="__main__")
        except SystemExit as exit_status:
            if exit_status.code not in (None, 0):
                raise
        if sys.getprofile() is not record or full:
            sys.exit("Recording interrupted or too large. No run saved.")
    finally:
        sys.setprofile(None)
    if not pairs:
        sys.exit("No calls between mapped definitions observed. No run saved.")
    return sorted(pairs)


def encode(graph, pairs, root):
    """Remap IDs to just the observed endpoints. No absolute paths or source."""
    nodes = {n: i for i, n in enumerate(sorted({n for pair in pairs for n in pair}))}
    files = {}
    rows = []
    for n in nodes:
        file, line, name = graph["nodes"][n][:3]
        rows.append([files.setdefault(file, len(files)), line, name])
    inputs = []
    for i in files:
        name = graph["scope"][i]
        path = root / name
        if path.resolve() != path or not path.is_file() or path.stat().st_size > 2_000_000:
            sys.exit("Source moved during recording. No run saved.")
        digest = hashlib.sha256(path.read_bytes().removeprefix(b"\xef\xbb\xbf")).hexdigest()
        if digest != graph["hashes"][i]:
            sys.exit("Source changed during recording. No run saved.")
        inputs.append([name, digest])
    data = json.dumps({"version": 1, "kind": "chiasmus-run", "files": inputs, "nodes": rows,
                       "edges": [[nodes[a], nodes[b]] for a, b in pairs]}, separators=(",", ":"))
    if len(data) >= 2_000_000:
        sys.exit("Run too large. Try a smaller package.")
    return data


def main():
    parser = argparse.ArgumentParser(prog="workbench observe", description=__doc__)
    parser.add_argument("--output", required=True, type=Path, help="New, private JSON file")
    parser.add_argument("script", help="Tracked .py script to execute with normal permissions")
    parser.add_argument("args", nargs=argparse.REMAINDER)
    options = parser.parse_args()
    root = Path.cwd()
    dest = options.output.absolute()
    if dest.suffix != ".json" or os.path.lexists(dest) or not dest.parent.is_dir():
        parser.error("Choose an unused .json file in an existing directory.")
    if not options.script.endswith((".py", ".pyw")):
        parser.error("Specify a tracked Python script.")
    # Use the same bounded Git discovery and source exclusions as the CLI map.
    launcher = Path(__file__).resolve().parents[2] / "bin" / "workbench"
    result = subprocess.run([launcher, "trace", "--explore", "--source=" + options.script],
                            stdout=subprocess.PIPE, timeout=30, check=False)
    if result.returncode:
        sys.exit("Mapping failed. Script was not run.")
    graph = json.loads(result.stdout)
    script = os.path.abspath(options.script)
    if os.path.relpath(script) not in graph["scope"]:
        sys.exit("Script outside map. Script was not run.")
    # Timestamp-based .pyc files can match a same-size edit within one
    # second. Bypass existing caches and leave the project cache untouched.
    with tempfile.TemporaryDirectory(prefix="workbench-observe-") as cache:
        sys.pycache_prefix = cache
        sys.dont_write_bytecode = True
        pairs = collect(graph, script, options.args)
    data = encode(graph, pairs, root)
    with open(dest, "x", encoding="ascii",
              opener=lambda path, flags: os.open(path, flags, 0o600)) as output:
        output.write(data)
    print(f"Recorded {len(pairs)} distinct mapped calls. Use o f in Chiasmus.", file=sys.stderr)


if __name__ == "__main__":
    main()
