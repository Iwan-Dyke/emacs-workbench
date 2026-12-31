# 0095 — Route tickets to a workflow by summary

Date 2026-12-31 · Proposed · Extends [0076](0076-team-delivery.md)

## Context

Some teams raise operational requests as unparented Jira Tasks with a
fixed summary prefix. PACE places such a Task in its assignee's home
workflow. A person who splits their time between two workflows then sees
every request in the wrong place, and the other workflow cannot claim
them without a Feature. The prefix is organisation-specific and cannot
live in the public repository.

A workflow lead also had to be a home member. A person who supports a
workflow part-time could not lead it.

## Decision

Add `workbench-delivery-workflow-routes`, a list of `(REGEXP . NAME)`
pairs matched case-sensitively against the ticket summary. A match sends
the ticket to the live workflow called NAME and removes it from every
other workflow. The route applies to Task allocation, the ticket list,
Next candidates and the recent-resolution history. An explicit local
start keeps precedence. A route to a missing or archived workflow is
ignored. The value is set in the private `local.el`.

Allow a supporting member to lead a workflow. Ending that support, or
moving home, clears only the lead role the person no longer qualifies for.

## Consequences

Routing is a convenience over a name, not a Jira relationship, which ADR
0076 otherwise avoids. A renamed ticket moves on the next refresh. The
option is off by default, so existing plans behave as before. A summary
can be edited by anyone in Jira, so a route is only as reliable as the
team's naming habit.
