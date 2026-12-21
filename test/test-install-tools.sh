#!/usr/bin/env bash
# Exercise real platform dispatch with a closed PATH. No host package manager runs.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
tools="$fixture/tools"
home="$fixture/home"
fonts="$home/.local/share/fonts"
mkdir -p "$tools" "$fonts" "$home/first/bin"
for command in awk bash dirname ln mkdir mktemp mv readlink rm; do
    ln -s "$(command -v "$command")" "$tools/$command"
done
cat >"$tools/id" <<'SH'
#!/bin/sh
echo "$TEST_UID"
SH
cat >"$tools/apt-get" <<'SH'
#!/bin/sh
echo "$*" >>"$HOME/apt"
exit "${APT_RESULT:-0}"
SH
cat >"$tools/go" <<'SH'
#!/bin/sh
case "$*" in
    'env GOBIN') echo "${GOBIN:-}" ;;
    'env GOPATH') echo "$HOME/first:$HOME/second" ;;
    'install '*) echo "$*" >>"$HOME/go-installs" ;;
    *) exit 1 ;;
esac
SH
cat >"$tools/curl" <<'SH'
#!/bin/sh
test "$2" = -o || exit 4
echo 'download' > "$3"
SH
printf '#!/bin/sh\necho incorrect\n' >"$tools/sha256sum"
printf '#!/bin/sh\nexit 0\n' >"$home/first/bin/gopls"
chmod +x "$tools/"{id,apt-get,go,curl,sha256sum} "$home/first/bin/gopls"

run_installer() {
    local script="$1"
    shift
    env -i PATH="$tools" HOME="$home" WORKBENCH_PLATFORM_OVERRIDE=Linux \
        "$@" "$repo/bin/install.d/$script" >"$fixture/log" 2>&1
}

# Required tools fail visibly. Optional user-space installs should still run.
touch "$fonts/NFM.ttf"
if run_installer platform-tools TEST_UID=501; then
    echo "Missing sudo incorrectly passed"
    exit 1
fi
grep -q 'sudo not found' "$fixture/log"
[[ ! -f "$home/apt" ]]
run_installer language-tools TEST_UID=501
grep -q 'sudo not found' "$fixture/log"
[[ ! -f "$home/apt" && -s "$home/go-installs" ]]
[[ "$home/.local/bin/gopls" -ef "$home/first/bin/gopls" ]]

# GOBIN takes priority, without replacing a user's existing launcher.
mkdir "$home/custom"
cp "$home/first/bin/gopls" "$home/custom/gopls"
cp "$home/first/bin/gopls" "$home/custom/sqls"
run_installer language-tools TEST_UID=501 GOBIN="$home/custom"
[[ "$home/.local/bin/gopls" -ef "$home/first/bin/gopls" ]]
[[ "$home/.local/bin/sqls" -ef "$home/custom/sqls" ]]

# Root uses apt directly. A failed update must never trigger installation.
if run_installer platform-tools TEST_UID=0 APT_RESULT=1; then exit 1; fi
[[ $(cat "$home/apt") = update ]]
: > "$home/apt"
cat >"$tools/sudo" <<'SH'
#!/bin/sh
echo "$*" >>"$HOME/sudo"
exec "$@"
SH
chmod +x "$tools/sudo"
run_installer platform-tools TEST_UID=501
grep -qx 'apt-get update' "$home/sudo"
grep -q '^install -y ' "$home/apt"

# A failed font check must not touch an unrelated temporary file.
mv "$fonts/NFM.ttf" "$fixture/previous"
echo keep >"$fonts/NFM.ttf.tmp"
run_installer platform-tools TEST_UID=0
grep -q 'checksum mismatch' "$fixture/log"
[[ ! -e "$fonts/NFM.ttf" && $(cat "$fonts/NFM.ttf.tmp") = keep ]]
shopt -s dotglob nullglob
files=("$fonts"/*)
[[ ${#files[@]} -eq 1 ]]
ln -s "$fixture/missing" "$fonts/NFM.ttf"
run_installer platform-tools TEST_UID=0
[[ -L "$fonts/NFM.ttf" && ! -e "$fixture/missing" ]]

# Simulate both sides of Homebrew feature detection without running Homebrew.
cat >"$tools/brew" <<'SH'
#!/bin/sh
echo "$*" >>"$HOME/brew"
if [ "$1 $2" = "trust --help" ]; then exit "$TRUST_STATUS"; fi
exit 0
SH
printf '#!/bin/sh\nexit 0\n' >"$tools/xcode-select"
chmod +x "$tools/brew" "$tools/xcode-select"
mkdir -p "$home/Library/Fonts"
touch "$home/Library/Fonts/NFM.ttf"
run_installer platform-tools WORKBENCH_PLATFORM_OVERRIDE=Darwin TRUST_STATUS=1
grep -q '^install .*emacs-plus' "$home/brew"
if grep -q '^trust d12frosted/' "$home/brew"; then exit 1; fi
run_installer platform-tools WORKBENCH_PLATFORM_OVERRIDE=Darwin TRUST_STATUS=0
grep -qx 'trust d12frosted/emacs-plus' "$home/brew"
printf 'Platform and language installer checks passed\n'
