"""Work Agenda projection for knot.text/1. Only the owner's checklist is mutable."""

import hashlib
import json
import re
import unicodedata
from datetime import datetime, timezone
from uuid import NAMESPACE_URL, UUID, uuid5

MARKER = "<!-- workbench-action/1 "
KINDS = {
    "commitment": "Personal commitment",
    "checkbox": "Unchecked box",
    "follow_up": "Inferred follow-up",
    "review": "Needs your judgement",
}
CHECKLIST = "urn:knot:note:" + str(uuid5(NAMESPACE_URL, "emacs-workbench/work-agenda/1"))
TITLE = "Work Agenda decisions"
HEADER = "# Work Agenda\n\nPriorities and decisions saved in Workbench.\n\n"
PRIORITIES = ("focus", "next", "later")
ROW = re.compile(
    r"- \[([ x])\] (Open|Review|Done|Dismissed) · (Focus|Next|Later) · (.+?)"
    r" <!-- ([a-f0-9]{64}) ([0-9T:+.-]+) -->"
)


def identity(document, page, quote):
    """Stay stable across reordering, ink edits and rephrased action titles."""
    anchor = " ".join(unicodedata.normalize("NFC", quote).casefold().split())
    return hashlib.sha256(f"{document}:{page}:{anchor}".encode()).hexdigest()


def text(model, record):
    return model["bodies"][record["body"]]["text"]


def action(model, note, body):
    """Bind the marker to its one verified, publisher-created transcription."""
    description, classification, footer = body.split("\n\n")
    if not footer.startswith(MARKER) or not footer.endswith(" -->"):
        raise ValueError("Unrecognised Work Agenda version")
    meta = json.loads(footer[len(MARKER):-4])
    doc, page, ink = meta["document"], meta["page"], meta["sha256"]
    start, length, number = meta["start"], meta["length"], meta["number"]
    kind = meta["kind"]
    if not (
        str(UUID(doc)) == doc and str(UUID(page)) == page and re.fullmatch("[a-f0-9]{64}", ink)
        and all(type(x) is int for x in (start, length, number))
        and start >= 0 and 0 < length <= 800 and number > 0
        and classification == f"{KINDS[kind]} · notebook page {number}"
        and 0 < len(description) <= 360 and description.isprintable()
        and 0 < len(note["title"]) <= 160 and note["title"].isprintable()
        and note["method"] in ("synthesis", "faithful_restatement")
    ):
        raise ValueError("Invalid Work Agenda action")
    pin, = note["sources"]
    source = model["sources"][pin["revision"]]
    expected = uuid5(NAMESPACE_URL, f"remarkable-knot-intake-v1:{doc}:{page}:{ink}:source")
    transcription = text(model, source)
    if (source["note"] != f"urn:knot:note:{expected}" or source.get("derivation")
            or source["verification"] != "NativeNote"
            or pin["sha256"] != source["sha256"] or pin["text_sha256"] != source["text_sha256"]
            or pin["character_offset"] != 0 or pin["quote"] != transcription
            or start + length > len(transcription)):
        raise ValueError("Mismatched notebook source")
    quote = transcription[start:start + length]
    if not quote.strip():
        raise ValueError("Missing evidence")
    return dict(
        id=identity(doc, page, quote), revision=note["revision"], title=note["title"],
        created=note["created_at"], why=description, kind=kind, page=number,
        quote=quote, source=source["title"], line=1 + transcription.count("\n", 0, start),
        status="review" if kind == "review" else "open", priority="next", changed=None,
    )


def actions(model):
    """Take the latest reading of each span without exposing unrelated notes."""
    items = {}
    for note in model["notes"].values():
        if not note.get("method"):
            continue
        body = text(model, note)
        if "\n\n<!-- workbench-action/" not in body:
            continue
        row = action(model, note, body)
        previous = items.get(row["id"])
        if not previous or (row["created"], row["revision"]) > (previous["created"], previous["revision"]):
            items[row["id"]] = row
    return items


