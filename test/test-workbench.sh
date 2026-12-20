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
    t) test -f "$WORKBENCH_TEST_DIR/running" ;;
    -c) touch "$WORKBENCH_TEST_DIR/attached" ;;
    *)
        case "$WORKBENCH_TEST_REPLY" in
            clean)
                rm "$WORKBENCH_TEST_DIR/running"
                printf 'stopping\n'
                ;;
            busy) printf 'stopping\n' ;;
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
    rm -f "$fixture_dir/attached" "$fixture_dir/running"
    if [[ "$reply" != absent ]]; then
        touch "$fixture_dir/running"
    fi
    WORKBENCH_TEST_REPLY="$reply" "$fixture_dir/bin/workbench" "$command_name" personal \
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

for command_name in stop restart; do
    check_lifecycle "$command_name" absent 0 ''
    check_lifecycle "$command_name" clean 0 ''
    check_lifecycle "$command_name" busy 1 'did not stop within 5s'
    check_lifecycle "$command_name" unsaved 1 'unsaved buffers'
    check_lifecycle "$command_name" failed 1 'shutdown'
done
printf 'Workbench launcher lifecycle checks passed\n'
