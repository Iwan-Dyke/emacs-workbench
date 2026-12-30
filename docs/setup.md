# Install and maintain Emacs Workbench

[Overview](../README.md) · [Profiles](profiles.md) · [Keyboard shortcuts](keybindings.md)

## Before installing

Start with Git, Bash and a graphical session. On macOS, install
[Homebrew](https://brew.sh/) and the Xcode Command Line Tools. On Debian,
Ubuntu or a corresponding WSL distribution, the installer uses `apt-get`
and requires permission to install packages. On WSL, make sure graphical
Linux applications work first.

**Already using Doom?** Back up your configuration and check the paths
below before installing. The installer refuses to replace an existing
configuration directory or a link to another live configuration.

| Location | What the installer does |
| --- | --- |
| Doom checkout | Uses an existing Doom installation or clones one into `~/.emacs.d` by default. `EMACSDIR` selects an explicit checkout. |
| Doom configuration | Links `~/.config/doom` to this repository’s [doom/](../doom/) directory. It honours `XDG_CONFIG_HOME` and an explicit `DOOMDIR`. Keep the checkout in place. |
| `~/.local/bin` | Creates `startup`, `startup-work` and `workbench`. Existing launchers from another project stop installation. |
| `~/org` | Creates a local Git repository with starter notes if the directory is absent. An existing notes directory is left in place. |

## Install

```sh
git clone https://github.com/Iwan-Dyke/emacs-workbench.git ~/code/emacs-workbench
cd ~/code/emacs-workbench
./install.sh
```

The [installer](../bin/install) sets up [platform tools](../bin/install.d/platform-tools)
and Doom, syncs packages, tries to add [language servers and formatters](../bin/install.d/language-tools)
and runs `./bin/doctor`. You can rerun either tools script separately.

If your shell cannot find `startup`, add this line to your shell configuration
and open a new terminal.

```sh
export PATH="$HOME/.local/bin:$PATH"
```

## Choose what opens

Both profiles open [Home](home.md) only on a fresh launch. Choose a tile
to start a workspace when you need it. If you want additional tabs ready
at launch, put their IDs in `doom/profiles/local.el`. For example, this
starts Repos and Files behind Home.

```elisp
(setq workbench-startup-workspaces '(repos files))
```

Existing explicit startup lists remain in effect. Remove the list or set
it to `nil` for Home alone. Also omit `workbench-knot-startup` if enabled.
[Profile examples](profiles.md#startup-order) show how to change the order
and enable Weeknote or KNOT. To scan repositories outside `~/code/`, set
`workbench-repos-roots` in the same file.

Both daemons read [local overrides](../doom/profiles/local.el.example).
Git ignores `local.el` and `secrets.el`. Keep credentials in the relevant
tool’s credential store. Use a [profile check](profiles.md#local-settings)
for work settings and separate `org-directory` values if notes or Jira
exports must stay apart. The two profiles share `~/org` by default.

## Launch and reconnect

Run `startup` for Personal or `startup-work` for Work. From the checkout,
`just personal` and `just work` do the same if you have
[just](https://github.com/casey/just) installed.

Closing a window leaves its daemon running. Launch the same profile to
reconnect. Restarting a daemon starts a fresh session. To keep an
explicit next step across restarts, use [Resume](project-links.md#personal-home).

## Optional tools

| To use | What to configure |
| --- | --- |
| [Project assistants](workflows.md#terminals-and-ai) | Install and authenticate `codex`, `kiro-cli` or `claude` separately. [Editor sharing and MCP](ai-context.md) are opt-in. See the [tool comparison](ai-tools.md). |
| [Chiasmus and Trace](code-maps.md#set-up-the-local-reader) | With Node.js 22+, npm, Python 3, Make and a C++ compiler, open `SPC c g` and press `S` to confirm setup. The shell equivalent is `workbench setup-trace`. Sharing can stay off. |
| [Team delivery](delivery.md#set-up-a-real-plan) | Configure Jira CLI, then set the project, user and status mappings for Work. Try `just demo-delivery` with the [graphical test prerequisites](testing-strategy.md#doom-behaviour-tests) before connecting an account. |
| [KNOT](knot.md#setup) | Connect a local KNOT checkout and dataset. Access is opt-in. |
| [Slides](slides.md#slide-library) | Python 3.8+ scans folders and reads modern PowerPoint files. Org and Slidev have built-in previews. For original layouts, keep [numbered PNGs or a PDF](slides.md#keep-the-original-layout) beside the source. PDFs require Poppler. |
| [Render a trusted deck](slides.md#viewing-options) | Use `g` in graphical Emacs. PowerPoint needs LibreOffice and Poppler. [Slidev](slides.md#render-a-trusted-slidev-project) needs Node, the installed CLI, the project's dependencies and a Playwright browser. |
| [Web](project-links.md#web-search) | EWW needs libxml2 and does not run JavaScript. Work search requires an approved provider and confirmation. |
| [Markdown and diagrams](workflows.md#diagrams-and-markdown) | Pandoc renders Markdown. The optional Mermaid filter lives at `$XDG_CONFIG_HOME/pandoc/mermaid.lua`, usually under `~/.config`. Rendering Mermaid diagrams requires `mmdc`. |

## Update and troubleshoot

Run these commands from the checkout as needed. Save edits before stopping
or restarting a daemon. Substitute `work` for `personal` to manage Work.

| Situation | Command |
| --- | --- |
| Update a clean checkout from its tracked branch | `git pull --ff-only` |
| Check dependencies and the active Doom configuration link | `./bin/doctor` |
| Sync Doom after changing its packages or module selection | `./bin/sync` |
| Reload local settings in a fresh daemon | `workbench restart personal` |
| Shut down one profile | `workbench stop personal` |
| Check scripts and local setup | `just check` |
| Run unit tests or the [complete regression suite](testing-strategy.md) | `just test` or `just test-all` |

The [justfile](../justfile) also provides `just doctor`, `just sync`,
`just restart personal` and `just stop personal`.

Doctor reports missing optional programs as warnings. If a workspace
failed to open, correct its configuration and select its tile again.
`SPC e s` retries entries in the startup list. Restart the affected profile
to apply a new startup order. If stop or restart refuses to proceed, check
for unsaved files in the original session.

## Emacs 32 and Canvas on Linux or WSL

Graphical builds with [Canvas](canvas.md) draw dashboard summaries.
Project, Repos and PACE also have text views. On the project dashboard
or in Repos, `C-c v` switches to text and `+`, `-` and `0` control zoom.

The optional [upgrade command](../bin/upgrade-emacs) keeps builds under
`~/.local/opt/`. It requires a working Doom setup, a graphical session,
`just` and the [test dependencies](testing-strategy.md#doom-behaviour-tests).
Choose one command from the checkout.

- Build the Emacs 32 development snapshot with `just upgrade-emacs`.
- Build a release tag with a command such as `just upgrade-emacs emacs-31.1`.
- Switch back to an existing build by passing its actual directory,
  for example `just upgrade-emacs ~/.local/opt/emacs-31.1`.

Source builds need Git, Autoconf, Make, Texinfo, a C compiler and development
headers for GTK 3, GnuTLS, tree-sitter and libgccjit. SQLite and SVG support
are useful for Workbench. Set custom compiler and pkg-config paths in
`~/.config/emacs-workbench/build-env.sh`. The build sources this Bash file
only during compilation.

The upgrade runs `just test-all`, syncs Doom and checks vterm before
switching `emacs` and `emacsclient` together in `~/.local/bin`. Put that
directory first on `PATH`. Existing daemons keep their running version
until you restart them.
