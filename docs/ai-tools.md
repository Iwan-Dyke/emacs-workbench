# Choosing AI tools for Workbench

Reviewed 21 December 2026.

## Start with what the editor knows

Kiro runs in the work profile and Codex in the personal profile. Both already
have a project terminal. A shell can read a checkout, but it misses the
selection, unsaved changes and editor diagnostics. The [live editor
query](ai-context.md) supplies those on demand through one interface. Keep
editing, project search, Git and test execution with the tools you already
use. For a lead review, start with the [end-to-end example](code-maps.md).
It shows where a call graph helps and which links need a running editor.

GNU documents [server connections](https://www.gnu.org/software/emacs/manual/html_node/emacs/Emacs-Server.html)
and [named sockets, timeout and evaluation](https://www.gnu.org/software/emacs/manual/html_node/emacs/emacsclient-Options.html).
[The Emacs server implementation](https://github.com/emacs-mirror/emacs/blob/emacs-31.1/lisp/server.el#L1456-L1466)
explains two important details. Evaluation happens in a server buffer and
normally inherits the client's working directory. Workbench checks that
directory against the shared checkout, then reads the selected frame and
its editor window. A process with unrestricted socket access can run Lisp.
The connector only sends a fixed query.

For a practical demonstration, [Mohsen Banan's EmacsConf 2026
talk](https://emacsconf.org/2026/talks/team/) compares integrations at
06:28, explains using `emacsclient` directly at 11:08 and shows a
Claude-to-Magit handoff starting at 28:44. The useful idea for Workbench
is to keep the human review step in Magit.

## Which tool solves which problem?

| Need | Candidate | Fit for this setup |
| --- | --- | --- |
| Trace a feature from its entry point and estimate change impact | [Chiasmus](https://github.com/yogthos/chiasmus) | Use `chiasmus_map` to identify the relevant files and `chiasmus_graph` for paths and callers. Python works directly. Emacs Lisp needs an adapter. See the [Workbench comparison](code-maps.md#what-the-graph-tools-found). |
| Hand off a particular change | [AI Code Interface](https://github.com/tninja/ai-code-interface.el) | Prepares editable prompts from a region, function, Dired selection or Magit hunk. Supports Kiro CLI and Codex. Worth trying first if manual handoffs are frequent. Its terminal management overlaps Workbench's project panes. |
| Review a branch before merge | [Hutch](https://github.com/adjaecent/magit-hutch) and [the EmacsConf demo](https://emacsconf.org/2026/talks/hutch/) | Starts from changed files in Magit. Fetches individual diffs, surrounding definitions, searches and history. Uses a separately configured gptel model. Confirm which backend may receive work code before trying it. |
| Trace the impact of a change across a large codebase | [Serena](https://github.com/oraios/serena) | Adds language-server symbol and reference tools for agents. Try it if text search misses callers. It has editing capabilities and its own language-server state. Reconcile unsaved text with the live view. |
| Keep conversations and approvals inside Emacs | [agent-shell](https://github.com/xenodium/agent-shell) | Uses the Agent Client Protocol. [Kiro provides ACP](https://kiro.dev/docs/cli/acp/) and Codex uses [an adapter](https://github.com/agentclientprotocol/codex-acp). Pilot in one project before changing terminal keybindings and session ownership. |
| Build custom agent-driven Emacs commands | [Emacs Harness](https://github.com/bes-dev/emacs-harness.el) | Provides keyboard actions, previews and ACP session management. Its `:mcp` example includes Chiasmus. This would introduce another owner for agent sessions. |
| Compose notes, questions or rewrites in a buffer | [gptel](https://github.com/karthink/gptel) | Can add chosen context and rewrite regions. Doom provides a module. Introduces another model configuration if current agents handle all requests. |
| Use Claude-specific editor integration | [Monet](https://github.com/stevemolitor/monet) or [Claude Code IDE](https://github.com/manzaltu/claude-code-ide.el) | Monet connects to Claude Code over a WebSocket, sharing selections and diagnostics and supporting diffs. Both depend on Claude's IDE integration. |
| Keep review decisions across sessions | [dev-agent-backlog](https://github.com/farra/dev-agent-backlog) | Uses Org files to link tasks and design notes. The packaged commands target Claude Code. Try the existing Workbench [decision capture and index](knowledge.md) before adding a second task list alongside Jira. |

### Why a small query?

[EMCP](https://codeberg.org/martenlienen/emcp) has profiles for a broad set
of operations, including screenshots and evaluation, with HTTP transport.
[Emacs MCP Server](https://github.com/rhblind/emacs-mcp-server) exposes
more editor operations including writes and evaluation.
[mcp-server-lib.el](https://github.com/laurynas-biveinis/mcp-server-lib.el)
is a building block for custom Emacs MCP tools. All three are worth revisiting
if Workbench gains a larger editor API. A single read-only view works without
adding a package to Doom. The optional stdio server delegates protocol
negotiation and validation to the [official SDK](https://github.com/modelcontextprotocol/python-sdk/tree/v1.29.0).

## A lead review workspace to discuss

A useful next experiment is a **Trace** command on the current project,
opened on demand. Start at the selected symbol and show the path from
entry point to result, affected callers and tests. Each step should jump
to source. Label callbacks separately and mark any unsaved differences.
Keep the existing agent on the right. Use Magit for the diff. On narrow
frames, toggle between the trace and source. Closing Trace should restore
the prior layout and keep the same agent process.

Start with one real change. Ask the agent to identify a broken contract,
the affected callers and the test that proves it. Check whether switching
between Magit and the source loses your place. If it does, a dedicated
layout may earn its keep. If selecting a hunk is the main friction, try
AI Code Interface first. If you want a second reviewer with its own model,
consider Hutch. No additional workspace, model backend or editor package
is enabled by this change.

## A review exercise

[Matt Harrison's PyCon US 2026 tutorial](https://us.pycon.org/2026/schedule/presentation/160/)
and [slides](https://github.com/mattharrison/pycon-2026-propy/blob/main/slides.pdf)
cover guiding a coding agent through a change, checking the result and
improving the process. Try the same sequence on a small bug in Workbench.
Before applying a proposed fix, check that the proposed test fails on the
old code. After the fix, inspect the diff in Magit and run the full suite.
Keep the test and put any lasting design tradeoff in a decision record.
