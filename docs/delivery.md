# Team delivery in Command Centre

Open the work profile or run `M-x workbench-cc-open` there. Start with the
people and the outcome, then follow the Feature to its Stories and Jira
evidence. Every plan change in this view is local. Jira owns issue status,
assignees, descriptions and comments.

## Try the six-person example

Run `just demo-delivery` from a synced graphical Workbench checkout with the
[behaviour test prerequisites](testing-strategy.md#doom-behaviour-tests).
The demo creates a temporary home, a separate Doom daemon and offline Jira
CLI and API responses. It discards its private plan when the frame closes.

1. On **Reconciliation**, two people are matching settlements. Use `Tab` to
   see one current Story, two ranked To Do Stories and one completed Story.
   The fifth Story is in the separate Backlog. `RET` opens the outcome.
   `v` shows the benefit to Finance. `c` jumps to the original comments.
2. Press `o`, then `j RET` for **Ingestion**. The amber `>24h` marker means
   the open Story was created more than a day ago. Read the access request,
   Platform contact and latest comment. Harper is the Jira assignee.
   Noor leads the work. Press `i` for the complete description and discussion.
   `Tab` selects a related ticket. `RET` reads it here and `q` goes back.
3. Press `o j p` for Jules in **Reporting**. Use `s j RET` to support
   Ingestion. Jules keeps a home in Reporting. Return with `o k` to see
   Ingestion with three home members, one helper and WIP of **1/1**.
4. `j n` opens Reporting's candidates. Inspect one with `RET` and return
   with `q`. Press `n` on the prepared Story to choose it. `S` previews
   starting the agreed Story locally. Confirm to reserve the slot. The
   completed Story remains Done in Jira and the new one remains To Do.
5. `t` shows the unrelated work, aged Stories, commitments and resolutions.
   `y` shows yesterday's sources by workflow. Use `j k RET` on an event
   to see its original issue and `q` to return to the same event. `u` is
   Backlog. `b` is the reference board. Use `o` to return to the overview.
6. Press `p A` and search with `/` for Jordan. Try `m j q` to preview
   Ingestion and cancel. Repeat with `m j RET` to add Jordan. The team gains
   one collaborator and the workflow still has just one active Story.

## See who is delivering

Yesterday shows every ticket Jira resolved yesterday for anyone in the
workflow. It doesn't matter whether the ticket was planned here or sits under
the Feature. Each person in the card's tree then says one of:

- `delivered 2 yesterday`
- `nothing yesterday  ·  3 working days since WB-123`
- `nothing yesterday  ·  none in 28 days`

The Yesterday column totals this: `Everyone delivered yesterday`,
`1 of 2 delivered yesterday`, or `Nothing yesterday` with the working days since
anyone in the workflow last delivered. Saturdays and Sundays don't count unless
`workbench-delivery-count-weekends` is set.

Workbench reads the last 28 days of resolutions in one request for every
linked person, using their exact Jira account IDs and Jira's own resolution
time. It reuses the Jira Cloud connection and `JIRA_API_TOKEN`, as the people
picker does, and repeats at most once per refresh interval. A name-only person
has no account, so nothing is claimed for them. If Jira can't be read the card
says `Delivery history unavailable`, never a clean record.

## Open a workflow

`RET` on a workflow opens its page. The Feature sits across the top with its
progress. Below it, cards show the active work its people hold in Jira (plus
anything planned here), then the ranked Next candidates, then recently Done
Stories. Each card shows the key, status, type, summary, owner and age. Work
outside the Feature is tagged. `j k` or `h l` move between cards, `RET` reads a
ticket and `q` returns with the same card selected. Each Feature is a card too,
at the top, and `j k` reach it the same way. `RET` on it reads the Feature. A short window lists the
same sections as a native page, and a section that does not fit says how many
more there are.

## Features come from the people

Each workflow should be working on one Feature: the one In Progress and
assigned to someone in it. Workbench reads every Feature in progress that is
assigned to the people in a workflow and links it for you. The card shows it
and its Stories, and the workflow page says `held by Mina`. Nothing is saved,
so the link follows the assignments. A Feature in To Do or Backlog is not being
worked on, so it is ignored: it neither links nor warns.

The read covers any project, so an In Progress Feature in another project counts.
It is one Jira request for the whole team, matched by exact account ID, repeated
at most once per refresh interval. When the set of Features changes, Workbench
refreshes once so the Stories of the new Feature are read straight away. If the
read fails, Features in the people's active work are used instead. A name-only
person has no account, so they cannot hold one. Only home members count, not
people who support.

**More than one Feature in progress is a warning.** The card reads
`Features DPT-1, DPT-2` with `Exception: 2 Features in this workflow` in amber.
The workflow page lists every Feature as its own amber card with who holds it
and its status (three fit, and `+1 more Feature` says how many more). The
overview header counts them, for example `1 Feature exception`. A Feature from
another project shows its title and status but no Stories, because Workbench
reads Stories in your project only. The same warning applies when you link a
Feature by hand with `F` and a person is working on a different one. A Feature
linked by hand to one workflow is never claimed by another. With no Feature in
progress, the card says `F  Link a Feature` and nothing warns.

## Choose a layout

| Layout | Best use | How it behaves |
| --- | --- | --- |
| Rows (default) | See every workflow without paging or sideways scrolling | One full-width strip per workflow, stacked top to bottom. Each card shows people, Feature progress, current work, yesterday and Next, then a tree of its people and their active work (In Progress). A card shows six lines. `Tab` lifts the limit on the selected card. |
| Cards | Compare the team at the start of the day | Up to three workflows share a row with aligned people, progress, yesterday, current outcome and Next. Move to page through more. |
| Cards with a Story branch | Talk through one Feature without losing the other workflows | `Tab` replaces the secondary lists with the selected branch. `f` opens every returned Story in the working set. |
| Native tree | Small panes, terminals, screen readers and scanning keys | `e` cycles rows, cards and tree. `Tab` expands one workflow. Move onto a child to open its evidence. Very small panes collapse the other summaries. |

Active work assigned to your people appears inside each workflow card,
grouped by person. Jira is read once per refresh for each linked person by
exact account ID, limited to the In Progress status category, so To Do,
Selected for Development and Backlog stay out. A Story with no Feature,
outside the workflow's Feature is tagged `not under this Feature` (or
`Feature KEY` when Jira returned a different parent) and still listed.
jira-cli search output omits the parent, so Workbench checks the
Feature's own Story list instead. A name-only person has no account to read, so the tree
says to link one with `p A` and `C`. Workbench never matches by display name.

