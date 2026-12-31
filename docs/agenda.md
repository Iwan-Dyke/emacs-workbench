# Work Agenda

Press **`d` on work Home** or **`SPC w d`** from anywhere. With an authorised local work
[KNOT dataset](knot.md), Agenda opens the actions from your reviewed notebook
pages. Otherwise it opens [Org Today](knowledge.md). Personal keeps Org Today.

![Work Agenda in graphical Doom with synthetic notebook actions](images/work-agenda.png)

## Start the day

1. Check **Focus** at the top of Open. Read the selected action alongside
   the transcribed passage and Codex's reason for suggesting it. Press `i` for
   the full passage, source title, page, line and dates. Press `q` to return.
2. Press `l` for **Review**. Accept a suggestion with `a` if it is yours. It
   moves into **Next**. Press `d` and confirm to dismiss it, or leave it for
   another day. You can work through Review without jumping to a different list.
3. Press `h` for **Open**. Use `1` for **Focus** (work on this now), `2` for
   **Next** (ready when you are) and `3` for **Later** (keep it visible).
   Your selection follows the action when it moves. Within each priority the
   oldest imported actions come first.
4. Press `x` or click the checkbox. At **How did you complete it?** type a
   short note such as “Sent the revised brief to the launch team” and press
   `RET`. Empty `RET` completes without a note. `C-g` cancels the whole action.
5. In **Done**, press `i` for the full completion note alongside the original
   evidence and explanation. `u` reopens the task at its previous priority.
   KNOT retains the old explanation in history. Your next completion starts
   with a blank note. Reopening a dismissed suggestion returns it to **Review**.

![Review shows the uncertain wording and the decision controls](images/work-agenda-review.png)

| Keys | Action |
| --- | --- |
| `j` / `k`, arrows, wheel | Move down or up. `gg` and `G` jump to the ends |
| `h` / `l`, left / right, `Shift-Tab` / `Tab` | Previous or next list, cycling through Open, Review, Done and Dismissed |
| `i` or `RET` | Toggle full evidence. `j` / `k` still move between actions |
| `/` | Find a title, notebook page, priority or list across all cached actions. The search stays out of minibuffer history |
| `1` / `2` / `3` | Set Focus, Next or Later on an open action |
| `a` / `d` | Accept a suggestion, or dismiss an open action or suggestion |
| `x` / `u` | Complete with an optional note, or reopen a completed or dismissed task |
| `o` | Visit Org Today, including configured Jira work. Its usual `q` returns |
| `r` | Read the latest local KNOT data |
| `p` | Pull from the configured work dataset upstream, then reload local tasks |
| `P` | Preview a push. In the preview use `j/k` to scroll, `q` to cancel or `P` to confirm |
| `+` / `-` / `0`, `C-c v` | Adjust scale, reset it, or switch between Canvas and text |
| `?`, `q` | Search available commands, or go back to the list or previous workspace |

A narrow pane places decisions below the list. Click a row to select it,
click the selected row to inspect it, or use the same keys in native text.
Emacs versions without Canvas and text-only themes use the text view.

## Move between machines

Opening Agenda, prioritising and completing tasks all work offline. A completion
and its optional note are one local KNOT decision. The note accepts one line
up to 500 characters and stays out of minibuffer history.

1. **Before editing**, use `p` or click **Pull**. KNOT can fast-forward a clean
   checkout. If you already have local edits, inspect them with `P` first.
2. **When ready to share**, press `P` or click **Push…**. This reads local Git
   state. Check the destination, changed note titles, all files and pending
   commits. The push covers the **whole work dataset**, including other notes.
   Unsaved editor drafts are outside the preview. `q` returns without staging.
3. Press `P` again and confirm to publish. KNOT checks the proposal again.
   A change to files, index, commits or destination requires another review.
   After a successful transfer Agenda reads KNOT locally and follows the
   selected task if it is still in the same list.

