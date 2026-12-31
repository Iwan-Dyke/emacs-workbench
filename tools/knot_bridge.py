"""One owner-local KNOT operation on stdin/stdout. No cache, server or logging."""

import io
import json
import re
import sys
from collections import defaultdict
from hashlib import sha256
from pathlib import Path

VERSION = 1
MAX_BYTES = 32 * 1024 * 1024
LIMIT = "KNOT transfer exceeds the 32 MiB limit"

# Drain the pipe before loading KNOT. Large stamp maps or drafts can fill
# the OS pipe while the Emacs caller is still sending its request.
if __name__ == "__main__":
    request_text = sys.stdin.buffer.read(MAX_BYTES + 1)

CONTRACT = "knot.text/1"
INCOMPATIBLE = f"Install KNOT with the {CONTRACT} contract and review-safe writes in the configured Python"
try:
    from knot.interfaces import text_client as client
except (ImportError, SyntaxError):
    client = None


def compatible():
    """Never probe dataset contents to discover which API is installed."""
    return (
        getattr(client, "CONTRACT", None) == CONTRACT
        and getattr(client, "REVIEW_SAFE_WRITES", False) is True
        and all(
            callable(getattr(client, name, None))
            for name in ("snapshot", "question_input", "passage", "local_name", "create", "save")
        )
        and all(
            isinstance(kind := getattr(client, name, None), type) and issubclass(kind, Exception)
            for name in ("Changed", "Incompatible", "IdentityTaken", "Conflict", "DerivedNote")
        )
        and isinstance(getattr(client, "ENGINE_DIRECTORY", None), Path)
        and isinstance(getattr(client, "WATCH", None), tuple)
    )


def digest(data):
    """An opaque Workbench row stamp. Source and revision IDs come from KNOT."""
    return sha256(data).hexdigest()


def excerpt(body):
    """One bounded, plain-text preview. Reader buffers get the exact body."""
    start = re.sub(r"^\s*(?:#+ |\*+ |#\+title:).*?(?:\n|$)", "", body[:500], flags=re.I)
    return " ".join(start.split())[:210]


def project_snapshot(model):
    """Keep viewer identities, not labels, as keys. Only layout indexes live here."""
    if model["manifest"]["schema_version"] != 1:
        raise ValueError("schema")
    nodes = project_nodes(model)
    sources = project_sources(model)
    bodies = {sha: value["text"] for sha, value in model["bodies"].items()}
    edges = project_edges(model, nodes)
    validate_passages(nodes, edges, sources, bodies)
    payload = json.dumps(client.question_input(model), ensure_ascii=False, separators=(",", ":"))
    return dict(
        nodes=nodes,
        edges=edges,
        sources=sources,
        bodies=bodies,
        **library_index(model, nodes, edges),
        question_stamp=digest(payload.encode()),
        question_input=payload,
        engines=str(client.ENGINE_DIRECTORY),
    )


def project_nodes(model):
    """Separate display metadata from the exact saved bodies."""
    nodes = {}
    for name, items in [("entity", model["entities"]), ("note", model["notes"])]:
        for key, item in items.items():
            if key in nodes or key != item["id"]:
                raise ValueError("node")
            nodes[key] = {
                "id": key,
                "type": name,
                "priority": model.get("graph_priorities", {}).get("records", {}).get(key),
                "title": item["title"],
                "edges": [],
                "aliases": item.get("aliases", []),
                "types": item.get("types", []),
                "themes": sorted(
                    {t["label"] for t in item.get("navigation", item)["themes"]}
                ),
                "kind": item.get("kind"),
                "revision": item.get("revision"),
                "qualification": item.get("qualification"),
                "method": item.get("method"),
                "pins": [
                    {k: pin[k] for k in ("revision", "character_offset", "quote")}
                    for pin in item.get("sources", [])
                ],
                "typing": item.get("typing", []),
            }
            if name == "note":
                nodes[key].update(
                    author=item.get("author"),
                    history=[
                        {
                            "revision": row["revision"],
                            "modified": row["modified_at"],
                            "author": row.get("author"),
                        }
                        for row in item["history"]
                    ],
                    entities=item["entities"],
                    theme_ids=[theme["id"] for theme in item["navigation"]["themes"]],
                    modified=item["modified_at"],
                    created=item["created_at"],
                    format=item["format"],
                    preview=excerpt(model["bodies"][item["body"]]["text"]),
                )
    return nodes


