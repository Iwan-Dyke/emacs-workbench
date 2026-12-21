#!/usr/bin/env bash
set -euo pipefail

if [[ $(uname -s) != Linux ]]; then
    printf 'Skipping Linux/WSL-only Emacs upgrade checks on %s\n' "$(uname -s)"
    exit 0
fi

repo_root=$(cd "$(dirname "$0")/.." && pwd)
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
user_dir="$fixture/user"
bin="$user_dir/.local/bin"
opt="$user_dir/.local/opt"
mkdir -p "$bin" "$fixture/tools" "$user_dir/.emacs.d/bin"
for version in 31.1 32.0.50; do
    mkdir -p "$opt/emacs-$version/bin" "$user_dir/.emacs.d/.local/straight/build-$version/vterm"
    printf '#!/bin/sh\ncase "$*" in *"princ emacs-version"*) echo "%s";; esac\n' "$version" > "$opt/emacs-$version/bin/emacs"
    cp "$opt/emacs-$version/bin/emacs" "$opt/emacs-$version/bin/emacsclient"
    chmod +x "$opt/emacs-$version/bin/"*
    touch "$user_dir/.emacs.d/.local/straight/build-$version/vterm/vterm-module.so"
done
for cmd in emacs emacsclient; do ln -s "$opt/emacs-31.1/bin/$cmd" "$bin/$cmd"; done
cat > "$user_dir/.emacs.d/bin/doom" <<'SH'
#!/bin/sh
case "$EMACS" in
    */emacs-32.0.50/*) exit "${TEST_SYNC_STATUS:-0}" ;;
esac
SH
cat > "$fixture/tools/just" <<'SH'
#!/bin/sh
test "$1" = test-all || exit 2
exit "${TEST_SUITE_STATUS:-0}"
SH
chmod +x "$user_dir/.emacs.d/bin/doom" "$fixture/tools/just"

upgrade() {
    env -u EMACSDIR -u DOOMDIR -u DOOMLOCALDIR HOME="$user_dir" XDG_CONFIG_HOME="$user_dir/.config" PATH="$bin:$fixture/tools:$PATH" \
        "$repo_root/bin/upgrade-emacs" "$opt/emacs-$1"
}

assert_active() {
    for cmd in emacs emacsclient; do
        [[ $(readlink -f "$bin/$cmd") == "$opt/emacs-$1/bin/$cmd" ]]
    done
}

# The active emacs may still match even if only the client link was lost.
# A PATH fallback must not mask a missing local launcher.
mv "$bin/emacsclient" "$fixture/old-client"
PATH="$opt/emacs-31.1/bin:$PATH" upgrade 31.1
assert_active 31.1

if TEST_SUITE_STATUS=1 upgrade 32.0.50 > "$fixture/log" 2>&1; then exit 1; fi
assert_active 31.1
if TEST_SYNC_STATUS=1 upgrade 32.0.50 > "$fixture/log" 2>&1; then exit 1; fi
grep -q 'Resyncing Doom' "$fixture/log"
assert_active 31.1
upgrade 32.0.50
assert_active 32.0.50
upgrade 32.0.50
assert_active 32.0.50
upgrade 31.1
assert_active 31.1
