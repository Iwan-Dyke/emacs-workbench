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
| Personal | `workbench-personal` | Codex | Doom dashboard or [pinned projects](project-links.md#personal-home) |
| Work | `workbench-work` | Kiro via `kiro-cli` | PACE, the team Command Centre |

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
Use `(setq workbench-dashboard-canvas nil)` for text-only Project, Repos
and Slide library headers. The delivery dashboard has its own layout setting.

## Startup order

Pin checkouts with `workbench-resume-projects` to use Resume in the existing
personal Home. Leave it empty to keep Doom's dashboard. On work, configure
`workbench-feature-links` to connect PACE to local code, decisions and
tests. See [the setup examples](project-links.md). Both are optional.

`SPC w h` returns to the named home. Work calls it `PACE` and personal keeps
`main`. Both default to `(agenda knot repos files slide-library web ai)`
after home. The `knot` entry only runs with the [personal KNOT setup](knot.md)
and `workbench-knot-startup` enabled. Listing it grants no data access.
For example, to prepare a weeknote on work and leave the full-window agent
on demand, put this in `doom/profiles/local.el`.

```elisp
(when (equal workbench/profile "work")
  (setq workbench-startup-workspaces '(agenda weeknote repos files slide-library web)))
```

The `slides` workspace opens to the [PowerPoint library](slides.md#local-powerpoints).
Use `SPC w l` to switch to it. Folders added with `a` belong to the current
profile. A custom startup list replaces the defaults. Include `slide-library`
to keep this tab, substitute `slides` to start in the viewer, or omit both
to open Slides only on demand.

Include `web` in an existing custom list to prepare the [browser](project-links.md#web-search).
Its local start page makes no requests and needs no search provider.
Omit `web` to keep the browser on demand through `SPC w b`.

For a smaller start with the local agent on demand, set
`(setq workbench-startup-workspaces '(repos files slide-library))`
in the relevant profile. This keeps Home first. KNOT, Agenda and Web
remain accessible through the keyboard.

`SPC w n` opens the current ISO week in `weeknote` at any time. `SPC n w`
visits the same note in place. `SPC w s` retries failed destinations and
opens missing ones without reordering existing tabs or restarting agents.
The new order takes effect on the next daemon start. An empty list keeps
only the profile home. Project directories sharing a tool name get a
numeric suffix so opening a tool later leaves their editors intact.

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
