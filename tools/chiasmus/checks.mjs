import test from "node:test";
import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createHash } from "node:crypto";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StdioClientTransport } from "@modelcontextprotocol/sdk/client/stdio.js";
import { extractGraph, runAnalysisFromGraph } from "chiasmus/graph";
import { describe, explore } from "./graph.mjs";
import "./register.mjs";

const launcher = join(import.meta.dirname, "../../bin/workbench");

const files = [
  { path: "command.el", content: `
;; (fake-call)
(defun preview (window)
  "Mention (never-run) here."
  (let* ((scope (choose window)) (data (snapshot scope)))
    (when (safe data) (render data))))
(add-hook 'delete-frame-functions #'revoke)
(defun revoke (frame) (stop-sharing))
(ert-deftest reads-view () (should (equal (preview nil) 1)))` },
  { path: "view.el", content: `
(defun snapshot (scope)
  (when-let* ((editor (choose scope)) ((valid editor)))
    (funcall #'excerpt editor)))
(defun excerpt (editor) (range editor))
(defun choose (scope) scope)
(defun unused () '(preview data))` }
];

async function run(analysis, request) {
  const graph = await extractGraph(files);
  return (await runAnalysisFromGraph(graph, { analysis, ...request })).result;
}

test("cross-file paths use the real Chiasmus graph engine", async () => {
  const { paths } = await run("path", {from:"preview", to:"excerpt"});
  assert.deepEqual(paths, ["[preview,snapshot,excerpt]"]);
});
// Exercise the actual files with Chiasmus. A unique local helper name can
// attract unrelated method calls in another file.
async function workbenchLinks(paths, callee) {
  const inputs = paths.map(path => ({
    path, content: readFileSync(join(import.meta.dirname, path), "utf8")
  }));
  const graph = await extractGraph(inputs);
  const {nodes, edges} = explore([graph], paths);
  for (const file of paths.keys()) {
    assert.ok(nodes.some(node => node[0] === file), paths[file]);
    assert.ok(edges.some(([a]) => nodes[a][0] === file), paths[file]);
  }
  return new Set(edges.filter(([, b]) => !callee || nodes[b][2] === callee)
    .map(([a, b]) => [nodes[a][0], nodes[b][0]])
    .filter(([a, b]) => a !== b).map(([a, b]) => paths[a] + " → " + paths[b]));
}
test("Data Flow helpers neither attract unrelated calls nor hide the Slides scanner", async () => {
  const frames = "lineage/frames.py", queries = "lineage/queries.py", bridge = "../knot_bridge.py";
  const trial = "../../test/test-data-flow.py", reader = "lineage/read.py";
  const links = await workbenchLinks([frames, queries, bridge, trial, reader]);
  assert.ok(links.has(frames + " → " + queries));
  assert.ok(links.has(trial + " → " + reader));
  assert.ok(!links.has(queries + " → " + frames));  // dataclasses.field, sqlglot.exp.select
  assert.ok(!links.has(bridge + " → " + frames));   // dict.values
  assert.ok(!links.has(bridge + " → " + trial));    // client.snapshot
  const slides = "../slide_library.py", tests = "../../test/test-slide-library.py";
  assert.ok((await workbenchLinks([trial, slides, tests], "scan")).has(tests + " → " + slides));
});
test("Slides file and pattern methods do not call KNOT or Jira fixtures", async () => {
  const slides = ["../slide_library.py", "../slide_powerpoint.py", "../slide_pictures.py", "../slide_render.py"];
  const fixtures = ["../../test/knot/test_questions.py", "../../test/test-delivery-cli.py"];
  const links = await workbenchLinks([...slides, ...fixtures]);
  for (const source of slides) {
    for (const fixture of fixtures) assert.ok(!links.has(source + " → " + fixture), source + " → " + fixture);
  }
});
test("collection methods do not link the Workbench graph and KNOT Questions adapters", async () => {
  assert.deepEqual(await workbenchLinks(["graph.mjs", "../knot_questions.cjs"]), new Set());
});
test("KNOT bridge calls Agenda without a false return edge through task_client.project", async () => {
  const bridge = "../knot_bridge.py", agenda = "../knot_agenda.py", fixture = "../../test/knot/test_agenda.py";
  // Agenda calls its own sync helpers. Only cross-file calls can link it back
  // to the bridge or the fixture, so check the file graph for outgoing edges.
  const links = await workbenchLinks([bridge, agenda, fixture]);
  assert.ok(links.has(bridge + " → " + agenda));
  assert.ok(links.has(fixture + " → " + agenda));
  for (const link of links) {
    assert.ok(!link.endsWith(" → " + fixture), link);
    assert.ok(!link.startsWith(agenda + " → "), link);
  }
});
test("KNOT journeys never call back into the runner", async () => {
  const files = ["e2e", "agenda-e2e", "mouse", "benchmark", "journey-helpers"]
    .map(name => "../../test/knot/" + name + ".el");
  const links = await workbenchLinks(files);
  assert.ok(links.has(files[0] + " → " + files[1]));
  for (const journey of files.slice(1, -1)) assert.ok(links.has(journey + " → " + files.at(-1)));
  for (const link of links) {
    assert.ok(!link.endsWith(" → " + files[0]), link);
    assert.ok(!link.startsWith(files.at(-1) + " → "), link);
  }
});
test("a hook is labelled separately from its installer", async () => {
  assert.deepEqual(await run("callers", {target:"revoke"}), ["hook/delete-frame-functions"]);
});
test("ERT cases appear as potential callers and quoted forms stay out", async () => {
  const impact = await run("impact", {target:"excerpt"});
  assert.deepEqual(new Set(impact), new Set(["snapshot","preview","test/reads-view"]));
});
test("bindings, parameters, comments and docstrings do not invent calls", async () => {
  const {calls} = await extractGraph(files);
  const edges = new Set(calls.map(c => c.callee));
  for (const name of ["fake-call", "never-run", "data", "scope", "editor", "window"])
    assert.equal(edges.has(name), false, name);
  for (const name of ["choose", "valid", "render", "safe", "snapshot", "range"])
    assert.equal(edges.has(name), true, name);
});

