# Emacs Workbench review

21 December 2026 · [Iwan-Dyke/emacs-workbench](https://github.com/Iwan-Dyke/emacs-workbench) · local branch `review/workbench-workflows`

The most consequential failures involved losing a client frame, overwriting
notes, and acting on stale Git state. All three have reproductions and
regression checks. The next platform checks should be on the machine that
runs Workbench day to day, particularly for native keyboard events, display
scaling and the installed Jira CLI.

## Scope and method

I reviewed the [starting revision](https://github.com/Iwan-Dyke/emacs-workbench/tree/cb888d5a1ba428fc5f9c033c43ad3d5782cb9756)
across the launcher, install and upgrade paths, Doom setup, profiles, system
modules, tools, workflows, themes, tests and operating guides. The runtime
and test changes under review end at `2653cef`. The follow-up documentation
is on the same branch.

I traced user actions from keybinding to process, buffer, disk or network
boundary. Where practical I reproduced the problem before editing, tested
the focused case and then reran the complete suites. I compared captures of
the original and revised interfaces with matching synthetic inputs after
the startup collection completed. I checked 12 matched pairs of layouts
and seven more Repos widths around column changes. I also tested failure
paths, including a stopped daemon, stale callbacks, checkout changes,
missing files and a second editor holding a file lock. The checks
cover the Workbench integration layer. They do not establish exhaustive
path coverage, or correctness of every upstream package or host setup.

## Findings and regression coverage

Priorities reflect the consequence of failure. Reproduction conditions are
included so the checks are useful when updating packages or reviewing a
smaller change.

### Highest priority

| Failure | Change | Evidence to rerun |
| --- | --- | --- |
| A background Dirvish update could close another client’s dedicated frame. | Run the update with the changed window selected. Restore the nearest surviving parent of a deleted Files location. | [Files](../doom/modules/tools/files.el) and `just test-behaviour personal files-frames`. The diagnostic run lost a client 14 times in 14 fresh daemons. All 42 checks passed across 14 repeats after the fix. |
| A failed Jira query could appear empty. A late result could replace newer personal data. | Treat absent, failed, empty and populated queues distinctly. Keep the newest successful request and timestamp per field. Protect the initial failure state and the fallback timer. | [Jira tests](../test/unit/test-jira.el) and [Command Centre tests](../test/unit/test-command-centre.el) cover reversed replies, partial failure, hidden views and replacement buffers. |
| Rewriting generated Org files could discard saved edits, a live draft or a change made during generation. | Guard current-format headers and contents. Honour modified buffers and existing locks. Stage beside the resolved file, recheck its text and link target, preserve permissions and rename on success. | [Org tests](../test/unit/test-org.el) cover interrupted replacement and retargeted links. Each graphical profile tests a draft and a second Emacs holding a lock. See [recovery](knowledge.md#generated-files-and-recovery). |
| Repos could show failed status as clean or pull a checkout that changed after the scan. | Distinguish unknown status. Check the live branch, commit, upstream and untracked files immediately before a fast-forward. Reject divergence. Pin the checkout to its own Git marker. | [Repos tests](../test/unit/test-repos.el) and a local upstream exercise switched branches, dirty files, renamed paths, worktrees, stash, fetch and pull. |
| Restart could confuse an unresponsive server with an absent one. | Bound socket checks, disable alternate-editor fallback during probes, and refuse a restart when the draft or server state is unsafe. | [Real daemon test](../test/test-daemon.sh) modifies a file buffer and suspends the private daemon with a signal. [Launcher checks](../test/test-workbench.sh) cover arguments and failure messages. |
| Merely opening a project could evaluate Makefile expressions. | Read literal Make targets without running Make. Project tasks still require explicit execution. | [Dashboard tests](../test/unit/test-dashboard.el) use a harmless file marker to catch evaluation. Included and generated Make rules may be missing. |

### Daily workflows

| Area | Changes and evidence |
| --- | --- |
| Coding and AI | Reopening a project retains editor splits, repairs missing panes and finds renamed workspaces. The agent takes space from the editors and keeps the file tree width. If there is too little room, the editors and any running agent stay intact. A new agent starts at the project root, even when hidden. [Coding](../test/unit/test-coding.el) and [AI](../test/unit/test-ai.el) tests cover partial layouts and tool switches. |
| Terminals and Magit | A popup saves a layout per frame and workspace. Terminals and project agents check the buffer role before toggling a window. An exited terminal can remain as a transcript. A live shared terminal follows the narrowest visible pane and respects vterm copy mode. Tests check actual terminal size, frame restoration, repository changes and quit paths. See [terminal](../test/unit/test-terminals.el), [Git](../test/unit/test-git.el) and [session](../test/unit/test-session.el) tests. |
| Repos | Keep each window on its own checkout after sorting or refreshing. Let longer names and branches use spare width. Preserve cached rows with a warning after a failed scan. Fetch up to four checkouts concurrently by default with a 60-second timeout per checkout. Publish successful pulls to affected project dashboards. [Rendering tests](../test/unit/test-repos-render.el) and the profile suites cover empty results and split windows. |
| Command Centre | Use a responsive team view, bounded SVG columns and a compact text view. Keep each window on its selected text ticket and queue or its own image position. Expand again when a narrow copy closes. Distinguish a failed query from an empty queue. Display service states in words. Personal comment age uses the comment date. Team and agenda rules use the ticket update time. |
| Project dashboard | Share one Git snapshot across sections. Count tracked files with NUL delimiters and count text lines without parsing filenames as shell text. Wrap the first README paragraph and show recipe discovery failures. Build buttons and keybindings from the same actions. Never take over an unrelated buffer with a matching name. |
| Files and appearance | Suppress Treemacs persistence using its option, leaving an existing cache untouched. Repair the first width toggle and retain user dimmer exclusions. Recover the previous theme after errors. Rebuild cached SVG colours. Increase contrast for muted text, comments and line numbers. Highlight only actionable rows in Repos and Command Centre. [Visual tests](../test/unit/test-visual.el) and live theme switches check the workbench settings. |
| Notes and previews | Keep stable Org-roam decision IDs and flag removed decisions while their directory exists. Create missing weeknote directories. Use the active Org Modern and Lin options. Integrate Pandoc through Doom’s compiler hook. Pass a real PNG filename to Mermaid for named blocks. [Org](../test/unit/test-org.el) and [Mermaid](../test/unit/test-mermaid.el) tests cover the defaults and overrides. |
| Process handling | Separate quiet success, empty results, missing executables, signals and failures. Preserve valid empty output for services. Send complete forms through a local pipe, avoiding process argument limits and visible serialized configuration. [Worker tests](../test/unit/test-async-eval.el) include Unicode, a 175,000-character payload, deleted directories, timeout, replacement during send and callback errors. |
| Installation and upgrades | Resolve the same Doom installation across commands. Respect XDG and explicit directories, preserve foreign launchers and configuration links, and quote arguments. Report missing privileges consistently. Use unique download files and Go’s first workspace. Verify the editor and client together. See [installer](../test/test-install.sh), [platform tools](../test/test-install-tools.sh) and [upgrade](../test/test-upgrade-emacs.sh) checks. |

## Architecture and design decisions

Keep `doom/config.el` as the composition point. Profile defaults and private
overrides load before the tools and workflows that consume them. The existing
Emacs hooks, modes, keymaps and functions cover the required extension points.
A new plugin registry or general event bus would obscure the lifecycle without
removing a demonstrated dependency.

| Pattern | Boundary | Rule for future changes |
| --- | --- | --- |
| Adapter | [Shell](../doom/modules/tools/shell.el), [Jira](../doom/modules/tools/jira.el) and [Git](../doom/modules/workflows/repos-data.el) | Translate CLI output and exit status once. Pass structured values to views. Keep subprocess arguments separate. |
| Request ownership | [Background evaluation](../doom/modules/tools/async-eval.el) and Jira cache | One live process per key. Release its entry before delivering the callback. Compare request numbers for each shared data field. |
| Bounded work queue | [Repos controller](../doom/modules/workflows/repos.el) | Admit a new fetch only when a slot is free. Completing synchronously during a launch failure must also release the slot. |
| Rendering strategy | [Command Centre](../doom/modules/workflows/command-centre.el) and [Repos renderer](../doom/modules/workflows/repos-render.el) | Choose text or SVG from actual window capabilities. Render from a snapshot on resize and theme change. Keep network work out of redisplay. |
| Command table | [Project dashboard](../doom/modules/workflows/project-dashboard.el) and Repos | Derive commands, buttons and key hints from a common list. Check effective Evil bindings in a live session. |
| Observer | `workbench-repos-after-pull-hook` and `workbench-jira-after-refresh-hook` | Notify consumers only after a successful change. A project dashboard expires its own cache without switching another user’s window. |
| Resource ownership | [Display](../doom/modules/tools/display.el), [popups](../doom/modules/tools/popup.el) and [session](../doom/modules/workflows/session.el) | A frame owns its layout. A workspace can share a process. Repos and Command Centre each keep one pending resize per buffer and a separate selection per window. |
| Guarded update | [Org](../doom/modules/workflows/org.el) | Keep Jira and decision formatting separate. Give them one publication path for edit checks, staged writes, cleanup and buffer refresh. |

Previously a second window lost its selection when a refresh replaced the
buffer. Closing a 45-column client left both dashboards at 45 columns with
197 available in the remaining client. The shared display helper saves
logical positions, rechecks the visible windows before redraw and cancels
pending work on mode change or buffer death. In the repeat run the team
board returned to its full width and Repos restored its wide columns.

I also compared the project layout before and after hiding its agent.
Restoring it shrank an unlocked 25-column file tree to 18 columns in
Emacs 30. With insufficient space for a right split, the default display
fallback replaced an editor on all three versions. Workbench now splits
the main editing area only when both the editor and terminal will fit.
A stored role distinguishes agent and popup buffers from unrelated notes
with identical names. The regression checks include a visible empty editor,
a custom tree width, two stacked files and a live terminal.

The two proposed decisions record the trade-offs for
[frame and workspace ownership](../design_decisions/0068-scope-layouts-to-frames-and-workspaces.md)
and [snapshots and generated files](../design_decisions/0069-keep-successful-snapshots-and-guard-exports.md).
No additional runtime package is required.

## Workflow changes to try

1. Open Repos with `SPC w g`. In a narrow split, inspect the selected row
   with `i`. Clear a search or filter with `c`. Use `u` to fetch and `p` for
   a single eligible pull. **`P` includes eligible checkouts hidden by the
   current filter.** Use `R` in an affected project dashboard after a pull.
2. Open a full project with `SPC p o`. Replace the dashboard with a file,
   add a split, hide one tool and reopen the project. The missing pane
   returns around the editors. `C-t` and `SPC g g` toggle the terminal and
   Magit independently in each client.
3. In Command Centre, use `Tab` and `Shift-Tab` on text tickets. `RET`
   opens a row or shows a chooser in the SVG view. `r` redraws the last
   collection. `R` requests fresh data. A failed initial fetch offers a retry.

See [workflows](workflows.md), [profiles](profiles.md), [keybindings](keybindings.md)
and [notes and recovery](knowledge.md) for the full operating instructions.

## Measurements

The original checkout status collector ran six Git processes per repository.
The new collector uses one porcelain-v2 status and one log request. A separate
project dashboard check reduced the observed Git command count from 11 to 7
by sharing its snapshot.

| Clean local checkout, 20 status reads | Minimum | Median | Maximum |
| --- | ---: | ---: | ---: |
| Original | 176.5 ms | 188.4 ms | 196.6 ms |
| Reviewed | 71.1 ms | 76.3 ms | 88.2 ms |

The measured median elapsed time fell by about **59%**. This is a local
collector measurement. It does not predict startup times, network delays
or savings on a large dirty checkout.

For reproduction, use one clean checkout of `cb888d5` tracking a local
`origin/main` with no user Git configuration. Load each revision’s source
`shell.el` and `repos-data.el` in a fresh Emacs 31.1 batch process. Run one
warmup call, then `(benchmark-run 20 (workbench-repos--repo-status checkout))`
with `checkout` set to that directory. Collect the elapsed seconds from
eight pairs, alternating which revision runs first. Git was 2.56.1 on Linux.

For the two bundled themes the measured shadow text contrast changed from
about 2.46 to 5.69 for Wayne Tech and 3.25 to 6.29 for Matrix, each relative
to its default background. The selected row uses dark text on cyan in
Wayne Tech and dark text on green in Matrix. Text contrast was about
10.0 and 15.4 respectively. Live checks require a ratio of at least 4.5
for the tested text pairs and 3 for the row against the default background.
This is a targeted legibility check.

## Validation record

The original combined ERT run on Emacs 30.1 had 426 passes, one skip and
no unexpected results. The reviewed suite has **565 ERT cases**, a net
increase of 138. Several existing tests now exercise production code in
place of copied logic. Each of the 20 unit files also ran in a fresh
process on every version with the same totals.

| Linux build | ERT passed | Skipped | Real daemon | Work GUI | Personal GUI | Two clients |
| --- | ---: | ---: | --- | ---: | ---: | ---: |
| 30.1, Lucid | 564 | 1 | Pass | 179 | 156 | 4 |
| 31.1, batch build | 565 | 0 | Pass | — | — | — |
| 32.0.50, PGTK development build | 565 | 0 | Pass | 179 | 156 | 4 |

The dash identifies a non-graphical build. Emacs 30 lacks
`dired--ls-error-buffer`, so `files/dired-retries-readable-directory-after-ls-error`
skips there and runs on 31 and 32. Each graphical build ran 339 assertions
across the three behaviour suites. The real daemon checks cover private
Unix sockets on all three builds.

- `just check` passed, including Bash syntax, ShellCheck 0.10.0 and
  `bin/doctor` in the provisioned environment. Doctor listed optional
  tools missing from that environment. I used Just 1.40.0.
- Compiling temporary copies with Emacs 31.1 and a common test harness
  produced zero errors on both revisions. Warnings fell from 178 for 34
  files to 82 for 37 files. Remaining warnings reference package bindings
  absent in this batch context, including Evil-generated commands and
  Org, Treemacs, LSP, vterm and Doom variables. Strict declaration checks
  with the installed dependency paths resolved without errors.
- I built the [Emacs development revision](https://github.com/emacs-mirror/emacs/commit/748486d743985ac738913249a8b2ca29a083687b)
  with PGTK and native compilation and rehearsed `bin/upgrade-emacs` using
  the existing-installation path, a copied Doom tree and a disposable
  home. The previous installation was 31.1. I verified the selected
  editor, client and loadable vterm module. The shell suite also tests
  rollback and repair of a missing client link.
- The graphical checks used Xvfb on Linux, [Doom 6d98984](https://github.com/doomemacs/doomemacs/commit/6d98984005f85136851613be0541c63547d41dd4),
  [modules f054be8](https://github.com/doomemacs/modules/commit/f054be8fcdd2a0446eb8259d76dd4f6f76acc0b7)
  and Org 9.8.12. Git operations used local repositories. Real vterm
  processes ran fixture commands. Pandoc 3.1.11.1 rendered HTML without
  a Mermaid Lua filter. The Mermaid test inspects the actual Babel command
  before external execution.

The [test guide](testing-strategy.md) lists the commands, environment and
isolation rules. A runtime upgrade should include the separate two-client
test even when both ordinary profiles pass.

## Research that changed the implementation

| Primary reference | Decision |
| --- | --- |
| [Git status porcelain v2](https://git-scm.com/docs/git-status#_porcelain_format_version_2) and [Git grep](https://git-scm.com/docs/git-grep) | Use machine-readable branch, ahead, behind, record and stash fields. Use NUL-delimited names and text-only line counts. |
| [GNU Make’s shell function](https://www.gnu.org/software/make/manual/html_node/Shell-Function.html) and [immediate expansion](https://www.gnu.org/software/make/manual/html_node/Reading-Makefiles.html) | Listing a make database can still expand expressions. Discover a conservative set of literal targets without evaluating the file. |
| [GNU Emacs batch minibuffer input](https://github.com/emacs-mirror/emacs/blob/748486d743985ac738913249a8b2ca29a083687b/doc/lispref/minibuf.texi#L114) and [process input](https://www.gnu.org/software/emacs/manual/html_node/elisp/Input-to-Processes.html) | Send one escaped form through a pipe and register ownership first. Emacs may run timers and sentinels during a send. |
| [File locks](https://www.gnu.org/software/emacs/manual/html_node/elisp/File-Locks.html) and [Doom defaults](https://github.com/doomemacs/doomemacs/blob/6d98984005f85136851613be0541c63547d41dd4/lisp/doom-emacs.el#L430) | Honour existing locks and recheck the actual saved text. Doom normally disables automatic lock creation. |
| [Dirvish window hook](https://github.com/latiagertrutis/dirvish/blob/300b6b2536006aaf5f803775ca93ca5f6ec35de1/dirvish.el#L1313) and [Emacs window replacement](https://github.com/emacs-mirror/emacs/blob/748486d743985ac738913249a8b2ca29a083687b/lisp/window.el#L5288) | A hook can see another selected frame. Replacing a buffer displayed in the last dedicated window can remove the frame. Select the owning window for the update. |
| [persp-mode hooks](https://github.com/Bad-ptr/persp-mode.el/blob/40e9993a9711cba5fb56dfec81a507fabeba9668/persp-mode.el#L826), [Treemacs persistence](https://github.com/Alexander-Miller/treemacs/blob/2ab5a3c89fa01bbbd99de9b8986908b2bc5a7b49/src/elisp/treemacs-customization.el#L634) and [vterm copy mode](https://github.com/akermu/emacs-libvterm/blob/6d715a93fa0e5182bc137d4db09f376e06938aa5/vterm.el#L1649) | Use actual rename and close hook signatures, disable persistence through the option, and honour the terminal’s process-specific resize function. |
| [Jira CLI issue listing](https://github.com/ankitpokhrel/jira-cli/blob/36ae10c4036605fdafa026380fa9c0bbd19793a3/internal/cmd/issue/list/list.go#L130) and [issue display](https://github.com/ankitpokhrel/jira-cli/blob/36ae10c4036605fdafa026380fa9c0bbd19793a3/internal/view/issue.go#L403) | Recognise the CLI’s specific empty-result diagnostic on stderr. Parse a parent and latest comment from one request. |
| [Org output names](https://github.com/emacs-straight/org-mode/blob/930cc9078be5eac066af448017466f51d814926a/lisp/ob-core.el#L3677), [ob-mermaid](https://github.com/arnm/ob-mermaid/blob/30c2da02e3d24dbec0d004d3c6dfe7b381500b05/ob-mermaid.el#L73) and [Org Modern](https://github.com/minad/org-modern/blob/8775389d085a4ebdf77856b8f86ab4d9679fc55e/org-modern.el#L56) | Use supported header arguments and option types. Check the resulting filename, stars and progress display. |
| [Go command installation directory](https://github.com/golang/go/blob/master/src/cmd/go/internal/modload/init.go#L349) and [workspace list](https://github.com/golang/go/blob/master/src/cmd/go/internal/modload/init.go#L603) | Prefer `GOBIN`, otherwise use the first entry in a Unix `GOPATH`. |
| [Main window](https://github.com/emacs-mirror/emacs/blob/748486d743985ac738913249a8b2ca29a083687b/doc/lispref/windows.texi#L5673), [display fallback](https://github.com/emacs-mirror/emacs/blob/748486d743985ac738913249a8b2ca29a083687b/doc/lispref/windows.texi#L3464) and [explicit split sizes](https://github.com/emacs-mirror/emacs/blob/748486d743985ac738913249a8b2ca29a083687b/doc/lispref/windows.texi#L1367) | Split the editing area to keep side windows intact. Check both minimum widths first because an explicit size can bypass the normal minima. |
| [Window point](https://github.com/emacs-mirror/emacs/blob/748486d743985ac738913249a8b2ca29a083687b/doc/lispref/windows.texi#L5961), [frame deletion](https://github.com/emacs-mirror/emacs/blob/748486d743985ac738913249a8b2ca29a083687b/doc/lispref/frames.texi#L2932) and [Vtable widths](https://github.com/emacs-mirror/emacs/blob/748486d743985ac738913249a8b2ca29a083687b/doc/misc/vtable.texi#L310) | Restore the cursor separately for each window. Recheck visible copies after a client leaves. Let Vtable fit the actual data within column limits. |
| [Lin](https://github.com/emacs-straight/lin/blob/c16b7d061396c53decd2d8e2c6e90a201ac61bfb/lin.el#L403), [Solaire](https://github.com/hlissner/emacs-solaire-mode/blob/ea97e01e1f978d0cde63049c0d66a6fed2c672a6/solaire-mode.el#L96) and [line highlighting](https://github.com/emacs-mirror/emacs/blob/748486d743985ac738913249a8b2ca29a083687b/lisp/hl-line.el#L218) | Give Lin a dashboard face independent of the background remap. Move the highlight after a timer replaces text outside the command loop. |
| [W3C text contrast](https://www.w3.org/WAI/WCAG22/Understanding/contrast-minimum.html) and [non-text contrast](https://www.w3.org/WAI/WCAG22/Understanding/non-text-contrast.html) | Measure resolved theme colours and the selection indicator. Pair colour indicators with text for status and service availability. |

## Remaining risks and next checks

1. **Account and host compatibility.** Live Jira, agent authentication,
   Docker, Spark, Colima and remote Git credentials were outside the test
   fixtures. Verify a real empty Jira queue, a ticket with a parent, and
   local key handling on the target host. Actual macOS installation,
   WSLg and a native Wayland compositor remain untested. Homebrew and apt
   dispatch used simulated executables. The Emacs 31 build was headless.
2. **Concurrent changes.** Existing Emacs locks and changed files are
   checked just before publication. An editor that publishes no lock cannot
   expose its unsaved changes. A filesystem writer can still race the final
   check and rename. Legacy exports without digests have only structural
   protection. Keep authored notes separate. Git also permits another
   process to change a checkout after the last check.
3. **Latency on real projects.** Pull and a cold project scan remain
   synchronous. Fetch concurrency and timeouts are configurable. Measure
   large workspaces and slow remotes before moving either operation into a
   cancellable worker. The local Git measurements do not cover those cases.
4. **Package compatibility.** Dirvish and Treemacs still require a few
   version-sensitive integration points. Re-run both profiles, the two
   clients and the upgrade rehearsal after updates. Recheck the Jira CLI
   parser when its plain text format or locale changes.
5. **Presentation.** Long values in dense tables and SVG columns are
   abbreviated intentionally. Use `i` in Repos and `RET` for the ticket
   chooser. A shared dashboard is sized for the narrowest visible client.
   Personal display scaling, fonts, terminal colours and assistive
   technology still merit a check on the user’s hardware.
