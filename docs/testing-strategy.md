# Testing strategy

Test workbench logic against real source, without copying functions into tests.
Use a full Doom installation for integration seams that batch stubs cannot prove.
Do not weaken assertions to accommodate a regression.

## Unit tests

Run the complete ERT suite with:

```bash
just test
```

The justfile lists the unit files explicitly. Add new files to that recipe;
adding tests to an existing file needs no runner change. Run a focused file with:

```bash
emacs --batch --no-init-file -L test -l ert -l test-helper \
  -l test/unit/test-jira.el -f ert-run-tests-batch-and-exit
```

Tests live in `test/unit/` and load real modules via `test/test-helper.el`.
Coverage includes parsers, cache semantics, workspace naming, popup state,
process callbacks, timer ownership, dashboard data, and keybinding declarations.
Temporary local Git fixtures can validate filesystem workflows without network
access. Stub the network/process boundary when testing external service data.

The helper supplies Doom/workspace/package stubs and a temporary
`user-emacs-directory`. Its `after!` stub executes eagerly and its `require`
advice suppresses package errors. Therefore a green unit suite does not prove
real Doom package loading, deferred hook order, or graphical behaviour.
Some tests assume earlier modules in the complete recipe are loaded; when
running a file alone, load its real prerequisite modules as needed. For example,
Org stale-date tests require the real Jira module, rather than the fallback
stub used when that file is loaded alone:

```bash
emacs --batch --no-init-file -L test -l ert -l test-helper \
  -l doom/modules/tools/jira.el -l test/unit/test-org.el \
  -f ert-run-tests-batch-and-exit
```

Bind caches, refresh hooks, timers, and profile overrides within tests. Use
`unwind-protect` to clean up buffers/processes/timers and temporary files. A
fetch-order test must not invoke an unrelated consumer that writes `~/org`.
Do not run the installer to provision unit tests.

When fixing a bug, first demonstrate a failing assertion against the old source,
then verify the focused case and the full recipe. Keep expected failures visible;
they record unresolved behaviour, not successful validation of that behaviour.
The programme record tracks current known failures and validation limits.

## Doom behaviour tests

```bash
just test-behaviour work
just test-behaviour personal
just test-all
```

`test/run-behaviour-tests.sh` is the implementation, including its assertions;
there is no separate `test/behaviour/` ERT tree. The runner starts an isolated
profile-specific Doom daemon, evaluates assertions through emacsclient, and
cleans up its daemon, client, and temporary configuration. It needs a synced
Doom installation, Emacs/emacsclient, Git, rsync, timeout, and a graphical display.
See its environment preparation for supported directory overrides.

Use this layer for actual package/keybinding availability, profile initialisation,
workspace creation, and frame integration. Run it for both profiles when changing
shared startup behaviour. Report explicitly when prerequisites are unavailable;
batch stubs are not a substitute for this layer.

## Shell and compilation checks

```bash
just check
```

This runs shell syntax checks, shellcheck when installed, and read-only doctor.
Doctor checks the host installation: its failure in an unprovisioned development
container is not necessarily a source regression. Report syntax/static checks
separately from doctor, and report when optional shellcheck was unavailable.

For changed Elisp, inspect byte-compilation warnings and compare them with the
same check on the baseline. Doom macros and cross-module declarations may need
an appropriate loading context; compilation under test stubs does not validate
Doom's macro expansion. Compile temporary copies to avoid stale `.elc` files
changing later source tests. Use `git diff --check` for whitespace errors.

## Validation boundaries

Do not test third-party implementations merely to duplicate their test suites.
Test the workbench's integration decisions and failure handling. Avoid exact
pixel-layout assertions and real network calls in unit tests. Use deterministic
process/timer events instead of sleeps. Manually assess terminal interaction,
SVG/theme appearance, and navigation on a real workbench when those change.
Measure startup or interactive performance before claiming an improvement.
