# Workflows

Run `startup` for personal or `startup-work` for work. Each has its own
daemon. A fresh session starts on **[Home](home.md)**. Pick a tile with
its letter, the arrow keys and Enter, or a click. From elsewhere use
**`SPC w` then that letter** or `SPC w /` to find a workspace by name.
`SPC w h` or `Ctrl-x` then `Shift-h` gets you back.
Open the same tile to pick up where you
left off. `SPC TAB TAB` lists open sessions and `SPC TAB .` switches by
name. `SPC e s` retries the [optional startup list](profiles.md#startup-order).

For a team check-in, press `p` on work Home to open PACE. Press `d` for
[Work Agenda](agenda.md) with a work KNOT grant or Org Today without one.
`SPC w t` opens this week’s note. To begin coding, press `r`
on Home or `SPC w r` for Repos. Pick a checkout and press `o` for the
coding layout or `RET` for just the project. From an editor `SPC P h`
brings back the project dashboard, keeping the other panes and agent.
`SPC w p` returns to the team's live PACE session.

Press `C-c e` on a workflow or a Story with a confirmed parent to inspect
[local Feature links](project-links.md#work-feature-links). On personal,
`SPC P m` records a next step in a pinned project. `SPC w u` opens Resume.

## Browse in Emacs

`SPC w w` opens the [Web workspace](project-links.md#web-search).
Press `o` to visit a full HTTPS address or `/` to search. `SPC s w` starts
a search from an editor. Work asks before opening a typed address and
requires a configured provider and confirmation for searches. Press `q`
to return to your workspace and `SPC w w` to resume the same page.
`SPC w b` takes you to Web home from a page.

## Present a deck

Use `SPC w s` to open or resume Slides. It starts in the library with no deck open.
Use `SPC w l` to focus the library. Press `a` to add an existing folder to this profile.
PowerPoint, Org and Slidev decks appear throughout its subfolders. The visible
library [picks up changes automatically](slides.md#automatic-updates).
Click a folder, a deck and then a slide thumbnail or title. The preview opens beside
the tree when space allows. `RET` uses a matching local PDF or PNG export
when available, then falls back to the source preview. Press `g` and confirm
to render a trusted Slidev project or PowerPoint. `T` toggles PDF thumbnails.
Press `u` to include ordinary Org, Markdown and PDF names in your search.
Use `j/k` to move, `h/l` to navigate the tree,
`TAB` to fold or expand and `RET` to open. Search paths with `/` or
use `t` for all files. From the viewer, `TAB` focuses the tree and `f`
presents at full width. `q` returns to the selected row and `q` again
restores your previous workspace. See [viewing options](slides.md#viewing-options)
for graphical previews and the built-in text reader.

Press `SPC f v` in a saved Org or Slidev Markdown file to preview the slide
at point. Use `d` for the illustrated demos and `o` to open a deck or folder
of exported images. Press `F11` then `f` to present, `b` to blank the slide
and `q` to return. See [Slides](slides.md) for native layouts, Slidev
compatibility and full HD or 4K export.

## A project from Files

1. Press `f` on Home or `SPC w f` for Files. Use `SPC f m` for a Dired
   window in the current layout.
   The Files workspace has a listing and preview. In Dired, `F` toggles the
   full-frame preview when Dirvish is active.
2. Select a directory, or a file inside it, and press `SPC P o`. Workbench
   uses that directory as the workspace root, including folders inside a
   repository. The agent starts at the detected project root. In Repos
   the same keys use the selected checkout. Elsewhere they ask for a directory.
3. Use `SPC P O` for a lightweight project workspace. A new one starts on
   the project dashboard. Press `Tab` to step through actions, `RET` to use
   one, `r` for the README and `R` to recollect project data.
4. The full layout places Treemacs on the left and the profile’s agent on
   the right. Reopening it keeps your project files and editor splits. The
   agent respects the width of the file tree. If the right pane cannot fit,
   widen the frame or close a split and try again. Use `SPC p r` to adjust
   pane sizes or `=` within resize mode to balance them.

Files remembers each frame’s directory and selected file. After the last
graphical frame closes, the next one inherits its Files position. When a
remembered local directory disappears, Files opens the closest available parent.

On graphical Emacs 32 with Canvas, the project summary shows the branch,
local changes, upstream comparison and a breakdown of tracked files by
extension. The action row is usable while a background worker reads the
checkout. `R` collects a fresh snapshot. A warning identifies cached
information after a failed refresh or a pull. Project and Repos keep
their actions and text table or sections in ordinary buffers. Use `+`,
`-` and `0` for size, `C-c v` to toggle the summary and text. Narrow
splits, terminals and older Emacs builds fall back to text.

A project dashboard reads literal Make targets without running Make. Included,
generated and computed rules may be absent. A Justfile uses `just --summary`.
Extension shares use only tracked files with extensions. The file total
includes extensionless files. Line counts exclude binary files.

## Check multiple repositories

Open `SPC w r`. The scanner follows configured roots, recognises Git worktrees
and stops at the first checkout on each path. Hidden directories, child
symlinks and ignored directories are skipped. See [profiles](profiles.md) to
change roots, timeouts or concurrency.

- Press `/` to narrow names, `f` to cycle filters, `s` to sort, and `c` to
  clear the search and filter while keeping your sort. `1` through `6`
  select All, Dirty, Clean, Behind, Ahead and Unknown. On Canvas, click a
  count for the same filter. A dirty branch can also be behind.
- Use `j` and `k` to move. `i` shows details even in a narrow window. `g`
  opens Magit. `RET` opens its project and `o` opens the full layout.
  The active row stays highlighted after a background refresh. If you
  have two windows on Repos, each can follow a different checkout.
- Startup and `r` read local Git state. Incoming and outgoing counts
  compare against the local tracking ref. Use `U` to fetch one checkout,
  `F` to fetch the full set matching your filter and search, or `u` to
  fetch all, including hidden rows. The numbers beside batch shortcuts
  show how many checkouts each command would consider. Changing filters
  leaves a running batch alone. A failed scan keeps the last rows with a warning.
  A question mark means Git could not establish the working state.
- `p` pulls the selected branch. `P` previews **all eligible checkouts**.
  Each entry shows its branch, incoming count and path. Rows outside the
  search or filter are marked **Hidden** and counted in the prompt.
  Scroll with `C-M-v`, type `yes` to confirm or press `C-g` to cancel.
  If the list changes during review, press `P` again for a fresh preview.
  Both commands use fast-forward only.
  Workbench checks the live branch, commit, upstream and working tree first.
  Fetch before pulling to update incoming counts. Inspect diverged branches
  in Magit. Pulls run in the background. Changed checkouts are skipped.
- `x` stops pending starts. The current Git process finishes normally.
  `!` jumps to the next failed checkout in this view. Clear filters with
  `c` if needed. `?` lists the controls.
- After a successful pull, project dashboards inside that checkout display
  a warning until you press `R`. This also refreshes the cached project data.
  Changes made outside Repos still need a manual refresh.

**For a large Bitbucket workspace**, start with `/` then `F`. Each daemon
defaults to one Git operation at a time and at least three seconds between
starts. A batch of 127 takes at least 6 minutes 18 seconds to reach the
last launch. Workbench never runs catch-up bursts after a pause. An
explicit throttle stops pending work for at least five minutes and
honours a longer numeric `Retry-After` when Git exposes it. Three
consecutive failures stop the batch for at least one minute. Restart
manually after the cooldown. Fetches time out after 60 seconds. Pulls
are allowed to finish. The limit covers Workbench Git launches in this
daemon. Other clients, other daemons and Git’s internal network requests
have separate behaviour. See [configuration](profiles.md#local-settings).

## Read and refresh Command Centre

On work use `SPC w p` for PACE. `M-x workbench-cc-open` can still display
the dashboard in the current workspace in either profile. PACE uses
[Team delivery](delivery.md) with a card per workflow. Read yesterday's
evidence, today's outcome and the next ranked work together. Use
`Tab` to pin or fold a workflow and `Shift-Tab` to toggle the whole report.
`l` or `RET` on a workflow always opens its tickets inline, even with no
Stories. Features stay in the heading. Other ticket types outside the
[approved list](delivery.md#how-work-joins-a-workflow) stay visible with
a warning. `j k` follow visible rows and `h` or `q` goes up. `i` reads
the Feature or selected ticket in Emacs.
Check flagged work first. Today’s and yesterday’s completions follow
ranked Next. `H` reveals earlier completions in the last seven days.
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
`100`, `115`, `130`, `150`, `175`, `200` or `nil` for auto fit. Auto fit follows
the [frame's text size](profiles.md#moving-between-screens) where space permits.
A small window can temporarily limit the zoom until there is room for a full card.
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

Use `SPC w T` or `SPC t t` for a terminal workspace. `C-t` and `SPC g g` toggle a
full-frame terminal and Magit respectively. Each frame remembers its own
previous layout, even when two clients share a workspace. Magit reuses
the status buffer for the selected checkout. Declining repository creation
restores the editor layout. Hiding a terminal leaves its process running.
A terminated session can remain available as a transcript while a new
session starts.

Press `SPC a` and pause to see the profile’s default agent. Use `SPC a p`
for its project pane. `SPC w a` resumes the AI workspace with its layout.
`SPC a a` focuses the default assistant full screen. In the
[action finder](keybindings.md#find-a-command), try `open ai` to start
or `hide ai` to put away a pane. Choose Claude, Kiro or Codex with
`SPC a c`, `SPC a k` or `SPC a x`. The same letters still work after `SPC t`. Switching
agents reuses the right pane. The terminal and agent toggles leave unrelated
notes with the same buffer name alone. Rename a conflicting buffer to free the
name. Agent CLIs need separate installation and authentication.

Press `SPC c g` for the [Chiasmus map](code-maps.md#explore-with-chiasmus)
in a terminal or graphical frame. `Ctrl+Shift+G` also works graphically.
Move with `h j k l` or the arrows. Press `Enter` to go deeper and
`Backspace` to return. Pan with `H J K L` and zoom the diagram with `+ -`.
Use `z -`, `z +` or `z 0` to shrink, enlarge or reset the entire Canvas interface.
Press `d` to [read one file from left to right](code-maps.md#follow-a-file-from-left-to-right).
Use `^` for starts, `$` for ends and `a` to focus on the selected function's paths.
Press `d` again for source order. Hover over
a function or select it with the keyboard to read its saved code. Use
`p` to expand the preview and `s` to open the source in your editor.
Press `x` to [follow a function across files](code-maps.md#follow-a-call-across-files).
Use Enter to expand or fold a branch, `f` to select a path, `a` to hide
side branches and `^` to return to the pinned start. Press `x` again to
return to the original cards. On the folder and file maps,
`Tab` isolates a dependency, `[` and `]` step through examples and `p`
shows the two functions behind the link.
Press `e` to filter the [evidence](code-maps.md#read-the-three-link-types)
or `o` to observe a command or import a local run. Press `i` for possible
change impact. `q` restores your editor and keeps the map ready to resume.

For a smaller panel beside your code, open [Trace](code-maps.md) with
`SPC c T` on a function. Use `f` to name an entry point and `Tab` to
move from the flow to callers, triggers and tests. Press `i` to compare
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
