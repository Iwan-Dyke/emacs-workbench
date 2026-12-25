"""One owner-local KNOT operation on stdin/stdout. No cache, server or logging."""

import json
import re
import sys
from collections import defaultdict
from inspect import signature
from pathlib import Path

VERSION = 1

# Drain the pipe before loading KNOT. Large stamp maps or drafts can fill
# the OS pipe while the Emacs caller is still sending its request.
if __name__ == "__main__":
    request_text = sys.stdin.read()

try:
    from knot.presentation import library_snapshot
    from knot.presentation.library_snapshot import build_snapshot, input_signature
    from knot.shared.datasets import resolve_data_root
    from knot.shared.storage import DATASET_DIRECTORIES, digest
    from knot.shared.vocabulary import local_name
    from knot.writing.datasets import is_dataset
    from knot.writing.notes import create_note, read_note, save_note
except ImportError:
    if __name__ != "__main__":
        raise
    json.dump(
        {"version": VERSION, "error": "KNOT unavailable in configured Python"},
        sys.stdout,
    )
    raise SystemExit


def questions(model):
    """Inputs for KNOT's pure Questions engine, from this exact snapshot.

    Keep note bodies, private paths and uncited records out of the Node pipe.
    The UI treats this as opaque. Pin indices refer to the same evidence order.
    """
    claims, sources, notes, terms = {}, {}, {}, {}
    for key, claim in model["claims"].items():
        row = claims[key] = {
            field: claim[field]
            for field in (
                "id",
                "lifecycle",
                "subject",
                "predicate",
                "object",
                "status",
                "origin",
            )
        }
        row["evidence"] = []
        for pin in claim["evidence"]:
            revision = pin["revision"]
            row["evidence"].append(
                {
                    field: pin[field]
                    for field in ("revision", "quote", "locator", "character_offset")
                    if field in pin
                }
            )
            note = model["sources"][revision].get("note")
            sources[revision] = {"note": note}
            if note in model["notes"]:
                notes[note] = {"revision": model["notes"][note]["revision"]}
        for term in (claim["subject"], claim["object"]):
            if not term.get("literal") and term["id"] in model["entities"]:
                item = model["entities"][term["id"]]
                terms[term["id"]] = {
                    "title": item["title"],
                    "aliases": item.get("aliases", []),
                    "types": item.get("types", []),
                }
    return json.dumps(
        dict(
            claims=claims,
            sources=sources,
            notes=notes,
            terms=terms,
            query_types=model.get("query_types", {}),
        ),
        ensure_ascii=False,
        separators=(",", ":"),
    )


def excerpt(body):
    """One bounded, plain-text preview. Reader buffers get the exact body."""
    start = re.sub(r"^\s*(?:#+ |\*+ |#\+title:).*?(?:\n|$)", "", body[:500], flags=re.I)
    return " ".join(start.split())[:210]


def project(model):
    """Keep viewer identities, not labels, as keys. Only layout indexes live here."""
    if model["manifest"]["schema_version"] != 1:
        raise ValueError("schema")
    nodes = project_nodes(model)
    sources = project_sources(model)
    bodies = {sha: value["text"] for sha, value in model["bodies"].items()}
    edges = project_edges(model, nodes, sources, bodies)
    validate_passages(nodes, edges, sources, bodies)
    payload = questions(model)
    return dict(
        nodes=nodes,
        edges=edges,
        sources=sources,
        bodies=bodies,
        **library_index(model, nodes, edges),
        question_stamp=digest(payload.encode()),
        question_input=payload,
        engines=str(Path(library_snapshot.__file__).resolve().parent),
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


def project_edges(model, nodes, sources, bodies):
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
                    "label": local_name(claim["predicate"]),
                    "literal": claim["object"],
                }
            )
        for pin in claim["evidence"]:
            passages[passage(pin, sources, bodies)].add(claim["id"])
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
                dict(pin, shared=len(passages[passage(pin, sources, bodies)]))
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
            offset = pin.get(
                "character_offset", pin.get("locator", {}).get("characterOffset")
            )
            if offset is not None and not text.startswith(pin["quote"], int(offset)):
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


