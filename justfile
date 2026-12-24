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

check:
    for script in {{shell-scripts}} ./bin/lib.sh; do bash -n "$script" || exit; done
    if command -v shellcheck >/dev/null 2>&1; then shellcheck -x {{shell-scripts}}; fi
    ./bin/doctor

test:
    bash ./test/test-install.sh
    bash ./test/test-install-tools.sh
    bash ./test/test-workbench.sh
    python3 -I test/test-context.py WorkbenchCLI
    python3 -IS test/test-slide-library.py
    bash ./test/test-upgrade-emacs.sh
    emacs -Q --batch -L test -l ert -l test-helper \
      -l test/unit/test-core.el \
      -l test/unit/test-async-eval.el \
      -l test/unit/test-jira.el \
      -l test/unit/test-terminals.el \
      -l test/unit/test-git.el \
      -l test/unit/test-files.el \
      -l test/unit/test-coding.el \
      -l test/unit/test-session.el \
      -l test/unit/test-knot.el \
      -l test/unit/test-ai.el \
      -l test/unit/test-ai-context.el \
      -l test/unit/test-trace.el \
      -l test/unit/test-org.el \
      -l test/unit/test-dashboard.el \
      -l test/unit/test-dashboard-canvas.el \
      -l test/unit/test-mermaid.el \
      -l test/unit/test-bugs.el \
      -l test/unit/test-workflow-bugs.el \
      -l test/unit/test-repos.el \
      -l test/unit/test-repos-queue.el \
      -l test/unit/test-repos-render.el \
      -l test/unit/test-visual.el \
      -l test/unit/test-command-centre.el \
      -l test/unit/test-canvas-draw.el \
      -l test/unit/test-canvas-ui.el \
      -l test/unit/test-canvas-path.el \
      -l test/unit/test-slides.el \
      -l test/unit/test-slides-markdown.el \
      -l test/unit/test-slide-library.el \
      -l test/unit/test-command-centre-canvas.el \
      -l test/unit/test-delivery.el \
      -l test/unit/test-delivery-api.el \
      -l test/unit/test-delivery-flow.el \
      -l test/unit/test-interface.el \
      -l test/unit/test-keybindings.el \
      -f ert-run-tests-batch-and-exit

# Check that no unit file depends on another suite's state or stubs.
test-isolated:
    for file in test/unit/test-*.el; do \
      emacs -Q --batch -L test -l ert -l test-helper -l "$file" \
        -f ert-run-tests-batch-and-exit || exit; \
    done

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
    cd tools/chiasmus && npm ci --engine-strict --ignore-scripts --omit=optional --no-audit --no-fund
    cd tools/chiasmus && npm rebuild tree-sitter-elisp
    cd tools/chiasmus && node -e 'require("tree-sitter-elisp")'

test-trace:
    cd tools/chiasmus && npm test

test-all:
    just test
    just test-daemon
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
