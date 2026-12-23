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

Use `M-x workbench-cc-open` in either profile. Work opens
[Team delivery](delivery.md) with a card per workflow. Read yesterday's
evidence, today's outcome and the next ranked work together. Use
`Tab` to pin or fold a workflow and `Shift-Tab` to toggle the whole report.
`l` or `RET` on a workflow always opens its tickets inline, even with no
Stories. Features stay in the heading. Other ticket types outside the
[approved list](delivery.md#how-work-joins-a-workflow) stay visible with
a warning. `j k` follow visible rows and `h` or `q` goes up. `i` reads
the Feature or selected ticket in Emacs.
`T` opens workflow Tasks and `t` opens team signals. `e` cycles layouts.
`p a` adds a name, `p A`
[browses Jira](delivery.md#add-someone-without-an-account-id). Press
`m` on a person, pick a workflow with `j` or `k` and confirm with `RET`.
`u` opens the separate
Backlog. `o` returns to the overview. Run `just demo-delivery` to try this
with a synthetic team and a disposable plan.

The optional `team-lead` view keeps the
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

### Review the Jira board

Press `b` from Team delivery for Backlog, Next for development, In Progress
and Done. On graphical Emacs 32 with Canvas the reference board starts on
In Progress when there is active work. `q` takes you back. Other builds
and terminals show the same four queues in native text. The Canvas controls
below apply to the graphical board. The standalone `jira-canvas` option
retains its original five queues and Team Lead fallback.

**Press `-` to see more tickets, `+` to enlarge the cards and `0` to fit the
window.** You can also pinch on a trackpad or click the controls below the
board. The percentage shows the current card size. Zooming keeps the
selected ticket in view and uses cached data. Other buffers keep their
usual text size.

Auto fit makes room for all columns when possible. In a narrow split
the visible columns follow your selection. The range below a long queue
tells you where you are. Every issue returned by Jira CLI is reachable,
including older Backlog and Done items.

**Team WIP** and **Board WIP** on the reference board count Jira issues
in progress, including Features. The dashboard counts a Feature and its
active Stories together as one reservation. Tasks use an independent
workflow limit of one. See the [timing and capacity rules](delivery.md#what-each-signal-measures).
On the board, green means below capacity,
amber means at capacity and red means over. Without `workbench-jira-team-id`
you see the whole project and only the board limit. An empty query counts
as zero. A failed count shows `?`. Set the limits with
`workbench-jira-team-wip-limit` and `workbench-jira-wip-limit`.

Press `s` to cycle through stale Next and In Progress tickets, oldest
first. The standalone five-column board also includes Review.
`Stale · 17d` means the last update was 17 days ago. Set the
threshold with `workbench-jira-stale-days`. A plus sign on the stale count
means an active queue is unavailable and there may be more stale work.
A `?` in the stale count means some active work could not be checked.
If the refresh process fails, the board keeps the last snapshot with a
warning. Press `R` to retry.

| To | Use |
| --- | --- |
| Zoom out, zoom in or return to auto fit | `-`, `+` or `=`, `0`. On macOS, `⌘-`, `⌘+` and `⌘0` also work |
| Find a ticket by key, summary, assignee or status | `/` or `C-s`, then select a result |
| Move within and across queues | Arrows or `h` `j` `k` `l` |
| Visit every ticket in order | `Tab` or `Shift-Tab` |
| Page through a long queue | `Page Up`, `Page Down` or the range arrows |
| Scroll the queue under the pointer | Mouse wheel |
| Read the full ticket and comments in Emacs | `i` or `I`, then `q` to return to the same card |
| Copy the key or see controls | `?` |
| Read a card on the delivery board | `RET` or click. `J` explicitly opens Jira. The standalone `jira-canvas` view retains `RET` or click for Jira. |
| Redraw from cache or fetch new data | `r` or `R` |

Moving between cards shows the selected ticket in the echo area as native
text for screen readers. These announcements stay out of `*Messages*`.
Set `workbench-cc-canvas-echo-selection` to `nil` to turn them off.

To start with smaller cards every session, set `(setq workbench-cc-canvas-zoom 85)`
in [your local profile](../doom/profiles/local.el.example). Choose `75`, `85`,
`100`, `115`, `130`, `150`, `175`, `200` or `nil` for auto fit. A small window
can temporarily limit the zoom until there is room for a full card.
The board uses bundled fonts. The detail window uses native Emacs text,
including characters the board cannot draw.

Change ticket status through `j` in a terminal.
For the code behind a refresh or a click, see the
[Jira Canvas flow map](code-maps.md#follow-a-ticket-through-jira-canvas).

### Services and text views

Service labels show `up`, `down` or `n/a`. An idle Docker daemon counts
as up. A missing tool or an unconfigured Spark URL shows `n/a`.

In the older Team Lead and individual views, press `Tab` or `Shift-Tab`
to move between text ticket rows. Press `RET`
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
