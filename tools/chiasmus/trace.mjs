import "./register.mjs";
import { extractGraph } from "chiasmus/graph";
import { parseArgs } from "node:util";
import { readFileSync } from "node:fs";
import { describe } from "./graph.mjs";
import { readSources } from "./sources.mjs";

const usage = "Usage: workbench trace [--from ENTRY] [--source FILE] TARGET [FILE ...]";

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
  const { inputs, skipped } = readSources(values.source, files, new Set(excluded));
  const graph = await extractGraph(inputs);
  const mapped = new Set(graph.files?.map(f => f.path));
  const missing = inputs.filter(f => !mapped.has(f.path)).map(f => f.path);
  if (missing.length) throw new Error("Files missing from graph: " + missing.join(", "));
  const result = describe(graph, symbol, values.from);
  console.log(JSON.stringify({
    version: 1, scope: [...mapped], skipped, ...result,
    caution: "Static candidates on disk. Check unsaved changes, callbacks, other languages and process boundaries. Missing links do not imply safety."
  }, null, 2));
}

main().catch(err => {
  console.error(err.message.replace(/[\p{Cc}\p{Cf}]/gu, " ").slice(0, 800));
  process.exitCode = 1;
});
