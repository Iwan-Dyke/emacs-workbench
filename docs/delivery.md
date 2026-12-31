# Team delivery in PACE

**PACE** stands for Planning, Allocation, Commitments and Evidence. On
work, press `p` on [Home](home.md) or `SPC w p` anywhere to start or resume
the team workspace. `SPC w h` leaves it running. The dashboard opens with
one folded card per workflow. Scan the people, Feature, current ticket,
yesterday and Next. The right side separates working time from the last
comment and issue update. Jira owns the facts. The local plan owns the
choices about who works together and what to pull next.

## From dashboard to report

- **Scan the team.** `j` and `k` move through workflow headings and
  expanded tickets in display order. They stop at both ends. On a heading
  `i` or `I` reads the Feature and its comments inside Emacs. If several
  Features are linked, choose one. Without a Feature, it reads the
  workflow's current item if available.
- **Open a workflow.** `RET`, `l` or `O` on any heading expands the same
  inline list and selects its first ticket. A workflow with no Stories
  can still have Tasks or other work. With no tickets, the heading keeps
  focus and the row explains how to add work or retry an incomplete read.
- **Read a ticket.** `i` opens the original in Emacs. `RET` or `l` on a
  ticket shows its evidence. `q` returns to the selected ticket. `h` or
  `q` on a ticket goes back to the workflow and closes a temporary look.
- **Compare workflows.** `Tab` pins a group open or folds it. `h` folds
  the selected pinned heading. `Shift-Tab` toggles the full report.
  On Canvas, click a disclosure arrow to toggle one group. `q` at
  workflow level folds the report before quitting.
- **Investigate.** `t` lists type violations, timing exceptions, outside
  work, commitments and recent resolutions. `T` filters to open Tasks
  in this workflow. `u` opens the separate team Backlog.

Look first for a breached time limit or an unexpected active ticket type.
Tickets past target and stale open work follow, ahead of routine work and
ranked Next. An old update is a reason to check in, never a judgement
about effort. A Task can breach its open-time limit while still in Next.
Rows show type, Jira status, assignee, timing or readiness, last visible
comment and update. Narrow panes stack the metadata. Scroll with the
wheel or Page Up and Page Down. Canvas keeps the workflow heading in
view while scrolling a long list.

In Matrix, red marks a confirmed time or type violation. Look for the
red count, the violation label and the thin bar beside the ticket.
Amber highlights cautions such as a missed target, a Feature over range
or incomplete data. The green outline follows keyboard selection.
The text view keeps the labels and uses the same signals.

**Today and yesterday** appear at the end of the list. `H` jumps to the
first earlier completion from the rolling last seven days. Press `H` again
to fold that group. This affects just the selected workflow. The Feature
totals, WIP, team throughput and `/` search retain their own scopes.
Jira resolution timestamps and dated Jira query results establish the
window. A comment or last edit cannot establish when a ticket finished.
The report shows a count when dates cannot be verified. Older tickets
stay out of the list. The seven-day clock ends at the last collection,
and the day boundary follows the Jira timezone. Use `R` to update it.

Folding and navigation use the existing snapshot. Workflow IDs and ticket
keys preserve selection across refreshes. If a ticket leaves the workflow,
focus returns to the heading. Folds live only in this buffer.

## Try the six-person example