function scratch(t) {
  const dir = mkdtempSync(join(tmpdir(), "workbench-map-"));
  t.after(() => rmSync(dir, {recursive:true, force:true}));
  for (const f of files) writeFileSync(join(dir,f.path),f.content);
  return dir;
}
function trace(cwd,...args) {
  return spawnSync(launcher,["trace",...args],
    {cwd,encoding:"utf8",timeout:10000});
}

test("a missing native parser cannot silently publish an empty Lisp map", t => {
  const cwd = scratch(t);
  writeFileSync(join(cwd, "view.py"), "def start(): pass");
  track(cwd);
  // The pinned Elisp grammar is compiled locally and ships no prebuilt binary.
  const cold = (...args) => spawnSync(launcher, ["trace", "--explore", ...args],
    {cwd, encoding: "utf8", timeout: 10000, env: {...process.env, PREBUILDS_ONLY: "1"}});
  const result = cold();
  assert.equal(result.status, 67, result.stderr);
  assert.equal(result.stdout, "");
  assert.match(result.stderr, /Lisp parser/);
  assert.equal(cold("--source=view.py").status, 0);
  const repaired = trace(cwd, "--explore");
  assert.equal(repaired.status, 0, repaired.stderr);
  assert.ok(JSON.parse(repaired.stdout).nodes.some(node => node[2] === "preview"));
});

test("folder scans distinguish Git, empty, unsupported and untracked inputs", t => {
  const cwd = scratch(t);
  function fails(status, ...args) {
    const result = trace(cwd, "--explore", ...args);
    assert.equal(result.status, status, result.stderr);
    assert.equal(result.stdout, "");
  }
  fails(68);
  execFileSync("git", ["init", "-q"], {cwd});
  fails(69);
  fails(71, "--source=command.el");
  writeFileSync(join(cwd, "notes.txt"), "notes");
  fails(72, "--source=notes.txt");
});

test("tracked scans use the parser's case-insensitive extensions and retain exact paths", t => {
  const cwd = scratch(t);
  writeFileSync(join(cwd, "Read.Py"), "def build(): return 1\n");
  writeFileSync(join(cwd, "private.PY"), "def hidden(): pass\n");
  track(cwd);
  const result = trace(cwd, "--explore", "--source=Read.Py");
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(JSON.parse(result.stdout).scope, ["Read.Py"]);
});

test("an unrelated inherited index cannot opt local untracked files into the map", t => {
  const cwd = join(scratch(t), "project"), other = join(scratch(t), "other");
  mkdirSync(cwd);
  mkdirSync(other);
  writeFileSync(join(cwd, "tracked.py"), "def entry(): pass\n");
  writeFileSync(join(other, "scratch.py"), "def other(): pass\n");
  track(cwd);
  track(other);
  writeFileSync(join(cwd, "scratch.py"), "def private_draft(): pass\n");
  const env = { ...process.env, GIT_DIR: join(other, ".git"), GIT_WORK_TREE: other,
                GIT_INDEX_FILE: join(other, ".git", "index") };
  const result = spawnSync(launcher, ["trace", "--explore"], { cwd, env, encoding: "utf8" });
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(JSON.parse(result.stdout).scope, ["tracked.py"]);
  assert.ok(!result.stdout.includes("private_draft"));
});

test("CLI includes source evidence, candidate tests and scope", t => {
  const result = trace(scratch(t),"--from","preview","excerpt","command.el","view.el");
  assert.equal(result.status,0,result.stderr);
  const out = JSON.parse(result.stdout);
  assert.deepEqual(out.target, { name:"excerpt", file:"view.el", line:5 });
  assert.deepEqual(out.relatedTests.map(d => d.name), ["test/reads-view"]);
  assert.deepEqual(out.flow.map(d => d.name), ["preview","snapshot","excerpt"]);
  assert.deepEqual(out.callers.map(d => d.name), ["snapshot"]);
  assert.deepEqual(out.indirect.map(d => d.name), ["preview"]);
  assert.deepEqual(out.scope.sort(),["command.el","view.el"]);
});
test("an absent or duplicate target produces an error", t => {
  const cwd = scratch(t);
  writeFileSync(join(cwd,"duplicate.el"),"(defun excerpt (x) x)");
  for (const args of [["unknown","view.el"],["excerpt","view.el","duplicate.el"]]) {
    const result = trace(cwd, ...args);
    assert.equal(result.status,1);
    assert.match(result.stderr,/Expected one definition/);
  }
});
test("an unsupported format, invalid Lisp or another project fails visibly", t => {
  const cwd = scratch(t);
  writeFileSync(join(cwd,"notes.xyz"),"This file should not disappear silently");
  writeFileSync(join(cwd,"broken.el"),"(defun incomplete (x)");
  for (const name of ["notes.xyz","broken.el",join(import.meta.dirname,"register.mjs")]) {
    const result = trace(cwd,"preview","command.el",name);
    assert.equal(result.status,1, name);
    assert.equal(result.stdout,"");
    assert.match(result.stderr,/missing from graph|Incomplete Emacs Lisp parse|inside the current project/);
  }
});

