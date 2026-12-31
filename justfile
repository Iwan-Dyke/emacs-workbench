shell-scripts := "./install.sh ./bin/install ./bin/install.d/platform-tools ./bin/install.d/language-tools ./bin/sync ./bin/doctor ./bin/workbench ./bin/upgrade-emacs ./test/run-behaviour-tests.sh ./test/test-workbench.sh ./test/test-daemon.sh ./test/test-upgrade-emacs.sh ./test/test-install.sh ./test/test-install-tools.sh"

default:
    just --list

install:
    ./install.sh

upgrade-emacs $target="master":
    ./bin/upgrade-emacs "$target"

sync:
    ./bin/sync

doctor:
    ./bin/doctor

check: check-shell
    ./bin/doctor

check-shell:
    for script in {{shell-scripts}} ./bin/lib.sh test/behaviour/*.sh test/architecture/check.sh test/ci/*.sh; do bash -n "$script" || exit; done
    if command -v shellcheck >/dev/null 2>&1; then shellcheck -x {{shell-scripts}} test/architecture/check.sh test/ci/*.sh; fi

# Run only on a clean revision with the pinned adapters prepared.
ci:
    bash test/ci/check.sh

test:
    bash ./test/test-install.sh
    bash ./test/test-install-tools.sh
    bash ./test/test-workbench.sh
    python3 -I test/test-context.py WorkbenchCLI
    python3 -IS test/test-slide-library.py
    bash ./test/test-upgrade-emacs.sh
    emacs -Q --batch -L test -l test/run-unit-tests.el

# Check that no unit file depends on another suite's state or stubs.
test-isolated:
    for file in test/unit/test-*.el; do \
      emacs -Q --batch -L test -l ert -l test-helper -l "$file" \
        -f ert-run-tests-batch-and-exit || exit; \
    done

# Guard module boundaries and catch compile-time dependencies on load order.
test-architecture:
    bash test/architecture/check.sh

test-behaviour $profile="work" $suite="all":
    ./test/run-behaviour-tests.sh "$profile" "$suite"

# Open the synthetic team in a disposable work profile with a fake Jira CLI.
demo-delivery:
    ./test/run-behaviour-tests.sh work delivery-demo

# Optional compatibility check with the installed CLI, no live Jira account.
test-delivery-cli:
    python3 -I test/test-delivery-cli.py

test-daemon:
    bash ./test/test-daemon.sh

# Optional. 127 real local checkouts, default intervals, about 13 minutes.
test-repos-bulk:
    emacs -Q --batch -L test -l test/test-repos-bulk.el -f ert-run-tests-batch-and-exit

# Optional integration using the official MCP Python SDK.
test-mcp:
    python3 -I test/test-context.py WorkbenchMCP

# Optional local code maps. Only the Emacs Lisp grammar needs a native build.
setup-trace:
    ./bin/workbench setup-trace

test-trace:
    cd tools/chiasmus && npm test

# Optional local SQL parser. Keep it separate from project and user packages.
setup-data-flow:
    #!/usr/bin/env bash
    set -euo pipefail
    cd tools/chiasmus/lineage
    if command -v uv >/dev/null 2>&1; then
        installer=(uv pip)
    else
        installer=(python3 -I -m pip)
    fi
    "${installer[@]}" install --only-binary :all: --require-hashes --no-deps --target .deps -r requirements.txt

test-data-flow:
    python3 -IS test/test-data-flow.py

# Check both private pipes and the native KNOT geometry engine.
test-knot:
    #!/usr/bin/env bash
    set -euo pipefail
    node --version
    "$WORKBENCH_KNOT_PYTHON" -I test/knot/test_bridge.py
    "$WORKBENCH_KNOT_PYTHON" -I -B test/knot/test_agenda.py
    "$WORKBENCH_KNOT_PYTHON" -I test/knot/test_questions.py
    forces=$("$WORKBENCH_KNOT_PYTHON" -I -c 'from knot.interfaces.text_client import ENGINE_DIRECTORY; print(ENGINE_DIRECTORY / "library_forces.js")')
    KNOT_FORCES="$forces" node --test test/knot/motion.cjs

test-all:
    just test
    just test-isolated
    just test-architecture
    just test-daemon
    just test-graphical

test-graphical:
    just test-behaviour work home
    just test-behaviour personal home
    just test-behaviour work
    just test-behaviour work delivery
    just test-behaviour personal
    just test-behaviour personal files-frames

workbench $profile="personal":
    ./bin/workbench "$profile"

personal:
    ./bin/workbench personal

work:
    ./bin/workbench work

stop $profile="personal":
    ./bin/workbench stop "$profile"

restart $profile="personal":
    ./bin/workbench restart "$profile"

stop-all:
    ./bin/workbench stop personal
    ./bin/workbench stop work

status:
    git status --short
