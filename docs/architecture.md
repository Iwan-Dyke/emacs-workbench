# Workbench module boundaries

`doom/config.el` composes the system, reusable tools, workflows and keymaps
in that order. A tool has no direct call into a workflow. Add a callback
or a hook at the point of composition when a shared mechanism needs a
policy. Prefer a plain function or a buffer-local value when there is
only one owner.

Core detects the daemon profile. The configuration then registers the
workspaces, applies the profile and local settings, and loads the hosts.
Keep a host's commands out of modules it calls. Pass a command to a
renderer, return an action from a hit test, or subscribe to a provider's
completion hook. Give each outstanding request an owner and check it again
before publishing. A replacement buffer can have the same name.

For a required helper, use `require` with the provider's relative path
resolved from `macroexp-file-name`. This lets a file compile and load in
isolation. Keep optional renderers behind autoloads. A `declare-function`
describes a call to the compiler without loading its implementation.

## Who owns what

| Concern | Owner | Boundary |
| --- | --- | --- |
| Workspace catalogue | `system/workspace-registry.el` | Stable IDs, Doom names, keys, profiles, callbacks and lightweight status. No session creation. |
| Session lifecycle | `workflows/session.el` | Resolve the live perspective, launch once, roll back failures and dispatch owner cleanup. |
| Presentation | `system/interface.el`, `themes/`, `tools/display.el` | The picker loads one theme per daemon. Check `workbench-view-graphics-p` for optional graphics and `workbench-canvas-available-p` for Canvas. Use physical frame capabilities for geometry. Repaint from cache without changing view preferences. |
| Display sizing | `system/monitor.el` | Each graphical editor frame owns its baseline font. One timer coalesces display changes per daemon. On multi-monitor PGTK connections it also checks for silent moves. Consumers use `workbench-frame-font-change-functions` to reflow cached views even when pixel dimensions are unchanged. |
| Home | `workflows/home.el`, `workflows/home-canvas.el` | One buffer per frame, a shared keyboard and click path and a native text fallback. The painter receives data and callbacks. |
| Shortcuts | `system/keybindings.el`, `system/key-hints.el` | Global routes and short which-key menus. Local views install a key table for Emacs and Evil through `workbench-view-bind-keys` in `tools/display.el`. |
| Command discovery | `system/action-search.el`, `system/action-catalogue.el`, `system/action-screens.el` | Search names, synonyms and live shortcuts. Check active bindings, including remaps, before listing a command and again before running it in the same pane. |
| One response from a child process | `tools/async-eval.el` | Keyed cancellation, input, byte limit, deadline, output and cleanup. Use `:started` to register the owner before sending input and `:private t` for private replies. Adapters decode their own schemas. |
| Small local state | `tools/profile-state.el` | Profile path, bounded literal bytes, cooperative writer lock and same-directory atomic replacement. Callers validate the complete document. |
| Return location | `tools/workspace-navigation.el` | Each frame records destinations and origins. Session notifies it on rename or deletion and supplies the Home command. |
| Web | `tools/web.el`, `workflows/web-workspace.el` | The tool validates explicit input and checks profile consent before calling the display function. The workspace supplies Home, Close and Return to `web-browser.el` when attaching a page. A page belongs to one profile. Only the current request for the displayed EWW history entry may replace the document. |
| Local project context | `workflows/project-context.el` | Local checkout and editor eligibility. `tools/editor-context.el` reads an editor. `ai-context.el` alone handles agent consent. |
| Files and projects | `tools/files.el`, `workflows/coding.el` | Files resolves the selected path. Coding owns workspace creation. `files-session.el` restores the listing in its client frame. |
| Local Git snapshot | `workflows/repos-cache.el` | The owning generation publishes a scan or status result. Repos and visible Resume buffers receive notifications. A failed scan stays stale until successful discovery. |
| Repository totals | `workflows/repos-data.el`, `workflows/repos-render.el` | The view owns its filter, search, sort and buffer-local measurement. Each dashboard supplies its own actions. Cards count all name matches. The text heading counts visible rows. Bulk pull always checks the full snapshot and rechecks each checkout before pulling. |
| Remote Git scheduling | `workflows/repos-queue.el` | A paced queue enforces the minimum start interval, cooldown and pull policy. Stopping a batch lets active pulls finish. Progress belongs to the original buffer, even when a new dashboard opens. |
| Shared rendering | `tools/display.el`, `tools/canvas-*.el`, `workflows/dashboard-canvas.el` | Window recovery, logical coordinates, pixel scaling, theme colours, stable row identity and resize handling. Workflows choose labels and commands. |

