"""Construct only disposable, synthetic Workbench integration fixtures."""

import sys
from datetime import datetime, timezone
from pathlib import Path

from knot.curating.candidates import prepare_candidate, publish_candidate
from knot.curating.provenance import source_pin
from knot.graph.knowledge import rebuild
from knot.graph.rdf import VOCAB
from knot.writing.examples import PROJECT, TANK, build_examples
from knot.writing.notes import create_note, save_note


def publish(root):
    text = "The Community garden project depends on the Rainwater tank."
    note = create_note(root, text, title="Tank inspection", entities=[PROJECT, TANK])
    candidate = {
        "id": "urn:knot:assertion:garden-inspection",
        "subject": {"id": PROJECT, "label": "Community garden project"},
        "object": {"id": TANK, "label": "Rainwater tank"},
        "predicate": VOCAB + "dependsOn",
        "origin": "Explicit",
        "rationale": "A dependency only. Installation is not established.",
        "agent": "urn:knot:agent:synthetic-test",
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "sources": [source_pin(root, note["revision"], text, 0)],
    }
    prepare_candidate(root, candidate)
    publish_candidate(root, candidate)
    rebuild(root)


def burst(root):
    note = create_note(root, "Initial", title="Burst")
    for i in range(6):
        note = save_note(root, note["note"], f"Edit {i}", expected=note["revision"])


if __name__ == "__main__":
    root = Path(sys.argv[1])
    action = sys.argv[2]
    if action == "init":
        build_examples(root)
        (root / ".synthetic-test").touch()
        for i in range(int(sys.argv[3]) if len(sys.argv) > 3 else 0):
            create_note(
                root,
                f"# Sample {i}\n" + "Invented garden observation. " * 36,
                title=f"Observation {i}",
                entities=[PROJECT] if i % 4 == 0 else [],
            )
    elif action == "agenda" and (root / ".synthetic-test").exists():
        sys.path.insert(0, str(Path(__file__).resolve().parent))
        from agenda_fixture import dataset_repository, populate

        populate(root)
        dataset_repository(root, root.with_suffix(".git"))
    elif (root / ".synthetic-test").exists():
        {"publish": publish, "burst": burst}[action](root)
    else:
        raise ValueError("Use a fresh synthetic test directory")
