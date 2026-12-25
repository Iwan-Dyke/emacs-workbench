#!/usr/bin/env bash
set -uo pipefail

# Behaviour test harness for emacs-workbench.
# Starts an isolated Doom daemon and checks it via emacsclient.
#
# Usage: test/run-behaviour-tests.sh [work|personal] [suite]
# Suites: all, files-frames, delivery, delivery-demo, knot, knot-text, knot-mouse, knot-bench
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
    local pid=$1
    [[ -n "$pid" ]] || return 0
    if kill "$pid" 2>/dev/null; then
        # A shutdown hook can hang after the socket has disappeared. Only
        # signal the child we started, and never wait indefinitely on it.
        local deadline=$((SECONDS + 5))
        while kill -0 "$pid" 2>/dev/null; do
            if (( SECONDS >= deadline )); then
                info "Stopping unresponsive test child $pid"
                kill -KILL "$pid" 2>/dev/null || true
                break
            fi
            sleep 0.1
        done
    fi
    wait "$pid" 2>/dev/null || true
}

cleanup() {
    if [[ -n "$DAEMON_PID" && -S "$SOCKET" ]]; then
        timeout 3 emacsclient --socket-name "$SOCKET" --eval "(kill-emacs)" >/dev/null 2>&1 || true
    fi
    stop_test_process "$CLIENT_PID"
    stop_test_process "$DAEMON_PID"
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
    cp -R "$REPO_ROOT/doom/"{init.el,config.el,packages.el,modules,fonts,themes,examples} "$DOOMDIR/" ||
        die "Cannot copy workbench configuration"
    mkdir -p "$HOME/.config/tools"
    cp "$REPO_ROOT/tools/"{canvas_png.py,slide_library.py,slide_powerpoint.py} "$HOME/.config/tools/" ||
        die "Cannot stage local presentation readers"
    cp "$REPO_ROOT/doom/profiles/"{personal.el,work.el} "$DOOMDIR/profiles/" ||
        die "Cannot copy workbench profiles"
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

    # Open a frame — this triggers server-after-make-frame-hook which
    # creates startup workspaces and shows the command centre.
    emacsclient --socket-name "$SOCKET" -c > "$RUN_DIR/frame.log" 2>&1 &
    CLIENT_PID=$!

    local deadline=$((SECONDS + 20))
    while (( SECONDS < deadline )); do
        if [[ $(timeout "$TIMEOUT" emacsclient --socket-name "$SOCKET" --eval \
            '(bound-and-true-p workbench--startup-workspaces-opened)' 2>/dev/null) == t ]]; then
            info "Startup workspaces opened"
            return
        fi
        kill -0 "$CLIENT_PID" 2>/dev/null || break
        sleep 0.25
    done
    tail -n 25 "$RUN_DIR/daemon.log" "$RUN_DIR/frame.log" >&2
    die "Graphical startup did not complete"
}

# ── Test Suites ──────────────────────────────────────────────────────────────

seed_delivery() {
    assert_true "save the six-person plan before creating the first frame" \
        '(progn (load (expand-file-name "~/bin/delivery-plan.el") nil t)
                (workbench-delivery--store (workbench-test-delivery-plan) nil) t)'
}

delivery_check() {
    assert_true "$1" "(with-selected-window (get-buffer-window \"*command-centre*\" t) $2)"
}

test_delivery() {
    info "── Workflow delivery ──"
    TIMEOUT=14
    assert_true "the shared worker has finished" \
        '(progn (load (expand-file-name "~/bin/delivery-steps.el") nil t) (wb-delivery-ready))'
    delivery_check "open to team outcomes and separate outside WIP" '(wb-delivery-overview-p)'
    delivery_check "one ranked child search and one evidence batch replace per-ticket requests" \
        '(and (= 1 (wb-delivery-calls "stories")) (= 1 (wb-delivery-calls "batch"))
              (= 1 (wb-delivery-calls "starts")) (= 1 (wb-delivery-calls "assigned"))
              (= 1 (wb-delivery-calls "tasks")) (= 0 (wb-delivery-calls "assigned-cli"))
              (= 0 (wb-delivery-calls "detail")) (= 0 (wb-delivery-calls "unexpected")))'
    delivery_check "the Org cache gets only personal WIP" \
        '(equal (workbench-delivery--keys (workbench-jira-cache-tickets)) (quote ("WB-101")))'
    delivery_check "Enter or l enters tickets, i inspects the selection, h or q returns to its Feature" \
        '(wb-delivery-branch)'
    delivery_check "Tab pins separate reports and Shift-Tab folds all after a refresh" \
        '(wb-delivery-report)'
    delivery_check "H reveals only the rest of the last week in place on Canvas and text" \
        '(wb-delivery-week)'
    delivery_check "one batch clocks parallel Stories, recovers and keeps Feature WIP at one" \
        '(wb-delivery-parallel)'
    delivery_check "Task limits span the workflow and T i q returns to the selected Story" \
        '(wb-delivery-tasks)'
    delivery_check "a workflow without Stories opens all non-Features in place and flags unapproved types" \
        '(wb-delivery-mixed-work)'
    delivery_check "a failed Task search is incomplete until a verified refresh" \
        '(wb-delivery-tasks-failure)'
    delivery_check "narrow window and zoom preserve the selected workflow" '(wb-delivery-resize)'
    delivery_check "expand the native tree and return to the overview" \
        '(and (wb-delivery-key "e" "e" "TAB") (wb-delivery-seen "WB-110")
              (wb-delivery-seen "Dependency")
              (wb-delivery-key "TAB" "e") (wb-delivery-overview-p))'
    delivery_check "yesterday's comment opens its own evidence and returns to the same event" \
        '(and (wb-delivery-key "y" "k")
              (equal (workbench-delivery--key) "WB-103")
              (looking-at-p " *WB-103 +Jules commented")
              (let ((event workbench-delivery--target))
                (and (wb-delivery-detail) (equal "C" workbench-delivery--selected)
                     (wb-delivery-seen "Support confirmed the report is live.")
                     (wb-delivery-key "q")
                     (equal event workbench-delivery--target)))
              (wb-delivery-key "o") (equal "A" workbench-delivery--selected))'
    delivery_check "a dependency links to the right workflow and back to the exact signal" \
        '(and (wb-delivery-key "t") (wb-delivery-seen "Platform access request WB-210")
              (equal (workbench-delivery--key) "WB-102")
              (wb-delivery-detail) (equal "B" workbench-delivery--selected)
              (wb-delivery-seen "Noor (lead)") (wb-delivery-key "c")
              (let ((start (window-start)))
                (and (> start 1) (wb-delivery-refresh)
                     (= start (window-start))
                     (eq (get-text-property (point) (quote delivery-section)) (quote comments))))
              (wb-delivery-key "q")
              (equal "A" workbench-delivery--selected)
              (eq workbench-delivery--page (quote signals))
              (equal (workbench-delivery--key) "WB-102") (wb-delivery-key "o"))'
    delivery_check "the selected Story survives a background refresh" \
        '(and (wb-delivery-key "n" "j") (equal (workbench-delivery--key) "WB-110")
              (wb-delivery-seen "Needs value") (wb-delivery-seen "Prepared")
              (let ((before (window-start)))
                (and (wb-delivery-refresh) (equal (workbench-delivery--key) "WB-110")
                     (= (window-start) before)))
              (wb-delivery-key "o"))'
    delivery_check "Feature includes Done, In Progress and ranked To Do, with Backlog separate" \
        '(and (wb-delivery-key "f") (wb-delivery-seen "WB-108") (wb-delivery-seen "WB-101")
              (wb-delivery-seen "WB-106") (wb-delivery-seen "WB-110")
              (not (wb-delivery-seen "Retire legacy exports"))
              (wb-delivery-key "u") (wb-delivery-seen "Retire legacy exports")
              (wb-delivery-key "o"))'
    delivery_check "inspect the current outcome, recorded value and chronological comments" \
        '(and (wb-delivery-detail) (wb-delivery-key "v")
              (wb-delivery-seen "Finance can close the books without manual checks.")
              (wb-delivery-key "c") (wb-delivery-seen "The last three sample days now balance.")
              (wb-delivery-key "d") (wb-delivery-seen "Business benefit:")
              (wb-delivery-key "q" "o"))'
    delivery_check "an unchanged redraw and refresh reuse verified fields and comments" \
        '(let ((details (wb-delivery-calls "detail")) (batches (wb-delivery-calls "batch")))
           (and (wb-delivery-detail) (wb-delivery-key "r") (wb-delivery-refresh)
                (= details (wb-delivery-calls "detail")) (= batches (wb-delivery-calls "batch"))
                (wb-delivery-key "o")))'
    delivery_check "i and Return show the full issue inside Emacs without a second read" \
        '(wb-delivery-ticket-check)'
    delivery_check "Tab follows the parent in Emacs and q returns to the selected link" \
        '(wb-delivery-follow-link)'
    delivery_check "a partial thread fetches older full comments on demand, in order" \
        '(wb-delivery-thread)'
    delivery_check "the active older Story still counts once and has a separate owner" \
        '(and (wb-delivery-key "j") (wb-delivery-detail) (wb-delivery-seen "Violation")
              (wb-delivery-seen "Harper") (wb-delivery-seen "Grant read access")
              (wb-delivery-seen "Jira assignee") (wb-delivery-seen "Platform access team"))'
    delivery_check "support, move and return without issuing a Jira request" '(wb-delivery-allocation)'
    delivery_check "a prepared next pull is deliberate and local only" '(wb-delivery-start)'
    delivery_check "the reference board has four stages and returns to delivery" \
        '(and (wb-delivery-key "b")
              (if (workbench-cc-canvas-available-p)
                  (and (= 4 (length (plist-get (plist-get workbench-cc-canvas--state :model) :columns)))
                       (eq (key-binding "/") (quote workbench-cc-canvas-find)))
                (wb-delivery-seen "Next for development"))
              (wb-delivery-key "q") (eq workbench-delivery--page (quote overview)))'
    delivery_check "unavailable queue disables choosing work and retains last success" \
        '(wb-delivery-failure "next")'
    delivery_check "failed comments are distinct from no comments" '(wb-delivery-failure "comments")'
    delivery_check "a failed Feature read leaves progress unknown" '(wb-delivery-failure "stories")'
    delivery_check "I and Return on the board preserve the selected ticket on return" \
        '(wb-delivery-board-inspect)'
    delivery_check "search and page Jira people, cancel, then m j k Return saves one local revision" \
        '(wb-delivery-directory-check)'
    delivery_check "directory refusal keeps verified suggestions and permits a name-only move" \
        '(wb-delivery-directory-denied)'

    info "Restarting the isolated daemon against the same private plan"
    timeout 3 emacsclient --socket-name "$SOCKET" --eval "(kill-emacs)" >/dev/null 2>&1 || true
    stop_test_process "$CLIENT_PID"
    stop_test_process "$DAEMON_PID"
    start_daemon
    trigger_startup
    assert_true "fresh daemon loads its work profile" \
        '(progn (load (expand-file-name "~/bin/delivery-steps.el") nil t) (wb-delivery-ready))'
    delivery_check "home, support, chosen work and unchanged Jira facts survive a restart" \
        '(and (wb-delivery-support-check)
              (equal (plist-get (plist-get (wb-delivery-row "C") :flow) :items) (quote ("WB-105")))
              (= 3 (plist-get workbench-delivery--model :wip)))'
    delivery_check "only chosen Jira and name-only allocations survive restart" \
        '(and (= 8 (length (plist-get workbench-delivery--plan :people)))
              (equal "A" (plist-get (workbench-delivery--person workbench-delivery--plan "jira:nine") :home))
              (let ((local (car (last (plist-get workbench-delivery--plan :people)))))
                (and (string-prefix-p "local:" (plist-get local :id))
                     (equal "Alex" (plist-get local :name)) (equal "C" (plist-get local :home))))
              (not workbench-delivery--directory))'
    delivery_check "explicit linking keeps the local workflow without adding a duplicate" \
        '(wb-delivery-connect)'
    delivery_check "expand an empty workflow in place, link a Feature, allocate a lead and rename" \
        '(wb-delivery-setup)'
}

test_profile_detection() {
    info "── Profile Detection ──"

    assert_equal "profile is $PROFILE" \
        'workbench/profile' \
        "\"$PROFILE\""

    if [[ "$PROFILE" == "work" ]]; then
        assert_equal "default AI tool is kiro (work)" \
            'workbench/default-ai-tool' \
            '"kiro"'
        assert_equal "command centre view is delivery (work)" \
            'workbench/command-centre-view' \
            "delivery"
    else
        assert_equal "default AI tool is codex (personal)" \
            'workbench/default-ai-tool' \
            '"codex"'
    fi
}

test_startup_workspaces() {
    info "── Startup Workspaces ──"

    assert_true "startup workspaces flag is set" \
        '(bound-and-true-p workbench--startup-workspaces-opened)'

    assert_true "agenda workspace exists" \
        '(not (null (+workspace-exists-p "agenda")))'

    assert_true "ai workspace exists" \
        '(not (null (+workspace-exists-p "ai")))'

    assert_true "files workspace exists" \
        '(not (null (+workspace-exists-p "files")))'

    assert_true "repos workspace exists" \
        '(not (null (+workspace-exists-p "repos")))'

    assert_true "the profile home leads the ordered startup workspaces" \
        '(let ((home (if (equal workbench/profile "work") "PACE" "main")))
           (and (equal +workspaces-main home)
                (equal (+workspace-list-names) (list home "agenda" "repos" "files" "slides" "ai"))))'

    assert_true "Slides starts in the library without opening a deck and q returns home" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (and (equal (+workspace-current-name) +workspaces-main)
                (progn
                  (+workspace-switch "slides")
                  (set-buffer (window-buffer))
                  (and (derived-mode-p (quote workbench-slide-library-mode))
                       (not (get-buffer workbench-slides--name))
                       (not workbench-slide-library--scan)
                       (string-search "Add a local folder" (buffer-string))
                       (progn (call-interactively (key-binding "q"))
                              (equal (+workspace-current-name) +workspaces-main))))))'

    assert_true "retrying startup leaves the active workspace and running agent intact" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (let ((name (+workspace-current-name))
                 (agent (get-buffer (format "*%s*" workbench/default-ai-tool))))
             (cl-letf (((symbol-function (quote workbench--startup-destination))
                        (lambda (&rest _) (throw (quote duplicate) nil))))
               (catch (quote duplicate)
                 (workbench/open-startup-workspaces)
                 (and (equal (+workspace-current-name) name)
                      (buffer-live-p agent)
                      (eq agent (get-buffer (format "*%s*" workbench/default-ai-tool))))))))'

    assert_true "home returns to the right profile without a second Jira request" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (let ((refreshes 0))
             (cl-letf (((symbol-function (quote workbench-cc-refresh))
                        (lambda () (cl-incf refreshes))))
               (+workspace-switch "repos")
               (set-buffer (window-buffer))
               (call-interactively (key-binding (kbd "SPC w h")))
               (and (equal (+workspace-current-name) +workspaces-main)
                    (zerop refreshes)
                    (if (equal workbench/profile "work")
                        (eq (window-buffer) (get-buffer "*command-centre*"))
                      (not (get-buffer "*command-centre*")))))))'
}

