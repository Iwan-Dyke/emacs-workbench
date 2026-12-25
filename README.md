# Emacs Workbench

Personal Doom Emacs workbench for editing, projects, Git, files, terminals,
notes, AI tools, and compatibility workflows.

## Structure

- `doom/` contains the Doom Emacs user config.
- `doom/modules/` contains small workbench modules.
- `doom/profiles/` contains tracked profile defaults and local override
  examples.
- `install.sh` is the root install entrypoint.
- `bin/install.d/platform-tools` installs required platform prerequisites.
- `bin/install.d/language-tools` installs optional language servers and formatters.
- `bin/doctor` checks local setup without changing anything.
- `bin/sync` runs `doom sync`.
- `bin/workbench` manages profile-specific daemons and reads shared editor context.
- `tools/chiasmus/` holds the optional local call graph and Emacs Lisp adapter.
- `justfile` contains common project commands.
- `design_decisions/` contains ADRs explaining project decisions.
- `test/` contains unit and behaviour tests.

Start with the [workflow guide](docs/workflows.md), [keybindings](docs/keybindings.md)
and [profiles](docs/profiles.md). See [Knowledge](docs/knowledge.md) for
Jira, Org and decision indexes. The [review](docs/workbench-review.md)
records the recent fixes and evidence. The [engineering programme](docs/engineering-programme.md)
keeps the earlier architecture and validation history.

## Current Status

Working:

