# 0090. Refresh the local slide library

Date 2026-12-28 · Proposed · Extends [0080](0080-browse-local-powerpoints.md) and [0085](0085-require-trust-before-office-conversion.md)

## Context

Mixed presentation folders change as people edit and sync decks. Extensions
identify PowerPoints, but most Org and Markdown files are ordinary notes.
Opening every document for a full parse would make a large library slow
and could cause a sync client to download files.

## Decision

Use the existing isolated scanner and tree. Identify explicit deck names
from metadata. For ambiguous Org or Markdown names, inspect up to 16 KiB
for slide markers. Skip known offline placeholders. Users can disable these
reads. Cache positive and negative decisions by file revision in the library
buffer. Only chosen folder paths persist.

Coalesce filesystem events and use a periodic rescan for missed events,
unwatched folders and systems without notifications. Keep at most 128
directory watches. Only start automatic scans while the library is visible.
The controller rejects late replies and skips rebuilding unchanged rows.
Closing the library releases its scan, watches, timer and cache.

## Consequences

Existing folders gain mixed discovery without reconfiguration. Plain notes
and decks can look identical, so authors can use an explicit filename or
marker. A change beyond the watch budget can take one polling interval.
The viewer can refresh a browsing preview by title. A live presentation
stays on its current copy and Office conversion still requires explicit
trust for each revision. See the [guide](../docs/slides.md#slide-library).
