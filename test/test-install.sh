#!/usr/bin/env bash
# Exercise the installer end to end with a disposable home and local tools.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
export HOME="$fixture/home" XDG_CONFIG_HOME="$fixture/config"
export EMACSDIR="$XDG_CONFIG_HOME/emacs" DOOMDIR="$XDG_CONFIG_HOME/doom"
export DOOMLOCALDIR="$EMACSDIR/.local"
export PATH="$HOME/.local/bin:$fixture/tools:/usr/bin:/bin"
export WORKBENCH_PLATFORM_OVERRIDE=Linux
copy="$fixture/Workbench with spaces and \$vars"
mkdir -p "$copy/bin/install.d" "$copy/doom/profiles" "$fixture/tools" \
    "$HOME/.local/bin" "$EMACSDIR/bin" "$DOOMLOCALDIR/state"
cp "$repo/bin/"{doctor,install,sync,lib.sh,workbench-context.py} "$copy/bin/"
touch "$copy/doom/"{init,config,packages}.el
cat > "$fixture/tools/git" <<'SH'
#!/bin/sh
test "$3" = init
SH
for tool in emacs emacsclient cmake make gcc; do
    printf '#!/bin/sh\nexit 1\n' > "$fixture/tools/$tool"
done
for tool in platform-tools language-tools; do
    printf '#!/bin/sh\nexit 0\n' > "$copy/bin/install.d/$tool"
done
cat > "$EMACSDIR/bin/doom" <<'SH'
#!/bin/sh
echo "$*" >> "$HOME/doom-calls"
test "$1" = sync
SH
cat > "$copy/bin/workbench" <<'SH'
#!/bin/sh
printf '%s\n' "$*"
SH
chmod +x "$fixture/tools/"* "$copy/bin/install.d/"* "$copy/bin/workbench" "$EMACSDIR/bin/doom"

# Preserve a real relative link and avoid reinstalling an existing XDG Doom.
ln -s "../Workbench with spaces and \$vars/doom" "$DOOMDIR"
"$copy/bin/install" > "$fixture/log" || { cat "$fixture/log"; exit 1; }
[[ $(readlink "$DOOMDIR") = "../Workbench with spaces and \$vars/doom" ]]
[[ $(startup-work) = work && $(startup) = personal && $(workbench stop work) = 'stop work' ]]
[[ $(workbench context work) = 'context work' && $(workbench mcp personal) = 'mcp personal' ]]
[[ -d "$HOME/org/weeknotes" ]]
"$copy/bin/sync"
[[ $(grep -cx sync "$HOME/doom-calls") = 2 ]]
unset EMACSDIR
"$copy/bin/doctor" > "$fixture/log"
"$copy/bin/sync"

# A launcher symlink is not a managed file, even if its target is missing.
mv "$HOME/.local/bin/startup" "$fixture/old"
ln -s "$fixture/unrelated" "$HOME/.local/bin/startup"
if "$copy/bin/install" > "$fixture/log" 2>&1; then exit 1; fi
[[ ! -e "$fixture/unrelated" && -L "$HOME/.local/bin/startup" ]]
grep -q 'not managed' "$fixture/log"

# A valid foreign Doom link must be preserved and reported.
mv "$DOOMDIR" "$fixture/previous"
ln -s "$fixture/tools" "$DOOMDIR"
if "$copy/bin/install" > "$fixture/log" 2>&1; then exit 1; fi
[[ "$DOOMDIR" -ef "$fixture/tools" ]]
grep -q 'somewhere else' "$fixture/log"
printf 'Installer isolation and recovery checks passed\n'
