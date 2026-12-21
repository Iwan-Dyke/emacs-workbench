#!/usr/bin/env bash
# lib.sh — shared utilities for emacs-workbench scripts.
# Source this file; do not execute directly.

fail() {
    printf "fail %s\n" "$1"
    status=1
}

ok() {
    printf "ok  %s\n" "$1"
}

warn() {
    printf "warn %s\n" "$1"
}

run() {
    local description="$1"
    local arg
    shift
    printf "+ %s" "$description"
    for arg in "$@"; do
        printf " %s" "$arg"
    done
    printf "\n"
    "$@"
}

try_run() {
    if run "$@"; then
        return 0
    fi
    warn "$1 failed"
    return 0
}

must_run() {
    if run "$@"; then
        return 0
    fi
    fail "$1 failed"
    return 1
}

have_command() {
    command -v "$1" >/dev/null 2>&1
}

# Keep diagnostics out of command substitution. Callers decide whether
# missing privileges block a required step or skip an optional one.
workbench_apt_prefix() {
    if [ "$(id -u)" -eq 0 ]; then
        return 0
    elif have_command sudo; then
        printf 'sudo\n'
    else
        return 1
    fi
}

# Use the same checkout for installation, diagnostics and sync.
find_doom_bin() {
    local xdg="${XDG_CONFIG_HOME:-$HOME/.config}/emacs/bin/doom"
    if [ -n "${EMACSDIR:-}" ]; then
        if [ -x "$EMACSDIR/bin/doom" ]; then
            printf '%s\n' "$EMACSDIR/bin/doom"
        fi
    elif have_command doom; then
        command -v doom
    elif [ -x "$xdg" ]; then
        printf '%s\n' "$xdg"
    elif [ -x "$HOME/.emacs.d/bin/doom" ]; then
        printf '%s\n' "$HOME/.emacs.d/bin/doom"
    fi
}

workbench_doom_config() {
    printf '%s\n' "${DOOMDIR:-${XDG_CONFIG_HOME:-$HOME/.config}/doom}"
}
