# 0076. Organise Command Centre around shared outcomes

Date 2026-12-23 · Supersedes the work profile default in
[0072](0072-jira-canvas-board-for-work.md)

## Context

A group may share one Story. Jira's assignee and team fields cannot tell
a lead which people are working together, who is temporarily helping or
which Story they intend to take next. The old board also fetched no
comment evidence. The older Team Lead collector issued one issue request
for every In Progress item.

## Decision

Use the [delivery view](../docs/delivery.md) for work. Keep the Command
Centre buffer, refresh generation, worker, timer ownership and personal
Org cache. Split the implementation by responsibility.

- `delivery-plan.el` validates pure changes on a copy. `delivery-store.el`
  commits the new revision locally before the UI publishes it. Plan
  identity is scoped to profile, project and team. Jira content stays in
  the existing in-memory dashboard snapshot.
- `delivery-stories.el` and `delivery-data.el` read ranked direct children,
  visible queues, personal work, time windows and changed evidence in
  batches. `delivery-evidence.el` quotes structured fields and headed
  sections. `delivery-model.el` joins that evidence to the plan by key.
- `delivery-session.el` guards asynchronous callbacks and stale revisions.
  `delivery-actions.el` separates local intent from issue inspection.
  `delivery.el` owns selection, return paths and keymaps.
- `delivery-canvas.el` and `delivery-paint.el` draw responsive cards using
  the existing Canvas image, bitmap fonts, density and zoom helpers.
  `delivery-text.el` presents an expandable tree and keyboard-operable
  detail pages. Both render the same model and ordered Story groups.

A single team board was easy to scan by status but separated related
Stories from the people delivering them. A full tree made the relationships
clear at the cost of vertical space. Keep the summary cards aligned, expand
one branch on command and offer the native tree in any pane. The secondary
board keeps its own navigation and the four requested delivery stages.

## Evidence and tradeoffs

Atlassian documents [parent queries, due and resolution dates](https://support.atlassian.com/jira-software-cloud/docs/jql-fields/)
and [calendar and subtask functions](https://support.atlassian.com/jira-software-cloud/docs/jql-functions/).
Use explicit parent links. A linked issue, a subtask or the same assignee
alone cannot establish a Feature relationship. Missing or uncertain
results must remain visible.

The inspected Jira CLI revision sends its
[raw list through a typed representation](https://github.com/ankitpokhrel/jira-cli/blob/67df550c222d074cc9edb1be9c75b5aa8d7ef9f2/internal/cmd/issue/list/list.go#L136-L141).
Its [issue fields](https://github.com/ankitpokhrel/jira-cli/blob/67df550c222d074cc9edb1be9c75b5aa8d7ef9f2/pkg/jira/types.go#L65-L129)
may omit custom values, history or account IDs. The
[raw issue command](https://github.com/ankitpokhrel/jira-cli/blob/67df550c222d074cc9edb1be9c75b5aa8d7ef9f2/internal/cmd/issue/view/view.go#L70-L93)
can retrieve a single original on demand. The
[search implementations](https://github.com/ankitpokhrel/jira-cli/blob/67df550c222d074cc9edb1be9c75b5aa8d7ef9f2/pkg/jira/search.go#L12-L34)
differ in pagination support. A repeated page cannot prove a total.
Time in status requires an actual transition. Yesterday's evidence uses
the plan as it exists now, so it cannot reconstruct previous allocation.

The design adds private planning state and requires a supported Jira CLI.
It avoids an additional Jira client, credential store, model service and
diagram runtime. Changes to the local plan cannot update remote tickets.
The [synthetic journey](../test/fixtures/delivery-steps.el) exercises real
Doom keymaps and daemon restart with no live Jira account.
