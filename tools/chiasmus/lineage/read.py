"""Join saved Python and SQL definitions. Only the parent enumerates files."""
from collections import defaultdict
from hashlib import sha256
import json
import logging
from pathlib import Path
import sys

logging.disable(logging.CRITICAL)  # Parser diagnostics sometimes quote the query.
root = Path(__file__).resolve().parent
sys.path[:0] = [str(root), str(root / ".deps")]
try:
    import sqlglot
    from sqlglot.errors import SqlglotError
    if sqlglot.__version__ != "30.41.0":
        sys.exit(3)
except ImportError:
    sys.exit(3)

from frames import PythonScope
from queries import read_sql


def cells(text, sql):
    """Preserve editor lines. None signals a change to the Python namespace."""
    prefix = "--" if sql else "#"
    if not text.startswith(prefix + " Databricks notebook source"):
        yield text, sql, 0
        return
    start = 1
    lines = text.splitlines()
    for i in range(1, len(lines) + 1):
        if i < len(lines) and not lines[i].startswith(prefix + " COMMAND ----------"):
            continue
        chunk = lines[start:i]
        language = sql
        magic = prefix + " MAGIC"
        if any(s.startswith(magic + " %") for s in chunk):
            body = [s[len(magic) + 1:] if s.startswith(magic) else "" for s in chunk]
            directive = next((s.strip() for s in body if s.strip()), "")
            if directive not in ("%sql", "%python"):
                if directive.split(maxsplit=1)[:1] == ["%run"]:
                    # Another notebook can replace any binding. Never open it.
                    yield None, False, start
                start = i + 1
                continue
            language = directive == "%sql"
            chunk = ["" if s.strip() == directive else s for s in body]
        if chunk:
            yield "\n".join(chunk), language, start
        start = i + 1


def graph():
    return {"nodes": [], "edges": [], "possible": []}


def assemble(inputs, skipped):
    data, fields = graph(), graph()
    writers = defaultdict(list)
    kinds, owners, outputs, refs = [], [], {}, {}
    partial = ambiguous = 0

    def node(name, kind, file, begin, end):
        num = len(kinds)
        if num >= 3000:
            raise OverflowError
        data["nodes"].append([file, begin, name, "definition", end])
        kinds.append(kind)
        return num

    def column(owner, key):
        pair = (owner, key)
        if pair not in refs:
            if len(refs) >= 10000:
                raise OverflowError
            refs[pair] = len(owners)
            owners.append(owner)
            file, line, name, _, end = data["nodes"][owner]
            fields["nodes"].append([file, line, f"{name}.{key}", "definition", end])
        return refs[pair]

    for file, item in enumerate(inputs):
        python = PythonScope()
        for text, sql, offset in cells(item["content"], item["path"].lower().endswith(".sql")):
            if text is None:
                python = PythonScope()
                partial += 1
                continue
            try:
                for result in (read_sql if sql else python.read_cell)(text, offset):
                    if not result:
                        partial += 1
                        continue
                    key = node(result.name or "Query", result.kind, file, result.line, result.end)
                    if result.name:
                        writers[result.name].append(key)
                    outputs[key] = result.flow
                    partial += int(result.flow.partial)
            except (SqlglotError, SyntaxError, ValueError, RecursionError):
                partial += 1
                if not sql:
                    python = PythonScope()  # A malformed cell may have rebound any name.

    sources = {}
    for target, flow in outputs.items():
        file, line, name, _, end = data["nodes"][target]
        resolved = {}
        for table in sorted(flow.inputs, key=lambda t: t or ""):
            matches = writers.get(table, [])
            if not table:
                ref = node("Unknown input", "Unresolved", file, line, end)
                data["possible"].append([ref, target, line, "dynamic-input"])
            elif len(matches) > 1:
                ambiguous += 1
                for ref in matches:
                    if ref != target:
                        data["possible"].append([ref, target, data["nodes"][ref][1], "multiple-writers"])
            elif matches == [target]:
                partial += 1  # A self-read has no distinct upstream writer in this scope.
            else:
                if not matches and table not in sources:
                    sources[table] = node(table, "Input", file, line, end)
                ref = matches[0] if matches else sources[table]
                resolved[table] = ref
                data["edges"].append([ref, target])
            if len(data["edges"]) + len(data["possible"]) > 16000:
                raise OverflowError
        for output, values in flow.fields.items():
            dest = column(target, output)
            for table, field in sorted(values):
                if table in resolved:
                    start = column(resolved[table], field)
                    fields["edges"].append([start, dest])
                    if len(fields["edges"]) > 20000:
                        raise OverflowError

    return dict(version=1, kind="lineage", scope=[s["path"] for s in inputs],
                hashes=[sha256(s["content"].encode()).hexdigest() for s in inputs],
                datasets=data, columns=fields, kinds=kinds, owners=owners,
                partial=partial, ambiguous=ambiguous, skipped=skipped)


if __name__ == "__main__":
    try:
        payload = json.loads(sys.stdin.buffer.readline())
        result = assemble(payload["inputs"], payload["skipped"])
        if not result["kinds"]:
            sys.exit(4)
        json.dump(result, sys.stdout, separators=(",", ":"))
    except Exception:
        sys.exit(1)  # Never print a traceback or any fragment of user SQL.