test("Chiasmus over stdio maps the files and resolves a registered event", {timeout:20000}, async t => {
  const cwd = scratch(t);
  const transport = new StdioClientTransport({
    command:launcher, cwd, env:{ HOME:cwd, PATH:process.env.PATH, TMPDIR:cwd },
    args:["chiasmus"],
    stderr:"pipe"
  });
  const client = new Client({name:"local-map-test",version:"1.0.0"});
  try {
    await client.connect(transport);
    async function request(name, args) {
      const reply = await client.callTool({
        name, arguments:{files:files.map(f => f.path),...args}
      });
      assert.ok(!reply.isError, reply.content[0].text);
      return JSON.parse(reply.content[0].text);
    }
    const map = await request("chiasmus_map",{mode:"overview",format:"json"});
    assert.equal(map.summary.files,2);
    assert.deepEqual(map.summary.languages,["elisp"]);
    const edge = await request("chiasmus_graph",{analysis:"callers",target:"revoke"});
    assert.deepEqual(edge.result,["hook/delete-frame-functions"]);
  } finally {
    await client.close();
  }
});

test("Go resolves a unique short symbol across files and keeps tests separate", t => {
  const cwd = scratch(t);
  writeFileSync(join(cwd,"reports.go"), "package reports\nfunc Preview() int { return rowLimit() }\n");
  writeFileSync(join(cwd,"limits.go"), "package reports\nfunc rowLimit() int { return 20 }\n");
  writeFileSync(join(cwd,"reports_test.go"), 'package reports\nimport "testing"\nfunc TestPreview(t *testing.T) { _ = Preview() }\n');
  const result = trace(cwd,"--from","Preview","rowLimit","reports.go","limits.go","reports_test.go");
  assert.equal(result.status,0,result.stderr);
  const out = JSON.parse(result.stdout);
  assert.equal(out.target.name, "reports.rowLimit");
  assert.deepEqual(out.callers.map(d => d.name), ["reports.Preview"]);
  assert.deepEqual(out.relatedTests.map(d => d.name), ["reports.TestPreview"]);
  assert.deepEqual(out.indirect, []);
  assert.deepEqual(out.flow.map(d => d.name), ["reports.Preview","reports.rowLimit"]);
});
test("ambiguous short names and unsupported configuration never look safe", t => {
  const cwd = scratch(t);
  writeFileSync(join(cwd,"reports.go"), "package reports\nfunc limit() int { return 20 }\n");
  writeFileSync(join(cwd,"orders.go"), "package orders\nfunc limit() int { return 30 }\n");
  writeFileSync(join(cwd,"main.tf"), 'variable "limit" {}\n');
  writeFileSync(join(cwd,"data.yaml"), "limit: 35\n");
  const ambiguous = trace(cwd,"limit","reports.go","orders.go");
  assert.equal(ambiguous.status,1);
  assert.match(ambiguous.stderr,/reports.limit/);
  assert.match(ambiguous.stderr,/orders.limit/);
  const mixed = trace(cwd,"reports.limit","reports.go","main.tf","data.yaml");
  assert.equal(mixed.status,1);
  assert.match(mixed.stderr,/main.tf, data.yaml/);
});

function track(cwd) {
  const git = (...args) => execFileSync("git", args, { cwd, stdio:"pipe" });
  git("init", "-q");
  git("add", "--all");
}

function observe(cwd, script, ...args) {
  return spawnSync(launcher, ["observe", "--output", "calls.json", script, ...args],
    {cwd, encoding: "utf8", timeout: 15000});
}

