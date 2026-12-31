"""Guard dependencies, publications and the writers of critical state."""

from collections import defaultdict
import csv
from pathlib import Path
import sys

if len(sys.argv) != 2:
    sys.exit("Usage: python3 test/architecture/boundaries.py INVENTORY_DIRECTORY")

root = Path(sys.argv[1])


def rows(name):
    with (root / name).open(encoding="utf-8") as stream:
        yield from csv.DictReader(stream)


modules = list(rows("modules.csv"))
nodes = {row["module"]: set() for row in modules}
for row in rows("edges.csv"):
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

# Report each component once, at the first layer that closes the loop.
# A reverse read can couple a model to its controller even without a call.
reported = set()
for label, field in (("New direct", "cycle_group"), ("Control", "control_cycle_group"),
                     ("State reference", "reference_cycle_group")):
    groups = defaultdict(list)
    for row in modules:
        if row[field]:
            groups[row[field]].append(row["module"])
    for group in groups.values():
        members = ", ".join(sorted(group))
        if members not in reported:
            issues.append(f"{label} cycle involving {members}")
            reported.add(members)

for caller in sorted(nodes):
    if caller.startswith("tools/"):
        for other in sorted(nodes[caller]):
            if other.startswith("workflows/"):
                issues.append(f"Upward call from {caller} to {other}")

# A configured consumer is injected by config.el. The reusable tool must
# never name a workflow itself, even as a callback or via a state variable.
for filename in ("callbacks.csv", "loads.csv"):
    for row in rows(filename):
        source, dest = row["caller_module"], row["callee_module"]
        if source.startswith("tools/") and dest.startswith("workflows/"):
            kind = "callback" if filename == "callbacks.csv" else row["kind"]
            detail = f" via {row['callee']}" if "callee" in row else ""
            issues.append(f"Upward {kind} from {source} to {dest}{detail}")
        if source in nodes and source != dest:
            nodes[source].add(dest)

# Raw pixel storage and offline PNG export work without a display lifecycle.
for source in ("tools/canvas-draw.el", "tools/canvas-png.el"):
    for dest in sorted(reachable(source) & {"tools/display.el", "tools/canvas-ui.el"}):
        issues.append(f"{source} reaches {dest}")

owners = {row["symbol"]: row["owner_module"] for row in rows("owners.csv")}
# Home's renderer receives data and actions from the controller. It must not
# fetch live application state, even through a callback, load or shared variable.
canvas_tools = {name for name in nodes if name.startswith("tools/canvas-")} | {"tools/display.el"}
home_renderers = {workflow("home-canvas"), workflow("home-art"), workflow("dashboard-design")}
home_drawing = canvas_tools | {workflow("dashboard-canvas"), workflow("dashboard-design"),
                               workflow("home-art")}
# Controllers share some view state by design. Restrict the lifecycle and
# cache writers that control privacy, freshness and cancellation.
exclusive = {
    "workbench-canvas--displayed", "workbench-cc-canvas--image", "workbench-slides--image",
    "workbench-panel--image", "workbench-panel--layout", "workbench-panel--hits",
    "workbench-async--processes", "workbench-jira--cache", "workbench-jira--cache-time",
    "workbench-agenda--snapshot", "workbench-agenda--grant", "workbench-agenda--job",
    "workbench-agenda--saving",
    "workbench-cc--data", "workbench-cc--latest-refresh", "workbench-cc--timer",
    "workbench-cc--fetch-failure-count", "workbench-context--share",
    "workbench-delivery--active", "workbench-delivery--resolutions",
    "workbench-delivery--open-flows", "workbench-delivery--week-flows",
    "workbench-delivery--ticket-offsets",
    "workbench-knot--panel-key", "workbench-knot--size",
    "workbench-trace--scope", "workbench-trace-source--request",
    "workbench-trace--data", "workbench-trace--watched", "workbench-trace--selection",
    "workbench-chiasmus--scope", "workbench-chiasmus--page", "workbench-chiasmus--link-origin",
    "workbench-chiasmus--reader", "workbench-graph--dwell",
    "workbench-graph--views", "workbench-graph--pinch",
    "workbench-web--tabs", "workbench-slides--deck",
    "workbench-slide-library--rows", "workbench-slide-library--children",
    "workbench-slide-library--roots", "workbench-slide-library--sort", "workbench-slide-library--flat",
    "workbench-slide-library--query", "workbench-slide-library--folder", "workbench-slide-library--scan-root",
    "workbench-slide-library--status", "workbench-slide-library--limited", "workbench-slide-library--help",
    "workbench-slide-library--deck", "workbench-slide-library--pages", "workbench-slide-library--playing", "workbench-slide-library--notice",
    "workbench-slide-library--scan", "workbench-slide-library--signature",
    "workbench-slide-library--unmarked", "workbench-slide-library--probes", "workbench-slide-watch--directories",
    "workbench-slide-watch--timer", "workbench-slide-watch--pending",
    "workbench-slide-library--width", "workbench-slide-library--page-starts",
    "workbench-slide-thumbnails--cells", "workbench-slide-thumbnails--size",
    "workbench-slide-thumbnails--source", "workbench-slide-thumbnails--job",
    "workbench-slide-thumbnails--timer", "workbench-slide-thumbnails--cache",
    "workbench-slide-library--offset", "workbench-slide-library--total",
    "workbench-slides--opening", "workbench-slides--cache", "workbench-slides--rendering",
    "workbench-slides--failure", "workbench-repos--statuses", "workbench-repos--scan-time",
    "workbench-repos--rendered-width", "workbench-repos--stale-reason",
    "workbench-repos--current-filter", "workbench-repos--current-search", "workbench-repos--current-sort",
    "workbench-repos--refresh-generation",
    "workbench-repos--fetch-in-progress", "workbench--recent-projects",
    "workbench--agent-workspace-buffer", "workbench--ai-launch-timer",
}
writers = {symbol: {owners.get(symbol)} for symbol in exclusive}
# Only the paired preview can change a page mark or stale notice in place.
for field in ("playing", "notice"):
    writers["workbench-slide-library--" + field].add(workflow("slides-library-preview"))
