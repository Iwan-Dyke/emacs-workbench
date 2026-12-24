# 0079. Rasterise slides at their display size

Date 2026-12-24 · Proposed · Extends [0078](0078-share-canvas-views-and-present-slides.md)

## Context

Emacs 32 Canvas displays an ARGB vector. Enlarging the packaged bitmap
fonts in integer steps exposed visible squares in large titles. The stage
needs crisp edges at projector sizes and a way to use existing Slidev
material without starting a web application from a deck.

## Decision

Keep fast bitmap faces for the existing controls. Let the shared drawing
toolkit accept outline faces, using the same 4-bit coverage runs as the
bitmap fonts. Rasterise paths with quadratic curves and even-odd fills at
the backing resolution. Compute only the glyphs used and bound the size
cache. Use a 16:9 stage and cap the vector at 3840 × 2160. Respect the
[Mac transform constraint](0075-separate-jira-zoom-from-display-density.md).

Read saved Org and a documented subset of Slidev Markdown into public
pages. Layouts only consume values, strings and numeric tables. The
viewer never evaluates deck code, imports Slidev projects or renders
remote components. Users can open trusted Slidev PNG exports for precise
web styling. Use the same painter for an explicit local export of
native decks. Keep the original page selection and submit only opaque
RGB pixels to the encoder.

## Consequences

Both viewers and future Canvas tools can use these primitives without
a browser or a system font installation. The bundled font subsets cover
a limited set of characters. Unsupported glyphs or complex formatting
use readable text. More elaborate Slidev features require the upstream
exporter and static images lose interactions.

A 4K pixel vector occupies about 63 MiB on a 64-bit Emacs. Export
temporarily uses a separate reusable surface and an RGB buffer.
It requires Python 3 and runs synchronously. The target directory
appears only after every public slide has rendered successfully.
