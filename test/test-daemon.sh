#!/usr/bin/env bash
# Exercise the launcher against an isolated, unconfigured Emacs server.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
root=$(mktemp -d "${TMPDIR:-/tmp}/wb-launch.XXXXXXXX")
pid=
cleanup_launcher() {
    if [[ -n "$pid" ]]; then
        kill -CONT "$pid" 2>/dev/null || true
        kill -KILL "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
    fi
    rm -rf -- "$root"
}
trap cleanup_launcher EXIT
export HOME="$root" XDG_RUNTIME_DIR="$root"
unset ALTERNATE_EDITOR EMACS_SERVER_FILE
export TEST_SOCKET="$root/socket"
export TEST_CLIENT
TEST_CLIENT=$(command -v emacsclient)
mkdir "$root/bin"
cp "$repo/bin/workbench" "$root/bin/"
# Redirect every request to this test's absolute socket. Fail if a stop or
# restart attempt would attach a frame or launch a replacement process.
cat > "$root/bin/emacsclient" <<'CLIENT'
#!/usr/bin/env bash
set -eu
[[ $1 == --socket-name && $2 == workbench-personal ]] || exit 2
shift 2
if [[ $1 == --alternate-editor ]]; then
    touch "$HOME/unexpected-attach"
    exit 2
fi
exec "$TEST_CLIENT" --socket-name "$TEST_SOCKET" "$@"
CLIENT
chmod +x "$root/bin/emacsclient"
export PATH="$root/bin:$PATH"

request() {
    "$TEST_CLIENT" --socket-name "$TEST_SOCKET" --timeout=2 --eval "$1"
}
expect_refusal() {
    if "$root/bin/workbench" restart personal >"$root/reply" 2>&1 ||
        [[ -f "$root/unexpected-attach" ]] || ! grep -q "$1" "$root/reply"; then
        cat "$root/reply" >&2
        exit 1
    fi
    kill -0 "$pid"
}

start_server() {
    emacs -Q --fg-daemon="$TEST_SOCKET" >"$root/server.log" 2>&1 &
    pid=$!
    local deadline=$((SECONDS + 15))
    until [[ -S "$TEST_SOCKET" ]] && request t >/dev/null 2>&1; do
        if (( SECONDS > deadline )) || ! kill -0 "$pid" 2>/dev/null; then
            cat "$root/server.log" >&2
            exit 1
        fi
        sleep 0.1
    done
}

"$root/bin/workbench" stop personal
start_server

request '(with-current-buffer (get-buffer-create "draft")
           (setq buffer-file-name (expand-file-name "~/draft.txt"))
           (insert "keep this draft"))' >/dev/null
expect_refusal "unsaved buffers"
kill -STOP "$pid"
expect_refusal "timed out"
kill -CONT "$pid"
# Allow the server to drain the connection abandoned by the timed-out client.
deadline=$((SECONDS + 10))
until request t >/dev/null 2>&1; do
    if (( SECONDS > deadline )) || ! kill -0 "$pid" 2>/dev/null; then
        cat "$root/server.log" >&2
        exit 1
    fi
done
[[ $(request '(with-current-buffer "draft" (buffer-string))') == '"keep this draft"' ]]
request '(with-current-buffer "draft" (set-buffer-modified-p nil))' >/dev/null
"$root/bin/workbench" stop personal
deadline=$((SECONDS + 10))
while kill -0 "$pid" 2>/dev/null; do
    if (( SECONDS > deadline )); then
        cat "$root/server.log" >&2
        exit 1
    fi
    sleep 0.1
done
wait "$pid"
pid=

# The server disconnects clients before the last hooks have finished.
# A second shutdown signal can re-enter the hook and interrupt the first run.
# shellcheck source=test/behaviour/harness.sh
source "$repo/test/behaviour/harness.sh"
export PATH="${TEST_CLIENT%/*}:$PATH"
start_server
request '(add-hook (quote kill-emacs-hook)
            (lambda ()
              (write-region "begin\n" nil "~/exit-log" t 0)
              (sleep-for 0.25)
              (write-region "end\n" nil "~/exit-log" t 0)) 99)' >/dev/null
DAEMON_PID=$pid
CLIENT_PID=
SOCKET=$TEST_SOCKET
result=0
stop_test_daemon || result=$?
pid=
if [[ $result != 0 || $(<"$root/exit-log") != $'begin\nend' ]]; then
    echo "Expected one complete shutdown hook and a normal exit, got $result" >&2
    cat "$root/exit-log" >&2
    exit 1
fi
printf 'Real daemon lifecycle checks passed\n'
