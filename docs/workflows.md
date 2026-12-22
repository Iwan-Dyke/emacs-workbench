# Workflows

Each profile has a separate daemon. Run `startup` for personal or
`startup-work` for work. The first graphical frame prepares Agenda, the
profile’s AI workspace, Files and Repos, then returns to the starting
workspace. Work opens Command Centre there. Personal keeps the Doom dashboard.
Use `SPC TAB TAB` to switch workspaces and `SPC w s` to retry startup.

## A project from Files

1. Switch to `files` or use `SPC f m` for a Dired window in your current layout.
   The Files workspace has a listing and preview. In Dired, `F` toggles the
   full-frame preview when Dirvish is active.
2. Select a directory, or a file inside it, and press `SPC p o`. Workbench
   uses that directory as the workspace root, including folders inside a
   repository. The agent starts at the detected project root. Elsewhere
   the same command prompts for a directory.
3. Use `SPC p O` for a lightweight project workspace. A new one starts on
   the project dashboard. Press `Tab` to step through actions, `RET` to use
   one, `r` for the README and `R` to recollect project data.
4. The full layout places Treemacs on the left and the profile’s agent on
   the right. Reopening it keeps your project files and editor splits. The
   agent respects the width of the file tree. If the right pane cannot fit,
   widen the frame or close a split and try again. Use `SPC w r` to adjust
   pane sizes or `=` within resize mode to balance them.

Files remembers each frame’s directory and selected file. After the last
graphical frame closes, the next one inherits its Files position. When a
remembered local directory disappears, Files opens the closest available parent.

A project dashboard reads literal Make targets without running Make. Included,
generated and computed rules may be absent. A Justfile uses `just --summary`.
Statistics reflect tracked files, with binary files excluded from line counts.

## Check multiple repositories

Open `SPC w g`. The scanner follows configured roots, recognises Git worktrees
and stops at the first checkout on each path. Hidden directories, child
symlinks and ignored directories are skipped. See [profiles](profiles.md) to
change roots, timeouts or concurrency.

- Press `/` to narrow names, `f` to cycle filters, `s` to sort, and `c` to
  clear the search and filter while keeping your sort.
- Use `j` and `k` to move. `i` shows details even in a narrow window. `g`
  opens Magit for that checkout. `RET` opens its project workspace.
  The active row stays highlighted after a background refresh. If you
  have two windows on Repos, each can follow a different checkout.
- `r` rescans local checkouts. `u` fetches in the background and updates
  existing rows. A failed scan keeps the last rows with a warning. Press `r`
  to retry. A question mark means Git could not establish the working state.
- `p` pulls the selected branch. `P` considers **every cached checkout**,
  including those hidden by the current filter. Both use fast-forward only.
  Workbench checks the live branch, commit, upstream and working tree first.
  Fetch before pulling to update incoming counts. Inspect diverged branches
  in Magit. Pulling runs synchronously and may take time on slow remotes.
- After a successful pull, project dashboards inside that checkout display
  a warning until you press `R`. This also refreshes the cached project data.
  Changes made outside Repos still need a manual refresh.

## Read and refresh Command Centre

Use `M-x workbench-cc-open` in either profile. The team view keeps the
ticket, age and owner together and stacks fields in narrow windows. The
individual view uses a scrollable SVG on a wide graphical display and a
text view on small displays or when SVG is unavailable. Shared views fit
the narrowest visible window. Each text view remembers the selected
ticket in each window. Closing a narrow copy lets the others expand.

The individual board dates the latest comment in local calendar days.
It highlights comments at least two days old. “No comment” means the
issue view had no comment. “Comment unknown” means the lookup failed
or the date could not be read. Team and agenda rules use the ticket’s
update time and the thresholds in your profile.

