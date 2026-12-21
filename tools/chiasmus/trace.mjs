import "./register.mjs";
import { extractGraph } from "chiasmus/graph";
import { parseArgs } from "node:util";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { describe } from "./graph.mjs";
import { readSources } from "./sources.mjs";

const usage = "Usage: workbench trace [--from ENTRY] [--source FILE] TARGET [FILE ...]";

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
    options: { from: { type: "string" }, source: { type: "string" },
               "exclude-stdin": { type: "boolean" }, help: { type: "boolean" } },
    allowPositionals: true
  });
  if (values.help) return console.log(usage);
  const [symbol, ...files] = positionals;
  if (!symbol || [symbol, values.from].some(s => s !== undefined &&
      (!s || s.length > 200 || /[\s\p{Cc}\p{Cf}]/u.test(s)))) throw new Error(usage);
  // Emacs applies its own additional path regexp in its native syntax.
  const excluded = values["exclude-stdin"] ? readFileSync(0, "utf8").split("\0") : [];
  const { groups, modules, skipped } = readSources(values.source, files, new Set(excluded));
  const graphs = [], mapped = new Set(), missing = [];
  for (const inputs of groups.values()) {
    const graph = await scopedGraph(inputs, modules);
    graphs.push(graph);
    for (const file of graph.files) mapped.add(file.path);
    for (const file of inputs) if (!mapped.has(file.path)) missing.push(file.path);
  }
  if (missing.length) throw new Error("Files missing from graph: " + missing.join(", "));
  const result = describe(graphs, symbol, values.from);
  console.log(JSON.stringify({
    version: 1, scope: [...mapped], modules: [...modules.keys()], skipped, ...result,
    caution: "Static candidates on disk. Check unsaved changes, callbacks, other languages and process boundaries. Missing links do not imply safety."
  }, null, 2));
}

main().catch(err => {
  console.error(err.message.replace(/[\p{Cc}\p{Cf}]/gu, " ").slice(0, 800));
  process.exitCode = 1;
});
