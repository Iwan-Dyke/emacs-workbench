# Resume projects and follow a Feature

[Home](home.md) opens Resume in a personal workspace. Feature links open
inside PACE on work. Neither runs tests or grants access to an assistant.
Their Canvas headers summarise ordinary Emacs rows that also work in a terminal.

Keep the examples below in the ignored **`doom/profiles/local.el`** on
your machine. Replace the fictional paths and IDs with values from the
appropriate profile. Use independent code and Org directories if both
daemons run on one machine. Follow [profile setup](profiles.md) before
moving any notes. A daemon name alone does not isolate shared folders.

## Personal Home

```elisp
(when (equal workbench/profile "personal")
  (setq workbench-resume-projects
        '("~/code/northstar" "~/code/studio/atlas" "~/code/tools/atlas")))
```

1. Pin individual, existing local Git checkouts. Home lists up to three
   pinned or recent roots. `u` on Home or `SPC w u` opens the full Resume list.
2. In a pinned project workspace, open a file already on disk. Press
   `SPC P m` and type a short next step, up to 160 characters. For example,
   “Test the route fallback when the network drops”. This replaces the
   previous step for that checkout. File contents are never recorded.
3. Press `SPC w u`. Resume lists recent saved steps first, then the
   other pins in your order. It disambiguates checkouts with the same name.
   `RET` reuses the project and opens the saved file and line. An edited
   buffer stays at its live position. Without a step the first eligible
   unsaved file takes precedence over the project dashboard.
4. Press `D` and confirm to remove the selected step. This leaves the
   checkout, its files and its pin intact. If the file has moved you can
   still remove the step. To unpin, edit the list in your profile.

* **Projects** counts distinct configured local paths. Missing checkouts
  remain visible. **Saved steps** counts those pins with a stored step.
  **Unsaved files** counts distinct, eligible modified files in live
  buffers. Those edits disappear from the count after a cold restart.
