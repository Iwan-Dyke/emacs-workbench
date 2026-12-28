# Notes, Jira and design decisions

Workbench uses `org-directory` for the agenda, captures, weeknotes, generated
files and the Org-roam database. It defaults to `~/org/`. To move it, set
`org-directory` in `doom/profiles/local.el` before starting the daemon.
The installer initialises the default tree only when it is absent. If you
use your own tree, keep `jira.org` and `.org-roam.db` out of version control.

## Daily use

| Task | Command |
| --- | --- |
| Open or resume the [KNOT workspace](knot.md) | `SPC w n` |
| Resume [Work Agenda](agenda.md) with a work KNOT grant, or Org Today otherwise | `SPC w d` |
| Open Org Today directly | `o` in Work Agenda or `M-x workbench-org/open-today` |
| Choose another agenda view | `M-x org-agenda`, then `s` for stale tickets, `w` for weeknotes or `i` for inbox |
| Open this week’s note | `SPC w t` resumes Weeknote. `SPC n w` opens this ISO week's note here and creates `weeknotes/` as needed |
| Capture | `SPC n c`, then `n` for a note, `d` for a decision or `m` for a meeting |
| Link to a node | `SPC n i` |
| Find a node or inspect backlinks | `SPC n f` or `SPC n b` |
| Open the Jira export on work | `SPC n j` |
| Index project decisions | `SPC n d` |

## Jira refresh

Opening Work Agenda alone starts no Jira collection. Use `o` to visit Today.

Workbench includes Jira in Today and offers the stale view only when
this profile has both a Jira user and a project. After the export changes,
returning to a hidden Workbench Today view refreshes it. Use `r` to rebuild
a visible agenda. Another custom agenda remains untouched.

Both daemons still default to the same Org tree. If both use Jira, set
distinct `org-directory` values in the ignored local profile settings
before opening them. Separate directories also isolate the Org-roam
databases and discovery indexes. Nothing migrates existing notes or exports.

Configure Jira CLI separately and set your project and user in
[local profile settings](profiles.md). Starting on [Home](home.md) leaves
Jira idle, even when configured. Command Centre and Org share one cache
per daemon. PACE owns periodic collection while open, including while
hidden. If Today or a manual timer still needs updates when PACE closes,
the Jira timer takes over. Closing the last client stops automatic work.
A manual refresh can still complete. The default interval is five minutes.

[Team delivery](delivery.md) shares only your personal In Progress queue
with the Org export. Moving or supporting a workflow, choosing a Story and
starting it locally never change an assignee or add a ticket to your agenda.
Feature WIP, ticket type warnings, Task limits and weekday clocks are
calculated in memory. Expanding a workflow shows its Jira children and
other assigned work without creating Org tasks. Folds live in the Command Centre
buffer and survive refresh. The private plan lives outside Org and the
checkout. The dashboard reads
fields and comments into memory and leaves them out of the plan. Use `i`
to inspect a ticket inside Emacs. `p a` adds a local name, while `p A`
opens the [project account picker](delivery.md#jira-cloud-access).

Each successful queue updates independently. A successful empty result
clears that queue. An unavailable queue retains its last good data and
freshness timestamp. The export contains your active tickets, with Jira
keys as Org IDs. The stale view shows tickets older than the configured
threshold, 14 days by default.

Use `M-x workbench-org/sync-jira` to refresh the export from the cache.
If the active queue is stale, this also requests fresh data. Use `R` in
the overview to request a full collection. In the ticket reader and
project picker `R` retries just that read.

## Design decisions

Discovery checks direct children of `workbench-org-adr-scan-root` for
`design_decisions/` and reads Markdown decisions in stable order. It
skips symlinked projects, decision directories and files. Each project
gets `projects/<project>-adrs.org`. Existing IDs stay linkable when a
decision disappears from a directory that still exists. These entries
get a `STALE` tag. Removing the whole directory leaves its index alone.

## Generated files and recovery

Treat `jira.org` and `projects/*-adrs.org` as generated indexes. Keep
personal notes in separate files and link to the generated nodes.
Workbench skips modified visiting buffers and recognises saved changes
to its current export format across restarts. It stages a replacement in
the destination directory, preserves file permissions and follows stable
symlinks. Workbench rechecks the target, existing Emacs locks and saved
text just before replacement.

If another editor holds a lock, finish that edit and retry the sync.
Doom normally disables file lock creation. Other editors’ unpublished
changes are invisible when there is no lock. Use separate `org-directory`
values for profiles with different Jira accounts, and avoid simultaneous
writers to the same export.

If Workbench reports local edits, save the content you need in a separate
file. Move the edited export aside and close its visiting buffer. Then
run `M-x workbench-org/sync-jira` or `SPC n d` to recreate the index.
Keep the backup until you have checked the new file. Older exports
without a checksum are recognised by structure, so preserve any personal
edits in those files before the first refresh.
