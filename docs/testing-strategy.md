# Testing strategy

Test workbench logic against real source, without copying functions into tests.
Use a full Doom installation for integration seams that batch stubs cannot prove.
Do not weaken assertions to accommodate a regression.

## Release gate

[Workbench / Source and adapters](../.github/workflows/checks.yml) runs for
pull requests, merge groups and pushes to `main`. Select **Source and adapters**
as a required status check in repository settings. The workflow checks out
the GitHub event SHA, including the merge result for a pull request. It uses
read-only permissions, no saved Git credentials and separate checkouts.
`just ci` checks both revisions before and after testing. Dirty sources,
untracked tests and compiled Lisp in the source tree fail the gate.

For local reproduction, use clean disposable checkouts of Workbench and
[KNOT](https://github.com/Iwan-Dyke/knot) side by side. Use the KNOT revision
in [the pin](../test/knot/revision), a locked, non-editable installation and
the same Linux tools as the workflow. Run the following in Workbench.

```bash
export WORKBENCH_KNOT_CHECKOUT="$(cd ../knot && pwd)"
test "$(git -C "$WORKBENCH_KNOT_CHECKOUT" rev-parse HEAD)" = "$(cat test/knot/revision)"
uv sync --directory "$WORKBENCH_KNOT_CHECKOUT" --python 3.12.14 --locked --no-dev --no-editable
uv venv --python 3.12.14 ../runtime
uv pip sync --python ../runtime/bin/python --only-binary :all: test/ci/mcp.txt
export PATH="$(cd ../runtime/bin && pwd):$PATH"
just setup-trace
just setup-data-flow
just ci
```

The workflow pins the Debian 13 image, Node, Python, uv, action revisions
and Jira CLI archive checksum. Debian security updates can move within the
release. The batch job checks Emacs 30.1 with its Lisp sources, ShellCheck,
syntax of tracked Python and JavaScript, ERT together and in isolation,
strict compilation, boundaries, the disposable daemon, the editor SDK,
Jira CLI 1.7.0 against loopback, the KNOT pipes and the locked Chiasmus
graph, grammar, MCP adapter and Python/SQL Data Flow reader. Use `just test-knot` with
`WORKBENCH_KNOT_PYTHON` set for an individual contract run.

Before releasing rendering or lifecycle changes, use the same clean SHA in a
synced Emacs 32 Doom environment. Run `just test-graphical` and the
[KNOT suites](knot.md#verification) separately. Record the Doom and Emacs
revisions, enabled optional dependencies and skips. The graphical, pointer,
benchmark and 127-checkout rehearsals stay out of the ordinary gate.

## Unit tests

Run the shell, Python 3 launcher and ERT tests with `just test`. Run each
unit file in a fresh Emacs process with `just test-isolated` to catch hidden
dependencies on load order. Both recipes discover `test/unit/test-*.el`.
The combined run loads every matching file in sorted order.

To focus on one file, load the shared helper first.

```bash
emacs -Q --batch -L test -l ert -l test-helper \
  -l test/unit/test-jira.el -f ert-run-tests-batch-and-exit
```

Tests live in `test/unit/` and load real modules via `test/test-helper.el`.
Coverage includes parsers, cache semantics, workspace naming, popup state,
process callbacks, timer ownership, dashboard data, and keybinding declarations.
Temporary local Git fixtures can validate filesystem workflows without network
access. Stub the network/process boundary when testing external service data.

The helper sets temporary home, XDG and Emacs directories. It loads core
with a copy of the tracked personal profile, excluding private local settings
and secrets. Its `load!` resolves sibling modules relative to the loading file.
Required libraries fail loudly unless explicitly stubbed. The `after!` stub
runs eagerly, so check actual package loading and hook order in Doom.

Bind caches, refresh hooks, timers, and profile overrides within tests. Use
`unwind-protect` to clean up buffers/processes/timers and temporary files. A
fetch-order test must not invoke an unrelated consumer that writes `~/org`.
Do not run the installer to provision unit tests.

When fixing a bug, first demonstrate a failing assertion against the old source,
then verify the focused case and the full recipe. Keep expected failures
and skips visible. For example, Emacs 30 lacks `dired--ls-error-buffer`.
The Dired retry regression runs on 31 and 32. See the
[review](workbench-review.md) for version-specific results.

The installer tests restrict package managers to disposable fixtures.
The async tests send a large multilingual form through a real batch child.
They also replace a request during transmission, force a write failure and
check that a timeout delivers once and removes the process and buffer.

## Large repository rehearsal

`just test-repos-bulk` creates 127 disposable clones and an incoming
commit, scans, fetches and fast-forwards them at the default interval.
It verifies the gap between all 254 Git launches, post-pull hooks and
the final status. Git permits only the local file protocol. Allow about
13 minutes. The regular unit suite uses a simulated clock to check early
timers, sleep, scope, refusal, cooldown, cancellation and changed checkouts.

## Live editor context

`test/test-context.py` checks both named sockets through a stub client,
including failure paths, Unicode text, directory handling and environment
isolation. The ERT tests in `test/unit/test-ai-context.el` verify access,
selection, window scope, exclusions, diagnostics and revocation.

The [optional SDK](ai-context.md#connect-a-local-agent-with-mcp) has a
separate test. Run it from the repository root after setup.

```bash
PATH="$HOME/.local/share/emacs-workbench/mcp/bin:$PATH" just test-mcp
```

This uses a real SDK client and stdio server with a fixture editor response.
It verifies discovery, input rejection and live revocation in one connection.
The graphical suites use Python 3 and the production launcher with requests
redirected to the private test daemon. They exercise independent previews,
Evil selection, cached Flycheck diagnostics and frame ownership. The same
launcher assertion runs with the editor focused and with the agent focused.
The suites never register a tool in a real agent account.

The lifecycle tests cover the handler logic, registration on both hooks
and actual teardown in Doom. Calling a handler directly will still work
if its hook is removed. See the [change impact exercise](code-maps.md)
for the failures these checks caught.

## Local feature tracing

`just test` includes the Trace workflow with a deterministic graph response.
It checks input selection, project boundaries, button navigation, cancellation,
moving lines in unsaved buffers and optional sharing. The process suite also
checks error output, explicit cancellation and oversized responses.

For the [optional Chiasmus integration](code-maps.md), run `just setup-trace`
and `just test-trace`. Node tests use local Git fixtures and the actual
`workbench trace` launcher. They include ambiguous definitions, cycles,
unreachable entries, leader keys, hooks, exclusions and multi-file examples
in Emacs Lisp, Python, Go and TypeScript/JavaScript. They also check
Go module boundaries and unrelated symbols in different languages. An MCP client starts
`workbench chiasmus` over stdio and queries a disposable Lisp project.

When Chiasmus is installed, both graphical profiles run the real trace on a
local clone, choose an entry, preview, jump, open Magit and check the original
terminal process. They refresh a result below the fold, copy a review and
trace a test. Without the dependency, the same shortcut must open setup guidance and
close cleanly. The two-client suite checks independent views in one workspace.
No graphical test installs Node dependencies or changes a user's agent settings.

The popup tests exercise pan, fit, zoom, link inspection, a concrete
caller and target, file navigation, the original source shortcut and
resuming in the same split layout. The graphical walk also checks wheel,
drag and click events on the rendered image. With Chiasmus installed,
a synced Doom and util-linux `script`, run the keyboard walk in a real
terminal without a display.

```bash
just test-behaviour personal chiasmus-text
just test-behaviour work chiasmus-text
```

Both use a disposable profile and local Git clone. The terminal walk also
switches from a single language family to a project scan before visiting
a candidate test. Batch tests in `test/unit/test-chiasmus.el` cover narrow
views, isolated files, cycles, opposite links, zoom geometry, visible choices,
scope checks and invalidation after refresh. Both walks run a synthetic
Elisp command and import a local Python run. They check all three evidence
types, inspect multiple examples, clear observations and refresh. Graphical
tests click the Canvas legend. `test-chiasmus-evidence.el` tests pair
identity, mixed links, monochrome line patterns and first-hop impact.
`tools/chiasmus/checks.mjs` includes a same-size Python edit with a stale
bytecode cache and validates the new call. `test-chiasmus-observe.el`
checks advice cleanup on quit and error, scope changes, byte code, saved
file integrity, ambiguous endpoints and invalid reports.

## Doom behaviour tests

```bash
just test-daemon
just test-behaviour work home
just test-behaviour personal home
just test-behaviour work
just test-behaviour work delivery
just test-behaviour personal
just test-behaviour personal files-frames
just test-graphical
just test-all
```

`just test-all` runs `just test`, `just test-isolated`, `just test-architecture`,
`just test-daemon` and six graphical suites. Each `home` suite monitors
the cold start before opening anything. It then checks individual
launches, generated buffers, timers, terminal lifetimes, stopping a
synthetic worker, retrying a failed launch through the finder, keeping
edits, clicking a dynamically registered tool and reconnecting after the
last client disconnects. The two-client suite checks explicit startup
order, separate Home buffers, selection and rejection of cross-frame closes.
It moves two real Doom clients between synthetic monitor assignments,
checking their font sizes, Home zoom, frame geometry and selection without
requiring physical displays. `test-monitor.el` covers display density,
desktop scaling, unavailable physical dimensions, repeated moves, local
overrides and the PGTK timer lifetime.

For a longer check, run `just test-behaviour work endurance` and
`just test-behaviour personal endurance` on a graphical display. Each
disposable daemon repeats the eight Home launch, resume and close journeys
12 times. Weak keys check that closed views' private Canvas images become
collectible. The test also checks that no async job remains, indentation
agents do not accumulate and dead perspective keys disappear on the next
round. It reports heap and resident memory for comparison on the same
machine. Allocator behaviour and initial package loading vary, so pass or
fail depends on resource ownership rather than a memory threshold.

The graphical checks exercise the profile home and workspace order,
weeknote return, the visible Treemacs root, project and Repos controls,
Canvas zoom and text fallback. Delivery tests exercise the weekly fold
using synthetic Jira data, including an old ticket edited today.
The Home suite opens Slides before any idle resize and checks that moving
to page two reuses the first image. The popup test drives `C-t` twice
from a tool next to an editor, then checks both panes and the editor's
saved point. A single window would exercise only the fallback.

The interface suite inspects Doom's live short menus in Normal and Insert
mode. Each advertised command in a project file must be searchable under
its effective key. It checks search results for plain language, key
spellings and case, then drives the real prompt with keyboard input.
The Home journeys verify the workspace letters in the tools themselves,
including an assistant terminal. The KNOT journeys use a separate fixture
for authorised Work Agenda and knowledge navigation.

Both profiles check that Web starts on its local page and returns to the
profile home. Synthetic EWW responses exercise search, following a link,
returning to the editor, resuming without another request, and typing
an address. A two-client check keeps pages and return paths separate.
No public search service or live work account is used.

The [optional KNOT suites](knot.md#verification) add real mouse and
keyboard journeys for Library, Canvas, Questions, pinned evidence and note
editing, plus terminal checks and benchmarks. Use the separate KNOT Python
environment. The pointer suite uses a private Xvfb display and Node.

The daemon suite uses a private local socket and a temporary home. It exercises
real stop and restart checks with a disposable draft and a suspended test
server. It needs Unix sockets and signals but no Doom or graphical display.

`test/run-behaviour-tests.sh` starts a private daemon and checks it through
emacsclient. It needs a synced Doom installation, Emacs/emacsclient, Git,
rsync, timeout and a graphical display. A matching compiled vterm module
can be staged using `WORKBENCH_TEST_VTERM_MODULE`. When Pandoc is available
the suite renders a themed HTML document in memory.

Both general profile suites create synthetic PowerPoints in two folders,
search and open one with Evil keys, verify visible slide order, resume the
last page and return to the original editor. Python 3.8+ is sufficient for
that path. With LibreOffice and Poppler available, they also check actual
PNG display, a click inside a thumbnail, compact rows in both panes,
page reuse and preview cleanup. Both profiles also add a nested folder
after the first scan. They verify automatic mixed-format discovery,
an edit that moves the current slide, rename, deletion, catching up after
Home and closing with no scan left running. Run the scanner and reader
tests alone with `python3 -IS test/test-slide-library.py`.

The [delivery](delivery.md) suite opens a seeded six-person plan in a real
work frame. Synthetic Jira CLI and curl commands record request kinds
and reject unexpected operations. Checks cover card fit, the text tree,
full ticket inspection, related issue navigation, paginated comments,
person searches, duplicates, local linking, permission failures, the
separate Backlog, support and home moves, a deliberate local start, failures,
the Org boundary, reopening the plan after a daemon restart and creating a
workflow from an empty plan. The interactive
`just demo-delivery` recipe opens the same fixture. Close that frame to
discard its private home. Both commands also require Python 3.

With the upstream `jira` executable on PATH, `just test-delivery-cli` checks
the installed client's query ordering, field projection, cache reuse and
on-demand original against synthetic responses from a loopback HTTP server.
It uses a temporary home, a separate CLI config and no real Jira credentials.
This optional check exercises the client. Jira permissions and server-side
JQL evaluation still depend on the site's configuration.

On graphical Emacs 32, the general work suite opens the reference board with
the bundled fonts and a local Jira CLI fixture. It checks quoted CSV, counts,
Evil bindings, finding an issue beyond the fifth card, and opening tickets by
keyboard and pixel position. It intercepts the open command. It also exercises
zoom keys, simulated pinch events, the footer buttons and the bottom-right
card after a high-density refresh. On Emacs without Canvas the same suite
checks that the Team Lead text fallback keeps its own bindings.

The Canvas ERT tests compare clean and incremental repaints at each zoom
step. They simulate Retina and check the actual backing dimensions because
`image-size` can still report the desired size on a clipped NS image.
For a hardware check, open the board on a Retina Mac, press `0`, and verify
that the Done column and footer fit. Pinch, click `[-]`, resize the window
and check that the highlighted ticket stays visible.

With SVG support, the graphical checks exercise theme recolouring, separate
scroll positions and a tall image. On a build without SVG, they check the
text dashboard's theme switch, ticket selections and long commit list.
Use a build with librsvg for the image assertions.

The runner copies Doom and its packages, stages tracked profile defaults,
sets up fake CLI tools and a local Git remote, and cleans up after each run.
It checks terminal launch directories and sizes, a constrained editor split,
an unlocked file tree, and unrelated buffers with reserved names. It also
checks Jira export with a second Emacs holding the file lock, Org-roam,
compact and scrollable dashboards, a local fast-forward and the stale
project warning. The Mermaid check runs the installed Org and ob-mermaid
code and intercepts the command sent to `mmdc`. It needs no browser or
live diagram service.

The `files-frames` suite gives two clients different folders and selections.
It changes focus during a Dirvish update, removes a remembered folder and
restores distinct popup layouts in a shared workspace. It then closes
the smaller client to check that the remaining Repos table expands.
Use a fresh daemon for that suite. Live services, private settings and
host-specific keyboard behaviour need separate checks. When adding a
command through emacsclient, switch to the window buffer if the command
relies on its directory or point.

## Shell and compilation checks

```bash
just check
just test-architecture
```

The first command runs shell syntax checks, shellcheck when installed,
and read-only doctor. The graphical launcher sources the helpers under
`test/behaviour/`. Keep fixture setup in `harness.sh` and exercises in
their workflow file.
Doctor checks the host installation and can fail in an unprovisioned
development container. Report syntax/static checks
separately from doctor, and report when optional shellcheck was unavailable.

`just test-architecture` checks [module boundaries](architecture.md) and
byte-compiles each module in a fresh Emacs with warnings treated as errors.
The unit helper supplies Doom stubs and a temporary compilation directory.
Run graphical checks too for actual Doom macro expansion, hooks and keys.
Use `git diff --check` for whitespace errors.

## Validation boundaries

Do not test third-party implementations merely to duplicate their test suites.
Test the workbench's integration decisions and failure handling. Avoid exact
pixel-layout assertions and real network calls in unit tests. Use deterministic
process/timer events instead of sleeps. Manually assess terminal interaction,
SVG/theme appearance, and navigation on a real workbench when those change.
Measure startup or interactive performance before claiming an improvement.
