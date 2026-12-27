# Engineering programme

The [27 December 2026 review](hardening-review.md) of `100c011` covers the
release gate, ownership, integration contracts and remaining risks. The
[21 December review](workbench-review.md) records the earlier test matrix
and measured Git timings at `cb888d5`.

## Scope and working rules

This is a personal Doom application layer, not an editor distribution. Preserve
integrated workflows, profile isolation, and external terminal tools (ADR 0002).
Prefer small reversible fixes backed by reproductions; new abstractions must
remove a demonstrated source of complexity or inconsistency. Keep private
configuration out of tracked files. Local commits are authorised; remote writes,
breaking changes, major removals, and new mandatory dependencies need approval.

## Baseline assessment — 2026-11-30

Repository: `Iwan-Dyke/emacs-workbench`, starting commit `fdd033d`. Fresh clone,
clean working tree, no `AGENTS.md` found. Assessment used source, tests, README,
workflow/profile documentation, ADRs, and recent history. Independent architecture,
research, implementation, and review agents contribute; the principal agent
checks their findings against source and retains final responsibility.

### Architecture map

```text
Host: install → platform/language tools → Doom sync → doctor
      workbench launcher → separate personal/work daemons

Doom init.el (capabilities) + packages.el (pinned additions)
  config.el (ordered composition)
    system/core → profile defaults → local.el → secrets.el
    system/interface, visual
    tools/shell, async-eval, popup, files, git, terminals, Jira
    workflows/coding, AI, session, Org
    views: command centre, project dashboard, repos
    system/keybindings

Jira CLI → tools/jira cache + refresh hook → Org jira.org → agenda
                     ↑
             command-centre collection
```

The principal navigation path is command centre → files → project workspace
(tree, project dashboard, AI pane). Agenda, AI, files, and repos are prepared
on the first frame. Space-leader commands compose Doom workspaces and existing
packages. Terminal/Magit popups save workspace-specific layouts. Full session
restoration is deliberately deferred (ADR 0013).

Composition is explicit rather than a module registry. Shared hooks and ordinary
functions are the extension mechanisms. Configuration uses `defvar` defaults
and profile overrides; the shell launcher also accepts a permission-checked local
environment file. Runtime state lives in module caches, workspace-keyed hash
tables, buffer-local variables, processes, and timers.

### Strengths and trade-offs

- System/tools/workflows boundaries and data/render splits are useful, modest
  abstractions. Doom owns editor infrastructure; workbench owns integration.
- `call-process` argument lists avoid shell interpolation. Shared async evaluation
  centralises timeout, replacement, output framing, and cleanup. Shared popup
  functions reduce duplicated lifecycle logic.
- The eight pinned additions cover Org knowledge/diagrams and visual behaviour.
  Doom supplies Magit, vterm, Dirvish, Treemacs, LSP, completion, and workspace
  infrastructure; native vtable supplies the repos table. No new dependency is
  justified by the current findings.
- Recent history addresses real failures: async stdout noise (`7ddddcc`), shell
  duplication (`4c27527`), isolated test state (`6ab2a10`), unsafe local-file
  sourcing (`1bf90ed`), write failures (`8666216`), upgrade compatibility (`fdd033d`).
  Preserve those protections.
- Global caches and refresh ownership cross view/tool boundaries. Existing
  inconsistencies can leave data stale even when rendering succeeds.
- Some collection is synchronous. ADR 0066 reports approximately five seconds
  for 18 repos, but that is historical evidence, not a measurement here. Repos
  now use async collection. Project dashboard data is cached until explicit
  refresh. Startup and interactive latency remain unmeasured on a real setup.

### Validation baseline and limits

ERT loads real modules with Doom stubs. The stubs execute deferred bodies eagerly
and suppress many `require` errors: useful for logic, insufficient to prove real
package loading. The behaviour script creates an isolated Doom daemon and needs
a synced Doom installation, emacsclient, rsync, and a graphical display. Shell
checks use `bash -n`, optional shellcheck, and doctor. `just check` includes local
installation diagnostics, so a clean development container need not pass it.

This environment initially lacked Emacs, just, shellcheck, and Doom. Debian Emacs
30.1 and its runtime libraries were extracted under `/tmp` for batch validation,
without running the workbench installer or modifying personal configuration.
The wrapper is `/tmp/workbench-tools/bin/emacs`; it is session tooling, not a
project dependency. Full Doom/GUI behaviour remains unverified here.

## Prioritised backlog

Facts below are source-observed unless a cycle records a reproduction. Ordering
weighs user value, evidence, effort, regression risk, and reversibility.

