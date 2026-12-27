"""Check dependency direction from the conservative direct call map."""

import csv
from pathlib import Path
import sys

if len(sys.argv) != 2:
    sys.exit("Usage: python3 test/architecture/boundaries.py INVENTORY_DIRECTORY")

root = Path(sys.argv[1])
with (root / "modules.csv").open(encoding="utf-8") as stream:
    nodes = {row["module"]: set() for row in csv.DictReader(stream)}
with (root / "edges.csv").open(encoding="utf-8") as stream:
    for row in csv.DictReader(stream):
        nodes[row["caller_module"]].add(row["callee_module"])


def reachable(start):
    """Include the start itself only when a cycle leads back to it."""
    todo, seen = [start], set()
    while todo:
        for child in nodes[todo.pop()] - seen:
            todo.append(child)
            seen.add(child)
    return seen


def workflow(name):
    return f"workflows/{name}.el"


issues = []


def check(name, *, allow=None, forbid=()):
    source = workflow(name)
    if source not in nodes:
        issues.append("Missing " + source)
        return
    paths = reachable(source)
    bad = paths & {source}
    if allow is not None:
        bad.update(paths - set(allow))
    bad.update(paths & {workflow(other) for other in forbid})
    if bad:
        issues.append(f"{name} reaches " + ", ".join(sorted(bad)))


for module in ("knot-types", "knot-snapshot", "knot-config", "slides-content"):
    check(module, allow=())
check("knot-data", allow=("tools/async-eval.el", workflow("knot-config"),
                          workflow("knot-snapshot"), workflow("knot-types")))
for module in ("knot-geometry", "knot-labels", "knot-canvas", "knot-live"):
    check(module, forbid=("knot-ui", "knot-workspace", "knot-graph", "knot-physics", "knot-reader"))
for module in ("slides-source", "slides-markdown"):
    check(module, allow=(workflow("slides-content"), workflow("slides-markdown")))
for module in ("slides-typeset", "slides-charts"):
    check(module, forbid=("slides", "slides-canvas", "slides-library"))

# Models own domain policy. They cannot depend on a view, a selection, or a
# controller even through a transitive helper. Family reads use an injected page loader.
for module in ("delivery-data", "delivery-facts", "delivery-model", "delivery-ownership",
               "delivery-pace", "delivery-plan", "delivery-report", "delivery-tasks"):
    check(module, forbid=("delivery", "delivery-selection", "delivery-session", "delivery-people",
                          "delivery-canvas", "delivery-text", "delivery-ticket", "command-centre"))
check("delivery-stories", forbid=("delivery-data", "delivery", "delivery-model"))
check("delivery-ticket", forbid=("delivery-session", "delivery", "command-centre"))
check("trace-view", forbid=("trace", "ai-context", "project-context"))
check("project-context", forbid=("trace", "ai-context", "links-view"))
check("repos-cache", forbid=("repos", "repos-render", "repos-queue", "links-resume"))
check("repos-render", forbid=("repos", "repos-queue", "coding"))
check("repos-queue", forbid=("repos", "repos-render", "coding"))
check("links-panel", forbid=("links-view", "links-resume", "links-feature"))
check("links-resume", forbid=("links-feature", "delivery-store", "slides-library"))
check("links-feature", forbid=("links-resume", "delivery-store", "slides-library"))

for caller in sorted(nodes):
    if caller.startswith("tools/"):
        for other in sorted(nodes[caller]):
            if other.startswith("workflows/"):
                issues.append(f"Upward call from {caller} to {other}")
if issues:
    sys.exit("\n".join(issues))
print("PASS  tool boundaries, KNOT, Slides, PACE, project context, Trace and local links")
