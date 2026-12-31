"""Synthetic producer for the supervised workbench-action/1 publisher contract."""

import hashlib
import json
import os
import subprocess
from uuid import NAMESPACE_URL, uuid5

from knot.curating.provenance import source_pin
from knot.writing.notes import create_note


def dataset_repository(root, remote):
    """Link a fresh synthetic fixture only to a disposable local bare repository."""
    def git(*args):
        return subprocess.check_output(
            ["git", "-C", root, *args], text=True, stderr=subprocess.PIPE,
            env=dict(os.environ, GIT_ALLOW_PROTOCOL="file", GIT_CONFIG_GLOBAL=os.devnull,
                     GIT_CONFIG_NOSYSTEM="1")).strip()

    git("init", "-b", "main")
    git("config", "user.email", "fixture@example.invalid")
    git("config", "user.name", "Fixture")
    git("init", "--bare", remote)
    git("remote", "add", "origin", remote)
    git("add", ".")
    git("commit", "-m", "Synthetic dataset")
    git("push", "-u", "origin", "main")
    return git


def page(root, number, caption, rows, *, ink="first", page_id=None, transform=None):
    document = "10000000-0000-4000-8000-000000000001"
    page_id = page_id or str(uuid5(NAMESPACE_URL, "sample-page-" + str(number)))
    sha = hashlib.sha256(ink.encode()).hexdigest()
    key = str(uuid5(NAMESPACE_URL, f"remarkable-knot-intake-v1:{document}:{page_id}:{sha}:source"))
    transcription = "\n".join([caption, "✓ Other business"] + [row[2] for row in rows])
    source = create_note(root, transcription, title=caption, note_id="urn:knot:note:" + key)
    pin = source_pin(root, source["revision"], transcription, 0)
    for kind, title, quote, why in rows:
        label = {"commitment": "Personal commitment", "checkbox": "Unchecked box",
                 "follow_up": "Inferred follow-up", "review": "Needs your judgement"}[kind]
        meta = dict(document=document, page=page_id, sha256=sha, number=number,
                    start=transcription.index(quote), length=len(quote), kind=kind)
        if transform:
            transform(meta)
        body = (f"{why}\n\n{label} · notebook page {number}\n\n"
                f"<!-- workbench-action/1 {json.dumps(meta, separators=(',', ':'))} -->")
        create_note(root, body, title=title, author="Fixture", agent="Fixture",
                    derivation={"method": "synthesis", "qualification": label, "sources": [pin]})
    return source


def populate(root):
    page(root, 12, "Launch planning", [
        ("commitment", "Send the revised launch brief",
         "I’ll send the revised launch brief before the planning session.",
         "You offered to send the updated brief to the group."),
        ("checkbox", "Book the rehearsal room", "[ ] Book the rehearsal room",
         "An open checkbox for the next rehearsal."),
        ("follow_up", "Share the handover checklist",
         "The next shift is waiting for my handover checklist.",
         "The next shift is waiting for something you own."),
    ])
    page(root, 14, "Team catch-up", [
        ("review", "Check access to the workshop", "Workshop access?",
         "The question names no owner. Check whether this is yours."),
        ("checkbox", "Confirm the support rota", "[ ] Confirm the support rota",
         "An unchecked line on the support plan."),
        ("commitment", "Draft the pilot update", "I will draft the pilot update.",
         "You volunteered to prepare the update."),
    ])
    page(root, 17, "Planning notes", [
        ("review", "Arrange a follow-up with the design team", "Follow up with design?",
         "It is unclear whether you or the project lead should arrange this."),
        ("follow_up", "Send feedback on the prototype", "I owe the team feedback on the prototype.",
         "You recorded that the team is waiting for your feedback."),
    ])
