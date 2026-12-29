#!/usr/bin/env bash
set -uo pipefail

# Behaviour test harness for emacs-workbench.
# Starts an isolated Doom daemon and checks it via emacsclient.
#
# Usage: test/run-behaviour-tests.sh [work|personal] [suite]
# Suites: all, home, slides, endurance, files-frames, delivery, delivery-demo, chiasmus-text, knot, knot-text, knot-mouse, knot-bench
# Default profile: work (has the most to test — command centre, Jira board)
# Requires a synced Doom installation and a graphical display.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROFILE="${1:-work}"
SUITE="${2:-all}"
DEMO=false
TIMEOUT=5
PASSED=0
FAILED=0
ERRORS=()
RUN_DIR=""
DAEMON_PID=""
CLIENT_PID=""

# shellcheck source=test/behaviour/harness.sh
source "$REPO_ROOT/test/behaviour/harness.sh" || exit 1
# shellcheck source=test/behaviour/home.sh
source "$REPO_ROOT/test/behaviour/home.sh" || exit 1
# shellcheck source=test/behaviour/delivery.sh
source "$REPO_ROOT/test/behaviour/delivery.sh" || exit 1
# shellcheck source=test/behaviour/startup.sh
source "$REPO_ROOT/test/behaviour/startup.sh" || exit 1
# shellcheck source=test/behaviour/command-centre.sh
source "$REPO_ROOT/test/behaviour/command-centre.sh" || exit 1
# shellcheck source=test/behaviour/slides.sh
source "$REPO_ROOT/test/behaviour/slides.sh" || exit 1
# shellcheck source=test/behaviour/interface.sh
source "$REPO_ROOT/test/behaviour/interface.sh" || exit 1
# shellcheck source=test/behaviour/tools.sh
source "$REPO_ROOT/test/behaviour/tools.sh" || exit 1
# shellcheck source=test/behaviour/project.sh
source "$REPO_ROOT/test/behaviour/project.sh" || exit 1
# shellcheck source=test/behaviour/popups.sh
source "$REPO_ROOT/test/behaviour/popups.sh" || exit 1
# shellcheck source=test/behaviour/files.sh
source "$REPO_ROOT/test/behaviour/files.sh" || exit 1
# shellcheck source=test/behaviour/ai.sh
source "$REPO_ROOT/test/behaviour/ai.sh" || exit 1
# shellcheck source=test/behaviour/trace.sh
source "$REPO_ROOT/test/behaviour/trace.sh" || exit 1
# shellcheck source=test/behaviour/org.sh
source "$REPO_ROOT/test/behaviour/org.sh" || exit 1
# shellcheck source=test/behaviour/repos.sh
source "$REPO_ROOT/test/behaviour/repos.sh" || exit 1

# ── Main ─────────────────────────────────────────────────────────────────────

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

case "$PROFILE" in
    work|personal) ;;
    *) die "Expected work or personal profile, got $PROFILE" ;;
esac

printf '\n\033[1mEmacs Workbench — Behaviour Tests (%s profile)\033[0m\n\n' "$PROFILE"

case "$SUITE" in
    all|home|slides|endurance|files-frames|chiasmus-text|knot|knot-text|knot-mouse|knot-bench) ;;
    delivery|delivery-demo)
        [[ "$PROFILE" = work ]] || die "Delivery requires the work profile"
        if [[ "$SUITE" = delivery-demo ]]; then
            DEMO=true
            SUITE=delivery
        fi
        ;;
    *) die "Expected all, home, slides, endurance, files-frames, delivery, delivery-demo, chiasmus-text, knot, knot-text, knot-mouse or knot-bench suite, got $SUITE" ;;
esac

prepare_environment
if [[ "$SUITE" == chiasmus-text ]]; then
    [[ -f "$REPO_ROOT/tools/chiasmus/node_modules/chiasmus/dist/mcp-server.js" ]] ||
        die "Run just setup-trace for the Chiasmus terminal suite"
    export WORKBENCH_CHIASMUS_RESULT="$RUN_DIR/result"
    run_terminal_test "$HOME/bin/chiasmus-steps.el"
    status=$?
    [[ -s "$WORKBENCH_CHIASMUS_RESULT" ]] || die "Emacs exited without a Chiasmus result"
    cat "$WORKBENCH_CHIASMUS_RESULT"
    exit "$status"
