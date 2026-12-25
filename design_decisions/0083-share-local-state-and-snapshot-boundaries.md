# 0083. Share local state and snapshot boundaries

Date 2026-12-25 · Proposed

## Context

Several views write small private documents, collect asynchronous results
and restore an editor when closed. A worker may complete during input.
A view can close or a file can change while a result is pending. The
previous ownership checks differed by workflow.

## Decision

Share the [low-level mechanisms](../docs/architecture.md) for private
files, one-response processes, window recovery, project paths and
frame-local return routes. Each workflow retains its validation and
recovery policy. Record an owner before sending data and revalidate it
when installing a result.

Publish local Git and KNOT snapshots to consumers. Keep a single PACE
refresh owner. Split delivery evidence from folding and selection.
Resume and Feature links reuse those snapshots inside Home. A KNOT
preview explicitly names the saved revision. Web search takes only
typed input and needs separate approval on work.

## Consequences

Readers and painters can be tested independently. A failed repaint no
longer invalidates a verified snapshot. Strict module checks and isolated
test runs add time. Cooperative locks and metadata checks still depend
on filesystem behaviour. Long-running motion and paced Git operations
keep their own cancellation and scheduling rules.