def passage(pin, sources, bodies):
    revision = pin["revision"]
    quote = pin["quote"]
    offset = pin["locator"].get("characterOffset")
    if offset is None:
        text = bodies[sources[revision]["body"]]
        offset = text.index(quote)
        # With no exact locator, repeated text cannot prove a shared passage.
        if text.find(quote, offset + 1) != -1:
            return pin["id"]
    return revision, int(offset), quote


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


def snapshot(root, request):
    before = input_signature(root)
    if before == request.get("signature"):
        return {"state": "unchanged"}
    model = build_snapshot(root, render_html=False)
    if input_signature(root) != before:
        return {"error": "Dataset changed during read"}
    data = project(model)
    # A complete key set, with null for identical records in the named base.
    # Never persist a second copy of the dataset.
    delta(data, request.get("known", {}))
    directories = [
        *DATASET_DIRECTORIES,
        "notes/revisions",
        "sources/revisions",
        "reviews/events",
    ]
    return dict(
        state="snapshot",
        data=data,
        watch=directories,
        signature=before if model["manifest"]["fingerprint_covers_sources"] else None,
    )


def write(root, request):
    """Only ordinary native notes. Let KNOT own all validation and locking."""
    key = request["note"]
    body = request["body"]
    expected = request.get("expected")
    if not isinstance(body, str):
        raise ValueError("body")
    if request["op"] == "create":
        try:
            saved = create_note(
                root,
                body,
                note_id=key,
                format=request["format"],
                title=request["title"],
                agent="Emacs Workbench",
                reason="Created in KNOT workspace",
            )
        except ValueError as exc:
            if str(exc) != "Note identifier already exists":
                raise
            saved = read_note(root, key)
            if (
                saved["parent"]
                or saved.get("derivation")
                or saved["body"] != body
                or saved["format"] != request["format"]
                or saved["title"] != request["title"]
                or saved["agent"] != "Emacs Workbench"
            ):
                return {
                    "error": "Identity already exists. Inspect Library before retrying"
                }
    else:
        if not isinstance(expected, str) or not expected:
            return {"error": "An observed note revision is required"}
        current = read_note(root, key)
        if current.get("derivation") is not None:
            return {"error": "Use KNOT curation for derived notes"}
        try:
            saved = save_note(
                root,
                key,
                body,
                expected=expected,
                agent="Emacs Workbench",
                reason="Edited in KNOT workspace",
            )
        except ValueError:
            latest = read_note(root, key)
            if latest["revision"] == expected:
                return {"error": "Edit rejected. Check declarations and source pins"}
            return dict(
                state="conflict",
                current={
                    k: latest[k]
                    for k in (
                        "body",
                        "revision",
                        "format",
                        "title",
                    )
                },
            )
    return dict(state="saved", note=key, revision=saved["revision"])


def run(request):
    if request["version"] != VERSION:
        return {"error": "Incompatible protocol"}
    if "render_html" not in signature(build_snapshot).parameters:
        return {"error": "KNOT needs the text snapshot update"}
    path = Path(request["root"])
    if (
        not path.is_absolute()
        or path != resolve_data_root(path)
        or not is_dataset(path)
    ):
        return {"error": "Missing or redirected dataset"}
    if request["op"] == "snapshot":
        return snapshot(path, request)
    if request["op"] in ("create", "save"):
        return write(path, request)
    return {"error": "Unsupported operation"}


if __name__ == "__main__":
    try:
        result = run(json.loads(request_text))
    except json.JSONDecodeError:
        result = {"error": "Incomplete or invalid dataset JSON"}
    except OSError:
        result = {"error": "Dataset file unavailable"}
    except Exception:
        # Parser/validation exceptions can contain source text and paths.
        result = {"error": "KNOT validation failed or incompatible API"}
    sys.stdout.write(
        json.dumps(dict(version=VERSION, **result), ensure_ascii=False, separators=(",", ":"))
    )