test_command_centre() {
    info "── Command Centre ──"

    if [[ "$PROFILE" != "work" ]]; then
        info "(skipped — work profile only)"
        return
    fi

    assert_true "command centre buffer exists" \
        '(buffer-live-p (get-buffer "*command-centre*"))'

    assert_equal "command centre is in normal evil state" \
        '(with-current-buffer "*command-centre*" evil-state)' \
        "normal"

    assert_equal "command centre major mode" \
        '(with-current-buffer "*command-centre*" major-mode)' \
        "workbench-cc-mode"

    assert_true "delivery opens first and b reaches the reference board" \
        '(let ((deadline (+ (float-time) 5)))
           (while (and (not workbench-cc--data) (< (float-time) deadline))
             (accept-process-output nil 0.05))
           (with-selected-window (get-buffer-window "*command-centre*" t)
             (and (eq workbench-delivery--page (quote overview))
                  (eq (key-binding "b") (quote workbench-delivery-board))
                  (progn (call-interactively (key-binding "b"))
                         (eq workbench-delivery--page (quote board))))))'

    # Exercise the original opt-in five-column renderer and team fallback too.
    assert_true "legacy board can still be selected independently" \
        '(progn (setq workbench/command-centre-view (quote jira-canvas)
                      workbench-cc--data nil)
                (workbench-cc-refresh) t)'
    assert_true "command centre renders the fixture board after refresh" \
        '(let ((deadline (+ (float-time) 4)))
           (while (and (not workbench-cc--data) (< (float-time) deadline))
             (accept-process-output nil 0.05))
           (with-selected-frame (seq-find (function display-graphic-p) (frame-list))
             (with-current-buffer "*command-centre*"
               (if (workbench-cc-canvas-available-p)
                   (let* ((state workbench-cc-canvas--state)
                          (model (plist-get state :model))
                          (columns (plist-get model :columns))
                          (wip (plist-get model :wip))
                          (image (get-text-property (point-min) (quote display))))
                     (and (workbench-cc-canvas-active-p)
                          (eq (plist-get (cdr image) :type) (quote canvas))
                          (> (car (image-size image t)) 0)
                          (equal (mapcar (lambda (col) (plist-get col :count)) columns)
                                 (quote (1 1 1 1 6)))
                          (equal (plist-get (car (plist-get (car columns) :tickets)) :summary)
                                 "Sort alerts, then triage")
                          (equal (plist-get model :stale-keys) (quote ("WB-19")))
                          (equal (plist-get wip :team) 1)
                          (equal (plist-get wip :board) 2)))
                 (and (eq (workbench-cc--effective-view) (quote team-lead))
                      (string-match-p "Review dashboard navigation" (buffer-string))
                      (string-match-p "Document project shortcuts" (buffer-string))
                      (not (null (string-match-p "Restore the previous layout" (buffer-string)))))))))'

    assert_true "board shortcuts stay local and reach off-screen tickets" \
        '(with-selected-window (get-buffer-window "*command-centre*" t)
           (if (not (workbench-cc-canvas-available-p))
               (and (not (workbench-cc-canvas-active-p))
                    (eq (key-binding "i") (quote workbench-cc--inspect-ticket-at-point))
                    (not (eq (key-binding "/") (quote workbench-cc-canvas-find)))
                    (not (eq (key-binding (kbd "C-s")) (quote workbench-cc-canvas-find)))
                    (not (eq (key-binding "s") (quote workbench-cc-canvas-stale))))
             (let ((selected (lambda () (plist-get workbench-cc-canvas--state :selected))))
               (unwind-protect
                   (and (equal (funcall selected) "WB-12")
                        (eq (key-binding "s") (quote workbench-cc-canvas-stale))
                        (eq (key-binding "/") (quote workbench-cc-canvas-find))
                        (eq (key-binding (kbd "C-s")) (quote workbench-cc-canvas-find))
                        (eq (key-binding "i") (quote workbench-cc-canvas-info))
                        (eq (key-binding [next]) (quote workbench-cc-canvas-page-down))
                        (eq (key-binding [wheel-down]) (quote workbench-cc-canvas-wheel))
                        (let ((inhibit-message nil)
                              (log (get-buffer-create "*Messages*")))
                          (let ((start (with-current-buffer log (point-max))))
                            (call-interactively (key-binding "s"))
                            (and (equal (funcall selected) "WB-19")
                                 (string-match-p "WB-19.*Check the ticket link" (or (current-message) ""))
                                 (not (with-current-buffer log
                                        (save-excursion
                                          (goto-char start)
                                          (search-forward "Check the ticket link" nil t)))))))
                        (progn
                          (cl-letf (((symbol-function (quote completing-read))
                                     (lambda (_prompt options &rest _)
                                       (car (seq-find (lambda (c) (equal (cdr c) "WB-6"))
                                                      options)))))
                            (call-interactively (key-binding "/")))
                          (equal (funcall selected) "WB-6"))
                        (progn (call-interactively (key-binding (kbd "TAB")))
                               (equal (funcall selected) "WB-20"))
                        (let ((workbench-cc-canvas--state nil))
                          (and (not (eq (key-binding "s") (quote workbench-cc-canvas-stale)))
                               (not (eq (key-binding "/") (quote workbench-cc-canvas-find))))))
                 (workbench-cc-canvas-select "WB-12")))))'

    assert_true "RET and a click use the ticket under the actual Canvas pixels" \
        '(with-selected-window (get-buffer-window "*command-centre*" t)
           (if (not (workbench-cc-canvas-available-p))
               (eq (key-binding (kbd "RET")) (quote workbench-cc--open-ticket-at-point))
             (let* ((layout (plist-get workbench-cc-canvas--state :layout))
                    (card (seq-some (lambda (col) (car (plist-get col :cards)))
                                    (plist-get layout :columns)))
                    (rect (plist-get card :rect))
                    (scale (plist-get layout :k))
                    (pos (posn-at-x-y (+ 8 (/ (nth 0 rect) scale))
                                      (+ 8 (/ (nth 1 rect) scale))))
                    opened)
               (unwind-protect
                   (cl-letf (((symbol-function (quote start-process))
                              (lambda (_name _buffer &rest args) (push args opened))))
                     (call-interactively (key-binding (kbd "RET")))
                     (funcall (key-binding [mouse-1]) (list (quote mouse-1) pos))
                     (equal opened (list (list "jira" "open" (plist-get card :key))
                                         (list "jira" "open" "WB-12"))))
                 (workbench-cc-canvas-select "WB-12")))))'

    assert_true "zoom keys, pinch and footer clicks reflow the same board and stay local" \
        '(with-selected-window (get-buffer-window "*command-centre*" t)
           (if (not (workbench-cc-canvas-available-p))
               (and (not (eq (key-binding "-") (quote workbench-cc-canvas-zoom-out)))
                    (not (eq (key-binding "0") (quote workbench-cc-canvas-fit)))
                    (not (eq (key-binding [pinch]) (quote workbench-cc-canvas-pinch))))
             (let ((key (plist-get workbench-cc-canvas--state :selected))
                   (image (plist-get workbench-cc-canvas--state :image))
                   (zoom (lambda () (plist-get (plist-get workbench-cc-canvas--state :layout) :zoom)))
                   (press (lambda (key) (call-interactively (key-binding (kbd key))))))
               (unwind-protect
                   (and (eq (key-binding (kbd "s--")) (quote workbench-cc-canvas-zoom-out))
                        (eq (key-binding (kbd "C-x C-=")) (quote workbench-cc-canvas-zoom-in))
                        (eq (key-binding (kbd "s-0")) (quote workbench-cc-canvas-fit))
                        (progn (funcall press "-") (funcall press "-") (= (funcall zoom) 75))
                        (progn (funcall press "+") (= (funcall zoom) 85))
                        (progn (funcall press "=") (= (funcall zoom) 100))
                        (progn
                          (redisplay t)
                          (let ((pos (posn-at-point
                                      (text-property-any (point-min) (point-max)
                                                         (quote workbench-cc-zoom-step) -1))))
                            (funcall (key-binding [mouse-1]) (list (quote mouse-1) pos)))
                          (= (funcall zoom) 85))
                        (progn
                          (funcall (key-binding [pinch])
                                   (list (quote pinch) (posn-at-point (point-min)) 0.0 0.0 1.18 0.0))
                          (= (funcall zoom) 100))
                        (eq image (get-text-property (point-min) (quote display)))
                        (equal key (plist-get workbench-cc-canvas--state :selected))
                        (progn (funcall press "0") (null workbench-cc-canvas-zoom)))
                 (workbench-cc-canvas-fit)))))'

    assert_true "a HiDPI refresh fits both axes and the rightmost visible card opens correctly" \
        '(with-selected-window (get-buffer-window "*command-centre*" t)
           (or (not (workbench-cc-canvas-available-p))
               (let* ((key (plist-get workbench-cc-canvas--state :selected))
                      (width (car workbench-cc--last-viewport))
                      (height (cadr workbench-cc--last-viewport))
                      (k (if (and (not (memq window-system (quote (ns mac))))
                                  (memq (quote scale) (image-transforms-p))) 2 1))
                      opened)
                 (unwind-protect
                     (let ((workbench-cc-canvas-pixel-scale 2) (image-scaling-factor 1.75))
                       (workbench-cc-redraw)
                       (workbench-cc-canvas-zoom-out)
                       (redisplay t)
                       (let* ((layout (plist-get workbench-cc-canvas--state :layout))
                              (image (plist-get workbench-cc-canvas--state :image))
                              (lane (car (last (plist-get layout :columns))))
                              (card (car (last (plist-get lane :cards))))
                              (rect (plist-get card :rect))
                              (pos (posn-at-x-y (- (/ (+ (nth 0 rect) (nth 2 rect)) k) 6)
                                                (- (/ (+ (nth 1 rect) (nth 3 rect)) k) 6))))
                         (and (= (plist-get (cdr image) :data-width) (* k width))
                              (= (plist-get (cdr image) :data-height) (* k height))
                              (equal (image-size image t) (cons width height))
                              (<= width (window-body-width nil t))
                              (< height (window-body-height nil t))
                              (pos-visible-in-window-p (1- (point-max)))
                              (equal (plist-get workbench-cc-canvas--state :selected) key)
                              (cl-letf (((symbol-function (quote workbench-cc--open-ticket))
                                         (lambda (issue) (setq opened issue))))
                                (funcall (key-binding [mouse-1]) (list (quote mouse-1) pos))
                                (equal opened (plist-get card :key))))))
                   (workbench-cc-canvas-select key)
                   (workbench-cc-canvas-fit)
                   (workbench-cc-redraw)))))'
}

test_slides() {
    info "── Slides ──"

    assert_equal "SPC w v → slide viewer" \
        '(lookup-key doom-leader-map "wv")' "workbench/open-slides"
    assert_equal "SPC w l → PowerPoint library" \
        '(lookup-key doom-leader-map "wl")' "workbench/open-slide-library"
    assert_true "open the sample, turn a page, read it as text and return" \
        '(with-selected-frame (seq-find (lambda (frame)
                                         (and (display-graphic-p frame) (frame-visible-p frame)
                                              (not (frame-parent frame))))
                                       (frame-list))
           (let ((home (+workspace-current-name)) (editor (window-buffer)))
             (set-frame-parameter nil (quote fullscreen) nil)
             (sit-for 0.2)
             (set-frame-size nil 1100 800 t)
             (sit-for 0.2)
             (workbench/open-slides)
             (redisplay t)
             (and (equal (+workspace-current-name) "slides")
                  (derived-mode-p (quote workbench-slides-mode))
                  (eq (key-binding "n") (quote workbench-slides-next))
                  (let ((image workbench-slides--image))
                    (call-interactively (key-binding "n"))
                    (and (= 1 workbench-slides--index)
                         (if (workbench-canvas-available-p)
                             (and image (eq image workbench-slides--image)
                                  (text-property-any (point-min) (point-max) (quote display) image)
                                  (<= (car (image-size image t)) (window-body-width nil t))
                                  (<= (cdr (image-size image t)) (window-body-height nil t)))
                           (not workbench-slides--image))))
                  (progn (call-interactively (key-binding "f"))
                         (not header-line-format))
                  (progn (call-interactively (key-binding "v"))
                         (and (not workbench-slides--image)
                              (string-search "The hospital shift" (buffer-string))))
                  (progn (call-interactively (key-binding "q"))
                         (and (equal home (+workspace-current-name))
                              (eq editor (window-buffer)))))))'
    assert_true "Slidev, keys, blackout, resize and fallback preserve the selected page" \
        '(with-selected-frame (seq-find (lambda (frame)
                                         (and (display-graphic-p frame) (frame-visible-p frame)
                                              (not (frame-parent frame))))
                                       (frame-list))
           (let ((home (+workspace-current-name)) (editor (window-buffer)))
             (workbench/open-slides workbench-slides--example-markdown)
             (and (= 6 (length (workbench-slides--pages)))
                  (eq (key-binding "d") (quote workbench-slides-demo))
                  (not (string-search "Fictional timings" (buffer-string)))
                  (progn (call-interactively (key-binding "?"))
                         (string-search "Example decks" (buffer-string)))
                  (progn (call-interactively (key-binding "q"))
                         (call-interactively (key-binding "b"))
                         (call-interactively (key-binding "j"))
                         (and (= 1 workbench-slides--index)
                              (zerop (buffer-size)) (not header-line-format)))
                  (progn (call-interactively (key-binding "b"))
                         (string-search "Daily merge" (buffer-string)))
                  (cl-loop for i from 0 below 6
                           do (workbench-slides--go i)
                           always (if (workbench-canvas-available-p)
                                      (and workbench-slides--image
                                           (eq (plist-get (cdr workbench-slides--image) :type)
                                               (quote canvas)))
                                    (not workbench-slides--image)))
                  (progn (set-frame-size nil 545 480 t) (sit-for 0.45)
                         (and (not workbench-slides--image)
                              (string-search "Run both jobs" (buffer-string))))
                  (progn (set-frame-size nil 1100 800 t) (sit-for 0.45)
                         (and (= 5 workbench-slides--index)
                              (or (not (workbench-canvas-available-p))
                                  workbench-slides--image)))
                  (progn (call-interactively (key-binding "q"))
                         (and (equal home (+workspace-current-name))
                              (eq editor (window-buffer)))))))'
    if command -v python3 >/dev/null; then
        local TIMEOUT=30
        assert_true "E exports the Org example, o reopens its PNGs, and q restores the editor" \
            '(with-selected-frame (seq-find (lambda (frame)
                                             (and (display-graphic-p frame) (frame-visible-p frame)
                                                  (not (frame-parent frame))))
                                           (frame-list))
               (let ((home (+workspace-current-name)) (editor (window-buffer))
                     (target (expand-file-name "slides-hd" (getenv "HOME"))))
                 (workbench/open-slides workbench-slides--example)
                 (call-interactively (key-binding "j"))
                 (cl-letf (((symbol-function (quote completing-read)) (lambda (&rest _) "HD   1920 × 1080"))
                           ((symbol-function (quote read-file-name)) (lambda (&rest _) target)))
                   (call-interactively (key-binding "E")))
                 (and (= 1 workbench-slides--index)
                      (file-regular-p (expand-file-name "004.png" target))
                      (progn (funcall (key-binding "o") target)
                             (call-interactively (key-binding "j"))
                             (call-interactively (key-binding "g"))
                             (redisplay t)
                             (and (= 4 (length (workbench-slides--pages)))
                                  (= 1 workbench-slides--index)
                                  (string-search "002.png" (buffer-string))
                                  (or (not (image-type-available-p (quote png)))
                                      (and (eq (plist-get (cdr workbench-slides--image) :type) (quote png))
                                           (<= (car (image-size workbench-slides--image t))
                                               (window-body-width nil t))))))
                      (progn (call-interactively (key-binding "q"))
                             (and (equal home (+workspace-current-name))
                                  (eq editor (window-buffer)))))))'
        python3 -IS "$REPO_ROOT/test/test-slide-library.py" --fixture "$HOME/slide-fixture" ||
            die "Cannot create synthetic PowerPoints"
        assert_true "search local folders, read visible slides, resume and return via the library" \
            '(with-selected-frame (seq-find (lambda (frame)
                                             (and (display-graphic-p frame) (frame-visible-p frame)
                                                  (not (frame-parent frame))))
                                           (frame-list))
               (let ((home (+workspace-current-name)) (editor (window-buffer))
                     (workbench-slides-powerpoint-graphics nil)
                     (root (expand-file-name "~/slide-fixture")))
                 (workbench/open-slide-library)
                 (funcall (key-binding "a") root)
                 (let ((end (+ (float-time) 5)))
                   (while (and workbench-slide-library--scan (< (float-time) end)) (sit-for 0.03)))
                 (and (equal (+workspace-current-name) "slides")
                      (derived-mode-p (quote workbench-slide-library-mode))
                      (= workbench-slide-library--matches 2)
                      (progn (execute-kbd-macro (kbd "/ r e v i e w s RET"))
                             (= workbench-slide-library--matches 1))
                      (let ((path (workbench-slide-library--path)))
                        (execute-kbd-macro (kbd "RET"))
                        (let ((end (+ (float-time) 5)))
                          (while (and workbench-slides--opening (< (float-time) end)) (sit-for 0.03)))
                        (and (derived-mode-p (quote workbench-slides-mode))
                             (string-suffix-p "/Reviews/Evening service.pptx" path)
                             (equal path (plist-get workbench-slides--deck :file))
                             (= (length (workbench-slides--pages)) 2)
                             (string-search "Station" (buffer-string))
                             (not (string-search "Private" (buffer-string)))
                             (progn (execute-kbd-macro "j")
                                    (string-search "Platform" (buffer-string)))
                             (progn (execute-kbd-macro "q")
                                    (and (equal "reviews" workbench-slide-library--query)
                                         (equal path (workbench-slide-library--path))))
                             (progn (execute-kbd-macro (kbd "RET"))
                                    (and (= workbench-slides--index 1)
                                         (not workbench-slides--opening)))
                             (progn (execute-kbd-macro "L")
                                    (execute-kbd-macro "q")
                                    (and (equal home (+workspace-current-name))
                                         (eq editor (window-buffer)))))))))'
        assert_true "expand a PowerPoint, click a visible slide, switch workspaces and return to that row" \
            '(with-selected-frame (seq-find (lambda (frame)
                                             (and (display-graphic-p frame) (frame-visible-p frame)
                                                  (not (frame-parent frame))))
                                           (frame-list))
               (let ((home (+workspace-current-name)) (editor (window-buffer))
                     (workbench-slides-powerpoint-graphics nil)
                     (width (frame-width)))
                 (unwind-protect
                     (progn
                       (set-frame-width nil 140)
                       (sit-for 0.25)
                       (workbench/open-slide-library)
                       (let ((end (+ (float-time) 5)))
                         (while (and workbench-slide-library--scan (< (float-time) end)) (sit-for 0.03)))
                       (workbench-slide-library-search "reviews")
                       (execute-kbd-macro "c")
                       (let ((path (workbench-slide-library--path)))
                         (cl-assert (workbench-slide-library--tree-p))
                         (cl-assert (string-suffix-p "/Reviews/Evening service.pptx" path))
                         (when workbench-slide-library--pages (execute-kbd-macro (kbd "<tab>")))
                         (cl-assert (null workbench-slide-library--pages))
                         (execute-kbd-macro "hh")
                         (cl-assert (= workbench-slide-library--total 2))
                         (cl-assert (string-suffix-p "/Reviews/" (workbench-slide-library--path)))
                         (execute-kbd-macro (kbd "l l <tab>"))
                         (let ((end (+ (float-time) 5)))
                           (while (and workbench-slide-library--notice (< (float-time) end)) (sit-for 0.03)))
                         (cl-assert (workbench-slide-library--pair))
                         (cl-assert (derived-mode-p (quote workbench-slide-library-mode)))
                         (cl-assert (string-search "Station" (buffer-string)))
                         (cl-assert (string-search "Platform" (buffer-string)))
                         (cl-assert (not (text-property-any (point-min) (point-max)
                                                            (quote slide-library-thumbnail) t)))
                         (cl-assert (not (string-search "Private" (buffer-string))))
                         (cl-assert (not (string-search "Speaker secret" (buffer-string))))
                         (execute-kbd-macro "l")
                         (redisplay t)
                         (funcall (key-binding [mouse-1]) (list (quote mouse-1) (posn-at-point (+ (point) 13))))
                         (cl-assert (derived-mode-p (quote workbench-slides-mode)))
                         (cl-assert (zerop workbench-slides--index))
                         (cl-assert (string-search "Station" (buffer-string)))
                         (execute-kbd-macro "j")
                         (with-current-buffer "*Slide Library*" (cl-assert (= 1 workbench-slide-library--playing)))
                         (+workspace-switch "files") (sit-for 0.35)
                         (+workspace-switch "slides") (sit-for 0.35)
                         (set-buffer (window-buffer))
                         (cl-assert (workbench-slide-library--pair))
                         (execute-kbd-macro "q")
                         (cl-assert (one-window-p))
                         (cl-assert (equal (cons path 0) (workbench-slide-library--selection)))
                         (execute-kbd-macro (kbd "RET j <tab>"))
                         (cl-assert (equal (cons path 1) (workbench-slide-library--selection)))
                         (execute-kbd-macro (kbd "RET f"))
                         (cl-assert (and (one-window-p) (not header-line-format)))
                         (execute-kbd-macro "fq")
                         (cl-assert (equal (cons path 1) (workbench-slide-library--selection)))
                         (set-frame-width nil 80)
                         (sit-for 0.25)
                         (execute-kbd-macro (kbd "RET k"))
                         (cl-assert (and (one-window-p) (zerop workbench-slides--index)))
                         (execute-kbd-macro "q")
                         (cl-assert (equal (cons path 1) (workbench-slide-library--selection)))
                         (execute-kbd-macro "q")
                         (and (equal home (+workspace-current-name)) (eq editor (window-buffer)))))
                   (unless (equal home (+workspace-current-name)) (+workspace-switch home))
                   (set-frame-width nil width))))'
        if command -v pdftoppm >/dev/null && command -v pdfinfo >/dev/null &&
           { command -v soffice >/dev/null || command -v libreoffice >/dev/null ||
             [[ -x /Applications/LibreOffice.app/Contents/MacOS/soffice ]]; }; then
            TIMEOUT=125
            assert_true "Impress and Poppler fit a local PowerPoint, reuse the page and release previews" \
                '(with-selected-frame (seq-find (lambda (frame)
                                                 (and (display-graphic-p frame) (frame-visible-p frame)
                                                      (not (frame-parent frame))))
                                               (frame-list))
                   (let ((home (+workspace-current-name))
                         (workbench-slides-powerpoint-graphics t))
                     (workbench/open-slides (expand-file-name "~/slide-fixture/Planning/Evening service.pptx"))
                     (let ((end (+ (float-time) 115)))
                       (while (and (or workbench-slides--opening workbench-slides--rendering)
                                   (< (float-time) end))
                         (sit-for 0.05)))
                     (redisplay t)
                     (let ((cache workbench-slides--cache)
                           (viewer (current-buffer))
                           (file (plist-get (workbench-slides--page) :image)))
                       (and cache file (file-regular-p file)
                            (= (length (workbench-slides--pages)) 2)
                            (eq (plist-get (cdr workbench-slides--image) :type) (quote png))
                            (<= (car (image-size workbench-slides--image t)) (window-body-width nil t))
                            (<= (cdr (image-size workbench-slides--image t)) (window-body-height nil t))
                            (progn (workbench-slides--render)
                                   (and (not workbench-slides--rendering)
                                        (equal file (plist-get (workbench-slides--page) :image))))
                            (progn (execute-kbd-macro "q")
                                   (kill-buffer viewer)
                                   (and (equal home (+workspace-current-name))
                                        (not (file-exists-p cache))))))))'
            assert_true "click a visible PowerPoint thumbnail and toggle compact rows without losing the slide" \
                '(with-selected-frame (seq-find (lambda (frame)
                                                 (and (display-graphic-p frame) (frame-visible-p frame)
                                                      (not (frame-parent frame))))
                                               (frame-list))
                   (let ((home (+workspace-current-name)) (width (frame-width))
                         (workbench-slides-powerpoint-graphics t))
                     (unwind-protect
                         (progn
                           (set-frame-width nil 140)
                           (sit-for 0.25)
                           (workbench/open-slide-library)
                           (let ((end (+ (float-time) 5)))
                             (while (and workbench-slide-library--scan (< (float-time) end)) (sit-for 0.03)))
                           (workbench-slide-library-search "planning")
                           (execute-kbd-macro (kbd "c <tab>"))
                           (let ((end (+ (float-time) 115)))
                             (while (and (< (float-time) end)
                                         (or workbench-slide-library--notice
                                             (< (length workbench-slide-thumbnails--cache) 2)
                                             (buffer-local-value (quote workbench-slides--rendering)
                                                                 (get-buffer "*Workbench Slides*"))))
                               (sit-for 0.05)))
                           (redisplay t)
                           (cl-assert (workbench-slide-library--pair))
                           (cl-assert (= (hash-table-count workbench-slide-library--page-starts) 2))
                           (cl-assert (not (string-search "Private" (buffer-string))))
                           (let ((library (current-buffer)) (path (workbench-slide-library--path))
                                 (viewer (get-buffer "*Workbench Slides*")))
                             (execute-kbd-macro "l")
                             (cl-assert (equal (cons path 0) (workbench-slide-library--selection)))
                             (when (bound-and-true-p hl-line-mode) (hl-line-highlight))
                             (redisplay t)
                             (cl-assert (equal (buffer-local-value (quote workbench-slides--recent) viewer) (list 0)))
                             (dotimes (page 2)
                               (let* ((start (gethash page workbench-slide-library--page-starts))
                                      (slot (text-property-any start (save-excursion (goto-char start) (line-end-position))
                                                               (quote slide-library-thumbnail) t))
                                      (image (get-text-property slot (quote display)))
                                      (size (image-size image t)))
                                 (cl-assert (eq (image-property image :type) (quote png)))
                                 (cl-assert (< 30 (car size) (/ (window-body-width nil t) 2)))
                                 (when (= page 1)
                                   (let* ((xy (posn-x-y (posn-at-point slot)))
                                          (hit (posn-at-x-y (+ (car xy) (/ (car size) 2))
                                                            (+ (cdr xy) (/ (cdr size) 2)))))
                                     (funcall (key-binding [mouse-1]) (list (quote mouse-1) hit))))))
                             (cl-assert (and (eq viewer (current-buffer)) (= workbench-slides--index 1)))
                             (with-current-buffer library
                               (cl-assert (not (bound-and-true-p hl-line-overlay)))
                               (cl-assert (= workbench-slide-library--playing 1)))
                             (execute-kbd-macro "T")
                             (cl-assert (eq (current-buffer) viewer))
                             (with-current-buffer library
                               (cl-assert (not (text-property-any (point-min) (point-max)
                                                                  (quote slide-library-thumbnail) t)))
                               (cl-assert (string-search "Platform" (buffer-string))))
                             (execute-kbd-macro (kbd "<tab> T"))
                             (cl-assert (equal (cons path 1) (workbench-slide-library--selection)))
                             (cl-assert (text-property-any (point) (line-end-position)
                                                           (quote slide-library-thumbnail) t))
                             (cl-assert (not workbench-slide-thumbnails--job))
                             (execute-kbd-macro "q")
                             (kill-buffer viewer)
                             (cl-assert (not (or workbench-slide-thumbnails--source
                                                 workbench-slide-thumbnails--cache
                                                 workbench-slide-thumbnails--timer)))
                             (execute-kbd-macro "q")
                             (equal home (+workspace-current-name))))
                       (unless (equal home (+workspace-current-name)) (+workspace-switch home))
                       (set-frame-width nil width))))'
        fi
    fi
}

