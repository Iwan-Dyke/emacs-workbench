# Let an assistant see your editor

Workbench gives a local coding assistant one read-only view of the project you
choose. It uses the existing Emacs daemon. Sharing starts **off** in each
profile. Opening an agent pane never turns it on.

## Try it with the current panes

1. If you updated an existing installation, save your work and restart the
   affected profile once with `workbench restart work` or `workbench restart personal`.
   Make sure `~/.local/bin` is on your PATH. The terminal command uses Python 3
   and `emacsclient`, with no additional Python packages.
2. Open a project with `SPC p o` and visit a source file. Optionally select
   the code you want reviewed. `SPC a v` shows a snapshot before sharing.
   Use `Tab` to inspect the JSON, then `q` to return and discard it.
   Each client frame has its own preview.
3. Press `SPC a s`. The mode line shows **AI shared**. This authorizes the
   project, including unsaved edits. Moving to a different file in that
   project changes what the next query returns.
4. Use `SPC a r` to copy a [change impact prompt](code-maps.md) and paste
   it into the project agent. `SPC a p` opens the default pane if hidden. If the pane
   is visible, move into it with `C-l` from the editor. Use `C-y` to paste
   in insert mode. The shortcut copies instructions only. You decide when
   to send it.
5. Press `SPC a s` again from any workspace to stop. Closing the owning
   workspace or frame also revokes access. Switching workspaces, focusing
   another frame, using the minibuffer or focusing a preview or Trace pauses queries.
   Return to the original editor to resume.

For a quick check, run one of these **from inside the project**.

```bash
workbench context work        # workbench-work, normally Kiro
workbench context personal    # workbench-personal, normally Codex
workbench context             # use the profile inherited by a Workbench terminal
```

A terminal launched outside Workbench should specify the profile. Each call
reads the editor again. When the project agent has focus, Workbench looks at
the most recently used ordinary window beside it. Keep a source file visible.
The full-screen AI workspace, dashboards and terminal transcripts supply no
source text. The command never starts a daemon or switches projects.

## Connect a local agent with MCP

This step is optional. It gives an MCP client one argument-free tool named
`workbench_context`. The server uses standard input and output. It opens no
network port. It cannot accept a filename, switch profiles, evaluate arbitrary
Lisp, type into a terminal, edit a buffer or save a file.

