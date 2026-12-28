# Keybindings

## Find a command

Press **`SPC ?`** in normal mode. While typing, including in an assistant
terminal, press **`Ctrl-x` then `?`**. Try `open ai`, `split right`,
`git`, `bigger text` or part of a remembered shortcut like `spc tx`.
Use the arrows to choose, Enter to run or `Ctrl-g` to cancel. A blank
Enter does nothing. The finder checks the active keys in your pane.
On PACE try `ticket comments`. In Repos try `selected repo`.

![Typing open ai shows the configured agent, the workspace and the other agents with their shortcuts](images/find-action.png)

Prefer to browse? Press Space and pause. Follow a letter such as `a`
for assistants, `p` for projects or `w` for windows and tools. A pause
after `Ctrl-x` shows the everyday Emacs keys. `SPC +` switches between
short and full menus for the session. Hidden keys still work. For full
menus at every launch put `(setq workbench-short-key-menus nil)` in
`doom/profiles/local.el`.

`SPC` means Space. `C-x` means hold Ctrl and tap x, then release.
`M-` means Meta, usually Alt. `RET` means Enter. Uppercase letters need
Shift. In a file, `i` starts typing, `Esc` returns to normal mode and
`v` selects text. During typing, `M-SPC` can also start the Space menu.
Inside a prompt, finish or cancel it first.

| I want to… | Keys |
| --- | --- |
| Toggle the terminal | `C-t` or `SPC t p` |
| Toggle the local code graph | `Ctrl+Shift+G` or `SPC a g` |
| Toggle my assistant beside code | `SPC a p` uses the profile default. `SPC a a` opens its workspace |
| Choose Codex, Kiro or Claude | `SPC a x`, `SPC a k`, `SPC a c`. The same letters work after `SPC t` |
| Open or save a file | `SPC f f` or `C-x C-f` to open. `SPC f s` or `C-x C-s` to save |
| Switch or close a buffer | `SPC b b` within this workspace, `C-x b` across workspaces, `SPC b k` to close |
| Split right or below | `SPC w 3` or `C-x 3` for right, `SPC w 2` or `C-x 2` for below |
| Focus the next pane or balance panes | `C-x o` to move, `SPC w =` or `C-x +` to balance |
| Keep just this pane or close it | `SPC w 1` or `C-x 1` to keep. `SPC w 0` to close. Doom’s `C-x 0` can close the workspace at its last pane |
| Understand a key or list shortcuts | `SPC h k` then the key. `SPC h b m` lists mode keys, `SPC h b b` lists active bindings |
| Run any Emacs command by name | `SPC :` or `M-x` |

In Insert mode, `C-x F` completes a file path, `C-x S` completes a
snippet and `C-x T` indents a line or demotes a heading in Org or Markdown.
These keep Open, Save and the terminal consistent while you type.
In Org normal mode, `] h` and `[ h` visit sibling headings. In Org Agenda
`g j` and `g k` move between items.

## Workspaces, projects and tools

**On [Home](home.md)** press `r` for Repos, `a` for the full-screen
assistant, `f` for Files, `n` for KNOT, `s` for Slides or `w` for Web.
`p` opens PACE on work. `u` opens Resume on personal. Use the arrows
or `h j k l`, then Enter. `x` asks before ending a session. `q` goes back.

| Keys | Action |
| --- | --- |
| `SPC TAB TAB` | Show the workspace list |
| `SPC TAB .` | Switch workspace by name |
| `SPC TAB n`, `SPC TAB r`, `SPC TAB d` | Create, rename or delete a workspace |
| `SPC w h`, `C-x H` | Return to Home, including while typing with Ctrl-x then Shift-h |
| `SPC w c` | Open or resume PACE on work |
| `SPC w m`, `SPC w u` | Save a [personal next step](project-links.md#personal-home) in a pinned project or open Resume |
| `C-c e` in the PACE overview | Follow the [selected Feature](project-links.md#work-feature-links) to local code, decisions and tests |
| `SPC w b` | Open or resume [Web](project-links.md#web-search). Press it again for the start page. `o` opens an HTTPS address, `b` selects an open page and `q` returns to the previous workspace |
| `SPC s w`, `/` on Web’s start page | Search in EWW with a blank prompt. Work requires a configured provider and confirmation |
| `SPC w d`, `SPC w n` | Reopen the project dashboard or visit this week’s note in its own workspace |
| `SPC w s`, `SPC w g` | Retry configured startup entries or open Repos |
| `SPC w l` | [Browse local PowerPoints](slides.md#local-powerpoints). `a` adds a folder, `h/l` navigates the tree, `TAB` folds or expands, `T` toggles thumbnails, `/` searches and `RET` opens a deck or slide |
| `SPC w v` | [Present a PowerPoint in Dired, a saved Org or Slidev slide at point, or resume Slides](slides.md). Use `L` for the library, `d` for demos, `o` to open and `?` for help |
| `SPC w p`, `SPC w a` | Show profile or default agent |
| `SPC w t` | Choose [Wayne Tech, Imperial, TARDIS OS or either Matrix theme](profiles.md#themes) |
| `SPC w r` | Resize with `h l` for width, `j k` for height, `=` to balance, `Esc` to exit |
| `SPC f m`, `SPC e` | Open Dired or toggle the project tree |
| `SPC p o`, `SPC p O` | Open the full coding layout or just the project workspace |
| `SPC p p`, `SPC p f`, `SPC p s` | Switch project, find a project file or search |
| `SPC p S` | Save the project’s buffers |
| `SPC g g` | Toggle full-frame Magit |
| `SPC t t`, `SPC t p` | Create a terminal workspace or toggle a popup terminal |
| `SPC a a`, `SPC a p` | Open the default agent workspace or toggle its project pane |
| `SPC a v` | Preview [agent context](ai-context.md). `Tab` switches to JSON and `q` returns |
| `SPC a s` | Share this project, or stop sharing from any workspace |
| `SPC a r` | Copy a [change impact prompt](code-maps.md) without sending code |
| `C-S-g`, `SPC a g` | Toggle [Chiasmus](code-maps.md#explore-with-chiasmus) in the current workspace. Use the leader shortcut in a terminal |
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
| Chiasmus | `h l`, `j k`, `/`, `RET` | Change level, select, find, enter a group or open source |
| Chiasmus | `i`, `Tab`, `g`, `v`, `q` | Toggle impact, cycle evidence, refresh, switch view, hide |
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
| `SPC n k` | Open [KNOT](knot.md#keyboard-reference) for a configured profile |
| `C-c C-p` or `SPC w v` in a KNOT reader | [Preview a saved note](slides.md#saved-knot-notes), `q` to return |
| KNOT only · `C-c 1 / 2 / 3` | Library, Graph or Questions. The tab names are clickable |
| `SPC n a`, `SPC n w` | Open Agenda or the current ISO weeknote |
| `SPC n f`, `SPC n i`, `SPC n b` | Find a node, insert a link or toggle backlinks |
| `SPC n c` | Capture a note, decision or meeting |
| `SPC n d`, `SPC n j` | Discover design decisions or open `jira.org` |

In [Work Agenda](agenda.md), `j` and `k` move, `h` and `l` change lists and
`i` opens evidence. `/` finds an action across all lists. `1`, `2` and `3`
set Focus, Next and Later. Use `a` to
accept, `d` to dismiss, `x` to complete, `u` to reopen and `o` for Org Today.

In Org Agenda, `j` and `k` move, `RET` visits the item, `o` opens a link, `r`
redraws and `q` quits. Save personal changes in authored notes. See
[generated files and recovery](knowledge.md#generated-files-and-recovery)
before editing an exported heading.
