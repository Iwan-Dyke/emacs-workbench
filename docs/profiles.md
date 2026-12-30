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

Use `SPC e p` and `SPC e a` to check the active profile and agent.
`M-x workbench-cc-open` opens Command Centre on demand. Personal defaults
to the individual view.

## Moving between screens

Drag a window to another screen or reconnect your dock. Workbench adjusts
each graphical frame independently, including Matrix Terminal in a desktop
window. Both profiles use this automatically. Keep `GDK_SCALE` and
`GDK_DPI_SCALE` commented out in `bin/workbench.local`. They affect every
GTK window sharing a daemon. Maximisation is separate.

Workbench uses the screen that holds most of the window. It estimates
density from resolution and physical size, taking existing desktop font
scaling into account. On a typical unscaled 32-inch 4K monitor this gives
about 150%. A wide screen does not imply high density. If dimensions are
missing, Workbench keeps the native font except on high-resolution panels
with at least 2,000 pixels on the short edge. A desktop reported as a
single combined fallback display keeps the native font.

Home, PACE and other dashboards follow the resulting text size. Your
buffer zoom stays in place. On Home and PACE, `0` returns to automatic
fit. A real terminal controls its own font.

If one screen still looks off, run `M-x workbench/show-display-scale` on
it. The command reports the monitor, resolution and actual row height.
You can override inaccurate monitor information in `doom/profiles/local.el`.
The monitor name takes precedence over the resolution. Each number
multiplies the original desktop font size. Use `1.0` to keep it unchanged.

```elisp
;; Optional examples. Use the exact name or resolution shown on your screen.
(setq workbench-monitor-scales '(("DP-1" . 1.15) ((3840 2160) . 1.5)))
;; To leave every display at the desktop's native size instead
;; (setq workbench-monitor-scaling nil)
```

After installing this update or changing local settings, save your work
and run `workbench restart personal` or `workbench restart work` once for
each running profile. Moving windows afterwards needs no restart.

## Themes

Press **`SPC e t`**, type part of the theme name and press Enter. Both profiles
start with **Matrix / Graphical** unless you [set a different default](#remember-a-theme).
If you forget the shortcut, press `SPC ?` and search for `theme` or a name
such as `Professional`, `Matrix`, `Batman`, `Arkham`, `Empire` or `Doctor Who`.

| Matrix / Graphical (default) | Professional | Matrix / Terminal |
| --- | --- | --- |
| [![Green Canvas tiles on black](images/matrix-graphical.png)](images/matrix-graphical.png) | [![White Home with black text and a mint selection](images/professional.png)](images/professional.png) | [![Green text menu on black](images/matrix-terminal.png)](images/matrix-terminal.png) |
| `workbench-matrix` | `workbench-professional` | `workbench-matrix-terminal` |

Type `prof` in the picker for **Professional**. It uses white backgrounds,
black text and light green selections. In Magit, added lines are mint and
removed lines are grey. Warnings use bold text and errors add an underline.

| Wayne Tech | Imperial | TARDIS OS / Twelve |
| --- | --- | --- |
| [![Blue-black Home with a Batcomputer and an ice-blue selection](images/home.png)](images/home.png) | [![Black Home with a red fleet schematic and targeting brackets](images/imperial.png)](images/imperial.png) | [![Deep blue Home with amber dials and cyan traces](images/tardis.png)](images/tardis.png) |
| `workbench-wayne-tech` | `workbench-imperial` | `workbench-tardis` |

Wayne Tech pairs bright ice blue with blue-black panels inspired by Arkham's
detective displays. Its Batcomputer screens and fingerprint are static artwork
drawn locally. They use no sensor or system data.

Open a screenshot to see it at full size. On a graphical Emacs 32 build
with Canvas, Home draws these details at the window's scale. The illustration
shrinks or disappears before it can crowd your controls. Project dashboards,
Repos and PACE use the same colours and emblems. A terminal or a build without
Canvas keeps the theme colours and uses the text layout.

The picker changes every frame of the current profile. It preserves open
shells, your selection and each dashboard's `Ctrl-c v` preference. If you
had chosen text for one dashboard, press `Ctrl-c v` there to restore automatic
layout after choosing a graphical theme.

### Matrix themes

Type `graphical` for phosphor green on black with Canvas tiles, diagrams
and icons. Slides and image previews retain their original colours.
Type `terminal` for text rows and keyboard hints even in a desktop window.

Terminal uses text for PACE, the KNOT graph, slide titles and available
slide text. It skips automatic media previews, thumbnail jobs and trusted
renders. To see the artwork, switch to Graphical and reopen the deck with
`RET` to use a [saved export](slides.md#keep-the-original-layout). Use `g`
to request a [one-time Slidev or PowerPoint render](slides.md#viewing-options).
Explicit file visits, exports and web image choices remain yours.

### Run inside a terminal

```bash
workbench terminal personal
workbench terminal work
```

This opens Home in the calling terminal using the profile's usual daemon.
Omitting the profile selects personal. Use `Ctrl-x Ctrl-c` to detach the
client. Run the command again to reconnect. The terminal always uses text.
Choose a graphical theme in a shared daemon to keep Canvas in desktop windows at
the same time. `Ctrl-t` still toggles your popup shell inside Workbench.

### Remember a theme

`SPC e t` lasts for the current session. To start Work in Professional
and keep Personal in Matrix / Graphical, add this to your untracked
`doom/profiles/local.el`.

```elisp
(when (equal workbench/profile "work")
  (setq workbench/default-theme 'workbench-professional))
```

Use any of the theme identifiers under the screenshots. The change takes
effect the next time the profile's daemon starts. Remove the override to
restore Matrix / Graphical.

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
available until you select one. `SPC w h` returns to Home. Use `SPC w p`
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
`repos`, `files`, `web` and `ai`. Use `slide-library` for the presentation
library or `slides` for the viewer. They share a tab. `pace` belongs to
work and `resume` to personal. Personal [KNOT](knot.md#setup) startup
requires a grant and `workbench-knot-startup` set to `t`. When you specify
a nonempty list, include `knot` to keep that opt-in.

`SPC e s` opens missing configured entries without reordering tabs or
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