test_keybindings() {
    info "── Keybindings ──"

    assert_equal "SPC n k → optional KNOT workspace" \
        '(lookup-key doom-leader-map "nk")' "workbench/open-knot"
    assert_true "KNOT needs an explicit profile dataset" \
        '(condition-case nil (progn (workbench/open-knot) nil)
           (user-error (not (member "KNOT" (+workspace-list-names)))))'

    assert_equal "SPC e → open-project-tree" \
        '(lookup-key doom-leader-map "e")' \
        "workbench/open-project-tree"

    assert_equal "SPC p o → full layout" \
        '(lookup-key doom-leader-map "po")' \
        "workbench/open-project-workspace-full-layout"

    assert_equal "SPC w d → return to the current project dashboard" \
        '(lookup-key doom-leader-map "wd")' \
        "workbench/show-project-dashboard"

    assert_equal "SPC w n → weeknote workspace" \
        '(lookup-key doom-leader-map "wn")' \
        "workbench/open-weeknote-workspace"

    assert_equal "SPC g g → popup magit" \
        '(lookup-key doom-leader-map "gg")' \
        "workbench/toggle-popup-magit"

    assert_equal "SPC t p → popup terminal" \
        '(lookup-key doom-leader-map "tp")' \
        "workbench/toggle-popup-terminal"

    assert_equal "SPC t c → project claude" \
        '(lookup-key doom-leader-map "tc")' \
        "workbench/toggle-project-claude"

    assert_equal "SPC t k → project kiro" \
        '(lookup-key doom-leader-map "tk")' \
        "workbench/toggle-project-kiro"

    assert_equal "SPC a a → default AI workspace" \
        '(lookup-key doom-leader-map "aa")' \
        "workbench/open-default-ai-workspace"

    assert_equal "SPC a p → toggle project AI" \
        '(lookup-key doom-leader-map "ap")' \
        "workbench/toggle-project-ai"

    assert_equal "SPC n a → org agenda" \
        '(lookup-key doom-leader-map "na")' \
        "workbench-org/open-agenda"

    assert_equal "SPC f m → file manager" \
        '(lookup-key doom-leader-map "fm")' \
        "workbench/open-files"
}

test_evil_states() {
    info "── Evil States ──"

    # Command centre should be in normal state
    if [[ "$PROFILE" == "work" ]]; then
        assert_equal "CC buffer evil state is normal" \
            '(with-current-buffer "*command-centre*" evil-state)' \
            "normal"
    fi

    assert_equal "C-t toggles the popup in normal state" \
        '(with-temp-buffer
           (evil-local-mode 1)
           (evil-normal-state)
           (key-binding (kbd "C-t")))' \
        "workbench/toggle-popup-terminal"
}

test_vterm_bindings() {
    info "── vterm TUI Bindings ──"

    # Start in insert state for typing, with bare Escape reserved for Evil.
    assert_equal "vterm-mode initial evil state is insert" \
        '(evil-initial-state (quote vterm-mode))' \
        "insert"

    # C-<escape> sends a real Escape to the process (single chord)
    assert_equal "C-<escape> → vterm-send-escape" \
        '(lookup-key vterm-mode-map (kbd "C-<escape>"))' \
        "vterm-send-escape"

    # C-c <escape> is the prefix-style fallback for the same
    assert_equal "C-c <escape> → vterm-send-escape" \
        '(lookup-key vterm-mode-map (kbd "C-c <escape>"))' \
        "vterm-send-escape"

    # C-c C-c still sends SIGINT to the process
    assert_equal "C-c C-c → vterm-send-C-c" \
        '(lookup-key vterm-mode-map (kbd "C-c C-c"))' \
        "vterm-send-C-c"

    assert_true "vterm insert keys resolve to workbench navigation and paste" \
        '(with-current-buffer (format "*%s*" workbench/default-ai-tool)
           (and (eq evil-state (quote insert))
                (equal (mapcar (lambda (key) (key-binding (kbd key)))
                               (list "C-h" "C-j" "C-k" "C-l" "C-t" "C-y"))
                       (quote (workbench/window-left evil-window-down evil-window-up
                               workbench/window-right workbench/toggle-popup-terminal vterm-yank)))))'
}

test_jira_config() {
    info "── Jira Configuration ──"

    if [[ "$PROFILE" != "work" ]]; then
        info "(skipped — work profile only)"
        return
    fi

    assert_not_nil "jira project is configured" \
        'workbench-jira-project'

    assert_not_nil "jira user is configured" \
        'workbench-jira-user'

    # CC fetch has been triggered (data will arrive async)
    assert_not_nil "command centre fetch was triggered" \
        '(or (gethash (quote cc) workbench-async--processes) workbench-cc--data)'
}

test_treemacs_config() {
    info "── Treemacs Configuration ──"

    assert_equal "treemacs-missing-project-action is remove" \
        'treemacs-missing-project-action' \
        "remove"

    assert_equal "treemacs-width-is-initially-locked is nil" \
        '(bound-and-true-p treemacs-width-is-initially-locked)' \
        "nil"

    assert_equal "treemacs-position is left" \
        '(if (boundp (quote treemacs-position)) (symbol-name treemacs-position) "left")' \
        '"left"'
}

test_theme() {
    info "── Theme ──"

    assert_not_nil "a theme is loaded" \
        '(car custom-enabled-themes)'

    if [[ "$PROFILE" == "work" ]]; then
        assert_equal "work profile uses wayne-tech theme" \
            '(car custom-enabled-themes)' \
            "workbench-wayne-tech"
    fi

    # Check the faces Doom actually resolves, including theme inheritance.
    assert_true "both themes keep secondary text and selected rows legible" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (let ((original workbench/default-theme))
             (cl-labels
                 ((linear (channel)
                    (let ((x (/ channel 65535.0)))
                      (if (<= x 0.04045) (/ x 12.92) (expt (/ (+ x 0.055) 1.055) 2.4))))
                  (luminance (color)
                    (apply (function +)
                           (cl-mapcar (lambda (v weight) (* weight (linear v)))
                                      (color-values color) (quote (0.2126 0.7152 0.0722)))))
                  (select-theme (theme)
                    (cl-letf (((symbol-function (quote completing-read))
                               (lambda (&rest _) (symbol-name theme))))
                      (workbench/switch-theme))))
               (unwind-protect
                   (seq-every-p
                    (lambda (theme)
                      (select-theme theme)
                      (let ((background (luminance (face-background (quote default)))))
                        (let* ((row (quote workbench-selected-row))
                               (fill (luminance (face-background row nil t)))
                               (text (luminance (face-foreground row nil t))))
                          (and (>= (/ (+ 0.05 fill) (+ 0.05 background)) 3)
                               (>= (/ (+ 0.05 fill) (+ 0.05 text)) 4.5)
                               (seq-every-p
                                (lambda (face)
                                  (>= (/ (+ 0.05 (luminance (face-foreground face nil t)))
                                         (+ 0.05 background)) 4.5))
                                (quote (shadow font-lock-comment-face line-number)))))))
                    (quote (workbench-wayne-tech workbench-matrix)))
                 (select-theme original)))))'

    if [[ $(timeout "$TIMEOUT" emacsclient --socket-name "$SOCKET" --eval \
        '(image-type-available-p (quote svg))' 2>/dev/null) == nil ]]; then
        info "This Emacs lacks SVG support. Exercising the text dashboard."
    fi
    assert_true "a theme switch preserves dashboard position, rendering and terminal spacing" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (with-temp-buffer
             (workbench-cc-mode)
             (let* ((original workbench/default-theme)
                    (alternate (if (eq original (quote workbench-matrix))
                                   (quote workbench-wayne-tech) (quote workbench-matrix)))
                    (workbench-cc--buffer-name (buffer-name))
                    (svg (image-type-available-p (quote svg)))
                    (workbench/command-centre-view (quote ic))
                    (workbench-cc--data (list :time "today" :infra
                                              (list :containers (make-list 45 "test"))))
                    (terminal (get-buffer (format "*%s*" workbench/default-ai-tool))))
               (if svg
                   (progn
                     (setq workbench-cc--last-viewport (list 900 380 1))
                     (apply (function workbench-cc--render-svg)
                            workbench-cc--data workbench-cc--last-viewport))
                 (workbench-cc--render workbench-cc--data))
               (forward-line 6)
               (let ((before (get-text-property (point-min) (quote display))))
                 (unwind-protect
                     (progn
                       (workbench--load-theme alternate)
                       (and (if svg
                                (and before
                                     (not (equal before (get-text-property (point-min) (quote display)))))
                              (and (not before) (not (nth 2 workbench-cc--last-viewport))
                                   (string-search "Docker" (buffer-string))))
                            (= (line-number-at-pos) 7)
                            (buffer-live-p terminal)
                            (not (buffer-local-value (quote line-spacing) terminal))))
                   (workbench--load-theme original))))))'
}

