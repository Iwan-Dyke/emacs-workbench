# 0071. Trace saved project code inside the current workspace

Date 2026-12-21 · Accepted

## Context

An editor excerpt shows current intent. It rarely shows which other flows
depend on the selected symbol. Chiasmus can map several of our languages,
but its built-in Lisp parsers do not recognise Emacs Lisp. A saved call
graph can also disagree with what a developer sees in a modified buffer.

## Decision

Use the existing project layout and [editor scope](0070-read-active-editor-context.md).
Keep a read-only bottom panel per frame. The panel owns its background job
and returns source jumps to the original editor. Cancelling or refreshing a
job cannot repaint a newer result. The same process lifecycle handles Jira
and dashboard jobs. Only their trusted Emacs children use the Lisp decoder.
Trace accepts JSON.

Pin Chiasmus and the Lisp grammar in `tools/chiasmus`. Load the adapter
through Chiasmus's graph API. Separate file selection, extraction, graph
traversal and presentation. Walk resolved edges breadth first to return one
short route and callers with definition locations. Keep registered keys,
hooks and candidate tests distinct. Stop at ambiguous names and surface gaps.
Bound discovery to tracked code within the selected folder. Support explicit
file lists in the CLI.

Run Trace on demand. The user can install the graph dependencies once and
use the CLI without MCP. The optional upstream MCP process has separate
file access. Keep the [live query](../docs/ai-context.md) argument-free.
Trace cannot enable editor sharing or send a prompt.

## Consequences

Trace costs one local process and a fresh parse per request. There is no
index to invalidate. Large projects may need a focused package or file
list. Missing edges, conditional hooks and cross-process dispatch still
require runtime evidence. Saved line references can move while editing.
Relocate a unique matching line, refuse uncertain jumps and leave editing
buffers untouched. See the [example and limitations](../docs/code-maps.md).
