"""Exercise the real KNOT contract, including private reads and stale writes."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from uuid import uuid4

from knot.interfaces import task_client
from knot.writing.examples import build_examples
from knot.writing.notes import create_note, list_notes, note_history, read_note, save_note

HERE = Path(__file__).resolve().parent
BRIDGE = HERE.parents[1] / "tools/knot_bridge.py"
sys.path.insert(0, str(HERE))
from agenda_fixture import dataset_repository, page, populate
sys.path.insert(0, str(BRIDGE.parent))
from knot.presentation.task_records import CHECKLIST, TITLE
from knot_agenda import agenda


class TestAgenda(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        build_examples(self.root)

    def send(self, op="agenda", **fields):
        result = subprocess.run(
            [sys.executable, "-I", "-B", BRIDGE],
            input=json.dumps(dict(op=op, version=1, root=str(self.root), profile="work") | fields),
            text=True, capture_output=True, check=True,
            env=dict(os.environ, KNOT_DATA_ROOT="/unselected", GIT_ALLOW_PROTOCOL="file",
                     GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1"),
        )
        self.assertEqual("", result.stderr)
        self.assertNotIn(str(self.root), result.stdout)
        return json.loads(result.stdout)

    def send_decision(self, response, item, command, **fields):
        return self.send("agenda_update", **(dict(expected=response["expected"], id=item["id"],
                            revision=item["revision"], command=command) | fields))

    def test_scope_and_ordinary_notes(self):
        create_note(self.root, "Unrelated secret\n\n<!-- workbench-action/1 {} -->")
        self.assertEqual([], self.send()["items"])
        for profile in ("personal", None):
            self.assertIn("error", self.send(profile=profile))
        self.assertNotIn(CHECKLIST, {n["note"] for n in list_notes(self.root)})

    def test_decisions_survive_restarts_without_rewriting_sources(self):
        populate(self.root)
        initial = {n["note"]: n["revision"] for n in list_notes(self.root)}
        snapshot = self.send()
        self.assertIsNone(snapshot["expected"])
        self.assertEqual(6, sum(i["status"] == "open" for i in snapshot["items"]))
        self.assertEqual(2, sum(i["status"] == "review" for i in snapshot["items"]))
        row = next(i for i in snapshot["items"] if i["title"].startswith("Send the revised"))
        self.assertEqual((12, 3), (row["page"], row["line"]))
        self.assertTrue(row["quote"].startswith("I’ll"))
        self.assertNotIn("Other business", str(snapshot))
        focus = self.send_decision(snapshot, row, "focus")
        self.assertEqual("conflict", self.send_decision(snapshot, row, "complete")["state"])
        self.assertEqual(focus["expected"], self.send_decision(focus, row, "focus")["expected"])
        done = self.send_decision(focus, row, "complete")
        self.assertEqual(done, self.send())
        body = read_note(self.root, CHECKLIST)["body"]
        self.assertIn("- [x] Done · Focus · Send the revised launch brief", body)
        self.assertNotIn("I’ll", body)
        self.assertEqual(2, len(note_history(self.root, CHECKLIST)))
        reopened = self.send_decision(done, row, "reopen")
        self.assertEqual("open", next(r for r in reopened["items"] if r["id"] == row["id"])["status"])
        self.assertEqual(initial, {n["note"]: n["revision"] for n in list_notes(self.root)
                                   if n["note"] != CHECKLIST})

    def test_completion_note_round_trips_or_stops_before_an_old_client_can_drop_it(self):
        populate(self.root)
        snapshot = self.send()
        row = next(i for i in snapshot["items"] if i["status"] == "open")
        note = "Shared the revised version ✓"
        result = self.send_decision(snapshot, row, "complete", completion_note=note)
        if not hasattr(task_client, "COMPLETION_NOTE_LIMIT"):
            self.assertEqual(result["state"], "incompatible_tasks")
            self.assertEqual(self.send(), snapshot)
            return
        self.assertEqual(snapshot["note_limit"], 500)
        self.assertEqual(result, self.send())
        done = next(item for item in result["items"] if item["id"] == row["id"])
        self.assertEqual((done["status"], done["completion_note"]), ("done", note))
        self.assertEqual(self.send_decision(snapshot, row, "complete", completion_note="late")["state"],
                         "conflict")
        fresh = self.send_decision(result, done, "reopen")
        reopened = next(item for item in fresh["items"] if item["id"] == row["id"])
        self.assertNotIn("completion_note", reopened)

    def test_work_sync_only_after_explicit_review_of_the_exact_dataset(self):
        snapshot = self.send()
        if not snapshot.get("sync_available"):
            from importlib.util import find_spec
            self.assertIsNone(find_spec("knot.interfaces.sync_client"))
            self.assertEqual(self.send("agenda_sync", sync="preview")["state"], "sync_unsupported")
            return
        self.assertEqual(self.send("agenda_sync", sync="preview")["state"], "sync_setup")
        with tempfile.TemporaryDirectory() as folder:
            populate(self.root)
            git = dataset_repository(self.root, Path(folder) / "synthetic.git")
            before = git("rev-parse", "@{upstream}")
            snapshot = self.send()
            row = next(i for i in snapshot["items"] if i["status"] == "open")
            saved = self.send_decision(snapshot, row, "complete", completion_note="Sent privately")
            self.assertEqual(self.send("agenda_sync", sync="pull")["state"], "sync_dirty")
            self.assertEqual(self.send(), saved)
            preview = self.send("agenda_sync", sync="preview")
            self.assertEqual(preview["state"], "sync_review")
            self.assertEqual(preview["notes"], [TITLE])
            self.assertIn("registry.json", preview["changes"])
            self.assertNotIn("Sent privately", str(preview))
            self.assertIn("error", self.send("agenda_sync", sync="push", profile="personal",
                                              token=preview["token"]))
            (self.root / "another.md").write_text("Other local work")
            self.assertEqual(self.send("agenda_sync", sync="push", token=preview["token"])["state"],
                             "sync_changed")
            self.assertEqual(git("diff", "--cached", "--name-only"), "")
            self.assertEqual(git("rev-parse", "@{upstream}"), before)
            again = self.send("agenda_sync", sync="preview")
            self.assertIn("another.md", again["changes"])
            self.assertEqual(self.send("agenda_sync", sync="push", token=again["token"])["state"],
                             "sync_pushed")
            self.assertEqual(git("rev-parse", "HEAD"), git("rev-parse", "@{upstream}"))
            self.assertEqual(self.send("agenda_sync", sync="preview")["state"], "sync_clean")
            self.assertEqual(self.send("agenda_sync", sync="pull")["state"], "sync_pulled")
            self.assertEqual(self.send(), saved)
            # A second checkout sees the actual explanation. Its decision only
            # reaches this Agenda after an explicit pull and a fresh projection.
            peer = (Path(folder) / "second-checkout").resolve()
            git("clone", "-b", "main", Path(folder) / "synthetic.git", peer)
            self.assertEqual(task_client.project(peer)["items"], saved["items"])
            reopened = task_client.project(peer, dict(
                id=row["id"], revision=row["revision"], expected=saved["expected"], command="reopen"))
            git("-C", peer, "add", ".")
            git("-C", peer, "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                "commit", "-m", "Reopen from second checkout")
            git("-C", peer, "push")
            self.assertEqual(self.send(), saved)
            self.assertEqual(self.send("agenda_sync", sync="pull")["state"], "sync_pulled")
            refreshed = self.send()
            self.assertEqual(refreshed["expected"], reopened["expected"])
            restored = next(item for item in refreshed["items"] if item["id"] == row["id"])
            self.assertEqual(restored["status"], "open")
            self.assertNotIn("completion_note", restored)

    def test_explicit_task_from_conversation_appears_once_and_reopens(self):
        create_note(self.root, "* TODO Historical draft", format="org")
        source = create_note(self.root, "I will prepare a demonstration.", title="Planning conversation")
        task = task_client.create_task(
            self.root, entity="urn:knot:entity:" + str(uuid4()),
            title="Prepare a demonstration", why="Explicit commitment", kind="commitment",
            source_revision=source["revision"], quote=source["body"], character_offset=0,
            agent="Fixture",
        )
        initial = self.send()
        row, = initial["items"]
        self.assertEqual(task["entity"], row["entity"])
        self.assertIsNone(row["page"])
        done = self.send_decision(initial, row, "complete")
        self.assertEqual(done, self.send())
        self.assertEqual("done", task_client.project(self.root)["items"][0]["status"])
        self.assertEqual("conflict", self.send_decision(initial, row, "reopen")["state"])
        reopened = self.send_decision(done, row, "reopen")
        self.assertEqual("open", reopened["items"][0]["status"])
        self.assertEqual(source, read_note(self.root, source["note"]))

    def test_mixed_projection_preserves_existing_done_and_dismissed_decisions(self):
        populate(self.root)
        before = self.send()
        done_item = next(x for x in before["items"] if x["status"] == "open")
        focus = self.send_decision(before, done_item, "focus")
        done = self.send_decision(focus, done_item, "complete")
        review_item = next(x for x in done["items"] if x["status"] == "review")
        dismissed = self.send_decision(done, review_item, "dismiss")
        source = create_note(self.root, "I will prepare a demonstration.", title="Planning conversation")
        task_args = dict(
            entity="urn:knot:entity:" + str(uuid4()), title="Prepare a demonstration",
            why="Explicit commitment", kind="commitment", source_revision=source["revision"],
            quote=source["body"], character_offset=0, agent="Fixture")
        new_task = task_client.create_task(self.root, **task_args)
        self.assertEqual(new_task, task_client.create_task(self.root, **task_args))
        combined = self.send()
        rows = {r["id"]: r for r in combined["items"]}
        self.assertEqual(("done", "focus"), (rows[done_item["id"]]["status"], rows[done_item["id"]]["priority"]))
        self.assertEqual("dismissed", rows[review_item["id"]]["status"])
        self.assertEqual(dismissed["expected"], combined["expected"])
        self.assertEqual(9, len(rows))
        completed = self.send_decision(combined, new_task, "complete")
        self.assertEqual("done", next(r["status"] for r in task_client.project(self.root)["items"]
                                     if r["id"] == new_task["id"]))
        reopened = self.send_decision(completed, review_item, "reopen")
        self.assertEqual("review", next(r["status"] for r in reopened["items"] if r["id"] == review_item["id"]))
        reopened = self.send_decision(reopened, done_item, "reopen")
        self.assertEqual(("open", "focus"), next((r["status"], r["priority"]) for r in reopened["items"]
                                                if r["id"] == done_item["id"]))
        self.assertEqual(source, read_note(self.root, source["note"]))

    def test_review_requires_a_decision(self):
        populate(self.root)
        current = self.send()
        row = next(r for r in current["items"] if r["status"] == "review")
        for command in ("complete", "focus", "invent"):
            self.assertIn("error", self.send_decision(current, row, command))
        skipped = self.send_decision(current, row, "dismiss")
        restored = self.send_decision(skipped, row, "reopen")
        accepted = self.send_decision(restored, row, "accept")
        later = self.send_decision(accepted, row, "later")
        final = next(r for r in later["items"] if r["id"] == row["id"])
        self.assertEqual(("open", "later"), (final["status"], final["priority"]))
        self.assertEqual(later, self.send())

    def test_revised_page_preserves_decision_and_refuses_old_evidence(self):
        pid = str(uuid4())
        rows = [("commitment", "Send list", "I’ll send the list", "A promise.")]
        page(self.root, 1, "Original", rows, page_id=pid)
        original = self.send()
        row, = original["items"]
        done = self.send_decision(original, row, "complete")
        page(self.root, 4, "Reordered", [("commitment", "Send checklist", row["quote"], row["why"])],
             page_id=pid, ink="edited")
        updated = self.send()
        changed, = updated["items"]
        self.assertEqual((row["id"], "done", 4), (changed["id"], changed["status"], changed["page"]))
        self.assertEqual("conflict", self.send_decision(done, row, "reopen")["state"])
        self.assertEqual(updated, self.send())

    def test_malformed_source_marker_cannot_create_an_item(self):
        row = ("review", "Confirm date", "Date?", "No owner.")
        page(self.root, 10, "Edited", [row], transform=lambda meta: meta.update(start=300))
        response = self.send()
        self.assertEqual("invalid_evidence", response["state"])
        self.assertNotIn("Confirm date", str(response))
        self.assertNotIn(CHECKLIST, {n["note"] for n in list_notes(self.root)})

    def test_wrong_source_digest_is_not_treated_as_a_valid_action(self):
        from unittest.mock import patch
        populate(self.root)
        model = task_client.snapshot(self.root)
        row = next(n for n in model["notes"].values() if n["title"] == "Book the rehearsal room")
        row["sources"][0]["text_sha256"] = "0" * 64
        with patch.object(task_client, "snapshot", return_value=model):
            response = agenda(task_client, self.root, dict(profile="work", op="agenda"))
        self.assertEqual("invalid_evidence", response["state"])
        self.assertNotIn(row["title"], str(response))

    def test_checklist_collision_is_never_overwritten(self):
        saved = create_note(self.root, "A private draft", note_id=CHECKLIST, title=TITLE)
        response = self.send()
        self.assertEqual("invalid_checklist", response["state"])
        self.assertNotIn("private draft", str(response))
        self.assertEqual(saved["revision"], read_note(self.root, CHECKLIST)["revision"])

    def test_intervening_save_cannot_be_overwritten_or_disclosed(self):
        from unittest.mock import patch
        populate(self.root)
        initial = self.send()
        item = next(i for i in initial["items"] if i["status"] == "open")
        confirmed = self.send_decision(initial, item, "later")
        real = task_client.save_note

        def race(root, note, body, **kwargs):
            save_note(root, note, "Owner draft", expected=kwargs["expected"])
            return real(root, note, body, **kwargs)

        with patch.object(task_client, "save_note", race):
            reply = agenda(task_client, self.root, dict(profile="work", op="agenda_update", id=item["id"],
                   revision=item["revision"], command="complete", expected=confirmed["expected"]))
        self.assertEqual("conflict", reply["state"])
        self.assertIn("error", self.send())
        self.assertEqual("Owner draft", read_note(self.root, CHECKLIST)["body"])


if __name__ == "__main__":
    unittest.main()
