# KNOT in Emacs Workbench

Press **`SPC w n`** for a KNOT workspace with three clickable tabs.
They share one verified local snapshot. The tabs belong to KNOT buffers
and leave the rest of Workbench's tabs, perspectives and keys alone.

- **Library** opens first. Filter the note list or browse subjects and
  themes. Click a title to edit, **Graph** to focus the record, or **Ask**
  to see the claims about a subject or citing a note.
- **Graph** shows a one-hop neighbourhood around a well-connected record.
  Move nodes, pan, zoom and inspect individual directed claims. There is
  a text view for terminals and frames without a working Canvas.
- **Questions** opens KNOT's guided query builder. Combine typed conditions,
  trace decisions and inspect evidence. Answers link to the graph and
  the exact passages KNOT used.

Emacs owns the interface. KNOT owns the note history, curation, semantics,
source verification, query rules and optional large-map forces. The Library,
Graph and Questions use local data. Work Agenda offers separate, explicit
[dataset Pull and Push controls](agenda.md#move-between-machines).

## Setup

Install a KNOT release providing both the `knot.text/1` contract and the
`REVIEW_SAFE_WRITES` capability **before** updating Workbench. In the KNOT
checkout use `uv sync --locked`, then check the Python configured for the actual
profile:
`.venv/bin/python -I -c 'from knot.interfaces.text_client import CONTRACT, REVIEW_SAFE_WRITES; print(CONTRACT, REVIEW_SAFE_WRITES)'`.
Older installations stop with a compatibility message before any dataset read or
write. Close KNOT and preserve unsaved drafts before switching installations.
Verify the configured runtime against a disposable joined review history before
using shared datasets. Do not downgrade a reader once joined histories exist;
keep the history intact and recover using a compatible release.

Use an existing synced Workbench checkout with Doom workspaces and Evil.
A graphical Emacs 32 build needs the `canvas` image type and
`canvas-refresh`. No new Emacs package or native module is needed. Org is
built in. Markdown uses Doom's markdown-mode, falling back to text-mode
if that package is unavailable. Use the existing Emacs installation for
text access. The workspace never upgrades Emacs.

**Questions** needs a trusted local Node executable, tested with Node 24.
It imports the JavaScript modules shipped in the configured Python package.
No npm install is needed. If Node is missing, Library, reading, editing and
Graph still work. Small-map motion runs in Emacs. Large-map motion requires
the separate profile option below.

1. Use Python 3.12+ and KNOT's locked environment.
   In the [KNOT checkout](https://github.com/Iwan-Dyke/knot)
   run the following to prepare it and optionally create a disposable example.

   ```sh
   uv sync --locked
   example=$(mktemp -d)
   .venv/bin/python -I scripts/example_data.py "$example"
   printf '%s\n' "$example" "$PWD/.venv/bin/python"
   ```

   This example leaves KNOT's selected dataset alone. For your own notes,
   identify the authorised local root using `knot dataset show`. Do not use
   a code checkout, a parent directory, a URL or a scoped MCP grant as a root.

2. Add the following to the ignored `doom/profiles/local.el` in Workbench.
   Substitute absolute local paths. Both daemons load this file, so keep
   each grant inside its own profile condition.

   ```elisp
   (when (equal workbench/profile "personal")
     (setq workbench-knot-profiles
           '(("personal" "/absolute/dataset" "/absolute/knot/.venv/bin/python"))
           workbench-knot-start-tab 'library
           workbench-knot-live-profiles '(("personal" "/absolute/path/to/node"))))
   ```

   Press `n` on [Home](home.md) or `SPC w n` to open KNOT. Home checks only
   whether the profile has a grant. It does not open a dataset. Choose `'graph` or
   `'questions` for a different initial tab. The last tab is remembered per
   frame while the workspace is open. Omit `workbench-knot-live-profiles` to
   disable large-map forces. Questions uses `workbench-knot-node-program`,
   the active profile's Node entry or `node` on Emacs's executable search
   path, in that order. Use an absolute executable path for an override.

   For personal startup only, set `workbench-knot-startup` to `t`. If you
   use an explicit [startup list](profiles.md#startup-order), include `knot`
   as well. Home remains selected. Work gets no access by default. To grant work
   access, separately configure a `"work"` condition and a `"work"` entry
   for an authorised root. Startup remains personal only. The entry gives
   this local Emacs process access to the **full** Library and ordinary
   note writes. Do not share a daemon with someone who lacks that access.
   The bridge ignores ambient dataset selection. A work grant also enables
   [Work Agenda](agenda.md) on the existing Agenda tile. It shows reviewed
   notebook actions and explicit source-backed KNOT tasks.

3. Save work in the affected daemon, then use `workbench restart personal`
   and `workbench personal`. A new daemon reads the edited configuration.
   Open with `SPC w n` or `M-x workbench/open-knot`. Close KNOT before
   changing the dataset. No service, MCP change or external renderer is needed.

## Try the community garden

1. Open **All notes** and click **Search**. Type `collection system`.
   Open **Community garden plan** directly from the live results. The
   Markdown buffer shows the current body. On wide windows, select
   **Earlier revision** in Note details to read the older text. **Back**
   returns to the same note, then the same search. Choose **Clear**.
   Browse **Projects** or choose a subject to find its associated notes.
2. Switch to **Graph**. Drag the background to pan or a marker to reposition
   it. On release its neighbours settle around the new pin unless paused.
   Use the wheel over the map to zoom around the pointer. Pinch uses the
   graphical backend's native Emacs gesture events. Try **Fit**, **Centre**,
   **More**, **Less**, **Overview**, **List** or **Motion** on the toolbar.
   Double-click a note to read it or an entity to focus and inspect it.
   Hover over a marker or line to identify it in the mode line. Click
   **All links** to cycle through claims, navigation, then both. This
   changes the drawing only. Nodes and the camera stay in place. A selected
   edge is cleared if you choose a layer that hides it.
3. Click a line or a verb between **Community garden project** and
   **Water conservation**. The two routes correspond to separate claims.
   The inspector gives direction, predicate, review, origin, rationale,
   source revision and qualifications. Click **Open pinned passage** and
   observe the highlighted quotation in the earlier read-only text. Click
   **Back** to return. **Edges** lists all connections, including literals
   and relationships that overlap or are outside the drawing budget.
   Use **Next** and **Prev** to page through long lists of records or
   relationships with the mouse. The graph and its camera stay put.
4. In **Questions**, choose **Any Project → depends on → Any Tool**.
   Click **+ Condition**, continue from **Start**, choose
   **Outgoing → relates to** and set the result to **Any Concept**.
   The example returns two complete paths. Click a row to expand the
   rationale, review details and exact quotation in place. **Graph** opens
   the relationship on the map. **Open passage** opens the pinned source.
   **Back** retains the question and the expanded evidence.
5. Click **Shared passages**. One accepted explicit claim and one unreviewed
   inferred claim cite the same passage. Two claims do not establish two
   independent sources. Acceptance records a review decision. It cannot
   establish truth. **Earlier revisions** restricts results to pins to older
   heads. Click **Query builder** to resume your prior conditions.

### Browsing and reading

The Library updates as you type. Every word must match, in any order.
Names, aliases, authors, types, themes and note kinds rank ahead of body
matches. Body excerpts come only from the verified current revision.
An **All notes** search also finds subjects. Other collections limit the
search to their members. Click the row to open it, or choose **Graph**
or **Ask** directly. `RET` keeps a filter and `C-g` restores the previous
query, page and scroll position. Long titles keep their endings so numbered
notes remain distinguishable. **Title** restores title order. **Recent**
orders by last modification, with dates on wide screens. The counts next
to collections describe the full collection. A folder includes notes in
its nested folders, within that theme. **Recently opened** keeps at most
six current notes per frame. Click **Clear list** to forget them. This list
is never written to disk.

At 112 columns and above the note view includes links, claims citing the
note and the latest eight revisions. Click a relationship to inspect it,
a note title to follow it, or a subject to focus it in Graph. Earlier
revisions open only when KNOT included the exact, verified body in the
snapshot. Other versions are marked **Metadata only**. **Full width**
restores ordinary source presentation in the same buffer. **Reading view**
brings back the wider line spacing, heading sizes and margins. There is
no conversion to HTML or change to the underlying text.

### How Questions works

The first condition binds the subject and a result. Up to five further
conditions may start from either endpoint or a later result. Choose incoming
or outgoing relationships, precise identities, a declared RDF type, or a
literal with its language or datatype. Name and alias search is available
inside each picker. Every step has to satisfy the review and origin filters.
Removing a step drops only its dependent conditions. **Dependencies** and
**Decision paths** can be opened in the builder for editing.

KNOT's engine caps connected results at 500 complete paths. Feasible choices
are computed over the full pattern. Workbench displays 12 answers or paths
and 20 choices per page. The Library shows 24 records per page. **SPARQL**
opens KNOT's portable SELECT as read-only text. There is no arbitrary query
execution or natural language service. **New query** or **Reset** clears
the builder. Presets and tabs preserve it. Results distinguish complete
paths or claims from distinct located passages. If KNOT stopped early
or a locator is missing, the passage count is omitted. The last 12 answers
and picker pages are held in memory per frame. A changed query model or
closing KNOT discards that cache.

## Keyboard reference

| Where | Keys | Action |
| --- | --- | --- |
| Workbench | `SPC w n` | Open or resume the KNOT workspace |
| Notes | `SPC n k` | Run `workbench/open-knot` directly |
| KNOT buffer | `C-c 1` · `C-c 2` · `C-c 3` | Library · Graph · Questions |
| Library or Questions | `Tab` · `S-Tab` · `RET` | Next control · previous control · activate |
| Library or Questions | `/` · `b` | Search list or picker · switch the sidebar |
| Library or Questions | `n` · `D` · `r` | Create a note · resume a draft · refresh |
| Map or panel | `/` · `e` · `p` | Complete a name, alias or note title · choose a directed connection or attribute · open a pin |
| Map or panel | `RET` | Select a row, inspect an entity, open a note or follow the other endpoint |
| Map or panel | `[` · `]` | Back and forward through selections, views and edges |
| Map or panel | `b` · `i` · `t` | Toggle Library · toggle inspector · filter the Library by theme |
| Map or panel | `Tab` · `S-Tab` · `q` | Cycle panes · reverse · focus the graph |
| Map or panel | `n` · `D` · `r` · `?` | New note · resume a modified draft · verify again · help |
| Map | `h j k l` · `H J K L` | Select spatially · pan |
| Map | `+` or `=` · `-` · `0` · `c` | Zoom in · out · fit · centre on selection |
| Map | `x` · `z` · `f` · `o` | Increase or decrease depth (0–8) · focus one hop here · toggle overview |
| Map | `a` | Cycle all links, claims and navigation on Canvas |
| Canvas | Arrow keys · `m` | Nudge the selection · pause or restart motion |
| Text connections | `j k` · `RET` | Walk and open rows |
| Reader | `C-c C-g` | Return to the previous note or tab, keeping the draft |
| Ordinary note | `C-c C-s` · `C-x C-s` · `:w` | Save through KNOT |
| Conflicted draft | `C-c C-r` | Confirm the displayed newer base after reconciling, then save separately |

Use normal Workbench window motion between open panes. Below 94 columns,
**Browse** or **Browse questions** opens the sidebar in the same window.
For Graph, under 106 columns a requested panel takes the main window. Under 145 columns the inspector
takes precedence over the Library. `q` returns focus, and `b` or `i`
hides an open pane. Circles are entities, squares are notes, solid arrows
are claims and dashed lines are navigation. Literal attributes appear in
connections. The inspector retains the exact predicate. Graph search covers
the full Library, even when the map's list is filtered or showing a subset.
For a navigation link, `p` opens the revision declaring the link. Only
an actual evidence pin highlights a quotation.

## Editing and recovery

Press `C-c C-p` or `SPC f v` on a saved current note for a private
[slide preview](slides.md#saved-knot-notes). Confirm the revision and
page count. Export is a separate action. `q` returns to your note.

KNOT owns the files. Readers have no visited source filename. A save
submits the complete text, including any narrowed-out portion, against
the revision you opened. Undoing across a save marks the draft edited
again. Only an acknowledged save of that edit clears
the modified flag. You can keep typing during a save. An unmodified
reader follows a changed head while retaining point and scroll where
possible. A pinned reader always stays at its cited revision.

When a competing save wins, the draft stays modified beside a read-only
copy of the newer revision. Compare or yank text as needed. In the draft,
press `C-c C-r` after reconciling, confirm, then save again. A subsequent
competing save triggers another comparison. Use `D` to revisit a kept draft
after closing and reopening KNOT in the same daemon and configuration.
Drafts are in memory. Save them before quitting the daemon. A crashed
process cannot recover an unsaved non-file buffer.

Create and edit ordinary note bodies here. Maintain declarations, metadata,
derived notes, imports, assertions, reviews and identities through KNOT's
existing explicit workflows. A rejected or uncertain write keeps the draft.
Check the head before retrying. New drafts keep one identifier across retries.

## Live data and performance settings

The header reports the last successful local check. **STALE** retains
the previous snapshot, time and a sanitised reason. If there has been no
success, there is no graph to present. Fix the dataset or interpreter and
press `r`. The workspace also checks on reentry and after a write.

KNOT's authoritative directories and revision parents are watched.
Events debounce for 180 ms. Each read checks that watches still point to
the current directories, even after a checkout with identical contents.
Polling covers missed events and changes further down the tree. Add any
of these settings to the profile condition before opening the workspace.

| Variable | Default | Behaviour |
| --- | --- | --- |
| `workbench-knot-watch-enabled` | `t` | Set to nil for polling only |
| `workbench-knot-poll-seconds` | `30` | Safety check, clamped to 1–600 seconds. Nil disables polling |
| `workbench-knot-debounce` | `0.18` | Event delay in seconds, minimum 0.05 |
| `workbench-knot-timeout` | `90` | Worker timeout in seconds |
| `workbench-knot-motion-enabled` | `t` | Set to nil for reduced motion |

Remote commits appear after local synchronisation. For an exactly matching
checkout already scanned by Repos, the header separately shows cached
upstream counts or a stale-cache warning. These counts depend on the last
fetch and scan. This workspace performs no Git operation.

Without Node, motion runs for at most 55 steps on 2–64 visible nodes. Existing positions
and the camera stay fixed during incremental data updates. Newly connected
arrivals may settle. Use `0` to include records outside the viewport. The
overview includes all nodes. Drawing limits each pass to about 650 visible
connections, 28 node labels and seven nearby verbs, reserving space for the
selection. Use `e` for the full list. The session shares selection, layout
coordinates and camera across frames, with separate display buffers per
frame. Closing the workspace releases its watches, workers and layout.

### Optional Live network physics for larger maps

The default uses Lisp on maps with 2–64 visible nodes. For 65–4,096 visible
nodes, Workbench can ask KNOT's existing Live network solver for coordinates.
This option needs a local Node executable (tested with Node 24) and a trusted
KNOT package containing `library_forces.js` and its sibling `library_clusters.js`.
There are no npm packages to install. The graph, all controls and the note
buffers remain in Emacs. The settings below grant no access to a dataset.

Add the following alongside the existing personal KNOT settings in your
ignored `doom/profiles/local.el`. Supply absolute local paths and restart the
personal daemon after saving any drafts.

```elisp
(when (equal workbench/profile "personal")
  (setq workbench-knot-live-profiles
        '(("personal" "/absolute/path/to/node"))))
```

The optional third element in a profile entry selects an absolute path
to a specific trusted `library_forces.js`. By default the bridge locates
the module alongside KNOT's Questions engine. Never point it at a dataset.

Open KNOT with `SPC w n`. Select **Graph** and press `o` for the overview. Motion runs in short
bursts, with the selection pinned. Press `m` to pause or restart. The arrows
nudge the pin. A selection change, navigation or a new data snapshot cancels
the animation. A paused map stays paused until `m`. Use `0` to fit the result.
Large incremental updates preserve existing geometry. Newly linked records
can be included in the next manual run. The personal entry is ignored in
work. A separate work entry would require an explicit choice of tools as
well as an independently authorised work dataset.

Each animation runs one short-lived local process and permits one outstanding
step. It receives a trusted solver path, numeric node coordinates, stage bounds,
aspect ratio and endpoint indices. It never receives the KNOT root, note titles,
bodies, evidence, identifiers or review records. The geometry itself can
reveal connectivity. Only use a trusted local executable and solver. No
server, network request or browser is involved.

All eligible connections provide springs, capped at 40,000. Motion draws up
to 650 connections, giving the selected relationship and assertions priority.
Navigation links use dashed lines. The normal routing, captions and arrowheads
return on pause or completion. The solver gets up to 55 steps per burst.
During zoom and pan, the preview reuses the displayed links. The detailed
redraw picks up connections that just came into view. Gestures work even
above the solver limit and require no Node process.

The 55-step limit can stop movement before equilibrium. A failed worker leaves
the last complete frame available for ordinary navigation. Larger maps stay
still. Focus on a smaller neighbourhood to resume physics.

To disable the optional worker, remove the profile entry and restart that
daemon. Setting `workbench-knot-motion-enabled` to nil disables all motion.
The terminal and older Emacs paths do not start a motion worker.

Run the integration tests from Workbench with an existing Node installation.

```sh
KNOT_FORCES=/absolute/knot/src/knot/presentation/library_forces.js \
  node --test test/knot/motion.cjs
emacs -Q --batch -L test -l test/unit/test-knot.el \
  -l test/unit/test-knot-graph.el -l test/unit/test-knot-pages.el \
  -l test/unit/test-knot-slides.el -f ert-run-tests-batch-and-exit
```

## Local bridge protocol

Workbench imports only `knot.interfaces.text_client`. KNOT verifies the
snapshot and owns input signatures, query projection, passage identity,
note writes and conflict detection. A quote without a location has no
verified shared-passage count. Workbench indexes the returned display
rows and transports changes. The local pipe version and the KNOT contract
are checked independently.

`tools/knot_bridge.py` reads one UTF-8 JSON object from stdin, writes one
reply and exits. Use the configured interpreter with `-I -X utf8`. Both
objects have `version` equal to 1. Requests supply an absolute `root`
and an `op`. Errors have an `error` message without source text or paths.

The bridge accepts up to 32 MiB of UTF-8 JSON per request or reply. The
editor independently caps replies, including Questions, at 32 MiB.
An oversized read fails as a whole. The previous Library stays marked
stale, or the first read stays unavailable. Keep unsaved drafts and use
KNOT directly for datasets above this budget. No evidence is dropped to
make a snapshot fit. KNOT can still need additional memory to verify
the original dataset.

| Operation | Fields | Reply |
| --- | --- | --- |
| `snapshot` | Optional last `signature` and `known` block and Questions stamps | `state` is `unchanged` or `snapshot` with `data`, `watch` and a reusable signature when available |
| `create` | Stable new `note` IRI, `format`, optional `title` and `body` | `saved` with note and revision |
| `save` | Existing `note`, full `body` and required `expected` revision | `saved` or `conflict` with a separate `current` head |

A snapshot supplies named `nodes`, `edges`, `sources` and `bodies` tables,
an ordered index, themes and a Library stamp. Keys absent from the new
tables have gone away. Null rows refer to the same key in the supplied
base. Body keys are already content digests. Other rows include their
own stamp. For a bounded request size, Emacs sends the
48 SHA-256 digests in `known.blocks` and the `known.question_stamp`.
The adapter groups rows by a hash of each key and hashes sorted tuples
of table, key and row stamp. It resends changed blocks. Emacs reuses
identical rows within those blocks. An absent or incompatible block list
falls back to a full reply. Version 1 still accepts per-row stamps.

The Emacs client admits a reply only from the active read
generation. Before starting a worker and accepting its reply, it rechecks
the daemon profile, canonical dataset and Python grant. Revocation keeps
the last verified model stale and rejects late data. A previously submitted
save might have committed. Check the head before retrying. Closing the
workspace releases the session. The client checks the index, endpoints,
pins and body references before exchanging models. Keep this owner
interface local.

### Questions protocol

The Python adapter also returns the installed KNOT engine directory,
occupied theme folders and an opaque JSON projection of the query inputs.
The `question_stamp` permits reusing identical input bytes when unrelated
notes change. Claims, term labels and aliases, declared query types,
citations and only the cited notes' head references travel to
`tools/knot_questions.cjs` by private stdin. Its only Questions entry point
is KNOT's versioned `text_client.js`. No dataset root, source paths,
uncited note bodies, MCP grants or editor state go to this process.
Quotations and identifiers are sensitive. Use a trusted Node installation.

The v1 request contains a model, a JSON-encoded KNOT question, an optional
picker, a search term and a page. Responses identify claims and evidence
indices in the same snapshot, together with optional choices or the
generated SELECT. Only a current process for the matching frame, query and
snapshot can display results. Closing KNOT stops pending requests. A query
error leaves the other views available.

## Verification

From the Workbench checkout, use the existing test harness with a synced
Doom installation. The KNOT suites need KNOT's Python environment.
Only synthetic, temporary datasets are used. The graphical suites need a
display and Canvas. The terminal suite uses util-linux `script`.
The mouse suite creates its own Xvfb display. It needs Linux, `xvfb-run`,
`xauth`, libX11, libXtst and Node. The test helper sends XTest events only
on that disposable display.

```sh
just test-all
just test-isolated
export WORKBENCH_KNOT_PYTHON=/absolute/knot/.venv/bin/python
just test-knot
just test-behaviour personal knot-mouse
just test-behaviour personal knot
just test-behaviour work knot
just test-behaviour work knot-mouse
just test-behaviour work knot-text
just test-behaviour personal knot-text
just test-behaviour personal knot-bench
```

The work suites also open Agenda with synthetic notebook pages, change
priorities, accept and dismiss suggestions, tick and reopen actions, and
confirm persistence after closing the workspace. With completion and sync
support, they also record a note, cancel a push preview and transfer to a
disposable file-only remote. The pointer suite uses real clicks on the
disposable display.

In the KNOT checkout run `uv run --locked just check`. Use Workbench's
documented separate SDK environment for its optional `just test-mcp`.
KNOT's own Python environment has a different SDK version.

The graphical suite drives real Evil keys and verifies the native image
object, moving positions, anchor and unchanged input signature. It tests
the garden's two separate claims, pin versus head, an external note CLI
process, candidate preparation and publication, a concurrent save and
reconciliation, edits made during an asynchronous write, modified drafts
surviving workspace closure, and Org creation. It also exercises a broken
registry and atomic restoration, overlapping requests and rapid saves,
notification-only and polling-only reads, a disposable Git checkout,
a directory swap followed by a new note with polling disabled, light theme
switching, narrow windows, two frames and opt-in personal startup. The work run checks rejection of the personal grant and explicit
access with a work grant.

The mouse suite opens Library first, clicks through the live search, tests
reader resize and history, builds a branched query and follows a shared
passage. Real pointer events test hover, layers, two distinct Canvas claims,
pan, zoom, drag and tab state. Publishing a new claim in a separate process
changes an open Questions result.

### Measurements

The 23–24 December 2026 comparison used Linux, Xvfb, Emacs 32.0.50
(1c7cf25, PGTK, Cairo, no native compilation), Doom 49213b4, Python
3.12.14 and Node 24.22.3. The starting points were Workbench `7fb874d`
and KNOT `f0e7f30`. All data was synthetic.

#### Library and external edits

The revised column includes both patches. Each fixture starts with eight
community garden notes, six subjects and nine active claims. One in four
extra notes links to the focal subject. Each added body is about 1 KiB.
File notifications are on. Motion and polling are off.

| Notes | Library open, before → revised (s) | Median refresh, before → revised (s) | Three revised saves (s) | Python peak / Emacs RSS (MiB) | Max timer gap (s) |
| ---: | ---: | ---: | --- | ---: | ---: |
| 8 | 0.615 → 0.511 | 0.395 → 0.491 | 0.491 / 0.323 / 0.537 | 30 / 155 | 0.329 |
| 108 | 0.508 → 0.262 | 0.754 → 0.516 | 0.450 / 0.516 / 0.595 | 34 / 177 | 0.240 |
| 508 | 1.483 → 0.645 | 2.036 → 1.093 | 0.957 / 1.175 / 1.093 | 51 / 196 | 0.163 |
| 1,008 | 3.225 → 1.602 | 4.529 → 1.700 | 1.726 / 1.685 / 1.700 | 70 / 218 | 0.193 |

With just the Workbench patch on unmodified KNOT, the 1,008-note Library
opened in 2.681 s. The median refresh took 2.799 s. Each
combination had its own timed run, so these figures include scheduling
variation as well as changes in application code. In an earlier run with
both changes, three saves at 1,008 notes took 1.426, 1.580 and 1.436 s.
The eight-note case did not consistently improve.

Open measures the workspace command through redisplay in a running Doom.
The first row includes loading the modules. A refresh starts when the
external CLI finishes writing and ends when the expected entry appears
in the filtered Library. The timer samples at 20 ms intervals and excludes
the test writer. Memory includes the whole editor. On the largest fixture
the first Questions page took 0.057 s, a 264-node focus took 0.090 s and
the full map took 0.019 s once the Library was ready. Full verification
still scales with the dataset. These samples do not guarantee a deadline.

#### Pointer and Questions

| Map | 24 wheel events (s) | 50 pointer hit tests (ms) | Four repeated questions (ms) |
| --- | ---: | ---: | ---: |
| 1,008 linked | 2.504 → 0.858 | 529.5 → 6.5 | 282.6 → 22.9 |
| 2,008 in six groups | 3.553 → 1.118 | 531.5 → 4.0 | 223.8 → 14.2 |

Values show before → revised. Zoom is the median of three bursts of 12
in and 12 out with redisplay and an 8 ms input interval. The final detailed
redraw follows after 100 ms of quiet. Individual dispatches still stalled
for up to 0.319 s.
Hit tests measure geometry lookup alone. The repeated presets use two warm
runs. A new query model invalidates those results.

#### Motion with the optional KNOT solver

The same KNOT package drove both renderers. A separate X11 pixel observer
sampled a 450 × 240 region on a private 1600 × 1040 display. Each build
ran six 55-step bursts per dataset, split across two sessions. The order
was original, revised, revised, original. The fixture order reversed for
the last two sessions. The selected subject stayed fixed. Each step could
draw up to 650 links. The observer can miss a frame or include the last
repaint. The rate counts visible changes in the sample region.

| Notes | Nodes / links | Notes moved | Median changes/s, before → revised | Revised range | Solver / paint per step (ms) | Node / Emacs RSS (MiB) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1,008 sparse | 1,014 / 284 | 664 | 44.8 → 53.6 | 41.8–55.5 | 0.12 / 6.05 | 39 / 138 |
| 1,008 linked | 1,014 / 1,150 | 1,008 | 42.1 → 45.8 | 33.5–53.7 | 0.16 / 9.48 | 40 / 153 |
| 2,008 in six groups | 2,014 / 4,092 | 2,008 | 36.9 → 42.1 | 35.1–47.6 | 0.39 / 10.20 | 42 / 166 |

In three XTest drags per connected overview the pin travelled exactly
118 px right and 83 px down while other nodes moved. The camera and
KNOT input signature stayed unchanged. Median drag paints took
14 and 22 ms.
The longest gap between 20 ms timer callbacks during motion reached
248 ms. The rate varies with scheduling, garbage collection and display
costs. These measurements do not establish browser parity. Hardware
displays, macOS, Retina, WSL, trackpad gestures, network filesystems
and assertion-heavy datasets remain unverified.

#### Larger viewer fixtures

Separate display tests used KNOT's synthetic viewer fixtures. They bypassed
on-disk ingestion. At 4,000 records and 13,000 links, 3,997 positions
changed over 55 steps. At 15,000 records and 65,000 links the motion
limit held and the solver stayed off. Emacs used about 232 and 447 MiB
of resident memory respectively before motion. Both maps supported
dragging and pointer-centred wheel zoom. Opening a lower pane during a
second drag shortened the Canvas by 90 pixels. The grabbed record still
landed at the exact release coordinates. These checks cover interaction
and solver limits. They do not measure opening a 15,000-record dataset.

## Rollback

Save and verify drafts first. Remove the local grant and restart the
profile to disable access. Removing the integration leaves previously
committed notes and their revisions in KNOT. For patch installs, first
check for intervening edits and reverse the Workbench patch in Workbench,
then the KNOT patch in KNOT.

```sh
git apply --check -R /path/to/emacs-workbench-knot.patch
git apply -R /path/to/emacs-workbench-knot.patch
# In the KNOT checkout
git apply --check -R /path/to/knot-snapshot-performance.patch
git apply -R /path/to/knot-snapshot-performance.patch
```

See [ADR 0077](../design_decisions/0077-native-knot-workspace.md) for
renderer options, ownership and the data boundary.