def restore(model, items):
    """Refuse unrecognised checklist edits. Never regenerate over user content."""
    note = model["notes"].get(CHECKLIST)
    if not note:
        return None
    body = text(model, note)
    if (note["title"] != TITLE or note["format"] != "markdown" or note.get("method")
            or not body.startswith(HEADER)):
        raise ValueError("Unexpected checklist")
    for line in body[len(HEADER):].splitlines():
        match = ROW.fullmatch(line)
        if not match:
            raise ValueError("Unknown decision")
        tick, status, priority, title, key, changed = match.groups()
        item = items[key]
        if tick != ("x" if status == "Done" else " ") or item["changed"]:
            raise ValueError("Inconsistent decision")
        if datetime.fromisoformat(changed).tzinfo != timezone.utc:
            raise ValueError("Expected UTC decision time")
        item.update(status=status.lower(), priority=priority.lower(), changed=changed,
                    saved_title=title)
    if not body[len(HEADER):] or checklist(items) != body:
        raise ValueError("Unexpected checklist changes")
    return note["revision"]


def checklist(items):
    """Store only decisions, leaving untreated suggestions in their source notes."""
    lines = [HEADER]
    for key in sorted(items):
        row = items[key]
        if row["changed"]:
            title = row["saved_title"]
            tick = "x" if row["status"] == "done" else " "
            lines.append(f"- [{tick}] {row['status'].title()} · {row['priority'].title()} · "
                         f"{title} <!-- {key} {row['changed']} -->\n")
    return "".join(lines)


def decide(row, command):
    """The owner alone changes priority or resolves a suggestion."""
    status = row["status"]
    if status == "open" and command in PRIORITIES:
        if row["priority"] == command:
            return False
        row["priority"] = command
    elif command == "complete" and status == "open":
        row["status"] = "done"
    elif command == "accept" and status == "review":
        row["status"] = "open"
    elif command == "dismiss" and status in ("review", "open"):
        row["status"] = "dismissed"
    elif command == "reopen" and status in ("done", "dismissed"):
        row["status"] = "open" if status == "done" or row["kind"] != "review" else "review"
    else:
        raise ValueError("Decision not allowed")
    row["changed"] = datetime.now(timezone.utc).isoformat(timespec="microseconds")
    # This secondary note is Markdown. Keep action text literal, including links.
    row["saved_title"] = re.sub(r"([\\`*_\[\]<>!&])", r"\\\1", row["title"])
    return True


def agenda(client, root, request):
    """Use a fresh verified source and a compare-and-save even for a single tick."""
    if request.get("profile") != "work":
        return {"error": "Work Agenda requires the work profile"}
    _, model = client.snapshot(root)
    # Name only the failing stage. Validation errors can contain private text.
    try:
        items = actions(model)
    except (AttributeError, KeyError, TypeError, ValueError):
        return {"state": "invalid_evidence", "error": "Check the published notebook actions"}
    try:
        revision = restore(model, items)
    except (KeyError, TypeError, ValueError):
        return {"state": "invalid_checklist", "error": "Check Work Agenda decisions in KNOT"}
    if request["op"] == "agenda_update":
        row = items.get(request["id"])
        if (not row or request["revision"] != row["revision"]
                or request["expected"] != revision):
            return {"state": "conflict"}
        if decide(row, request["command"]):
            body = checklist(items)
            origin = dict(agent="Emacs Workbench", reason="Work Agenda decision")
            if revision:
                revision = client.save(root, CHECKLIST, body, expected=revision, **origin)
            else:
                revision = client.create(root, body, note=CHECKLIST, format="markdown",
                                         title=TITLE, **origin)
    for row in items.values():
        row.pop("saved_title", None)
    return {"state": "agenda", "expected": revision, "items": list(items.values())}