test("runtime trace runs only on explicit request and exports verified endpoints without call data", t => {
  const cwd = scratch(t);
  const text = "def table(value): return value\ndef csv(value): return value\n";
  writeFileSync(join(cwd,"formats.py"), "\uFEFF" + text);
  writeFileSync(join(cwd,"report.py"), `import sys
import formats
from excluded import indirect
def report(fn):
    fn(sys.argv[1])
    fn(sys.argv[1])
    indirect(formats.csv)
if __name__ == "__main__":
    open("ran", "w").close()
    report(formats.table)
    sys.exit(0)
`);
  track(cwd);
  writeFileSync(join(cwd,"excluded.py"), "def indirect(fn): fn(None)\n");
  const scan = trace(cwd,"--explore");
  assert.equal(scan.status,0,scan.stderr);
  assert.equal(existsSync(join(cwd,"ran")), false);
  const result = observe(cwd, "report.py", "sensitive argument");
  assert.equal(result.status,0,result.stderr);
  const path = join(cwd,"calls.json");
  const data = readFileSync(path,"ascii");
  assert.doesNotMatch(data,/sensitive argument|def table|sys\.argv|excluded|csv|workbench-map-/);
  assert.equal(statSync(path).mode & 0o077, 0);
  const {version,kind,files,nodes,edges} = JSON.parse(data);
  assert.equal(version,1);
  assert.equal(kind,"chiasmus-run");
  assert.deepEqual(files.find(([name]) => name === "formats.py"),
                   ["formats.py", createHash("sha256").update(text).digest("hex")]);
  const endpoint = i => [files[nodes[i][0]][0], ...nodes[i].slice(1)];
  assert.deepEqual(edges.map(row => row.map(endpoint)),
                   [[["report.py",4,"report"],["formats.py",1,"table"]]]);
  assert.equal(observe(cwd,"report.py").status,2);
  assert.equal(readFileSync(path,"ascii"), data);
});

test("runtime evidence uses saved imports even after a same-size edit within one timestamp", t => {
  const cwd = scratch(t);
  writeFileSync(join(cwd,"app.py"), "from render import preview\npreview()\n");
  writeFileSync(join(cwd,"render.py"), "def old(): pass\ndef new(): pass\ndef preview(): old()\n");
  track(cwd);
  execFileSync("python3", ["-I", "-c", `
import os, py_compile
from pathlib import Path
file = Path("render.py")
py_compile.compile(str(file), doraise=True, invalidation_mode=py_compile.PycInvalidationMode.TIMESTAMP)
timestamp = file.stat().st_mtime_ns
file.write_text(file.read_text().replace("preview(): old()", "preview(): new()"))
os.utime(file, ns=(timestamp, timestamp))
`], {cwd});
  const result = observe(cwd,"app.py");
  assert.equal(result.status,0,result.stderr);
  const {nodes,edges} = JSON.parse(readFileSync(join(cwd,"calls.json"),"utf8"));
  assert.deepEqual(edges.map(pair => pair.map(i => nodes[i][2])), [["preview","new"]]);
});

test("runtime trace rejects untracked and excluded scripts and discards stale or incomplete runs", t => {
  const cwd = scratch(t);
  const script = "def run(): called()\ndef called(): pass\nrun()\n";
  for (const [name, extra] of [["stale.py", "open(__file__, 'a').write('# changed')"],
                               ["stop.py", "raise SystemExit(9)"], ["empty.py", ""]])
    writeFileSync(join(cwd, name), name === "empty.py" ? "pass\n" : script + extra);
  writeFileSync(join(cwd,"private.py"), "open('ran','w').close()");
  track(cwd);
  writeFileSync(join(cwd,"untracked.py"), "open('ran','w').close()");
  for (const script of ["private.py","untracked.py","empty.py","stop.py","stale.py"]) {
    const result = observe(cwd,script);
    assert.notEqual(result.status,0,script);
    assert.equal(existsSync(join(cwd,"ran")),false);
    assert.equal(existsSync(join(cwd,"calls.json")),false);
  }
});

test("the explorer uses the same saved edges, registrations and language boundaries as Trace", t => {
  const cwd = scratch(t);
  writeFileSync(join(cwd,"more.el"), "(add-hook 'delete-frame-functions #'choose)\n" +
    "(map! :leader \"x\" #'preview)\n(defun invoked () (interactive) (preview) (preview))\n");
  writeFileSync(join(cwd,"other.py"), "def excerpt():\n  return snapshot()\n");
  track(cwd);
  const result = trace(cwd,"--explore");
  assert.equal(result.status,0,result.stderr);
  const {version,kind,scope,nodes,edges,languages,hashes} = JSON.parse(result.stdout);
  assert.equal(version,1);
  assert.equal(kind,"explore");
  assert.deepEqual(languages.sort(), ["elisp","python"]);
  assert.ok(scope.includes("other.py"));
  assert.equal(hashes.length,scope.length);
  for (const {path,content} of files)
    assert.equal(hashes[scope.indexOf(path)],createHash("sha256").update(content).digest("hex"));
  assert.ok(!result.stdout.includes("never-run"));
  const paths = edges.map(([a,b]) => [scope[nodes[a][0]],nodes[a][2],nodes[b][2]]);
  assert.deepEqual(paths.filter(([f]) => f === "other.py"),[]);
  assert.deepEqual(paths.filter(([,n]) => n === "invoked"),[["more.el","invoked","preview"]]);
  for (const expected of [
    ["command.el","hook/delete-frame-functions","revoke"],
    ["more.el","hook/delete-frame-functions","choose"],
    ["more.el","key/SPC x","preview"],
    ["command.el","test/reads-view","preview"],
    ["view.el","snapshot","excerpt"]
  ]) assert.ok(paths.some(row => row.every((v,i) => v === expected[i])), expected.join(" -> "));
  assert.deepEqual(nodes.find(n => n[2] === "invoked").slice(1), [3,"invoked","entry",3]);
  assert.equal(trace(cwd,"--explore","preview").status,1);
  assert.equal(trace(cwd,"--explore","--from=preview").status,1);
});