test_full_layout() {
    info "── Full Layout (SPC p o) ──"

    # A launch in an earlier workspace cannot count as a successful launch here.
    local marker
    for marker in "$HOME"/agent-*.log; do
        if [[ -f "$marker" ]]; then
            mv "$marker" "$RUN_DIR/" || die "Cannot archive earlier agent fixture"
        fi
    done

    # Open a project workspace with full layout from a dired buffer
    local result
    eval_or_fail "full layout opens" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (+workspace-switch "files" t)
        (dired (expand-file-name "doom" (getenv "WORKBENCH_TEST_ROOT")))
        (dired-goto-file (expand-file-name "doom/config.el" (getenv "WORKBENCH_TEST_ROOT")))
        (condition-case err
          (progn
            (workbench/open-project-workspace-full-layout)
            "ok")
          (error (format "ERROR: %S" err))))' result || return

    if [[ "$result" == '"ok"' ]]; then
        pass "full layout opens without error"
    else
        fail "full layout opens without error (got: $result)"
        return
    fi

    sleep 2  # Let vterm/treemacs settle

    # Check treemacs is visible
    assert_not_nil "treemacs window exists in layout" \
        '(with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
           (workbench--treemacs-window))'

    assert_true "the first tree still displays the selected directory after deferred updates" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (let ((dir (expand-file-name "doom" (getenv "WORKBENCH_TEST_ROOT"))))
             (with-current-buffer (window-buffer (workbench--treemacs-window))
               (and (string-search "config.el" (buffer-string))
                    (let ((roots (treemacs-workspace->projects (treemacs-current-workspace))))
                      (and (= (length roots) 1) (file-equal-p dir (treemacs-project->path (car roots)))))))))'

    assert_true "a real Treemacs layout preserves other sessions' saved state" \
        '(and (featurep (quote treemacs)) (null treemacs-persist-file)
              (with-temp-buffer
                (insert-file-contents
                 (expand-file-name ".local/cache/treemacs-persist" (getenv "EMACSDIR")))
                (equal (buffer-string) "* Saved workspace\n")))'

    assert_true "the first Treemacs width toggle locks and the second unlocks" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (with-current-buffer (window-buffer (workbench--treemacs-window))
             (and (not window-size-fixed)
                  (progn (treemacs-toggle-fixed-width) (eq window-size-fixed (quote width)))
                  (progn (treemacs-toggle-fixed-width) (not window-size-fixed)))))'

    # Check dashboard buffer is in a window
    assert_not_nil "project dashboard visible in layout" \
        '(with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
           (seq-some (lambda (w)
             (string-prefix-p "*workbench:" (buffer-name (window-buffer w))))
             (window-list)))'

    # Check AI pane is visible
    assert_not_nil "AI pane visible in layout" \
        '(with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
           (seq-some (lambda (w)
             (string-prefix-p "*project-" (buffer-name (window-buffer w))))
             (window-list)))'

    assert_true "project AI fixture launches inside the Git root" \
        '(let ((log (expand-file-name
                     (format "~/agent-%s.log" (workbench--ai-command workbench/default-ai-tool)))))
           (and (file-exists-p log)
                (with-temp-buffer
                  (insert-file-contents log)
                  (equal (car (last (split-string (buffer-string) "\n" t)))
                         (getenv "WORKBENCH_TEST_ROOT")))))'

    assert_true "the root agent reads the selected subfolder with checkout-relative paths" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (save-window-excursion
             (workbench--select-main-window)
             (find-file (expand-file-name "doom/config.el" (getenv "WORKBENCH_TEST_ROOT")))
             (unwind-protect
                 (progn
                   (workbench/toggle-ai-context)
                   (select-window (workbench--project-ai-window))
                   (let* ((default-directory (file-name-as-directory (getenv "WORKBENCH_TEST_ROOT")))
                          (reply (workbench-context-query workbench/profile))
                          (view (and (stringp reply)
                                     (json-parse-string
                                      (decode-coding-string (base64-decode-string reply) (quote utf-8))
                                      :object-type (quote plist)))))
                     (and (equal "doom/" (plist-get view :scope))
                          (equal "doom/config.el" (plist-get (plist-get view :editor) :path)))))
               (workbench-context--stop))))'

    assert_true "reopening a coding layout preserves visiting files and editor splits" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (save-window-excursion
             (workbench--select-main-window)
             (let* ((root (expand-file-name "doom/" (getenv "WORKBENCH_TEST_ROOT")))
                    (file (find-file-noselect (expand-file-name "config.el" root)))
                    (editor (selected-window))
                    (other (find-file-noselect (expand-file-name "init.el" root))))
               (switch-to-buffer file)
               (let ((split (split-window-below)))
                 (set-window-buffer split other)
                 (cl-letf (((symbol-function (quote read-directory-name)) (lambda (&rest _) root)))
                   (workbench/open-project-workspace-full-layout))
                 (and (window-live-p editor) (eq file (window-buffer editor))
                      (window-live-p split) (eq other (window-buffer split)))))))'

    # Closing the tree can retire a dedicated Treemacs buffer. Retain the
    # repaired tool windows and clean up only the temporary editor split.
    assert_true "reopening with a missing tool recovers each pane around both editors" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (workbench--select-main-window)
           (let* ((root (expand-file-name "doom/" (getenv "WORKBENCH_TEST_ROOT")))
                  (file (find-file-noselect (expand-file-name "config.el" root)))
                  (editor (selected-window))
                  (dashboard (window-buffer editor))
                  (other (find-file-noselect (expand-file-name "init.el" root)))
                  (split (split-window-below)))
             (unwind-protect
                 (cl-letf (((symbol-function (quote read-directory-name)) (lambda (&rest _) root)))
                   (set-window-buffer editor file)
                   (set-window-buffer split other)
                   (seq-every-p
                    (lambda (pane)
                      (delete-window (funcall pane))
                      (workbench/open-project-workspace-full-layout)
                      (and (workbench--treemacs-window) (workbench--project-ai-window)
                           (eq editor (selected-window)) (eq file (window-buffer editor))
                           (window-live-p split) (eq other (window-buffer split))))
                    (list (function workbench--project-ai-window)
                          (function workbench--treemacs-window))))
               (when (window-live-p split) (delete-window split))
               (when (window-live-p editor) (set-window-buffer editor dashboard)))))'

    assert_true "layout retains the tree, dashboard and agent after restoring editor splits" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (and (>= (length (window-list)) 3)
                (workbench--treemacs-window) (workbench--project-ai-window)
                (seq-some (lambda (window)
                            (with-current-buffer (window-buffer window)
                              (derived-mode-p (quote workbench-project-dashboard-mode))))
                          (window-list)) t))'

    assert_true "restoring the agent keeps the chosen tree width and both editors" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (save-window-excursion
             (delete-window (workbench--project-ai-window))
             (workbench--select-main-window)
             (let ((tree (workbench--treemacs-window))
                   (editor (selected-window)))
               (window-resize tree 2 t)
               (let ((width (window-pixel-width tree))
                     (split (split-window-below)))
                 (workbench/toggle-project-ai)
                 (and (eq (selected-window) (workbench--project-ai-window))
                      (window-live-p editor) (window-live-p split)
                      (= (window-pixel-width tree) width)
                      (not (buffer-local-value (quote window-size-fixed)
                                               (window-buffer tree))))))))'

    assert_true "renaming and reopening a project keeps its dashboard and agent process" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (let* ((name (+workspace-current-name))
                  (target "renamed-project")
                  (root (gethash name workbench--workspace-directories))
                  (agent (window-buffer (workbench--project-ai-window)))
                  (process (get-buffer-process agent))
                  (dashboard (get-buffer (format "*workbench:%s*" name))))
             (unwind-protect
                 (progn
                   (+workspace-rename name target)
                   (+workspace-switch "rename-visitor" t)
                   (workbench/open-project-workspace root)
                   (and (equal (+workspace-current-name) target)
                        (eq dashboard (get-buffer "*workbench:renamed-project*"))
                        (eq agent (window-buffer (workbench--project-ai-window)))
                        (process-live-p process)
                        (eq process (get-buffer-process agent))))
               (when (and (+workspace-exists-p target) (not (+workspace-exists-p name)))
                 (+workspace-rename target name)))))'
}

test_popup_terminal() {
    info "── Popup Terminal ──"

    # Switch to a project workspace first
    eval_or_fail "setup workspace" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (+workspace-switch +workspaces-main t)
        t)'

    # Toggle popup terminal ON
    local result
    eval_or_fail "toggle terminal on" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (condition-case err
          (progn (workbench/toggle-popup-terminal) "ok")
          (error (format "ERROR: %S" err))))' result || return

    if [[ "$result" == '"ok"' ]]; then
        pass "popup terminal toggle on succeeds"
    else
        fail "popup terminal toggle on (got: $result)"
        return
    fi

    sleep 1  # Let vterm initialise

    # Check vterm buffer exists and is visible
    assert_not_nil "popup terminal buffer is in vterm-mode" \
        '(with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
           (let ((buf (get-buffer (format "*workbench-popup-term:%s*" (+workspace-current-name)))))
             (and buf (with-current-buffer buf (derived-mode-p (quote vterm-mode))))))'

    assert_true "ordinary terminals keep their own Alt+Esc binding" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (with-current-buffer (workbench--popup-terminal-buffer-name)
             (not (eq (key-binding [M-escape]) (quote vterm-send-escape)))))'

    # Toggle OFF — should restore layout
    eval_or_fail "toggle terminal off" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (condition-case err
          (progn (workbench/toggle-popup-terminal) "ok")
          (error (format "ERROR: %S" err))))' result || return

    if [[ "$result" == '"ok"' ]]; then
        pass "popup terminal toggle off succeeds"
    else
        fail "popup terminal toggle off (got: $result)"
    fi

    # Popup buffer should no longer be visible
    assert_equal "popup terminal not visible after toggle off" \
        '(with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
           (let ((buf (get-buffer (format "*workbench-popup-term:%s*" (+workspace-current-name)))))
             (and buf (not (null (get-buffer-window buf))))))' \
        "nil"

    assert_true "a retained vterm transcript survives shell restart" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (let* ((vterm-kill-buffer-on-exit nil)
                  (name (workbench--popup-terminal-buffer-name))
                  (old (get-buffer name)))
             (delete-process (get-buffer-process old))
             (workbench/toggle-popup-terminal)
             (unwind-protect
                 (and (buffer-live-p old)
                      (not (eq (get-buffer name) old))
                      (process-live-p (get-buffer-process (get-buffer name)))
                      t)
               (workbench/toggle-popup-terminal))))'

    assert_true "closing a workspace releases its name without killing a retained shell" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (let ((workspace "disposable-shell"))
             (+workspace-switch workspace t)
             (workbench/toggle-popup-terminal)
             (let* ((name (workbench--popup-terminal-buffer-name))
                    (buffer (get-buffer name))
                    (process (get-buffer-process buffer))
                    (key (workbench-popup-key)))
               (workbench/toggle-popup-terminal)
               (+workspace-switch +workspaces-main)
               (+workspace-kill workspace t)
               (and (buffer-live-p buffer)
                    (process-live-p process)
                    (not (get-buffer name))
                    (not (gethash key workbench--popup-terminal-buffers))))))'
}

test_files_workspace() {
    info "── Files Workspace ──"

    # Switch to files workspace
    eval_or_fail "switch to files" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (+workspace-switch "files" t)
        t)'

    sleep 1

    # Should have a dired buffer active
    assert_not_nil "files workspace has dired buffer" \
        '(with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
           (+workspace-switch "files")
           (with-current-buffer (window-buffer (selected-window))
             (derived-mode-p (quote dired-mode))))'

    # Switch away and back — should rebuild
    eval_or_fail "switch away" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (+workspace-switch +workspaces-main t)
        t)'

    sleep 1

    eval_or_fail "switch back to files" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (+workspace-switch "files")
        t)'

    sleep 2  # Let rebuild fire (run-at-time 0)

    # Still in dired after rebuild
    assert_not_nil "files workspace still dired after re-entry" \
        '(with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
           (with-current-buffer (window-buffer (selected-window))
             (derived-mode-p (quote dired-mode))))'
}

assert_ai_escape() {
    # Capture libvterm output just before it goes to the shell.
    assert_equal "$1 sends one Escape on Alt+Esc and keeps Esc for Evil" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (let ((window (if (equal (+workspace-current-name) "ai")
                             (get-buffer-window (format "*%s*" workbench/default-ai-tool))
                           (workbench--project-ai-window)))
                 (output ""))
             (unless window (error "AI window missing"))
             (with-selected-window window
               (cl-letf (((symbol-function (quote vterm--flush-output))
                          (lambda (bytes) (setq output (concat output bytes)))))
                 (execute-kbd-macro [M-escape])
                 (list evil-state (string-to-list output)
                       (key-binding [escape]) (key-binding (kbd "C-c C-c")))))))' \
        "(insert (27) evil-normal-state vterm-send-C-c)"

    if [[ "$PROFILE" == personal ]]; then
        assert_equal "$1 preserves Codex history, scrolls up and resumes input" \
            '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
               (with-selected-window (if (equal (+workspace-current-name) "ai")
                                         (get-buffer-window "*codex*")
                                       (workbench--project-ai-window))
                 (let ((start (window-start)) (output ""))
                   (cl-letf (((symbol-function (quote vterm--flush-output))
                              (lambda (bytes) (setq output (concat output bytes)))))
                     (execute-kbd-macro (kbd "C-c t")))
                   (execute-kbd-macro (kbd "<escape> C-u"))
                   (workbench--vterm-resize (current-buffer) (selected-window))
                   (redisplay t)
                   (list (string-to-list output)
                         (save-excursion (goto-char (point-min))
                                         (and (search-forward "Answer line 1" nil t) t))
                         evil-state vterm-copy-mode (< (window-start) start)
                         (progn (execute-kbd-macro "i") evil-state)
                         vterm-copy-mode))))' \
            "((20) t normal t t insert nil)"
    fi
}

test_ai_workspace() {
    info "── AI Workspace ──"

    # The AI workspace should have been created during startup
    assert_true "ai workspace exists" \
        '(not (null (+workspace-exists-p "ai")))'

    # Switch to it and check for a vterm buffer
    assert_not_nil "ai workspace has a vterm buffer" \
        '(progn
           (+workspace-switch "ai")
           (seq-some (lambda (buf)
             (with-current-buffer buf
               (and (derived-mode-p (quote vterm-mode))
                    (string-prefix-p "*" (buffer-name)))))
             (buffer-list)))'

    # The AI buffer should be named after the default tool
    assert_not_nil "ai workspace buffer named for default tool" \
        '(get-buffer (format "*%s*" workbench/default-ai-tool))'
    assert_true "default AI fixture actually runs in vterm" \
        '(file-exists-p (expand-file-name
                         (format "~/agent-%s.log" (workbench--ai-command workbench/default-ai-tool))))'
    if [[ "$PROFILE" == personal ]]; then
        assert_true "AI workspace opens on the latest answer after hidden startup" \
            '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
               (with-selected-window (get-buffer-window "*codex*")
                 (redisplay t)
                 (save-excursion
                   (and (search-backward "Answer line 400" nil t)
                        (pos-visible-in-window-p (point))))))'
    fi
    assert_ai_escape "AI workspace"

    # Test project AI pane toggle and resize on re-open
    eval_or_fail "setup project workspace for AI pane test" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (+workspace-switch "ai-test" t)
        (find-file (expand-file-name "README.md" (getenv "WORKBENCH_TEST_ROOT")))
        t)'

    sleep 1

    # Toggle AI pane on
    local ai_result
    eval_or_fail "toggle AI pane on" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (+workspace-switch "ai-test")
        ;; emacsclient evaluates in its server buffer even with a frame selected.
        (set-buffer (window-buffer))
        (condition-case err
          (progn (workbench/toggle-project-ai) "ok")
          (error (format "ERROR: %S" err))))' ai_result || return

    if [[ "$ai_result" == '"ok"' ]]; then
        pass "AI pane toggle on succeeds"
    else
        fail "AI pane toggle on (got: $ai_result)"
        return
    fi

    sleep 2

    # Toggle off
    eval_or_fail "toggle AI pane off" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (+workspace-switch "ai-test")
        ;; emacsclient evaluates in its server buffer even with a frame selected.
        (set-buffer (window-buffer))
        (workbench/toggle-project-ai)
        t)'

    sleep 1

    # Toggle back on — this is the re-open path that triggers deferred resize
    eval_or_fail "toggle AI pane back on (re-open)" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (+workspace-switch "ai-test")
        ;; emacsclient evaluates in its server buffer even with a frame selected.
        (set-buffer (window-buffer))
        (condition-case err
          (progn (workbench/toggle-project-ai) "ok")
          (error (format "ERROR: %S" err))))' ai_result || return

    if [[ "$ai_result" == '"ok"' ]]; then
        pass "AI pane re-open succeeds"
        assert_ai_escape "Reopened project AI pane"
        if command -v stty >/dev/null; then
            assert_true "a reopened agent wraps at its pane edge and honours local overrides" \
                '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
                   (let* ((pane (workbench--project-ai-window))
                          (buffer (window-buffer pane))
                          (tty (process-tty-name (get-buffer-process buffer)))
                          (width (window-max-chars-per-line pane)))
                     (cl-labels ((columns ()
                                   (with-temp-buffer
                                     (and tty (zerop (call-process "stty" tty t nil "size"))
                                          (string-to-number (cadr (split-string (buffer-string))))))))
                       (with-current-buffer buffer
                         (unwind-protect
                             (and (= (columns) width)
                                  (let ((vterm-min-window-width (+ 5 width)))
                                    (workbench--vterm-resize buffer pane)
                                    (= (columns) vterm-min-window-width)))
                           (workbench--vterm-resize buffer pane))))))'
        fi
        assert_true "switching AI tools reuses the pane and hiding it still starts the tool" \
            '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
               (set-buffer (window-buffer))
               (let* ((pane (workbench--project-ai-window))
                      (tool (if (equal workbench/default-ai-tool "codex") "claude" "codex"))
                      (log (expand-file-name (format "~/agent-%s.log" (workbench--ai-command tool))))
                      (limit (+ (float-time) 3)))
                 (workbench--toggle-project-ai tool)
                 (when (eq pane (workbench--project-ai-window))
                   (workbench--toggle-project-ai tool)
                   (while (and (not (file-exists-p log)) (< (float-time) limit))
                     (accept-process-output nil 0.05))
                   (and (not (workbench--project-ai-window))
                        (file-exists-p log)
                        (with-temp-buffer
                          (insert-file-contents log)
                          (equal (split-string (buffer-string) "\n" t)
                                 (list (getenv "WORKBENCH_TEST_ROOT"))))))))'
        assert_true "a failed right split leaves the editors and live agent intact" \
            '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
               (save-window-excursion
                 (let* ((buffer (get-buffer (workbench--project-ai-buffer-name workbench/default-ai-tool)))
                        (process (get-buffer-process buffer))
                        (editor (selected-window))
                        (split (split-window-below))
                        (windows (window-list))
                        (buffers (mapcar (function window-buffer) windows))
                        (window-min-width (frame-width)))
                   (and (condition-case nil (progn (workbench/toggle-project-ai) nil)
                          (user-error t))
                        (eq editor (selected-window))
                        (window-live-p split)
                        (equal windows (window-list))
                        (equal buffers (mapcar (function window-buffer) windows))
                        (process-live-p process)
                        (eq process (get-buffer-process buffer))))))'
        assert_true "project and popup toggles leave a namesake notes window intact" \
            '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
               (save-window-excursion
                 (let* ((workbench/ai-commands (cons (cons "notes" "notes") workbench/ai-commands))
                        (other (split-window-below))
                        (notes (generate-new-buffer " *notes-fixture*")))
                   (unwind-protect
                       (with-current-buffer notes
                         (insert "Meeting notes")
                         (rename-buffer (workbench--project-ai-buffer-name "notes"))
                         (set-window-buffer other notes)
                         (and (condition-case nil (progn (workbench--toggle-project-ai "notes") nil)
                                (user-error t))
                              (eq (window-buffer other) notes)
                              (rename-buffer (workbench--popup-terminal-buffer-name))
                              (condition-case nil (progn (workbench/toggle-popup-terminal) nil)
                                (user-error t))
                              (eq (window-buffer other) notes)
                              (equal (buffer-string) "Meeting notes")))
                     (kill-buffer notes)))))'
    else
        fail "AI pane re-open (got: $ai_result)"
    fi
}

assert_shared_selection() {
    local label=$1 client=$2 context_bin=$3 reply
    if reply=$(cd "$WORKBENCH_TEST_ROOT" && PATH="$context_bin:$PATH" \
            TEST_CLIENT="$client" TEST_SOCKET="$SOCKET" "$REPO_ROOT/bin/workbench" context) &&
       python3 -I -c '
import json, sys
view = json.load(sys.stdin)
assert view["profile"] == sys.argv[1]
editor = view["editor"]
assert editor["modified"] and editor["path"] == "context-test.el"
assert editor["excerpt"]["kind"] == "selection"
assert editor["excerpt"]["text"] == "unsaved-λ"
' "$PROFILE" <<<"$reply"; then
        pass "$label"
    else
        fail "$label"
    fi
}

