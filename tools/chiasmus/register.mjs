// Emacs Lisp adapter for Chiasmus 0.1.41.
// Static candidates only. This code never evaluates an Emacs Lisp form.
import { registerAdapter } from "chiasmus/graph";

function symbol(node) {
  return node?.type === "symbol" ? node.text : undefined;
}

function literal(node) {
  if (node?.type === "quote" && ["'", "#'"].includes(node.firstChild.text))
    return symbol(node.firstNamedChild);
  if (node?.type === "special_form" && ["function", "quote"].includes(node.child(1)?.text))
    return symbol(node.firstNamedChild);
}

// Workbench uses Doom's normal-state space leader. Limit this to literal
// map! forms. A dynamic prefix, map or computed binding needs human review.
function leaderBindings(parts, record, prefix = "SPC") {
  function key(node) {
    if (node?.type === "string" && /^"[^"\\\p{Cc}\p{Cf}]{1,32}"$/u.test(node.text))
      return node.text.slice(1, -1);
  }
  for (let i = 0; i < parts.length; i++) {
    const part = parts[i];
    if (symbol(part) === ":desc") { i++; continue; }
    if (part.type === "list") {
      const [head, spec, ...tail] = part.namedChildren.filter(n => n.type !== "comment");
      if (![":prefix", ":prefix-map"].includes(symbol(head))) continue;
      const group = key(spec?.type === "list" ? spec.firstNamedChild : spec);
      if (group) leaderBindings(tail, record, prefix + " " + group);
    } else if (key(part)) {
      const command = literal(parts[++i]);
      if (command) record(prefix + " " + key(part), command, part);
    } else return;
  }
}

function extract(root, file) {
  if (root.hasError) throw new Error("Incomplete Emacs Lisp parse in " + file);
  const defines = [], calls = [], imports = [], exports = [];
  const events = new Set();
  const edge = (caller, callee) => {
    if (caller && callee) calls.push({ caller, callee, callerFile: file });
  };
  const define = (name, node, params, body = []) => {
    const def = { file, name, kind: "function", line: node.startPosition.row + 1,
                  endLine: node.endPosition.row + 1 };
    if (body.some(n => n.type === "special_form" && n.child(1)?.text === "interactive"))
      def.command = true;
    if (params?.type === "list") def.signature = params.text;
    defines.push(def);
    exports.push({ file, name });
  };
  function register(label, callback, node) {
    if (!events.has(label)) define(label, node);
    events.add(label);
    // Multiple modules can register different callbacks on one event.
    calls.push({ caller: label, callee: callback,
                 registration: { name: label, file, line: node.startPosition.row + 1, callback } });
  }

  function visit(node, caller) {
    if (!node || node.type === "comment") return;
    const standard = ["function_definition", "macro_definition"].includes(node.type);
    if (!standard && node.type !== "list" && node.type !== "special_form") return;
    const parts = node.namedChildren.filter(child => child.type !== "comment");
    const head = node.type === "list" ? symbol(parts.shift()) : node.child(1)?.text;
    const [first, second] = parts;
    const walk = child => visit(child, caller);

    if (standard || ["cl-defun", "cl-defmacro", "cl-defsubst", "ert-deftest"].includes(head)) {
      const name = symbol(first);
      if (!name) return;
      const entry = head === "ert-deftest" ? "test/" + name : name;
      define(entry, node, second, parts.slice(2));
      for (const form of parts.slice(2)) visit(form, entry);
      return;
    }
    // Quoted forms, argument lists and variable bindings do not call their heads.
    if (["quote", "function", "declare", "declare-function", "interactive"].includes(head)) return;
    if (head === "require") {
      const name = literal(first);
      if (name) imports.push({ file, name, source: name });
      return;
    }
    if (head === "map!" && symbol(first) === ":leader") {
      leaderBindings(parts.slice(1), (keys, command, at) => register("key/" + keys, command, at));
      return;
    }
    if (head === "add-hook") {
      const event = literal(first), callback = literal(second);
      if (event && callback) {
        // A hook is a possible event dispatch, not a synchronous call at registration.
        register("hook/" + event, callback, node);
      }
      return;
    }
    if (["let", "let*", "when-let", "when-let*", "if-let", "if-let*",
         "and-let*", "pcase-let", "pcase-let*"].includes(head)) {
      const bindings = first?.namedChildren.filter(c => c.type !== "comment") ?? [];
      if (["when-let", "if-let"].includes(head) && symbol(bindings[0])) {
        bindings.slice(1).forEach(walk);
      } else {
        for (const binding of bindings) {
          if (binding.type !== "list") continue;
          const fields = binding.namedChildren.filter(c => c.type !== "comment");
          // when-let* permits an unbound condition, written ((predicate ...)).
          fields.slice(fields.length === 1 && head.endsWith("-let*") ? 0 : 1).forEach(walk);
        }
      }
      parts.slice(1).forEach(walk);
      return;
    }
    if (["lambda", "cl-destructuring-bind", "cl-labels", "cl-flet", "dolist", "dotimes"].includes(head)) {
      if (["dolist", "dotimes"].includes(head)) first?.namedChildren.slice(1).forEach(walk);
      parts.slice(1).forEach(walk);
      return;
    }
    if (["cond", "pcase", "pcase-exhaustive", "condition-case", "condition-case-unless-debug"].includes(head)) {
      const skip = head === "cond" ? 0 : head.startsWith("pcase") ? 1 : 2;
      parts.slice(0, skip).forEach(walk);
      for (const clause of parts.slice(skip))
        clause.namedChildren.slice(skip === 0 ? 0 : 1).forEach(walk);
      return;
    }
    if (["funcall", "apply", "call-interactively"].includes(head)) edge(caller, literal(first));
    if (node.type === "list") edge(caller, head);
    parts.forEach(walk);
  }
  for (const child of root.namedChildren) visit(child, undefined);
  return { defines, calls, imports, exports, contains: [] };
}

registerAdapter({
  language: "elisp",
  extensions: [".el"],
  grammar: { package: "tree-sitter-elisp" },
  extract,
});