test("explorer source ranges stop at the right definition, including nested and repeated names", t => {
  const cwd = scratch(t);
  writeFileSync(join(cwd,"data.py"),
    "class One:\n  def show(self):\n    return 1\n\n" +
    "class Two:\n  def show(self):\n    def render():\n      return 2\n    return render()\n");
  writeFileSync(join(cwd,"render.js"),
    "function start() {\n  return draw();\n}\nconst draw = () => {\n  return 3;\n};\n");
  writeFileSync(join(cwd,"render.tsx"), "class Screen {\n  draw() {\n    return <p />;\n  }\n}\n");
  writeFileSync(join(cwd,"display.go"), "package display\nfunc Draw() int {\n  return 1\n}\n");
  writeFileSync(join(cwd,"display.rs"), "fn draw() {\n    let n = 1;\n}\n");
  writeFileSync(join(cwd,"events.el"), "(add-hook 'test-hook\n          #'render)\n(defun render () nil)\n");
  track(cwd);
  const result = trace(cwd,"--explore");
  assert.equal(result.status,0,result.stderr);
  const {scope,nodes} = JSON.parse(result.stdout);
  function spans(file) {
    return nodes.filter(row => row[0] === scope.indexOf(file)).map(row => [row[1],row[4]]);
  }
  assert.deepEqual(spans("data.py"),[[1,3],[2,3],[5,9],[6,9],[7,8]]);
  assert.deepEqual(spans("render.js"),[[1,3],[4,6]]);
  assert.deepEqual(spans("render.tsx"),[[1,5],[2,4]]);
  assert.deepEqual(spans("display.go"),[[2,4]]);
  assert.deepEqual(spans("display.rs"),[[1,3]]);
  assert.deepEqual(spans("events.el"),[[3,3],[1,2]]);
});

test("the explorer honours exclusions, keeps isolated files and omits ambiguous edges", t => {
  const cwd = scratch(t);
  writeFileSync(join(cwd,"duplicate.el"),"(defun excerpt () nil)\n");
  writeFileSync(join(cwd,"omit.el"),"(defun broken ()");
  writeFileSync(join(cwd,"empty.el"),";; no definitions\n");
  writeFileSync(join(cwd,"other.py"),"x = 1\n");
  track(cwd);
  const result = spawnSync(launcher, ["trace","--explore","--source=command.el","--exclude-stdin"],
    {cwd,encoding:"utf8",input:"omit.el",timeout:10000});
  assert.equal(result.status,0,result.stderr);
  const out = JSON.parse(result.stdout);
  assert.deepEqual(out.scope.sort(),["command.el","duplicate.el","empty.el","view.el"]);
  assert.ok(out.ambiguous > 0);
  assert.equal(out.skipped,1);
  assert.equal(out.nodes.filter(n => n[2] === "excerpt").length,2);
  assert.ok(!out.edges.some(([,b]) => out.nodes[b][2] === "excerpt"));
});

test("dispatch alternatives belong to Explore only, with the call site and no made-up paths", t => {
  const cwd = scratch(t);
  writeFileSync(join(cwd,"switch.el"), `(defun show (map handler)
  (funcall (if map #'draw-map #'draw-details) map)
  (apply (pcase map ('x #'draw-details) (_ #'draw-text)) nil)
  (let ((paint (cond (map #'draw-text) (t #'draw-map)))) (funcall paint))
  (funcall handler)
  (mapcar #'draw-row nil)
  (run-at-time 0 nil #'draw-later)
  '(funcall (if map #'not-called #'draw-map))
  (funcall #'direct))
(defun direct () nil) (defun not-called () nil) (defun handler () nil)`);
  writeFileSync(join(cwd,"draw.el"), ["map","details","text","row","later"]
    .map(part => `(defun draw-${part} () t)`).join("\n"));
  track(cwd);
  const result = trace(cwd,"--explore");
  assert.equal(result.status,0,result.stderr);
  const {nodes,edges,possible} = JSON.parse(result.stdout);
  const name = id => nodes[id][2];
  assert.deepEqual(edges.filter(([a]) => name(a) === "show").map(([,b]) => name(b)), ["direct"]);
  assert.deepEqual(possible.filter(([a]) => name(a) === "show")
    .map(([,b,line,via]) => [name(b),line,via]), [
      ["draw-map",2,"funcall"],["draw-details",2,"funcall"],
      ["draw-details",3,"apply"],["draw-text",3,"apply"],
      ["draw-text",4,"funcall"],["draw-map",4,"funcall"],
      ["draw-row",6,"mapcar"],["draw-later",7,"run-at-time"]
    ]);
  const report = JSON.parse(trace(cwd,"--from","show","draw-map").stdout);
  assert.deepEqual(report.callers,[]);
  assert.deepEqual(report.flow,[]);
});

