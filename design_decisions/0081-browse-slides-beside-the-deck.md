# 0081. Browse slides beside the deck

Date 2026-12-25 · Proposed · Extends [0080](0080-browse-local-powerpoints.md)

## Context

Presentations can have identical names in different folders. A presenter
should be able to open one, inspect the visible slide titles and pick a
page without losing their place in the library.

## Decision

Build a tree from the existing scan. Cache directory membership per scan
and sort order. Search still returns direct matches across all files.
Use full paths for branches and a path plus a visible slide index for
each page. Display titles can repeat.

Keep a single unfolded deck. It borrows the verified viewer's public pages,
including its hidden-slide exclusions, order and failure handling. Opening
a folder never starts an import. Page changes move an overlay independently
of the browsing cursor. Only the active viewer owns conversion and rasters.

Reuse the library and viewer buffers. Mark the preview window so Doom can
restore the pair after a workspace switch. Close it only when both panes
still display the expected buffers. In narrow windows, keep the outline
available on demand and remember the originating row for the return trip.

## Consequences

Folder expansion is local to the running library. Only configured roots are
saved. Expanding another PowerPoint releases the previous preview when the
new one is ready. Searching keeps its original metadata-only cost and scope.
See [Slides](../docs/slides.md#local-powerpoints) for navigation and limits.
