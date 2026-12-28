import { alternatives } from "./dispatch.mjs";

// Keep the path and the impact list on the same set of Chiasmus call facts.
// A breadth-first walk gives one short, concrete route without parsing Prolog
// output, enumerating every possible path or recursing through cycles.
const testFile = /(^|\/)(test_[^/]+\.py|[^/]+_test\.(go|py|rs)|[^/]+\.(test|spec)\.[cm]?[jt]sx?)$/;
const isTest = def => def.name.startsWith("test/") || testFile.test(def.file);
const isHook = def => def.name.startsWith("hook/");
const isBinding = def => def.name.startsWith("key/");
const fixture = d => /(^|\/)tests?\/.*\.el$/.test(d.file);
const allowed = (a,b) => a && b && a !== b && (!fixture(b) || fixture(a) || isTest(a));
const ordinary = def => !isTest(def) && !isHook(def) && !isBinding(def);
const entry = def => def.command || def.name === "main" || def.name.endsWith(".main");
const location = ({ name, file, line, callback }) =>
  callback ? { name, file, line, callback } : { name, file, line };

function resolve(definitions, symbol) {
  const matches = definitions.filter(d => d.name === symbol || d.name === "test/" + symbol ||
    (!symbol.includes(".") && /\.go$/i.test(d.file) && d.name.endsWith("." + symbol)));
  if (matches.length !== 1) {
    const candidates = matches.slice(0, 5).map(d => d.name + " (" + d.file + ":" + d.line + ")");
    throw new Error("Expected one definition of " + symbol + ", found " + matches.length +
      (matches.length ? ". Candidates: " + candidates.join(", ") : ". Check the saved name and scope."));
  }
  return matches[0];
}

function index(defines, calls) {
  const unique = new Map();
  for (const def of defines) unique.set(def.name, unique.has(def.name) ? null : def);
  const incoming = new Map(), outgoing = new Map();
  const uncertain = [];
  function addNeighbour(map, from, to) {
    if (!map.has(from)) map.set(from, new Set());
    map.get(from).add(to);
  }
  for (const { caller, callee, registration, callerFile } of calls) {
    const a = registration ?? unique.get(caller), b = unique.get(callee);
    if (callerFile && a && a.file !== callerFile) continue;
    if (a === null || b === null) uncertain.push({ a, b });
    // An external package can have its only definition in the ERT harness.
    // Production calls must never resolve to a batch-only stand-in.
    if (!allowed(a,b)) continue;
    addNeighbour(incoming, b, a);
    addNeighbour(outgoing, a, b);
  }
  return { incoming, outgoing, uncertain, unique };
}

function walk(start, edges) {
  const previous = new Map([[start, null]]);
  for (const node of previous.keys()) {
    for (const neighbor of edges.get(node) ?? []) {
      if (!previous.has(neighbor)) previous.set(neighbor, node);
    }
  }
  return previous;
}

function chain(previous, node) {
  const path = [];
  for (; node; node = previous.get(node)) path.push(node);
  return path;
}

function suggestedStart(target, previous, incoming) {
  const candidates = [...previous.keys()].filter(ordinary);
  return candidates.find(entry) ??
    candidates.find(d => ![...incoming.get(d) ?? []].some(ordinary)) ??
    candidates.at(-1) ?? target;
}

function withoutStubs(graph) {
  // ERT suites define stand-ins for missing features in batch Emacs. When
  // the implementation is present, never jump into one of these stubs.
  const implemented = new Set(graph.defines.filter(d => !fixture(d)).map(d => d.name));
  const defines = graph.defines.filter(d => !fixture(d) || !implemented.has(d.name));
  return { defines, calls: graph.calls };
}

