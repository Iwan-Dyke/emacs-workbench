# Keybindings

## Find a command

**Press `SPC ?` and describe what you want to do.** Try `open ai`,
`resize pane`, `change theme`, `ticket comments` on PACE, or even a key
you half remember, like `spc tx`. While typing use **`Ctrl-x ?`**.
Choose with ↑ or ↓, then press Enter. `Ctrl-g` cancels. A blank Enter
does nothing. The finder checks the keys in the current pane and shows
the shortcut beside each result.

![Searching for open ai in Work shows the default Kiro pane and the separate AI workspace](images/find-action.png)

**To browse, press Space and pause.** Pick the group that describes what
you want to change. Pause again for its actions. `SPC +` switches between
short and full menus for this session. Both use the same bindings. For
full menus at every launch set `(setq workbench-short-key-menus nil)` in
`doom/profiles/local.el`.

`SPC` means Space. `P` means Shift-p. Press the keys in order.
`C-x` means hold Ctrl and tap x, then release both. `M-` means Meta,
usually Alt. `RET` means Enter. In Insert mode use **`Alt-Space`**
in place of the first Space. Finish or cancel an active prompt first.

| Start with | What it controls | Try this |
| --- | --- | --- |
| `SPC w` | Workspaces | `r` Repos · `d` Agenda · `h` Home · `/` choose by name |
| `SPC p` | Panes in this window | `r` resize · `3` split right · `0` close pane |
| `SPC P` | Projects | `o` coding layout · `h` dashboard · `f` file |
| `SPC e` | Emacs | `t` theme · `f` full screen · `w` wrap lines |
| `SPC a` | AI assistants | `p` default pane · `v` preview context |
| `SPC t` | Terminals | `p` popup · `t` new terminal · `x` Codex · `k` Kiro |
| `SPC f` | Files | `f` open a file · `s` save · `t` toggle the file tree |
| `SPC b` | Buffers | `b` switch buffer · `k` close this buffer |
| `SPC s` | Search | `s` search here |
| `SPC c` | Code | `g` code graph · `T` trace a symbol |
| `SPC g` | Git | `g` status |
| `SPC n` | Notes | `c` capture · `f` find a note |
| `SPC TAB` | Open tabs | `.` switch tab · `r` rename |
| `SPC q` | Session | `f` close frame · `q` quit |
| `SPC h` | Help | `k` explain a key · `b m` show keys in this mode |

## Workspaces, projects and tools

**Use the [Home](home.md) letter everywhere.** On Home press `r` for Repos.
From code use `SPC w r`. While typing use `Alt-Space w r`. Returning to an
open workspace resumes the same session. **`SPC w /`** (just `/` on Home) lists available
workspaces and open project or terminal tabs. Type a name and press Enter.

![Workspace picker in Doom showing Home letters and what each workspace does](images/workspace-picker.png)