test_ai_context() {
    info "── Live project context ──"
    local client context_bin="$RUN_DIR/context-bin"
    client=$(command -v emacsclient) || die "Missing test client"
    mkdir -p "$context_bin" || die "Cannot isolate the context client"
    # Keep the production command and profile validation. Redirect only its
    # named socket to the test daemon, never to a running user profile.
    cat > "$context_bin/emacsclient" <<'CLIENT'
#!/usr/bin/env bash
set -eu
[[ $1 == --socket-name && $2 == "workbench-$WORKBENCH_PROFILE" ]] || exit 2
shift 2
exec "$TEST_CLIENT" --socket-name "$TEST_SOCKET" "$@"
CLIENT
    chmod +x "$context_bin/emacsclient" || die "Cannot prepare the context client"

    assert_true "AI context commands are available and sharing starts off" \
        '(and (eq (lookup-key doom-leader-map "as") (quote workbench/toggle-ai-context))
              (eq (lookup-key doom-leader-map "av") (quote workbench/preview-ai-context))
              (eq (lookup-key doom-leader-map "ar") (quote workbench/copy-ai-review-prompt))
              (eq (workbench-context-query workbench/profile) (quote disabled)))'

    assert_true "preview shows exactly the Evil selection and leaves sharing off" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (+workspace-switch "context-test" t)
           (find-file (expand-file-name "context-test.el" (getenv "WORKBENCH_TEST_ROOT")))
           (insert "unsaved-λ\nother text\n")
           (goto-char 1)
           (evil-visual-select 1 10 (quote inclusive))
           (execute-kbd-macro (kbd "SPC a v"))
           (let ((readable (and (eq (current-buffer) (workbench-context--preview-buffer))
                                (string-match-p "unsaved-λ" (buffer-string))))
                 preview)
             (execute-kbd-macro (kbd "<tab>"))
             (setq preview (json-parse-buffer :object-type (quote plist)))
             (execute-kbd-macro (kbd "q"))
             (and (not workbench-context--share)
                  readable (not (workbench-context--preview-buffer))
                  (equal "unsaved-λ" (plist-get (plist-get (plist-get preview :editor)
                                                           :excerpt) :text)))))'

    assert_true "sharing starts explicitly in the current profile" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (set-buffer (window-buffer))
           (execute-kbd-macro (kbd "SPC a s"))
           (and workbench-context--share
                (string-match-p "AI shared" (format-mode-line mode-line-format))
                (equal (getenv "WORKBENCH_PROFILE") workbench/profile)))'

    assert_true "the sharing label precedes the filename and pauses on both sides of a preview" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (set-buffer (window-buffer))
           (redisplay t)
           (let* ((editor (selected-window))
                  (label (format-mode-line mode-line-format))
                  (prefix (string-match-p "AI shared" label))
                  (name (string-match-p "context-test.el" label)))
             (execute-kbd-macro (kbd "SPC a v"))
             (unwind-protect
                 (progn
                   (redisplay t)
                   (and prefix name (< prefix name)
                        (eq (workbench-context-query workbench/profile) (quote paused))
                        (string-match-p "AI paused" (format-mode-line mode-line-format))
                        (with-selected-window editor
                          (string-match-p "AI paused" (format-mode-line mode-line-format))) t))
               (execute-kbd-macro (kbd "q")))))'

    assert_shared_selection "launcher reads unsaved Unicode from the shared editor" "$client" "$context_bin"
    if (cd "$HOME" && PATH="$context_bin:$PATH" TEST_CLIENT="$client" \
            TEST_SOCKET="$SOCKET" "$REPO_ROOT/bin/workbench" context) \
            >"$RUN_DIR/outside.json" 2>"$RUN_DIR/outside.log" ||
       [[ -s "$RUN_DIR/outside.json" ]] ||
       ! grep -q 'project shared' "$RUN_DIR/outside.log"; then
        fail "context escaped the shared project or gave the wrong error"
    else
        pass "the same launcher refuses a different directory"
    fi

    assert_true "cached Flycheck data is scoped to the active file" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (with-current-buffer (window-buffer)
             (require (quote flycheck))
             (let* ((flycheck-mode t)
                    (flycheck-current-errors
                     (list (flycheck-error-new-at 1 3 (quote warning) "example")
                           (flycheck-error-new-at 2 1 (quote error) "other" :filename "other.el")))
                    (items (plist-get (workbench-context--diagnostics) :items)))
               (and (= 1 (length items)) (equal "example" (plist-get (aref items 0) :message))))))'

    assert_true "copying the review prompt and focusing the agent keeps the source editor" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (set-buffer (window-buffer))
           (let ((editor (selected-window)) (kill-ring nil)
                 (interprogram-cut-function nil) (interprogram-paste-function nil))
             (execute-kbd-macro (kbd "SPC a r SPC a p"))
             (and (eq (selected-window) (workbench--project-ai-window))
                  (string-match-p "workbench_context" (car kill-ring))
                  (not (string-match-p "unsaved-λ" (car kill-ring)))
                  (eq editor (workbench-context--editor)))))'

    assert_shared_selection "launcher still reads the selection with the agent focused" "$client" "$context_bin"

    assert_true "switching projects pauses access and closing the workspace revokes it" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (let ((default-directory (getenv "WORKBENCH_TEST_ROOT")))
             (+workspace-switch "ai")
             (let ((blocked (workbench-context-query workbench/profile)))
               (with-current-buffer (get-file-buffer (expand-file-name "context-test.el"
                                                                     (getenv "WORKBENCH_TEST_ROOT")))
                 (set-buffer-modified-p nil))
               (+workspace-kill "context-test" t)
               (and (eq blocked (quote paused)) (not workbench-context--share)))))'
}

test_trace() {
    info "── Local feature trace ──"
    assert_true "SPC a t opens Trace beside the project agent without sharing" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (+workspace-switch "trace-test" t)
           (find-file (expand-file-name "doom/modules/tools/editor-context.el"
                                       (getenv "WORKBENCH_TEST_ROOT")))
           (goto-char (point-min))
           (search-forward "defun workbench-context--sele")
           (let ((editor (selected-window)))
             (workbench/toggle-project-ai)
             (select-window editor)
             (setq workbench-test-trace-agent (get-buffer-process
                                               (window-buffer (workbench--project-ai-window)))
                   workbench-trace-program (getenv "WORKBENCH_TEST_LAUNCHER"))
             (save-excursion (goto-char (point-max)) (insert "\n;; unsaved draft\n"))
             (execute-kbd-macro (kbd "SPC a t"))
             (and (eq major-mode (quote workbench-trace-mode))
                  (eq (window-parameter nil (quote window-side)) (quote bottom))
                  (eq editor workbench-trace--editor)
                  (equal workbench-trace--target "workbench-context--selection")
                  (process-live-p workbench-test-trace-agent)
                  (not workbench-context--share))))'

    if [[ -f "$REPO_ROOT/tools/chiasmus/node_modules/chiasmus/dist/mcp-server.js" ]]; then
        assert_true "Trace follows the requested entry, previews a caller and flags unsaved code" \
            '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
               (set-buffer (window-buffer))
               (execute-kbd-macro (vconcat (kbd "f") "workbench/preview-ai-context" (kbd "RET")))
               (let ((view (current-buffer)) (deadline (+ 3 (float-time))))
                 (while (and (gethash view workbench-async--processes) (< (float-time) deadline))
                   (accept-process-output nil 0.05))
                 (let ((source workbench-trace--editor))
                   (and (equal (plist-get (car (plist-get workbench-trace--data :flow)) :name)
                               "workbench/preview-ai-context")
                        (string-match-p "unsaved" (workbench-trace--header))
                        (plist-get workbench-trace--data :relatedTests)
                        (progn (execute-kbd-macro (kbd "n o"))
                               (and (eq (current-buffer) view)
                                    (with-selected-window source
                                      (looking-at-p "(defun workbench-context--inspect"))))))))'

        assert_true "RET jumps to source and Magit restores the same Trace and agent" \
            '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
               (set-buffer (window-buffer))
               (let ((view (current-buffer)) (source workbench-trace--editor))
                 (execute-kbd-macro (kbd "p RET"))
                 (and (eq source (selected-window))
                      (looking-at-p "(defun workbench/preview-ai-context")
                      (progn (execute-kbd-macro (kbd "SPC g g"))
                             (derived-mode-p (quote magit-status-mode)))
                      (progn (execute-kbd-macro (kbd "SPC g g"))
                             (select-window (get-buffer-window view))
                             (eq view (current-buffer)))
                      (eq workbench-test-trace-agent
                          (get-buffer-process (window-buffer (workbench--project-ai-window)))))))'

        assert_true "Tab reaches the tests and refresh keeps the selected row after redisplay" \
            '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
               (set-buffer (window-buffer))
               (let ((steps 0) (deadline (+ 3 (float-time))))
                 (while (and (< steps 8)
                             (not (eq :relatedTests (car (get-text-property (point) (quote workbench-row))))))
                   (execute-kbd-macro (kbd "<tab>"))
                   (cl-incf steps))
                 (execute-kbd-macro (kbd "6 n"))
                 (redisplay t)
                 (let ((row (get-text-property (point) (quote workbench-row))))
                   (execute-kbd-macro (kbd "g"))
                   (while (and (gethash (current-buffer) workbench-async--processes)
                               (< (float-time) deadline))
                     (accept-process-output nil 0.05))
                   (redisplay t)
                   (and (eq :relatedTests (car row))
                        (equal row (get-text-property (point) (quote workbench-row)))
                        (pos-visible-in-window-p (point))))))'

        assert_true "y copies the scoped review request without code or a live grant" \
            '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
               (set-buffer (window-buffer))
               (let ((kill-ring nil) (interprogram-cut-function nil))
                 (execute-kbd-macro (kbd "y"))
                 (and (string-search "doom/modules/tools/editor-context.el" (car kill-ring))
                      (string-search "workbench-context--selection" (car kill-ring))
                      (string-search "workbench/preview-ai-context" (car kill-ring))
                      (not (string-search "unsaved draft" (car kill-ring)))
                      (not workbench-context--share))))'

        assert_true "t accepts the selected test as a new target" \
            '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
               (set-buffer (window-buffer))
               (let ((name (nth 1 (get-text-property (point) (quote workbench-row))))
                     (deadline (+ 3 (float-time))))
                 (execute-kbd-macro (kbd "t RET"))
                 (while (and (gethash (current-buffer) workbench-async--processes)
                             (< (float-time) deadline))
                   (accept-process-output nil 0.05))
                 (and (string-prefix-p "test/" name)
                      (equal name (plist-get (plist-get workbench-trace--data :target) :name)))))'
    else
        assert_true "an unconfigured Trace explains setup without installing anything" \
            '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
               (set-buffer (window-buffer))
               (let ((deadline (+ 3 (float-time))))
                 (while (and (gethash (current-buffer) workbench-async--processes)
                             (< (float-time) deadline))
                   (accept-process-output nil 0.05)))
               (and (not workbench-trace--data)
                    (or (string-search "just setup-trace" (buffer-string))
                        (string-search "Node.js 22" (buffer-string))) t))'
    fi
    assert_true "q cancels a new trace and preserves the source and agent" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (select-window (get-buffer-window (workbench-trace--buffer)))
           (let ((view (current-buffer)) (source (get-file-buffer
                 (expand-file-name "doom/modules/tools/editor-context.el" (getenv "WORKBENCH_TEST_ROOT")))))
             (unwind-protect
                 (progn
                   (execute-kbd-macro (kbd "g q"))
                   (and (not (buffer-live-p view))
                        (not (gethash view workbench-async--processes))
                        (not workbench-context--share)
                        (buffer-modified-p source)
                        (process-live-p workbench-test-trace-agent) t))
               (when (buffer-live-p source)
                 (with-current-buffer source (set-buffer-modified-p nil)))
               (setq workbench-trace-program nil)
               (+workspace-switch "ai")
               (+workspace-kill "trace-test" t))))'
}

test_org_integration() {
    info "── Org Integration ──"

    # org-directory should be set
    assert_equal "org-directory is ~/org/" \
        'org-directory' \
        '"~/org/"'

    assert_equal "Org-roam indexes and finds the fixture note" \
        '(progn
           (require (quote org-roam))
           (org-roam-db-sync)
           (let ((node (org-roam-node-from-id "workbench-behaviour-test")))
             (when node (org-roam-node-title node))))' \
        '"Workbench behaviour test"'

    assert_true "Org-roam retains the same decision ID when a source disappears" \
        '(let* ((workbench-org-adr-scan-root (expand-file-name "~/decisions"))
                (source (expand-file-name "sample/design_decisions/001-editor.md"
                                          workbench-org-adr-scan-root))
                (id "sample/001-editor"))
           (make-directory (file-name-directory source) t)
           (with-temp-file source (insert "# Preserve editor splits\n"))
           (workbench-org/discover-adrs)
           (when (org-roam-node-from-id id)
             (rename-file source (concat source ".archived"))
             (workbench-org/discover-adrs)
             (let ((node (org-roam-node-from-id id)))
               (and node (not (null (member "STALE" (org-roam-node-tags node))))))))'

    assert_true "weeknote opens in an existing directory on first use" \
        '(save-window-excursion
           (let ((buf (workbench-org/open-weeknote)))
             (unwind-protect
                 (with-current-buffer buf
                   (and (derived-mode-p (quote org-mode))
                        (file-directory-p (file-name-directory buffer-file-name))))
               (kill-buffer buf))))'

    assert_true "SPC w n reuses the ISO weeknote workspace and SPC w h returns home" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (let ((before (+workspace-current-name)))
             (unwind-protect
                 (progn
                   (workbench/open-home)
                   (set-buffer (window-buffer))
                   (call-interactively (key-binding (kbd "SPC w n")))
                   (let ((note (window-buffer)))
                     (and (equal (+workspace-current-name) "weeknote")
                          (equal (file-name-nondirectory (buffer-file-name note))
                                 (format-time-string "%G-W%V.org"))
                          (progn
                            (set-buffer note)
                            (call-interactively (key-binding (kbd "SPC w h")))
                            (equal (+workspace-current-name) +workspaces-main))
                          (progn (workbench/open-weeknote-workspace) (eq note (window-buffer))))))
               (+workspace-switch before))))'

    # Custom agenda commands should be registered
    assert_not_nil "custom agenda commands exist" \
        '(bound-and-true-p org-agenda-custom-commands)'

    # The jira.org file path should be configured
    assert_not_nil "jira.org file path is set" \
        '(workbench-org--jira-file)'

    assert_true "Jira sync preserves edits in a live Org buffer" \
        '(let* ((workbench-org--jira-file (expand-file-name "~/org/test-export.org"))
                (workbench-jira--cache nil)
                (workbench-jira--cache-time nil)
                (workbench-jira-after-refresh-hook (list (quote workbench-org/sync-jira)))
                (buf nil))
           (unwind-protect
               (progn
                 (workbench-jira-merge-cache (quote (:tickets nil)))
                 (setq buf (find-file-noselect workbench-org--jira-file))
                 (with-current-buffer buf
                   (goto-char (point-max))
                   (insert "private draft")
                   (workbench-jira-merge-cache
                    (quote (:tickets ((:key "WB-9" :summary "Demo")))))
                   (and (buffer-modified-p)
                        (string-suffix-p "private draft" (buffer-string)))))
             (when (buffer-live-p buf)
               (with-current-buffer buf (set-buffer-modified-p nil))
               (kill-buffer buf))
             (when (file-exists-p workbench-org--jira-file)
               (delete-file workbench-org--jira-file))))'

    # Keep a real lock in a second Emacs while the Doom server attempts a refresh.
    local lock_check="Jira sync honours a lock held by a second Emacs process"
    if TEST_SOCKET="$SOCKET" timeout 12 emacs -Q --batch --eval '
        (let ((file (expand-file-name "~/org/locked.org"))
              (create-lockfiles t))
          (with-temp-file file)
          (unwind-protect
              (progn
                (lock-file file)
                (with-temp-buffer
                  (unless
                      (and (eq 0 (call-process
                                  "emacsclient" nil t nil "--socket-name" (getenv "TEST_SOCKET")
                                  "--eval" "(let ((workbench-org--jira-file (expand-file-name \"~/org/locked.org\")))
                                              (and (stringp (file-locked-p workbench-org--jira-file))
                                                   (eq (workbench-org--write-jira-file nil) (quote edited))))"))
                           (equal (string-trim (buffer-string)) "t")
                           (eq t (file-locked-p file))
                           (zerop (file-attribute-size (file-attributes file))))
                    (error "Locked export changed or server response was %S" (buffer-string)))))
            (unlock-file file)
            (delete-file file)))'; then
        pass "$lock_check"
    else
        fail "$lock_check"
    fi

    # Capture templates should be defined
    assert_not_nil "org-capture-templates defined" \
        '(bound-and-true-p org-capture-templates)'
}

test_window_navigation() {
    info "── Window Navigation ──"

    # C-h/j/k/l should be bound in normal and visual states
    assert_equal "C-h bound in normal state" \
        '(lookup-key evil-normal-state-map (kbd "C-h"))' \
        "workbench/window-left"

    assert_equal "C-l bound in normal state" \
        '(lookup-key evil-normal-state-map (kbd "C-l"))' \
        "workbench/window-right"

    assert_equal "C-j bound in normal state" \
        '(lookup-key evil-normal-state-map (kbd "C-j"))' \
        "evil-window-down"

    assert_equal "C-k bound in normal state" \
        '(lookup-key evil-normal-state-map (kbd "C-k"))' \
        "evil-window-up"

    # C-t should be in emacs state too
    assert_equal "C-t bound in emacs state" \
        '(lookup-key evil-emacs-state-map (kbd "C-t"))' \
        "workbench/toggle-popup-terminal"

    # vterm should have C-h/j/k/l in exceptions
    assert_not_nil "vterm-keymap-exceptions includes C-h" \
        '(member "C-h" vterm-keymap-exceptions)'

    assert_not_nil "vterm-keymap-exceptions includes C-t" \
        '(member "C-t" vterm-keymap-exceptions)'
}

