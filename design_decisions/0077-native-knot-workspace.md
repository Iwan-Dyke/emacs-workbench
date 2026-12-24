# 0077. Explore KNOT through native Emacs buffers and Canvas

Date 2026-12-23 · Proposed · Builds on [0073](0073-draw-the-whole-jira-board-on-the-canvas.md)
[0074](0074-keep-jira-board-navigation-independent-of-the-viewport.md)
and [0075](0075-separate-jira-zoom-from-display-density.md)

## Context

KNOT already owns the Markdown and Org revision chains, active RDF assertions,
review history, identity decisions, navigation and pinned evidence. An owner
needs to move from a connection to the passage it cites, return to the map
and edit an ordinary note without losing the state of either view. A layout
gesture has no meaning in KNOT's knowledge model.

## Decision

Give each explicitly configured profile daemon one optional KNOT workspace.
Keep the session and camera in memory. Give each client frame its own
display buffers and Canvas image. Start the Python reader only on entry
or on opted-in personal startup. Use regular Doom workspace switching,
rename and close hooks. Leave the original startup selection intact.

### Views and navigation

Use three buffer-local header tabs in the KNOT perspective. Default to
Library, keeping the first screen useful without a graphical frame. The
Graph and Questions views share the data session. A frame remembers its
tab, catalogue filters, scroll positions, query and picker. The session
shares the camera and selected graph item. Going to another tab preserves
the map. Explicit **Graph** and claim actions focus a new item. Reader
buffers use local return and save actions while preserving Evil editing.

Use ordinary Emacs text buttons for controls and choices. Keep mouse
bindings local to KNOT. Hit-test the actual routed strokes and caption
rectangles, so two relationships between the same entities can be opened
separately. Reuse a moving frame's numeric geometry during drag. Zoom
around the pointer and preserve the drop location as the physics pin.
Keep the image at `:scale 1` and measure in the graph window's own pixels.

Keep Library queries, folder expansion, answers, reader history and
scroll positions local to a frame. Cache memberships by Library stamp
and sort order. Rank matches against the current verified note bodies
and metadata. A click in the results first finishes the minibuffer.
The reading column and sidebar are presentation only. The same Markdown
or Org buffer owns text, point, undo, conflicts and pending saves. History
metadata alone cannot enable a link to a historical body.

### Renderer

Use the existing Workbench drawing tools and a native Emacs `canvas` image.
Test for a graphical frame, the image type and `canvas-refresh`. Keep the
same image object on the buffer's display property and repaint its ARGB
vector in place. Measure labels with the existing Open Sans bitmaps, with
Spleen available without zlib. Keep the existing font licence notices.
The Library, inspector, selection summary and completion retain full Unicode
even when the bitmap font lacks a glyph. Text connections work without Canvas.

