import { verifyElisp } from "./register.mjs";
import { extractGraph } from "chiasmus/graph";
import { parseArgs } from "node:util";
import { createHash } from "node:crypto";
import { execFile } from "node:child_process";
import { fileURLToPath } from "node:url";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { describe, explore } from "./graph.mjs";
import { annotateExplorer } from "./conditional.mjs";
import { readSources, SourceError } from "./sources.mjs";

const usage = "Usage: workbench trace [--from ENTRY] [--source FILE] TARGET [FILE ...]\n" +
              "       workbench trace --explore [--source FILE]\n" +
              "       workbench trace --lineage [--source FILE]";

// Pass only the sources already checked by the Workbench reader. The parser
// gets no discovery rights, search path from the project or live connection.
function lineage(groups, skipped) {
  const worker = fileURLToPath(new URL("./lineage/read.py", import.meta.url));
  const inputs = [...groups.values()].flat();
  const child = execFile("python3", ["-BIS", worker], {
    cwd: dirname(worker), timeout: 16000, maxBuffer: 2000000, env: { PATH: process.env.PATH }
  }, (error, output) => {
    if (!error) return process.stdout.write(output);
    const code = error.code;
    process.exitCode = [3, 4].includes(code) ? code : 1;
    console.error(code === 3 ? "Run just setup-data-flow in Workbench first." :
      code === 4 ? "No supported SQL queries or named outputs found." :
      "Cannot map these pipelines. Check Python or try a smaller directory.");
  });
  child.stdin.on("error", () => {}); // The callback reports early parser exits privately.
  child.stdin.end(JSON.stringify({ inputs, skipped }) + "\n");
}

// Chiasmus resolves Go package names by walking the filesystem all the way
// to /. In this one-shot CLI, give it just the approved module directives
// and a root marker. No source files or dependency lists are written.
async function scopedGraph(inputs, modules) {
  if (!inputs.some(f => /\.go$/i.test(f.path))) return extractGraph(inputs);
  const original = process.cwd();
  const root = mkdtempSync(join(tmpdir(), "workbench-go-"));
  try {
    const markers = new Map([["go.mod", "workbench.invalid"], ...modules]);
    for (const [name, module] of markers) {
      const path = join(root, name);
      mkdirSync(dirname(path), { recursive: true, mode: 0o700 });
      writeFileSync(path, "module " + module + "\n", { flag: "wx", mode: 0o600 });
    }
    process.chdir(root);
    return await extractGraph(inputs);
  } finally {
    process.chdir(original);
    rmSync(root, { recursive: true, force: true });
  }
}

async function main() {
  const { values, positionals } = parseArgs({
    options: { from: { type: "string" }, source: { type: "string" }, explore: { type: "boolean" },
               lineage: { type: "boolean" }, "exclude-stdin": { type: "boolean" }, help: { type: "boolean" } },
    allowPositionals: true
  });
  if (values.help) return console.log(usage);
  const [symbol, ...files] = positionals;
  if (values.explore && values.lineage) throw new Error(usage);
  if (values.explore || values.lineage ? positionals.length || values.from !== undefined :
      !symbol || [symbol, values.from].some(s => s !== undefined &&
      (!s || s.length > 200 || /[\s\p{Cc}\p{Cf}]/u.test(s)))) throw new Error(usage);
  // Emacs applies its own additional path regexp in its native syntax.
  const excluded = values["exclude-stdin"] ? readFileSync(0, "utf8").split("\0") : [];
  const { groups, modules, skipped } = readSources(values.source, files, new Set(excluded), values.lineage);
  if (values.lineage) return lineage(groups, skipped);
  const graphs = [], mapped = new Set(), missing = [], hashes = new Map();
  for (const inputs of groups.values()) {
    if (/\.el$/i.test(inputs[0].path)) {
      try { await verifyElisp(); }
      catch { throw new SourceError(67, "Emacs Lisp parser unavailable. Run just setup-trace in Workbench."); }
    }
    const graph = await scopedGraph(inputs, modules);
    if (values.explore) annotateExplorer(graph, inputs);
    graphs.push(graph);
    for (const file of graph.files) mapped.add(file.path);
    for (const file of inputs) {
      if (!mapped.has(file.path)) missing.push(file.path);
      if (values.explore) hashes.set(file.path, createHash("sha256").update(file.content).digest("hex"));
    }
  }
  if (missing.length) throw new Error("Files missing from graph: " + missing.join(", "));
  const scope = [...mapped];
  const result = values.explore ? explore(graphs, scope) : describe(graphs, symbol, values.from);
  // Capture imports must refer to the same saved code, even after a checkout
  // where line numbers and symbol names happen to stay exactly the same.
  if (values.explore) result.hashes = scope.map(file => hashes.get(file));
  const output = JSON.stringify({
    version: 1, scope, modules: [...modules.keys()], skipped, ...result,
    caution: "Static candidates on disk. Check unsaved changes, callbacks, other languages and process boundaries. Missing links do not imply safety."
  }, null, values.explore ? 0 : 2);
  if (values.explore && Buffer.byteLength(output) >= 2_000_000)
    throw new SourceError(70, "Graph too large. Run from a smaller package directory.");
  console.log(output);
}

main().catch(err => {
  console.error(err.message.replace(/[\p{Cc}\p{Cf}]/gu, " ").slice(0, 800));
  process.exitCode = err instanceof SourceError ? err.status : 1;
});
