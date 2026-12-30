# Home

**Press a tile’s letter on Home. Use `SPC w` and that letter anywhere else.**
For example, `r` opens Repos from Home and `SPC w r` resumes it from code.
**`SPC w h`** returns to Home without ending your session. While typing,
use **Alt-Space** instead of Space or **Ctrl-x then Shift-h** to return.

Forgot the letter? Press **`/`** on Home or **`SPC w /`** elsewhere and
type the workspace name. This also finds open project and terminal tabs
and tools without a letter.
For a particular task use `?` on Home or [`SPC ?`](keybindings.md) elsewhere.

![Work Home shows active sessions, local project shortcuts and the available tools](images/home-work.png)

The examples use disposable profiles and synthetic data. Both profiles
start with Home alone unless you [choose extra tabs](profiles.md#startup-order).
The tiles show what is available. The tabs show what you have opened.
Built-in tabs use the same names as Home and `SPC w`. Project tabs keep
the folder's spelling. A project named `repos` opens as `repos<2>` so
the Repos workspace stays separate.

## Choose a workspace

| Home key | Destination | First visit |
| --- | --- | --- |
| `p` | [PACE](delivery.md) · work | Open the team dashboard and start its Jira refresh |
| `u` | [Resume](project-links.md#personal-home) · personal | Inspect saved next steps and local edits |
| `r` | [Repos](workflows.md#check-multiple-repositories) | Scan configured local checkouts |
| `a` | [AI](workflows.md#terminals-and-ai) | Run the profile's configured assistant in its own terminal |
| `f` | [Files](workflows.md#a-project-from-files) | Browse folders with a preview |
| `n` | [KNOT](knot.md) | Validate this profile's grant and open its library, graph or questions |
| `w` | [Web](project-links.md#web-search) | Open the local start page. Choose an address or search to connect |
| `s` | [Slides](slides.md) | Open the library. Choose a deck to read |
| `d` | [Agenda](agenda.md) | See notebook actions with an authorised work KNOT grant. Otherwise open [Org Today](knowledge.md) |
| `t` | [Weeknote](knowledge.md) | Visit the current ISO week's Org file |

`SPC a p` toggles the assistant pane inside your project. It has a
separate terminal from `a` on Home. `Ctrl-t` still toggles the popup shell.

| To do this on Home | Keys |
| --- | --- |
| Select a tile | Arrows, `h j k l`, mouse wheel, `Tab` or `Shift-Tab` |
| Open or resume | `Enter`, the displayed letter or a click |
| Jump through a long list | `PgUp`, `PgDn`, `g g`, `G` or the page arrows |
| Go back to the workspace that brought you here | `q` |
| Close the selected session | `x` and confirm. `SPC w x` closes the selected tile on Home or the current workspace elsewhere |
| Refresh the local display | `R`. Use the tool itself for fresh data |
| Adjust size or switch to text | `+`, `-`, `0` to reset, `Ctrl-c v` for this buffer |
| Change the profile's theme | `SPC e t` opens the [theme picker](profiles.md#themes). Choose Matrix / Terminal for text everywhere. |
| Find an action | `?` here, `SPC ?` in normal mode or `Ctrl-x ?` while typing |

Home [adjusts to each monitor](profiles.md#moving-between-screens) automatically.
On Emacs 32, Home uses the same Canvas toolkit as the other dashboards.
It fits one, two or three columns to the window. Older builds, terminals
and very small windows get text rows. Use `j` and `k` to move vertically,
`Enter` to open, or press a row's letter. Set
`(setq workbench-dashboard-canvas nil)` in your local profile for text by default.

## Read the status

The summary counts open registered tools in this profile. Project tabs
and Home do not count. Unsaved files are live modified file buffers in
this daemon. The count excludes Git changes on disk and non-file drafts.

| Tile | Meaning |
| --- | --- |
| No session badge, or **Not opened** in text | Registered and available. The tool has not run in this session |
| **Opening** | Initialisation is in progress |
| **In use** | A client has this workspace selected. Switch there to close it |
| **Resume** | Open in the background. Select it to restore the session |
| **Retry** | The launcher failed. Correct the setup and select it again |
| **Closed** | The session ended. Select the tile to start a new one |

Cached details can remain after close. Repos shows the last scan time or
a stale indicator. PACE can show a partial or unavailable snapshot. Search,
network access and indexing run only through the tools that own them.
The assistant label is the configured command, not a connectivity test.
KNOT's **Setup needed** means there is no grant for this profile. Having
a grant still requires validation when opening the dataset.

### Projects

Use `1` through `3` for the local projects shown below the tiles. Home
shows pins first, then recent project workspace roots from this daemon.
It checks a directory only when selected. Missing paths report an error.
Projects with the same basename show distinguishing path components.

```elisp
;; In the ignored doom/profiles/local.el
(when (equal workbench/profile "work")
  (setq workbench-home-pinned-projects '("~/code/atlas/" "~/code/timetable/")))
```

Personal Home also includes [Resume pins](project-links.md#personal-home).
Use Resume for saved steps across daemon restarts. Home pins alone never
grant permission to read a notes dataset or share editor context.

## Closing and reconnecting

- Going Home leaves open services running. Repos can finish a scan, PACE
  can refresh, and a terminal can continue printing.
- Closing Repos cancels pending requests and local scans. An active Git
  operation finishes safely. Until the next scan, its cached comparison
  can show as stale. Other timer clients can still own a Jira refresh.
  KNOT can refuse to close while writing a note.
- Closing a workspace keeps user files, drafts and unrelated terminals
  alive. Reopen a retained file with `Ctrl-x b`. A workspace cannot be
  closed from Home while another client is using it.
- Closing a frame keeps the daemon alive. Reconnect to the same profile
  to use its sessions. Each frame has its own Home selection and return
  path. [Restarting the daemon](setup.md#launch-and-reconnect) starts clean.

## Register a workspace

To add a local tool, use the existing registry in `doom/profiles/local.el`.
This example adds a tile, `SPC w z` and an action you can find by typing
`scratchpad` or `jot`.

```elisp
(workbench-register-workspace 'scratchpad
  :name "Scratchpad" :description "A local working buffer"
  :icon "S" :key "z" :keywords "jot" :profiles '("personal" "work")
  :command (lambda () (switch-to-buffer (get-buffer-create "*Scratchpad*")))
  :status (lambda () (when (get-buffer "*Scratchpad*") "Buffer available")))
```

The stable ID is a symbol. `:name` sets the Doom tab title and defaults to
the ID's spelling. Home and `SPC w` use this title unless you supply a
separate `:label`. Choose a name distinct from existing tools even when
ignoring case. `:profiles` defaults to both profiles. Supply a short
description and icon. Icons may use built-in glyph names such as `'folder`
or a letter. The optional one-letter `:key` must be free in the supported
profiles. Leave `:key` out for a picker-only shortcut. Optional `:keywords`
are public labels. Keep personal information out of them. Registering the
same ID updates it in place.

- `:command` is called with no arguments, inside a newly selected
  perspective. Signal an error to roll back a failed launch. It is skipped
  on resume, so existing splits and terminal processes stay intact.
- Optional `:status` takes no arguments and returns a short string or `nil`.
  Use only available memory. Do not access the filesystem, start packages,
  run commands, contact services or disclose private data. An error displays
  **Status unknown**.
- Optional `:close` takes no arguments. Release only resources your launcher
  created. It can run on a partially initialised session, possibly from
  another buffer. Leave user buffers intact. The scratchpad above needs no
  cleanup because it owns no process, generated dashboard or timer.

See [architecture and ownership](architecture.md#session-ownership) and
[verification](testing-strategy.md#doom-behaviour-tests).
