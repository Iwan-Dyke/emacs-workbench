// Private metadata on definition objects. A possible target must never enter
// Chiasmus's ordinary calls, the MCP graph or a Trace shortest path.
export const alternatives = Symbol("possible Elisp calls");

export function symbol(node) {
  return node?.type === "symbol" ? node.text : undefined;
}

export function literal(node) {
  if (node?.type === "quote" && ["'", "#'"].includes(node.firstChild.text))
    return symbol(node.firstNamedChild);
  if (node?.type === "special_form" && ["function", "quote"].includes(node.child(1)?.text))
    return symbol(node.firstNamedChild);
}

const forms = node => node.namedChildren.filter(n => n.type !== "comment");

// Follow only expressions that can supply the *value* of the callback.
// Predicates, patterns, data, computed symbols and unknown parameters are
// never candidates. The surrounding visitor still sees calls in predicates.
export function choices(node, bindings, depth = 0) {
  if (!node || depth > 16) return [];
  const name = literal(node);
  if (name) return [name];
  if (symbol(node)) return bindings?.get(node.text) ?? [];
  if (node.type !== "list" && node.type !== "special_form") return [];
  const args = forms(node);
  const head = node.type === "list" ? symbol(args.shift()) : node.child(1)?.text;
  let results;
  switch (head) {
    case "if": results = args.length > 2 ? [args[1], args.at(-1)] : [args[1]]; break;
    case "or": results = args; break;
    case "and": case "progn": case "when": case "unless": results = [args.at(-1)]; break;
    case "cond": case "pcase": case "cl-case":
      results = args.slice(head === "cond" ? 0 : 1)
        .filter(n => n.type === "list" && forms(n).length > 1).map(n => forms(n).at(-1));
      break;
    default: return [];
  }
  return [...new Set(results.flatMap(n => choices(n, bindings, depth + 1)))];
}

const callbacks = new Map([
  ...["mapcar", "mapc", "mapcan", "mapconcat", "maphash", "seq-map", "seq-filter",
      "seq-find", "seq-every-p", "seq-some", "cl-some", "cl-every", "cl-remove-if",
      "cl-remove-if-not", "cl-find-if"].map(f => [f, 0]),
  ["run-with-timer", 2], ["run-with-idle-timer", 2], ["run-at-time", 2]
]);

export function dispatch(caller, node, head, args, bindings) {
  if (!caller) return;
  const indirect = head === "funcall" || head === "apply" || head === "call-interactively";
  const position = indirect ? 0 : callbacks.get(head);
  if (position === undefined || (indirect && literal(args[0]))) return;
  for (const callee of choices(args[position], bindings)) {
    (caller[alternatives] ??= []).push({ callee, via: head, line: node.startPosition.row + 1 });
  }
}
