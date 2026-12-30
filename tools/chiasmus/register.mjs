// Emacs Lisp adapter for Chiasmus 0.1.41.
// Static candidates only. This code never evaluates an Emacs Lisp form.
import { extractGraph, registerAdapter } from "chiasmus/graph";
import { symbol, literal, choices, dispatch } from "./dispatch.mjs";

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
    if (caller && callee) calls.push({ caller: caller.name, callee, callerFile: file });
  };
  const define = (name, node, params, body = []) => {
    const def = { file, name, kind: "function", line: node.startPosition.row + 1,
                  endLine: node.endPosition.row + 1 };
    if (body.some(n => n.type === "special_form" && n.child(1)?.text === "interactive"))
      def.command = true;
    if (params?.type === "list") def.signature = params.text;
    defines.push(def);
    exports.push({ file, name });
    return def;
  };
  function register(label, callback, node) {
    if (!events.has(label)) define(label, node);
    events.add(label);
    // Multiple modules can register different callbacks on one event.
    calls.push({ caller: label, callee: callback, endLine: node.endPosition.row + 1,
                 registration: { name: label, file, line: node.startPosition.row + 1, callback } });
  }

  function visit(node, caller, locals) {
    if (!node || node.type === "comment") return;
    const standard = ["function_definition", "macro_definition"].includes(node.type);
    if (!standard && node.type !== "list" && node.type !== "special_form") return;
    const parts = node.namedChildren.filter(child => child.type !== "comment");
    const head = node.type === "list" ? symbol(parts.shift()) : node.child(1)?.text;
    const [first, second] = parts;
    const walk = child => visit(child, caller, locals);

    if (standard || ["cl-defun", "cl-defmacro", "cl-defsubst", "ert-deftest"].includes(head)) {
      const name = symbol(first);
      if (!name) return;
      const entry = head === "ert-deftest" ? "test/" + name : name;
      const definition = define(entry, node, second, parts.slice(2));
      for (const form of parts.slice(2)) visit(form, definition);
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
      const scope = new Map(locals);
      const visible = head.endsWith("*") ? scope : locals;
      if (["when-let", "if-let"].includes(head) && symbol(bindings[0])) {
        bindings.slice(1).forEach(walk);
        scope.set(symbol(bindings[0]), choices(bindings[1], locals));
      } else {
        for (const binding of bindings) {
          if (symbol(binding)) scope.delete(binding.text);
          if (binding.type !== "list") continue;
          const fields = binding.namedChildren.filter(c => c.type !== "comment");
          // when-let* permits an unbound condition, written ((predicate ...)).
          fields.slice(fields.length === 1 && head.endsWith("-let*") ? 0 : 1)
            .forEach(form => visit(form, caller, visible));
          if (symbol(fields[0])) scope.set(fields[0].text, choices(fields[1], visible));
        }
      }
      parts.slice(1).forEach(form => visit(form, caller, scope));
      return;
    }
    if (["lambda", "cl-destructuring-bind", "cl-labels", "cl-flet", "dolist", "dotimes"].includes(head)) {
      if (["dolist", "dotimes"].includes(head)) first?.namedChildren.slice(1).forEach(walk);
      // A parameter or destructured binding may shadow an enclosing local.
      parts.slice(1).forEach(form => visit(form, caller));
      return;
    }
    if (["cond", "pcase", "pcase-exhaustive", "condition-case", "condition-case-unless-debug"].includes(head)) {
      const skip = head === "cond" ? 0 : head.startsWith("pcase") ? 1 : 2;
      parts.slice(0, skip).forEach(walk);
      for (const clause of parts.slice(skip))
        clause.namedChildren.slice(skip === 0 ? 0 : 1).forEach(walk);
      return;
    }
    if (locals && ["setq","setq-local","setf"].includes(head))
      for (let i = 0; i < parts.length; i += 2) locals.delete(symbol(parts[i]));
    if (["funcall", "apply", "call-interactively"].includes(head)) edge(caller, literal(first));
    dispatch(caller, node, head, parts, locals);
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

// A missing native grammar can look like a successful graph with no definitions.
// Test the actual adapter on a separate in-memory file, never part of the map.
export async function verifyElisp() {
  const probe = await extractGraph([{path: "probe.el", content: "(defun probe () nil)"}]);
  if (!probe.defines.some(def => def.name === "probe"))
    throw new Error("Emacs Lisp parser unavailable. Run just setup-trace in Workbench.");
}