test("possible targets respect local bindings, resolution, stubs and language scope", t => {
  const cwd = scratch(t);
  writeFileSync(join(cwd,"scope.el"), `(defun bind (cb)
  (let ((f #'one)) (let ((f cb)) (funcall f)) (funcall f))
  (funcall (if cb #'duplicate #'stub))
  (funcall (if cb #'not-in-lisp #'unknown))
  (mapcar #'one xs) (mapcar #'one xs))
(defun one () t) (defun duplicate () t)`);
  writeFileSync(join(cwd,"extra.el"), "(defun duplicate () nil)");
  writeFileSync(join(cwd,"other.py"), "def one(): pass\n");
  mkdirSync(join(cwd,"test"));
  writeFileSync(join(cwd,"test","stubs.el"), "(defun stub () nil)");
  track(cwd);
  const result = trace(cwd,"--explore");
  assert.equal(result.status,0,result.stderr);
  const {nodes,possible,ambiguous} = JSON.parse(result.stdout);
  assert.ok(ambiguous > 0);
  assert.deepEqual(possible.filter(([a]) => nodes[a][2] === "bind")
    .map(([,b,line,via]) => [nodes[b][2],line,via]), [["one",2,"funcall"],["one",5,"mapcar"]]);
});

test("conditional calls offer both alternatives while runtime evidence contains only the call taken", t => {
  const cwd = scratch(t);
  writeFileSync(join(cwd,"app.py"), `from renderer import grid, chart
def render(preview):
    draw = grid if preview else chart
    return draw()
def alt(chart):
    return (grid if True else chart)()
def unrelated():
    fn = grid if True else chart
    fn = None
    return fn()
render(True)
`);
  writeFileSync(join(cwd,"renderer.py"), "def grid(): pass\ndef chart(): pass\n");
  writeFileSync(join(cwd,"unrelated.py"), "def draw(): pass\n");
  track(cwd);
  const result = trace(cwd,"--explore","--source=app.py");
  assert.equal(result.status,0,result.stderr);
  const {nodes,edges,possible} = JSON.parse(result.stdout);
  assert.deepEqual(edges,[]);
  assert.deepEqual(possible.map(([a,b,line]) => [nodes[a][2], nodes[b][2], line]),
                   [["render","grid",4],["render","chart",4],["alt","grid",6]]);
  const run = observe(cwd,"app.py");
  assert.equal(run.status,0,run.stderr);
  const output = JSON.parse(readFileSync(join(cwd,"calls.json"),"utf8"));
  assert.deepEqual(output.edges.map(pair => pair.map(i => output.nodes[i][2])),[["render","grid"]]);
});

test("conditional JavaScript and TypeScript targets exclude predicates, parameters and comments", t => {
  for (const ext of ["ts","js","tsx"]) {
    const cwd = scratch(t);
    writeFileSync(join(cwd,"module."+ext), `function grid() {}
function chart() {}
function flag() {}
function display() {
  const handler = flag() ? grid : chart;
  return handler();
}
const alt = (grid) => (flag() ? grid : chart)();
// (flag() ? grid : chart)();
const other = () => flag() ? "grid" : "chart";
function alsoDirect() {
  handler();
  {
    const handler = flag() ? grid : chart;
    return handler();
  }
}
`);
    writeFileSync(join(cwd,"different."+ext), "function handler() {}\n");
    track(cwd);
    const result = trace(cwd,"--explore","--source=module."+ext);
    assert.equal(result.status,0,result.stderr);
    const {nodes,possible,edges} = JSON.parse(result.stdout);
    assert.deepEqual(edges.filter(([,b]) => nodes[b][2] === "handler").map(([a]) => nodes[a][2]),
                     ["alsoDirect"]);
    assert.deepEqual(possible.map(([a,b,line]) => [nodes[a][2],nodes[b][2],line]),
                     [["display","grid",6],["display","chart",6],["alt","chart",8],
                      ["alsoDirect","grid",15],["alsoDirect","chart",15]], ext);
  }
});

test("a Go package cannot inherit the parent checkout's module", t => {
  const cwd = scratch(t), child = join(cwd, "child");
  mkdirSync(child);
  writeFileSync(join(cwd, "go.mod"), "module unrelated.example\n");
  writeFileSync(join(child, "price.go"), "package rates\nfunc Read() int { return 1 }\n");
  track(cwd);
  writeFileSync(join(child, "other.GO"), "package rates\nfunc Read() int { return 1 }\n");
  for (const args of [["Read","price.go"], ["--source","price.go","Read"], ["Read","other.GO"]]) {
    const result = trace(child, ...args);
    assert.equal(result.status, 0, result.stderr);
    const output = JSON.parse(result.stdout);
    assert.equal(output.target.name, "rates.Read");
    assert.deepEqual(output.scope, [args.includes("other.GO") ? "other.GO" : "price.go"]);
    assert.deepEqual(output.modules, []);
  }
});