| Priority | Opportunity | Rationale / validation |
| --- | --- | --- |
| Done (1) | Consistent Jira cache merge | Empty CC tickets retain old agenda items; async total failures mark data fresh; IC error fields can enter cache. Small shared merge, real-path ERT. |
| Done (2) | Command-centre refresh ownership | Startup bypasses timer setup; killing CC does not restore Jira timer; hidden CC cannot refresh shared data. Test startup/open/kill/late callbacks. |
| Done (3) | Discover linked worktrees | Scanner accepts only `.git` directories. Git also uses gitfiles. Test real temporary worktrees and preserve scan boundaries. |
| Done (4 and December review) | Repos fetch lifecycle | Bound concurrency, time out stalled children and release state on completion or launch failure. |
| Done (3, 6) | Child configuration fidelity | Forward custom stale threshold and repo ignore settings. Validate in fresh child contexts. |
| Done (5) | ISO weeknote year | `%Y-W%V` splits one ISO week across calendar years. Validate actual New Year dates; use matching ISO year if confirmed. |
| Done (December review) | Shell error contracts | Distinguish silent success, missing commands, exit codes and signals. |
| Done (handoff) | Validation documentation | Replaced obsolete migration instructions with current commands, isolation rules, and validation boundaries. |

## Decisions and open questions

- Reject a component framework, event bus, dependency injection layer, blanket
  `defcustom` conversion, or broad lazy-loading rewrite for now: no measured
  benefit offsets migration and maintenance costs.
- Preserve intentional no-nested-repository discovery and clean startup.
- Do not prioritise the unused quiet-fetch helper over active workflow failures.
- Does background dashboard collection have acceptable cost on the real work
  setup? Measure before adding concurrency, caching policies, or more timers.
- Should cache freshness eventually be tracked per field? Current timestamp is
  intentionally whole-cache and partial success already advances it. Preserve
  that contract in the initial correctness fix.
- `config.el` says AI must precede coding, but loads coding first. Calls appear
  deferred; establish actual constraints before changing load order.

## Cycle records

Records below distinguish observed failures, implemented changes, validation,
limitations, and deferred alternatives. Update them with each substantive cycle.

### Baseline validation repair

- Investigation: ran the justfile's complete unit load order on Emacs 30.1.
  Of 396 tests, 394 passed, one was an existing expected failure (cross-frame
  files tracking), and one failed unexpectedly.
- Evidence: `bug/jira-refresh-calls-fetches-synchronously` invoked Org's real
  refresh hook and attempted to create `~/org`. The sandbox blocked that write.
  This test is about fetch ordering, not Org persistence.
- Change: bind its cache, timestamp, and refresh hook locally. Preserve all fetch
  assertions. Independent reviewer approved the isolation change; principal
  implemented it. The focused test passes.
- Limit: this does not resolve the existing expected cross-frame failure. Keep it
  visible in subsequent suite results rather than weakening the test.

### Cycle 1 — Shared Jira cache correctness

- Investigated: sync/async Jira refresh, IC/team command-centre collection, and
  the Org refresh hook. Architecture and research agents identified cache and
  lifecycle inconsistencies; independent reviewer challenged the proposal and
  reviewed the implementation agent's final diff. Principal checked the source
  evidence and ran the complete suite.
- Observed: CC ignored successful empty tickets and could cache failed done/next
  results. Async Jira treated total fetch failure as fresh. Team result scope
  depended on the view at callback time rather than request time.
- Implemented: one Jira-owned merge function preserves missing/error fields,
  accepts empty successes, and publishes once after any successful field. Sync,
  async, and CC use it. Team collection contributes personal tickets only; request
  view is captured. Public `workbench-jira-set-cache` stays compatible.
- Rejected: three independent inline fixes would preserve semantic drift; a
  general cache framework would add unnecessary policy and indirection.
- Evidence/validation: seven added real-path tests; five failed against the old
  source. All 57 targeted tests pass after the fix. Complete suite: 403 results
  as expected, zero unexpected, including one existing expected failure.
  Byte-compilation of changed modules completed with existing style/cross-module
  warnings (Doom stubs supplied); `git diff --check` passed.
- Limits/next: freshness remains whole-cache on partial success. Real Jira/Org
  integration and graphical rendering were not exercised. Restore refresh
  ownership and startup timer setup next; that is a separate lifecycle issue.

### Cycle 2 — Command-centre refresh lifecycle

