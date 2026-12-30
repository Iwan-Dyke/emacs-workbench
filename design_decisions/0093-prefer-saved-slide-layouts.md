# 0093 — Prefer saved slide layouts and require approval to run Slidev

Date 2026-12-30 · Proposed · Extends [0092](0092-preview-slides-without-running-projects.md)

## Context

Local readers can present public words and pictures offline. They cannot
recover a web theme, Vue component or PowerPoint master from that outline.
Rendering a Slidev project executes code with the user's permissions.

## Decision

Keep ordinary opens passive. Prefer an adjacent PDF or numbered PNG set
with an unambiguous name, matching visible page count and current timestamps.
Retain the source outline and explain rejected exports. Keep a direct file
opener for standalone exports. Never use a fileless KNOT note as a project.

For a saved Markdown file, `g` can request one confirmed Slidev export.
This supersedes 0092's restriction on starting Node only for that action.
Use an installed CLI without package installation. Keep the worker private,
validate the saved revision on both sides of the process boundary and release
the stage on cancellation, replacement or close. Reuse the Office PDF reader
and raster cache. Use PNG pages when Poppler is unavailable.

Chromium creates a Unix socket below the private stage. When the configured
temporary path is too long, only an approved browser export may use a
short, private stage in sticky `/tmp`. The same viewer owns its cleanup.

## Consequences

The normal path works offline and needs no project execution. An approved
project can still read files or use the network. Static pages cannot
reproduce animations. Metadata checks cannot prove semantic identity or
detect every change to imported files. The presenter should check the
original export, especially when a deck includes notes or hidden material.