The work profile opens the Jira board. On a graphical Emacs 32 the board
is one canvas image that fills the window: Backlog, Next, In Progress,
Review and Done side by side, each with its name, ticket count and a card
per ticket (key, summary over two lines, assignee and age). Cards are tinted
by age. A ticket idle longer than the stale threshold gets a red accent and
a "2w" badge. Backlog and Done show five cards and a "+N more" footer; other
columns scroll to keep the selected card in view. The top bar shows two WIP
gauges: the team's In Progress tickets against
`workbench-jira-team-wip-limit`, and every In Progress ticket on the board
against `workbench-jira-wip-limit`. Each is green below its limit, amber at
it and red above it. Without `workbench-jira-team-id` only the board gauge
appears. The infrastructure line and key hints stay as text below the image.
Move with `Tab`, `Shift-Tab`, the arrow keys or `h`/`j`/`k`/`l`, open the
highlighted ticket with `RET` or a mouse click, and resize the window to
redraw at the new size. On a Retina display the board is drawn at twice the
logical size; set `workbench-cc-canvas-pixel-scale` to 1 if repainting
feels slow. Other displays show the team view. Change a ticket's state with
`j` in a terminal.

Service labels show `up`, `down` or `n/a`. An idle Docker daemon counts
as up. A missing tool or an unconfigured Spark URL shows `n/a`.

Press `Tab` or `Shift-Tab` to move between text ticket rows. Press `RET`
on a row to open it with Jira CLI. Away from a ticket, including in an SVG,
`RET` offers a ticket chooser. `r` redraws cached data and `R` requests a
new collection. Check [Knowledge](knowledge.md) for agenda and export behaviour.

## Diagrams and Markdown

Doom can render Markdown with Pandoc and a stylesheet derived from the
active theme. The Mermaid Lua filter is optional. In Org, a named Mermaid
block such as `#+name: checkout` defaults to `checkout.png`. Supply
`:file checkout.svg` to choose a different destination. Unnamed blocks
need an explicit `:file`. Rendering a diagram requires `mmdc`.

## Terminals and AI

Use `SPC t t` for a terminal workspace. `C-t` and `SPC g g` toggle a
full-frame terminal and Magit respectively. Each frame remembers its own
previous layout, even when two clients share a workspace. Hiding a terminal
leaves its process running. A terminated session can remain available as a
transcript while a new session starts.

Use `SPC a a` for the full-window agent and `SPC a p` for a project pane.
Choose a specific agent with `SPC t c`, `SPC t k` or `SPC t x`. Switching
agents reuses the right pane. The terminal and agent toggles leave unrelated
notes with the same buffer name alone. Rename a conflicting buffer to free the
name. Agent CLIs need separate installation and authentication.

To check what a change could break, open [Trace](code-maps.md) with
`SPC a t` on a function. Use `f` to name an entry point and `Tab` to
move from the flow to callers, triggers and tests. Press `o` to compare
several locations without leaving the list. `SPC g g` opens Magit and
the same key returns to the layout. `q` in Trace closes it.

For a code review, select the change and press `SPC a v` to see what
the agent could read. Close the preview with `q`, enable sharing with
`SPC a s` and copy review instructions with `SPC a r`. Paste into the
project pane. `SPC a s` stops sharing. See [live context](ai-context.md)
for unsaved edits, diagnostics, scope and optional MCP setup. The
[change impact example](code-maps.md) follows a feature across the agent,
Emacs and its tests.

In insert mode, `Alt+Esc` sends Escape to the agent. If the desktop intercepts
it, use `C-c Esc`. Bare `Esc` enters Evil normal mode for scrolling and
copying. Press `i` to return to input, `C-y` to paste or `C-c C-c` to interrupt.
See the [keybinding reference](keybindings.md) for navigation and notes.

To read a long response, press `Esc` then `Ctrl+U` to scroll up half a
screen. Repeat `Ctrl+U` or use `Ctrl+D` to move down. The pane holds its
position in vterm copy mode until you press `i` to resume live output.

Workbench launches Codex with `--no-alt-screen` so replies enter terminal
scrollback. For older sessions or replies beyond the scrollback limit,
stay in insert mode and press `Ctrl+C` then lowercase `t` to open the
Codex transcript. Use `Ctrl+U` and `Ctrl+D` there and `q` to close it.
Plain `Ctrl+T` still toggles the popup terminal.
