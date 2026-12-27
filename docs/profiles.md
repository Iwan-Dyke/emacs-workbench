# Profiles

The installer creates `startup` for personal and `startup-work` for work.
Both launch the same Workbench with separate named Emacs daemons. You
can also manage them directly.

```bash
workbench personal
workbench start work
workbench restart personal
workbench stop work
```

For start, stop and restart, omitting the profile selects personal.
The [context and MCP commands](ai-context.md) use the terminal's inherited
`WORKBENCH_PROFILE` or require an explicit profile. Stop and restart refuse a daemon
with unsaved file buffers or a daemon whose state cannot be verified.
Save your work and check the original frame before retrying. Closing a
frame leaves its daemon available for reconnection.

| Profile | Daemon | Default agent | First view |
| --- | --- | --- | --- |
| Personal | `workbench-personal` | Codex | [Home](home.md), `u` for Resume |
| Work | `workbench-work` | Kiro via `kiro-cli` | [Home](home.md), `p` for PACE |

Use `SPC w p` and `SPC w a` to check the active profile and agent. Both
profiles start with Wayne Tech. `SPC w t` switches themes at runtime.
`M-x workbench-cc-open` opens Command Centre on demand. Personal defaults
to the individual view.

## Local settings

The `workbench-` daemon name chooses the profile first. Otherwise
`WORKBENCH_PROFILE` selects it, with personal as the fallback. Tracked
profile defaults load before `doom/profiles/local.el` and finally
`doom/profiles/secrets.el`. Both local files are optional and ignored
by Git. Keep account credentials in the external tool’s credential store
where possible. Copy the examples only if you have no existing overrides.

```bash
cp -n doom/profiles/local.el.example doom/profiles/local.el
cp -n doom/profiles/secrets.el.example doom/profiles/secrets.el
```

Both daemons read the same local files. A profile check keeps work settings
out of the personal session. To use separate notebooks, set `org-directory`
inside that check as well.

```elisp
(setq workbench-code-root "~/code/"
      workbench-repos-roots '("~/code/" "~/projects/")
      workbench-repos-fetch-concurrency 1
      workbench-repos-network-interval 3
      workbench-repos-fetch-timeout 60)

(when (equal workbench/profile "work")
  (setq workbench-jira-project "WB"
        workbench-jira-user "me@example.org"
        workbench-jira-status-wip "In Progress"
        workbench-jira-status-next "Next"
        workbench-jira-status-done "Done"
        workbench-jira-stale-days 14))
```

`workbench-code-root` supplies the default code tree. Override
`workbench-jira-code-root` for Command Centre or
`workbench-org-adr-scan-root` for [decision discovery](knowledge.md).
Repos uses `workbench-repos-roots` when set and otherwise scans the
Jira code root. The fetch timeout applies per checkout. The interval is
the minimum number of seconds between starts across fetch and pull commands
in one daemon. Raising fetch concurrency still respects that interval.
Pulls always run one at a time. Leave the interval positive for remote Git.
Use `(setq workbench-dashboard-canvas nil)` for a text Home and text-only
Project, Repos, Web and Slide library headers. The delivery dashboard has its own layout setting.

## Startup order

A cold launch opens **[Home](home.md)**. Both profiles keep tools
available until you select one. `SPC w h` returns to Home. Use `SPC w c`
for PACE on work, or `SPC w u` for Resume on personal. The tab list only
contains sessions you have opened.

Pin local directories with `workbench-home-pinned-projects`. Personal
Home also includes `workbench-resume-projects`. Only the latter enables
saving next steps. On work, `workbench-feature-links` connects PACE to
local code, decisions and tests. See [the setup examples](project-links.md).

An explicit list in `doom/profiles/local.el` prepares extra tabs in order
behind Home. For example, to start with PACE and Repos on work only, use

```elisp
(when (equal workbench/profile "work")
  (setq workbench-startup-workspaces '(pace repos)))
```

Existing lists keep working. The shared IDs are `agenda`, `weeknote`,
`repos`, `files`, `web` and `ai`. Use `slide-library` for the PowerPoint
library or `slides` for the viewer. They share a tab. `pace` belongs to
work and `resume` to personal. Personal [KNOT](knot.md#setup) startup
requires a grant and `workbench-knot-startup` set to `t`. When you specify
a nonempty list, include `knot` to keep that opt-in.

`SPC w s` opens missing configured entries without reordering tabs or
restarting an assistant. The new order applies on a fresh daemon start.
For Home only, set `workbench-startup-workspaces` and
`workbench-knot-startup` to `nil`. Projects that share a tool's name get
a numeric suffix so opening the tool leaves their editors intact.

## Command Centre views

Work defaults to `'delivery`. [Team delivery](delivery.md) uses workflow
cards on graphical Emacs 32 with Canvas and an expandable text tree elsewhere.
`b` opens the four-stage [Jira board](workflows.md#review-the-jira-board).
The team ID scopes the reference queues. Manage local allocations with `p`
independently of team membership. See the
[local settings example](../doom/profiles/local.el.example) for field and
status mappings.

Other values of `workbench/command-centre-view` remain available.
`'ic` selects the individual dashboard. `'team-lead` selects the original
team text view. `'jira-canvas` opens the original five-column board and
falls back to `'team-lead` without Canvas. `workbench-jira-status-review`
applies to that standalone board. Restart the affected daemon after edits.
