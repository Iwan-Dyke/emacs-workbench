# 0074. Keep Jira board navigation independent of the viewport

Date 2026-12-22 · Accepted · Updates [0073](0073-draw-the-whole-jira-board-on-the-canvas.md)

## Context

Backlog advertised hidden tickets that selection could never reach. The
collector discarded Done results after five rows. A fixed five-column layout
also left too little room for summaries when another window opened.

## Decision

Keep one Emacs 32 Canvas image. Separate the responsibilities into three
modules under `doom/modules/workflows/`.

- `command-centre-canvas-model.el` retains each returned issue by key and
  computes visible lanes, scroll offsets, card bounds and page controls.
  Status queries run in order. If a ticket moves between queries, the later
  observation wins. The original Jira cache remains intact.
- `command-centre-canvas-paint.el` uses that geometry and a shared row grid.
  A selection change repaints the old and new cards. Scrolling invalidates
  the affected column. Data changes, resizing and a change in visible lanes
  require a full repaint.
- `command-centre-canvas.el` manages the image, input and native ticket
  details. Hit testing converts logical coordinates to device pixels once.
  Board commands are scoped to the displayed image, including the Evil Snipe
  remap. The text view keeps its own commands.

Use 4-bit [Open Sans bitmaps](../doom/fonts/open-sans/NOTICE) at 1× and 2×.
The existing BDF reader now handles greyscale coverage. Emacs decompresses
the bundled files in memory. Spleen remains available without zlib.

## Consequences

The loaded queue size and window size are independent. The board still
depends on how many issues Jira CLI returns. A failed query cannot establish
a zero count. When an active queue fails, the stale count is a lower bound.

The fonts add generated assets and a maintainer-only conversion step.
The Canvas character set remains limited. Native details and completion
preserve full text. The high-density image still consumes more memory,
so the buffer releases it on fallback. The [workflow guide](../docs/workflows.md#review-the-jira-board)
covers navigation and scaling.
