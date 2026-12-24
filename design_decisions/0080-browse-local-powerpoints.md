# 0080. Browse local PowerPoints in the Slides workspace

Date 2026-12-24 · Proposed · Extends [0078](0078-share-canvas-views-and-present-slides.md)

## Context

Decks live in several existing folders. Opening each file during search
would slow down the editor and could cause a sync client to fetch every
presentation. PowerPoint layouts also include graphics that the Org and
Slidev painters cannot reproduce from extracted text.

## Decision

Keep two buffers in the same `slides` workspace. The library uses the
shared Canvas header and selectable Emacs rows. Store the folders chosen
in each profile, scan their metadata on demand and filter the in-memory
index by path. File paths identify rows, including duplicate deck names.
Search all matches and draw one page at a time.

Open only a selected file. Use the existing async job owner for discovery,
conversion and page rendering. The local Python reader follows OOXML slide
relationships and skips hidden slides and notes. For graphics, convert a
private copy to PDF with a disposable LibreOffice profile. Check the page
count against the reader when possible. Rasterise requested pages locally
with Poppler and display them through the existing image viewer. Keep the
last six page images and release the preview with its owning buffer.

## Consequences

Users can keep their folder structure and switch between a deck and the
same search result. Workbench can read modern deck text without Office.
The library cannot search inside presentations. Legacy files need the
graphics tools. Font substitution and static export can change the result.
A temporary Office profile isolates settings but provides no security
boundary for untrusted documents. See [Slides](../docs/slides.md) for the
trust model, shortcuts, optional dependencies and recovery.
