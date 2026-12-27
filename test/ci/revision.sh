#!/usr/bin/env bash
# Test the pinned objects in place. A dirty tree must never be "fixed" by CI.
set -euo pipefail
cd "$1"
expected=$2
actual=$(git rev-parse --verify HEAD)
if [[ ! "$expected" =~ ^[0-9a-f]{40}$ || "$actual" != "$expected" ]]; then
    echo "Expected revision $expected, checked out $actual" >&2
    exit 1
fi
status=$(git status --porcelain --untracked-files=normal)
if [[ -n "$status" ]]; then
    echo "Use an unmodified checkout of $expected" >&2
    exit 1
fi
if [[ -d doom/modules ]]; then
    compiled=$(find doom test -type f \( -name '*.elc' -o -name '*.eln' \) -print -quit)
    if [[ -n "$compiled" ]]; then
        echo 'Compiled Lisp in the checkout can mask reviewed source' >&2
        exit 1
    fi
fi
echo "Verified revision $actual"