Set `workbench-delivery-initial-layout` to `rows`, `auto`, `cards`,
`expanded` or `tree`. Automatic layout starts on cards with the branch closed. If a split would
show only one of several workflows it switches to the compact tree. `e`
overrides that choice in this buffer. Use a prefix argument with
`M-x workbench-delivery-tree` to resume automatic layout. Explicit zoom
or `'cards` keeps a one-card pager until a whole card cannot fit. Automatic fit and
manual zoom reuse the [Canvas sizing rules](../design_decisions/0075-separate-jira-zoom-from-display-density.md).
Native pages wrap, accept ordinary Emacs scrolling and use the active theme.
Use Doom's theme switcher when moving between light and dark themes.
Stacking themes with `load-theme` can leave the old Solaire background
under the new text colours.

## Keyboard reference

Keys are local to Command Centre, including Evil normal state.

| Task | Keys |
| --- | --- |
| Select or inspect | `j k` or arrows move. `h l` move across cards or collapse and expand the tree. `RET` opens the selection. |
| Expand, read or return | `Tab` toggles the branch. `e` switches between cards and tree. `f` shows the Feature. `q` goes back or quits at the root. `o` returns to the overview. `?` lists commands. |
| Read a ticket | `i` or `I` opens the issue in Emacs from a workflow, Story, list, evidence page or board. `RET` on evidence also opens the reader. `/` or `C-s` finds a loaded issue. `J` explicitly opens Jira. |
| Inspect evidence | `v` jumps to value, `d` to the description and `c` to comments. In the reader, `M` loads older comments when offered, `Tab` selects a related key and `RET` follows it. `q` retraces your steps. `R` reloads this issue. |
| Plan workflows | `W` creates a workflow. `w` offers rename, reorder, archive, purpose, lead, WIP limit, exception, outcome, release and clearing Next. `F` links a Feature by key. Clear the field to unlink. |
| Allocate people | `p` opens People. `a` adds a name. `A` browses Jira. On a person, `m` or `RET` picks a home, `s` picks temporary support. Use `j` and `k` to move, `RET` to confirm or `q` to cancel. The last row can clear an existing allocation. `L` names a lead. `D` forgets a person after confirmation, only when they have no home or support. It never changes Jira. |
| Find a Jira account | `/` searches by name in the picker. Clear the search to see the project list. `[` and `]` change range. `R` retries. `C` connects a selected account to a name-only entry after confirmation. |
| Plan work | Outside People, `a` associates existing work. `n` shows the selected workflow's ranked candidates. `n` again nominates the highlighted Story. `S` starts the agreed work after confirmation. No automatic pull. |
| Check the team | `y` yesterday, `t` team signals, `N` team Next, `u` separate Backlog, `b` [reference board](workflows.md#review-the-jira-board). The graphical board uses its own keys. `q` returns to workflows. |
| Size or refresh | `-`, `+` or `=`, `0` shrink, enlarge or fit. Canvas supports pinch and Mac Command shortcuts. `r` redraws cached data. `R` requests a refresh. |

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
        workbench-delivery-initial-layout 'auto   ; or 'cards, 'expanded, 'tree
        workbench-delivery-initial-zoom nil        ; automatic, or e.g. 85
        workbench-delivery-feature-types '("Feature")
        workbench-delivery-story-types '("Story")
        workbench-jira-status-backlog "Backlog"
        workbench-jira-status-next "Next for development"
        workbench-delivery-todo-statuses '("To Do" "Todo" "Next for development")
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

A person can have one home and support another workflow. Moving a lead
out of their home removes that lead role. The list of people without a
home makes it easy to allocate capacity. It carries no performance judgement.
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

The picker and incomplete comment threads use `curl` with the work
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

All counts use distinct issue keys in the visible Jira scope. Team queries
use the configured project and optional team ID. Linked Features and
explicit current work use project-scoped keys, independently of formal
team membership. Permissions can limit what the CLI returns.

| Signal | Definition and source |
| --- | --- |
| Active workflows | Workflows with at least one current item divided by all unarchived workflows. An empty plan is distinct from a failed read. |
| Workflow WIP | Local outcomes plus current issue keys until verified Done, including a local start and unplanned In Progress Stories under linked Features. Count each key once across workflows. The top denominator is `workbench-jira-team-wip-limit`. Each card has its own limit, initially one. A Feature that is In Progress in Jira counts as the workflow's one item until a Story under it is started, so a workflow working on its Feature reads `1/1`. It never adds to started work, and starting the first Story is not blocked by it. Two Features in progress read `2/1` and show as over the limit. People, support and candidate Stories add no slots. |
| Feature progress | Direct Jira children matching the configured Story types. Done, In Progress and left use Jira's status category when returned and the configured status names otherwise. Left includes To Do and Backlog. The bar uses all returned direct Stories as denominator. Unmapped statuses are shown separately. Incomplete families suppress totals. |
| Decision and dependency notes | Current issues with a non-empty mapped field or section. `t` quotes the original words. A note describes recorded context only. Neither a link nor an old timestamp changes the Jira stage. |
| Next and Backlog | Multiple To Do Stories in ascending Jira Rank, with one optional local nomination. The team queue reads the To Do category, excludes Backlog and matches the configured names. The Feature queue uses its own ranked children. `u` lists the team Backlog separately. A local start stays at its actual Jira stage in Feature totals. |
| Prepared | A fresh ranked candidate with both a stated value and acceptance criteria. Blank and placeholder text such as TBD do not qualify. This checks presence only. Open a candidate for full fields if the search result lacks evidence. A missing queue or uncertain WIP prevents a start. |
| Outside workflows | Team In Progress keys outside current workflow work and linked Feature parents. The reference board counts all issues in its Jira queues, including parents. Its Team and Board gauges compare those raw counts with their configured limits. |
| Yesterday | Resolutions from the prior Jira calendar day for current keys or direct Stories of linked Features. If none are returned, show an actual recent comment or the last update from that day when available. These events describe the current plan. They cannot reconstruct historical staffing or all edits. Match the optional time zone to Jira for calendar grouping. |
| `>24h` | Strictly more than 86,400 seconds since Jira creation on an open Story. This is lifecycle age, including time waiting to start. It can flag a To Do Story before anyone starts it. The team list excludes Backlog. |
| Inactivity | Elapsed time since Jira `updated`. Work older than `workbench-jira-stale-days` (default 14) is highlighted. Comment age uses the latest actual comment's creation time and author separately. An old timestamp is a prompt to ask a question. |
| Time in status | Only the last transition into the current status from a complete returned changelog. Otherwise shown as unavailable. No delivery time or ETA is inferred from issue age. |
| Due next 7 days | Visible non-subtask issues outside Done with a due date from today's start through the next six dates in Jira's time zone. Open the ticket for its exact date when supplied. |
| Done past 7 days | Visible non-subtask issues currently in the Done category with `resolved` from `-7d` through `now()`. Work closed without a resolution date is absent. This measures resolved issues of all top-level types. It is neither story points nor a count of people. |
| Freshness | Last complete collection across requested queues and evidence. A partial result, failed worker or age beyond the five-minute default interval is labelled. Unknown counts use `—` or `?`. `100+` or another `+` count is a lower bound from a capped read. |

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
direct Stories, up to five pages of 100. A repeated page, missing parent,
wrong type or failed page marks the family read incomplete. List commands
without paging are capped at 100 results by the supported CLI. The API can
return fewer results because of permissions or server limits.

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
- On an existing linked installation, apply the patch to the matching
  checkout with `git apply --check /path/to/emacs-workbench-delivery.patch`
  then `git apply /path/to/emacs-workbench-delivery.patch`. Skip this step
  when the files are already present. No new Doom package is required.
  Save buffers before `just restart work`. Use `just work` to open a frame.
- For a view-only rollback set `workbench/command-centre-view` to
  `'jira-canvas` inside the work guard and restart work. For a full patch
  rollback, check `git apply -R --check /path/to/emacs-workbench-delivery.patch`
  before applying `git apply -R /path/to/emacs-workbench-delivery.patch`.
  Remove any explicit `'delivery` override. Restart work. Both methods
  preserve the private plan.

See [the design decision](../design_decisions/0076-team-delivery.md) for
sources and [test instructions](testing-strategy.md#doom-behaviour-tests)
for the regression suites.

## Read a Feature or Story in full

`RET` on any card opens its evidence. `i` (or `RET` again) reads the original
issue: Workbench asks Jira for it when you open it, and keeps it until the next
refresh sees the issue change.

In a graphical Emacs the page opens with a drawn header. It shows the type and
key, a coloured status pill (green Done, blue In Progress, red Blocked), the
title, the owner's avatar and chips for priority, created and updated age, due
date and when it was resolved. The updated chip turns amber when the ticket is
stale. A Feature adds one bar that splits its children into done, in progress
and the rest, with the counts under it. In a terminal the same facts appear as
text lines.

Below the header the page is text, so it scrolls, searches and copies:

- **Description.** Headings are larger, bold and in the keyword colour, and the
  two biggest levels carry a rule, so sections such as Goal, Value and Context
  are easy to find. A bold label ending in a colon (`**Value:**`) gets the same
  colour. Text wraps at 100 columns however wide the window is. Bullets hang
  under their text and change shape when nested (`•`, `◦`, `▪`). Code is shaded
  and never wrapped. A link shows its text and the site it goes to, such as
  `↗ confluence.example`, not the whole address. Lines an author broke by hand
  in the middle of a sentence are joined, while breaks after a full stop or
  colon, and before a list, are kept.
- **Children** (Features). Grouped as In progress, To do, Backlog, Done and
  Discarded. Each is a link: `TAB` moves to the next and `RET` reads it. Stories
  come from the Feature's Story list. If its children are another type, such as
  Sub-tasks, Workbench uses the statuses Jira returns with the Feature.
- **Comments**, with `M` for older ones, then any linked issues.
- **A header line** with the key, type, status, owner and title appears once the
  drawn header has scrolled out of view.

Jira Cloud stores a description as a structured document, not markdown.
Workbench converts it to markdown, so headings, lists, nested lists, code,
quotes, tables, links and bold or italic text keep their shape. The page styles
them with your theme: headings in the keyword colour, code in the string colour,
links with their address in brackets after them. A plain-text description from
an older Jira is shown as written.