writers["workbench-delivery--model"] = {workflow("delivery-session")}
for slot in ("model", "reader", "signature", "generation", "pending", "writer"):
    writers["workbench-knot--" + slot] = {workflow("knot-data")}
writers["workbench-knot--writer"].add(workflow("knot-reader"))
writers["workbench-knot--current"] = {workflow("knot-workspace")}
for slot in ("x", "y", "zoom", "width", "height"):
    writers["workbench-knot--" + slot] = {workflow("knot-geometry")}
writers["workbench-knot--wheel"] = {workflow("knot-physics")}
writers["workbench-knot--simulation"] = {workflow("knot-physics"), workflow("knot-live")}
for symbol in sorted(writers.keys() - owners.keys()):
    issues.append("Missing state declaration for " + symbol)
for row in rows("state.csv"):
    source, dest = row["caller_module"], row["owner_module"]
    symbol, access = row["symbol"], row["access"]
    if source in home_renderers and source != dest and dest not in home_drawing:
        issues.append(f"{Path(source).stem} accesses {symbol} owned by {dest}")
    if source.startswith("tools/") and dest.startswith("workflows/"):
        issues.append(f"Upward {access} of {symbol} in {source} owned by {dest}")
    if access == "publish" and source != dest:
        issues.append(f"Unexpected publisher of {symbol} in {source}, owned by {dest}")
    if access == "write" and symbol in writers and source not in writers[symbol]:
        issues.append(f"Unexpected writer of {symbol} in {source}:{row['caller_start_line']}")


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


check("home-canvas", allow=home_drawing)
check("web-browser", forbid=("web-workspace",))
check("agenda-model", allow=())
check("agenda-data", allow=("tools/async-eval.el", workflow("knot-config"), workflow("agenda-model")))
check("agenda-canvas", allow=home_drawing | {workflow("agenda-model")})
check("agenda-text", allow=(workflow("agenda-model"),))
check("home-art", allow=canvas_tools | {workflow("dashboard-design")})
check("dashboard-design", allow=canvas_tools)
for module in ("knot-types", "knot-snapshot", "knot-config", "slides-content", "slides-library-tree",
               "slides-library-watch"):
    check(module, allow=())
check("knot-data", allow=("tools/async-eval.el", workflow("knot-config"),
                          workflow("knot-snapshot"), workflow("knot-types")))
knot_controllers = ("knot-workspace", "knot-commands", "knot-context", "knot-graph",
                    "knot-mouse", "knot-physics", "knot-questions", "knot-reader", "knot-tabs")
for module in ("knot-geometry", "knot-labels", "knot-canvas", "knot-live", "knot-library",
               "knot-widgets", "knot-panels", "knot-question-view"):
    check(module, forbid=(*knot_controllers, "knot-ui"))
check("knot-ui", forbid=knot_controllers)
check("slides-markdown-page", allow=(workflow("slides-content"),))
check("slides-markdown", allow=(workflow("slides-content"), workflow("slides-markdown-page")))
check("slides-source", allow=(workflow("slides-content"), workflow("slides-markdown-page"), workflow("slides-markdown")))
check("slides-stage", forbid=("slides", "slides-viewer", "slides-library", "slides-powerpoint",
                             "slides-original", "slides-import"))
for module in ("slides-typeset", "slides-charts", "slides-preview"):
    check(module, forbid=("slides", "slides-canvas", "slides-library"))
check("slides-export", forbid=("slides", "slides-viewer", "slides-library", "slides-powerpoint", "knot-reader"))
slide_io = {"tools/async-eval.el", "tools/display.el"}
check("slides-import", allow=slide_io)
check("slides-powerpoint", allow=slide_io | {workflow("slides-import")})
check("slides-original", allow=slide_io | {workflow("slides-import"), workflow("slides-source"),
                                          workflow("slides-content"), workflow("slides-markdown"),
                                          workflow("slides-markdown-page")})
