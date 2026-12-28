// Reuse the public Tree-sitter packages in Chiasmus's lockfile. Its parser
// and grammars share an ABI different from Workbench's Emacs Lisp grammar.
import { createRequire } from "node:module";
import { alternatives } from "./dispatch.mjs";
const grammar = createRequire(import.meta.resolve("chiasmus/graph"));
const parsers = new Map();

function parserFor(language) {
  if (!parsers.has(language)) {
    const parser = new (grammar("tree-sitter"))();
    const syntax = language === "tsx" || language === "typescript" ?
      grammar("tree-sitter-typescript")[language] : grammar("tree-sitter-" + language);
    parser.setLanguage(syntax);
    parsers.set(language, parser);
  }
  return parsers.get(language);
}

const field = (node, name) => node?.childForFieldName(name);
const identifier = node => node?.type === "identifier" ? node.text : undefined;
const unwrap = node => node?.type === "parenthesized_expression" ? node.firstNamedChild : node;

// Only the invoked expression or an immediately preceding simple assignment.
// Nothing crosses a statement, scope or mutable rebinding.
function expression(call) {
  const fn = unwrap(field(call, "function"));
  if (!identifier(fn)) return fn;
  const statement = call.parent;
  if (!["expression_statement", "return_statement"].includes(statement.type)) return;
  const previous = statement.previousNamedSibling;
  if (!previous || previous.namedChildCount !== 1) return;
  const binding = previous.firstNamedChild;
  if (binding.type === "assignment" && identifier(field(binding, "left")) === fn.text)
    return unwrap(field(binding, "right"));
  if (binding.type === "variable_declarator" && identifier(field(binding, "name")) === fn.text)
    return unwrap(field(binding, "value"));
}

function owner(call, definitions) {
  for (let node = call.parent; node; node = node.parent) {
    if (node.type === "lambda") return;
    if (!["function_definition", "function_declaration", "method_definition",
          "arrow_function", "function_expression"].includes(node.type)) continue;
    const name = identifier(field(node, "name")) ??
      (node.parent.type === "variable_declarator" ? identifier(field(node.parent, "name")) : undefined);
    const def = definitions.get(name);
    if (!def || node.hasError || def.line !== node.startPosition.row + 1) return;
    const params = field(node, "parameters")?.descendantsOfType("identifier") ?? [];
    return {def, params: [field(node, "parameter")?.text, ...params.map(n => n.text)]};
  }
}

function callName(call) {
  const fn = unwrap(field(call, "function"));
  return identifier(fn) ?? identifier(field(fn, "property")) ?? identifier(field(fn, "attribute"));
}

// The pinned extractor gives us start lines, but generally no end lines.
// Match its definitions, never add a node just because the parser saw one.
const declarations = {
  python: ["function_definition", "class_definition"],
  go: ["function_declaration", "method_declaration", "type_spec"],
  rust: ["function_item", "function_signature_item", "struct_item", "enum_item", "trait_item"]
};
const jsDeclarations = ["function_declaration", "method_definition", "class_declaration", "variable_declarator"];

function annotateRanges(root, lang, definitions) {
  const spans = new Map();
  for (const node of root.descendantsOfType(declarations[lang] ?? jsDeclarations)) {
    const name = field(node, "name")?.text;
    if (!name || node.hasError) continue;
    // For arrow functions the extractor records the start of the declaration.
    const variable = node.type === "variable_declarator";
    if (variable && field(node, "value")?.type !== "arrow_function") continue;
    const start = (variable ? node.parent : node).startPosition.row + 1;
    const key = start + ":" + name;
    spans.set(key, spans.has(key) ? 0 : node.endPosition.row + 1);
  }
  for (const def of definitions) {
    const name = lang === "go" ? def.name.split(".").at(-1) : def.name;
    const end = spans.get(def.line + ":" + name);
    if (end) def.endLine ??= end;
  }
}

export function annotateExplorer(graph, inputs) {
  const byFile = new Map();
  const shadowed = new Map();
  for (const def of graph.defines) {
    if (!byFile.has(def.file)) byFile.set(def.file, []);
    byFile.get(def.file).push(def);
  }
  for (const {path, content} of inputs) {
    const lang = /\.pyw?$/i.test(path) ? "python" : /\.tsx$/i.test(path) ? "tsx" :
      /\.[mc]?ts$/i.test(path) ? "typescript" : /\.[mc]?jsx?$/i.test(path) ? "javascript" :
      /\.go$/i.test(path) ? "go" : /\.rs$/i.test(path) ? "rust" : null;
    const definitions = byFile.get(path);
    if (!lang || !definitions) continue;
    const tree = parserFor(lang).parse(content, null, {bufferSize: content.length * 4 + 1024});
    annotateRanges(tree.rootNode, lang, definitions);
    const python = lang === "python";
    if (lang === "go" || lang === "rust" || !content.includes(python ? "else" : "?")) continue;
    const defs = new Map(definitions.map(def => [def.name, def]));
    const imports = new Set(graph.imports.filter(i => i.file === path).map(i => i.name));
    const calls = tree.rootNode.descendantsOfType(python ? "call" : "call_expression");
    const local = new Set();
    for (const call of calls) {
      const expr = expression(call);
      if (expr?.type !== (python ? "conditional_expression" : "ternary_expression")) continue;
      const scope = owner(call, defs);
      if (!scope) continue;
      // The upstream graph stores a bare call to the variable. It must not
      // become a static link to an unrelated function with that name.
      const variable = identifier(unwrap(field(call, "function")));
      if (variable) {
        local.add(call.id);
        if (!shadowed.has(scope.def.name)) shadowed.set(scope.def.name, new Set());
        shadowed.get(scope.def.name).add(variable);
      }
      const choices = python ? [expr.firstNamedChild, expr.lastNamedChild] :
        [field(expr, "consequence"), field(expr, "alternative")];
      for (const branch of choices) {
        const callee = identifier(unwrap(branch));
        if (!callee || scope.params.includes(callee) || !(defs.has(callee) || imports.has(callee))) continue;
        (scope.def[alternatives] ??= []).push({callee, via: "conditional", line: call.startPosition.row + 1});
      }
    }
    // The upstream pair is already deduplicated. Keep it if a separate
    // direct call exists, including a method with the same short name.
    if (local.size) for (const call of calls) {
      if (local.has(call.id)) continue;
      const scope = owner(call, defs);
      if (scope) shadowed.get(scope.def.name)?.delete(callName(call));
    }
  }
  if (shadowed.size)
    graph.calls = graph.calls.filter(({caller, callee}) => !shadowed.get(caller)?.has(callee));
}
