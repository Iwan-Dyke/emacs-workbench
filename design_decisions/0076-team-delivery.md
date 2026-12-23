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
- `delivery-report.el` builds one ordered list per workflow. Collect every
  direct child before applying the Story and Task rules so exceptions
  remain visible. Use each key once across the local plan, parent links,
  verified assignments and recent resolutions. Keep Features in the
  heading. Explicit Jira child references can join the list. An ordinary
  link, a matching name or a position in the team queue cannot.
- `delivery-pace.el` applies working-time targets before display rounding.
  `delivery-tasks.el` maps each open Task to at most one workflow using
  planning keys, parent keys and verified account IDs. Feature slots,
  concurrent Stories and active Tasks have separate limits. None of these
  calculations adds a ticket store or changes a Jira assignment.
- `delivery-session.el` guards asynchronous callbacks and stale revisions.
  `delivery-actions.el` separates local intent from issue inspection.
  `delivery-people.el` keeps Jira suggestions separate from saved members.
  `delivery-ticket.el` renders the original issue and its discussion.
  `delivery.el` owns selection, return paths and keymaps.
- `delivery-canvas.el` and `delivery-paint.el` draw responsive cards using
  the existing Canvas image, bitmap fonts, density and zoom helpers.
  `delivery-text.el` presents an expandable tree and keyboard-operable
  detail pages. Both render the same ordered tickets and type warnings.

A single team board was easy to scan by status but separated related
Stories from the people delivering them. A full tree made the relationships
clear at the cost of vertical space. Keep the summary cards aligned, expand
workflow groups independently and offer the native tree in any pane.
A quick look closes when the reader moves up to the parent. A group
explicitly expanded with Tab stays open for comparison. Workflow IDs
and ticket keys retain the reading position through refresh. Every
workflow opens inline. An empty list keeps focus on the heading so a
ticket command cannot target an invented row. Expanding needs no network
traffic. The secondary board keeps its own
navigation and the four requested delivery stages.

The dashboard borrows the parent and child movement of the
[W3C tree pattern](https://www.w3.org/WAI/ARIA/apg/patterns/treeview/)
and the progressive disclosure of
[Carbon expandable rows](https://carbondesignsystem.com/components/data-table/usage/).
A workflow stays readable on its own. The expanded report aligns metadata
across rows and stacks columns before the text becomes too small. Every
warning has a text equivalent following the W3C guidance on
[use of colour](https://www.w3.org/WAI/WCAG22/Understanding/use-of-color.html).
This is a native keyboard interface with an Emacs text fallback.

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
Keep account IDs for joins and use resolution dates as ticket evidence.
A single assignee can represent a Story shared by the whole group.
Give warnings to issues and workflow capacity. Avoid per-person ratings
and counts of days without recorded work.

The CLI lacks a project directory command. `delivery-api.el` supplies
optional read-only HTTPS requests via curl under the work profile. Jira's
[project search](https://developer.atlassian.com/cloud/jira/platform/rest/v3/api-group-user-search/#api-rest-api-3-user-assignable-multiprojectsearch-get)
offers assignable accounts on demand. Only a confirmed selection joins
the plan. A name-only entry has its own ID until explicitly linked.
The [comments endpoint](https://developer.atlassian.com/cloud/jira/platform/rest/v3/api-group-issue-comments/#api-rest-api-3-issue-issueidorkey-comment-get)
fills an incomplete thread for one open issue. Credentials and search
terms stay off the command line. Neither read runs for every ticket.

Use Jira's [issue search](https://developer.atlassian.com/cloud/jira/platform/rest/v3/api-group-issue-search/#api-rest-api-3-search-jql-get)
to read active assignments in one batch and, if needed, category-change
times for active Features and Stories missing a start. A change of
category can corroborate the start of In Progress in the team's four
stages. It cannot time a transition within that category. Prefer a
complete status history. Only attach a date when the issue key, status
and update instant match. Keep a failed read eligible for retry.

Jira supports [custom hierarchies](https://support.atlassian.com/jira-cloud-administration/docs/configure-the-issue-type-hierarchy/).
Use configured issue types and explicit direct parents. Count a Feature
once even when several participants pursue different Stories under it.
A weekday clock follows local wall time and excludes weekends. The
[metric definitions](../docs/delivery.md) specify each start and boundary.

Changes to the local plan cannot update remote tickets.
The [synthetic journey](../test/fixtures/delivery-steps.el) exercises real
Doom keymaps and daemon restart with no live Jira account.
