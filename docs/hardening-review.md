# Workbench hardening review

27 December 2026 · Workbench `100c011` · KNOT `7616923`

The review covered both profiles, the [architecture decisions](../design_decisions/),
the actual command paths and the tests that load them. The main risks were
an unreviewed converter launch, private operations outliving their consent,
knowledge semantics spread across repositories, and tests able to exercise
a different revision. The changes preserve the workspace set, bindings and
view layouts. PowerPoint graphics now require a deliberate reload and KNOT
users need a compatible installation.

## Where state and policy belong

| Area | Finding at the baseline | Change and regression evidence |
| --- | --- | --- |
| PACE and Jira | Installing ticket detail changed an already published dashboard. A reply could return after the work profile changed. | `command-centre.el` publishes a replacement snapshot. `delivery-api.el` and `delivery-session.el` check the profile on both sides of a request. `test-delivery-api.el` holds the previous snapshot and exercises late replies. |
| Shared Jira cache and Org | A delayed refresh could reach a different queue and trigger its export hook. A file error could log a private path. | `jira.el` binds sync and async results to the original profile, project, user and team. `test-command-centre.el` verifies refusal before token allocation and publication. `test-org.el` checks both warning paths and continuation of other hooks. |
| Repos | Scan and fetch both advanced the cache generation. KNOT declared two Repos variables and reported zero divergence for an unverified comparison. | `repos-cache.el` reserves generations and returns a copy for one exact path. KNOT and Resume share it. `test-repos.el`, `test-repos-queue.el` and `test-knot.el` cover stale rows, unknown counts and overlapping work. The queue still owns pacing and cooldown. |
| KNOT | Private imports, matching exception strings and searching for a quotation could change retry or provenance behaviour. | [The versioned contract](../design_decisions/0084-version-the-knot-editor-boundary.md) delegates those decisions to KNOT. `test/knot` checks installed code, denied versions, unlocated evidence, conflicts, retries, Questions and motion. |
| KNOT lifetime | A pending read could be lost or duplicated. An unchanged reply could clear stale state without a matching base. A large reply had no complete-transfer limit. | `knot-data.el` owns the daemon model, timers and monitor. It rechecks grants, retires timer and watch identities, and requires the sent signature. `test-knot.el` rejects late and oversized results and keeps the prior evidence and refresh time. Reader drafts and frame-specific requests retain their own lifetimes. |
| Slides | Opening a selected deck could run Office under the user's account. A terminal build could fail before cleaning up a raster cache. | [One conversion per approval](../design_decisions/0085-require-trust-before-office-conversion.md). `test-slide-library.py` and `test-slide-library.el` cover replaced files, legacy files, active content, consent and cleanup. The graphical suite exercises real conversion, page reuse and thumbnails. |
| Web | A global list could surface another profile's managed tabs. | `web-browser.el` filters by the originating daemon and checks the page before late display and actions. `test-web.el` exercises switches and late replies. Ordinary EWW buffers remain independent. |
| Trace and AI context | The original profile was absent from the captured scope. Worker diagnostics could reach users. | `project-context.el` records the profile with the frame and checkout. Trace revalidates before publication. AI sharing stays opt-in. `test-trace.el`, `test-ai-context.el` and the CLI/MCP tests exercise denial and failure. |
| Processes | Character counts understated UTF-8 output. Some private launches or callback errors could reveal diagnostics. | `async-eval.el` counts bytes and separates private stderr, including for the motion process. `test-async-eval.el` checks multibyte limits, cancellation, launch and callback failures. The motion protocol and paced Git queue retain their own scheduling. |
| Canvas | Obsolete timers could erase replacement work. One shared image could exceed a narrower window. Native calls complicated terminal compilation. | `display.el` checks timer identity. `canvas-ui.el` owns density and native refresh. PACE and the board share `command-centre-surface.el`. The drawing, geometry, view and control modules retain their own responsibilities. ERT covers mixed displays. Graphical Doom exercises split windows, selection and hit testing. |

## Dependency evidence

Use `just test-architecture` and the [module inventory](architecture.md).
The same 120 Lisp modules expose 260 explicit interactive definitions.
Direct cross-module pairs went from 454 to 463 and call sites from 2,282 to
2,324. Additional explicit calls include the Repos cache lookup, profile
validation, private process handling and shared Canvas primitives. Both
inventories show zero direct calls from tools into workflows.

Three mutually reachable controller groups remain. KNOT has nine modules
sharing graph, tab and reader interaction. PACE has eight coordinating
board, text, selection and session commands. Slides has seven coordinating
library, preview, rendering and return. No group grew. Splitting a painter
would leave those return paths in place. The guard allows groups to shrink
and rejects newly coupled modules.

The reviewed scan records 473 state declarations, 287 distinct cross-file
write references to 129 symbols or struct slots, 174 cross-file callback
references and 146 literal loads including composition. A slot declared in
`knot-types.el` and mutated by its session owner counts as a cross-file
write. These counts describe static sites, not executions or defect counts.
The guard protects specific publishers and critical writers. It also checks
transitive paths through callbacks and imports. A negative suite injects
violations into a temporary copy of the checked-out source. Dynamic aliases,
indirect mutation and arbitrary runtime dispatch still require behavioural
tests.

## Release evidence and limits

The [gate](testing-strategy.md#release-gate) verifies both Git revisions
and loads checked-out Lisp sources directly. A stale sibling `.elc`, a dirty
checkout and an empty module inventory are explicit failures. Isolated tests
exposed an unrelated editor timer being mistaken for the Repos scheduler.
Emacs 30 also exposed missing declarations and a relative-path inventory
that silently counted zero modules. The disposable graphical harness loads
a synced copy of Doom and the reviewed Workbench sources. Keep it separate
from the batch gate.

A synthetic 1,008-note graphical run opened the Library in 1.86 s at the
baseline and 1.54 s after the changes. Worker peak RSS was 73,100 and
72,676 KiB respectively. The first Questions response was 53 and 69 ms.
These are observations from Linux under Xvfb. They do not establish a
general speedup or native macOS Retina behaviour. The 32 MiB limit applies
to a complete UTF-8 transfer. It cannot bound all memory used while KNOT
constructs a verified model. Missing data stays unknown and oversized reads
leave a stale or unavailable view.

For rollout, install [KNOT first](knot.md#setup), then update Workbench,
sync Doom and restart the intended daemon. To roll back, preserve drafts,
restore Workbench first, then restore KNOT. No knowledge or profile
migration is required. Retain the [Slides trust precautions](slides.md#viewing-options)
even on rollback. No live Jira, private notes or external Git service are
needed to exercise these paths.