If a transfer fails, `r` checks local state. A failed push can leave a local
commit. `P` lists it for review before a retry. If two machines have made
different commits, use the [KNOT reconciliation guide](https://github.com/Iwan-Dyke/knot/blob/main/docs/datasets.md)
before continuing. Agenda never stashes, rebases or force pushes.

## Connect the authorised dataset

If this profile already has an authorised work entry in `workbench-knot-profiles`,
use it. For a new setup, follow [KNOT setup](knot.md) and use **only** a local
dataset the work daemon may read and edit. This grant gives the daemon access to
the **whole** KNOT dataset, including ordinary note writes. In the ignored
`doom/profiles/local.el` use absolute paths inside the work condition.

```elisp
(when (equal workbench/profile "work")
  (setq workbench-knot-profiles
        '(("work" "/absolute/path/to/work-dataset"
                  "/absolute/path/to/knot/.venv/bin/python"))))
```

Save open files, then use `workbench restart work` and `workbench work` after
changing the configuration. No new Emacs package,
Node process or AI service is required for Agenda. `M-x workbench-org/open-today`
also opens the original schedule directly.

Update KNOT on **each machine** before recording your first completion note.
Run `uv sync --locked` in that KNOT checkout and verify the Python selected
by the work profile with the following command.

```sh
.venv/bin/python -I -c 'from knot.interfaces import task_client as t, sync_client as s; print(t.CONTRACT, t.COMPLETION_NOTE_LIMIT, s.CONTRACT)'
```

Expect `knot.tasks/1 500 knot.sync/1`. Older clients keep the original one-key
completion and local refresh. They cannot edit a checklist containing the new
note rows. Sync needs an existing standalone dataset repository with a tracked
branch, one push destination and working noninteractive Git authentication.
Use only a trusted checkout and approved private remote. For a local folder
without Git, continue using `r`. Agenda never sets up a remote or asks for credentials.

### Bring in source-backed KNOT tasks

Install a KNOT release providing `knot.tasks/1`. Explicit commitments and proposed follow-ups can now be created from any authorised source through KNOT's task API. See [KNOT task guide](https://github.com/Iwan-Dyke/knot/blob/main/docs/tasks.md). A bare Org TODO is evidence, not automatically a task. Tasks can link to existing knowledge entities and include a stated due date. Refresh Agenda to see them after synchronisation.

### Bring in reviewed notebook actions

During the existing supervised reMarkable review, have Codex follow `AGENTS.md`
and `docs/agenda.md` in the intake checkout. The review uses the authorised notebook
identity and checks changed pages, including pages containing only tasks. An
existing external review prompt needs to include those instructions if it does
not load them automatically.

- Clear personal commitments, open boxes and clear implied follow-ups start
  in Next. A possible personal action with uncertain ownership or intent starts
  in Review. Someone else's tasks, checked or cancelled work and observations
  alone stay out.
- The reviewer prepares a new draft with the intake helper and shows the
  proposed actions alongside the other notes. The existing approval and
  publication checks still apply. After the approved publication reaches the
  **local work dataset**, press `r`. Earlier unmarked notes are never classified
  by opening Emacs.
- KNOT's task contract continues to read tagged, source-backed notebook notes.
  The excerpt is from the approved transcription. The proposed title and
  explanation are interpretations. Dates are import and decision dates in UTC,
  never inferred deadlines or dates of handwriting.

## Storage and recovery

A decision writes one ordinary, revision-checked KNOT note called **Work Agenda
decisions**. It contains the actions you have acted on and the latest decision
for each. KNOT retains the note's revision history. Treat its structured
checklist as managed by KNOT's task contract. The source pages, derived notes, tablet,
Jira and Org files stay unchanged. Only an explicit Pull or confirmed Push
requests a remote transfer. The local preview displays filenames and commit
subjects, so review it in a private window.

A first-class Task uses its declared entity ID. A legacy notebook action uses the document and page IDs plus the normalised quoted
words. A moved page or a reworded action title retains your decision when
those words are unchanged. Different wording or a copied action on another
page can create a separate suggestion. Dismiss the duplicate if necessary.
Omission on a later page never marks work done.

Home shows only cached counts after opening Agenda. A return visit after
30 seconds checks local KNOT again. A failed refresh leaves verified rows
visible and disables decisions. If a save is unconfirmed, press `r` and check
the action before retrying. A changed checklist or action revision requires a
new decision on the refreshed data. If validation fails, inspect the indicated
KNOT note or import and its history before repairing it. A missing work grant
clears the view. Closing Agenda cancels a pending read. If a save is still
running, close Agenda after its result arrives.

To return to the previous workflow, use `o` or `M-x workbench-org/open-today`.
To roll back Workbench, wait for the current operation, close Agenda, restore
the previous Workbench revision and restart work Emacs. Keep a note-capable
KNOT version if you have used completion notes. Do not edit the checklist to
satisfy an old reader. Removing the work grant disables all Workbench KNOT
access for that profile.

See [the ownership decision](../design_decisions/0088-ground-work-agenda-in-knot.md)
and [isolated verification](knot.md#verification).