- Doom config symlink/install skeleton
- macOS and Debian/Ubuntu/WSL install bootstrap
- root install entrypoint and user launch commands
- read-only doctor script
- focused sync wrapper
- profile-specific personal/work daemons
- Doom workspaces
- ordered startup workspaces and an optional ISO weeknote workspace
- [PACE](docs/delivery.md), the work Command Centre for Planning, Allocation, Commitments and Evidence
- project coding workspace with full layout (Treemacs | Dashboard | AI)
- responsive Emacs 32 Canvas summaries in Project and Repos, with native text fallback
- [Slides](docs/slides.md) for PowerPoint, Org, Slidev Markdown and image folders. Use `SPC w l` to browse folders, expand a PowerPoint and click a slide, or `SPC w v` then `d` for illustrated demos. Export native slides in HD or 4K with `E`
- searchable repository table with paced background fetches and fast-forward pulls
- Treemacs project tree on demand
- popup Magit with frame-specific workspace restoration
- popup terminal with frame-specific workspace restoration
- Dirvish/Dired file-manager with full-frame layout and cursor memory
- tmux-like terminal workspaces
- tmux-style window navigation in editors, trees and vterm
- profile-aware AI: full-window agent workspace and toggled project panes
- [live editor context](docs/ai-context.md) for project agents, with an optional MCP tool
- [Trace](docs/code-maps.md) for entry points, callers, hook registrations and tests
- [Resume and Feature links](docs/project-links.md) for personal next steps and local code, decisions and tests from PACE
- [Web workspace](docs/project-links.md#web-search) with a local start page, HTTPS navigation and profile-specific EWW search
- org-roam knowledge graph, Jira-to-org sync, ADR discovery
- optional [KNOT workspace](docs/knot.md) with Library, live Canvas graph, Questions and revision-safe editing
- custom agenda views (today, stale, weeknotes, inbox)
- visual enhancements (lin, org-modern, hl-line)
- frame close and daemon shutdown commands

## A day in Workbench

Start in **PACE** on work. Scan the team, expand a workflow with `RET`,
read the Feature or selected ticket with `i`, then use `SPC w g` to
choose a checkout. `SPC w h` takes you home from any workspace.

```text
PACE → Agenda → Repos or Files → SPC p o → project workspace
```

`SPC p o` uses the selection in Repos or Dirvish to build the full coding layout.

```text
Treemacs | Project Dashboard | AI Pane (kiro/claude/codex)
```

Use `SPC w d` to return to the project summary. Project and Repos support
`+`, `-`, `0` and `C-c v` for size and text mode. Repos scans locally.
Fetch one checkout with `U`, search with `/` and fetch matches with `F`,
or fetch all with `u`. `P` includes hidden eligible checkouts. See the
[Git queue controls and limits](docs/workflows.md#check-multiple-repositories).

The first graphical frame prepares these workspaces in order.

1. `PACE` on work or `main` with the Doom dashboard or [pinned projects](docs/project-links.md#personal-home) on personal
2. `agenda` with today’s commitments
3. `repos` with local Git status
4. `files` with a full-frame Dirvish preview
5. `slides` with the [local PowerPoint library](docs/slides.md#local-powerpoints)
6. `web` with a local browser start page and no network request
7. `ai` with the profile’s default agent

[Configure the order](docs/profiles.md#startup-order) to include `weeknote`.
Personal KNOT startup remains opt-in and follows Agenda by default.

## Commands

Install or repair the local workbench setup:

```bash
./install.sh
```

On macOS, install Homebrew first if it is not already present. The installer
uses Homebrew for Emacs, Doom prerequisites, language servers, and formatters.

On Linux/WSL, the installer supports Debian/Ubuntu-style systems with
`apt-get`. Other Linux package managers are not automated yet.

The installer bootstraps supported host prerequisites, installs Doom when
missing, links this repo as the Doom config, runs Doom sync, creates the
`startup`, `startup-work`, and `workbench` commands, and finishes with the
doctor report.

Platform prerequisites and optional coding tools can also be rerun separately:

```bash
bin/install.d/platform-tools
bin/install.d/language-tools
```

AI CLIs are intentionally user-managed. The installer does not install Codex,
Claude or Kiro. `doctor` reports whether they are available. Once you open a
project file, use `SPC a v` to preview the editor context and `SPC a s` to
share it. From the project, run `workbench context work` or
`workbench context personal`. See [setup and limits](docs/ai-context.md)
and the [tool comparison](docs/ai-tools.md).

For a local change impact review, run `just setup-trace` once in this
checkout with Node.js 22+, npm, Python 3, make and a C/C++ compiler.
Put the cursor on a function and press `SPC a t`. Use `f` to choose an
entry point, `o` to preview a row, `RET` to jump and `q` to close. This
works with sharing off. The [Trace guide](docs/code-maps.md) covers
agent handoff, test candidates and optional Chiasmus MCP setup.

### Upgrade Emacs on Linux or WSL

From a graphical session, run:

```bash
just upgrade-emacs
```

This builds the current Emacs 32 development snapshot under `~/.local/opt/`.
Each upstream revision gets its own directory. The command runs the unit tests
and graphical tests for both profiles, syncs Doom for the new binary, checks
the vterm module, then switches `~/.local/bin/emacs` and `emacsclient`
together. Put `~/.local/bin` first on your PATH. Existing daemons keep their
current version until you save your buffers and restart them.

You can also select an upstream release tag or an existing installation:

```bash
just upgrade-emacs emacs-31.1
just upgrade-emacs ~/.local/opt/emacs-31.1  # return to the previous local build
```

Source builds require Git, Autoconf, Make, Texinfo, a C compiler, and the
development headers for GTK 3, GnuTLS, tree-sitter and libgccjit. The workbench
also uses SQLite and SVG support. For user-local build dependencies, set the
compiler and pkg-config paths in `~/.config/emacs-workbench/build-env.sh`.
The build reads this Bash file only during compilation.

### Check and launch the workbench

Check local setup:

```bash
just doctor
```

Run Doom sync:

```bash
just sync
```

Run checks:

```bash
just check
```

Run tests:

```bash
just test                           # shell, Python launcher and ERT tests
just test-mcp                       # optional, with the Python MCP SDK
just test-trace                     # optional, after just setup-trace
just test-isolated                  # fresh Emacs process per test file
just test-architecture              # check boundaries and compile each Lisp module independently
just test-daemon                    # real local daemon, no display needed
just test-behaviour work            # synced Doom and a graphical display
just test-behaviour personal
just test-behaviour personal files-frames
just test-all                       # unit, isolated, architecture, daemon and four graphical suites
```

The [testing strategy](docs/testing-strategy.md) explains isolation and
dependencies. Markdown previews use Pandoc when available. A readable
`$XDG_CONFIG_HOME/pandoc/mermaid.lua` is optional. The configuration
directory defaults to `~/.config`.

Launch the personal workbench:

```bash
startup
just personal
```

Launch the work workbench:

```bash
startup-work
just work
```

Restart a profile daemon:

```bash
workbench restart personal
workbench restart work
just restart personal
just restart work
```

Stop a profile daemon:

```bash
workbench stop personal
workbench stop work
just stop personal
just stop work
```

## Keybindings

| Action | Keys |
| --- | --- |
| Return home, reopen the project summary or visit the weeknote workspace | `SPC w h`, `SPC w d` or `SPC w n` |
| Remember a personal next step or resume pinned projects | `SPC w m` or `SPC w u` |
| Follow the selected PACE Feature to code, decisions and tests | `C-c e` |
| Open or resume Web, or search from an editor | `SPC w b` or `SPC s w` |
| Open Files or toggle the tree | `SPC f m` or `SPC e` |
| Open a full or lightweight project workspace | `SPC p o` or `SPC p O` |
| Find a project file or search | `SPC p f` or `SPC p s` |
| Toggle Magit or the popup terminal | `SPC g g` or `C-t` |
| Open Repos or switch workspaces | `SPC w g` or `SPC TAB TAB` |
| Search the slide library or present a deck | `SPC w l` or `SPC w v` |
| Resize windows or switch theme | `SPC w r` or `SPC w t` |
| Open the default AI workspace or project pane | `SPC a a` or `SPC a p` |
| Preview or toggle live project context | `SPC a v` or `SPC a s` |
| Trace a feature and see affected callers | `SPC a t` |
| Copy a lead review prompt without code | `SPC a r` |
| Open Today or the current weeknote | `SPC n a` or `SPC n w` |

See the [complete keybinding reference](docs/keybindings.md) for dashboard,
ticket, terminal and notes controls.

## Not Yet Done

- Full session restore (ADR 0013 — starts clean each time)
- Config screen for repos roots/theme
- Bitbucket PR status per repo