test("Go uses only approved module directives for cross-package imports", t => {
  const cwd = scratch(t);
  mkdirSync(join(cwd, "internal/calc"), {recursive:true});
  writeFileSync(join(cwd, "go.mod"), "module example.test/rates\ngo 1.24\n");
  writeFileSync(join(cwd, "main.go"),
    'package reports\nimport fee "example.test/rates/internal/calc"\nfunc Preview() int { return fee.Price() }\n');
  writeFileSync(join(cwd, "internal/calc/price.go"), "package calc\nfunc Price() int { return 10 }\n");
  track(cwd);
  const result = trace(cwd, "--source","internal/calc/price.go","--from","Preview","Price");
  assert.equal(result.status, 0, result.stderr);
  const output = JSON.parse(result.stdout);
  assert.deepEqual(output.modules, ["go.mod"]);
  assert.deepEqual(output.scope.sort(), ["internal/calc/price.go","main.go"]);
  assert.deepEqual(output.flow.map(d => d.name), ["reports.Preview","internal/calc.Price"]);
  const filtered = spawnSync(launcher,
    ["trace","--source=main.go","--exclude-stdin","--","Preview"],
    {cwd,encoding:"utf8",input:"go.mod",timeout:10000});
  assert.equal(filtered.status, 0, filtered.stderr);
  assert.deepEqual(JSON.parse(filtered.stdout).modules, []);
  assert.equal(JSON.parse(filtered.stdout).skipped, 1);
});

test("automatic scope honors the package folder, language, tracked files and exclusions", t => {
  const cwd = scratch(t), src = join(cwd,"package with spaces");
  mkdirSync(src);
  for (const name of ["file.el","secrets.el",".shadow.el","private-notes.el"])
    writeFileSync(join(src,name), "(defun only-here () t)");
  writeFileSync(join(src,"other.py"), "def other(): pass");
  symlinkSync(join(src,"file.el"),join(src,"link.el"));
  track(cwd);
  writeFileSync(join(src,"untracked.el"),"(defun only-here () t)");
  const result = trace(src,"--source","file.el","only-here");
  assert.equal(result.status,0,result.stderr);
  const output = JSON.parse(result.stdout);
  assert.deepEqual(output.scope,["file.el"]);
  assert.equal(output.skipped,4);
  assert.ok(!result.stdout.includes("private-notes"));
  for (const name of ["untracked.el","link.el","secrets.el","other.py"]) {
    const bad = trace(src,"--source",name,"only-here");
    assert.equal(bad.status,name === "untracked.el" ? 71 : 1);
    assert.equal(bad.stdout,"");
  }
});

test("links, nested checkouts, binary and oversized inputs never become a trace", t => {
  const cwd = scratch(t);
  mkdirSync(join(cwd,"nested/.git"),{recursive:true});
  writeFileSync(join(cwd,"nested/x.el"),"(defun hidden () t)");
  writeFileSync(join(cwd,"binary.el"),Buffer.from([0,255]));
  writeFileSync(join(cwd,"large.el")," ".repeat(2_000_001));
  symlinkSync(join(cwd,"view.el"),join(cwd,"link.el"));
  for (const name of ["nested/x.el","binary.el","large.el","link.el","view.el"]) {
    const result = trace(cwd,"excerpt","view.el",name);
    assert.equal(result.status,1,name);
    assert.equal(result.stdout,"");
  }
});

test("disconnected entry stays disconnected, cycles and repeated calls terminate", async () => {
  const graph = await extractGraph([{path:"cycle.el", content: `
    (defun entry () (interactive) (a) (a))
    (defun a () (a) (b))
    (defun b () (a))
    (defun other () t)
    (ert-deftest t1 () (should (b)))`}]);
  const result = describe([graph],"b");
  assert.deepEqual(result.flow.map(d => d.name),["entry","a","b"]);
  assert.deepEqual(result.callers.map(d => d.name),["a"]);
  assert.deepEqual(result.callees.map(d => d.name),["a"]);
  assert.deepEqual(describe([graph],"b","other").flow,[]);
  assert.deepEqual(describe([graph],"b","t1").flow.map(d => d.name),["test/t1","b"]);
});

test("hook evidence points at the registration for this callback", async () => {
  const graph = await extractGraph([
    { path:"one.el", content:"(add-hook 'done-hook #'first)\n(defun first () t)" },
    { path:"two.el", content:`(defun second () t)
      (add-hook 'done-hook #'first)
      (add-hook 'done-hook #'second)` }
  ]);
  const result = describe([graph],"second");
  assert.deepEqual(result.hooks,[{name:"hook/done-hook", file:"two.el", line:3, callback:"second"}]);
  assert.deepEqual(describe([graph],"second","hook/done-hook").flow.map(d => d.name),
                   ["hook/done-hook","second"]);
  assert.deepEqual(result.callers,[]);
  assert.deepEqual(result.indirect,[]);
});

test("Doom leader bindings supply distinct evidence without inventing synchronous callers", async () => {
  const graph = await extractGraph([...files,{path:"keys.el",content:`
    (map! :leader
          (:prefix-map ("a" . "AI")
           :desc "Show context" "v" #'preview
           :desc "Dynamic" dynamic-key #'preview)
          (:prefix ("x" . "Other") "c" #'choose))
    (map! :map local-map "q" #'preview)
    '(map! :leader "fake" #'preview)`}]);
  const result = describe([graph],"excerpt");
  assert.deepEqual(result.bindings, [{name:"key/SPC a v",file:"keys.el",line:4,callback:"preview"}]);
  assert.deepEqual(result.callers.map(c => c.name),["snapshot"]);
  assert.deepEqual(result.flow.map(d => d.name),["preview","snapshot","excerpt"]);
  assert.ok(describe([graph],"choose").bindings.some(d => d.name === "key/SPC x c"));
});