// The popup navigates one immutable snapshot. Export only locations and
// resolved links, never source, signatures or the project's raw parse tree.
// Node IDs refer to this response alone. Reuse Trace's resolution and keep
// each event registration's own source line, even on a shared hook.
export function explore(graphs, scope) {
  const files = new Map(scope.map((path, i) => [path, i]));
  const nodes = [], edges = [], possible = [];
  let ambiguous = 0;
  for (const { defines, calls } of graphs.map(withoutStubs)) {
    const { outgoing, uncertain, unique } = index(defines, calls);
    ambiguous += uncertain.length;
    const ids = new Map();
    function record(def, endLine = def.endLine) {
      const file = files.get(def.file);
      if (file === undefined || !Number.isSafeInteger(def.line) || def.line < 1 ||
          !def.name || /[\p{Cc}\p{Cf}]/u.test(def.name))
        throw new Error("Chiasmus returned an invalid definition location.");
      const kind = isTest(def) ? "test" : isBinding(def) ? "key" : isHook(def) ? "hook" :
        entry(def) ? "entry" : "definition";
      ids.set(def, nodes.length);
      nodes.push([file, def.line, def.name, kind, endLine ?? 0]);
    }
    for (const def of defines) if (!isBinding(def) && !isHook(def)) record(def);
    for (const { registration, endLine } of calls) if (registration) record(registration, endLine);
    for (const [caller, targets] of outgoing) {
      for (const target of targets) {
        if (ids.has(caller) && ids.has(target)) edges.push([ids.get(caller), ids.get(target)]);
      }
    }
    for (const caller of defines) {
      if (!ids.has(caller) || !caller[alternatives]) continue;
      const seen = new Set();
      for (const {callee,line,via} of caller[alternatives]) {
        const target = unique.get(callee);
        if (!unique.get(caller.name) || target === null) { ambiguous++; continue; }
        if (!allowed(caller,target) || !ids.has(target)) continue;
        const key = [ids.get(target),line,via].join(":");
        if (!seen.has(key)) possible.push([ids.get(caller),ids.get(target),line,via]);
        seen.add(key);
      }
    }
  }
  const languages = [...new Set(graphs.flatMap(g => g.files.map(f => f.language)))];
  return { kind: "explore", languages, nodes, edges, possible, ambiguous };
}

export function describe(graphs, symbol, from) {
  // Resolve the requested name across the entire scope, then follow
  // evidence only within the target's language family.
  const groups = graphs.map(withoutStubs);
  const target = resolve(groups.flatMap(g => g.defines), symbol);
  const { defines, calls } = groups.find(g => g.defines.includes(target));
  const { incoming, outgoing, uncertain } = index(defines, calls);
  const previous = walk(target, incoming);
  const start = from?.startsWith("hook/") ? resolve([...previous.keys()], from) :
    from ? resolve(defines, from) : suggestedStart(target, previous, incoming);
  const path = previous.has(start) ? chain(previous, start) : [];
  // A representative continuation is useful for a top-level command. Keep
  // the other direct branches available and never loop back into this path.
  if (!from && ordinary(target) && outgoing.has(target)) {
    const next = walk(target, outgoing);
    const end = [...next.keys()].find(d => !outgoing.has(d) && ordinary(d));
    const rest = chain(next, end).reverse().slice(1);
    if (!rest.some(d => previous.has(d))) path.push(...rest);
  }

  let omitted = 0;
  function rows(defs) {
    omitted += Math.max(0, defs.length - 100);
    return defs.slice(0, 100).map(location);
  }
  const affected = [...previous.keys()].slice(1);
  return {
    target: location(target), from: from ? location(start) : null,
    flow: path.map(location),
    callers: rows(affected.filter(d => ordinary(d) && previous.get(d) === target)),
    callees: rows([...outgoing.get(target) ?? []].filter(ordinary)),
    indirect: rows(affected.filter(d => ordinary(d) && previous.get(d) !== target)),
    hooks: rows(affected.filter(isHook)),
    bindings: rows(affected.filter(isBinding)),
    relatedTests: rows(affected.filter(isTest)),
    // Report only ambiguities at this trace's boundary, not unrelated files.
    ambiguous: uncertain.filter(({ a, b }) => a === target || previous.has(b)).length,
    omitted
  };
}
