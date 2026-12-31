# Trace a feature and test what could break

Start with the feature someone uses. For example, **can my agent still
read the selected code after I move into its terminal?**

## Set up the local reader

Select a checkout in **Repos** and press **`SPC c g`**. If Chiasmus needs
setup, press **`S`** and confirm with **`y`**. Workbench downloads the
locked npm packages, builds the Emacs Lisp parser and retries the same
map. Press **`n`** to decline. Opening a map never installs anything.

Set up once per Workbench installation. The parser is native, so build it
on the Mac and inside WSL separately. Both profiles can use the same
installation. Emacs needs Node.js 22+ on its PATH. Setup also needs npm,
Python 3, make and a C++ compiler (Command Line Tools on macOS,
`build-essential` on Ubuntu). npm may download Node headers.

For terminal setup, run `workbench setup-trace` or use the following
commands in the **Workbench checkout**.

```bash
just setup-trace
just test-trace
```

Setup skips dependency install scripts and optional packages. It tests the
new parser on a tiny in-memory Lisp definition before replacing
`tools/chiasmus/node_modules`. It runs outside the project being mapped.
No model credentials or agent settings are needed.

After terminal setup, press **`r`** in the popup. If the terminal can find
Node.js 22+ but Emacs cannot, check `node -v` in the shell used to launch
Workbench. Save your work, then run `workbench restart personal` or
`workbench restart work` from that shell. If the folder is too large, open
a smaller package in Dired and press **`SPC c g`** there.

## Explore with Chiasmus

Press **`SPC c g`** in normal state to open the map over your editor.
Graphical Emacs also accepts **`Ctrl+Shift+G`**. Use the Space sequence in
a terminal, where the chord can arrive as `Ctrl+G`. Press `?` to search the
available commands or `q` to restore your panes.

Use **`h j k l` or the arrow keys** to move left, down, up and right.
**Enter** goes one level deeper. **Backspace** takes you back.
The usual route is **folders → files → file flow → function → code**.
From a saved definition, try **`SPC c g`** and then **`d`** once the map opens.

![Chiasmus folder map with the Workbench workflows folder selected and its incoming and outgoing links](images/chiasmus-folders.png)

**Read an arrow as “uses”.** If `A → B`, inspect B to see A under **Used by**.
Inspect A to see B under **Uses**. The heading counts neighbouring folders or
files. Each row counts distinct directed definition pairs, including recognised
key and hook registrations. Calling the same function ten times from one
definition contributes one link. A folder groups the files directly inside it.
Root holds the files at `./`. Isolated items remain on the map.

From Repos, a project dashboard or Dired, Chiasmus scans supported languages
under the chosen root and starts on the folder with the most incoming links.
From a tracked source file it selects your folder and scans that language
family first. Press `M` to include all supported languages in the same
project or package. Press `M` again to narrow the scope. `.` returns to
your original saved definition or its file.

If Chiasmus reports an untracked or unsupported file, press `M` to map the
project’s supported, tracked code. The original file stays outside the map.
Use `/` to find a definition there.

### Trace Python and SQL pipelines

**Data Flow is a local trial.** In a tracked SQL file, `SPC c g` opens
the dataset map. From a Python file or project map press `D` in Chiasmus.
Use `D` again to switch back to code. Both Canvas and terminal use the
same saved snapshot. No pipeline code runs and no database connection,
cluster, model, credentials or catalog is required.

