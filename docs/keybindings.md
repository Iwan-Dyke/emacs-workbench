# Keybindings

Use Doom’s `SPC` leader in Evil normal mode. Capital letters matter.

## Workspaces, projects and tools

| Keys | Action |
| --- | --- |
| `SPC TAB TAB` | Show the workspace list |
| `SPC TAB .` | Switch workspace by name |
| `SPC TAB n`, `SPC TAB r`, `SPC TAB d` | Create, rename or delete a workspace |
| `SPC w h` | Return to PACE on work or the main workspace on personal |
| `SPC w m`, `SPC w u` | Save a [personal next step](project-links.md#personal-home) in a pinned project or open Resume |
| `C-c e` in the PACE overview | Follow the [selected Feature](project-links.md#work-feature-links) to local code, decisions and tests |
| `SPC w b` | Open or resume [Web](project-links.md#web-search). Press it again for the start page. `o` opens an HTTPS address, `b` selects an open page and `q` returns to the previous workspace |
| `SPC s w`, `/` on Web’s start page | Search in EWW with a blank prompt. Work requires a configured provider and confirmation |
| `SPC w d`, `SPC w n` | Reopen the project dashboard or visit this week’s note in its own workspace |
| `SPC w s`, `SPC w g` | Prepare missing startup workspaces or open Repos |
| `SPC w l` | [Browse local PowerPoints](slides.md#local-powerpoints). `a` adds a folder, `h/l` navigates the tree, `TAB` folds or expands, `T` toggles thumbnails, `/` searches and `RET` opens a deck or slide |
| `SPC w v` | [Present a PowerPoint in Dired, a saved Org or Slidev slide at point, or resume Slides](slides.md). Use `L` for the library, `d` for demos, `o` to open and `?` for help |
| `SPC w p`, `SPC w a` | Show profile or default agent |
| `SPC w t` | Switch theme |
| `SPC w r` | Resize with `h l` for width, `j k` for height, `=` to balance, `Esc` to exit |
| `SPC f m`, `SPC e` | Open Dired or toggle the project tree |
| `SPC p o`, `SPC p O` | Open the full coding layout or just the project workspace |
| `SPC p p`, `SPC p f`, `SPC p s` | Switch project, find a project file or search |
| `SPC g g` | Toggle full-frame Magit |
| `SPC t t`, `SPC t p` | Create a terminal workspace or toggle a popup terminal |
| `SPC a a`, `SPC a p` | Open the default agent workspace or toggle its project pane |
| `SPC a v` | Preview [agent context](ai-context.md). `Tab` switches to JSON and `q` returns |
| `SPC a s` | Share this project, or stop sharing from any workspace |
| `SPC a r` | Copy a [change impact prompt](code-maps.md) without sending code |
| `SPC a t` | Open [Trace](code-maps.md) on the selected symbol or the symbol at point. Sharing stays unchanged |
| `SPC t c`, `SPC t k`, `SPC t x` | Toggle Claude, Kiro or Codex in a project |
| `SPC q f`, `SPC q q` | Close the frame or quit Emacs |

Use `C-h`, `C-j`, `C-k` and `C-l` for left, down, up and right, including
inside vterm. When Evil is in Emacs state, `C-h` stays available for help.
`C-t` toggles the terminal. The [workflow guide](workflows.md) covers
terminal input and agent escape keys.

## Dashboard controls

| View | Keys | Action |
| --- | --- | --- |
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
| Repos | `p`, `P` | Fast-forward the selected checkout or all eligible checkouts including hidden rows |
| Repos | `x`, `!`, `?`, `q` | Stop pending operations, visit the next failure in this view, show help or quit |

## Notes

| Keys | Action |
| --- | --- |
| `SPC n k` | Open [KNOT](knot.md#keyboard-reference) for a configured profile |
| `C-c C-p` or `SPC w v` in a KNOT reader | [Preview a saved note](slides.md#saved-knot-notes), `q` to return |
| KNOT only · `C-c 1 / 2 / 3` | Library, Graph or Questions. The tab names are clickable |
| `SPC n a`, `SPC n w` | Open Today or the current ISO weeknote |
| `SPC n f`, `SPC n i`, `SPC n b` | Find a node, insert a link or toggle backlinks |
| `SPC n c` | Capture a note, decision or meeting |
| `SPC n d`, `SPC n j` | Discover design decisions or open `jira.org` |

In Agenda, `j` and `k` move, `RET` visits the item, `o` opens a link, `r`
redraws and `q` quits. Save personal changes in authored notes. See
[generated files and recovery](knowledge.md#generated-files-and-recovery)
before editing an exported heading.
