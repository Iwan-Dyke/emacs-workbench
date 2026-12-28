# 0088. Ground Work Agenda in KNOT

Date 2026-12-28 · Proposed · Extends [0084](0084-version-the-knot-editor-boundary.md) and [0087](0087-open-workspaces-from-home.md)

## Context

Personal commitments can be scattered through handwritten pages, including
pages that have no other material to curate. A later page edit can change a
summary or page number. Rewriting an imported note to tick a box would change
the evidence. Creating an Org copy would require resolving two independent
sets of decisions.

## Decision

Extract candidates during the existing supervised notebook review. Publish
one derived, source-pinned note per candidate through the existing KNOT
approval path. `workbench-action/1` identifies the page and quoted span.
Use the explicit work grant and the pinned `knot.text/1` API to read that
span locally. Keep interpretations separate from the transcription. The
user decides ownership of uncertain suggestions, priorities and completion.

Keep decisions in a single ordinary Markdown checklist per dataset. Use
the current action revision and expected checklist revision on a write.
Only the work Agenda controller owns pending requests and the last verified
projection. Both renderers consume the same data. The Home tile reads
counts from memory. The Org schedule and its Jira refresh remain available
as a separate view.

## Consequences

Closing or restarting Emacs preserves decisions. A changed title or page
number retains the same identity when document, page and normalised quoted
words match. The same task on a different page needs human judgement.

Each decision checks a fresh local KNOT snapshot. Concurrent edits can
require an explicit refresh and retry. The checklist is intended for one
owner per authorised dataset. Unexpected checklist structure or invalid
evidence disables decisions instead of overwriting source data. No new
listener, model connection, capture job or sync mechanism is required.

See the [Work Agenda guide](../docs/agenda.md).
