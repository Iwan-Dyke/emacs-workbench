# 0085. Require trust before Office conversion

Date 2026-12-27 · Proposed · Extends [0080](0080-browse-local-powerpoints.md)

## Context

A folder can contain downloads and shared files. Expanding a row should
never grant a document access to an Office process running as the user.
A disposable LibreOffice profile separates settings. It cannot restrict
file or network access.

## Decision

Browse metadata and open modern decks with the bounded text reader.
Offer one conversion through the viewer's existing reload command.
Show the file name and require confirmation for its current revision.
Recheck profile, preference and source metadata, including before the
private copy reaches Office. Keep active-content checks, local-only
temporary files, macro restrictions and the profile opt-out.

## Consequences

Thumbnails and graphics need consent. Legacy binary decks have no safe
text reader and stay unopened without it. A verified preview may be
reused in memory. Conversion still runs with the user's permissions and
metadata checks depend on filesystem timestamp precision. Use
[text mode](../docs/slides.md#viewing-options) for untrusted sources.