check("slides-viewer", forbid=("slides", "slides-library", "slides-library-preview"))
check("slides-library-preview", forbid=("slides", "slides-library"))
check("slides-thumbnails", forbid=("slides", "slides-library", "slides-library-view",
                                  "slides-library-preview"))
check("slides-library-view", forbid=("slides", "slides-library", "slides-library-preview"))
check("command-centre-session", allow=("tools/jira.el", "tools/shell.el", "tools/async-eval.el"))
check("command-centre-canvas", forbid=("command-centre", "command-centre-refresh",
                                       "delivery", "delivery-session", "delivery-input"))
check("delivery-session", forbid=("command-centre", "command-centre-refresh", "delivery",
                                  "delivery-actions", "delivery-input", "delivery-people",
                                  "delivery-canvas", "delivery-text", "delivery-ticket"))
for module in ("command-centre-text", "command-centre-team", "command-centre-svg"):
    check(module, forbid=("command-centre", "command-centre-canvas", "delivery", "delivery-session"))

# Models own domain policy. They cannot depend on a view, a selection, or a
# controller even through a transitive helper. Family reads use an injected page loader.
for module in ("delivery-data", "delivery-facts", "delivery-model", "delivery-ownership",
               "delivery-pace", "delivery-plan", "delivery-report", "delivery-tasks"):
    check(module, forbid=("delivery", "delivery-selection", "delivery-session", "delivery-people",
                          "delivery-canvas", "delivery-text", "delivery-ticket", "delivery-labels",
                          "delivery-header", "delivery-input", "delivery-paint", "command-centre",
                          "delivery-text-core", "delivery-lists", "delivery-people-view"))
check("delivery-labels", forbid=("delivery-model", "delivery", "delivery-text", "delivery-canvas"))
check("delivery-canvas", forbid=("delivery", "delivery-actions", "delivery-input"))
check("delivery-header", forbid=("delivery", "delivery-paint", "delivery-ticket", "command-centre"))
check("delivery-stories", forbid=("delivery-data", "delivery", "delivery-model"))
for module in ("delivery-text-core", "delivery-lists", "delivery-people-view", "delivery-ticket"):
    check(module, forbid=("delivery-session", "delivery", "command-centre"))
check("trace-view", forbid=("trace", "ai-context", "project-context"))
check("trace-source", forbid=("trace", "chiasmus", "ai-context"))
check("chiasmus-evidence", allow=())
check("chiasmus-model", allow={workflow("chiasmus-evidence")})
# Both readers use Trace's scoped file checks, which in turn require project
# context. Restrict direct imports separately from transitive UI boundaries.
for dest in sorted(nodes.get(workflow("chiasmus-source"), set()) -
                   {workflow("chiasmus-model"), workflow("trace-source")}):
    issues.append(f"Unexpected Chiasmus source dependency on {dest}")
for module in ("chiasmus-source", "chiasmus-observe"):
    check(module, forbid=("chiasmus", "chiasmus-view", "chiasmus-canvas", "chiasmus-map",
                          "chiasmus-text", "trace", "ai-context"))
# The terminal map and Canvas share layout, links and camera without depending
# on the popup controller, project reader or each other's rendering tools.
graph_core = {workflow("chiasmus-model"), workflow("chiasmus-evidence")}
check("chiasmus-flow", allow=graph_core)
check("chiasmus-data", allow=graph_core)
graph_core.add(workflow("chiasmus-flow"))
for module in ("chiasmus-layout", "chiasmus-file", "chiasmus-viewport", "chiasmus-text"):
    check(module, allow=graph_core)
    graph_core.add(workflow(module))
check("chiasmus-canvas", allow=canvas_tools | {workflow("chiasmus-model"), workflow("chiasmus-evidence")})
graph_tools = canvas_tools | (graph_core - {workflow("chiasmus-text")}) | {workflow("chiasmus-canvas")}
check("chiasmus-map", allow=graph_tools)
for module in ("chiasmus-flow-canvas", "chiasmus-file-canvas"):
    check(module, allow=graph_tools | {workflow("chiasmus-map")})
check("chiasmus-view", allow=graph_tools | {workflow("chiasmus-map"), workflow("chiasmus-text"),
                                          workflow("chiasmus-flow-canvas"), workflow("chiasmus-file-canvas")})
check("project-context", forbid=("trace", "ai-context", "links-view"))
check("repos-cache", forbid=("repos", "repos-render", "repos-queue", "links-resume"))
check("repos-render", forbid=("repos", "repos-queue", "coding"))
check("repos-queue", forbid=("repos", "repos-render", "coding"))
check("project-links", allow=())
check("links-panel", forbid=("links-view", "links-resume", "links-feature"))
check("links-resume", forbid=("links-feature", "delivery-store", "slides-library"))
check("links-feature", forbid=("links-resume", "delivery-store", "slides-library"))

if issues:
    sys.exit("\n".join(issues))
print("PASS  dependencies, callbacks, cycle groups, publications and critical state writers")
