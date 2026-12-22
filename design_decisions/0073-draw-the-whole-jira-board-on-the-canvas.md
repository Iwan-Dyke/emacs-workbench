# 0073. Draw the whole Jira board on the canvas

Date 2026-12-22 · Accepted · Supersedes [0072](0072-jira-canvas-board-for-work.md)

## Context

The strip in 0072 was unlabelled and sat above ordinary text lists. It did
not read as a board. The work profile should show a kanban board: five
columns side by side with headers, one card per ticket and the WIP rules.
It also showed "WIP 12/2": the In Progress count of the whole board against
the team limit of two.

## Decision

`jira-canvas` draws everything in one canvas image sized to the window,
including text, which is painted pixel by pixel. Only the infrastructure
line and key hints remain as buffer text.

- **Layout.** Pure functions of the board data return rectangles for the top
  bar, columns and cards, so batch tests cover layout, hit-testing and
  selection without a display (`command-centre-canvas.el`). Backlog and Done
  show five cards and "+N more". Other columns scroll to keep the selection
  visible. Cards are tinted by age; past `workbench-jira-stale-days` the
  accent turns red and a "2w" badge appears.
- **Primitives.** `tools/canvas-draw.el` holds rectangles, rounded rectangles,
  borders, text measuring, truncation, wrapping and clipped text drawing over
  the `:data` vector.
- **Font.** The vendored Spleen bitmap fonts, 6x12, 8x16 and 12x24, in
  `doom/fonts/spleen/` with their BSD-2-Clause licence (Frederic Cambus, see
  `LICENSE` there). Each BDF is parsed once, on first use, into horizontal
  pixel runs and keeps ASCII, Latin-1 and a few punctuation marks. Missing
  characters draw as `?`, with ASCII stand-ins for dashes and quotes.
- **WIP.** Two gauges: the team's In Progress tickets against
  `workbench-jira-team-wip-limit` (narrowed to `workbench-jira-team-members`
  when set), and every In Progress ticket on the project against
  `workbench-jira-wip-limit`. Green below the limit, amber at it, red above.
  With no `workbench-jira-team-id` the columns come from the whole project
  and only the board gauge shows. With a team set, one extra query counts the
  board's In Progress tickets (`:board-wip-count`). If that query fails the
  gauge shows `?`.
- **Input.** `Tab`/`Shift-Tab`, arrows and `h`/`j`/`k`/`l` move the
  highlight, `RET` and mouse-1 open the ticket through the existing
  `workbench-cc--open-ticket`. In other views the same keys keep their old
  behaviour. Resizing redraws through the existing debounce, comparing the
  window's pixel size.
- **Fallback.** Without a graphical frame or the canvas type the view is
  `team-lead`, as before. The data child process does not load the drawing code.

### Scaling on Retina (evidence from the Emacs 32 source)

Superseded by [0075](0075-separate-jira-zoom-from-display-density.md).
The original size probe could not detect the loss of the transform on refresh.

`image_set_transform` calls `compute_image_size`, which reads `:scale`,
`:width`, `:height` and `:max-*` from the spec for every image type except
SVG (src/image.c:3097-3146, 2823-2880). `HAVE_NATIVE_TRANSFORMS` is defined
for NS (src/dispextern.h:3208) and the matrix is applied at draw time
(src/image.c:3426). So a canvas allocated at device resolution and given
`:width`/`:height` in logical pixels is displayed at that size. The canvas
spec format lists only its own keys (src/image.c:5515-5526), so a probe checked
that the extra keys are accepted. The probe on the user's Mac (frame-scale-factor 2.0) built
an 800x400 canvas with `:width 400 :height 200`; `image-size` reported
400x200 pixels. The board therefore allocates `k` times the logical size,
with `k = round (frame-scale-factor)`, and sets `:transform-smoothing nil`
so the 2:1 mapping is exact. Title text is 8x16 scaled by `k`. Small text is
6x12 at `k` = 1 and the native 12x24 at `k` = 2. `workbench-cc-canvas-pixel-scale`
overrides `k`.

### Mouse hot spots

`:map` is type-independent: `find_hot_spot` is applied to any image object
(src/keyboard.c:6064, src/xdisp.c:36735). It was not used. For canvas,
`filter_image_spec` drops only `:data` from the cache key
(src/image.c:2327-2352), so a changed `:map` is a different image, while the
canvas keeps its pixel buffer through the identical spec object. A map
rebuilt on each data refresh would either desync or force a new canvas. The
click handler converts `posn-object-x-y` to canvas pixels and hit-tests the
layout, which is always current.

### Speed

Doom loads user modules as source. Interpreted pixel loops are about 15 times
slower than compiled ones, so `canvas-draw.el` byte-compiles its hot
functions in memory when it loads. A batch benchmark of a 60-ticket board
(29 to 31 visible cards) repaints in about 35 ms at 1600x1000 and 107 ms at
2880x1800 (k = 2). A repaint fills the one pixel vector and calls
`canvas-refresh` once. The NS port recreates its pixmap on each refresh
(src/image.c:5862-5865), which this benchmark does not include.

## Consequences

The board looks like a board and the WIP figures are unambiguous. The
palette is fixed and ignores Emacs themes. Text is a bitmap font, so there
is no italic, bold or full Unicode. Characters outside the kept set show as
`?`. A canvas at 2x costs memory: a 1440x900 window uses a 2880x1800 vector,
about 41 MB. The NS refresh cost and the crispness of the 2:1 mapping can
only be judged by eye on the target Mac. Jira changes still go through `j`.
