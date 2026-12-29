# shellcheck shell=bash
# Disposable real Doom frames. Integrated tools use the harness's offline programs.

test_home_tools() {
    local pair name key
    local -a tools=("slides s" "web w" "files f" "repos r" "ai a" "agenda d")
    if [[ "$PROFILE" = work ]]; then tools+=("pace p"); else tools+=("resume u"); fi
    tools+=("weeknote t")
    for pair in "${tools[@]}"; do
        read -r name key <<< "$pair"
        assert_true "$name opens alone, resumes via SPC w and releases its resources on close" \
            "(wb-home-step (lambda () (wb-home-tool (quote $name) \"$key\")))"
    done
}

test_endurance() {
    local TIMEOUT=30 iteration stats
    assert_true "Track private images in the real views" \
        '(progn (load (expand-file-name "~/bin/key-steps.el") nil t)
                (load (expand-file-name "~/bin/home-steps.el") nil t)
                (setq wb-home-retired (make-hash-table :test (quote eq) :weakness (quote key))) t)'
    for iteration in {1..12}; do
        test_home_tools
        eval_or_fail "Resources on pass $iteration" '(wb-home-resources)' stats || return
        pass "Pass $iteration $stats"
    done
}

test_home() {
    local TIMEOUT=15
    info "── Home workspace ──"
    assert_true "Home preserves focus in Canvas, zoom and native text" \
        '(progn (load (expand-file-name "~/bin/key-steps.el") nil t)
                (load (expand-file-name "~/bin/home-steps.el") nil t)
                (wb-home-step (function wb-check-short-menu-actions))
                (wb-home-step (function wb-home-appearance)))'
    assert_true "SPC e t switches Matrix presentation without losing Home, selection or icons" \
        '(wb-home-step (function wb-home-themes))'
    assert_true "Wayne Tech, Imperial, TARDIS and Professional preserve Home focus, controls and tabs" \
        '(wb-home-step (function wb-home-consoles))'
    assert_true "SPC w v paints the first slide from Home before idle resize" \
        '(wb-home-step (function wb-home-first-slide))'
    # Return control to the server before asking it to inspect the new client.
    eval_or_fail "Attach a terminal" '(wb-home-step (function wb-home-tty-start))'
    for _ in {1..40}; do
        if [[ $(timeout 3 emacsclient --socket-name "$SOCKET" --eval \
                '(not (null (wb-home-tty-frame)))' 2>/dev/null) == t ]]; then break; fi
        sleep 0.1
    done
    assert_true "A terminal client shares the daemon, with its own Home and no numbered tab" \
        '(wb-home-step (function wb-home-tty-check))'
    assert_true "Denied grants leave only Home and do not open KNOT readers" \
        '(wb-home-step (function wb-home-permissions))'
    test_home_tools
    assert_true "Late registration appears in Home, click, resume and close keep a split and draft" \
        '(wb-home-step (function wb-home-round-trip))'
    assert_true "A failed launch releases its job, rolls back and can be retried" \
        '(wb-home-step (function wb-home-retry))'
    assert_true "The last graphical client can disconnect with a session still open" \
        '(wb-home-step (function wb-home-disconnect))'
    if ! timeout "$TIMEOUT" emacsclient --socket-name "$SOCKET" -c -n \
            > "$RUN_DIR/reconnect.log" 2>&1; then
        fail "could not reconnect to the isolated daemon"
        return
    fi
    assert_true "Reconnecting creates a fresh Home and resumes the same Web buffer" \
        '(wb-home-step (function wb-home-reconnect))'
    assert_true "A pinned project becomes recent and reopens the edited file at point" \
        '(wb-home-step (function wb-home-project))'
}
