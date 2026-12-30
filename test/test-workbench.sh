#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
fixture_dir=$(mktemp -d)
trap 'rm -rf -- "$fixture_dir"' EXIT
export WORKBENCH_TEST_DIR="$fixture_dir"
export PATH="$fixture_dir/bin:$PATH"
mkdir "$fixture_dir/bin"
cp "$repo_root/bin/workbench" "$fixture_dir/bin/workbench"

cat > "$fixture_dir/bin/emacsclient" <<'STUB'
#!/usr/bin/env bash
for last_arg do :; done
case "$last_arg" in
    t)
        [[ "$*" == *"--timeout="* && -z ${ALTERNATE_EDITOR+x} ]] || exit 2
        case "$WORKBENCH_TEST_REPLY" in
            timeout) echo 'Server not responding; timed out after 2 seconds' >&2; exit 1 ;;
            denied) echo 'Invalid permissions on parent directory of socket' >&2; exit 1 ;;
            unexpected) echo 'wrong reply'; exit 0 ;;
            stuck)
                if [[ -f "$WORKBENCH_TEST_DIR/stopping" ]]; then
                    echo 'Server not responding; timed out after 2 seconds' >&2
                    exit 1
                fi
                ;;
        esac
        if [[ -f "$WORKBENCH_TEST_DIR/running" ]]; then
            printf 't\n'
        else
            echo "emacsclient: can't find socket; have you started the server?" >&2
            exit 1
        fi
        ;;
    -c | -t)
        [[ $1 == --socket-name && $2 == "workbench-$WORKBENCH_PROFILE" ]] || exit 2
        [[ $3 == --alternate-editor && -z $4 ]] || exit 2
        if [[ $last_arg == -t ]]; then
            [[ $# == 7 && $5 == -F && $6 == '((workbench-tty . t))' ]] || exit 2
        fi
        printf '%s\n' "$last_arg" > "$WORKBENCH_TEST_DIR/frame"
        printf '%s\n' "$WORKBENCH_PROFILE" > "$WORKBENCH_TEST_DIR/attached"
        env > "$WORKBENCH_TEST_DIR/daemon-env"
        ;;
    *)
        case "$WORKBENCH_TEST_REPLY" in
            clean)
                rm "$WORKBENCH_TEST_DIR/running"
                printf 'stopping\n'
                ;;
            busy) printf 'stopping\n' ;;
            stuck) touch "$WORKBENCH_TEST_DIR/stopping"; printf 'stopping\n' ;;
            unsaved) printf 'unsaved-buffers\n' ;;
            failed) exit 1 ;;
        esac
        ;;
esac
STUB

printf '#!/bin/sh\nexit 0\n' > "$fixture_dir/bin/sleep"
chmod +x "$fixture_dir/bin/emacsclient" "$fixture_dir/bin/sleep"

check_lifecycle() {
    local command_name=$1 reply=$2 expected_status=$3 expected_message=$4
    local status=0
    rm -f "$fixture_dir/attached" "$fixture_dir/running" "$fixture_dir/stopping"
    if [[ "$reply" != absent ]]; then
        touch "$fixture_dir/running"
    fi
    ALTERNATE_EDITOR=unexpected WORKBENCH_TEST_REPLY="$reply" "$fixture_dir/bin/workbench" "$command_name" personal \
        > "$fixture_dir/output" 2>&1 || status=$?
    if [[ "$status" != "$expected_status" ||
          ( "$expected_status" != 0 && -e "$fixture_dir/attached" ) ||
          ( "$expected_status" = 0 && "$command_name" = restart && ! -e "$fixture_dir/attached" ) ||
          "$(<"$fixture_dir/output")" != *"$expected_message"* ]]; then
        printf 'Unexpected result for %s (%s), exit %s\n' "$command_name" "$reply" "$status" >&2
        cat "$fixture_dir/output" >&2
        return 1
    fi
}

# A misspelt profile must not silently restart a different daemon.
if WORKBENCH_TEST_REPLY=clean "$fixture_dir/bin/workbench" restart personal extra \
        > "$fixture_dir/output" 2>&1; then exit 1; fi
grep -q usage "$fixture_dir/output"
[[ ! -e "$fixture_dir/attached" ]]

if command -v just >/dev/null; then
    cp "$repo_root/justfile" "$fixture_dir/justfile"
    if WORKBENCH_TEST_REPLY=clean just --justfile "$fixture_dir/justfile" workbench 'work team' \
            > "$fixture_dir/output" 2>&1; then exit 1; fi
    grep -q 'unknown profile: work team' "$fixture_dir/output"
    [[ ! -e "$fixture_dir/attached" ]]
fi