- Investigation: startup and manual entry paths, refresh ownership, hidden views,
  cleanup, and callbacks arriving after buffer deletion. Architecture agent found
  the startup gap; independent reviewer challenged hidden ownership and late
  callbacks before the implementation agent changed code. Principal validated
  the integrated result.
- Observed: startup fetched only once despite stopping Jira's timer. Manual open
  alone installed CC's timer/cleanup. A hidden CC stopped refreshing shared data;
  killing it left ownership suppressed. Late callbacks could stop Jira fallback.
- Implemented: canonical CC mode setup installs one timer at the configured Jira
  interval and takes ownership only then. Reentry preserves active fallback.
  Refresh continues while hidden. Kill cancels periodic/resize timers, releases
  ownership, and restarts Jira only when configured. Callback ownership/render
  changes require the original live buffer generation and active CC timer.
- Trade-off: collecting repos/infrastructure while hidden costs background work,
  but avoids another ownership state machine and honours the shared-cache role.
  Late successful results can still merge personal cache data; they cannot
  reclaim the deleted view's timer ownership.
- Validation: eight added lifecycle tests, five failures before implementation;
  all 65 targeted Jira/CC tests pass afterward. Complete suite including cycle 3:
  413 results as expected, zero unexpected, one existing expected failure.
  Independent review approved; diff/shell syntax checks pass. A real child Emacs
  smoke check also verified stdout framing and in-flight state cleanup.
- Limits/next: graphical Doom startup and real network collection remain
  unverified. Fallback detects whole-child failures, not nonempty responses whose
  Jira fields all failed; retain this as an explicit future policy question.

### Cycle 3 — Repository discovery fidelity

This cycle ran in separate files while cycle 2's lifecycle implementation was
underway. Architecture/research agents identified the omission, the principal
implemented it, and the independent reviewer challenged and approved the diff.

- Observed: the repos scanner ignored `.git` files used by linked worktrees and
  separate-metadata checkouts. It could even descend into their nested projects
  instead. Async scans also lost the parent's custom ignore list.
- Implemented: recognise directory or regular-file Git markers and forward ignore
  configuration, including explicit nil, into the child scan. Existing hidden
  directory, symlink, deduplication, and no-nested-discovery policies remain.
- Alternatives rejected: spawning Git for every scanned directory adds cost;
  custom gitfile parsing adds an inconsistent validation requirement when `.git`
  directories are already trusted as markers.
