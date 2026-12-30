"""Exercise the real protocol with only temporary native datasets."""

import json
import os
import runpy
import subprocess
import sys
import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path
from unittest.mock import patch
from uuid import uuid4

from knot.curating.candidates import publish_candidate
from knot.curating.provenance import source_pin
from knot.graph.knowledge import rebuild
from knot.interfaces import text_client
from knot.presentation.library_snapshot import build_snapshot
from knot.writing.examples import CONCEPT, build_examples
from knot.writing.notes import create_note, list_notes, read_note

BRIDGE = Path(__file__).resolve().parents[2] / "tools/knot_bridge.py"


class Bridge(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.ids = build_examples(self.root)

    def send(self, op="snapshot", **fields):
        request = dict(version=1, root=str(self.root), op=op) | fields
        result = subprocess.run(
            [sys.executable, "-I", BRIDGE],
            input=json.dumps(request),
            text=True,
            capture_output=True,
            check=True,
            env=dict(os.environ, KNOT_DATA_ROOT=str(self.root / "ignored")),
        )
        self.assertEqual("", result.stderr)
        return json.loads(result.stdout)

    def test_protocol_and_redirect(self):
        self.assertIn("error", self.send(version=2))
        self.assertIn("error", self.send(root="relative"))
        self.assertIn("error", self.send("review"))
        (self.root / "curation").symlink_to(self.root / "notes")
        result = self.send()
        self.assertIn("error", result)
        self.assertNotIn(str(self.root), str(result))

    def test_contract_precedes_reads_and_writes(self):
        run = runpy.run_path(str(BRIDGE))["run"]
        with patch.object(text_client, "CONTRACT", "knot.text/2"):
            for op in ("snapshot", "create", "save"):
                reply = run(dict(version=1, op=op, root=str(self.root)))
                self.assertEqual({"error"}, set(reply))
                self.assertIn("knot.text/1", reply["error"])
        with patch.object(text_client, "REVIEW_SAFE_WRITES", False):
            for op in ("snapshot", "create", "save"):
                reply = run(dict(version=1, op=op, root=str(self.root)))
                self.assertEqual({"error"}, set(reply))
                self.assertIn("review-safe writes", reply["error"])
        with patch.object(text_client, "save", None):
            self.assertIn("knot.text/1", run(dict(version=1, op="snapshot"))["error"])

    def test_missing_locations_do_not_fabricate_shared_passages(self):
        project_snapshot = runpy.run_path(str(BRIDGE))["project_snapshot"]
        model = build_snapshot(self.root, render_html=False)
        for claim in model["claims"].values():
            for pin in claim["evidence"]:
                pin["locator"] = {}
                pin.pop("character_offset", None)
        data = project_snapshot(model)
        pins = [pin for edge in data["edges"].values() for pin in edge.get("pins", [])]
        self.assertTrue(pins)
        self.assertTrue(all("shared" not in pin for pin in pins))

    def test_deltas_and_pins(self):
        initial = self.send()
        self.assertEqual(
            "unchanged", self.send(signature=initial["signature"])["state"]
        )
        model = initial["data"]
        claims = [
            row
            for row in model["edges"].values()
            if row["from"] == self.ids["project"]
            and row.get("to") == self.ids["concept"]
        ]
        self.assertEqual({"Accepted", "Unreviewed"}, {c["status"] for c in claims})
        for claim in claims:
            pin = claim["pins"][0]
            self.assertEqual(2, pin["shared"])
            self.assertEqual(self.ids["cited_revision"], pin["revision"])
            self.assertNotEqual(
                model["nodes"][self.ids["garden"]]["revision"], pin["revision"]
            )
        known = {
            name: {key: row["stamp"] for key, row in model[name].items()}
            for name in ("nodes", "sources", "edges")
        }
        known["bodies"] = {key: key for key in model["bodies"]}
        fresh = create_note(self.root, "Unrelated", title="Unrelated")
        delta = self.send(signature=initial["signature"], known=known)["data"]
        self.assertEqual([fresh["note"]], [k for k, v in delta["nodes"].items() if v])
        self.assertFalse(any(delta["edges"].values()))

    def test_projection_preserves_snapshot_and_rejects_missing_heads_and_ids(self):
        project_snapshot = runpy.run_path(str(BRIDGE))["project_snapshot"]
        model = build_snapshot(self.root, render_html=False)
        original = json.dumps(model, sort_keys=True)
        view = project_snapshot(model)
        self.assertEqual(original, json.dumps(model, sort_keys=True))
        self.assertEqual(self.send()["data"]["library_stamp"], view["library_stamp"])
        key = self.ids["garden"]
        head = model["notes"][key]["revision"]
        source = model["sources"].pop(head)
        with self.assertRaises((KeyError, ValueError)):
            project_snapshot(model)
        model["sources"][head] = source
        model["entities"][key] = dict(next(iter(model["entities"].values())), id=key)
        with self.assertRaisesRegex(ValueError, "node"):
            project_snapshot(model)

    def test_projection_checks_duplicate_edges_and_pin_locations(self):
        project_snapshot = runpy.run_path(str(BRIDGE))["project_snapshot"]
        model = build_snapshot(self.root, render_html=False)
        model["relations"] = list(model["relations"])
        model["relations"].append(model["relations"][0])
        with self.assertRaisesRegex(ValueError, "duplicate relationship"):
            project_snapshot(model)
        model["relations"].pop()
        pin = next(p for claim in model["claims"].values() for p in claim["evidence"])
        pin["quote"] = "No passage matches this synthetic quote."
        pin["locator"]["characterOffset"] = 0
        with self.assertRaisesRegex(ValueError, "passage"):
            project_snapshot(model)

    def test_bounded_requests_reconstruct_only_current_rows(self):
        # A full read with known blocks is necessary even on roots that
        # cannot safely use the fast, signature-only path.
        base = self.send()["data"]
        known = {key: base[key] for key in ("blocks", "question_stamp")}
        self.assertLess(len(json.dumps(known)), 4096)
        same = self.send(known=known)["data"]
        tables = ("nodes", "edges", "sources", "bodies")
        for table in tables:
            self.assertEqual(base[table].keys(), same[table].keys())
            self.assertTrue(all(row is None for row in same[table].values()))
        self.assertIsNone(same["question_input"])

        key = self.ids["garden"]
        head = base["nodes"][key]["revision"]
        body = base["bodies"][base["sources"][head]["body"]]
        saved = self.send("save", note=key, body=body + "\nPostscript.", expected=head)
        self.assertEqual("saved", saved["state"])
        change = self.send(known=known)["data"]
        full = self.send()["data"]
        self.assertEqual(full["blocks"], change["blocks"])
        self.assertNotEqual(base["blocks"], change["blocks"])
        self.assertEqual(saved["revision"], change["nodes"][key]["revision"])
        self.assertIn(self.ids["cited_revision"], change["sources"])
        for table in tables:
            merged = {
                k: base[table][k] if row is None else row
                for k, row in change[table].items()
            }
            self.assertEqual(full[table], merged)

    def test_bad_json_does_not_echo_content_or_paths(self):
        result = subprocess.run(
            [sys.executable, "-I", BRIDGE],
            input='{"invalid": "invented unclosed value',
            text=True,
            capture_output=True,
            check=True,
        )
        self.assertFalse(result.stderr)
        self.assertNotIn("invented", result.stdout)
        self.assertEqual(1, json.loads(result.stdout)["version"])
        self.assertIn("error", json.loads(result.stdout))
        (self.root / "notes/registry.json").write_text("{")
        failure = self.send()
        self.assertNotIn("data", failure)
        self.assertIn("error", failure)
        self.assertNotIn(str(self.root), failure["error"])

    def test_whole_utf8_responses_only(self):
        encode = runpy.run_path(str(BRIDGE))["encode_reply"]
        record = {"state": "snapshot", "data": ["λ" * 300, "private-fixture"]}
        size = len(encode(record, 4096))
        self.assertEqual(json.loads(encode(record, size)), dict(version=1, **record))
        refused = json.loads(encode(record, size - 1))
        self.assertEqual(set(refused), {"version", "error"})
        self.assertIn("limit", refused["error"])
        self.assertNotIn("private-fixture", str(refused))

    def test_large_request_rejected_before_parsing(self):
        limit = runpy.run_path(str(BRIDGE))["MAX_BYTES"]
        result = subprocess.run(
            [sys.executable, "-I", BRIDGE], input=b" " * (limit + 1),
            capture_output=True, check=True,
        )
        self.assertFalse(result.stderr)
        self.assertIn("limit", json.loads(result.stdout)["error"])

    def test_literal_and_unicode(self):
        text = "🌱\r\nWater conservation means using less water."
        note = create_note(self.root, text, entities=[CONCEPT])
        aid = "urn:knot:assertion:garden-definition"
        publish_candidate(
            self.root,
            {
                "id": aid,
                "predicate": "http://www.w3.org/2004/02/skos/core#definition",
                "subject": {"id": CONCEPT, "label": "Water conservation"},
                "object": {
                    "value": "using less water",
                    "label": "using less water",
                    "language": "en",
                },
                "agent": "urn:knot:agent:synthetic-test",
                "origin": "Explicit",
                "generated_at": datetime.now(timezone.utc).isoformat(),
                "rationale": "A fictional working definition.",
                "sources": [source_pin(self.root, note["revision"], text[3:], 3)],
            },
        )
        rebuild(self.root)
        model = self.send()["data"]
        edge = model["edges"][aid]
        self.assertEqual("attribute", edge["kind"])
        self.assertEqual("en", edge["literal"]["language"])
        self.assertNotIn("to", edge)
        self.assertNotIn("using less water", model["nodes"])
        self.assertEqual(text, model["bodies"][note["body_sha256"]])

    def test_safe_saves_and_idempotent_retry(self):
        key = "urn:knot:note:" + str(uuid4())
        fields = dict(note=key, body="🌱\r\n", format="org", title=None)
        first = self.send("create", **fields)
        self.assertEqual(first, self.send("create", **fields))
        self.assertEqual(9, len(list_notes(self.root)))
        self.assertEqual(fields["body"], read_note(self.root, key)["body"])
        self.assertIn("error", self.send("save", note=key, body="Missing base"))
        self.assertEqual(first["revision"], read_note(self.root, key)["revision"])
        update = self.send("save", note=key, body="Changed", expected=first["revision"])
        self.assertEqual("saved", update["state"])
        stale = self.send("save", note=key, body="Draft", expected=first["revision"])
        self.assertEqual("conflict", stale["state"])
        self.assertEqual("Changed", stale["current"]["body"])
        self.assertEqual(update["revision"], read_note(self.root, key)["revision"])
        curated = read_note(self.root, self.ids["curated"])
        result = self.send(
            "save", note=curated["note"], body="No", expected=curated["revision"]
        )
        self.assertIn("error", result)
        self.assertEqual(curated, read_note(self.root, curated["note"]))


if __name__ == "__main__":
    unittest.main()