fi
if [[ "$SUITE" == knot* ]]; then
    [[ ("$PROFILE" == personal || "$SUITE" != knot-bench) &&
        ${WORKBENCH_KNOT_PYTHON:-} == /* && -x $WORKBENCH_KNOT_PYTHON ]] ||
        die "Set WORKBENCH_KNOT_PYTHON to an absolute KNOT Python executable. Use personal for benchmarks"
    mkdir -p "$HOME/.config/tools"
    cp "$REPO_ROOT/tools/"knot_{agenda.py,bridge.py,questions.cjs,motion.cjs} "$HOME/.config/tools/" || die "Cannot stage bridge"
    export WORKBENCH_KNOT_RESULT="$RUN_DIR/result" WORKBENCH_KNOT_SUITE="$SUITE"
    export TMPDIR="$RUN_DIR" KNOT_CONFIG="$RUN_DIR/config.json" KNOT_DATA_ROOT="$RUN_DIR/not-selected"
    touch "$WORKBENCH_KNOT_RESULT"
    export WORKBENCH_KNOT_DRIVER="$REPO_ROOT/test/knot/e2e.el"
    if [[ "$SUITE" == knot-mouse ]]; then
        command -v xvfb-run >/dev/null || die "knot-mouse needs a private Xvfb display"
        command -v node >/dev/null || die "Questions needs Node"
        unset WAYLAND_DISPLAY
        # The child must expand DISPLAY after xvfb-run selects its private server.
        # shellcheck disable=SC2016
        GDK_BACKEND=x11 timeout 180 xvfb-run -a -s "-screen 0 1600x1040x24 -nolisten tcp" \
            sh -c 'export KNOT_XTEST_DISPLAY=$DISPLAY; exec emacs -g 163x46+0+0 -l "$WORKBENCH_KNOT_DRIVER"'
    elif [[ "$SUITE" == knot-text ]]; then
        run_terminal_test "$WORKBENCH_KNOT_DRIVER"
    else
        timeout 300 emacs -l "$WORKBENCH_KNOT_DRIVER"
    fi
    status=$?
    cat "$WORKBENCH_KNOT_RESULT"
    [[ -s "$WORKBENCH_KNOT_RESULT" ]] || die "Emacs exited without a result"
    exit "$status"
fi
start_daemon
if [[ "$SUITE" = delivery ]]; then
    seed_delivery
fi
trigger_startup
if [[ "$SUITE" = all || "$SUITE" = home || "$SUITE" = endurance ]]; then
    assert_true "Home alone starts no application services, network requests or refresh timers" \
        '(or (wb-home-cold-p) (list :unexpected wb-home-starts))'
fi

# Use a fresh daemon for the two-client test so it starts with its own layouts.
if [[ "$DEMO" = true ]]; then
    [[ "$FAILED" -eq 0 ]] || die "Could not prepare the synthetic plan"
    info "Synthetic team only. Close the temporary frame to discard this demo."
    info "j/k move, Tab expands Stories, p opens People, ? lists keys."
    wait "$CLIENT_PID"
    exit "$?"
elif [[ "$SUITE" = home ]]; then
    test_home
elif [[ "$SUITE" = slides ]]; then
    test_slides
elif [[ "$SUITE" = endurance ]]; then
    test_endurance
elif [[ "$SUITE" = files-frames ]]; then
    test_files_frames
elif [[ "$SUITE" = delivery ]]; then
    test_delivery
else
    test_profile_detection
    test_startup_workspaces
    test_command_centre
    test_keybindings
    test_additional_keybindings
    test_action_search
    test_evil_states
    test_vterm_bindings
    test_window_navigation
    test_jira_config
    test_treemacs_config
    test_theme
    test_persp_config
    test_lsp_config
    test_formatting
    test_mermaid
    test_resize_mode
    test_cc_refresh
    test_org_agenda_live
    test_org_integration
    test_ai_workspace
    test_ai_context
    test_trace
    test_chiasmus
    test_files_workspace
    test_popup_terminal
    test_popup_magit
    test_full_layout
    test_project_dashboard
    test_visual_enhancements
    test_markdown_preview
    test_repos_workspace
    test_slides
    test_local_links
fi

# Count a forced daemon shutdown as a failure, even if all views passed.
stop_test_daemon || fail "Test daemon did not exit cleanly"

# ── Summary ──────────────────────────────────────────────────────────────────

printf '\n── Summary ──\n'
printf '\033[0;32m%d passed\033[0m' "$PASSED"
if [[ "$FAILED" -gt 0 ]]; then
    printf ', \033[0;31m%d failed\033[0m\n' "$FAILED"
    printf '\nFailures:\n'
    for err in "${ERRORS[@]}"; do
        printf '  • %s\n' "$err"
    done
    exit 1
else
    printf ', 0 failed\n'
fi
