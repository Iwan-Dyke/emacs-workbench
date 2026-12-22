# 0072. Show the Jira board in the work profile with a canvas strip

Date 2026-12-22 · Superseded by [0073](0073-draw-the-whole-jira-board-on-the-canvas.md)

## Context

The work profile opened the team-lead view, a list of tickets by queue.
It does not show the board shape or the team rules at a glance: five
columns, one ticket in progress per team (two at most), nine in progress
overall, and the two-week rule for tickets with no movement. Emacs 32 adds
a `canvas` image type that Elisp can draw into pixel by pixel. It has no
text drawing, and Emacs 31 and terminal frames do not have it. Jira
changes still go through `j` in a terminal ([ADR 0064](0064-extract-shared-jira-fetch-module.md)).

## Decision

Add the view `jira-canvas` and select it in `profiles/work.el`. It is a
hybrid. A canvas strip at the top draws a band, a count bar and one age
cell per ticket for each of Backlog, Next, In Progress, Review and Done,
plus a gauge for work in progress against the team's absolute maximum
(`workbench-jira-team-wip-limit`): amber at the limit and red above it.
Age cells turn red after the stale threshold.
Below the strip, ordinary text rows list each ticket with its key, summary,
assignee and age, using the same buttons as the other views, so `RET`, `Tab`
and `R` behave as before.

Layout and pixels are pure functions of the board data, so batch tests
cover them. The view needs a graphical frame and the `canvas` image type;
otherwise `workbench-cc--effective-view` falls back to `team-lead`. The
refresh builds one pixel vector, copies it into the existing canvas and
refreshes it once. The data child collects five list queries and skips
per-ticket comment lookups. The view does not change tickets.

## Consequences

Work users on Emacs 32 see the board shape and rule breaches without
reading rows. Emacs 31, terminals and daemons without a graphical frame
see the previous team view. The strip uses fixed colours rather than theme
faces, and canvas cannot draw labels, so column names live in the text
rows. Each refresh costs two more Jira queries than the team view. Cells
cap at 20 per column. Drawing and the canvas refresh are only checked by
eye in a graphical Emacs 32.