test_popup_magit() {
    info "── Popup Magit ──"

    # The first call loads Magit and its dependencies in the fresh daemon.
    local TIMEOUT=15

    # Set up the project and toggle Magit in the same eval. Each client eval
    # starts with the client cwd, so the project context must be set here.
    local result
    eval_or_fail "toggle magit on" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (+workspace-switch "magit-test" t)
        (dired (getenv "WORKBENCH_TEST_ROOT"))
        (condition-case err
          (let ((default-directory (file-name-as-directory (getenv "WORKBENCH_TEST_ROOT"))))
            (workbench/toggle-popup-magit)
            "ok")
          (error (format "ERROR: %S" err))))' result || return

    if [[ "$result" == '"ok"' ]]; then
        pass "popup magit toggle on succeeds"
    else
        fail "popup magit toggle on (got: $result)"
        return
    fi

    sleep 1

    # Check magit-status buffer is visible
    assert_not_nil "magit-status buffer visible" \
        '(with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
           (workbench--popup-magit-showing-p))'

    # Toggle OFF
    eval_or_fail "toggle magit off" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (condition-case err
          (progn (workbench/toggle-popup-magit) "ok")
          (error (format "ERROR: %S" err))))' result || return

    if [[ "$result" == '"ok"' ]]; then
        pass "popup magit toggle off succeeds"
    else
        fail "popup magit toggle off (got: $result)"
    fi

    # Magit should not be visible now
    assert_equal "magit not visible after toggle off" \
        '(with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
           (workbench--popup-magit-showing-p))' \
        "nil"

    assert_true "Magit can still be dismissed after its layout is lost" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (let ((default-directory (file-name-as-directory (getenv "WORKBENCH_TEST_ROOT"))))
             (workbench/toggle-popup-magit)
             (let ((status (workbench--popup-magit-buffer)))
               (remhash (workbench-popup-key) workbench--popup-magit-configs)
               (workbench/toggle-popup-magit)
               (and (buffer-live-p status) (not (get-buffer-window status))))))'
}

test_project_dashboard() {
    info "── Project Dashboard ──"

    # Open a project dashboard directly
    local result
    eval_or_fail "open project dashboard" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (+workspace-switch "dashboard-test" t)
        (condition-case err
          (progn
            (workbench/open-project-dashboard (getenv "WORKBENCH_TEST_ROOT"))
            "ok")
          (error (format "ERROR: %S" err))))' result || return

    if [[ "$result" == '"ok"' ]]; then
        pass "project dashboard opens"
    else
        fail "project dashboard opens (got: $result)"
        return
    fi

    assert_true "a colliding project buffer retains its notes" \
        '(let ((name "*workbench:reserved-name*"))
           (unwind-protect
               (with-current-buffer (get-buffer-create name)
                 (insert "Notes to keep")
                 (cl-letf (((symbol-function (quote +workspace-current-name))
                            (lambda () "reserved-name")))
                   (condition-case nil
                       (progn (workbench/open-project-dashboard (getenv "WORKBENCH_TEST_ROOT")) nil)
                     (user-error (equal (buffer-string) "Notes to keep")))))
             (when (get-buffer name) (kill-buffer name))))'

    # Dashboard buffer should exist with expected name
    assert_true "dashboard buffer exists" \
        '(buffer-live-p (get-buffer "*workbench:dashboard-test*"))'

    assert_true "local project worker finishes and publishes the dashboard" \
        '(with-current-buffer "*workbench:dashboard-test*"
           (let ((deadline (+ (float-time) 10)))
             (while (and (gethash workbench--dashboard-directory workbench--dashboard-pending)
                         (< (float-time) deadline))
               (accept-process-output nil 0.05))
             (and workbench--dashboard-data
                  (eq workbench--dashboard-data
                      (gethash workbench--dashboard-directory workbench--dashboard-cache)))))'

    assert_true "project Canvas fits the pane and toggles to native buttons without another scan" \
        '(with-selected-window (get-buffer-window "*workbench:dashboard-test*" t)
           (let ((snapshot workbench--dashboard-data)
                 (canvas (workbench-canvas-available-p)))
             (workbench--dashboard-redraw)
             (goto-char (point-min))
             (search-forward "[s] search")
             (let ((before (workbench--dashboard-anchor)))
               (and (or (not canvas)
                        (and (eq (plist-get (cdr workbench-panel--image) :type) (quote canvas))
                             (< (car (image-size workbench-panel--image t)) (window-body-width nil t))
                             (get-text-property (point-min) (quote display))))
                    (progn (call-interactively (key-binding (kbd "C-c v")))
                           (and (not workbench-panel--image)
                                (string-search "Git" (buffer-string))
                                (equal (workbench--dashboard-anchor) before)))
                    (progn (call-interactively (key-binding (kbd "C-c v")))
                           (and (eq snapshot workbench--dashboard-data)
                                (equal (workbench--dashboard-anchor) before)
                                (not (gethash workbench--dashboard-directory workbench--dashboard-pending))
                                (or (not canvas) (not (null workbench-panel--image)))))))))'

    if command -v just >/dev/null 2>&1; then
        assert_true "the project dashboard lists recipes from its own justfile" \
            '(with-current-buffer "*workbench:dashboard-test*"
               (save-excursion
                 (goto-char (point-min))
                 (and (search-forward "Commands (justfile)" nil t)
                      (search-forward "test-behaviour" nil t)
                      (search-forward "Recent" nil t) t)))'
    fi

    # Dashboard starts in Evil normal state
    assert_equal "dashboard evil state is normal" \
        '(with-current-buffer "*workbench:dashboard-test*" evil-state)' \
        "normal"

    # Dashboard has content (overview, git, languages etc)
    assert_true "dashboard has substantial content" \
        '(> (with-current-buffer "*workbench:dashboard-test*" (buffer-size)) 200)'

    # Dashboard keybindings via composed keymap or evil
    assert_not_nil "dashboard has key R bound" \
        '(with-current-buffer "*workbench:dashboard-test*"
           (where-is-internal #'"'"'workbench/refresh-project-dashboard
             (list (current-local-map) workbench-project-dashboard-mode-map)))'

    assert_equal "dashboard s searches project files" \
        '(with-current-buffer "*workbench:dashboard-test*" (key-binding "s"))' \
        "project-find-regexp"

    assert_true "dashboard buttons match live keys and open the project README" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (save-window-excursion
             (switch-to-buffer "*workbench:dashboard-test*")
             (let ((case-fold-search nil)
                   (readme (workbench--dashboard-readme default-directory)))
               (call-interactively (key-binding "R"))
               (and (not (string-search "[error:" (buffer-string)))
                    (seq-every-p
                     (lambda (entry)
                       (goto-char (point-min))
                       (and (search-forward (format "[%s]" (car entry)) nil t)
                            (eq (key-binding (kbd (car entry))) (nth 2 entry))
                            (eq (button-get (button-at (1- (point))) (quote button-data))
                                (nth 2 entry))))
                     workbench--dashboard-actions)
                    (progn
                      (goto-char (point-min))
                      (search-forward "[r] readme")
                      (button-activate (button-at (1- (point))))
                      (file-equal-p buffer-file-name readme))))))'
}

test_persp_config() {
    info "── Persp/Workspace Config ──"

    # Auto-save should be disabled (ADR 0013)
    assert_equal "persp-auto-save-opt is 0" \
        'persp-auto-save-opt' \
        "0"

    # Delete-frame should not kill workspaces
    assert_equal "workspace delete hook removed from delete-frame" \
        '(member #'"'"'+workspaces-delete-associated-workspace-h delete-frame-functions)' \
        "nil"
}

test_lsp_config() {
    info "── LSP Configuration ──"

    # LSP vars are deferred until lsp-mode loads; just check they're configured
    assert_not_nil "lsp-auto-guess-root configured" \
        '(or (bound-and-true-p lsp-auto-guess-root)
             (not (boundp (quote lsp-auto-guess-root))))'

    assert_equal "lsp breadcrumbs disabled" \
        '(bound-and-true-p lsp-headerline-breadcrumb-enable)' \
        "nil"
}

test_formatting() {
    info "── Formatting ──"

    assert_true "Ruff is registered for Python buffers" \
        '(progn
           (require (quote apheleia))
           (and (eq (alist-get (quote python-mode) apheleia-mode-alist) (quote ruff))
                (equal (alist-get (quote ruff) apheleia-formatters) (list "ruff" "format" "-"))))'
}

test_mermaid() {
    assert_true "Org passes a named Mermaid block to mmdc as PNG and respects :file" \
        '(progn
           (require (quote org))
           (require (quote ob-mermaid))
           (let (commands)
             (cl-letf (((symbol-function (quote org-babel-eval))
                        (lambda (command _body) (push command commands))))
               (dolist (args (list "" " :file explicit.svg"))
                 (with-temp-buffer
                   (org-mode)
                   (insert "#+name: flow\n#+begin_src mermaid" args "\ngraph TD\nA-->B\n#+end_src\n")
                   (goto-char (point-min))
                   (forward-line)
                   (let ((info (org-babel-get-src-block-info)))
                     (org-babel-execute:mermaid (nth 1 info) (nth 2 info))))))
             (and (= (length commands) 2)
                  (string-search "explicit.svg" (car commands))
                  (string-search "flow.png" (cadr commands)) t)))'
}

test_resize_mode() {
    info "── Window Resize ──"

    # Resize functions should exist
    assert_true "resize-left is a command" \
        '(commandp #'"'"'workbench/resize-left)'

    assert_true "resize-right is a command" \
        '(commandp #'"'"'workbench/resize-right)'

    assert_true "resize-mode is a command" \
        '(commandp #'"'"'workbench/resize-mode)'

    # SPC w r should be bound
    assert_equal "SPC w r → resize mode" \
        '(lookup-key doom-leader-map "wr")' \
        "workbench/resize-mode"

    # Resize mode actually changes window width
    assert_true "resize-mode changes window width" \
        '(with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
           (save-window-excursion
             (delete-other-windows)
             (split-window-horizontally)
             (let ((before (window-total-width)))
               (workbench/resize-mode)
               (workbench/resize-left)
               (workbench--resize-exit)
               (not (= before (window-total-width))))))'

    # Resize exit clears the overriding map
    assert_equal "resize exit clears overriding map" \
        '(progn
           (workbench/resize-mode)
           (workbench--resize-exit)
           overriding-terminal-local-map)' \
        "nil"

    assert_true "escape exits resize mode through the command loop" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (workbench/resize-mode)
           (execute-kbd-macro [escape])
           (not (terminal-parameter nil (quote workbench-resize-cancel))))'
}

test_cc_refresh() {
    info "── Command Centre Refresh ──"

    if [[ "$PROFILE" != "work" ]]; then
        info "(skipped — work profile only)"
        return
    fi

    assert_true "Jira separates an empty queue from an offline service" \
        '(and (null (workbench-jira--fetch-team-by-status "Empty"))
              (workbench-jira-error-p (workbench-jira--fetch-team-by-status "Offline")))'

    assert_true "Jira reads parent and latest comment from one plain issue view" \
        '(equal (workbench-jira--ticket-details "WB-12")
                (quote (:parent "WB-1" :author "Taylor" :date "Wed, 24 Nov 21"
                        :comment "Ready for review")))'

    assert_true "the individual view dates comments independently of ticket updates" \
        '(let* ((data (workbench-cc--collect-all))
                (ticket (car (plist-get data :tickets))))
           (and (equal (plist-get ticket :key) "WB-12")
                (> (plist-get ticket :days-stale) 2)
                (eq (cdr (workbench-cc--comment-status ticket)) (quote warning))))'

    # CC fetch was triggered (data may still be loading)
    assert_not_nil "CC fetch was triggered or has data" \
        '(or workbench-cc--data (gethash (quote cc) workbench-async--processes))'

    assert_true "quiet CLI checks and an idle Docker daemon count as running" \
        '(let ((services (workbench-cc--infra-status)))
           (and (eq (plist-get services :colima) t)
                (eq (plist-get services :docker) t)
                (null (plist-get services :containers))))'

    assert_true "team board redraw keeps the selected ticket after it moves" \
        '(with-current-buffer "*command-centre*"
           (unwind-protect
               (progn
                 (workbench-cc--render-team-lead
                  (quote (:time "now" :wip ((:key "WB-12" :summary "Review")))))
                 (search-forward "Review")
                 (workbench-cc--render-team-lead
                  (quote (:time "later" :done ((:key "WB-12" :summary "Review")))))
                 (equal (get-text-property (point) (quote workbench-cc-ticket-key)) "WB-12"))
             (workbench-cc--render-current)))'

    assert_true "refresh keeps an Attention duplicate in the same queue" \
        '(with-current-buffer "*command-centre*"
           (let ((data (quote (:time "now" :wip ((:key "WB-12" :summary "Review"))
                               :attention ((:key "WB-12" :reason "Check in" :days 4))))))
             (unwind-protect
                 (progn
                   (workbench-cc--render-team-lead data)
                   (goto-char (point-min))
                   (search-forward "Check in")
                   (workbench-cc--render-team-lead data)
                   (and (string-search "Check in" (thing-at-point (quote line) t)) t))
               (workbench-cc--render-current))))'

    assert_true "Tab cycles through complete team tickets and wraps backwards" \
        '(with-current-buffer "*command-centre*"
           (unwind-protect
               (progn
                 (workbench-cc--render-team-lead
                  (quote (:time "now" :wip ((:key "WB-12" :summary "Review"
                                             :comment-snippet "Checked"))
                          :next ((:key "WB-16" :summary "Document")))))
                 ;; A previous redraw can have preserved a selected ticket.
                 (goto-char (point-min))
                 (call-interactively (key-binding (kbd "TAB")))
                 (and (equal (workbench-cc--ticket-on-line) "WB-12")
                      (search-forward "Checked" nil t)
                      (equal (workbench-cc--ticket-on-line) "WB-12")
                      (progn
                        (goto-char (point-min))
                        (call-interactively (key-binding [backtab]))
                        (equal (workbench-cc--ticket-on-line) "WB-16"))))
             (workbench-cc--render-current)))'

    assert_true "shared boards keep separate team and IC selections on redraw" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (save-window-excursion
             (let ((workbench-cc--buffer-name "*test-shared-cc*")
                   (data (quote (:time "now" :wip ((:key "WB-12" :summary "Review"))
                                 :done ((:key "WB-16" :summary "Document")))))
                   (long (list :time "now" :infra (list :containers (make-list 90 "fixture")))))
               (unwind-protect
                   (progn
                     (delete-other-windows)
                     (switch-to-buffer (workbench-cc--render-team-lead data))
                     (let ((other (split-window-below)))
                       (with-selected-window other (search-forward "Document"))
                       (search-forward "Review")
                       (workbench-cc--render-team-lead data)
                       (and (equal (workbench-cc--ticket-on-line) "WB-12")
                            (with-selected-window other
                              (equal (workbench-cc--ticket-on-line) "WB-16"))
                            (if (image-type-available-p (quote svg))
                                (progn
                                  (workbench-cc--render-svg long 720 320 1)
                                  (with-selected-window other (forward-line 12))
                                  (forward-line 4)
                                  (workbench-cc--render-svg long 720 320 1)
                                  (and (= (line-number-at-pos) 5)
                                       (= (line-number-at-pos (window-point other)) 13)))
                              (let ((ic (list :time "now" :tickets (plist-get data :wip)
                                              :done (plist-get data :done))))
                                (workbench-cc--render ic)
                                (goto-char 1)
                                (search-forward "Review")
                                (with-selected-window other (goto-char 1) (search-forward "Document"))
                                (workbench-cc--render ic)
                                (and (equal (workbench-cc--ticket-on-line) "WB-12")
                                     (with-selected-window other
                                       (equal (workbench-cc--ticket-on-line) "WB-16"))))))))
                 (when (get-buffer workbench-cc--buffer-name)
                   (kill-buffer workbench-cc--buffer-name))))))'

    # A child frame can precede the main client in frame-list.
    assert_true "long IC board is navigable beyond one frame" \
        '(with-selected-frame (seq-find (lambda (frame)
                                         (and (display-graphic-p frame) (frame-visible-p frame)
                                              (not (frame-parent frame))))
                                       (frame-list))
           (save-window-excursion
             (let ((workbench-cc--buffer-name "*test-tall-cc*")
                   (svg (image-type-available-p (quote svg))))
               (unwind-protect
                   (progn
                     (delete-other-windows)
                     (switch-to-buffer (get-buffer-create workbench-cc--buffer-name))
                     ;; Exercise the wide renderer even on small test displays.
                     (if svg
                         (workbench-cc--render-svg
                          (list :time "today" :infra (list :containers (make-list 90 "fixture")))
                          (max 680 (window-body-width nil t)) (window-body-height nil t) 1)
                       (workbench-cc--render
                        (list :time "today" :commits (make-list 90
                              (quote (:repo "Workbench" :time "now" :msg "Review"))))))
                     (redisplay t)
                     (and (> (count-lines (point-min) (point-max)) 20)
                          (if svg (get-text-property (point-min) (quote display))
                            (and (not (nth 2 workbench-cc--last-viewport))
                                 (string-search "Review" (buffer-string))))
                          (progn (scroll-up-command) (redisplay t)
                                 (> (window-start) (point-min)))))
                 (when (get-buffer workbench-cc--buffer-name)
                   (kill-buffer workbench-cc--buffer-name))))))'

    assert_true "a narrow IC split keeps tickets navigable without an image" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (save-window-excursion
             (let ((workbench-cc--buffer-name "*test-compact-cc*")
                   (workbench/command-centre-view (quote ic))
                   (workbench-cc--data
                    (quote (:time "today" :tickets ((:key "WB-12" :summary "Review"))))))
               (unwind-protect
                   (progn
                     (delete-other-windows)
                     (switch-to-buffer (get-buffer-create workbench-cc--buffer-name))
                     (split-window-right (min 35 (/ (window-total-width) 2)))
                     (workbench-cc--render-current)
                     (and (not truncate-lines) (search-forward "Review" nil t)
                          (equal (workbench-cc--ticket-on-line) "WB-12")
                          (search-forward "[RET]" nil t) t))
                 (when (get-buffer workbench-cc--buffer-name)
                   (kill-buffer workbench-cc--buffer-name))))))'

    # R key in CC is bound to refresh
    assert_equal "R in CC buffer → refresh" \
        '(with-current-buffer "*command-centre*"
           (key-binding "R"))' \
        "workbench-cc-refresh"

    # r key in CC is bound to redraw
    assert_equal "r in CC buffer → redraw" \
        '(with-current-buffer "*command-centre*"
           (key-binding "r"))' \
        "workbench-cc-redraw"
}

