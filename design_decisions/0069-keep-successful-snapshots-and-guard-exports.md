# 0069. Keep successful snapshots and guard exports

Date 2026-12-21 · Proposed

## Context

The [Jira cache](0064-extract-shared-jira-fetch-module.md) serves two
consumers. A team view can succeed while a personal queue fails. A delayed
child can finish after a manual refresh. Org may already have a visiting
buffer with changes when a successful refresh arrives.

## Decision

Assign a monotonically increasing request number at the start of collection.
Publish a successful queue only when it is newer than the last
successful request for that field. Track freshness per queue. An explicitly
empty queue clears it. An omitted field or an error preserves the previous
value and timestamp. Limit dashboard updates to the current buffer and
request.

Send trusted worker forms through a local pipe. Use one owner per operation
key, cancel obsolete operations and release the key before invoking a
callback. Keep collection separate from display and file writes.

Use the same update function for Jira and decision indexes. Skip modified
buffers. Check the stored digest against the saved text, including its
header. Recognise earlier formats conservatively. Write changed content
beside the destination. Recheck the resolved filename, published Emacs
locks, visiting buffer and previous text. Preserve permissions and rename
into place.

## Consequences

A failed provider cannot silently turn an agenda into an empty list. A
successful provider can clear the last ticket. Each new data source must
define how it reports an empty result and a failure.

The digest detects edits to generated text. It provides no authentication
or interprocess locking. Two daemons writing to the same Org directory
can still race. Use separate directories when profiles serve different
accounts. See [recovery instructions](../docs/knowledge.md#generated-files-and-recovery).
