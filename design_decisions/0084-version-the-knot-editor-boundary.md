# 0084. Version the KNOT editor boundary

Date 2026-12-27 · Proposed · Extends [0077](0077-native-knot-workspace.md)

## Context

An editor update could quietly change the meaning of a query, attach a
quotation to the wrong occurrence, or mistake a write failure for a retry.
Library internals and exception wording can change independently of Emacs.

## Decision

KNOT publishes `knot.text/1` in `knot.interfaces.text_client` and its
packaged `text_client.js`. KNOT owns verification, citation locations,
query semantics, note identity, conflicts and writes. Workbench validates
the version and capabilities, projects the results for local views and
keeps its own request framing. A missing location stays unknown.

Test an exact KNOT package against synthetic revisions in the
[release gate](../docs/testing-strategy.md#release-gate). Replace the pin
only after exercising both entry points. Reject over-budget snapshots as
a whole and retain the previously verified model with a stale warning.

## Consequences

Users of this optional integration update KNOT first. Older installations
stop with [setup instructions](../docs/knot.md#setup). The contract grants
no new access. Transfers have a finite budget, while building a verified
model can require more memory. Large datasets may need KNOT directly.