test("ERT stubs neither hide real definitions nor introduce callers", async () => {
  const graph = await extractGraph([
    { path:"a.el", content:"(defun a () (b)) (defun b () (external)) (defun c () t)" },
    { path:"test/helper.el", content:"(defun external () t)\n(ert-deftest helper () (external))" },
    { path:"test/unit/test-a.el", content:"(unless (fboundp 'a) (defun a () (c)))" }
  ]);
  assert.equal(describe([graph],"a").target.file,"a.el");
  assert.deepEqual(describe([graph],"c").callers,[]);
  assert.deepEqual(describe([graph],"b").callers.map(d => d.name),["a"]);
  assert.deepEqual(describe([graph],"b").callees,[]);
  assert.deepEqual(describe([graph],"external").relatedTests.map(d => d.name),["test/helper"]);
});

test("ambiguous bridges cannot connect otherwise unrelated symbols", async () => {
  const graph = await extractGraph([
    {path:"one.py", content:"def outer():\n  helper()\ndef helper(): pass\n"},
    {path:"two.py", content:"def helper():\n  inner()\ndef inner(): pass\n"}
  ]);
  const result = describe([graph],"inner","outer");
  assert.deepEqual(result.flow,[]);
  assert.deepEqual(result.callers,[]);
  assert.ok(result.ambiguous>0);
});

test("a Python review maps the test and one possible continuation", async () => {
  const graph = await extractGraph([
    {path:"data.py",content:"def read(): return 1\ndef main(): return read()\n"},
    {path:"test_data.py",content:"def test_read():\n  assert main() == 1\n"}
  ]);
  const result = describe([graph],"main");
  assert.deepEqual(result.flow.map(d => d.name), ["main","read"]);
  assert.deepEqual(result.relatedTests.map(d => d.name), ["test_read"]);
});

test("a busy target reports any results omitted from the view", async () => {
  const graph = await extractGraph([{path:"busy.el",content:"(defun busy () t)\n" +
    Array.from({length:105},(_,i) => "(defun caller-" + i + " () (busy))").join("\n")}]);
  const result = describe([graph],"busy");
  assert.equal(result.callers.length,100);
  assert.equal(result.omitted,5);
});

test("editor exclusions reach the scanner before even an invalid file is parsed", t => {
  const cwd = scratch(t);
  writeFileSync(join(cwd,"omit-me.el"), "(defun broken ()");
  track(cwd);
  const result = spawnSync(launcher,
    ["trace","--source=command.el","--exclude-stdin","--","preview"],
    {cwd,encoding:"utf8",input:"omit-me.el\0view.el",timeout:10000});
  assert.equal(result.status,0,result.stderr);
  const output = JSON.parse(result.stdout);
  assert.deepEqual(output.scope,["command.el"]);
  assert.equal(output.skipped,2);
});

test("a large project must be narrowed instead of returning a truncated graph", t => {
  const cwd = scratch(t);
  for (let i=0; i<400; i++) writeFileSync(join(cwd,"file-" + i + ".el"), ";; stub\n");
  track(cwd);
  const result = trace(cwd,"--source","command.el","preview");
  assert.equal(result.status,70);
  assert.equal(result.stdout,"");
  assert.match(result.stderr,/400 files/);
  assert.equal(trace(cwd,"preview","command.el","view.el").status,0);
});

test("JavaScript and TypeScript share a scope and preserve cross-file evidence", t => {
  const cwd = scratch(t);
  writeFileSync(join(cwd,"page.ts"), "function page(){ return label(); }");
  writeFileSync(join(cwd,"format.js"), "function label(){ return true; }");
  writeFileSync(join(cwd,"page.test.ts"), "function verify(){ return page(); }");
  track(cwd);
  const result = trace(cwd,"--source","format.js","label");
  assert.equal(result.status,0,result.stderr);
  const output = JSON.parse(result.stdout);
  assert.deepEqual(output.scope.sort(),["format.js","page.test.ts","page.ts"]);
  assert.deepEqual(output.flow.map(d => d.name),["page","label"]);
  assert.deepEqual(output.relatedTests.map(d => d.name),["verify"]);
});

test("an unscoped trace never links unrelated languages by name", t => {
  const cwd = scratch(t);
  writeFileSync(join(cwd,"app.py"),
    "def main(): return next_step()\ndef ask_price(): return 42\ndef helper(): return ask_price()\n");
  writeFileSync(join(cwd,"app.el"), "(defun next_step () (ask_price))\n(defun helper () nil)\n");
  track(cwd);
  for (const files of [[], ["app.py","app.el"]]) {
    const result = trace(cwd,"ask_price",...files);
    assert.equal(result.status,0,result.stderr);
    const output = JSON.parse(result.stdout);
    assert.deepEqual(output.callers.map(d => d.name), ["helper"]);
    assert.deepEqual(output.flow.map(d => d.name), ["helper","ask_price"]);
    assert.deepEqual(output.indirect, []);
    assert.equal(output.ambiguous,0);
  }
  assert.equal(trace(cwd, "helper").status,1);
  assert.equal(trace(cwd, "--source=app.py","helper").status,0);
  assert.equal(trace(cwd, "--source=","ask_price").status,1);
});
