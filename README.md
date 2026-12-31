# Emacs Workbench

Emacs Workbench is a Doom Emacs configuration that keeps each project’s
files, terminals and editor layout together.

[Get started](#get-started) · [Home](docs/home.md) · [Workflows](docs/workflows.md) ·
[Shortcuts](docs/keybindings.md) · [Profiles](docs/profiles.md)

![Project dashboard beside a Python editor in Emacs 32](docs/images/project-workspace.png)

*A timetable project in [Emacs 32](docs/setup.md#emacs-32-and-canvas-on-linux-or-wsl).
The Canvas dashboard shows the branch, two modified files and the test
command beside the code. A text view is also available.*

## What’s possible

**Switch projects without losing your place.** [Repos](docs/workflows.md#check-multiple-repositories)
shows local Git changes across checkouts. Filter the list, fetch matches
at a controlled rate or open a project in its own workspace.
In a pinned project, [Resume](docs/project-links.md#personal-home) saves
your place and a next step, such as “Test departures after midnight”.

**Review a change.** Inspect a diff in Magit, run tests in a
[terminal](docs/workflows.md#terminals-and-ai) and restore the editor
layout. Open the optional [Chiasmus map](docs/code-maps.md#explore-with-chiasmus)
with `SPC c g` in graphical or terminal Emacs. Use the arrows or `h j k l`
to move, `Enter` to drill down and `Backspace` to return. Select a function
or hover over its card to [read its code](docs/code-maps.md#read-code-on-a-card).
Press `d` for a [left-to-right view of one file](docs/code-maps.md#follow-a-file-from-left-to-right).
Press `x` to [expand callers and callees across files](docs/code-maps.md#follow-a-call-across-files).
Use `f` to find a path and `^` to return to the pinned function.
Press `e` to distinguish static references, possible callbacks and
[calls observed during a local run](docs/code-maps.md#read-the-three-link-types).
Press `D` for the optional [Python and SQL Data Flow trial](docs/code-maps.md#trace-python-and-sql-pipelines).

**Work with an AI assistant.** Run Codex, Claude or Kiro beside your code.
[Preview the editor context](docs/ai-context.md) before allowing an
assistant to query it. Sharing is off by default.

**Coordinate team delivery.** [PACE](docs/delivery.md) groups Jira work
by workflow. See who’s working together, what finished yesterday and
what’s next. Open a Feature’s [linked code, decisions and tests](docs/project-links.md#work-feature-links).
Moving people in the local plan leaves Jira assignments unchanged.

**Follow through on notebook commitments.** In the work profile,
[Work Agenda](docs/agenda.md) brings reviewed actions from local KNOT
into Emacs. Check a suggestion against its source, set a priority or
tick it off. The original notebook page stays intact.

**Connect research and decisions.** Read documentation in
[Web](docs/project-links.md#web-search), capture notes in [Org](docs/knowledge.md)
and index design decisions across repositories. With [KNOT](docs/knot.md),
follow a claim through the graph to its source.

**Present from Emacs.** Add a folder once in the [Slides library](docs/slides.md#slide-library).
Find PowerPoint, Org and Slidev decks throughout its subfolders as they change.
Expand a deck to jump to a slide, or try the [examples](docs/slides.md) with `SPC f v` then `d`.

## Get started

The installer supports macOS with Homebrew and Debian or Ubuntu with
`apt-get`, including WSL. It installs packages and links this checkout’s
`doom/` directory as your [Doom Emacs](https://github.com/doomemacs/core)
configuration. Already using Doom? [Check the paths first](docs/setup.md#before-installing).

```sh
git clone https://github.com/Iwan-Dyke/emacs-workbench.git ~/code/emacs-workbench
cd ~/code/emacs-workbench
./install.sh
```

Each profile has its own Emacs daemon and a launcher in `~/.local/bin`.
Both start with **[Home](docs/home.md)**. Click a tile or press its letter
to open a tool. In any workspace press **`SPC w`** and the same letter
to open or resume it. `SPC w h` brings you back to Home.

![Personal Home in the default Matrix graphical theme](docs/images/matrix-graphical.png)

- **Personal** (`startup`) offers Resume for saved next steps and defaults to Codex.
- **Work** (`startup-work`) offers PACE for team delivery and defaults to Kiro.

Both profiles start in **Matrix / Graphical**. For a light workspace, press
`SPC e t`, type `prof` and press Enter to [choose **Professional**](docs/profiles.md#themes).
Run `workbench terminal` for Personal or `workbench terminal work` for Work
inside a terminal.

AI tools and Jira need [separate setup](docs/setup.md#optional-tools).
Their tiles start no services. You can [choose extra startup tabs](docs/setup.md#choose-what-opens).

### Try it on this repository

Run `~/.local/bin/startup`. In Vim-style normal mode, `SPC` means Space
and `RET` means Enter.

**Forgot a shortcut?** Press `SPC ?`, type `open ai` or `split right`
and press Enter. The [action finder](docs/keybindings.md) shows the keys
you can use next time. While typing, open it with `Ctrl-x` then `?`.
To browse, press Space and pause. Use `w` for workspaces, `p` for panes,
`P` (Shift-p) for projects and `e` for Emacs settings. `Ctrl-t` toggles
the shell. `SPC t x` and `SPC t k` toggle Codex and Kiro beside the editor.

1. Press `r` on Home for Repos, or `SPC w r` elsewhere. Press `/`, type `emacs-workbench` and press `RET`.
2. Press `RET` for the project dashboard. Use `r` to read this file or `f` to find another.
3. Press `SPC g g` to inspect Git status. Press it again to restore the editor.
4. Press `SPC P h` for the dashboard, `SPC w h` for home or `SPC w /` to find a workspace.

With an assistant configured, press `o` instead of `RET` in Repos to open
the dashboard with a file tree and an assistant pane.

## Further reading

[Setup and troubleshooting](docs/setup.md) · [Team demo](docs/delivery.md#try-the-six-person-example) ·
[Architecture](docs/architecture.md) ·
[Design decisions](design_decisions/) · [Testing](docs/testing-strategy.md)