Run `just demo-delivery` from a synced graphical checkout with the
[behaviour test prerequisites](testing-strategy.md#doom-behaviour-tests).
The demo uses a temporary home, a separate Doom daemon, a disposable plan
and synthetic Jira CLI and API responses.

1. On **Reconciliation**, press `l i` to read the shared settlement
   Story and its benefit to Finance. Press `c` for the comment.
2. Press `q h j l i` to inspect the ingestion Story. Its recorded dependency
   is a request for access. Compare the verified working time with the last
   comment. Noor is the local lead and Harper the Jira assignee. The
   same tree flags `WB-211` as a Sub-task outside the approved types.
3. Press `q h T`. Two active Tasks under the same workflow exceed its
   limit. One is past a working day. Inspect it with `i` and return with
   `q q`. The Feature still consumes one slot.
4. Press `j p` to select Jules in **Reporting**. Use `s j RET` to support
   Ingestion. Jules keeps a home in Reporting. Press `o k` to see Ingestion
   with three home members and one helper. Jira ownership and status stay
   unchanged.
5. `j n` opens Reporting's candidates. Inspect one with `RET` and return
   with `q`. Press `n` on the prepared Story to choose it. `S` previews
   starting the agreed Story locally. Confirm the start. The previous
   Story stays Done in Jira and the new one remains To Do until Jira changes.

## How work joins a workflow

`F` records a Feature key. A Feature in progress in this project assigned to
a linked home member also appears automatically, using exact Jira account
IDs. An explicit link wins over a person's assignment elsewhere. Supporting
members contribute Story capacity without importing their home Feature.
Name-only members participate locally. Workbench never infers a Jira
identity from a name. More than one active Feature is an exception.
If Jira changes a linked Feature to another type, the heading asks you
to check the link. Use `F` to change or clear it. The original key remains
in your private plan until you choose.

The Feature stays in the heading. Its inline list includes planned work,
direct children of every type, mapped Tasks and explicit Jira child
references such as Sub-tasks. Each project key appears once. The local
plan takes precedence over a parent link, then a verified home account.
Active assignments and resolutions from the past seven days visible
only through home accounts carry **Also assigned**. These do not reserve
Feature WIP. A Jira link or a place in the general team queue alone
cannot add a ticket. Backlog stays in `u`.

**Type violation** means Jira returned a type outside the workflow rules.
PACE accepts `Story`, `Task` and `Bug` below a Feature. A Bug keeps its
Jira status, update age and comments without starting a Story or Task
clock or taking a Story or Task slot. A Spike or Sub-task stays visible
with a type warning. Missing type data shows **Type unknown**.

Use `workbench-delivery-extra-ticket-types` in the work profile to allow
additional types without a clock. Use `workbench-delivery-story-types`
only for types that follow the Story rules.

A Story belongs under its direct Jira Feature parent.
A current local Story is reserved in the plan while still showing its real
Jira status. If Jira puts it under another planned Feature, check the
allocation before starting more work.

Only issues of type `Task` count towards the Task rule. A local planning
key takes precedence, followed by a parent Feature or one of its direct children.
An unparented Task can follow a verified home account. A supporting role,
matching display name, subtask or hyperlink cannot reserve another slot.
A Task under an unrelated parent stays outside the planned workflow.
An overdue Task can be waiting in To Do. It only occupies active capacity
when in progress or explicitly started locally.

### Route tickets by summary

`workbench-delivery-workflow-routes` sends tickets whose summary matches a
pattern to one named workflow, whoever is assigned. Each entry is
`(REGEXP . WORKFLOW-NAME)` and the first match wins. A routed ticket
appears only in that workflow: its Task slot, ticket list, Next choices
and recent resolutions. An explicit local start still takes precedence.
A route to a missing or archived workflow is ignored, so work never
disappears. Matching is case-sensitive. Keep organisation-specific
patterns in `doom/profiles/local.el`.

```elisp
(when (equal workbench/profile "work")
  (setq workbench-delivery-workflow-routes '(("\\`OPS - " . "Operations"))))
```

## Choose a layout

`rows` is the default dashboard and report on Emacs 32 with Canvas. `e`
cycles stacked workflows, the earlier side-by-side cards and native text.
`P` shows assignments in rows or text, and a ticket preview in the
side-by-side layout. `f` opens a filtered list of Stories. `b` shows
the reference Jira board with Backlog, Next for development, In Progress
and Done.

Use `-`, `+` and `0` to shrink, enlarge and restore automatic sizing.
Zoom and display density are independent. The report favours readable
rows and vertical scrolling. When only 75% would fit, automatic sizing
switches to native text. You can still explicitly choose 75%. Terminals
and non-Canvas builds also use the tree. Explicit `auto` retains the earlier cards
and switches to a native tree when a split would show only one card.
The `expanded` preset shows the earlier cards and a ticket preview.

## Keyboard reference

Keys are local to Command Centre, including Evil normal state.

| Goal | Keys |
| --- | --- |
| Scan workflows | `j k` or arrows follow visible rows, `i` or `I` on a workflow reads the Feature |
| Inspect [local code, decisions and tests](project-links.md#work-feature-links) | `C-c e` on a workflow or confirmed direct child, `t` traces a mapped symbol, `q` returns to PACE |
| Open inline | `RET`, `l` or `O` on a heading enters tickets. On a ticket, `i` reads it and `RET` shows evidence. `h` or `q` goes up |
| Build a report | `Tab` toggles one section, `Shift-Tab` toggles all, wheel or Page Up and Page Down scroll |
| Explore | `T` workflow Tasks, `t` team signals, `y` yesterday, `f` Stories, `P` assignments |
| Completion history | `H` show or fold earlier completions within the last seven days |
| Inspect | `/` or `C-s` finds a loaded ticket, `v` value, `c` comments, `d` description, `M` older comments, `Tab` next link, `RET` follows it. Only `J` opens Jira externally |
| Plan | `W` create, `w` rename, reorder, archive, change limit or exception, purpose or local outcome, release or clear Next. `F` links or clears a Feature. `a` associates current work |
| Choose next | `n` candidates, `n` again to nominate, `S` confirm a prepared local start. `N` team Next, `u` Backlog, `b` [board](workflows.md#review-the-jira-board) |
| Allocate | `p` People, `a` add name, `A` Jira directory, `m` move home, `s` support, `j k RET` choose and confirm, `L` lead, `D` forget an unallocated entry |
| Directory | `/` search, `[` and `]` change range, `C` connect a local name to a selected account |
| Display | `e` layout, `- + 0` zoom or fit, `r` redraw, `R` refresh, `q` back, `o` overview, `?` help |

## Set up a real plan

Keep existing Jira CLI authentication. Both daemons load
`doom/profiles/local.el`. Merge only the necessary settings under the
work check. Leave the example field ID commented until you know the
actual Jira field ID. Restart the work daemon after changing settings.

```elisp
(when (equal workbench/profile "work")
  (setq workbench/command-centre-view 'delivery
        workbench-jira-project "WB"
        workbench-jira-user "me@example.invalid"
        workbench-jira-team-name "Example team"
        ;; Set workbench-jira-team-id here to scope board queries to a team.
        workbench-jira-team-wip-limit 3
        workbench-delivery-default-limit 1
        workbench-delivery-initial-layout 'rows
        workbench-delivery-initial-zoom nil        ; automatic, or e.g. 85
        workbench-delivery-feature-types '("Feature")
        workbench-delivery-story-types '("Story")
        workbench-delivery-extra-ticket-types nil  ; e.g. '("Research")
        workbench-jira-status-backlog "Backlog"
        workbench-jira-status-next "Next for development"
        workbench-delivery-todo-statuses '("To Do" "Todo" "Next for development" "Selected for Development")
        workbench-jira-status-wip "In Progress"
        workbench-jira-status-done "Done"
        workbench-delivery-queue-order "Rank"
        workbench-delivery-ready-depth 12
        workbench-delivery-time-zone "Europe/London"))
;; Optional, inside the same work check
;; (setq workbench-delivery-fields '((:value . "customfield_12345")))
```

Create each workflow with `W` and link its Feature with `F`. Direct Stories
already In Progress appear automatically. If the team has no Feature yet,
attach current work with `a` or set a local outcome with `w`. A purpose
describes the workflow and consumes no WIP. A local outcome counts as work.
Release it before starting a ticket. A WIP exception requires a reason.
A Jira change can take a workflow over its limit. The view exposes that
work and lets you record the reason with `w`.

If a nominated Story drops out of the returned Next queue, the card
flags the old choice and shows the other ranked candidates. Check its
actual status with `/`. Use `n` to choose again or `w` to clear the old
choice. A Jira change never rewrites the saved plan.

### Add someone without an account ID

Use `p a` and enter a name. The new person appears under **No home workflow**
with a private local ID. Press `m`, select a home with `j` or `k` and press
`RET`. This path works offline.

Use `p A` to choose from Jira Cloud. Only people you confirm enter the
plan. Selecting an existing account moves that person. If you started
with just a name, highlight their verified Jira entry and press `C`.
Choose the local person and confirm. Their home, support and lead roles
follow the account. Workbench never links people by name. Duplicate names
show their IDs for disambiguation. You never have to type an ID.

A person can have one home and support another workflow. Either
workflow can name them as its lead. Moving out of a workflow, as home or
support, removes that lead role. The list of people without a
home makes it easy to allocate capacity. In a narrow Canvas card a plus
before a name marks temporary support.

`P` shows Jira assignments separately from workflow membership. A person
listed with no active Jira assignment can still be sharing a Story. Where
available, the last resolved issue under a linked account is shown by key
and date. This tells you which ticket to inspect. It cannot establish who
did the work or when they contributed.
Archiving releases local allocations and retains the archived record.
No command in this view transitions, assigns or comments on Jira issues.

### Jira Cloud access

The directory uses Jira Cloud's [assignable user search](https://developer.atlassian.com/cloud/jira/platform/rest/v3/api-group-user-search/#api-rest-api-3-user-assignable-multiprojectsearch-get)
for the configured project only. It requires Browse Projects. Assignable
people may include colleagues outside your team and exclude others.
Jira filters after selecting a range of up to 100 accounts, through the
first 1,000. Even an empty range can have matches in the next one. If
your site requires a search term, use `/`. One result page is reused in
memory for the dashboard refresh interval. A failed search labels cached
results or offers verified assignees from issues opened here.

The picker, assigned work, timing, history and incomplete comment threads
use `curl` with the work
daemon's existing Jira Cloud connection. Workbench reads simple top-level
`server`, `login`, `installation` and `auth_type` settings from an absolute
local `JIRA_CONFIG_FILE` or `$XDG_CONFIG_HOME/.jira/.config.yml`
(normally `~/.config/.jira/.config.yml`). The CLI's `JIRA_SERVER`,
`JIRA_LOGIN`, `JIRA_INSTALLATION` and `JIRA_AUTH_TYPE` overrides apply.
Only HTTPS Atlassian Cloud sites and the Cloud ID API gateway are accepted.
Requests use `JIRA_API_TOKEN` with basic or bearer authentication, or
`~/.netrc` for basic authentication. Never put a token in this checkout.

Keychain-only CLI authentication, custom domains and Jira Data Center are
outside this optional REST path. The CLI ticket reader and name-only
allocation remain available. No startup or scheduled directory scan runs.

## What each signal measures

A working day means 24 hours of Monday to Friday wall time in
`workbench-delivery-time-zone`, or Emacs local time when unset. Set it to
the Jira account's time zone. Weekends pause these clocks, including across
daylight saving changes. Public holidays, shifts and lunch breaks have no
special treatment. `workbench-delivery-count-weekends` concerns resolution
history only. It cannot change these limits.

| Work | Start and stop | Target | Investigation threshold |
| --- | --- | --- | --- |
| Feature | Latest verified entry to In Progress while active | 5 working days, range 3–7 | Over range only after 7 days. Work under 3 days can still be in its early stages |
| Story | Latest verified entry to In Progress while active | 1 working day | Past target after 1 day. Violation strictly after 2 days |
| Task | Jira creation while open, including Next and Backlog | 1 working hour | Past target after 1 hour. Violation strictly after 1 working day |

The thresholds use unrounded durations. A Story started on Friday at
10:00 reaches one day on Monday at 10:00 and two on Tuesday at 10:00.
It becomes a violation after that instant. Updating the description,
commenting, assigning a helper or nominating the next Story never restarts
a clock. Completed items have no open-work warning. Workbench does not
infer the duration of completed work from its last update.

An exact transition from complete Jira history takes precedence. Otherwise
Workbench uses `statuscategorychangedate` only for the In Progress category,
on the same issue, status and update revision. This measures time in the
category if Jira groups multiple statuses there. A missing or inconsistent
timestamp shows `Start unknown` or `Creation unknown`. Local starts reserve
capacity, but a Story in To Do has no Jira progress clock. `t` lists unknown
clocks and verified exceptions separately. A plus indicates a lower bound,
and `—` or `?` means the count could not be verified.

All counts use distinct keys visible to the current Jira account. Team
queries use the configured project and optional team ID. Linked work can
include other people in the same project.

| Signal | Definition and source |
| --- | --- |
| Active workflows | Workflows with current Feature capacity in use divided by unarchived workflows |
| Feature WIP | One slot per active Feature, including all its active and locally started Stories together. An active Feature still occupies one slot between Stories. Standalone planned work and a local outcome each use a slot. Tasks have a separate limit. The denominator is the workflow limit, initially one. The team header uses `workbench-jira-team-wip-limit` or the sum of workflow limits |
| Story capacity | Active and locally started Stories compared with distinct home and supporting participants. A shared Story and up to one Story per participant are both valid. Unallocated people add no capacity. This check makes no claims about individual effort |
| Task capacity | Active Tasks compared with one across the entire workflow. More than one is flagged independently of age. Recording a local exception requires a reason. A Jira change can exceed the limit without a local edit |
| Timing totals | Distinct active workflow Stories over two working days and visible open Tasks over one working day. The latter includes unmatched team Tasks. `t` also lists Features beyond seven working days |
| Type violations | Each distinct workflow ticket of a known, unapproved type counts once, including Also assigned. Completed tickets count only with evidence of resolution in the past seven days, even when folded. The team list in `t` uses the same snapshot. Missing types are unknown |
| Workflow completions | Done tickets linked to the workflow, including children. Resolution dates take priority. If the CLI omits them, PACE can use linked-account history or positive Jira date-window matches. The collector reuses yesterday and team queries and can add at most two scoped key-only queries for missing dates. Opening or folding a group reads the cached snapshot |
| Feature progress | Direct children of configured Story types. Jira category or configured status determines Done, In Progress and left. Left includes Next and Backlog. A partial family read suppresses totals. `i` on the Feature shows the breakdown |
| Next and Backlog | Direct To Do Stories and Tasks in Jira rank order, with one optional local nomination. Without a Feature the card identifies team queue suggestions. A type warning can appear on a To Do ticket outside the candidate list. `u` keeps Backlog separate. Local choices never change Jira board counts |
| Prepared | A recently verified ranked candidate with stated value and acceptance criteria. Empty or placeholder text does not qualify. This checks presence only. Inspect the full ticket if a search omitted fields |
| Outside workflows | Distinct team In Progress issues outside planned items, mapped Tasks, workflow Features and their reported children. Also assigned work remains outside until associated. The secondary board has its own raw Jira counts |
| Yesterday | Prior calendar day in Jira for current keys, linked children and verified resolutions of linked home accounts. `y` also shows recorded comments or updates for current work. Current allocations cannot reconstruct historical staffing |
| Resolution history | The optional assignment view uses the latest resolution visible in a 28-day read of linked home accounts. The workflow summary counts distinct issues resolved yesterday or gives the last resolution date or age. This age counts dates after resolution through today, skipping weekends by default. A partial read cannot establish absence |
| Issue age | Elapsed calendar time since Jira creation. The ticket header can show this alongside a shorter weekday clock |
| Inactivity | Time since `updated`. Open issues beyond `workbench-jira-stale-days`, normally 14 calendar days, show Stale. Last comment uses the latest visible comment's own creation time and author. Neither timestamp proves how much work took place |
| Evidence | `t` shows quoted decisions and dependencies recorded on current issues. A note or an old timestamp never creates a delivery stage |
| Due next 7 days | Non-subtasks outside Done with a due date from today's start through the next six calendar dates in Jira |
| Done past 7 days | Non-subtasks in Done with a resolution date in the rolling seven days ending now. The count includes all returned top-level types. Closed work without resolution dates is absent |
| Freshness | Time of the last complete shared collection. Partial data, failure and an age beyond the refresh interval are flagged separately. The default interval is five minutes. Optional history and ticket reads report their own availability |

## Evidence and limits

`workbench-delivery-fields` maps exact Jira field IDs to `:value`, `:customer`,
`:outcome`, `:acceptance`, `:action`, `:dependency`, `:decision` or `:helper`.
A returned mapped field wins over a description section.
`workbench-delivery-headings` maps those same keys to case-insensitive
headings, including Value, Business Benefit, Problem, Acceptance Criteria
and Dependencies. The parser reads plain text, Jira wiki headings and
Atlassian Document Format. `d` shows the rendered source and field IDs.
`J` opens the original. The implementation uses no LLM or external summary service.

One asynchronous refresh reads the existing board queues, personal WIP and
bounded date searches. One ranked search covers all linked Features and
all direct children, up to five pages of 100. A repeated page, missing
parent, wrong Feature type or failed page marks the family read incomplete.
The supported CLI caps unpaged lists at 100 results. The API can
return fewer results because of permissions or server limits.

One project-scoped search reads up to 100 open Tasks, oldest first. Its
scope is the configured team, linked Features and their direct children,
current planning keys and active Tasks of linked people. Without a team ID
the query stays with the linked work. Without either scope Task counts are
unavailable. A capped result is incomplete.
Workbench retains summaries and the latest comment timestamp and author
for scanning children, without keeping every comment body.

For up to 30 linked accounts the Cloud connection reads active assignments
and child references in one project-scoped request. The tree uses children
returned by these reads. It never recursively requests an entire project.
CLI-only installations can fall back to one exact-account search per person.
A separate bounded search reads the last
28 days of resolutions for the linked accounts. Changed active Features
and Stories missing starts share at most one Cloud search for status,
category-change time and update version, up to 100 keys. Cloud timing
is optional. A failed or stale response cannot supply a new start.

Current work and nominated Stories take priority in one batch of up to
100 additional keys, with remaining capacity for WIP and previews. Verified
unchanged items reuse their fields and comments. Opening an issue can read
one full original using `jira issue view KEY --raw`. Some CLI versions omit
custom fields, comment bodies, dates, account IDs or history from searches.
Evidence shows up to three chronological excerpts, each at most 520 display
columns. The `i` reader shows every returned body in full, in time order.
If the raw issue omits comments or returns a partial thread, a single
[comment request](https://developer.atlassian.com/cloud/jira/platform/rest/v3/api-group-issue-comments/#api-rest-api-3-issue-issueidorkey-comment-get)
asks for the newest 50 visible comments. Each `M` requests one older page.
Gaps, changed totals or duplicate IDs leave the thread marked partial.
When Jira supplies IDs for comments or status history, Workbench checks
that each entry in that collection has a distinct ID. For example, `7`
and `"7"` identify the same event. A complete CLI result can omit IDs
or return empty strings for all of them.
Combining comment pages always requires IDs. Inconsistent history leaves
time in status unknown.
Only an explicit empty array with a zero total means no comments.
A partial page has no verified latest comment. A failed read says
**Comments unavailable**. `Value not recorded` means the returned evidence
had no value statement. Missing issue data is labelled unavailable.

## Storage, installation and rollback

- A private local JSON file holds allocation, IDs, issue keys, roles,
  order, limits and planning text. It lives under
  `$XDG_STATE_HOME/emacs-workbench/work/delivery/` or
  `~/.local/state/emacs-workbench/work/delivery/`. The filename is a hash
  of profile, project and team ID. Changing those settings selects another
  plan. `workbench-delivery-state-directory` can override the root.
- The directory uses mode `0700` and the file `0600`. Saves validate the
  plan, lock it, check the revision's content hash and rename a temporary
  file in place. `M-x workbench-delivery-reload` reads an external edit.
  `M-x workbench-delivery-recover` prompts before restoring the previous
  `.bak` and preserves replaced bytes as `.replaced`. Keep all three private.
  Jira exports, descriptions and comments stay out of the plan.
- On a linked installation, update the Workbench checkout to a revision
  containing `doom/modules/workflows/delivery-report.el`. No additional
  package or plan migration is required. Save buffers before running
  `just restart work` and use `just work` to open a frame.
- For a view-only rollback set `workbench/command-centre-view` to
  `'jira-canvas` inside the work guard and restart work. For a full rollback,
  back up your private plan and local edits, restore the previous Workbench
  revision and profile overrides, then restart the work daemon.
  Older versions may reject a saved workflow with several current Stories
  because they counted every ticket as a separate slot.

See [the design decision](../design_decisions/0076-team-delivery.md) for
sources and [test instructions](testing-strategy.md#doom-behaviour-tests)
for the regression suites.

## Read a ticket in full

Use `i` or `I` from the relevant workflow or ticket row. `RET` on a
ticket opens evidence, and `RET` again reads the original issue. The full
reader caches the result until the issue changes.

The graphical header shows the key, title, type, status, Jira owner,
priority, dates and update age. On a Feature it includes a progress bar
and counts for its direct Stories. The terminal shows the same facts
as text. When the graphical header scrolls out of view a short header
keeps the key, status, owner and title visible.

The text below the header supports normal search, scrolling and copying.
Workbench preserves headings, lists, links, code and quotations from
Atlassian Document Format. Plain descriptions remain readable as supplied.
Prose wraps at 100 columns and code keeps its line breaks.

- Use `d` for the description and source fields.
- Child links are grouped by stage, including a separate Backlog. If the
  children are another type, such as Sub-tasks, the reader uses the
  statuses supplied with the parent. Press `Tab` to visit a linked issue
  and `RET` to read it inside Emacs.
- Use `c` for comments and `M` for an older page. Links to related issues
  follow the discussion.
