# KNOT in Emacs Workbench

Press **`SPC n k`** for a KNOT workspace with three clickable tabs.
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
source verification, query rules and optional large-map forces. All data
stays local. The integration runs no browser, server or new database.

## Setup

Use [KNOT f0e7f30](https://github.com/Iwan-Dyke/knot/commit/f0e7f30e21a9f64d9d300bbc01112c79d2633642)
or a later version with the verified text snapshot API. If both checkouts
already include the integration, go straight to the environment setup below.

For a patch install, check the two corresponding clean checkouts first.
Apply the KNOT patch in KNOT and the Workbench patch in Workbench.
Skip this step if the changes are already present.

```sh
git -C /path/to/knot apply --check /path/to/knot-text-snapshot.patch
git -C /path/to/emacs-workbench apply --check /path/to/emacs-workbench-knot.patch
git -C /path/to/knot apply /path/to/knot-text-snapshot.patch
git -C /path/to/emacs-workbench apply /path/to/emacs-workbench-knot.patch
```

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
           workbench-knot-startup t
           workbench-knot-live-profiles '(("personal" "/absolute/path/to/node"))))
   ```

   Omit the startup setting for on-demand access. Choose `'graph` or
   `'questions` for a different initial tab. The last tab is remembered per
   frame while the workspace is open. Omit `workbench-knot-live-profiles` to
   disable large-map forces. Questions uses `workbench-knot-node-program`,
   the active profile's Node entry or `node` on Emacs's executable search
   path, in that order. Use an absolute executable path for an override.

   Personal startup returns to the original dashboard. Work gets no access by default. To grant work
   access, separately configure a `"work"` condition and a `"work"` entry
   for an authorised root. Startup remains personal only. The entry gives
   this local Emacs process access to the **full** Library and ordinary
   note writes. Do not share a daemon with someone who lacks that access.
   The bridge ignores ambient dataset selection.

3. Save work in the affected daemon, then use `workbench restart personal`
   and `workbench personal`. A new daemon reads the edited configuration.
   Open with `SPC n k` or `M-x workbench/open-knot`. Close KNOT before
   changing the dataset. No service, MCP change or external renderer is needed.

## Try the community garden

1. Click **Projects** in Library, then **Community garden plan**.
   This is the current Markdown body. Click **Back** to return to the same
   list. **Search notes** matches titles and themes. **Subjects** includes
   aliases. **Title** and **Modified** toggle ordering. A subject opens
   its associated notes. Occupied subfolders come from KNOT.
2. Switch to **Graph**. Drag the background to pan or a marker to reposition
   it. On release its neighbours settle around the new pin unless paused.
   Use the wheel over the map to zoom around the pointer. Pinch uses the
   graphical backend's native Emacs gesture events. Try **Fit**, **Centre**,
   **More**, **Less**, **Overview**, **List** or **Motion** on the toolbar.
   Double-click a note to read it or an entity to focus and inspect it.
3. Click a line or a verb between **Community garden project** and
   **Water conservation**. The two routes correspond to separate claims.
   The inspector gives direction, predicate, review, origin, rationale,
   source revision and qualifications. Click **Open pinned passage** and
   observe the highlighted quotation in the earlier read-only text. Click
   **Back** to return. **Edges** lists all connections, including literals
   and relationships that overlap or are outside the drawing budget.
4. In **Questions**, choose **Any Project → depends on → Any Tool**.
   Click **+ Condition**, continue from **Start**, choose
   **Outgoing → relates to** and set the result to **Any Concept**.
   The example returns two complete paths. Click a claim to inspect it
   on the map or **Open passage** to read a specific citation directly.
5. Click **Shared passages**. One accepted explicit claim and one unreviewed
   inferred claim cite the same passage. Two claims do not establish two
   independent sources. Acceptance records a review decision. It cannot
   establish truth. **Earlier revisions** restricts results to pins to older
   heads. Click **Query builder** to resume your prior conditions.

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
the builder. Presets and tabs preserve it. Closing the workspace releases
this in-memory state.

## Keyboard reference

| Where | Keys | Action |
| --- | --- | --- |
| Workbench | `SPC n k` | Open or return to KNOT |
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
| Canvas | Arrow keys · `m` | Nudge the selection · pause or restart motion |
| Text connections | `j k` · `RET` | Walk and open rows |
| Reader | `C-c C-g` | Return to the previous tab, keeping the draft |
| Ordinary note | `C-c C-s` · `C-x C-s` · `:w` | Save through KNOT |
| Conflicted draft | `C-c C-r` | Confirm the displayed newer base after reconciling, then save separately |

Use normal Workbench window motion between open panes. Below 94 columns,
**Browse** or **Browse questions** opens the sidebar in the same window.
For Graph, under 106 columns
a requested panel takes the main window. Under 145 columns the inspector
takes precedence over the Library. `q` returns focus, and `b` or `i`
hides an open pane. Circles are entities, squares are notes, solid arrows
are claims and dashed lines are navigation. Literal attributes appear in
connections. The inspector retains the exact predicate. Graph search covers
the full Library, even when the map's list is filtered or showing a subset.
For a navigation link, `p` opens the revision declaring the link. Only
an actual evidence pin highlights a quotation.

## Editing and recovery

KNOT owns the files. Readers have no visited source filename. A save
submits the complete text, including any narrowed-out portion, against
the revision you opened. Only an acknowledged save of that edit clears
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
Events debounce for 180 ms. Polling covers missed events, nested changes
and replaced directories. Add any of these settings to the profile condition
before opening the workspace.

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
connections, 28 node labels and six nearby verbs, reserving space for the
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

Open KNOT with `SPC n k`. Select **Graph** and press `o` for the overview. Motion runs in short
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
This limit can stop movement before equilibrium. A failed worker leaves
the last complete frame available for ordinary navigation. Larger maps stay
still. Focus on a smaller neighbourhood to resume physics.

To disable the optional worker, remove the profile entry and restart that
daemon. Setting `workbench-knot-motion-enabled` to nil disables all motion.
The terminal and older Emacs paths do not start a motion worker.

Run the integration tests from Workbench with an existing Node installation.

```sh
KNOT_FORCES=/absolute/knot/src/knot/presentation/library_forces.js \
  node --test test/knot/motion.cjs
emacs -Q --batch -L test -l test/unit/test-knot.el -f ert-run-tests-batch-and-exit
```

## Local bridge protocol

`tools/knot_bridge.py` reads one UTF-8 JSON object from stdin, writes one
reply and exits. Use the configured interpreter with `-I -X utf8`. Both
objects have `version` equal to 1. Requests supply an absolute `root`
and an `op`. Errors have an `error` message without source text or paths.

| Operation | Fields | Reply |
| --- | --- | --- |
| `snapshot` | Optional last `signature` and `known` table of row stamps | `state` is `unchanged` or `snapshot` with `data`, `watch` and a reusable signature when available |
| `create` | Stable new `note` IRI, `format`, optional `title` and `body` | `saved` with note and revision |
| `save` | Existing `note`, full `body` and required `expected` revision | `saved` or `conflict` with a separate `current` head |

A snapshot supplies named `nodes`, `edges`, `sources` and `bodies` tables,
an ordered index, themes and a Library stamp. Keys absent from the new
tables have gone away. Null rows refer to the same key in the supplied
base. Body keys are already content digests. Other rows include their
own stamp. The Emacs client admits a reply only from the active read
generation. It checks the index, endpoints, pins and body references
before exchanging models. Do not expose this owner interface as a server.

### Questions protocol

The Python adapter also returns the installed KNOT presentation directory,
occupied theme folders and an opaque JSON projection of the query inputs.
The `question_stamp` permits reusing identical input bytes when unrelated
notes change. Claims, term labels and aliases, declared query types,
citations and only the cited notes' head references travel to
`tools/knot_questions.cjs` by private stdin. No dataset root, source paths,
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
Doom installation. The KNOT suites need the companion Python environment.
Only synthetic, temporary datasets are used. The graphical suites need a
display and Canvas. The terminal suite uses util-linux `script`.
The mouse suite creates its own Xvfb display. It needs Linux, `xvfb-run`,
`xauth`, libX11, libXtst and Node. The test helper sends XTest events only
on that disposable display.

```sh
just test-all
just test-isolated
export WORKBENCH_KNOT_PYTHON=/absolute/knot/.venv/bin/python
"$WORKBENCH_KNOT_PYTHON" -I test/knot/test_bridge.py
"$WORKBENCH_KNOT_PYTHON" -I test/knot/test_questions.py
just test-behaviour personal knot-mouse
just test-behaviour personal knot
just test-behaviour work knot
just test-behaviour personal knot-text
just test-behaviour personal knot-bench
```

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
light theme switching, narrow windows, two frames and opt-in personal
startup. The work run checks rejection of the personal grant and explicit
access with a work grant.

The mouse suite opens Library first, clicks controls in actual Doom windows,
builds a branched query, follows the shared passage, clicks two distinct
Canvas relationships and verifies pan, zoom, drag and tab state. Publishing
a new claim in a separate process changes an open Questions result.

### Measurements

On 2026-12-23, the tabbed build ran on Linux with GNU Emacs 32.0.50
(1c7cf25, PGTK, Cairo, no native compilation), Doom 49213b4, Xvfb,
Python 3.12.14 and Node 24.22.3. Each fixture begins with eight garden
notes, six entities and nine active claims. One in four added notes
links to the focal entity. Each added body is about 1 KiB. Motion and
polling are disabled for this test.

| Initial notes | Library open (s) | Three external saves to display (s) | Questions (s) | First Graph / overview (s) | Worker peak / Emacs RSS (MiB) | Longest timer gap (s) |
| ---: | ---: | --- | ---: | ---: | ---: | ---: |
| 8 | 0.324 | 0.284 / 0.298 / 0.268 | 0.035 | 0.069 / 0.021 | 30 / 155 | 0.235 |
| 108 | 0.245 | 0.433 / 0.447 / 0.539 | 0.038 | 0.023 / 0.007 | 34 / 174 | 0.079 |
| 508 | 0.921 | 1.163 / 1.163 / 1.233 | 0.036 | 0.018 / 0.015 | 51 / 191 | 0.141 |
| 1,008 | 1.812 | 2.066 / 2.264 / 2.099 | 0.052 | 0.043 / 0.028 | 71 / 218 | 0.161 |

Open measures the workspace command through redisplay in one running Doom.
The first row includes lazy module loading. Each refresh measures from
completion of a CLI write through a matching entry appearing in a filtered
Library. The 20 ms timer used to estimate responsiveness excludes the test
writer. Memory uses sampled process RSS, including all of Emacs. Questions
measures the first display of nine claims after the Library was ready.
Focus sizes after the writes were 14, 39, 139 and 264 nodes. Full input
verification still scales with the dataset. Small saves were typically
visible within a second. The 1,008-note runs exceeded two seconds.

The large motion measurements use real KNOT notes, the optional solver
and a separate pixel observer in a private Xvfb display. A moving frame
draws all in-bounds markers and at most 650 links. Each row reports the
median of six 55-step bursts in two series, with the selected entity held
fixed. The observer counts changes in a region of the graph. It can miss
a frame or count a final repaint.

| Synthetic overview | Nodes / links | Notes moved | Median visible changes/s (range) | Solver / paint (ms per step) | Node / Emacs RSS (MiB) |
| --- | ---: | ---: | ---: | ---: | ---: |
| 1,008 notes, sparse | 1,014 / 284 | 664 | 53.0 (38.8–55.1) | 0.09 / 4.19 | 39 / 140 |
| 1,008 notes, linked | 1,014 / 1,150 | 1,008 | 54.3 (39.9–58.4) | 0.12 / 7.37 | 40 / 170 |
| 2,008 notes, six groups | 2,014 / 4,092 | 2,008 | 52.0 (34.6–57.1) | 0.28 / 7.58 | 42 / 163 |

Six XTest drags on each connected overview landed exactly 118 px right
and 83 px down. The new pin held while neighbours moved. Median drag paints
took 12 and 19 ms, respectively. Individual pauses can be longer. One
earlier 2,008-note drag paint took 116 ms. The detailed redraw after a
gesture reached 135 ms. During motion, the longest gap between callbacks
of a 20 ms timer was 347 ms. These are measurements of a specific virtual
display. Physical display refresh rates, macOS, Retina, WSL, trackpad
gestures, network filesystems and large, dense assertion sets remain
unverified. No browser performance comparison was made.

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
git apply --check -R /path/to/knot-text-snapshot.patch
git apply -R /path/to/knot-text-snapshot.patch
```

See [ADR 0077](../design_decisions/0077-native-knot-workspace.md) for
renderer options, ownership and the data boundary.