def project_sources(model):
    """Project revision metadata, including historic evidence."""
    sources = {}
    for revision, source in model["sources"].items():
        sources[revision] = {
            field: source.get(field)
            for field in (
                "title",
                "author",
                "note",
                "format",
                "body",
                "verification",
                "independence",
                "warnings",
                "citation_status",
            )
        }
        derivation = source.get("derivation")
        sources[revision]["derivation"] = (
            {"qualification": derivation.get("qualification", "")}
            if derivation
            else None
        )
    return sources


def project_edges(model, nodes):
    """Join claims to reviews and evidence, indexing both endpoint nodes."""
    edges = {}
    passages = defaultdict(set)
    reviews = defaultdict(list)
    for event in model["reviews"]:
        reviews[event["target"]].append(event)
    relations = list(model["relations"])
    for claim in model["claims"].values():
        if claim["object"]["literal"]:
            relations.append(
                {
                    "id": claim["id"],
                    "from": claim["subject"]["id"],
                    "kind": "attribute",
                    "label": client.local_name(claim["predicate"]),
                    "literal": claim["object"],
                }
            )
        for pin in claim["evidence"]:
            if location := client.passage(pin):
                passages[location].add(claim["id"])
    for relation in relations:
        key = relation["id"]
        if key in edges:
            raise ValueError("duplicate relationship")
        edge = edges[key] = dict(relation)
        if relation["kind"] in ("claim", "attribute"):
            claim = model["claims"][key]
            edge.update(
                {
                    k: claim.get(k)
                    for k in (
                        "predicate",
                        "rationale",
                        "origin",
                        "status",
                        "evidence_accounts",
                    )
                }
            )
            edge["reviews"] = reviews[key]
            edge["pins"] = [
                dict(pin, shared=len(passages[location]))
                if (location := client.passage(pin)) else dict(pin)
                for pin in claim["evidence"]
            ]
        for endpoint in {edge["from"], edge.get("to")} - {None}:
            nodes[endpoint]["edges"].append(key)
    return edges


def validate_passages(nodes, edges, sources, bodies):
    """Refuse missing revisions or pins that no longer match their text."""
    for item in [*nodes.values(), *edges.values()]:
        for pin in item.get("pins", []):
            text = bodies[sources[pin["revision"]]["body"]]
            location = client.passage(pin)
            if (location is not None and not text.startswith(pin["quote"], location[1])) or (
                location is None and pin["quote"] not in text
            ):
                raise ValueError("passage")
        if item.get("revision") and item.get("type") == "note":
            if sources[item["revision"]]["body"] not in bodies:
                raise ValueError("missing body")


def library_index(model, nodes, edges):
    """Order each adjacency list and build the shelf and screen label index."""
    for node in nodes.values():
        node["edges"].sort(
            key=lambda k: (edges[k]["kind"] != "claim", edges[k]["label"], k)
        )
    order = sorted(
        nodes, key=lambda k: (nodes[k]["type"], nodes[k]["title"].casefold(), k)
    )
    themes = sorted({t["label"] for t in model["themes"]})
    library = [
        (
            k,
            nodes[k]["title"],
            nodes[k]["type"],
            nodes[k]["themes"],
            nodes[k].get("theme_ids"),
            nodes[k].get("entities"),
            nodes[k].get("kind"),
            nodes[k].get("revision"),
            nodes[k]["aliases"],
            nodes[k]["types"],
            len(nodes[k]["edges"]),
        )
        for k in order
    ]
    shelf = [
        dict(
            id=t["id"],
            label=t["label"],
            folders=model.get("theme_folders", {}).get(t["id"], []),
        )
        for t in model["themes"]
    ]
    return dict(
        order=order,
        # Screen label priority only. Keep the exported record order intact.
        guides=sorted(
            (key for key in order if nodes[key]["priority"] or len(nodes[key]["edges"]) >= 2),
            key=lambda k: (
                {"landmark": 0, "important": 1}.get(nodes[k]["priority"], 2),
                -len(nodes[k]["edges"]),
            ),
        )[:64],
        themes=themes,
        shelf=shelf,
        library_stamp=digest(json.dumps([shelf, library]).encode()),
    )


# 48 complete digests keep the return trip below 4 KiB on ordinary paths.
# A changed block costs a few extra rows. Emacs retains rows with the same
# individual stamp even when their neighbour in the block has changed.
BLOCK_COUNT = 48


