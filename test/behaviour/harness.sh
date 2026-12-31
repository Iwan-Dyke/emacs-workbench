# shellcheck shell=bash
# Sourced by test/run-behaviour-tests.sh in the disposable test environment.

# ── Helpers ──────────────────────────────────────────────────────────────────

die()  { printf '\033[0;31mFATAL:\033[0m %s\n' "$1" >&2; exit 1; }
info() { printf '\033[0;36m•\033[0m %s\n' "$1"; }
pass() { printf '\033[0;32m✓\033[0m %s\n' "$1"; PASSED=$((PASSED + 1)); }
fail() { printf '\033[0;31m✗\033[0m %s\n' "$1"; FAILED=$((FAILED + 1)); ERRORS+=("$1"); }

eval_or_fail() {
    local desc="$1"
    local expr="$2"
    local response

    response=$(timeout "$TIMEOUT" emacsclient --socket-name "$SOCKET" --eval "$expr" 2>&1) || {
        fail "$desc (evaluation failed: ${response:-timed out})"
        return 1
    }

    if [[ $# -eq 3 ]]; then
        printf -v "$3" '%s' "$response"
    fi
}

assert_equal() {
    local desc="$1"
    local expr="$2"
    local expected="$3"
    local result

    eval_or_fail "$desc" "$expr" result || return
    if [[ "$result" == "$expected" ]]; then
        pass "$desc"
    else
        fail "$desc (expected: $expected, got: $result)"
    fi
}

assert_not_nil() {
    local desc="$1"
    local expr="$2"
    local result

    eval_or_fail "$desc" "$expr" result || return
    if [[ -n "$result" && "$result" != "nil" ]]; then
        pass "$desc"
    else
        fail "$desc (got nil)"
    fi
}

assert_true() {
    local desc="$1"
    local expr="$2"
    local result

    eval_or_fail "$desc" "$expr" result || return
    if [[ "$result" == "t" ]]; then
        pass "$desc"
    else
        fail "$desc (expected t, got: $result)"
    fi
}

# ── Lifecycle ────────────────────────────────────────────────────────────────

stop_test_process() {
    local pid=$1 socket=${2:-}
    [[ -n "$pid" ]] || return 0
    if [[ -S "$socket" ]]; then
        # The server disconnects before exit hooks finish. Sending TERM too
        # would re-enter kill-emacs while it is still shutting down.
        timeout 3 emacsclient --socket-name "$socket" --eval "(kill-emacs)" >/dev/null 2>&1 || true
    else
        kill "$pid" 2>/dev/null || true
    fi
    local deadline=$((SECONDS + 5))
    while kill -0 "$pid" 2>/dev/null; do
        if (( SECONDS >= deadline )); then
            info "Stopping unresponsive test child $pid"
            kill -KILL "$pid" 2>/dev/null || true
            break
        fi
        sleep 0.1
    done
    wait "$pid" 2>/dev/null
}

stop_test_daemon() {
    local status=0
    stop_test_process "$DAEMON_PID" "${SOCKET:-}" || status=$?
    stop_test_process "$CLIENT_PID" || true
    DAEMON_PID=
    CLIENT_PID=
    return "$status"
}

cleanup() {
    stop_test_daemon || true
    if [[ -n "$RUN_DIR" ]]; then
        rm -rf -- "$RUN_DIR"
    fi
}

prepare_environment() {
    local dependency
    for dependency in emacs emacsclient git rsync timeout python3; do
        command -v "$dependency" >/dev/null || die "$dependency not found"
    done

    local doom_source="${EMACSDIR:-${XDG_CONFIG_HOME:-$HOME/.config}/emacs}"
    if [[ ! -x "$doom_source/bin/doom" && -z "${EMACSDIR:-}" ]]; then
        doom_source="$HOME/.emacs.d"
    fi
    [[ -x "$doom_source/bin/doom" ]] || die "Doom not found at $doom_source"
    local straight_source="${DOOMLOCALDIR:-$doom_source/.local}/straight"

    RUN_DIR=$(mktemp -d "${TMPDIR:-/tmp}/wb-test.XXXXXXXX") || die "Cannot create test home"
    # Preserve the display connection after switching the XDG runtime dir.
    if [[ -n ${WAYLAND_DISPLAY:-} && $WAYLAND_DISPLAY != /* && -n ${XDG_RUNTIME_DIR:-} ]]; then
        export WAYLAND_DISPLAY="$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY"
    fi
    export HOME="$RUN_DIR/home"
    export XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
    export XDG_CACHE_HOME="$HOME/.cache" XDG_STATE_HOME="$HOME/.local/state"
    export XDG_RUNTIME_DIR="$RUN_DIR" WORKBENCH_PROFILE="$PROFILE"
    export EMACSDIR="$HOME/.emacs.d" DOOMDIR="$HOME/.config/doom"
    export GIT_ALLOW_PROTOCOL=file
    # A socket probe during startup must never launch a fallback editor.
    unset ALTERNATE_EDITOR EMACS_SERVER_FILE
    unset JIRA_CONFIG_FILE JIRA_API_TOKEN JIRA_AUTH_TYPE JIRA_SERVER JIRA_LOGIN JIRA_INSTALLATION
    unset DOOMLOCALDIR DOOMPROFILE DOOMPROFILELOADFILE DOOMPROFILELOADPATH
    SOCKET="$RUN_DIR/socket"

    export WORKBENCH_TEST_ROOT="$HOME/code/emacs-workbench"
    export WORKBENCH_TEST_LAUNCHER="$REPO_ROOT/bin/workbench"
    mkdir -p "$DOOMDIR/profiles" "$EMACSDIR/.local/straight" "$HOME/bin" "$HOME/org" "$HOME/code" ||
        die "Cannot create test directories"
    rsync -a --exclude='*.elc' --exclude='*.eln' \
        "$REPO_ROOT/doom/"{init.el,config.el,packages.el,modules,fonts,themes,examples} "$DOOMDIR/" ||
        die "Cannot copy workbench configuration"
    mkdir -p "$HOME/.config/tools"
    cp "$REPO_ROOT/tools/"{canvas_png.py,slide_*.py} "$HOME/.config/tools/" ||
        die "Cannot stage local presentation readers"
    cp "$REPO_ROOT/doom/profiles/"{personal.el,work.el} "$DOOMDIR/profiles/" ||
        die "Cannot copy workbench profiles"
    cp "$REPO_ROOT/test/fixtures/"{links-steps,home-steps,key-steps,slides-steps,chiasmus-steps,theme-steps,web}.el "$HOME/bin/" ||
        die "Cannot copy offline navigation fixtures"
    if [[ ( "$SUITE" == all || "$SUITE" == chiasmus-text ) &&
          -d "$REPO_ROOT/tools/chiasmus/lineage/.deps/sqlglot" ]]; then
        cp -R "$REPO_ROOT/test/fixtures/chiasmus/orders" "$HOME/orders" &&
            git -C "$HOME/orders" init --quiet && git -C "$HOME/orders" add . ||
            die "Cannot stage the synthetic Data Flow checkout"
    fi
    rsync -a --exclude=/.local/ --exclude=/eln-cache/ --exclude=/server/ "$doom_source/" "$EMACSDIR/" ||
        die "Cannot copy Doom"
    rsync -a "$straight_source/" "$EMACSDIR/.local/straight/" ||
        die "Cannot copy installed packages"

    # Repo operations stay local and UI startup can exercise vterm without accounts.
    # Snapshot the source so edits or commits during a run cannot change fetch.
    git clone --quiet --no-hardlinks "$REPO_ROOT" "$RUN_DIR/upstream" ||
        die "Cannot snapshot the test upstream"
    git -C "$RUN_DIR/upstream" checkout -q -b "fixture-$$" ||
        die "Cannot create a test branch"
    git clone --quiet --no-hardlinks "$RUN_DIR/upstream" "$WORKBENCH_TEST_ROOT" ||
        die "Cannot create git fixture"
    cat > "$HOME/org/workbench-test.org" <<'ORG'
:PROPERTIES:
:ID: workbench-behaviour-test
:END:
#+title: Workbench behaviour test
ORG
    printf '(setq workbench-jira-project "WB" workbench-jira-user "test@example.invalid" workbench-jira-team-id "test-team")\n' > "$DOOMDIR/profiles/local.el"
    if [[ "$SUITE" = all || "$SUITE" = home || "$SUITE" = endurance ]]; then
        cp "$REPO_ROOT/test/fixtures/home-probe.el" "$HOME/bin/"
        printf '(load (expand-file-name "~/bin/home-probe.el") nil t)\n' >> "$DOOMDIR/profiles/local.el"
    elif [[ "$SUITE" = files-frames ]]; then
        # Read the user's explicit override before the first real client connects.
        printf "(setq workbench-startup-workspaces '(web slide-library repos web))\n" >> "$DOOMDIR/profiles/local.el"
    fi
    local command
    for command in codex claude kiro-cli jira colima docker curl; do
        printf '#!/bin/sh\nexit 0\n' > "$HOME/bin/$command"
        chmod +x "$HOME/bin/$command" || die "Cannot create $command fixture"
    done
    cat > "$HOME/bin/jira" <<'SH'
#!/bin/sh
if [ -f "$HOME/delivery-clock" ]; then
    exec python3 -I "$HOME/bin/delivery-jira.py" "$@"
fi
case "$*" in
    *"issue view WB-12"*) printf 'Task  🔑 WB-12  👪 WB-1\n\nTaylor • Wed, 24 Nov 21 • Latest comment\n\nReady for review\n' ;;
    *"status = \"Empty\""*) printf '\033[0;31m✗\033[0m No result found for given query in project "WB"\n' >&2; exit 1 ;;
    *"status = \"Offline\""*) printf 'Could not connect\n' >&2; exit 1 ;;
    *"issue list"*"--csv --no-headers"*) ;;
    *) echo "Expected a CSV Jira query" >&2; exit 1 ;;
esac
case "$*" in
    *'statusCategory = "To Do"'*) printf 'WB-16,Document project shortcuts,Morgan,,Next\n' ;;
    *"status = \"Backlog\""*) printf 'WB-20,"Sort alerts, then triage",,2021-04-01 11:00:00\n' ;;
    *"status = \"In Progress\""*) printf 'WB-12,Review dashboard navigation,Taylor,\n' ;;
    *"status = \"Next\""*) printf 'WB-16,Document project shortcuts,Morgan,\n' ;;
    *"status = \"Review\""*) printf 'WB-19,Check the ticket link,Sam,2021-05-02 10:00:00\n' ;;
    *"status = \"Done\""*)
        printf 'WB-11,Restore the previous layout,Alex,\n'
        for key in 10 9 8 7 6; do printf 'WB-%d,Done item %d,Alex,\n' "$key" "$key"; done ;;
    *KEY,SUMMARY,TYPE,UPDATED*) printf 'WB-12,Review dashboard navigation,Task,\n' ;;
    *" -s In Progress "*KEY,SUMMARY,ASSIGNEE,UPDATED*)
        printf 'WB-12,Review dashboard navigation,Taylor,\nWB-18,Another team,Lee,\n' ;;
esac
SH
    if [[ "$SUITE" = delivery ]]; then
        cp "$REPO_ROOT/test/fixtures/"delivery-{api.py,jira.py,plan.el,steps.el} "$HOME/bin/" ||
            die "Cannot copy delivery fixtures"
        export JIRA_CONFIG_FILE="$HOME/fixture.yml" JIRA_API_TOKEN=synthetic JIRA_AUTH_TYPE=basic
        printf 'server: https://fixture.atlassian.net\nlogin: fixture@example.invalid\n' > "$JIRA_CONFIG_FILE"
        cat > "$HOME/bin/curl" <<'SH'
#!/bin/sh
exec python3 -I "$HOME/bin/delivery-api.py" "$@"
SH
        touch "$HOME/delivery-clock"
        printf '(setq workbench-jira-team-name "Example Data Engineering" workbench-jira-team-wip-limit 3 workbench-delivery-time-zone "UTC")\n' >> "$DOOMDIR/profiles/local.el"
    fi
    # Use the same client for the nested terminal as for the graphical frame.
    ln -s "$(command -v emacsclient)" "$HOME/bin/test-emacsclient" || die "Cannot stage emacsclient"
    # Retain the invoking Just binary even if the login shell drops local tools.
    if command -v just >/dev/null 2>&1; then
        ln -s "$(command -v just)" "$HOME/bin/just" || die "Cannot expose just to the test daemon"
    fi
    # Login shells may rebuild PATH, even when the parent has our fixtures.
    export SHELL=/bin/bash
    cat > "$HOME/.bash_profile" <<'SH'
export PATH="$HOME/bin:$PATH"
SH
    cp "$HOME/.bash_profile" "$HOME/.bashrc"
    for command in codex claude kiro-cli; do
        cat > "$HOME/bin/$command" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$PWD" >> "$HOME/agent-${0##*/}${*:+ $*}.log"
if [[ ${0##*/} == codex ]]; then
    # Model the alternate screen so a missing inline flag loses history.
    if [[ $1 != --no-alt-screen ]]; then printf '\033[?1049h'; fi
    printf 'Answer line %s\n' {1..400}
fi
SH
    done
    export PATH="$HOME/bin:$PATH"
    cd "$HOME" || die "Cannot enter test home"

    info "Syncing the copied Doom installation"
    if ! EMACS="$(command -v emacs)" "$EMACSDIR/bin/doom" --no-color --force sync -U --no-env > "$RUN_DIR/sync.log" 2>&1; then
        tail -n 25 "$RUN_DIR/sync.log" >&2
        die "Doom sync failed"
    fi
    mkdir -p "$EMACSDIR/.local/cache" || die "Cannot prepare Treemacs fixture"
    printf '* Saved workspace\n' > "$EMACSDIR/.local/cache/treemacs-persist" ||
        die "Cannot seed a previous Treemacs workspace"
    if [[ -n ${WORKBENCH_TEST_VTERM_MODULE:-} ]]; then
        local version module
        version=$(emacs -Q --batch --eval '(princ emacs-version)') || die "Cannot identify test Emacs"
        module="$EMACSDIR/.local/straight/build-$version/vterm/vterm-module.so"
        if [[ ! -f "$module" ]]; then
            install -m 755 "$WORKBENCH_TEST_VTERM_MODULE" "$module" || die "Cannot stage vterm for test daemon"
        fi
    fi
}

run_terminal_test() {
    command -v script >/dev/null || die "$SUITE requires util-linux script"
    # Closed CI stdin can introduce a stray NUL and put Evil in visual
    # state. Keep a private, empty input open for the duration of the run.
    mkfifo "$RUN_DIR/terminal-input" || die "Cannot isolate terminal input"
    export WORKBENCH_TEST_DRIVER=$1
    # The child shell expands the exported driver path.
    # shellcheck disable=SC2016
    TERM=xterm-256color timeout 90 script -eqc \
        'stty rows 36 cols 120; exec emacs -nw -l "$WORKBENCH_TEST_DRIVER"' /dev/null \
        <>"$RUN_DIR/terminal-input" >/dev/null
}

start_daemon() {
    info "Starting test daemon (profile: $PROFILE)"
    emacs --fg-daemon="$SOCKET" > "$RUN_DIR/daemon.log" 2>&1 &
    DAEMON_PID=$!

    local deadline=$((SECONDS + 20))
    while (( SECONDS < deadline )); do
        if timeout 1 emacsclient --socket-name "$SOCKET" --eval 't' >/dev/null 2>&1; then
            info "Daemon started"
            return
        fi
        kill -0 "$DAEMON_PID" 2>/dev/null || break
        sleep 0.2
    done
    tail -n 25 "$RUN_DIR/daemon.log" >&2
    die "Daemon did not start"
}

trigger_startup() {
    info "Opening frame to trigger startup hooks..."

    # Open a frame to run the normal session hooks before any test actions.
    emacsclient --socket-name "$SOCKET" -c > "$RUN_DIR/frame.log" 2>&1 &
    CLIENT_PID=$!

    local deadline=$((SECONDS + 20))
    while (( SECONDS < deadline )); do
        if [[ $(timeout "$TIMEOUT" emacsclient --socket-name "$SOCKET" --eval \
            '(bound-and-true-p workbench--startup-workspaces-opened)' 2>/dev/null) == t ]]; then
            info "Startup complete"
            if [[ "$SUITE" = delivery ]]; then test_open_pace; fi
            return
        fi
        kill -0 "$CLIENT_PID" 2>/dev/null || break
        sleep 0.25
    done
    tail -n 25 "$RUN_DIR/daemon.log" "$RUN_DIR/frame.log" >&2
    die "Graphical startup did not complete"
}