After `just setup-trace`, run `just setup-data-flow` and `just test-data-flow`
in Workbench. The optional reader needs Python 3.9+ and uv or pip. Setup
installs a hash-pinned [SQLGlot](https://sqlglot.com/) wheel under
`tools/chiasmus/lineage/.deps`, separate from project environments.
Restart a running Workbench daemon once after updating its Lisp.

**Try it with the orders example.** Make a disposable, isolated project
from the Workbench checkout. The files only illustrate the code to scan.

```bash
demo=$(mktemp -d)
cp -R test/fixtures/chiasmus/orders "$demo/"
git -C "$demo/orders" init -q
git -C "$demo/orders" add .
printf 'Open %s/orders/02_price.sql in Emacs\n' "$demo"
```

1. Open the printed file and press `SPC c g`. Arrows point from inputs to
   outputs. `order_lines` feeds two branches. Use `h j k l` or the arrow
   keys to move, `Tab` to inspect links and `Enter` on a link to follow it.
2. On `priced_lines` press `i`. Its downstream datasets are `paid_orders`
   and `daily_sales`. The separate `order_counts` view reads `order_lines`
   directly, so it is outside this path. Press `e` to cycle through Possible,
   Static and All. Impact stays anchored to `priced_lines` as you move.
   Changing the filter keeps the selected card if it still belongs to the
   route. Otherwise the anchor is selected. Backspace restores the parent
   view with its original filter and selection.
3. Press `Enter`, type `net_amount` and press `Enter`. Follow the three
   input fields into the SQL expression, the DLT Python selection and
   finally `daily_sales.revenue`. Use `p` to expand saved code or `s` to
   visit it. For an external input the location is a local read site.
4. Use `f` to find an item in the current view, `m` for all datasets, `.`
   for the original editor location, `r` to rescan and `q` to hide the map.
   The same pan, zoom, fit and text view controls apply.

**What the arrows establish.** The reader inspects Git-tracked Python and
SQL together, under the same project exclusions and size limits as Trace.
The command-line equivalent is `workbench trace --lineage` in a project.
It recognises literal Spark reads and named writes, simple Python selections,
literal embedded SQL, common DLT/Lakeflow decorators, exported notebook
source cells, SQL views, CTAS, inserts, CTEs and queries in Databricks SQL
syntax. DLT here means Delta Live Tables / Lakeflow Spark Declarative Pipelines.

Names match case-insensitively by full identifier. The reader cannot resolve
the runtime catalog, search path, run order, templates or arbitrary Python.
Keep jobs from unrelated environments in separate scan directories. Static
links are code references. Possible links mark unresolved inputs or multiple
writers. The legend counts all distinct pairs between cards in the current
view. Arrows, direct neighbours and the downstream count use the active
filter. The count includes each reachable output in this view once and
excludes the selection. Possible links can participate unless filtered out.

Exported notebooks are read in saved cell order. Python bindings and pipeline
aliases stay inside one file. A malformed Python cell or a `%run` directive
clears those bindings and marks the scan partial. The referenced notebook
is never opened by the directive.

Column paths cover explicitly mapped values. A Spark alias qualifies only its
own DataFrame. SQL views and `INSERT … BY NAME` can supply destination names.
Positional SQL writes, explicit target lists and Spark `insertInto` keep the
dataset connection and show partial coverage. The reader does not infer
the destination schema from the input names. Row filters, join conditions,
wildcards and complex DataFrame transformations may change results even
when a column path is absent. Partial, skipped and ambiguous counts flag
known gaps. Unsupported code can also be invisible. Check the saved source
before treating a missing arrow as evidence that a change is safe.

### Follow a file from left to right

Press **`Enter` on a file** or **`d` on a function**. The same definition
appears once, even when several callers use it. Press `d` again to switch
between the flow and a list in source order. Both views keep your selection.

![Two starts in digest.py feed build_digest, which calls format_digest. Its two branches end at compact_rows and detailed_rows.](images/chiasmus-file-flow.png)

Try [digest.py](../test/fixtures/chiasmus/flow/digest.py) in this checkout.

1. Place the cursor inside `build_digest`. Open Chiasmus with `SPC c g`,
   then press `d` from the folder map. Use `f` to find any definition in
   the file, including one outside the visible area.
2. Press **`^` or Home** and choose `weekly_digest`. Press **`a`** to
   focus on the routes through that function. Other cards keep their places.
3. Move right twice to `format_digest`. Its saved code explains the choice
   of renderer. Press **`$` or End** and choose `detailed_rows`. A single
   reachable start or end is selected immediately.
4. Use `Tab` to inspect an arrow. `j k` step through the selected function's
   links, `p` shows the pair and `Enter` follows the link. `Backspace`
   retraces your steps. The arrows and `h j k l` move by position on the map.
5. Find `build_digest` with `f`. **Other files** counts its connections
   across the file boundary. Press `x` to see `regional_totals` in `totals.py`
   and `x` again to return. Press `m` for the project map.

![Terminal Doom showing the same local flow with build_digest selected, its callers, destination, evidence and saved code](images/chiasmus-file-flow-terminal.png)

**What the endpoints mean.** A Start has outgoing links and no incoming
links inside this file. An End has incoming links and no local destination.
Either can have callers or dependencies elsewhere. Mutually recursive
functions share a column marked Loop. Unlinked definitions stay available.
These roles describe the saved graph. They cannot establish execution order.
Changing the evidence filter with `e` keeps the roles and positions stable.
Start and end jumps follow only the visible types of link. Larger files
open focused on the selection. Press `a` to show all links.

The screenshots include an optional [observed run](#read-the-three-link-types).
Opening the map runs no project code. To reproduce the double lines,
review the example, run it from this checkout, then load the printed path with `o f`.

```bash
run_dir=$(mktemp -d)
bin/workbench observe --output "$run_dir/digest.json" test/fixtures/chiasmus/flow/digest.py
printf '%s\n' "$run_dir/digest.json"
```

### Resize the interface or the diagram

* **UI size** on Canvas changes everything in this popup, including the
  controls and source preview. Press `z -` to shrink, `z +` to enlarge and
  `z 0` to restore automatic sizing. The buttons in the upper right do the
  same. The setting stays with this workspace's popup when you hide it.
* **Graph** changes just the diagram. Use `-` or `+`, `0` to fit, `c` to
  centre the selected card and `H J K L` to pan. On Canvas pages without a
  diagram, `-`, `+` and `0` adjust the interface instead.
* **Text** uses the editor or terminal font. The map still supports zoom,
  fit and pan. Narrow windows switch to text automatically.

### Read code on a card

On the function map, the centre card is the focus. `h` selects a caller
on the left. `l` selects a function it calls on the right. Move up or down
the column with `k` or `j`. Move back towards the centre to reselect the
focus. In the text view `j` and `k` follow the visible list. The numbered
code below the cards follows your selection.

On Canvas, pause over a function for a preview. The small marker and
the code header identify the previewed card. The outlined card remains
selected, and the graph stays still. Click to select a card or move away
to see your selection again. The definition and impact lists also support
previewing by pointer or keyboard.

![The keyboard selection stays on preview_report while the export_csv card shows its two saved lines and the possible call site](images/chiasmus-preview.png)

* Press `Enter` on a neighbour to centre the graph on it. `Backspace`
  retraces the call chain. On the centre card `Enter` expands its code.
* Press `p` or click **Expand** to read the displayed code in place.
  Scroll with `j k`, up/down, the wheel or `Page Up` and `Page Down`.
  Use `h l` or left/right to pan along long lines. `p` or `Backspace`
  restores your exact selection. `s` opens the displayed source in your editor.
* For example, use `/` to find `workbench-graph-display` in Workbench.
  Press `p`, read down a page, then `Backspace` to return to its callers.

The preview reads saved, in-scope bytes locally and checks them against
the map. It never visits the file or runs its modes. Unsaved edits stay
in the editor. If the file changed, save and press `r`. When a parser
supplies no end line, **Excerpt** stops before the next mapped definition
or after 40 lines, whichever comes first. The preview limits very long
lines to 8 KiB. Use `s` for the original file.

### Follow a call across files

Press **`x`** on a definition or function card to pin your starting function.
If a neighbour is selected, the centre stays pinned and that neighbour opens
too. Callers appear to the left, callees to the right. The start and the
selected path stay visible above and below the diagram as you pan.

![Five files from run_daily_report through prepare_report to region_code. The selected group_orders card previews its code while prepare_report stays marked Start.](images/chiasmus-flow.png)

Try the [five-file example](../test/fixtures/chiasmus/flow) in this checkout.

1. Visit `test/fixtures/chiasmus/flow/reporting.py`. Put the cursor on
   `prepare_report` and press `SPC c g`, then `.` and `x`. From the project
   map you can also use `/` to find `prepare_report` and press `x`.
2. Press `h` or ← to select `run_daily_report` in `daily.py`. Press `f`,
   type `region_code` and press Enter. You can now follow the caller through
   `prepare_report`, `regional_totals` and `group_orders` to `regions.py`.
3. Press `h` to inspect `group_orders`. Both ends stay highlighted. Press
   `p` to read the whole definition and Backspace to restore the graph.
4. Press `a` for just this path in call order. Long paths wrap into numbered
   rows on Canvas. Press `a` again to restore every open branch.
5. Press `^` or Home to select the start. Press `x` to leave the flow and
   return to the original function cards.

You can also build a route one card at a time. Move with `h j k l` or the
arrows and press Enter on **+** to expand or **−** to fold. The number
counts neighbours in the current filter. Enter on **Loop** returns to the
earlier occurrence. At a leaf or on an isolated path, Enter opens code.
On Canvas, click the count to toggle a branch or click a name in the path
to select that step. In text, `j k` follow rows and `h l` follow connections.
Press `0` to make room for more rows and `c` to restore the preview.

![The same five-file path in terminal Doom, with branches hidden, numbered steps and a source preview.](images/chiasmus-flow-terminal.png)

**Keep your place.** Backspace moves towards the start or exits at the
start. It also returns from an impact check (`i`), folder map (`m`),
editor location (`.`) or map search (`/`). Use `s` to visit source or `q`
to hide the map. Reopen with `SPC c g` from a mapped file in the same
workspace, frame and project to resume. Refresh (`r`) keeps the parts
still connected to an identifiable starting definition.

**What the route means.** `f` looks for the fewest mapped links upstream
or downstream of the pinned function in the current evidence filter.
It offers one shortest path per direction and destination. Choosing another
endpoint replaces only that side. Expand branches to inspect alternatives.
Tests are under `i`. The graph can miss calls, and a chain of recorded pairs
does not prove that one run took the entire route. No project code runs
when you open the flow. The screenshot includes an optional observation
of the example. To reproduce it, first review the script, run the following
from the checkout, then import the resulting file with `o f`.

```bash
run_dir=$(mktemp -d)
bin/workbench observe --output "$run_dir/daily.json" test/fixtures/chiasmus/flow/daily.py
printf '%s\n' "$run_dir/daily.json"
```

### Read the three link types

| Dependency | Canvas | Terminal | What you know |
| --- | --- | --- | --- |
| Static | Solid | `--` or `\|` | The reader resolved a direct source reference, including literal hook and key registrations. The path may never run. |
| Possible | Dashed | `..` or `:` | The source names a possible callback or branch. The actual choice depends on the run. |
| Observed | Highlighted double line | `==` or `#` | The caller and destination were seen together during an explicit Emacs action or in a trusted local run. |

**Press `e` to cycle All → Possible → Observed → Static → All.** This also
filters the impact walk. It keeps your nodes and camera in place. On Canvas
you can click a legend entry, then click it again to show everything.
The function view spells out the evidence next to each neighbour.

An ordered pair counts once. Observed takes precedence over Static, then
Possible. Inspect a link to see its supporting evidence. A single folder or
file can have all three kinds of links to the same neighbour. Press `Tab`,
use `j k` to choose a direction and type, then `[` and `]` to step through
the actual pairs. Press `p` to see the code and `Backspace` to return.

#### Try all three on the same function

From the Workbench checkout run the small, synthetic
[Python example](../test/fixtures/chiasmus/demo_report.py).

```bash
run_dir=$(mktemp -d)
bin/workbench observe --output "$run_dir/report.json" test/fixtures/chiasmus/demo_report.py
printf '%s\n' "$run_dir/report.json"
```

1. Visit `test/fixtures/chiasmus/demo_report.py` and press `SPC c g`.
   Use `/` to find `preview_report`.
2. Press `o f` and choose the file printed above. The default run selected
   `render_table` **(Observed)**. It could have selected `export_csv`
   **(Possible)**. The export branch names `save_export` directly
   **(Static)** and this run skipped it.
3. Press `e` to isolate each kind. Press `o x` to clear the recording.
   The two choices are Possible again. The report stays on disk.

![Canvas with a double line to render_table, dashes to export_csv and a solid line to save_export](images/chiasmus-evidence-canvas.png)

![The same Python call in terminal Doom with Observed, Possible and Static labels and different ASCII markers](images/chiasmus-evidence-terminal.png)

#### Observe your own code

* **Emacs Lisp.** In a map of the loaded Workbench checkout, `o r` observes
  a single redraw. For instance, inspect `chiasmus-view.el` to see which
  renderer ran. In a loaded Lisp project, `o c` offers mapped commands.
  Check the command before confirming. It runs once in your original editor
  with its normal permissions and side effects. Press `SPC c g` to resume.
  Workbench never loads project code just to observe it.
* **Python.** Use `workbench observe --output NEW.json SCRIPT.py [ARGS ...]`
  for a trusted, tracked script from the mapped directory. This **executes
  the script** with normal permissions. Python's `-I` flag does not sandbox
  it. The collector bypasses cached bytecode for source imports and writes
  a new private report containing only mapped
  paths, file hashes, names, definition lines and distinct call pairs.
  Treat these as sensitive. The script can still print or save its own data.
  Import the file explicitly with `o f`. No reports are discovered automatically.

Opening the map starts no recorder. Before the first observation, the
Observed filter prompts you to press `o`. Recorded links accumulate in the
current frame's workspace map. Hiding it with `q` keeps them. `o x`, a fresh
scan (`r`, `g` or `M`) or closing the workspace removes them. A failed
observation leaves the map intact. Save and reload changed code before
observing, then refresh the map. A matching source file alone cannot prove
that code already in memory is up to date.

**Limits.** Possible links cover named Lisp callbacks and explicit choices,
including simple conditional dispatch in Python, JavaScript and TypeScript.
Runtime recording in Emacs is limited to eligible loaded Lisp functions
during one synchronous action. Native functions, aliases, anonymous wrappers
and later asynchronous work may be missed. The Python collector compares
adjacent Python frames in the script's main thread. Decorators, generated
code, subprocesses and other threads can leave gaps. Missing observations
say nothing about other runs. Impact labels describe the first step only.
Even a chain of observed pairs might come from several different runs.

### Follow a dependency without a mouse

1. Select a folder with the arrow keys, then press `Enter` for the file map. All
   mapped files share one plane, grouped by folder. `0` fits the whole map.
2. Press `+` to zoom. Use **uppercase** `H J K L` to pan left, down, up or
   right. Press `f` to pick a visible path in screen order. `/` searches
   every mapped folder, file and definition, including those off screen.
3. Try `/` and choose `doom/modules/workflows/slides-library.el`. Press
   `Tab`, then `j` or `k` until **Uses** shows `slides-library-tree.el`.
   The map frames the pair and shows one actual caller and destination.
4. Press `p` to see that example in the function view. `s` opens the
   selected source line. To stay in the map, use `Backspace` to return to the
   link and `RET` to follow it to the other file. `Backspace` also takes you back
   immediately after following a link. `Tab` leaves inspection.
5. Press `i` for possible change impact. `Tab` cycles sections. Choose a
   candidate test with `j` or `k` and press `RET` to visit it.

![Inspecting the observed Workbench redraw from chiasmus-view.el to chiasmus-map.el and its source locations](images/chiasmus-files.png)

### Keyboard reference

| Keys | Action |
| --- | --- |
| `h j k l` or ← ↓ ↑ → | Move left, down, up or right within the current level |
| `Enter` (`RET`), `Backspace` (`BS`) | Enter the selection or retrace a step. Enter opens source from expanded code or an impact result |
| `d` | Open the file flow or switch between flow and source order |
| `^` or Home, `$` or End in a file flow | Jump to a connected start or end |
| `f`, `a` in a file flow | Find a definition in this file, focus on its routes or restore all links |
| `x`, `^` or Home | Open or close a pinned cross-file flow with `x`. Jump to its start with `^` or Home |
| Enter, `f`, `a` in a cross-file flow | Expand or fold a branch, find a reachable endpoint, isolate the path or restore its branches |
| `p`, `s` | Expand or collapse the preview, open the displayed source |
| `Page Up`, `Page Down` | Page through expanded code with one line of overlap |
| `H J K L` | Pan left, down, up, right. Shift and an arrow also work where supported |
| `z -`, `z +`, `z 0` | Shrink the Canvas interface, enlarge it, restore automatic sizing |
| `+` or `=`, `-` | Zoom the diagram in or out |
| `0`, `c` | Fit the map, centre the selection. In a cross-file text flow, hide or restore the preview |
| `f`, `/` | Choose a visible map item or flow endpoint, search the entire loaded map |
| `a` on a folder or file map | Switch between all links and just those touching the selection |
| `Tab` | Inspect one directed link or return to the map. In impact, cycle sections |
| `[`, `]` or `h`, `l` | Inspect the previous or next example of this link. `p` shows the pair and `Enter` follows the link |
| `e` | Cycle All, Possible, Observed and Static |
| `o r`, `o c` | Observe a Workbench redraw or one confirmed Emacs command |
| `o f`, `o x`, `o q` | Import a trusted run, clear observations, cancel the prompt |
| `m`, `.` | Return to the folder map, jump to the original source context |
| `M` | From source, rescan with all languages or just the original language family |
| `i` | Toggle impact for the selected folder, file or definition |
| `r` or `g` | Refresh from disk after saving or switching branches |
| `v` or `C-c v` | Switch between Canvas and native text when graphics are available |
| `?`, `q` | Find an action, hide the map and restore the editor |

![Terminal Doom Emacs showing a possible call between two renderer files, with the caller and destination below the map](images/chiasmus-terminal.png)

In a terminal, a narrow pane or Matrix Terminal, braces mark the selected
item and the lines below the map identify its neighbours. At distant zoom,
small marks stand in for labels. Use `c` to read a selected item. On Canvas
you can also drag the map, scroll to zoom at the pointer, click a node to
select it or click the miniature map to move there.

The file map and maps with more than 70 folders start with the selection's
links highlighted and unrelated lines hidden. `a` reveals them. `Tab` then
`j` or `k` reaches every resolved relationship even when only a few rows fit.
Opposite directions have separate entries. The function view shows nearby
callers and destinations. `Enter` follows a selected neighbour there.

For a folder or file, impact starts at its definitions and excludes internal
callers. Candidate tests can be several steps away. Ambiguous references
are left unconnected. Missing links are inconclusive, especially for runtime
dispatch and calls across languages. An empty result gives no assurance of
test coverage. Check the source and run the relevant tests.

Each frame and workspace owns its map. Navigation uses the loaded snapshot.
Hiding cancels unfinished work and releases the image and source preview.
Reopen from the same location to resume the selection and zoom. Closing
the workspace discards the map. The scan runs locally without saving edits,
launching an agent, enabling sharing or writing a project index.

## Try Trace in Workbench

1. Visit [editor-context.el](../doom/modules/tools/editor-context.el).
   Put point on `workbench-context--selection` or select just the name.
   Press **`SPC c T`**. Trace opens below the current project and keeps the
   agent pane available. It neither saves your work nor starts sharing.
2. Press `f`, type `workbench/preview-ai-context` and press `RET`. Follow
   `SPC a v` through the snapshot and range helpers to the highlighted
   selection reader. The suggested path can differ when several commands
   reach the same function.
3. Use `Tab` to inspect direct callers, leader keys, registered hooks,
   indirect callers and candidate tests. Empty sections are omitted.
   Press `i` on a row to see the source without leaving the list.
   Check the diff in Magit with `SPC g g`. Repeat the shortcut to return.
4. For an agent review, press `y` in Trace and close it with `q`. The
   copied request contains the source path and symbol names. Paste it
   into the project terminal when ready. To include live edits, first
   check `SPC a v` in the editor, close the preview and use `SPC a s`.
   Use `SPC a s` again to stop [live editor access](ai-context.md).

| In Trace | Action |
| --- | --- |
| `j` / `k` or `n` / `p` | Move to the next or previous result. A numeric prefix moves several rows |
| `Tab` | Jump to the next section |
| `i` (also `o`) / `RET` | Preview in the original editor or move there. `C-j` from the editor returns to Trace |
| `f` | Pick a suggested entry, type a name, or choose **Automatic path** to reset |
| `t` | Choose another target in the same language scope, starting with the selected row |
| `r` or `g` | Rebuild from disk, cancel the previous request and keep the selected result if it still exists |
| `y` | Copy a focused review request. `SPC a r` copies the general live review request |
| `q` | Close Trace and cancel outstanding work |

### Read the evidence

The panel shows one possible route, with a diamond at the target.
Without an explicit start, Trace favours a reachable interactive command
or `main` and can continue from the target to a nearby leaf. With `f` it
shows a shortest route from the requested entry to the target. A missing
route means only that the selected files did not establish one.

**Callers** are functions that may call the target. **Calls** go in the
other direction. **Indirect callers** reach the target through another
definition. A registered hook and a leader key are possible triggers.
Test names identify candidates to run. A match proves neither a failing
test nor coverage of the changed behaviour. The line numbers identify
definitions or registrations. Check the actual call sites before deciding.

The graph uses saved files. When a buffer has unsaved edits, the header
warns you. A jump follows the exact saved line if it still occurs once in
the live buffer. Changed or repeated lines require manual review. After
saving, press `r` to refresh. Trace never widens the source permanently.

### Use the same graph from a terminal or an agent

Run from the selected project or package. The examples use Workbench itself.

```bash
workbench trace --source doom/modules/tools/editor-context.el \
  --from workbench/preview-ai-context workbench-context--selection

workbench trace workbench-context--frame-deleted \
  doom/modules/workflows/ai-context.el test/unit/test-ai-context.el

workbench trace --from main read_context bin/workbench-context.py
```

The command prints JSON with the actual `scope`, `flow`, `callers`,
`callees`, `indirect`, `bindings`, `hooks` and `relatedTests`. Check
`skipped`, `ambiguous` and `omitted` before drawing conclusions.
An absent or ambiguous target returns an error. A unique Go short
name is accepted. For ambiguous symbols qualify the name where supported
or provide a smaller set of files.

For the popup's compact JSON, run `workbench trace --explore` or
`workbench trace --explore --source=doom/modules/tools/terminals.el`.
The response contains file paths, definition locations and links, without
source excerpts. `hashes` follows the file order. `possible` carries rows
of `[callerId, targetId, callLine, dispatch]` separately from direct links.
Node indices apply to this snapshot only. If the result would exceed 2 MB,
choose a smaller package. Ordinary Trace paths exclude these alternatives.

The separate `o f` import accepts a trusted local regular `.json` file
under 2 MB. A version 1 report has `kind` set to `"chiasmus-run"`, numeric
`version` set to `1` and these three arrays of rows.

| Array | Each row |
| --- | --- |
| `files` | `[relativePath, sha256]` of saved UTF-8 bytes without a leading BOM |
| `nodes` | `[fileIndex, definitionLine, name]` |
| `edges` | `[callerNodeIndex, destinationNodeIndex]` |

Indices start at zero within the report. Lines start at one. Every endpoint
must match a unique definition in the current scope. A changed hash, unknown
file or invalid pair rejects the whole import. The checks establish that the
report fits the snapshot. Only use evidence from a recorder you trust.

* **File selection.** By default from an editor, Emacs supplies `--source`, limiting discovery to
  Git-tracked files of that language family under the workspace folder.
  JavaScript and TypeScript share a family. Without `--source` the CLI
  considers supported languages separately. It never infers a call
  between languages from matching names. Pass files explicitly to inspect
  just those files, including saved untracked code.
* **Go modules.** Discovery includes tracked `go.mod` files inside the
  selected folder. Include `go.mod` in an explicit file list to resolve
  local imports. Trace gives the parser a temporary directory with just
  the allowed module declarations and a root marker. A parent checkout
  cannot supply a module. The JSON `modules` field lists the files used.
* **Boundaries.** Discovery skips hidden, vendor, build and common secret
  paths, symbolic links and nested checkouts. Files must be regular UTF-8
  text under the current directory, up to 2 MB each. Explicitly requested
  files must pass the checks. Emacs also applies `workbench-context-exclude-regexp`.
  Independent terminal commands and the upstream MCP server have no
  access to this Emacs setting.
* **Size.** The local command stops at 400 files or 8 MiB of input.
  Open a package folder with `SPC P O` or pass a short file list. The
  lists below the path show up to 100 entries each and report omissions.
* **Limits.** Name matching can miss or conflate methods, macros,
  higher-order calls, test helpers and dynamic dispatch. The adapter
  recognises literal Doom `map! :leader` bindings and named `add-hook`
  handlers. It does not evaluate the project. Validate keys in a running
  session and check sockets, queues, configuration and callbacks separately.

## Follow a ticket through Jira Canvas

[Open the editable map](jira-canvas.rary) to follow a refresh through the
worker, layout, selection and Jira CLI. Solid arrows show the sequence a
user experiences. Dashed arrows lead to regression checks. The worker and
its callback run across a process boundary, so a static trace covers only
part of the trip.

With [Rary](https://github.com/donovan-ratefison/rary) and its module
already installed in graphical Emacs 32, use `M-x load-library RET rary-file RET`,
visit `docs/jira-canvas.rary` and press `f` to fit the map. Rary is optional.
An agent can also read the JSON directly. Each numbered card has a
repository-relative `data.file` and `data.symbols`. The amber cards have
`data.tests`. The map is a snapshot and contains no live tickets.

For example, before changing card geometry, check how a click finds its
ticket in the current checkout.

```bash
bin/workbench trace --from workbench-cc-canvas-click workbench-cc-canvas--card-at \
  doom/modules/workflows/command-centre-canvas*.el test/unit/test-command-centre-canvas.el
```

Run `just test-behaviour work` on a graphical Canvas build to verify that
the click opens the expected key. The suite intercepts the Jira command.

## A review you can repeat

1. Read `workbench_context` or run `workbench context` in a Workbench
   project terminal. Record the path, symbol, revision and unsaved flag.
   Compare the excerpt with the saved file before citing line numbers.
2. Find the trigger and the observable result. Follow calls in both
   directions. Look separately for keys, events, worker threads, process
   boundaries and configuration. Check nearby tests and the diff in Magit.
3. For each risk, give the affected workflow, evidence, and a test that
   would fail if the risk became real. Separate reproduced failures from
   possible ones. A reachable caller can continue to work unchanged.
4. Read the editor again. If the path, point, selection or revision has
   changed, recheck the affected claims. Moving a selection can change what
   the agent sees without changing the buffer revision.

### Worked example

The editor preview and the agent use the same snapshot. The preview
also works with sharing off. The agent must pass additional checks.

```mermaid
flowchart TD
    P["SPC a v · Preview"] --> I["Inspect editor"]
    S["SPC a s · Start sharing"] --> I
    C["workbench context"] --> R["Python read_context"]
    M["MCP workbench_context"] -. "worker thread" .-> R
    R -. "emacsclient socket" .-> Q["Check profile and project"]
    Q --> B["Build live snapshot"]
    I --> B
    B --> W["Choose source editor"]
    B --> X["Read editor at window point"]
    X --> G["Bound the text range"]
    G --> V["Use selection or visible text"]
```

The dashed links need evidence outside the ordinary call graph. In
[the Python bridge](../bin/workbench-context.py), `main` calls
`read_context` directly. The MCP handler passes the same function to
`anyio.to_thread.run_sync`. A fixed expression reaches
[`workbench-context-query`](../doom/modules/workflows/ai-context.el)
through the named daemon socket. The editor returns the same
[bounded excerpt](../doom/modules/tools/editor-context.el) to the
preview and the caller. When the agent pane has focus, the previous
ordinary editor supplies the text.

To check these links from a checkout, start with the existing tools.

```bash
git grep -n -e workbench-context--selection -e workbench-context--frame-deleted -- doom test
git grep -n -e read_context -e workbench-context-query -- bin doom
emacs -Q --batch -L test -l ert -l test-helper \
  -l test/unit/test-ai-context.el -f ert-run-tests-batch-and-exit
just test-behaviour personal
just test-behaviour personal files-frames
```

See [test prerequisites](testing-strategy.md#doom-behaviour-tests).
The graphical tests run on a temporary copy with private sockets.

### What actually failed

These were deliberate changes in separate test sessions on Emacs 31.1.
All three are absent from the working code.

| Isolated change | Observed consequence | Regression coverage |
| --- | --- | --- |
| Always use the focused pane | The editor query worked until focus moved to the project agent. The launcher then reported no eligible editor. | The subfolder ERT case and the launcher check with the agent focused. |
| Ignore the active selection | A second line outside the selection entered the excerpt. Both preview and launcher checks failed. | Four selection ERT cases and three graphical checks. |
| Remove the frame deletion hook | Closing the owner left a stale grant. The other client was still denied, but the grant should have been cleared. | A registration test and the two-client closing check. |

The original unit tests directly invoked the frame handler. All 26 still
passed when the hook was removed. The [new unit test](../test/unit/test-ai-context.el)
checks both registrations. The [graphical suite](../test/run-behaviour-tests.sh)
closes the real owner and expects `disabled`. This protects the difference
between temporary refusal and permanent revocation.

## What the graph tools found

This comparison used disposable copies of Workbench in December 2026.
It measures one feature, so results may differ for other languages.

| Tool | Observations |
| --- | --- |
| [Chiasmus 0.1.41](https://www.npmjs.com/package/chiasmus/v/0.1.41) | Found Python `main → read_context`. Missed the worker callback and the socket hop. Built-in analysis counted zero files for three Emacs Lisp modules. Common Lisp support does not cover `.el`. |
| Chiasmus with the [Workbench adapter](../tools/chiasmus/register.mjs) | Mapped all three modules with [tree-sitter-elisp](https://github.com/Wilfred/tree-sitter-elisp). Found the five calls from preview to selection. The adapter labels literal hook and leader key registrations separately. |
| [CodeGraphContext 0.6.15](https://github.com/CodeGraphContext/CodeGraphContext) | The Relate backend found the same five calls with built-in Lisp support. Its frame handler caller list showed tests and missed the runtime event. |
| [Codebase Memory 0.13.0](https://github.com/DeusData/codebase-memory-mcp) | Its inbound trace found both snapshot callers. The frame handler had zero reported callers. |
| [Infigraph 3.2.18](https://github.com/intuit/infigraph) | In a separate Lisp-only scan with embeddings disabled, the three modules yielded 37 symbols and zero call edges. |

[GitNexus](https://github.com/abhigyanpatwari/GitNexus) also offers process
and impact queries. Its published license is PolyForm Noncommercial and
ordinary analysis can write agent configuration. Check suitability before
any work use. Its documented `--index-only` option skips repository setup.

## Using Chiasmus with an agent

An agent with shell access can use `workbench trace` directly. For map
and graph tools via MCP, `workbench chiasmus` starts the upstream
[Chiasmus](https://github.com/yogthos/chiasmus) stdio server with the
Workbench adapter. This is independent of [`workbench_context`](ai-context.md).
Use a trusted project, an approved local account and only the access
appropriate to that code. No settings are changed by `just setup-trace`.

**Access is independent.** This upstream server can read paths outside
the Trace scope and maintain caches and snapshots. Client tool filters
limit what the client offers. They cannot enforce filesystem isolation.
Stopping editor sharing affects only `workbench_context`. Leave the
server unconfigured if shell-based tracing is sufficient.

Use the absolute path from `command -v workbench`. Keep the live
Workbench server alongside these entries. Start a fresh session from the
project and check the offered tools. Remove the entry and restart the
agent to disconnect Chiasmus.

In an approved [Codex](https://developers.openai.com/codex/mcp/) project's
`.codex/config.toml`, enable just the two graph tools.

```toml
[mcp_servers.chiasmus]
command = "/absolute/path/to/workbench"
args = ["chiasmus"]
enabled_tools = ["chiasmus_map", "chiasmus_graph"]
```

For [Kiro](https://kiro.dev/docs/mcp/configuration/), merge the following
entry into `.kiro/settings/mcp.json`. This disables the other tools in
the pinned version and keeps approvals interactive. Check `/mcp` and any
custom agent overrides. This example follows the published configuration.
The test environment had no signed-in Kiro session.

```json
{
  "mcpServers": {
    "chiasmus": {
      "command": "/absolute/path/to/workbench",
      "args": ["chiasmus"],
      "disabledTools": [
        "chiasmus_verify", "chiasmus_skills", "chiasmus_formalize",
        "chiasmus_solve", "chiasmus_lint", "chiasmus_craft",
        "chiasmus_review", "chiasmus_search"
      ]
    }
  }
}
```

For a review using both servers, return to the source editor, enable
sharing and ask the agent to check the evidence.

> Read my editor first. Call chiasmus_map on the relevant saved files.
> Check that the intended file and symbol were actually parsed. Use
> chiasmus_graph with callers, path and impact. Find the keys, hooks,
> thread handoffs and configuration outside those paths. Show me the
> flow, the top risks and the tests that would expose each one. Cite
> locations and flag discrepancies with unsaved text. Leave files unchanged.

For a small probe, ask `chiasmus_map` for `bin/workbench-context.py` with
`mode="file"`. Then use these arguments with `chiasmus_graph`.

```json
{
  "files": ["bin/workbench-context.py"],
  "analysis": "path",
  "from": "main",
  "to": "read_context"
}
```

In the local Codex tool test, a new unsaved line moved the selected
function from line 33 to 34. Chiasmus still reported 33. The live
query reported 34. For that review, cite line 34 in the live buffer and
line 33 in the saved revision.

### Follow a change into deployment

In a small Go fixture, the call graph linked `reports.Preview` through
`reports.buildReport` to `reports.rowLimit` in another file. Impact analysis
also identified `reports.TestPreview`. Ask for the package-qualified name
from the map if the symbol under the cursor is ambiguous.

The limit came from `REPORT_LIMIT`. The tree-sitter map included the Go files
and skipped the Terraform, YAML and shell files. Search for the setting
across the checkout, for example with `git grep -n -F REPORT_LIMIT`.
Follow both the code that consumes it and the configuration that sets it.

In an initialized, trusted Terraform directory, use
[`terraform graph`](https://developer.hashicorp.com/terraform/cli/commands/graph)
for resource dependencies. In a local fixture this showed the deployment
depending on the report resource. The default graph shows resource ordering.
It cannot predict replacement or downtime. Consult the reviewed plan before
making that claim. [`terraform validate`](https://developer.hashicorp.com/terraform/cli/commands/validate)
checks configuration consistency without verifying remote services.
