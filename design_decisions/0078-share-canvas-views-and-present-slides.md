# 0078. Share Canvas image handling and present slides in a workspace

Date 2026-12-24 · Proposed

## Context

The Jira board, dashboards and KNOT each created and reused Canvas images.
A slide viewer needs the same image identity and predictable sizing after a
resize. The workflows differ in how they fetch data, handle input and fall
back to text.

## Decision

Extend `tools/canvas-ui.el` with image allocation, surface wrapping, display
and resize callbacks. Keep the pixel operations in `tools/canvas-draw.el`.
Reuse an image only within its owning view and at the same logical and
backing sizes. Preserve the density rules in [0075](0075-separate-jira-zoom-from-display-density.md).

Open Slides on demand in either profile. Read a saved Org file as data,
keeping subheadings off screen. Paint a single 16:9 page with a stable
palette. Use Emacs image display for a directory of exported slides.
Keep both the deck and the page in a read-only viewer buffer.

Fit the available window up to 3840 × 2160 logical pixels. A 1920 × 1080
cap used only a quarter of a 4K window. Try larger type first and retain
the previous sizes for denser pages. Keep the original Org text alongside
the layout. Resolve menu choices against unique visible titles in memory
so presenting a deck never invokes Org link handlers or evaluates code.

## Consequences

A new view can use the same drawing and repaint code without inheriting
dashboard controls. Each workflow still owns its layout and fallback.
The bitmap fonts have limited coverage, so dense or unsupported pages use
native text. The slide buffer shares one position across frames. Exported
images preserve the original slide layout but lose selectable text and
transitions. Direct office file conversion would need another dependency.

At the upper limit one Canvas needs about 63 MiB for its pixel vector on
a 64-bit Emacs. Reusing that vector across pages limits allocation during
navigation. The size limit bounds the cost on larger displays.
