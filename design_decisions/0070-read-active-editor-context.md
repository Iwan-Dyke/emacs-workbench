# 0070. Share one live editor view per daemon

Date 2026-12-21 · Proposed

## Context

A project agent can read saved files while the developer is editing a
different revision. The two profiles have separate daemons. Each daemon
can have several client frames, and two frames may share a workspace.
Reading the current buffer during a server request can return the server
buffer or a terminal. An unrestricted evaluation tool also gives an
agent control of the editor.

## Decision

Keep the existing [project agent panes](0048-mirror-toggleterm-for-project-ai-pane.md). Enable
sharing explicitly in Emacs. Bind the grant to one live frame, workspace
object and canonical local project directory. Verify the caller's directory
and the current editor again on every request. Revoke on workspace or frame
deletion. Never persist the grant.

Keep the agent at the Git root so it can follow callers across a repository.
For a workspace opened on a subfolder, allow queries from that root and
the chosen subfolder, with eligible editor files restricted to the subfolder.
Report paths from the checkout. Keep each preview on its own client frame.

Separate selection and cached diagnostic extraction in
`tools/editor-context.el` from authorization, window choice and interactive
commands in `workflows/ai-context.el`. Both the preview and external queries
use the same snapshot. The presenter in `workflows/ai-context-preview.el`
only renders that snapshot. Bound the text, diagnostic and window lists.

Use one fixed Lisp form per profile through `emacsclient`. Encode the JSON
as Base64 for transport through the Lisp printer. Expose the same query
as `workbench context` and one optional MCP tool over stdio. Keep the MCP
SDK outside Emacs and project environments. No client chooses files, sends
Lisp or triggers an editor action through this interface.

## Consequences

The editor remains usable without the Python SDK. Both clients can see
unsaved code without writing temporary source snapshots. Sharing is
deliberate and a project change can pause a session. Local process access
to the daemon remains privileged. Code and diagnostic text require the
same care as manually supplying them to a provider.

Test both profiles and the two-client suite after changing scope or
window selection. See [setup and limits](../docs/ai-context.md) and
[tool comparison](../docs/ai-tools.md).