### Session ownership

The registration hook rebuilds the inherited `SPC w` letters when the
catalogue changes. It reads only definitions. User bindings remain in the
child map. The [workspace picker](keybindings.md#workspaces-projects-and-tools)
also lists keyless tools and open tabs. Both routes use the same activation
as Home. See [ADR 0089](../design_decisions/0089-group-shortcuts-by-intent.md).

Home reads the [registration contract](home.md#register-a-workspace) and
the open Doom perspectives. The registry reserves names before the first
project can claim them. Renames update return routes, directory identity and
the live name. Only the daemon's permitted destinations are listed. Activation
creates a missing perspective before invoking the registered launcher.
Returning to an existing one uses the stored window configuration. Owners
such as Files and KNOT handle their existing per-frame restoration hooks.

The close path asks the owner to retire services via `persp-before-kill-functions`,
after pending-write guards. User buffers stay live. A frame being destroyed
releases its Home buffer and its own view state. This differs from explicitly
closing the workspace for the daemon. See [ADR 0087](../design_decisions/0087-open-workspaces-from-home.md).

On activation, `session.el` removes dead buffer keys from older versions
of persp-mode's strong property cache. Weak caches, live drafts and
non-buffer keys are left alone. Org owns indentation across notes. Its
last completion retires the idle agent only when the queue is empty.
When a popup closes, `tools/popup.el` restores its frame's layout and
prefers a file, code or text editor among the eligible windows.

### Local state

Resolve a fixed name with `workbench-state-file`. Enclose a read, validation
and write in `workbench-state-call-with-lock`. Never hold the lock across
a prompt or async operation. Files must be regular, local, below 1 MiB and
outside linked profile paths. New directories use private permissions.
Writes stage beside the destination with mode `0600`, then rename on
success. This is a cooperative lock. It cannot stop unrelated programs
from changing a file in place.

Delivery validates the revision token and keeps its own backup and
recovery copies. Slides merges folder edits against the latest list.
Resume verifies the selected saved step before deletion. Saving a step
or publishing a Repos scan refreshes visible Resume views. Hidden views
apply pending changes once when their original frame and workspace show
them again. A display error leaves a retry prompt. None of these
formats is used for KNOT revisions. KNOT owns the dataset lock, revision
test and write receipt.

### KNOT

`knot-config.el` resolves profile grants. Loading the command alone
starts no worker. `knot-types.el` supplies records at macro expansion
time, including the setters needed by individually compiled files.
`knot-data.el` owns one monitor and the current snapshot per daemon.
`knot-snapshot.el` validates and assembles a candidate before installation.
`knot-workspace.el` reacts to an accepted model, manages frame attachment,
resize, theme changes and teardown. Desks and buffers belong to frames.
The camera, graph navigation and underlying dataset remain shared.

The entry point loads `knot-workspace.el` only after the grant check.
`knot-commands.el` binds actions to keys and pointer events. A catalogue
search returns its next action after closing the minibuffer and timer, so
clicking Search again does not nest prompts. `knot-tabs.el` arranges the
panes and `knot-context.el` coordinates reading and return.
`knot-questions.el` owns requests and checks replies. `knot-question-view.el`
formats the accepted answer without initiating another query.

`knot-geometry.el` owns the camera for keyboard, pointer and history
navigation. An accepted snapshot retires positions for deleted nodes.
History restores the camera and validates focus against the current model
without rebuilding the position index. Motion callbacks check their timer
identity before touching the next gesture. `knot-canvas.el` draws
points, relationship paths and labels. `knot-live.el` streams solver frames
and hands final cleanup back to the motion controller. `knot-panels.el`
builds the library and inspector with the controls from `knot-widgets.el`.
Buttons carry an action for the controller to dispatch. `knot-ui.el` looks up
existing buffers without creating them. It records a successful paint only
after the panel's atomic text change completes. A drawing failure keeps its
previous text and exposes a retry with `r`. The verified model survives. A
text transaction cannot roll back unrelated Canvas pixels.

`tools/knot_bridge.py` builds the node, source, relationship and index
projection from [KNOT's editor contract](../design_decisions/0084-version-the-knot-editor-boundary.md).
`tools/knot_questions.cjs` formats choices and delegates queries to the
packaged engine. `knot-reader.el` ties a
fileless reader's undo history to the accepted save. `knot-slides.el`
is the explicit saved-revision adapter.

### Work Agenda

The existing Agenda registration keeps Org Today available. With a local
work grant it loads `agenda.el`, which owns selection, pending operations
and the last verified list. `agenda-data.el` sends a private request to
the KNOT bridge. `tools/knot_agenda.py` resolves marked notes from a fresh
KNOT snapshot and limits writes to one revision-checked checklist.
`agenda-model.el` supplies the list and decision rules. `agenda-canvas.el`
and `agenda-text.el` receive data and a command callback. Neither renderer
can start a reader. See [ADR 0088](../design_decisions/0088-ground-work-agenda-in-knot.md).

### Slides

`slides.el` connects the workspace, library and viewer. `slides-library.el`
owns the asynchronous scan, its revision and its cancellation token.
`tools/slide_library.py` walks configured folders, returning deck metadata
and opaque revision keys for reusable text format checks.
`slides-library-watch.el` coalesces filesystem events and schedules a
fallback scan while visible. It has no dependency on the viewer. See [ADR
0090](../design_decisions/0090-refresh-the-local-slide-library.md).

The Org and Markdown readers share `slides-content.el`. They can run
without loading the presentation renderer. `slides-markdown.el` checks
visibility, speaker notes and code fences. `slides-markdown-page.el` reads
the resulting public slide, resolves local artwork and records omissions.
Unsupported content on one page can leave the rest of the deck usable.

`slides-import.el` owns the private staging directory, active job, revision
checks, cancellation, page rasters and cleanup shared by all layout readers.
`slides-powerpoint.el` and `tools/slide_powerpoint.py` read ordered Office
pages and gate LibreOffice conversion. `tools/slide_pictures.py` checks
picture geometry and size before copying a named asset.
`slides-original.el` pairs public outlines with exports. `tools/slide_render.py`
validates a PDF or a complete PNG set. Only a separate one-use approval
can invoke the installed Slidev CLI. The scan worker checks the selected
PNG folder's metadata for in-place replacements. No scan runs a renderer.
See [ADR 0093](../design_decisions/0093-prefer-saved-slide-layouts.md).

`slides-viewer.el` owns deck state, window measurements and navigation.
A ready raster is painted in the current pass. Only deferred completion
asks the viewer to paint again. The lazy `slides-stage.el` fits images and
Canvas pages to that geometry. It releases native picture cells when a
page leaves the screen. `slides-typeset.el` supplies common text measurement,
wrapping and colours for captions, native layouts and charts.
`slides-library-preview.el` subscribes to that viewer's buffer-local
render hook while paired. A standalone viewer needs no library.

`slides-library-tree.el` owns filters, sorted rows and the visible outline.
Changing the sort invalidates the folder index. `slides-library-view.el`
owns layout and selection and passes the current width and page positions
to `slides-thumbnails.el`. Resetting the outline drops those positions and
releases the preview cache. Only a verified PDF supplies thumbnails.

`slides-export.el` stages native PNGs. The viewer supplies a check for
the original buffer, deck and preview permission. The exporter runs it
before rendering and again before publication. The ordinary deck and
temporary [KNOT preview](slides.md#saved-knot-notes) have different
buffers and lifetimes.

### PACE

`command-centre.el` installs the dashboard mode and connects the board
keymap to Delivery. `command-centre-session.el` owns the dashboard
snapshot, refresh token and periodic timer. Killing the buffer or changing
its major mode releases that ownership. `command-centre-refresh.el`
coordinates both blocking and asynchronous reads. A superseded response
cannot replace a newer dashboard. Both the dashboard and the standalone
Jira timer use `workbench-jira-refresh-consumer` to bind replies
to the daemon profile, project, user and team. The check runs before the
shared cache and its Org export hook. Request numbers still determine which
fields can supersede an earlier result.

`workbench-jira-worker-form` loads the Jira adapter in a clean child.
Use `workbench-jira-queue-settings` for personal queues. The board adds its
team filter, statuses and stale threshold. Only the individual dashboard
loads the repository scanner. A ticket read needs the issue key and field
and heading mappings. The team roster and display settings stay in Emacs.

`delivery-data.el` passes a page reader to `delivery-stories.el`.
A partial window keeps verified
children without claiming completeness. `delivery-facts.el` normalises
issue evidence and ages. `delivery-ownership.el` indexes direct plans,
Features, parents and verified home accounts once. `delivery-tasks.el`
and `delivery-report.el` use the same evidence with different admission
rules. An account alone cannot import a Task from an unrelated Feature.
`delivery-model.el` groups assignments and planning claims once per
snapshot. `delivery-report.el` uses one fallback index for completion
dates. An explicit resolution timestamp takes precedence over a day
query, then verified account history, then a seven-day query. These
indexes expire with the projection and never outlive a refresh.

`delivery-api.el` scopes history and assigned-work searches to one
project and up to 30 exact Jira account IDs. A full page of 100 issues
without final-page confirmation is incomplete. History marks the limit.
Assigned work reports incomplete data. When Cloud access is unconfigured,
the legacy CLI can supply a missing ID through an exact single-account
query. A contradictory ID, project or category invalidates the result.
Permission failures and rate limits never trigger a CLI retry.

`delivery-session.el` publishes the displayed model and owns plan and
evidence reads. `delivery-selection.el` keeps the current projection,
selection, visible ticket order, pinned branches, week disclosure and
scroll offsets in the buffer. Keyboard, wheel, click and native point
motion share this selection. Refresh reconciles by workflow and ticket
identity so a missing Story cannot redirect an action to the next one.
Canvas hit tests return data. `delivery-input.el` translates keys,
gestures and clicks into controller commands.
`delivery-labels.el` formats evidence, capacity and unknown states for both views.
`delivery-text-core.el` provides shared rows to the text, ticket, list and People views.
`delivery-header.el` measures ticket text before allocating a Canvas image.
It shares Feature progress drawing with `delivery-paint.el`.
`command-centre-surface.el` shares board and overview display operations.
See [delivery rules](delivery.md) for metric definitions.

### Resume and local Feature links

`project-links.el` declares settings. `doom/config.el` registers the lazy
commands so the settings module never needs either consumer.
`links-resume.el` and `links-feature.el` each supply a model and refresh
function to `links-view.el`. `links-panel.el` redraws a snapshot without
reading documents. `links-location.el` checks a destination both before
switching workspaces and after visiting. `trace-view.el` keeps the displayed
rows, watched buffers and selection together. A loading notice preserves the
retry location. A failure clears obsolete results and watches. `trace.el`
supplies a navigation callback that rechecks path, buffer and window
ownership at the last moment. See [setup and shortcuts](project-links.md).

### Local code maps

Trace and the Chiasmus popup share `trace-source.el` for checked paths,
private subprocesses, cancellation and verified jumps. `tools/chiasmus/graph.mjs`
resolves edges once per language family. The explorer adds bounded
dispatch alternatives, parser spans and saved source hashes. `chiasmus-evidence.el`
indexes distinct definition pairs, grouping by file, folder and kind.
Each snapshot owns its grouped evidence. Filters reuse those groups and
rank both directions by the visible counts. Adding or clearing observed
calls creates a new snapshot. Canvas and terminal views share flow labels.
`chiasmus-model.el` builds the shared navigation and impact pages. Each
page carries its return level. Refresh resolves the saved selection and
inspected link together before drawing. A saved card and a pinned flow
both need a matching file, kind and name. The line disambiguates repeated
names. Only an editor cursor can select a definition by its span alone.
If a definition disappears, the map steps back to its surviving parent.
The impact walk is reused while the target stays the same.

Data Flow uses the existing checked source reader and the same page layout.
`tools/chiasmus/lineage/queries.py` resolves SQL scopes. `frames.py` tracks
Python bindings per file and `read.py` joins saved outputs to inputs.
`chiasmus-data.el` checks column ownership and projects routes from stable
anchors. Evidence changes rebuild route membership, peers and downstream
counts without modifying the parent page. Local counts use the same
membership rule for code and data. The popup keeps the requested scan
mode while waiting or retrying. Loaded pages determine navigation and
available evidence in both renderers.

`chiasmus-file.el` lays out one file from the existing definition IDs
and directed pairs. Two iterative passes group strongly connected
components, then place callers to the left of their dependencies. The
layout uses all evidence so filtering keeps each card in place. Focus
and endpoint jumps walk the filtered edges in each direction separately.
The local view counts external links separately and delegates cross-file
expansion to the existing pinned flow.

`chiasmus-flow.el` builds an expandable projection of the same graph.
Each occurrence of a definition has a parent and an incoming or outgoing
edge. A shared callee can open independently on two branches. A call back
to an ancestor links to that occurrence and stops expansion. Endpoint
search runs a breadth-first walk in each direction from the pinned start.
It never changes direction at a common caller. Isolating the selected path
changes the visible rows without losing the open tree. Refresh resolves
the start against the new snapshot and replays only surviving edges.

`chiasmus.el` owns the popup per frame and workspace, selection, scan scope
and the expanded reader position. `chiasmus-source.el` checks the saved
bytes for previews, jumps and observations. Only the visible slice goes to
the renderer. The graph and navigation history retain no source text.
Refresh replaces the snapshot and resolves saved
locations again. `chiasmus-layout.el` places every mapped node and routes
links in logical coordinates. Each level keeps a layout and camera in
`chiasmus-viewport.el`. Both renderers navigate the same stable map coordinates.
The viewport coalesces mouse movement on a card and cancels pending work
on redraw or close. Hover never writes the selected graph node.
Link inspection temporarily frames both endpoints.
Canvas can combine overlapping background strokes in that layout while
the model retains every directed relationship.

`chiasmus-view.el` fits the interface to the frame font and window,
independently of the per-level diagram zoom. It dispatches the same page
to `chiasmus-map.el` for the Canvas overview, `chiasmus-file-canvas.el` for
the local flow, `chiasmus-flow-canvas.el` for the two-sided tree and
numbered path, or `chiasmus-text.el` for terminal cells. `chiasmus-canvas.el`
paints shared controls and the existing definition, function and impact
views. The renderers cannot start a query or visit a file. See
[graph navigation](code-maps.md#explore-with-chiasmus).

The [evidence boundary](../design_decisions/0091-separate-code-map-evidence.md)
keeps execution out of the scanner. `chiasmus-observe.el` checks loaded Lisp
sources, limits advice to one requested action and validates explicit JSON
imports. A fresh scan replaces the entire snapshot. Neither the controller
nor the scanner runs a Python project. `workbench observe` is a separate
user-invoked command for trusted Python scripts.

## Reproduce the boundary checks

```sh
just test-architecture
out=$(mktemp -d)
python3 -I test/architecture/map.py "$out"
python3 -I test/architecture/boundaries.py "$out"
```

The map reads Lisp forms without starting Doom. `modules.csv` lists
files and groups of mutually reachable modules. Each nonempty group ID
applies within its own column. The three columns cover successively more
dependencies.

| Column | Edges included |
| --- | --- |
| `cycle_group` | Direct calls across module files |
| `control_cycle_group` | Direct calls plus callbacks, loads, deferred registrations, hook publications and subscriptions, and writes to another module's state |
| `reference_cycle_group` | All of the above plus reads of named variables and record slots |

One group can include several overlapping loops. The guard reports each
distinct group once, at the first layer where it appears. Follow the
caller and target columns in the evidence files to locate the return path.
The composition file `doom/config.el` is inventoried separately and is
outside these module groups.

`edges.csv` counts cross-file calls. `calls.csv` gives the caller and the
start line of its definition. `definitions.csv` lists size and distinct
direct callers.

`owners.csv` records initialized variables and struct slots. A bare
`defvar` in a consumer declares an existing variable. `state.csv` records
references, recognized writes, subscriptions and publications. A reference
can be the target of a write. `callbacks.csv` includes named function
references and common quoted callbacks, including wiring in `doom/config.el`.
`loads.csv` follows literal relative `load!` paths and named Workbench
`require` dependencies to their providers. It resolves `autoload` by
command definition and `with-eval-after-load` by feature. These include
conditional registrations. They do not prove that the provider ran at startup.

The guard rejects duplicate owners, upward tool dependencies, extra
publishers, unauthorized critical writers and multi-file cycles in any of the
three columns. Transitive layer checks include callbacks and loads. Canvas
Draw and PNG export must work without loading the display lifecycle. Runtime
aliases, computed paths, generated code, mutation through a local binding and
callbacks selected from data can escape this inventory. Use [behaviour
tests](testing-strategy.md) to check those paths.

For an independent view with [Chiasmus](code-maps.md), run `just setup-trace`
once and then `just test-trace`. The following commands write local graph
data to the same temporary directory.

```sh
bin/workbench trace --explore > "$out/checkout.json"
(cd doom/modules && ../../bin/workbench trace --explore) > "$out/modules.json"
```

Use the module scope for Lisp comparisons. In each graph, `edges` indexes
`nodes`, whose first element indexes `scope`. Ignore same-file pairs when
checking file cycles. Keep `possible` separate. Inspect both definitions
before acting on a match. A method such as `dict.update` can look like
a call to a local function named `update`.

The strict compiler runs one batch process per module using the test
helper. This catches missing declarations and macros before a combined
load can mask them. `just test` also verifies declared sources.
Use `just test-isolated` to catch test files that rely on earlier stubs.
