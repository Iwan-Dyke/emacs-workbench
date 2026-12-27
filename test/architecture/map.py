#!/usr/bin/env python3
"""Inventory direct calls, module loads, callbacks and named state. Python 3.9+."""
import argparse
import collections
import csv
import json
from pathlib import Path
import os
import subprocess
import tempfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("output", type=Path, help="Directory for CSVs")
parser.add_argument("--input", type=Path, help="Read a previous scan instead of running Emacs")
args = parser.parse_args()
out = args.output.resolve()
out.mkdir(parents=True, exist_ok=True)
if args.input:
    inventory = json.loads(args.input.read_text())
else:
    with tempfile.TemporaryDirectory() as tmpdir:
        raw = Path(tmpdir) / "references.json"
        subprocess.run([os.environ.get("EMACS", "emacs"), "-Q", "--batch", "-l",
                        str(Path(__file__).resolve().with_name("scan.el"))],
                       check=True, env=dict(os.environ, WORKBENCH_INVENTORY_JSON=str(raw)))
        inventory = json.loads(raw.read_text())

meta, definitions, refs, *extra = inventory

def mod(path):
    return path.split("/doom/modules/")[-1] if "/doom/modules/" in path else None

def write(name, fields, rows):
    with (out / name).open("w", newline="", encoding="utf-8") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(fields.split())
        writer.writerows(rows)

stats = {mod(f): (lines, funcs, commands)
         for f, lines, forms, funcs, commands, tests in meta if mod(f)}
if not stats:
    raise SystemExit("No Lisp modules found in the inventory")
defcounts = collections.Counter(n for f,n,*_ in definitions if mod(f))
defs = {n: mod(f) for f,n,*_ in definitions if mod(f) and defcounts[n]==1}
owners = {}
for file, name, line, kind in extra[0] if extra else []:
    if not mod(file):
        continue
    if name in owners:
        raise SystemExit(f"Multiple state owners for {name}: {owners[name][0]}, {mod(file)}:{line}")
    owners[name] = (mod(file), kind)
print(f"{len(stats)} Lisp modules, {sum(v[0] for v in stats.values())} lines,"
      f" {sum(v[1] for v in stats.values())} definitions,"
      f" {sum(v[2] for v in stats.values())} explicit commands.")
if any(v > 1 for v in defcounts.values()):
    print("Excluded duplicate names:", sorted(n for n,v in defcounts.items() if v > 1))
graph = {k: set() for k in stats}
reverse = {k: set() for k in stats}
edges = collections.defaultdict(list)
tests = collections.defaultdict(set)
callers = collections.defaultdict(set)
state = set()
callbacks = set()
loads = set()
features = {target: mod(f) for f, _, _, target, kind in refs if kind == "provide" and mod(f)}
for f, caller, start, target, kind in refs:
    source, dest = mod(f), defs.get(target)
    origin = "config.el" if f.endswith("/doom/config.el") else source
    if origin and kind in ("load!", "require"):
        if kind == "load!":
            path = (Path(f).parent / target).with_suffix(".el")
            module = mod(os.path.normpath(path))
        else:
            module = features.get(target)
        if module not in stats:
            raise SystemExit(f"Unresolved {kind} {target} from {origin}:{start}")
        loads.add((origin, caller, start, module, kind))
        continue
    if origin and target in owners:
        owner, category = owners[target]
        if kind in ("read", "write", "publish", "subscribe") or (kind == "call" and category == "slot"):
            access = "reference" if kind in ("call", "read") else kind
            state.add((origin, caller, start, access, owner, target, category))
    if origin and dest and kind in ("function", "callback"):
        callbacks.add((origin, caller, start, dest, target, kind))
    if not dest:
        continue
    if not source:
        if kind == "call" and "/test/unit/" in f:
            tests[target].add(caller)
        continue
    if kind != "call":
        continue
    callers[target].add((source,caller))
    if source != dest:
        graph[source].add(dest)
        reverse[dest].add(source)
        edges[source,dest].append((caller, start, target))

# Kosaraju's algorithm. The vertices are files, not runtime objects.
def visit(graph, node, visited, done):
    if node not in visited:
        visited.add(node)
        for target in sorted(graph[node]):
            visit(graph, target, visited, done)
        done.append(node)
seen, order = set(), []
for n in sorted(graph):
    visit(graph, n, seen, order)
seen, components = set(), []
for n in reversed(order):
    if n in seen:
        continue
    c = []
    visit(reverse, n, seen, c)
    components.append(sorted(c))
component = {}
cycles = []
for c in sorted(components, key=lambda c: (-len(c), c[0])):
    if len(c) < 2:
        continue
    cycles.append(c)
    print("Cycle group", len(cycles), len(c), " ".join(Path(v).stem for v in c))
    for n in c:
        component[n] = len(cycles)
print(f"{len(edges)} directed file pairs, {sum(map(len, edges.values()))} cross-file call sites, "
      f"{len(component)} modules in cycle groups.")
write("modules.csv","module lines definitions explicit_commands callers callees cycle_group",
      ([m,*stats[m],len(reverse[m]),len(graph[m]),component.get(m,"")] for m in sorted(stats)))
write("edges.csv","caller_module callee_module sites distinct_callees reverse_sites",
      ([a,b,len(calls),len(set(e[2] for e in calls)),len(edges.get((b,a), []))]
       for (a,b),calls in sorted(edges.items())))
write("calls.csv","caller_module caller_definition caller_start_line callee_module callee",
      ([a,src,line,b,dst] for (a,b),calls in sorted(edges.items()) for src,line,dst in sorted(set(calls))))
write("state.csv", "caller_module caller_definition caller_start_line access owner_module symbol category",
      sorted(state))
write("owners.csv", "symbol owner_module category",
      ((name, *value) for name, value in sorted(owners.items())))
write("callbacks.csv", "caller_module caller_definition caller_start_line callee_module callee kind",
      sorted(callbacks))
write("loads.csv", "caller_module caller_definition caller_start_line callee_module kind", sorted(loads))
print(f"{len(owners)} state declarations, {sum(r[3]=='write' and r[0]!=r[4] for r in state)} "
      f"external writes, {sum(r[0]!=r[3] for r in callbacks)} cross-file callback references.")
sizes = sorted(([end-start+1,mod(f),n,start,end,len(callers[n]),len(tests[n])] for f,n,start,k,cmd,end
                in definitions if mod(f)), reverse=True)
write("definitions.csv", "form_lines module definition start end direct_callers unit_test_callers",sizes)
print("Longest definitions:")
for row in sizes[:8]:
    print(*row[:4])
print("Layer crossings from tools to workflows:")
for (a,b),calls in sorted(edges.items()):
    if a.startswith("tools/") and b.startswith("workflows/"):
        print(a,b, sorted({tgt for _,_,tgt in calls}))
