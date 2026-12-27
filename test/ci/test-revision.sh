#!/usr/bin/env bash
# A gate for one event must not run a different checkout, even accidentally.
set -euo pipefail
verify=$(dirname "$0")/revision.sh
tree=$(mktemp -d)
trap 'rm -rf -- "$tree"' EXIT
git init -q "$tree"
mkdir -p "$tree/doom/modules" "$tree/test"
echo '*.elc' > "$tree/.gitignore"
echo '(ignore)' > "$tree/doom/modules/example.el"
git -C "$tree" add .
git -C "$tree" -c user.name=Fixture -c user.email=fixture@example.invalid \
    commit --no-gpg-sign -qm initial
sha=$(git -C "$tree" rev-parse HEAD)
bash "$verify" "$tree" "$sha"
reject() {
    if bash "$verify" "$tree" "$1" >/dev/null 2>&1; then
        echo "Accepted $2" >&2
        exit 1
    fi
}
reject 0000000000000000000000000000000000000000 "a different commit"
touch "$tree/doom/modules/example.elc"
reject "$sha" "ignored compiled Lisp"
mv "$tree/doom/modules/example.elc" "$tree/test/extra.el"
reject "$sha" "an untracked test"
mv "$tree/test/extra.el" "$tree/doom/modules/example.el"
reject "$sha" "modified source"
git -C "$tree" add .
reject "$sha" "staged source"