for profile in personal work; do
    "$fixture_dir/bin/workbench" start "$profile"
    [[ $(<"$fixture_dir/attached") == "$profile" ]]
    "$fixture_dir/bin/workbench" "$profile"
    [[ $(<"$fixture_dir/attached") == "$profile" ]]
    [[ $(<"$fixture_dir/frame") == -c ]]
    "$fixture_dir/bin/workbench" terminal "$profile"
    [[ $(<"$fixture_dir/attached") == "$profile" && $(<"$fixture_dir/frame") == -t ]]
done
"$fixture_dir/bin/workbench" terminal
[[ $(<"$fixture_dir/attached") == personal && $(<"$fixture_dir/frame") == -t ]]
"$fixture_dir/bin/workbench" start
[[ $(<"$fixture_dir/attached") == personal ]]

# A daemon started from a Kiro session must not inherit its stale environment.
KIRO_SESSION_ID=stale CLOUD_CONFIG_ENDPOINT=stale PATH="$PATH" "$fixture_dir/bin/workbench" start personal
if grep -q -E '^(KIRO_|CLOUD_CONFIG_ENDPOINT=)' "$fixture_dir/daemon-env"; then
    printf 'Daemon inherited Kiro environment\n' >&2
    exit 1
fi

for command_name in stop restart; do
    check_lifecycle "$command_name" absent 0 ''
    check_lifecycle "$command_name" clean 0 ''
    check_lifecycle "$command_name" busy 1 'did not stop within 5s'
    check_lifecycle "$command_name" unsaved 1 'unsaved buffers'
    check_lifecycle "$command_name" failed 1 'shutdown'
    check_lifecycle "$command_name" timeout 1 'timed out'
    check_lifecycle "$command_name" stuck 1 'timed out'
    check_lifecycle "$command_name" denied 1 'cannot verify'
    check_lifecycle "$command_name" unexpected 1 'cannot verify'
done
printf 'Workbench launcher lifecycle checks passed\n'

# The optional trace commands must never fall through to an editor, source
# workbench.local or install packages when the dependency tree is absent.
printf 'exit 75\n' > "$fixture_dir/bin/workbench.local"
chmod 600 "$fixture_dir/bin/workbench.local"
cat > "$fixture_dir/bin/node" <<'STUB'
#!/bin/sh
exit "${STUB_NODE_EXIT:-0}"
STUB
cat > "$fixture_dir/bin/npm" <<'STUB'
#!/bin/sh
set -eu
echo "$1" >> "$WORKBENCH_TEST_DIR/npm-ran"
test "$PWD" = "$WORKBENCH_TEST_DIR/tools/chiasmus/.setup-trace"
test -f package-lock.json
case "$1" in
  ci) case " $* " in *" --ignore-scripts "*) mkdir node_modules ;; *) exit 2 ;; esac ;;
  rebuild) test "$2" = tree-sitter-elisp
           test -z "${STUB_BUILD_FAIL:-}"
           touch node_modules/new ;;
  *) exit 2 ;;
esac
STUB
chmod +x "$fixture_dir/bin/"{node,npm}
for command_name in trace chiasmus; do
    status=0
    "$fixture_dir/bin/workbench" "$command_name" > "$fixture_dir/output" 2>&1 || status=$?
    [[ $status == 66 && ! -e "$fixture_dir/npm-ran" ]]
    grep -q 'just setup-trace' "$fixture_dir/output"
done
status=0
STUB_NODE_EXIT=1 "$fixture_dir/bin/workbench" trace --explore > "$fixture_dir/output" 2>&1 || status=$?
[[ $status == 65 && ! -e "$fixture_dir/npm-ran" ]]
grep -q 'Node.js 22' "$fixture_dir/output"

# Explicit setup runs in the launcher checkout, never in the selected project.
tool="$fixture_dir/tools/chiasmus"
mkdir -p "$tool/node_modules" "$fixture_dir/other project"
cp "$repo_root/tools/chiasmus/"{setup.py,package.json,package-lock.json,register.mjs,dispatch.mjs} "$tool/"
touch "$tool/node_modules/old"
(
    cd "$fixture_dir/other project"
    # Recreate shutdown between moving the old modules and publishing the new ones.
    mkdir "$tool/.setup-trace"
    touch "$tool/.setup-trace/.workbench"
    mv "$tool/node_modules" "$tool/.setup-trace/previous"
    status=0
    STUB_BUILD_FAIL=1 "$fixture_dir/bin/workbench" setup-trace || status=$?
    [[ $status == 78 && -f $tool/node_modules/old && ! -e $tool/.setup-trace ]]
    "$fixture_dir/bin/workbench" setup-trace
    [[ -f $tool/node_modules/new && ! -e $tool/node_modules/old && ! -e node_modules ]]
)
[[ ! -e $tool/.setup-trace ]]
printf 'Chiasmus setup and recovery checks passed\n'
