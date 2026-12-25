# 0082. Render thumbnails for visible slides

Date 2026-12-25 · Proposed · Extends [0081](0081-browse-slides-beside-the-deck.md)

## Context

Several slides can have the same title. A small picture helps a presenter
recognise a chart or diagram. Using the viewer's full-size page images for
the tree would compete with page turns and evict recently presented slides.

## Decision

The viewer owns conversion, the verified PDF and full-size pages. The
library borrows that PDF for one separate Poppler job at a time. It requests
up to eight adjacent visible pages, using their original page numbers even
when a file is missing. A private batch directory identifies the request.
Closing or replacing the outline invalidates the request and its results.

Reserve space in each native Emacs row and replace it in place. A thumbnail
and its title share a click target, keyboard selection and return location.
Keep up to 48 recent small PNGs, releasing native images on eviction.

## Consequences

Indexing stays independent of Office. Thumbnails depend on successful
graphical conversion. Users can keep browsing by title while images load,
switch to compact rows or return to a previously evicted page at the cost
of rendering its thumbnail again.