* The branch, tree changes, stash, ahead and behind figures come from
  the latest local [Repos snapshot](workflows.md#check-multiple-repositories).
  Local tracking refs may lag the server. A failed refresh is marked stale.
  Saving a step or finishing a scan updates Resume immediately if visible
  or when you return to it. `r` rereads the snapshot without launching Git.
  Use `SPC w r` then `r` to scan the roots again.
* Resume stores up to 50 steps as versioned JSON at
  `$XDG_STATE_HOME/emacs-workbench/personal/resume.json`, defaulting to
  `~/.local/state/emacs-workbench/personal/resume.json`. Each record has
  the checkout, relative filename, one-based line, save time and typed
  text. Use ordinary project descriptions without secrets. Writes are
  locked and replaced atomically with mode `0600`. Resume refuses corrupt
  or newer-format files. A missing file on first use is normal.

## Work Feature links

Select a workflow on the PACE overview and press **`C-c e`**. If more than
one Feature is linked, choose one. From a Story, the parent must be a
linked Feature. A missing parent sends you back to the heading. `i` still
opens Jira evidence inside Emacs. `q` returns to the selected PACE row.

```elisp
(when (equal workbench/profile "work")
  (setq workbench-feature-links
        '((:team "example-team" :key "WB-10" :root "~/code/ledger"
           :scan-decisions t
           :links ((source "src/settlement.py" 8 "Calculate the difference" "reconcile")
                   (decision "design_decisions/004-units.md" 1 "Use minor units")
                   (test "tests/test_settlement.py" 4 "Full refunds balance"))))))
```

Use the exact configured `workbench-jira-team-id` and issue key. Repeat
the entry with another checkout to cover multiple repositories. A link
contains its kind, relative path, one-based line and label. Only a
`source` can have an optional final symbol. With the symbol under point
in the saved source, `t` invokes [Trace](code-maps.md) on demand. Trace
has its own optional prerequisites. `RET` works without it.

**Code links, decisions and test links** count distinct mapped, available
locations in each category. `Not run` means this view has no test result.
A matching file or symbol does not prove behaviour. `Unavailable` means the
path needs attention. An unmapped Feature shows an explicit empty state.

`:scan-decisions t` optionally reads the first 500 bytes of up to 24 saved
Markdown files in `design_decisions/` per checkout. It skips the index and
mapped files. Exact, case-sensitive key mentions in headings appear under
**Possible matches** and stay out of the counts. No repository-wide text
search runs. Omit this option for explicit links only.

The title, Story totals and refresh state come from the current PACE
model. Partial data keeps its warning. `r` reads that model and local
paths again. Use PACE's `R` to refresh Jira. Opening a location rechecks
the mapping, project, team and Feature. Moving the Feature or closing
PACE invalidates the link. This command never changes Jira or the plan.

## Shared controls

| Keys | Action |
| --- | --- |
| `j`, `k` or arrows | Move one logical row |
| `RET` or click | Visit the selected location |
| `t` | Trace a linked source symbol |
| `D` | Remove a personal next step after confirmation |
| `r` | Reread the local view |
| `+`, `-`, `0` | Change or reset scale |
| `C-c v` | Toggle Canvas and text |
| `q` | Return to the original live buffer |

Use absolute paths or `~/` for local checkouts. The resolver rejects
remote paths, linked roots, linked files, paths through nested checkouts,
hidden entries and sensitive filenames. The additional
`workbench-context-exclude-regexp` also applies. File visits use normal
Emacs hooks and project settings. Only open trusted projects.

## Web search

Press `w` on Home to open the local Web start page or resume a page.
The first visit contacts no site. If you want the tab open at startup,
include `web` in your [startup list](profiles.md#startup-order).
No new packages or browser process are required.

Press `SPC w w` to open or resume Web. Click the address field or press `a` to
type a site such as `example.org` or a search such as `GNU Emacs`. Each
request opens a new tab. A link followed with `RET` stays in its tab.
Press `q` to return to the workspace you came from. Your tabs and reading
positions stay available for this session.

| In Web | Action |
| --- | --- |
| `SPC w w` | Open or resume Web |
| `SPC w b` | Go to the start page from within Web |
| `a`, `C-c l` | Search or open a site. Bare domain names use HTTPS |
| `o` | Open a complete HTTPS address without searching |
| `/` on home or `SPC s w` anywhere | Search explicitly, even for URL-shaped text |
| `j`, `k`, `RET` on home | Select and run an action. Clicks also work |
| `b`, `M-p`, `M-n` | Choose a tab, go to the previous tab, or go to the next tab |
| `1` through `9` on home | Jump to a tab in creation order |
| `TAB`, `S-TAB`, `f` | Next link, previous link, or find a link by name |
| `RET`, `T` on a link | Follow here, or open the HTTPS link in a new tab |
| `H`, `L`, `r` | Back, forward, reload |
| `C-s`, `R`, `M-I` | Find text, toggle reader view, toggle images and reload |
| `m`, `B`, `D` | Save or remove this page, choose a bookmark, or remove a selected bookmark on home |
| `C-c y`, `C-c e` | Copy the full page URL, or open the page in the external browser |
| `?` on a page | Find a browser command by name and see its shortcut |
| `x`, `q` | Close the current tab, or leave Web with the tab open |

Use `C-c v` on home to switch between Canvas and plain text. Pages
reflow in narrow windows. In a small split, open the **…** menu for
controls that no longer fit. The status line shows the HTTP code when
EWW supplies it and previews the link at point. A failed request without
a response has no HTTP code. Addresses in the controls omit query strings
and fragments. The page itself, titles and EWW history can contain them.

Bookmarks are separate for each profile. Web saves a label and HTTPS
address in `$XDG_STATE_HOME/emacs-workbench/<profile>/web/bookmarks.json`
(default base `~/.local/state`). If the URL has a query or fragment, Web
asks before dropping it. Check the remaining path before saving a link
that contains private data. No page history is imported into Web home.

The address and search prompts start empty and omit minibuffer history.
Neither reads the region, clipboard, ticket, note or editor context.
Search sends one typed line to a fresh EWW buffer. Personal uses DuckDuckGo's
HTML endpoint. Addresses go directly to the requested site. Existing
`SPC s o` and `SPC s O` remain available.

Work has **no provider by default**. Only configure an approved HTTPS
HTML search service. The example uses a reserved, nonfunctional hostname.

```elisp
(when (equal workbench/profile "work")
  (setq workbench-web-endpoints
        '(("work" . "https://search.example.org/search?q="))))
```

The prefix must end with a single empty query parameter. Do not embed
tokens. Work shows the exact query and destination and asks each time.
Cancel with `C-g` or decline to leave the query local. Setting
`workbench-web-endpoints` to `nil` disables search in that daemon. You
can still open an address directly.

These checks apply to the Workbench prompts. Normal EWW navigation,
including links and redirects, can leave the original domain. EWW needs
libxml2 and does not execute JavaScript. Use `C-c e` for sites that need
it. Workbench suppresses inline images by default. A local `eww-mode-hook`
can enable them in the new buffer. When enabled, image hosts can receive
requests automatically. Providers can log requests and EWW can retain
history and cookies. See the [EWW manual](https://www.gnu.org/software/emacs/manual/html_mono/eww.html).

## Try it or roll back

After updating a linked checkout, save edits and restart only the target
profile with `just restart personal` or `just restart work`. No new Doom
package, account or service is required. If your installation copies the
configuration, update that copy using the usual [installation procedure](../README.md).

To turn off Resume or Feature links, remove the matching local setting
and restart that profile. Remove the approved endpoint to disable work
search. Removing the settings leaves local steps on disk. Use `D` before
removing pins if you want to delete individual steps. To revert the
implementation, restore the previous code revision after saving your
local edits, then restart the same profile. No Jira plans, slide sources
or KNOT revisions need migration.