| Foundation examined | Input and drawing | Cost for this workspace |
| --- | --- | --- |
| [Rary 0.3.1](https://github.com/donovan-ratefison/rary/tree/8931456) | Keyboard navigation, search, screen-reader feedback, linked cards, editable Org boards. Rust module with Cairo and Pango. | Experimental. The prebuilt module targets x86-64 GNU/Linux. Building elsewhere and reconciling editable board state with KNOT adds maintenance. |
| [canvas-diagram 0.1.0](https://github.com/Daskeladden/canvas-diagram/tree/a8e8053) | Keyboard remapping, folding, node selection and zoom. Pango system fonts through the C canvas-cairo module. Callers supply layout, edges and traversal. | Prototype. Requires the Emacs module API, Cairo/Pango headers, canvas-keys and Transient. SVG icons need librsvg. We would still own claim selection and physics. |
| Workbench Canvas | Existing Lisp pixel and text primitives, theme faces and local Evil maps. | No new native build. We maintain geometry, keyboard navigation and text equivalents. Bitmap coverage and high-density scaling remain limited. |

Both external packages declare GPL-3.0-or-later, compatible with GNU Emacs.
Neither package is vendored or linked. This decision adds no new third-party
distribution terms to Workbench.

Seed stable slots once. Use damped springs along visible connections, pairwise
repulsion and a weak pull towards the anchored selection. Apply one bounded
step per timer callback. Freeze on navigation, hide or close. Let new connected
records settle while existing coordinates and the camera stay fixed. Dragging and
keyboard nudges change only the position table. Use Lisp for up to 64
visible nodes. Limit each run to 55 steps. Avoid an idle simulation.
Prioritise the selected edge, suppress colliding labels and bound line
work. The complete edge list remains searchable.

For 65–4,096 visible nodes, a separate per-profile option enables KNOT's
`library_forces.js` and its clustering module in a short-lived local Node
process. An all-pairs Lisp pass plus full text layout was too slow on
1,000 notes. Keep one step in flight and send only geometry, an absolute
trusted module path and endpoint indices. Cache marker pixels and paths in
Emacs and restore the detailed routing and labels at rest. This preserves
native input, theme and text fallback without hosting a DOM, browser or
HTTP service. Zooming and dragging do not write to the knowledge system.

Keep the input path proportional to what is actually on screen. Use the
last drawn coordinates and caption bounds for hit testing. Reserve a
target at the bend of each parallel claim even if its caption would overlap
another. Hover updates the mode line. Filters change which links are drawn
without changing the force inputs or the neighbourhood. Wheel events on
larger maps reuse the visible strokes. A drag or zoom alone never constructs
the solver graph. A final paint restores detail once the wheel rests. If
a popup changes the size during a drag, keep the world coordinate at the
image origin fixed so the grab stays under the pointer. Cache a bounded
set of theme-specific label tiles, rasterise repeated marker styles once
per scene and skip gaps in dashed links. Request one step at a time so
no queue builds up during a pause.

### Questions

KNOT's Questions engine already implements its active claim policy, joins,
branch removal, type constraints, shared passage groups, earlier citations
and result limits. Use `library_question_model.js`, `library_question_pattern.js`
and `library_sparql.js` from the configured KNOT installation through a
separate, versioned, one-shot Node pipe. Workbench supplies a native form
and paged controls in place of the viewer's DOM-specific picker. The
adapter requests bindings from the actual planner, including matches
beyond the 500-path display limit. A type hint can help a name search.
Only KNOT's declared query types qualify an endpoint for a type filter.

Derive the input projection in the Python bridge while constructing the
same verified snapshot. Retain it as opaque bytes identified by a stamp.
Use claim IDs and pin indices to resolve results against the live Emacs
snapshot. Cache at most twelve replies per frame and model stamp. Invalidate
hidden pages as well as visible ones. Drop superseded jobs and reject unknown
references. Use the engine's passage identity for exact counts. Display no
count for ambiguous locations or incomplete results. JS receives citation
text and identifiers, so the executable and installed package must be trusted. No note bodies or dataset directory
are sent to the query worker. Generated SELECT text is available for review.
Raw query execution, assertion writes and web-only curation are outside this
decision. Failure to locate Node leaves Library and Graph available.

### Data and trust

Use KNOT's verified Library projection through a versioned, one-shot private
pipe. The note CLI handles single notes well. It does not provide the whole
coherent Library in one read. A second graph interpretation in Lisp would
duplicate identity binding, source verification and curation rules. The MCP
surface has its own access model. No MCP setting changes. Experimental
retrievers and ranked results have no role in constructing the map.

Use KNOT's existing `build_snapshot(render_html=False)` API. Its default
preserves the viewer. The optional companion optimisation collects history
metadata while KNOT verifies each revision chain and shares a source reader
within that snapshot. Only reuse the note projection for the historical
store when its identity bindings match. Hash inputs through open directory
descriptors, rejecting redirects and retaining path order and exact bytes.
There is no cross-snapshot verification cache. The adapter uses the
same verified text, entities, notes, active claims, relations, evidence
accounts and review events, without converting markup. A local authorisation
covers the full selected dataset. The adapter takes a canonical absolute root,
uses KNOT's resolver and admission checks, and never consults a profile's
ambient dataset selection. Avoid a listening socket, persistent cache and
extra database.

Compare KNOT input signatures around construction. Reuse an unchanged
fingerprint only when it covers the sources. Send the complete row key sets
with references to unchanged records. Return 48 block digests instead of
sending a per-row stamp map back through the pipe on every change. This
bounds the request while allowing a few unchanged rows to be resent.
Reuse those objects by their individual stamps. Validate references before
publishing the new model. Debounce directory events and invalidate in-flight
reads on the first change. Recheck the identity of watched directories even
when their contents are unchanged. Ignore retired callbacks. Poll as a safety
net. Keep the last good display and mark
it stale after a failure. An external Git change becomes visible after the
owner synchronises local files. No Git operation runs from this workspace.

Map literal values to attributes. Retain separate claims and their review
decisions even for identical endpoints. Identify a shared passage by
revision, offset and quote. A review documents a decision. Source
independence requires separate evidence. Always follow the cited revision.

Use non-visiting text buffers. Only KNOT's create and expected-revision
save operations can persist ordinary notes. A competing revision leaves the
draft modified and opens a comparison buffer. The owner reconciles and
explicitly saves again. Imported, derived and pinned texts are read-only.
Leave graph and identity mutations in the established KNOT curation tools.

## Consequences

The Emacs process has access to all current and cited bodies in the authorised
dataset. Use a trusted local daemon. Unsupported terminals retain keyboard
access to the data. Multiple clients share the selection and world coordinates.
Opening an unrelated note or changing frames may change which part is visible.

A changed snapshot still requires KNOT to read and verify its inputs.
The worker runs asynchronously. Emacs decodes JSON, checks references and
draws on its UI thread. Large libraries and dense maps can cost time and
memory. See [setup, controls and measurements](../docs/knot.md).
