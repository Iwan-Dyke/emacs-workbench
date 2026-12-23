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
| Personal | `workbench-personal` | Codex | Doom dashboard |
| Work | `workbench-work` | Kiro via `kiro-cli` | Team Command Centre |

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
      workbench-repos-fetch-concurrency 4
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
Jira code root. The fetch timeout is in seconds per checkout.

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