| Keys | Destination | Keys | Destination |
| --- | --- | --- | --- |
| `SPC w h` | Home · also `C-x H` | `SPC w /` | Workspace picker |
| `SPC w p` | [PACE](delivery.md) · work | `SPC w u` | [Resume](project-links.md#personal-home) · personal |
| `SPC w r` | Repos | `SPC w f` | Files |
| `SPC w a` | AI | `SPC w n` | [KNOT](knot.md) |
| `SPC w d` | [Agenda](agenda.md) | `SPC w t` | Weeknote |
| `SPC w s` | [Slides](slides.md) | `SPC w w` | [Web](project-links.md#web-search) |

- **Open a new tab** with `SPC w +` for a blank one, `SPC w T` for a
  terminal or `SPC w o` for a coding project. `SPC w O` opens the lighter layout.
- **Change tabs** with `SPC TAB .` by name, `SPC TAB [` and `SPC TAB ]`
  for previous and next, `SPC TAB TAB` to show them and `SPC TAB r` to rename.
- **Close** with `SPC w x` or `SPC TAB d`. On Home this targets the
  selected tile. Registered workspaces ask before stopping their services.
  To leave one running, go Home with `SPC w h`. On Home, `q` goes back.
- **Return to a specific view** with `SPC w b` for Web’s start page or
  `SPC w l` for the Slides library. `SPC w w` and `SPC w s` resume your page
  or deck. In a saved Org or Slidev file use `SPC f v` to present it.

## Panes and Emacs

| Action | Space menu | Other keys |
| --- | --- | --- |
| Focus left, down, up or right | `SPC p` then `h j k l` | `C-h C-j C-k C-l` in normal mode or vterm |
| Resize repeatedly | `SPC p r` | Arrows or `h j k l`, `=` balance, `RET` or `Esc` finish |
| Split below or right | `SPC p 2` or `SPC p 3` | `C-x 2` or `C-x 3` |
| Balance panes | `SPC p =` | `C-x +` |
| Keep this pane only | `SPC p 1` | `C-x 1` |
| Close this pane, protecting the last one | `SPC p 0` | `C-x 0` |
| Choose [theme](profiles.md#themes) or toggle full screen | `SPC e t` or `SPC e f` | `F11` for full screen |
| Increase, decrease or reset text size | `SPC e +`, `SPC e -`, `SPC e 0` | `C-x C-=`, `C-x C--`, `C-x C-0` |
| Line numbers or word wrap | `SPC e l` or `SPC e w` | |
| Check profile or default assistant | `SPC e p` or `SPC e a` | |
| Retry configured startup tabs or change menu detail | `SPC e s` or `SPC e m` | `SPC +` for menus |

`C-x o` cycles panes. In Evil’s Emacs state `C-h` stays available for help.
On dashboards with local zoom use `+`, `-` or `0`. `C-c v` switches
between Canvas and text where the view supports both.

## Edit and navigate

In a file, press `i` to start typing and `Esc` to return to normal mode.
Press `v` to select characters, `V` for lines or `C-v` for a block. Extend
the selection with a movement, then press `y` to copy. `y y` copies the
whole line. Doom’s `Y` copies from the cursor to the end of the line.

| I want to… | Normal mode | Emacs or insert mode |
| --- | --- | --- |
| Start typing after the cursor or at line end | `a` or `A` | |
| Start a line below or above | `o` or `O` | |
| Go to first or last line | `g g` or `G` | `Alt-<` or `Alt->` |
| Go to a line number | Enter the number, then `G` | `Alt-g g` |
| Find text and repeat | `/` then `n` or `N` | `C-s` to search forward |
| Select everything or copy selection | `C-x h` or `y` with a selection | `C-x h` or `Alt-w` |
| Paste after or before | `p` or `P` | `Alt-y` for clipboard history |
| Undo or redo | `u` or `C-r` | `C-x u` to undo |
| Open or save | `SPC f f` or `SPC f s` | `C-x C-f` or `C-x C-s` |
| Save as or open read-only | `SPC f S` to save as | `C-x C-w` or `C-x C-r` |
| Choose a directory or insert a file | | `C-x d` or `C-x i` |
| Switch buffer or choose one to close | `SPC b b` or `SPC b k` for the current one | `C-x b` or `C-x k` |
| Previous or next buffer | `SPC b p` or `SPC b n` | `C-x ←` or `C-x →` |

Pause after `Ctrl-x` for the common keys. In Insert mode, `C-x F` completes
a file path, `C-x S` a snippet and `C-x T` indents a line or demotes a
heading in Org or Markdown. In Org normal mode `] h` and `[ h` visit
sibling headings. In Org Agenda `g j` and `g k` move between items.

## Work on code

| Start with | Then press |
| --- | --- |
| `SPC P` Projects | `p` switch, `o` coding layout, `O` lightweight, `h` dashboard, `m` save a personal [next step](project-links.md#personal-home) |
| `SPC P` Project files | `f` find, `r` recent, `s` search, `S` save project buffers, `c` compile, `T` test |
| `SPC f` Files | `t` tree, `m` file manager here, `r` recent files, `R` rename, `y` copy path, `v` present slides |
| `SPC b` Buffers | `b` within this workspace, `B` across all, `l` last, `N` new, `x` scratch, `k` close |
| `SPC s` Search | `s` this buffer, `B` open buffers, `d` directory, `p` project, `i` symbol, `w` web |
| `SPC c` Code | `d` definition, `D` references, `t` type, `i` implementations, `k` docs, `f` format, `x` diagnostics |
| `SPC c` [Code maps](code-maps.md) | `g` toggle Chiasmus, `T` Trace from a function |
| `SPC g` Git | `g` toggle Magit, `b` branch, `L` file history, `B` blame, `S` stage file, `U` unstage, `/` more |
| `SPC h` Help | `k` describe key, `w` find a command’s keys, `m` explain mode, `e` messages, `b b` all bindings |
| `SPC q` Session | `s` save, `l` restore, `r` restart, `f` close frame, `q` quit |

Use `SPC SPC` to find project files, `SPC /` to search code, `g d` to
jump to a definition, `C-o` to jump back or `Ctrl-Shift-g` for Chiasmus.
Code navigation and refactoring depend on the tools available in that
buffer. `SPC :` or `Alt-x` runs any command by name.

## Assistants and terminals

- **`Ctrl-t`** shows or hides the popup shell. `SPC t t` creates a terminal tab.
- **`SPC a p`** toggles the project’s default assistant. Use `SPC t x`
  for Codex, `SPC t k` for Kiro and `SPC t c` for Claude. The same final
  letters work under `SPC a`.
- **`SPC w a`** resumes the AI workspace and its layout. `SPC a a`
  focuses the default assistant full screen.
- **`SPC a v`** previews [local context](ai-context.md). `SPC a s`
  starts or stops sharing, including unsaved edits. `SPC a r` copies
  review instructions. Searching for a command never enables sharing.
- In the [agent terminal](workflows.md#terminals-and-ai), `Esc` switches
  to normal mode. `C-u` scrolls back and `i` resumes input. `Alt-Esc`
  or `C-c Esc` sends Escape to the agent. `C-y` pastes. `C-c t` opens
  the Codex transcript while typing.

## If you remember the previous keys

| Previous shortcut | Use now | What the previous keys do now |
| --- | --- | --- |
| `SPC w t` theme | `SPC e t` | Weeknote |
| `SPC w r` resize | `SPC p r` | Repos |
| `SPC w d` project dashboard | `SPC P h` | Agenda |
| `SPC w n` weekly note | `SPC w t` | KNOT |
| `SPC w s` startup list | `SPC e s` | Slides |
| `SPC w p` profile | `SPC e p` | PACE on work |
| `SPC w a` default agent name | `SPC e a` | AI workspace |
| `SPC e` file tree | `SPC f t` | Emacs menu |
| `SPC p r` recent project files | `SPC P r` | Resize panes |
| `SPC p k` close project buffers | `SPC P k` | Focus pane above |

Common existing shortcuts such as `SPC p o`, `SPC p f`, `SPC w 2`,
`SPC w 3`, `SPC a g` and `SPC a t` still work. The short menus show
the preferred paths. Local workspace letters take priority over aliases.

If you bound older commands in your local configuration, these routes
now handle both the graphical and text views.

| Retired command | Current command | Shortcut |
| --- | --- | --- |
| `workbench/open-selected-path-as-project-workspace` | `workbench/open-project-workspace-dwim` | `SPC P O` in Files or Repos |
| `workbench-cc-canvas-next` | `workbench-cc-next-ticket` | `TAB` on the Jira board |
| `workbench-cc-canvas-prev` | `workbench-cc-previous-ticket` | `Shift-TAB` on the Jira board |

## Dashboard controls

Try `j` and `k` to move, `RET` to open, `i` to inspect and `q` to go
back. `?` opens local help or action search in Workbench views.
`SPC ?` searches from any normal-mode pane.

| View | Keys | Action |
| --- | --- | --- |
| [Trace](code-maps.md) | `j k`, `TAB`, `i`, `RET`, `r`, `q` | Move, change section, preview, visit, refresh, close |
| [Personal Resume](project-links.md#personal-home) | `RET`, `D`, `r`, `q` | Resume a file, remove saved step, reread, return |
| [Feature links](project-links.md#work-feature-links) | `C-c e` on PACE, `RET`, `t`, `q` | Inspect code, decisions and tests, follow the selection, trace a symbol, return |
| [Web](project-links.md#web-search) | `/`, `o`, `b`, `q` | Search, enter address, choose page, go back |
| [Slides library](slides.md#slide-library) | `a`, `h l`, `TAB`, `/`, `u`, `RET`, `g`, `T`, `r` | Add folder, navigate, fold, search, include unmarked files, open with a matching export if available, request a trusted Slidev or PowerPoint render, toggle thumbnails, rescan |
| [Presenter](slides.md#viewing-options) | `j k`, `/`, `f`, `v`, `g`, `?`, `q` | Move, jump, present, switch text view, request a trusted Slidev or PowerPoint render, inspect layout and preview limits, return |
| [Chiasmus](code-maps.md#keyboard-reference) | `SPC c g`, `h j k l` or arrows, `RET`, `Backspace` | Toggle map, move left/down/up/right, enter a level, go back |
| [Chiasmus file flow](code-maps.md#follow-a-file-from-left-to-right) | `d`, `^` or Home, `$` or End, `a`, `f` | Open flow or list, jump to a start or end, focus on connected paths, find within the file |
| [Chiasmus across files](code-maps.md#follow-a-call-across-files) | `x`, `RET`, `f`, `a`, `^` or Home | Open or close a flow, expand or fold, find an endpoint, isolate the path, return to the start |
| [Chiasmus UI size](code-maps.md#resize-the-interface-or-the-diagram) | `z -`, `z +`, `z 0` | Shrink the Canvas interface, enlarge it, restore automatic sizing |
| Chiasmus code | `p`, `j k`, `h l`, `PgUp PgDn`, `s` | Expand or collapse saved code, scroll lines, pan, turn pages, open source |
| Chiasmus map | `H J K L`, `+ -`, `0`, `c` | Pan, zoom, fit the map, centre selection |
| Chiasmus map | `f`, `/`, `m`, `.`, `M` | Pick a visible node, find anywhere, folder map, original location, switch language scope |
| Chiasmus links | `a`, `Tab`, `j k`, `[ ]`, `p`, `RET` | Toggle all links, inspect, select link, step through examples, see code, follow |
| Chiasmus evidence | `e` | Cycle All → Possible → Observed → Static → All |
| Chiasmus observations | `o r`, `o c`, `o f`, `o x` | Observe a Workbench redraw, run a confirmed Emacs command, import a trusted run, clear observations |
| Chiasmus | `i`, `Tab`, `r`, `v`, `q` | Toggle impact, cycle sections, refresh, switch view, hide |
| [Team delivery](delivery.md#keyboard-reference) | `j k`, `RET` or `l`, `h` or `q` | Follow visible rows, enter the inline ticket list, go up |
| Delivery report | `Tab`, `Shift-Tab`, `Page Up` and `Page Down` | Toggle one workflow, toggle all, scroll the report |
| Delivery report | `H` | Show or fold earlier completions in this workflow’s last seven days |
| Team delivery | `T`, `P` | Inspect open Tasks or show workflow assignments |
| Team delivery | `f`, `y`, `t`, `v`, `c`, `d` | Stories, yesterday, team signals and type violations, value, comments, source |
| Team delivery | `i` or `I` | Read the heading’s Feature or the selected ticket and comments in Emacs |
| Ticket reader | `d`, `c`, `M`, `Tab`, `RET`, `q` | Description, comments, load older, select related key, follow, back |
| Team delivery | `e` | Cycle rows, cards and tree |
| Team delivery | `O` | Expand the workflow inline, including when there are no Stories |
| Team delivery | `p`, `m`, `s`, `L` | People, move home, temporary support, choose lead |
| People | `a`, `A`, `m`, `D`, `j` `k`, `RET`, `q` | Add a name, browse Jira, move, forget, choose workflow, confirm, cancel |
| Jira people | `/`, `[` `]`, `C`, `R` | Search names, change range, link a local name, retry |
| Team delivery | `W`, `w`, `F`, `a` | Create, manage, link Feature, add current work or a person |
| Team delivery | `n`, `n` again, `S` | View ranked options, nominate one, confirm a local start |
| Team delivery | `N`, `u`, `b`, `q`, `o` | Team Next, Backlog, reference board, back, overview |
| Individual and Team Lead | `Tab`, `Shift-Tab`, `RET` | Move between text tickets, open one or choose a ticket |
| Work text fallback | `i` or `I` | Read the ticket under point or choose one to read in Emacs |
| [Jira board](workflows.md#review-the-jira-board) | `Tab`, `Shift-Tab`, arrows, `h` `j` `k` `l` | Move between tickets and queues |
| Jira board | `-`, `+` or `=`, trackpad pinch | Shrink or enlarge the cards and their text |
| Jira board | `0` or click the zoom percentage | Fit the board to the window |
| Jira board | `/` or `C-s`, `s` | Find a ticket or cycle through stale work |
| Jira board | `Page Up`, `Page Down`, range arrows, mouse wheel | Browse a long queue |
| Jira board | `i` or `I`, `?` | Read in Emacs, show help and copy key |
| Delivery board | `RET` or click, `J` | Read the card in Emacs, explicitly open Jira |
| Standalone `jira-canvas` | `RET` or click | Open the issue in Jira |
| Command Centre | `r`, `R`, `q` | Redraw cached data, refresh sources, go back or quit the top-level view |
| Project | `Tab`, `Shift-Tab`, `RET` | Move between buttons and activate |
| Project | `f`, `s`, `g`, `t` | Find a file, search, open Magit or toggle the terminal |
| Project | `a`, `e`, `r`, `R` | Toggle agent or explorer, open README or refresh data |
| Project and Repos | `+`, `-`, `0`, `C-c v` | Enlarge, shrink, reset size or toggle Canvas and text locally |
| Repos | `j`, `k`, `RET`, `o` | Move down, move up, open a lightweight project or open its full layout |
| Repos | `i`, `g` | Inspect row details or toggle Magit |
| Repos | `f`, `s`, `/`, `c` | Cycle filter, cycle sort, search by name or clear search and filter |
| Repos | `1` through `6` | All, dirty, clean, behind, ahead, unknown |
| Repos | `r`, `U`, `F`, `u` | Rescan locally, fetch selected, fetch all matches or fetch every checkout |
| Repos | `p`, `P` | Fast-forward the selected checkout or review and confirm all eligible checkouts, including hidden rows |
| Repos | `x`, `!`, `?`, `q` | Stop pending operations, visit the next failure in this view, show help or quit |

## Notes

| Keys | Action |
| --- | --- |
| `SPC n k` | Focus [KNOT](knot.md#keyboard-reference) for a configured profile |
| `C-c C-p` or `SPC f v` in a KNOT reader | [Preview a saved note](slides.md#saved-knot-notes), `q` to return |
| KNOT only · `C-c 1 / 2 / 3` | Library, Graph or Questions. The tab names are clickable |
| `SPC n a`, `SPC n w` | Open Agenda or the current ISO weeknote |
| `SPC n f`, `SPC n i`, `SPC n b` | Find a node, insert a link or toggle backlinks |
| `SPC n c` | Capture a note, decision or meeting |
| `SPC n d`, `SPC n j` | Discover design decisions or open `jira.org` on work |

In [Work Agenda](agenda.md), `j` and `k` move, `h` and `l` change lists and
`i` opens evidence. `/` finds an action across all lists. `1`, `2` and `3`
set Focus, Next and Later. Use `a` to accept, `d` to dismiss, `x` to
complete, `u` to reopen and `o` for Org Today.

In Org Agenda, `j` and `k` move, `RET` visits the item, `o` opens a link, `r`
redraws and `q` quits. Save personal changes in authored notes. See
[generated files and recovery](knowledge.md#generated-files-and-recovery)
before editing an exported heading.