def delta(data, known):
    """Bound the request size without relying on timestamps or an on-disk cache."""
    if known.get("question_stamp") == data["question_stamp"]:
        data["question_input"] = None
    blocks = [[] for _ in range(BLOCK_COUNT)]
    for table in ("nodes", "edges", "sources", "bodies"):
        for key, row in data[table].items():
            stamp = key
            if table != "bodies":
                stamp = digest(json.dumps(row, sort_keys=True).encode())
                row["stamp"] = stamp
            bucket = int(digest(key.encode())[:8], 16) % BLOCK_COUNT
            blocks[bucket].append((table, key, stamp))
    previous = known.get("blocks") or []
    stamps = data["blocks"] = []
    for index, block in enumerate(blocks):
        fingerprint = digest(json.dumps(sorted(block)).encode())
        stamps.append(fingerprint)
        same = len(previous) == BLOCK_COUNT and previous[index] == fingerprint
        for table, key, stamp in block:
            # Keep accepting the original per-row v1 request.
            if same or known.get(table, {}).get(key) == stamp:
                data[table][key] = None


def snapshot_reply(root, request):
    current = client.snapshot(root, request.get("signature"))
    if current is None:
        return {"state": "unchanged"}
    signature, model = current
    data = project_snapshot(model)
    # A complete key set, with null for identical records in the named base.
    delta(data, request.get("known", {}))
    return dict(state="snapshot", data=data, watch=client.WATCH, signature=signature)


def write(root, request):
    key, body = request["note"], request["body"]
    if request["op"] == "create":
        revision = client.create(
            root, body, note=key, format=request["format"], title=request.get("title"),
            agent="Emacs Workbench", reason="Created in KNOT workspace",
        )
    else:
        expected = request.get("expected")
        if not isinstance(expected, str) or not expected:
            return {"error": "An observed note revision is required"}
        revision = client.save(
            root, key, body, expected=expected, agent="Emacs Workbench",
            reason="Edited in KNOT workspace",
        )
    return dict(state="saved", note=key, revision=revision)


def run(request):
    if request["version"] != VERSION:
        return {"error": "Incompatible protocol"}
    if not compatible():
        return {"error": INCOMPATIBLE}
    path = Path(request["root"])
    try:
        if request["op"] in ("agenda", "agenda_update", "agenda_sync"):
            # -I excludes the script directory. Load only our adjacent adapter.
            sys.path.insert(0, str(Path(__file__).resolve().parent))
            try:
                from knot_agenda import agenda
            finally:
                sys.path.pop(0)
            return agenda(client, path, request)
        if request["op"] == "snapshot":
            return snapshot_reply(path, request)
        if request["op"] in ("create", "save"):
            return write(path, request)
        return {"error": "Unsupported operation"}
    except client.Incompatible:
        return {"error": INCOMPATIBLE}
    except client.Changed:
        return {"error": "Dataset changed during read"}
    except client.IdentityTaken:
        if request["op"] == "agenda_update":
            return {"state": "conflict"}
        return {"error": "Identity already exists. Inspect Library before retrying"}
    except client.DerivedNote:
        return {"error": "Use KNOT curation for derived notes"}
    except client.Conflict as conflict:
        if request["op"] == "agenda_update":
            return {"state": "conflict"}
        return dict(state="conflict", current=conflict.current)


def encode_reply(result, limit=MAX_BYTES):
    """Stage one bounded UTF-8 envelope. Never publish a prefix of a snapshot."""
    encoder = json.JSONEncoder(ensure_ascii=False, separators=(",", ":"))
    output = io.BytesIO()
    for piece in encoder.iterencode(dict(version=VERSION, **result)):
        remaining = limit - output.tell()
        if len(piece) > remaining or len(encoded := piece.encode("utf-8")) > remaining:
            return encoder.encode(dict(version=VERSION, error=LIMIT)).encode("utf-8")
        output.write(encoded)
    return output.getvalue()


if __name__ == "__main__":
    try:
        if len(request_text) > MAX_BYTES:
            result = {"error": LIMIT}
        else:
            result = run(json.loads(request_text.decode("utf-8")))
    except (json.JSONDecodeError, UnicodeError):
        result = {"error": "Incomplete or invalid dataset JSON"}
    except OSError:
        result = {"error": "Dataset file unavailable"}
    except Exception:
        # Parser/validation exceptions can contain source text and paths.
        result = {"error": "KNOT validation failed or incompatible API"}
    try:
        response = encode_reply(result)
    except (TypeError, ValueError, RecursionError):
        response = encode_reply({"error": "KNOT validation failed or incompatible API"})
    sys.stdout.buffer.write(response)
