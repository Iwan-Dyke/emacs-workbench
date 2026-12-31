# 0094 — Review KNOT publication in Work Agenda

Date 2026-12-31 · Proposed · Extends [0088](0088-ground-work-agenda-in-knot.md)

## Context

An owner wants to remember how a task was completed and resume on another
machine. A KNOT push can include unrelated notes and pending commits. A task
checkbox gives no information about the scope of that publication.

## Decision

Save the optional explanation in the same revision-checked KNOT decision as
completion. KNOT advertises its input limit. Existing readers that ignore
unknown fields must never receive a completion containing a note.

Keep Agenda reads and decisions local. Use the work profile's private worker
for explicit `knot.sync/1` requests. KNOT owns Git selection, history checks,
the publication proposal and review token. Workbench presents the complete
proposal and requests confirmation in the same workspace. A successful
transfer triggers one local read. Home still reads cached counts only.

## Consequences

The owner can complete tasks offline. Moving between machines takes an
explicit transfer. Divergence, initial remote setup and legacy mixed Git
repositories stay in KNOT's existing workflow. No timer or second task
store is needed. See the [operator guide](../docs/agenda.md).
