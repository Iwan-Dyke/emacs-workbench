# 0068. Scope layouts to frames and workspaces

Date 2026-12-21 · Proposed

## Context

Two graphical clients can share a Doom workspace and its terminal. A saved
window configuration belongs to the frame that created it. A popup keyed
only by workspace can restore the other client’s layout. A buffer name alone
also cannot establish ownership or prove that a process is still running.

## Decision

Keep the project directory and terminal identity with the workspace. Save
popup layouts and their displayed buffers by frame and workspace together.
Use frame-local Files positions and an explicit fallback after the last
client closes. Handle Dirvish updates in the frame that owns the changed
window. Allow one pending resize per Repos or Command Centre buffer.
Restore each window’s checkout, ticket or image position independently.
Recheck the available width after a window changes buffers or a client
closes.

Split the main editing area for project agents. Check both minimum widths
before asking for an explicit size. If the pane cannot fit, leave both
editors and running terminals intact.

Track Workbench-owned project buffers by role. Use persp-mode’s rename
and close hooks to move or release their names and registry entries.
Check process liveness on reuse. Keep an exited terminal as a transcript
when available. Preserve the original window configuration when displaying
a tool fails or the user quits.

## Consequences

A shell can stay live across two clients while each client returns to its
own editors. The narrowest visible terminal pane limits the shared process
width. Views also fit the narrowest visible window, so a larger client can
show a compact view while another client has a split.

Rerun `just test-behaviour personal files-frames` after changing frame
hooks or upgrading Dirvish or persp-mode. Cross-daemon session restoration
remains outside this decision, as in [ADR 0013](0013-start-clean-and-defer-session-restore.md).