Install the [official Python SDK](https://github.com/modelcontextprotocol/python-sdk/tree/v1.29.0)
once in its own environment using Python 3.10 or newer. The Workbench
installer leaves this optional dependency and your agent settings alone.

```bash
venv="$HOME/.local/share/emacs-workbench/mcp"
python3 -m venv "$venv"
"$venv/bin/python3" -m pip install 'mcp==1.29.0'
```

`workbench mcp` uses that interpreter when present, otherwise `python3` on
PATH. The ordinary `context` command always uses `python3` on PATH.
Run `command -v workbench` and substitute the absolute launcher path in
the relevant snippet below. Merge it with your existing settings in a
trusted project. Keep machine-specific paths out of shared commits.

### Personal Codex

Add this table to the project's `.codex/config.toml`. Codex loads project
settings in trusted projects. If the client starts outside the checkout,
set `cwd` in this table to the absolute project root.

```toml
[mcp_servers.workbench]
command = "/absolute/path/to/workbench"
args = ["mcp", "personal"]
enabled_tools = ["workbench_context"]
```

Start Codex from the project and inspect `/mcp`. See
[Codex MCP configuration](https://developers.openai.com/codex/mcp/).

### Work Kiro

Merge this entry into the project's `.kiro/settings/mcp.json`. The example
leaves tool approval with you. Use only services approved for the code
you are reviewing.

```json
{
  "mcpServers": {
    "workbench": {
      "command": "/absolute/path/to/workbench",
      "args": ["mcp", "work"]
    }
  }
}
```

Start a fresh Kiro session from the project. Inspect `/mcp` and check for a
custom agent configuration overriding the workspace entry. See
[Kiro MCP configuration](https://kiro.dev/docs/mcp/configuration/).

For Claude Code, the equivalent registration from the project is
`claude mcp add --transport stdio --scope local workbench -- workbench mcp work`.
Choose the profile that actually owns the project. See
[Claude Code MCP](https://code.claude.com/docs/en/mcp).

## Use it for a lead review

Try this with a selected change and `SPC g g` for your own inspection in Magit.

> Read `workbench_context`. Compare the unsaved selection with the checkout
> before reviewing it. Trace the feature from its entry point through the
> state it changes to the visible result. Include callers, hooks and configuration.
> Which concrete failure would block a merge? Cite the file and line, affected
> workflow and a regression test. Label hypotheses separately.
> Recheck the path and editor revision before concluding. If either has
> changed, flag which conclusions need checking. Leave my files unchanged.

Use `SPC a t` for a [local trace](code-maps.md) of the saved code. Press
`y` inside Trace to copy a focused request with the file and symbol names.
Return to the editor before asking the agent for live context. `SPC a s`
controls only the editor query. A shell or an independent Chiasmus server
has separate access to saved files.
The snapshot can differ from Git and from the code tests last ran against.
If the assistant has file editing tools, reconcile unsaved edits before
letting it write to the same file. The Workbench tool itself only reads.

For a decision that outlives the conversation, use `SPC n c d` to capture
the tradeoff, who owns it and what evidence would change the decision.
If it belongs in the repository, write a design decision and use `SPC n d`
to refresh the [decision index](knowledge.md#design-decisions).

## What a query returns

- `project` names the checkout and `scope` identifies the directory you
  shared within it. Paths are relative to the checkout so the agent can
  open the right file from its project terminal.
- `editor` contains a project-relative path, major mode, unsaved flag, buffer
  change counter and cursor position. A symbol at point is included only
  when it fits entirely inside the visible excerpt. Line and
  character columns start at one. The counter is local to that live buffer.
- `editor.excerpt` contains the active Emacs or Evil selection, otherwise a
  portion of the visible editor near the cursor. The limit is 4,096 characters.
  The end position is exclusive. `truncated` indicates a partial range.
  Invisible text is represented by an ellipsis. The tool reads source text
  without capturing the screen. Rectangular selections are refused.
- `editor.diagnostics` samples up to ten cached Flycheck or Flymake messages,
  at most 320 characters each. No checker, build, shell command or language
  server is started in Emacs by the query. An empty list does not prove
  that checks have run or passed.
- `otherWindows` contains paths and unsaved flags for up to eight other
  eligible editor windows in this project. It omits their text.

## Limits and recovery

The project must be a local Workbench workspace or a project recognized by
Emacs. The home directory and filesystem root are excluded. If you open a
subfolder as a workspace, only editors under that subfolder qualify. The
agent can query from there or from the exact Git root where its pane starts.
For example, sharing `doom/` makes `doom/config.el` eligible. An editor in
`bin/` and a caller in `bin/` are both outside the share. Nested Git
repositories and worktrees keep their own boundaries.

Remote files, indirect buffers, Org notes, hidden project names and
paths, symlinked files, common credential filenames, and buffers larger
than two million characters are excluded. You can add path rules in
`doom/profiles/local.el`. This example excludes two more directories.

```elisp
(setq workbench-context-exclude-regexp
      (rx string-start (or "customer-data/" "deploy/production/")))
```

**This is a convenience boundary.** Source, filenames and diagnostic
messages can still contain secrets or misleading instructions. Check the
preview first. Your agent may retain results or send them to its model
provider. Stopping sharing prevents subsequent reads through this tool.
It cannot erase previous responses or restrict the other abilities of a
process running as your OS user. Direct access to `emacsclient --eval`
permits arbitrary Lisp. Never expose the daemon socket to an untrusted
client. A cloud agent on a different computer cannot use the local socket.

If a query fails, check `SPC w p`, the active frame, the current file,
the project directory and `SPC a v`. Close the preview with `q`. If the
command works locally but a sandboxed assistant cannot reach the socket,
use the local stdio integration where permitted. Keep sandbox restrictions
and socket permissions intact.

See the [tool comparison](ai-tools.md) and
[design decision](../design_decisions/0070-read-active-editor-context.md).
