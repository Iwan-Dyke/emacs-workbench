#!/usr/bin/env bash
# Same entry point locally and in Actions. Prepare pinned dependencies first.
set -euo pipefail
cd "$(dirname "$0")/../.."
revision=$(git rev-parse --verify HEAD)
revision=${GITHUB_SHA:-$revision}
knot=${WORKBENCH_KNOT_CHECKOUT:?Set the absolute path of the pinned KNOT checkout}
[[ "$knot" = /* ]] || { echo 'KNOT checkout must be absolute' >&2; exit 1; }
knot_revision=$(cat test/knot/revision)
verify() {
    bash test/ci/revision.sh . "$revision"
    bash test/ci/revision.sh "$knot" "$knot_revision"
}
verify

# No user profiles, host Git configuration or network repositories in tests.
home=$(mktemp -d)
trap 'rm -rf -- "$home"' EXIT
export HOME="$home" XDG_CONFIG_HOME="$home/config" XDG_CACHE_HOME="$home/cache"
export XDG_STATE_HOME="$home/state" XDG_DATA_HOME="$home/data"
export GIT_ALLOW_PROTOCOL=file GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
export WORKBENCH_KNOT_PYTHON="$knot/.venv/bin/python"
export KNOT_CONFIG="$home/unused.json" KNOT_DATA_ROOT="$home/unused"
export TZ=UTC LANG=C.UTF-8 LC_ALL=C.UTF-8
unset JIRA_CONFIG_FILE JIRA_API_TOKEN JIRA_AUTH_TYPE JIRA_SERVER JIRA_LOGIN JIRA_INSTALLATION
unset EMACS_SERVER_FILE ALTERNATE_EDITOR WORKBENCH_PROFILE

shellcheck --version
just check-shell
bash test/ci/test-revision.sh
git ls-files -z -- '*.py' '*.mjs' '*.cjs' '*.js' |
    while IFS= read -r -d '' file; do
        case "$file" in
            *.py) python3 -I -c 'import sys; compile(open(sys.argv[1], "rb").read(), sys.argv[1], "exec")' "$file" ;;
            *) node --check "$file" ;;
        esac
    done
just test
just test-isolated
just test-architecture
just test-daemon
just test-mcp
just test-delivery-cli
just test-knot
just test-trace
just test-data-flow
verify