test_org_agenda_live() {
    info "── Org Agenda Live ──"

    # SPC n a opens agenda
    local agenda_result
    eval_or_fail "open org agenda" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (condition-case err
          (progn (workbench-org/open-agenda) "ok")
          (error (format "ERROR: %S" err))))' agenda_result || return

    if [[ "$agenda_result" == '"ok"' ]]; then
        pass "org agenda opens"
    else
        fail "org agenda opens (got: $agenda_result)"
        return
    fi

    sleep 1

    # Agenda buffer exists
    assert_not_nil "org-agenda buffer exists" \
        '(seq-some (lambda (buf)
           (with-current-buffer buf
             (derived-mode-p (quote org-agenda-mode))))
           (buffer-list))'

    assert_true "custom Jira export and stale agenda agree on which ticket needs attention" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (save-window-excursion
             (let* ((workbench-jira-stale-days 6)
                    (workbench-jira-status-wip "Building")
                    (workbench-org--jira-file (expand-file-name "~/org/building.org"))
                    (org-agenda-custom-commands (workbench-org--agenda-commands))
                    (org-agenda-buffer-name "*Test custom agenda*"))
               (workbench-org--write-jira-file
                (list (list :key "WB-70" :summary "Review queue" :updated "2020-01-01")
                      (list :key "WB-71" :summary "Recent update"
                            :updated (format-time-string "%Y-%m-%d %H:%M:%S"))))
               (org-agenda nil "s")
               (with-current-buffer org-agenda-buffer-name
                 (and (string-search "over 6 days" (buffer-string))
                      (string-search "WB-70" (buffer-string))
                      (not (string-search "WB-71" (buffer-string))))))))'
}

test_additional_keybindings() {
    info "── Additional Keybindings ──"

    assert_equal "SPC w s → startup workspaces" \
        '(lookup-key doom-leader-map "ws")' \
        "workbench/open-startup-workspaces"

    assert_equal "SPC w p → show profile" \
        '(lookup-key doom-leader-map "wp")' \
        "workbench/show-profile"

    assert_equal "SPC w t → switch theme" \
        '(lookup-key doom-leader-map "wt")' \
        "workbench/switch-theme"

    assert_equal "SPC t t → terminal workspace" \
        '(lookup-key doom-leader-map "tt")' \
        "workbench/open-terminal-workspace"

    assert_equal "SPC t x → project codex" \
        '(lookup-key doom-leader-map "tx")' \
        "workbench/toggle-project-codex"

    assert_equal "SPC n w → weeknote" \
        '(lookup-key doom-leader-map "nw")' \
        "workbench-org/open-weeknote"

    assert_equal "SPC n f → org-roam find" \
        '(lookup-key doom-leader-map "nf")' \
        "org-roam-node-find"

    assert_equal "SPC n d → discover ADRs" \
        '(lookup-key doom-leader-map "nd")' \
        "workbench-org/discover-adrs"

    assert_equal "SPC p O → project workspace dwim" \
        '(lookup-key doom-leader-map "pO")' \
        "workbench/open-project-workspace-dwim"
}

test_markdown_preview() {
    info "── Markdown Preview ──"
    assert_true "Markdown keeps the Doom renderer fallback" \
        '(progn
           (require (quote markdown-mode))
           (and (eq markdown-command (quote +markdown-compile))
                (eq (car +markdown-compile-functions) (quote workbench--markdown-compile))))'

    if command -v pandoc >/dev/null 2>&1; then
        assert_true "Pandoc renders a themed preview without a Mermaid filter" \
            '(let ((out (generate-new-buffer " *workbench preview*")))
               (unwind-protect
                   (with-temp-buffer
                     (markdown-mode)
                     (insert "# Local preview\n\nA plain paragraph.")
                     (markdown-standalone (buffer-name out))
                     (with-current-buffer out
                       (goto-char (point-min))
                       (and (search-forward "--accent-soft" nil t)
                            (search-forward "Local preview</h1>" nil t)
                            (search-forward "<p>A plain paragraph.</p>" nil t) t)))
                 (kill-buffer out)))'
    else
        info "Pandoc unavailable, skipping HTML rendering"
    fi
}

test_visual_enhancements() {
    info "── Visual Enhancements ──"

    # Lin is available
    assert_true "lin-mode is a function" \
        '(fboundp #'"'"'lin-mode)'

    # org-modern is available
    assert_true "org-modern is available" \
        '(fboundp #'"'"'global-org-modern-mode)'

    assert_true "Org displays Workbench heading markers, progress and checkboxes without editing text" \
        '(with-temp-buffer
           (rename-buffer "Workbench Org sample" t)
           (let ((sample "***** Plant fruit [2/4]\n- [X] Order seeds\n- [ ] Choose pots\n"))
             (insert sample)
             (org-mode)
             (font-lock-ensure)
             (and (bound-and-true-p org-modern-mode)
                  (equal (get-text-property 5 (quote display)) "▸")
                  (get-text-property 19 (quote display))
                  (equal (get-text-property 27 (quote display)) "☑")
                  (equal sample (buffer-substring-no-properties (point-min) (point-max))))))'

    assert_true "Lin highlights the current row in Dired and Agenda" \
        '(and (with-temp-buffer (dired-mode default-directory)
                                (bound-and-true-p lin-mode))
              (with-temp-buffer (org-agenda-mode)
                                (bound-and-true-p lin-mode)))'

    # Agenda block separator is configured
    assert_not_nil "agenda block separator configured" \
        '(bound-and-true-p org-agenda-block-separator)'

    # hl-line module is active (Doom :ui hl-line)
    assert_true "global-hl-line-mode active" \
        '(bound-and-true-p global-hl-line-mode)'
}

test_repos_workspace() {
    info "── Repos Workspace ──"

    # SPC w g keybinding exists
    assert_equal "SPC w g → open-repos" \
        '(lookup-key doom-leader-map "wg")' \
        "workbench/open-repos"

    # Function exists and is interactive
    assert_true "workbench/open-repos is a command" \
        '(commandp #'"'"'workbench/open-repos)'

    # Open repos workspace (scanning may take a few seconds)
    local result
    local saved_timeout="$TIMEOUT"
    TIMEOUT=15
    eval_or_fail "open repos workspace" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (condition-case err
          (progn (workbench/open-repos) "ok")
          (error (format "ERROR: %S" err))))' result || { TIMEOUT="$saved_timeout"; return; }
    TIMEOUT="$saved_timeout"

    if [[ "$result" == '"ok"' ]]; then
        pass "repos workspace opens"
    else
        fail "repos workspace opens (got: $result)"
        return
    fi

    assert_true "initial repository scan completes" \
        '(let ((deadline (+ (float-time) 3)))
           (while (and (gethash (quote repos) workbench-async--processes)
                       (< (float-time) deadline))
             (accept-process-output nil 0.05))
           (and (not (gethash (quote repos) workbench-async--processes))
                (not (null workbench-repos--statuses))))'

    # Buffer exists and is in correct mode
    assert_true "repos buffer exists" \
        '(buffer-live-p (get-buffer "*repos*"))'

    assert_equal "repos buffer mode" \
        '(with-current-buffer "*repos*" major-mode)' \
        "workbench-repos-mode"

    assert_equal "repos buffer evil state is normal" \
        '(with-current-buffer "*repos*" evil-state)' \
        "normal"

    # Buffer has content (repos found under ~/code)
    assert_true "repos buffer has content" \
        '(> (with-current-buffer "*repos*" (buffer-size)) 50)'

    # Buffer is read-only
    assert_not_nil "repos buffer is read-only" \
        '(with-current-buffer "*repos*" buffer-read-only)'

    assert_equal "point starts on the fixture checkout" \
        '(with-current-buffer "*repos*" (workbench-repos--path-at-point))' \
        "\"$WORKBENCH_TEST_ROOT\""

    assert_true "Repos filters work from the keyboard and from real Canvas target coordinates" \
        '(with-selected-window (get-buffer-window "*repos*" t)
           (workbench-repos--redraw)
           (let ((checkout (workbench-repos--path-at-point)))
             (unwind-protect
                 (and (progn (call-interactively (key-binding "4"))
                             (eq workbench-repos--current-filter (quote behind)))
                      (progn (call-interactively (key-binding "1"))
                             (equal checkout (workbench-repos--path-at-point)))
                      (or (not (workbench-canvas-available-p))
                          (and (eq (plist-get (cdr workbench-panel--image) :type) (quote canvas))
                               (= 6 (length workbench-panel--hits))
                               (let* ((hit (nth 2 (reverse workbench-panel--hits)))
                                      (unit (/ (nth 1 workbench-panel--layout) 100.0)))
                                 (funcall (workbench-panel--target
                                           (* unit (+ 5 (nth 0 hit))) (* unit (+ 5 (nth 1 hit)))))
                                 (eq workbench-repos--current-filter (quote clean))))))
               (workbench-repos-reset-filters))))'

    assert_true "larger text keeps every Repos row on one line and preserves checkout through view changes" \
        '(with-selected-window (get-buffer-window "*repos*" t)
           (save-window-excursion
             (let ((other (split-window-right 72))
                   (path (workbench-repos--path-at-point))
                   (rows workbench-repos--statuses))
               (set-window-buffer other (get-buffer-create "*scratch*"))
               (unwind-protect
                   (progn
                     (call-interactively (key-binding "+"))
                     (redisplay t)
                     (and (or (not workbench-panel--image)
                              (< (car (image-size workbench-panel--image t)) (window-body-width nil t)))
                          (<= workbench-repos--rendered-width
                              (floor (window-body-width nil t) (window-font-width)))
                          (= 1 (count-screen-lines (line-beginning-position) (line-end-position)))
                          (progn (call-interactively (key-binding (kbd "C-c v")))
                                 (and (not workbench-panel--image)
                                      (equal path (workbench-repos--path-at-point))))
                          (progn (call-interactively (key-binding (kbd "C-c v")))
                                 (and (eq rows workbench-repos--statuses)
                                      (equal path (workbench-repos--path-at-point))))))
                 (call-interactively (key-binding "0"))))))'

    assert_true "empty search explains how to recover and c restores the checkout" \
        '(with-current-buffer "*repos*"
           (setq workbench-repos--current-search "no-such-checkout")
           (workbench-repos--redraw)
           (and (string-match-p "No matches" (buffer-string))
                (eq (key-binding "c") (quote workbench-repos-reset-filters))
                (progn
                  (call-interactively (key-binding "c"))
                  (equal (workbench-repos--path-at-point)
                         (getenv "WORKBENCH_TEST_ROOT")))))'

    assert_true "a narrow split keeps status, sync and row details available" \
        '(with-selected-window (get-buffer-window "*repos*" t)
           (save-window-excursion
             (with-current-buffer "*repos*"
               (let ((other (split-window-right 50))
                     (path (workbench-repos--path-at-point))
                     (deadline (+ (float-time) 2)))
                 (set-window-buffer other (get-buffer-create "*scratch*"))
                 (while (and (not (eq workbench-repos--rendered-width (window-body-width)))
                             (< (float-time) deadline))
                   (redisplay t)
                   (accept-process-output nil 0.05))
                 (and (eq workbench-repos--rendered-width (window-body-width))
                      (string-match-p "Status +Sync" (buffer-string))
                      (not (string-match-p "Last Commit" (buffer-string)))
                      (equal path (workbench-repos--path-at-point))
                      (eq (key-binding "i") (quote workbench-repos-info))
                      (not (null (string-match-p "emacs-workbench"
                                                 (call-interactively (key-binding "i"))))))))))'

    assert_true "the active Repos row stays highlighted after a background redraw" \
        '(with-selected-window (get-buffer-window "*repos*" t)
           (workbench-repos--redraw)
           (and (bound-and-true-p lin-mode) (overlayp hl-line-overlay)
                (eq (overlay-get hl-line-overlay (quote window)) (selected-window))
                (eq (cadr (assq (overlay-get hl-line-overlay (quote face))
                                face-remapping-alist))
                    (quote workbench-selected-row))
                (= (overlay-start hl-line-overlay) (line-beginning-position))
                (> (overlay-end hl-line-overlay) (point))))'

    assert_true "one Repos buffer fits both windows without competing resizes" \
        '(with-selected-window (get-buffer-window "*repos*" t)
           (save-window-excursion
             (let ((other (split-window-right -36)))
               (set-window-buffer other (current-buffer))
               (workbench-repos--redraw)
               (and (= workbench-repos--rendered-width
                       (min (window-body-width other) (window-body-width)))
                    (not (workbench-repos--needs-resize-p other))
                    (not (workbench-repos--needs-resize-p (selected-window)))
                    (with-selected-window other
                      (equal (workbench-repos--path-at-point)
                             (getenv "WORKBENCH_TEST_ROOT")))))))'

    assert_true "Repos expands when the narrow copy switches buffers" \
        '(with-selected-window (get-buffer-window "*repos*" t)
           (save-window-excursion
             (let ((other (split-window-right -36))
                   (deadline (+ (float-time) 2)))
               (set-window-buffer other (current-buffer))
               (workbench-repos--redraw)
               (redisplay t)
               (let ((narrow workbench-repos--rendered-width))
                 (set-window-buffer other (get-buffer-create "*scratch*"))
                 (while (and (= workbench-repos--rendered-width narrow)
                             (< (float-time) deadline))
                   (redisplay t)
                   (accept-process-output nil 0.05))
                 (and (> workbench-repos--rendered-width narrow)
                      (not (workbench-repos--needs-resize-p (selected-window)))
                      (equal (workbench-repos--path-at-point)
                             (getenv "WORKBENCH_TEST_ROOT")))))))'

    assert_true "the selected Repos row opens Magit and restores the same checkout" \
        '(with-selected-window (get-buffer-window "*repos*" t)
           (let ((path (workbench-repos--path-at-point)))
             (call-interactively (key-binding "g"))
             (and (derived-mode-p (quote magit-status-mode))
                  (file-equal-p default-directory path)
                  (progn
                    (workbench/toggle-popup-magit)
                    (equal (workbench-repos--path-at-point) path)))))'

    assert_true "Return opens the selected project and Repos remembers it" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (set-buffer (window-buffer))
           (let ((path (workbench-repos--path-at-point)))
             (call-interactively (key-binding (kbd "RET")))
             (let ((opened (file-equal-p (gethash (+workspace-current-name)
                                                  workbench--workspace-directories) path)))
               (workbench/open-repos)
               (and opened (equal (workbench-repos--path-at-point) path)))))'

    assert_true "SPC p o uses the selected checkout and SPC w d retains both tool panes" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (set-buffer (window-buffer))
           (let ((path (workbench-repos--path-at-point)))
             (unwind-protect
                 (progn
                   (cl-letf (((symbol-function (quote read-directory-name))
                              (lambda (prompt &rest _)
                                (error "Unexpected directory prompt %s in %s via %s"
                                       prompt major-mode (key-binding (kbd "SPC p o"))))))
                     (call-interactively (key-binding (kbd "SPC p o"))))
                   (let ((tree (workbench--treemacs-window)) (agent (workbench--project-ai-window)))
                     (workbench--select-main-window)
                     (find-file (expand-file-name "README.md" path))
                     (call-interactively (key-binding (kbd "SPC w d")))
                     (and (derived-mode-p (quote workbench-project-dashboard-mode))
                          (file-equal-p path workbench--dashboard-directory)
                          (let ((roots (treemacs-workspace->projects (treemacs-current-workspace))))
                            (and (= 1 (length roots)) (file-equal-p path (treemacs-project->path (car roots)))))
                          (file-equal-p path (buffer-local-value (quote default-directory) (window-buffer agent)))
                          (window-live-p tree) (eq tree (workbench--treemacs-window))
                          (window-live-p agent) (eq agent (workbench--project-ai-window)))))
               (workbench/open-repos))))'

    # Filter cycle works
    assert_equal "filter cycles to dirty" \
        '(with-current-buffer "*repos*"
           (setq workbench-repos--current-filter '"'"'all)
           (workbench-repos-cycle-filter)
           (substring-no-properties (symbol-name workbench-repos--current-filter)))' \
        '"dirty"'

    # Sort cycle works (s key not intercepted by evil-snipe)
    assert_equal "sort cycles to status" \
        '(with-current-buffer "*repos*"
           (setq workbench-repos--current-sort '"'"'name)
           (workbench-repos-cycle-sort)
           (substring-no-properties (symbol-name workbench-repos--current-sort)))' \
        '"status"'

    # s key resolves to our sort command, not evil-snipe
    assert_equal "s key bound to cycle-sort not snipe" \
        '(with-current-buffer "*repos*"
           (key-binding "s"))' \
        "workbench-repos-cycle-sort"

    # path-at-point returns a path on data row
    assert_not_nil "path-at-point works on data row" \
        '(with-current-buffer "*repos*"
           (setq workbench-repos--current-filter '"'"'all)
           (workbench-repos--redraw)
           (goto-char (point-min))
           (let ((found nil))
             (while (and (not found) (not (eobp)))
               (when (vtable-current-object)
                 (setq found t))
               (unless found (forward-line 1)))
             (when found (workbench-repos--path-at-point))))'

    assert_equal "pull-selected describes the local comparison and offers a fetch" \
        '(with-current-buffer "*repos*"
           (setq workbench-repos--current-filter (quote clean))
           (workbench-repos--redraw)
           (call-interactively (key-binding "p")))' \
        '"No incoming commits in local tracking data. Press [U] to fetch"'

    assert_true "F queues the filtered view and x cancels pending starts without losing selection" \
        '(with-selected-window (get-buffer-window "*repos*" t)
           (let ((workbench-repos--next-start (+ (float-time) 60))
                 (path (workbench-repos--path-at-point))
                 (deadline (+ (float-time) 4))
                 pending)
             (call-interactively (key-binding "F"))
             (setq pending (and header-line-format
                                (string-match-p "x stop queue" (workbench-repos--progress-line))))
             (call-interactively (key-binding "x"))
             (while (and workbench-repos--fetch-in-progress (< (float-time) deadline))
               (accept-process-output nil 0.05))
             (and pending (not workbench-repos--fetch-in-progress)
                  (string-match-p "fetched 0.*not started.*Stopped" workbench-repos--last-operation)
                  (equal path (workbench-repos--path-at-point)))))'

    git -C "$RUN_DIR/upstream" -c user.name="Workbench Test" -c user.email=test@example.invalid \
        commit --quiet --allow-empty -m "Test incoming update" || die "Cannot advance upstream"

    # Wait for both Git fetches and their asynchronous status refresh.
    local fetch_result
    TIMEOUT=30
    # A Git fetch may succeed even if the child cannot load its collector.
    assert_true "failed status worker preserves the selected repo and shows a retry" \
        '(with-current-buffer "*repos*"
           (let ((doom-user-dir (expand-file-name "missing/" (getenv "XDG_RUNTIME_DIR")))
                 (selected (workbench-repos--path-at-point))
                 (deadline (+ (float-time) 20)))
             (workbench-repos-fetch-all)
             (while (and workbench-repos--fetch-in-progress (< (float-time) deadline))
               (accept-process-output nil 0.05))
             (and (not workbench-repos--fetch-in-progress)
                  (string-match-p "Status refresh failed" (buffer-string))
                  (equal selected (workbench-repos--path-at-point)))))'
    eval_or_fail "fetch all runs" '
      (with-current-buffer "*repos*"
        (condition-case err
          (progn
            (workbench-repos-fetch-all)
            (let ((deadline (+ (float-time) 20)))
              (while (and workbench-repos--fetch-in-progress
                          (< (float-time) deadline))
                (accept-process-output nil 0.05)))
            (if workbench-repos--fetch-in-progress "timed-out" "ok"))
          (error (format "ERROR: %S" err))))' fetch_result || { TIMEOUT=5; return; }
    TIMEOUT=5

    if [[ "$fetch_result" == '"ok"' ]]; then
        pass "fetch all completes without error"
    else
        fail "fetch all (got: $fetch_result)"
    fi

    assert_true "successful status retry clears the warning" \
        '(with-current-buffer "*repos*"
           (not (string-match-p "Status refresh failed" (buffer-string))))'
    assert_true "fetch shows one incoming commit" \
        '(equal (plist-get (car workbench-repos--statuses) :behind) 1)'

    # A different branch can be equally clean and just as far behind.
    local branch
    branch=$(git -C "$WORKBENCH_TEST_ROOT" branch --show-current) || die "Cannot read branch"
    git -C "$WORKBENCH_TEST_ROOT" checkout -qb alternate || die "Cannot create alternate branch"
    git -C "$WORKBENCH_TEST_ROOT" branch --set-upstream-to="origin/$branch" >/dev/null ||
        die "Cannot set alternate upstream"
    assert_true "pull refuses a different branch with the same upstream" \
        '(with-current-buffer "*repos*"
           (condition-case err
               (progn (workbench-repos-pull-selected) nil)
             (user-error (not (null (string-match-p "Checkout changed"
                                                   (error-message-string err)))))))'
    git -C "$WORKBENCH_TEST_ROOT" checkout -q "$branch" || die "Cannot restore fixture branch"

    # Modify the working tree after the scan. The stale clean row must not
    # allow a pull until the local change has been resolved.
    local draft="$WORKBENCH_TEST_ROOT/workbench-test-draft"
    printf 'uncommitted\n' > "$draft" || die "Cannot create draft"
    assert_true "pull refuses a newly dirty checkout" \
        '(with-current-buffer "*repos*"
           (condition-case err
               (progn (workbench-repos-pull-selected) nil)
             (user-error (not (null (string-match-p "dirty" (error-message-string err)))))))'
    mv "$draft" "$RUN_DIR/draft" || die "Cannot set draft aside"
    assert_true "clean pull fast-forwards and refreshes the selected row" \
        '(with-current-buffer "*repos*"
           (workbench-repos-pull-selected)
           (let ((deadline (+ (float-time) 4)))
             (while (and workbench-repos--fetch-in-progress
                         (< (float-time) deadline))
               (accept-process-output nil 0.05)))
           (let ((row (vtable-current-object)))
             (and (equal (plist-get row :path) (getenv "WORKBENCH_TEST_ROOT"))
                  (equal (plist-get row :behind) 0)
                  (equal (plist-get row :last-msg) "Test incoming update"))))'

    assert_true "pull flags stale project data until R displays the incoming commit" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (unwind-protect
               (progn
                 (+workspace-switch "dashboard-test")
                 (switch-to-buffer (get-buffer "*workbench:dashboard-test*"))
                 (and (derived-mode-p (quote workbench-project-dashboard-mode))
                      (stringp header-line-format)
                      (string-search "Press [R]" header-line-format)
                      (progn (call-interactively (key-binding "R"))
                             (let ((deadline (+ (float-time) 10)))
                               (while (and (gethash workbench--dashboard-directory workbench--dashboard-pending)
                                           (< (float-time) deadline))
                                 (accept-process-output nil 0.05)))
                             (not (and (stringp header-line-format)
                                       (string-search "Press [R]" header-line-format))))
                      (string-search "Test incoming update" (buffer-string)) t))
             (workbench/open-repos)))'

    assert_true "empty scan clears cached repos and renders the empty state" \
        '(let ((root (make-temp-file "workbench-empty-repos-" t)))
           (unwind-protect
               (progn
                 (let ((workbench-repos-roots (list root)))
                   (workbench-repos-refresh))
                 (let ((deadline (+ (float-time) 3)))
                   (while (and (gethash (quote repos) workbench-async--processes)
                               (< (float-time) deadline))
                     (accept-process-output nil 0.05)))
                 (and (null workbench-repos--statuses)
                      (with-current-buffer "*repos*"
                        (not (null (string-match-p "No repos found" (buffer-string)))))))
             (delete-directory root)))'
}

