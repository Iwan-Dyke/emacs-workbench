"""Exercise both private pipes on synthetic data using KNOT's shipped JS engine."""

import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from knot.writing.examples import build_examples
from knot.writing.notes import create_note

TOOLS = Path(__file__).resolve().parents[2] / "tools"


@unittest.skipUnless(shutil.which("node"), "Questions requires Node")
class Questions(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        directory = tempfile.TemporaryDirectory()
        cls.addClassCleanup(directory.cleanup)
        cls.root = Path(directory.name)
        cls.ids = build_examples(cls.root)
        create_note(
            cls.root, "This body must stay out of the query pipe.", title="Extra"
        )
        cls.snapshot = cls.read_question_snapshot()["data"]
        cls.model = json.loads(cls.snapshot["question_input"])

    @classmethod
    def read_question_snapshot(cls, **extra):
        result = subprocess.run(
            [sys.executable, "-I", TOOLS / "knot_bridge.py"],
            input=json.dumps(
                dict(root=str(cls.root), op="snapshot", version=1, **extra)
            ),
            text=True,
            capture_output=True,
            check=True,
        )
        return json.loads(result.stdout)

    def send(self, spec=None, picker=None, **options):
        if spec is None:
            spec = {"ask": "claims"}
        if not isinstance(spec, str):
            spec = json.dumps(spec)
        packet = dict(model=self.model, spec=spec, version=1, picker=picker) | options
        result = subprocess.run(
            [
                shutil.which("node"),
                TOOLS / "knot_questions.cjs",
                self.snapshot["engines"],
            ],
            input=json.dumps(packet),
            text=True,
            capture_output=True,
            check=True,
            env={"LANG": "C.UTF-8"},
        )
        self.assertEqual("", result.stderr)
        return json.loads(result.stdout)

    def choose(self, spec, field, label):
        answer = self.send(spec, picker=field)
        matches = [row for row in answer["choices"] if row["name"] == label]
        self.assertEqual(1, len(matches))
        return matches[0]["spec"]

    def test_reports_missing_or_incompatible_contract_before_querying(self):
        with tempfile.TemporaryDirectory() as folder:
            for exports in (None, "{}", "{contract: 'knot.text/2'}", "{contract: 'knot.text/1'}"):
                if exports:
                    (Path(folder) / "text_client.js").write_text(f"module.exports = {exports};")
                result = subprocess.run(
                    [shutil.which("node"), TOOLS / "knot_questions.cjs", folder],
                    input=json.dumps(dict(version=1, spec="{}", model={"private": "example"})),
                    text=True, capture_output=True, check=True, env={"LANG": "C.UTF-8"},
                )
                self.assertEqual("", result.stderr)
                error = json.loads(result.stdout)["error"]
                self.assertIn("knot.text/1", error)
                self.assertNotIn(folder, error)

    def test_project_only_cited_heads_and_no_paths(self):
        self.assertTrue((Path(self.snapshot["engines"]) / "text_client.js").is_file())
        payload = self.snapshot["question_input"]
        self.assertNotIn("This body must stay", payload)
        self.assertNotIn(str(self.root), payload)
        self.assertNotIn("snapshotPath", payload)
        self.assertNotIn("body", self.model)
        self.assertEqual(
            set(self.model["sources"]),
            {
                pin["revision"]
                for c in self.model["claims"].values()
                for pin in c["evidence"]
            },
        )
        unchanged = self.read_question_snapshot(known={"question_stamp": self.snapshot["question_stamp"]})
        self.assertIsNone(unchanged["data"]["question_input"])
        note = self.snapshot["nodes"][self.ids["garden"]]
        self.assertIn("projects", note["theme_ids"])
        earlier = self.ids["cited_revision"]
        self.assertEqual(
            [earlier, note["revision"]], [h["revision"] for h in note["history"]]
        )
        self.assertEqual(self.ids["garden"], self.snapshot["sources"][earlier]["note"])
        self.assertIn("author", self.snapshot["sources"][earlier])
        self.assertIn(self.ids["project"], note["entities"])
        self.assertTrue(note["preview"].startswith("The community garden project"))

    def test_context_and_shared_pins(self):
        earlier = self.send({"ask": "earlier"})
        shared = self.send({"ask": "shared"})
        self.assertEqual(2, shared["total"])
        self.assertEqual(1, shared["passages"])
        self.assertEqual(2, len({row["id"] for row in shared["rows"]}))
        self.assertEqual({1}, {row["group"] for row in shared["rows"]})
        self.assertEqual(
            {row["id"] for row in shared["rows"]},
            {row["id"] for row in earlier["rows"]},
        )
        for row in shared["rows"]:
            pins = self.snapshot["edges"][row["id"]]["pins"]
            self.assertEqual(
                [self.ids["cited_revision"]], [pins[i]["revision"] for i in row["pins"]]
            )
        self.assertEqual(1, self.send({"ask": "shared", "review": "Accepted"})["total"])
        self.assertEqual(
            1, self.send({"ask": "earlier", "origin": "Inferred"})["total"]
        )
        self.assertEqual(
            2, self.send(dict(ask="citing", record=self.ids["garden"]))["total"]
        )
        self.assertTrue(
            self.send(dict(ask="about", record=self.ids["project"]))["total"]
        )

    def test_unlocated_quote_cannot_inflate_or_collapse_passage_count(self):
        model = json.loads(self.snapshot["question_input"])
        for claim in model["claims"].values():
            for pin in claim["evidence"]:
                pin.pop("locator", None)
                pin.pop("character_offset", None)
        answer = self.send({"ask": "claims"}, model=model)
        self.assertGreater(answer["total"], 0)
        self.assertNotIn("passages", answer)

    def test_branch_reverse_and_removal(self):
        spec = self.choose(None, "subject", "Any Project")
        spec = self.choose(spec, "predicate", "depends on")
        spec = self.choose(spec, "object", "Any Tool")
        spec = self.choose(spec, "via/0/0", "Outgoing → relates to")
        spec = self.choose(spec, "target/0", "Any Concept")
        answer = self.send(spec)
        self.assertEqual((2, 2), (answer["total"], answer["width"]))
        self.assertEqual([1, 1, 2, 2], [row["path"] for row in answer["rows"]])
        self.assertEqual([1, 2, 1, 2], [row["step"] for row in answer["rows"]])
        reverse = self.choose(spec, "via/1/0", "Incoming ← worked on")
        reverse = self.choose(reverse, "target/1", "Any Group")
        result = self.send(reverse)
        self.assertTrue(result["steps"][1]["reverse"])
        remaining = self.send(result["steps"][0]["remove"])
        self.assertTrue(remaining["steps"][0]["reverse"])
        self.assertEqual(2, remaining["width"])
        self.assertEqual(1, remaining["total"])
        empty = self.choose(reverse, "review", "Accepted")
        self.assertEqual(0, self.send(empty)["total"])
        self.assertEqual(2, self.send(self.send(empty, "review")["clear"])["total"])

    def test_presets_sparql_and_picker_search(self):
        spec = {"ask": "decisions"}
        result = self.send(spec)
        self.assertEqual(3, result["width"])
        self.assertEqual(1, result["total"])
        self.assertEqual(result["rows"], self.send(result["edit"])["rows"])
        self.assertIn("SELECT ", self.send(result["edit"], "sparql")["sparql"])
        self.assertEqual(2, self.send({"ask": "dependencies"})["total"])
        self.assertEqual(
            "Community garden project",
            self.send(picker="subject", search="garden project")["choices"][0]["name"],
        )
        model = json.loads(self.snapshot["question_input"])
        item = model["terms"][self.ids["project"]]
        item["aliases"].append("The allotment")
        item["types"].append("HintOnly")
        choices = self.send(picker="subject", search="allotment", model=model)[
            "choices"
        ]
        self.assertEqual([self.ids["project"]], [c["key"] for c in choices])
        self.assertEqual(
            0,
            self.send({"ask": "claims", "subject": "@HintOnly"}, model=model)["total"],
        )

    def test_literal_choices_keep_their_language_and_type(self):
        model = json.loads(self.snapshot["question_input"])
        original = next(iter(model["claims"].values()))
        for language in ("en", "cy"):
            key = "urn:knot:assertion:literal-" + language
            model["claims"][key] = dict(
                original,
                id=key,
                object={"literal": True, "value": "sample", "language": language},
            )
        choices = self.send(model=model, picker="object", search="sample")["choices"]
        self.assertEqual(2, len(choices))
        self.assertEqual(2, len({choice["key"] for choice in choices}))
        for choice in choices:
            self.assertEqual(1, self.send(choice["spec"], model=model)["total"])

    def test_limit_is_complete_paths_and_picker_is_not_sampled(self):
        model = json.loads(self.snapshot["question_input"])
        claims = model["claims"]
        example = next(
            c for c in claims.values() if c["predicate"].endswith("dependsOn")
        )
        for i in range(520):
            key = "urn:knot:assertion:sample-" + str(i)
            claims[key] = dict(example, id=key)
        spec = dict(
            ask="claims",
            predicate=example["predicate"],
            steps=[{"from": 0, "predicate": example["predicate"]}],
        )
        answer = self.send(spec, model=model)
        self.assertTrue(answer["partial"])
        self.assertEqual(500, answer["total"])
        self.assertEqual(24, len(answer["rows"]))
        final = self.send(spec, model=model, page=99)
        self.assertEqual(500, final["rows"][-1]["path"])
        self.assertEqual(2, final["rows"][-1]["step"])
        choices = self.send(spec, model=model, picker="subject")
        self.assertEqual(
            522,
            sum(
                row["count"]
                for row in choices["choices"]
                if not row["key"].startswith("@")
            ),
        )

    def test_picker_and_answers_clamp_independent_pages(self):
        answer = self.send(page=987)
        self.assertEqual(max(0, (answer["total"] - 1) // 12 * 12), answer["offset"])
        picker = self.send(picker="subject", page=987)
        self.assertEqual(max(0, (picker["total"] - 1) // 20 * 20), picker["offset"])
        self.assertNotIn("rows", picker)
        self.assertNotIn("choices", answer)
        empty = self.send(picker="subject", search="never-matches-wb-fixture", page=987)
        self.assertEqual([], empty["choices"])
        self.assertEqual(0, empty["offset"])

    def test_rejects_bad_requests_without_leaking_content(self):
        for result in [
            self.send(version=5),
            self.send(dict(ask="write")),
            self.send(dict(ask="claims", steps=[{"from": 2, "predicate": "bad"}])),
            self.send(picker="unknown"),
            self.send("secret example"),
        ]:
            self.assertEqual({"version", "error"}, set(result))
            self.assertNotIn("secret example", str(result))
            self.assertNotIn(str(self.root), str(result))


if __name__ == "__main__":
    unittest.main()
