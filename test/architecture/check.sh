#!/usr/bin/env bash
# No Doom startup or user profiles. Compile into the unit harness's disposable
# Emacs directory, in a new process per source so a sibling cannot mask defects.
set -euo pipefail
cd "$(dirname "$0")/../.."
inventory=$(mktemp -d)
trap 'rm -rf "$inventory"' EXIT
python3 -I test/architecture/map.py "$inventory"
python3 -I test/architecture/boundaries.py "$inventory"
python3 -I test/architecture/test_checks.py

modules=(doom/modules/*/*.el)
for module in "${modules[@]}"; do
    "${EMACS:-emacs}" -Q --batch -L test -l test/architecture/compile-one.el "$module"
done
echo "PASS  ${#modules[@]} modules compiled separately with warnings treated as errors"