- Evidence: [Git repository layout](https://git-scm.com/docs/gitrepository-layout)
  describes gitfiles. A real temporary linked worktree and separate-git-dir
  checkout reproduce the omission. A generated-child-form test evaluates under
  different ignore defaults, so it cannot pass by inheriting parent bindings.
- Validation: both new regressions fail before the fix; all 52 repos tests pass
  after it, including traversal boundaries and custom/nil ignore overrides.
  Shell syntax checks and `git diff --check` pass. No new dependencies.
- Limits/next: intentionally no nested submodule discovery. Command centre's
  separate recent-repository selector still checks `.git` directories; broader
  scanner consolidation needs a separate justification. Reproduce fetch-all
  launch failure and nonterminal process events next.

### Cycle 4 — Fetch-all failure recovery

- Architecture agent reproduced and implemented the fix after independent
  review challenged the proposal. Principal reviewed the diff and ran the full
  suite; reviewer independently reran repository/render tests.
- Observed: process launch failures stranded the global fetch-in-progress flag.
  Stop/continue notifications and duplicate sentinel calls could count a repo
  multiple times and begin status refresh early. Refresh launch failure also
  left the guard set; cached paths could change during the operation.
- Implemented: one operation-local completion function, one completion flag per
  repo, terminal-status/exit-code checks, and launch failures counted as failed
  completions. Capture original paths. Release the guard after final status
  delivery, including launch and redraw errors. Keep existing async collection.
- Validation: four of five new regression cases fail before the fix, all five
  pass after. Implementation and independent review each ran 81 repository/render
  tests successfully. Integrated suite through cycles 1–5: 418 results as expected,
  zero unexpected, including the existing expected cross-frame failure.
- Rejected/deferred: no generic job scheduler or concurrency redesign. A hung
  Git fetch can still hold the guard; timeout/cancellation policy needs its own
  lifecycle work. No network fetches were used in these deterministic tests.

### Cycle 5 — Weeknotes at year boundaries

- Research agent identified and implemented this narrow correction; independent
  reviewer approved the hypothesis and exact diff. Principal checked the diff.
- Reproduced: 2027-01-01 opened `2027-W53.org`, while 2026-12-28 in the same ISO
  week opened `2026-W53.org`. The old test repeated the implementation's format
  expression and could not catch this.
- Implemented: pair ISO week number `%V` with ISO week year `%G`. The regression
  asserts exact command-selected paths for five dates, covering both directions
  of year rollover and the following Monday. Existing files are not renamed.
- Validation: new boundary assertion fails before the correction and passes
  after; all 15 Org tests pass with the real Jira prerequisite loaded. Emacs
  30.1 documents and supports `%G`. No filesystem writes or network required.
- Limit/next: a historical note created under the old wrong year is left intact;
  automatic renaming could collide with existing notes and is not justified.

### Cycle 6 — Child collection configuration

- Research identified policy divergence; independent reviewer challenged and
  approved reuse of the existing Jira configuration function. Implementation
  agent made the change and regression; principal inspected the resulting form.
- Reproduced: a configured seven-day stale threshold reverted to fourteen days
  inside CC's child collector, changing actual team attention classification.
- Implemented: CC reuses `workbench-jira--config-form` instead of duplicating its
  variable list; that helper now forwards stale days. Runtime ownership and
  timer state stay in the parent.
- Validation: a real fresh child loads production modules and invokes the real
  team collector with only external data providers stubbed. Its classification
  assertion fails before the change and passes after it. All 66 targeted Jira/CC
  tests pass; complete suite: 419 results as expected, zero unexpected, including
  one existing expected failure. Reviewer inspected the red/green results and
  approved the exact diff.
- Limit: the existing label "two-week rule" remains even for custom thresholds;
  this cycle fixes classification without changing presentation vocabulary.

## Session handoff

Work is on local branch `engineering/reliability-programme`. Each improvement has
a focused local commit; nothing was pushed, merged remotely, or released. No new
mandatory dependencies or personal configuration changes were introduced.

Testing documentation now describes the actual runner and its prerequisites,
rather than a proposed migration. README links this record and avoids fixed test
counts. Independent review checked both documents. Final compilation also exposed
a new cross-module variable warning from forwarding the scanner ignore list;
an uninitialised `defvar` declaration documents that binding without changing its
value. Reviewer approved this declaration.

Final checks on Emacs 30.1:

- Complete justfile-equivalent unit recipe: 419 results as expected, zero
  unexpected. That includes one existing expected failure,
  `session/regression-files-tracking-is-global-not-frame-local`; it is unresolved.
- Temporary-copy byte-compilation of all five changed production modules:
  zero errors, 31 warnings both before and after, no new warning messages. These
  are style/cross-module/package warnings in the stubbed compile context, not a
  warning-free real Doom build.
- All nine shell files pass `bash -n`; `git diff --check` passes. Shellcheck was
  unavailable. Doctor/install and Doom behaviour tests were not run: this is an
  unprovisioned environment without a synced Doom installation.
- Real child Emacs execution validates framing/cleanup and custom-threshold
  collection. Real local Git fixtures validate gitfiles. These checks use no
  external service credentials or network requests.

Pause further workflow changes at this integration boundary: six reviewed cycles
have accumulated without real Doom/GUI validation. Additional lifecycle changes
would add disproportionate unverified integration risk. Recommended continuation:

1. Run both profile behaviour suites on a synced graphical Doom setup; exercise
   startup, hidden/visible command centre, close/reopen, agenda, and repos fetch.
   Measure hidden collection cost before introducing more refresh policy.
2. Reproduce the known cross-frame files-tracking failure with multiple real
   frames, preserving the intended cursor-memory workflow.
3. Define and test fetch timeout/cancellation and field-level Jira fallback
   policies before altering them. Inspect shell signal/missing-command contracts
   with focused reproductions. Keep these separate from cosmetic/config changes.

No architectural rewrite demonstrated sufficient benefit. The strongest recurring
lesson was to test lifecycle boundaries and carry explicit configuration/results
across process boundaries, while retaining the existing small-module architecture.

## Follow-up — Knot standards and native validation

The user subsequently authorised commit/push after automated and UX validation,
using their Knot coding standards. Read-only retrieval from `Iwan-Dyke/knot-data`
at `1e4a63b` established the applicable shared rules:

- [General standard](https://github.com/Iwan-Dyke/knot-data/blob/1e4a63bbf3222e000582993bd374f014105a2a9f/sources/revisions/945bc38e1270ff6f9c57c8eb20575179855d900d05f96502c3af83bf8a91aeef/note.txt): minimal implementation and existing repository conventions.
- [Testing standard](https://github.com/Iwan-Dyke/knot-data/blob/1e4a63bbf3222e000582993bd374f014105a2a9f/sources/revisions/ca14c926eec7b611e404a65535932c6ab3d99706ef9372fbe7e9a1d017ac37b6/note.txt): focused deterministic units, integration at risky contracts, and observable critical user flows. Add tests to existing module files.
- [Git standard](https://github.com/Iwan-Dyke/knot-data/blob/1e4a63bbf3222e000582993bd374f014105a2a9f/sources/revisions/c41ee88de4b1211203bcc2fed9cfa6a9d439bfe25ffd580b84a61597dc6bdb20/note.txt): 5–9-word rationale-oriented subjects, no fix/bug prefixes, no force push to main.

Principal and independent reviewer read the exact notes, including the guide and
ADR clarification. Existing commits conform; no history rewrite or architecture
migration is justified. The unresolved ADR granularity question stays unresolved.

### Native validation finding — superseded repository results

Provisioned an isolated Doom `6d98984` with GUI Emacs 30.1 and a compiled vterm
module. The desktop and command executor have separate temporary mounts; test
runtime copies under `/workspace/workbench-ux-runtime` bridge them. No personal
configuration was used. Jira, AI, and infrastructure commands are local fixtures.

The first native work run had 123 passing assertions. A subsequent clean-runtime
run exposed an intermittent empty-scan failure: an older fetch-status callback
could restore its original repositories after a newer scan had cleared them.
The behaviour harness had also called fetch complete immediately after launch.
Temporary Emacs relocation warnings were separately removed from worker startup;
this required no production-source workaround.

Independent review rejected a harness-only wait because users can refresh during
fetches. The implementation agent added a shared publication generation to scan
and nonempty fetch requests. Both callbacks ignore superseded view data; Git
operations still finish and the busy guard always clears. Empty fetches do not
invalidate pending scans. The behaviour harness now waits for actual completion
inside its existing transport timeout; the empty-scan assertion is unchanged.

Four deterministic regressions cover both completion orders and a no-op fetch;
three fail against the old source. All 61 repository tests pass after the fix.
Full suite: 423 expected results, zero unexpected, including the existing expected
cross-frame failure. Independent review approved the exact diff. Final native
profile results are recorded below after rerunning this corrected source.

### Final native results

Production source tested: `e481983`, confirmed in the desktop checkout. These
results supersede the earlier session's lack of a provisioned Doom/GUI runtime.

| Validation | Result |
| --- | --- |
| Emacs 30.1 Lucid, work profile | 123 passed, zero failed, harness exit 0 |
| Emacs 30.1 Lucid, personal profile | 110 passed, zero failed, harness exit 0 |
| Actual overlapping fetch/new-empty-scan requests | Three repetitions per profile passed; linked worktree found; process/busy state cleared |
| Actual command-centre lifecycle | Startup ownership, hidden publication, repeated open, kill cleanup, late child result, reopen all passed in both profiles |
| GTK work comparison | Baseline `fdd033d` and corrected source each passed 122 ordinary assertions and exited 0 after a files action |
| Unit recipe | 423 expected results, zero unexpected; one pre-existing expected cross-frame failure remains |
| Static checks | Shellcheck and all shell syntax checks passed; compilation has zero errors and the same 31 warning messages as baseline |

The existing behaviour runner was used with temporary supplementary lifecycle
assertions and a pause for native inspection. Real Doom packages, buffers, timers,
Git repositories, subprocesses, and graphical frames were exercised. External
Jira/AI/infrastructure commands were local fixtures; no authenticated service
sessions were tested.

Native keyboard/visual inspection verified command-centre rendering, repo rows
for main and linked checkouts, opening the linked project dashboard, weeknote
opening, files navigation, the personal AI workspace, and terminal popup/layout
restoration. Both Lucid test daemons and their graphical frames exited normally.

One earlier extended GTK/manual run stalled in teardown and needed test-process
cleanup. Minimal GTK with/without a frame, minimal headless Doom, the ordinary
baseline GTK work run, and its corrected-source counterpart did not reproduce it.
Its cause remains unknown; the generic GTK X-loss warning is not evidence of X
loss or a diagnosis. Preserve this observation if intermittent shutdown problems
are investigated later rather than treating it as a proven source regression or
proven toolkit fault.

Independent review checked Knot compliance, the race correction, and the native
evidence. The authorised publication target is the local feature branch
`engineering/reliability-programme`; there is no release or remote merge in scope.
Local validation artifacts remain outside the repository under
`/workspace/workbench-ux-runtime/` (Lucid results in `lucid/`).