test_files_frames() {
    info "── Files Across Frames ──"

    if ! timeout "$TIMEOUT" emacsclient --socket-name "$SOCKET" -c -n \
            -F '((name . "Files test frame"))' > "$RUN_DIR/second-frame.log" 2>&1; then
        fail "open second frame ($(cat "$RUN_DIR/second-frame.log"))"
        return
    fi

    assert_equal "Files restores a different directory and file in each frame" \
        '(let* ((frame-b (seq-find (lambda (frame)
                                    (equal (frame-parameter frame (quote name)) "Files test frame"))
                                  (frame-list)))
                (frame-a (seq-find (lambda (frame)
                                    (and (display-graphic-p frame) (not (eq frame frame-b))))
                                  (frame-list)))
                (root (make-temp-file (expand-file-name "files-frames-" (getenv "XDG_RUNTIME_DIR")) t))
                (dir-a (expand-file-name "a/" root))
                (dir-b (expand-file-name "b/" root))
                (file-a (expand-file-name "selected-a.txt" dir-a))
                (file-b (expand-file-name "selected-b.txt" dir-b)))
           (cl-labels ((remember (frame home directory file)
                         (with-selected-frame frame
                           (+workspace-switch home t)
                           (+workspace-switch "files")
                           (workbench/open-files-full-frame directory file)
                           (workbench--files-track-point-now)
                           (+workspace-switch home)))
                       (restored-p (frame directory file)
                         (let ((window (frame-selected-window frame)))
                           (with-current-buffer (window-buffer window)
                             (and (derived-mode-p (quote dired-mode))
                                  (equal default-directory directory)
                                  (save-excursion
                                    (goto-char (window-point window))
                                    (equal (dired-get-filename nil t) file))))))
                       (restore (frame home directory file)
                         (with-selected-frame frame (+workspace-switch "files"))
                         (let ((deadline (+ (float-time) 1.25))
                               restored)
                           (while (and (not (setq restored (restored-p frame directory file)))
                                       (< (float-time) deadline))
                             (accept-process-output nil 0.05))
                           ;; Redisplay can call the window hook with a different
                           ;; client selected. Keep the original listing and frame.
                           (when restored
                             (let ((window (frame-selected-window frame)))
                               (with-selected-frame (if (eq frame frame-a) frame-b frame-a)
                                 (with-current-buffer (window-buffer window)
                                   (dirvish-winbuf-change-h window)))
                               (setq restored (and (frame-live-p frame)
                                                   (restored-p frame directory file)))))
                           (with-selected-frame frame (+workspace-switch home))
                           restored)))
             (dolist (entry (list (cons dir-a file-a) (cons dir-b file-b)))
               (make-directory (car entry))
               (write-region "selected" nil (cdr entry) nil (quote silent))
               (write-region "other" nil (expand-file-name "other.txt" (car entry))
                             nil (quote silent)))
             (remember frame-a "files-frame-a" dir-a file-a)
             (remember frame-b "files-frame-b" dir-b file-b)
             (list (restore frame-a "files-frame-a" dir-a file-a)
                   (restore frame-b "files-frame-b" dir-b file-b))))' \
        "(t t)"

    assert_equal "Files reopens at the closest parent when a remembered folder is removed" \
        '(let* ((frame (seq-find (lambda (f) (equal (frame-parameter f (quote name))
                                                      "Files test frame"))
                                 (frame-list)))
                (root (make-temp-file (expand-file-name "files-parent-" (getenv "XDG_RUNTIME_DIR")) t))
                (moved (expand-file-name "moved/nested/" root))
                (deadline (+ (float-time) 1.5))
                restored)
           (with-selected-frame frame
             (set-frame-parameter frame (quote workbench-files-position)
                                  (cons moved (expand-file-name "file.txt" moved)))
             (+workspace-switch "files")
             (while (and (not restored) (< (float-time) deadline))
               (accept-process-output nil 0.05)
               (with-current-buffer (window-buffer (frame-selected-window frame))
                 (setq restored (and (derived-mode-p (quote dired-mode))
                                     (file-equal-p default-directory root)))))
             (+workspace-switch "files-frame-b"))
           restored)' \
        "t"

    assert_equal "two clients in the same workspace restore their own popup layouts" \
        '(let ((frames (seq-filter (function display-graphic-p) (frame-list))))
           (cl-labels ((prepare (frame label)
                         (with-selected-frame frame
                           (+workspace-switch "shared-project" t)
                           (delete-other-windows)
                           (switch-to-buffer (get-buffer-create label))
                           (set-window-buffer (split-window-below)
                                              (get-buffer-create (concat label "-other")))))
                       (toggle (frame)
                         (with-selected-frame frame
                           (with-current-buffer (window-buffer)
                             (workbench/toggle-popup-terminal))
                           (and (one-window-p t)
                                (with-current-buffer (window-buffer)
                                  (not (null (derived-mode-p (quote vterm-mode))))))))
                       (restored (frame label)
                         (with-selected-frame frame
                           (and (= (length (window-list nil (quote no-minibuf))) 2)
                                (get-buffer-window label frame)
                                (get-buffer-window (concat label "-other") frame) t))))
             (let ((a (car frames)) (b (cadr frames)))
               (prepare a "editor A")
               (prepare b "editor B")
               (let ((opened-a (toggle a))
                     (opened-b (toggle b)))
                 (toggle a)
                 (toggle b)
                 (list opened-a opened-b (restored a "editor A") (restored b "editor B"))))))' \
        "(t t t t)"

    assert_true "two clients can inspect different snapshots without replacing one another" \
        '(let* ((frames (seq-filter (function display-graphic-p) (frame-list)))
                (root (getenv "WORKBENCH_TEST_ROOT"))
                (a (car frames)) (b (cadr frames)) first second)
           (cl-labels ((preview (frame path)
                         (with-selected-frame frame
                           (find-file (expand-file-name path root))
                           (workbench/preview-ai-context)
                           (window-buffer)))
                       (has-file (buffer path)
                         (with-current-buffer buffer
                           (equal path (plist-get (plist-get workbench-context--preview-data :editor)
                                                  :path)))))
             (unwind-protect
                 (progn
                   (setq first (preview a "doom/config.el")
                         second (preview b "README.md"))
                   (and (not workbench-context--share)
                        (not (eq first second))
                        (has-file first "doom/config.el")
                        (has-file second "README.md")))
               (dolist (buffer (list first second))
                 (when (buffer-live-p buffer) (kill-buffer buffer))))))'

    assert_true "Trace in one client cannot replace or cancel the other client view" \
        '(let* ((frames (seq-filter (function display-graphic-p) (frame-list)))
                (root (getenv "WORKBENCH_TEST_ROOT"))
                (workbench-trace-program (getenv "WORKBENCH_TEST_LAUNCHER"))
                (a (car frames)) (b (cadr frames)) first second)
           (cl-labels ((trace-in (frame name)
                         (with-selected-frame frame
                           (find-file (expand-file-name "doom/modules/tools/editor-context.el" root))
                           (goto-char 1)
                           (search-forward (concat "(defun " name))
                           (workbench/trace)
                           (current-buffer))))
             (unwind-protect
                 (progn
                   (setq first (trace-in a "workbench-context--selection")
                         second (trace-in b "workbench-context--range"))
                   (and (not (eq first second))
                        (eq first (workbench-trace--buffer a))
                        (eq second (workbench-trace--buffer b))
                        (with-selected-frame a
                          (select-window (get-buffer-window first a))
                          (workbench/trace-quit)
                          (not (buffer-live-p first)))
                        (eq second (workbench-trace--buffer b))
                        (get-buffer-window second b)
                        (equal (buffer-local-value (quote workbench-trace--target) second)
                               "workbench-context--range")))
               (dolist (buffer (list first second))
                 (when (buffer-live-p buffer) (kill-buffer buffer))))))'

    assert_true "only the sharing frame may supply context in a shared workspace" \
        '(let* ((b (seq-find (lambda (frame)
                               (equal (frame-parameter frame (quote name)) "Files test frame"))
                             (frame-list)))
                (a (seq-find (lambda (frame) (and (display-graphic-p frame) (not (eq frame b))))
                             (frame-list)))
                (root (getenv "WORKBENCH_TEST_ROOT")))
           (and a b
                (with-selected-frame b
                  (find-file (expand-file-name "README.md" root))
                  (workbench/toggle-ai-context)
                  (stringp (workbench-context-query workbench/profile)))
                (with-selected-frame a
                  (find-file (expand-file-name "doom/config.el" root))
                  (and (eq (+workspace-current)
                           (workbench-context--scope-workspace workbench-context--share))
                       (eq (workbench-context-query workbench/profile) (quote paused))
                       (string-match-p "AI paused" (format-mode-line mode-line-format)) t))))'

    assert_true "Repos expands after the narrower client closes" \
        '(let* ((b (seq-find (lambda (frame)
                               (equal (frame-parameter frame (quote name)) "Files test frame"))
                             (frame-list)))
                (a (seq-find (lambda (frame) (and (display-graphic-p frame) (not (eq frame b))))
                             (frame-list))))
           (and a b
                (progn
                  (with-selected-frame a
                    (delete-other-windows)
                    (switch-to-buffer "*repos*"))
                  (with-selected-frame b
                    (delete-other-windows)
                    (set-window-buffer (split-window-right -36) (get-buffer "*repos*")))
                  (with-selected-window (frame-selected-window a)
                    (workbench-repos--redraw)
                    (let ((narrow workbench-repos--rendered-width)
                          (deadline (+ (float-time) 2)))
                      (delete-frame b)
                      (while (and (= narrow workbench-repos--rendered-width)
                                  (< (float-time) deadline))
                        (redisplay t)
                        (accept-process-output nil 0.05))
                      (and (> workbench-repos--rendered-width narrow)
                           (not (workbench-repos--needs-resize-p (selected-window)))
                           (equal (workbench-repos--path-at-point)
                                  (getenv "WORKBENCH_TEST_ROOT"))))))))'

    assert_equal "closing the owning frame revokes sharing" \
        '(workbench-context-query workbench/profile)' "disabled"
}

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
    all|files-frames|knot|knot-text|knot-mouse|knot-bench) ;;
    delivery|delivery-demo)
        [[ "$PROFILE" = work ]] || die "Delivery requires the work profile"
        if [[ "$SUITE" = delivery-demo ]]; then
            DEMO=true
            SUITE=delivery
        fi
        ;;
    *) die "Expected all, files-frames, delivery, delivery-demo, knot, knot-text, knot-mouse or knot-bench suite, got $SUITE" ;;
esac

prepare_environment
if [[ "$SUITE" == knot* ]]; then
    [[ ("$PROFILE" == personal || "$SUITE" == knot) &&
        ${WORKBENCH_KNOT_PYTHON:-} == /* && -x $WORKBENCH_KNOT_PYTHON ]] ||
        die "Set WORKBENCH_KNOT_PYTHON to an absolute KNOT Python executable. Use personal for text, mouse or benchmarks"
    mkdir -p "$HOME/.config/tools"
    cp "$REPO_ROOT/tools/"knot_{bridge.py,questions.cjs,motion.cjs} "$HOME/.config/tools/" || die "Cannot stage bridge"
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
        command -v script >/dev/null || die "knot-text requires util-linux script"
        # Let the child shell expand the exported, quoted driver path.
        # shellcheck disable=SC2016
        TERM=xterm-256color timeout 90 script -eqc \
            'stty rows 36 cols 120; exec emacs -nw -l "$WORKBENCH_KNOT_DRIVER"' /dev/null >/dev/null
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

# Use a fresh daemon for the two-client test so it starts with its own layouts.
if [[ "$DEMO" = true ]]; then
    [[ "$FAILED" -eq 0 ]] || die "Could not prepare the synthetic plan"
    info "Synthetic team only. Close the temporary frame to discard this demo."
    info "j/k move, Tab expands Stories, p opens People, ? lists keys."
    wait "$CLIENT_PID"
    exit "$?"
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
    test_files_workspace
    test_popup_terminal
    test_popup_magit
    test_full_layout
    test_project_dashboard
    test_visual_enhancements
    test_markdown_preview
    test_repos_workspace
    test_slides
fi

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
