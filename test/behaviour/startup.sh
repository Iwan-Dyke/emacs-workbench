# shellcheck shell=bash
# Sourced by test/run-behaviour-tests.sh in the disposable test environment.

test_profile_detection() {
    info "── Profile Detection ──"

    assert_equal "profile is $PROFILE" \
        'workbench/profile' \
        "\"$PROFILE\""

    if [[ "$PROFILE" == "work" ]]; then
        assert_equal "default AI tool is kiro (work)" \
            'workbench/default-ai-tool' \
            '"kiro"'
        assert_equal "command centre view is delivery (work)" \
            'workbench/command-centre-view' \
            "delivery"
    else
        assert_equal "default AI tool is codex (personal)" \
            'workbench/default-ai-tool' \
            '"codex"'
    fi
}

test_startup_workspaces() {
    info "── Startup Workspaces ──"

    assert_true "startup workspaces flag is set" \
        '(bound-and-true-p workbench--startup-workspaces-opened)'

    assert_true "an explicit ordered startup list still opens the original tools" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (let ((workbench-startup-workspaces (quote (agenda knot repos files slide-library web ai))))
             (execute-kbd-macro (kbd "SPC w s"))
             (equal (+workspace-current-name) "Home")))'

    assert_true "agenda workspace exists" \
        '(not (null (+workspace-exists-p "agenda")))'

    assert_true "ai workspace exists" \
        '(not (null (+workspace-exists-p "ai")))'

    assert_true "files workspace exists" \
        '(not (null (+workspace-exists-p "files")))'

    assert_true "repos workspace exists" \
        '(not (null (+workspace-exists-p "repos")))'

    assert_true "the profile home leads the ordered startup workspaces" \
        '(let ((home "Home"))
           (and (equal +workspaces-main home)
                (equal (+workspace-list-names) (list home "agenda" "repos" "files" "slides" "web" "ai"))))'

    assert_true "Web starts locally, with no page request, and q returns home" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (and (equal (+workspace-current-name) +workspaces-main)
                (null (get-buffer "*eww*"))
                (progn
                  (+workspace-switch "web")
                  (set-buffer (window-buffer))
                  (and (derived-mode-p (quote workbench-web-mode))
                       (string-search "Open an HTTPS address" (buffer-string))
                       (eq (key-binding (kbd "SPC w b")) (quote workbench/open-web))
                       (progn (call-interactively (key-binding "q"))
                              (equal (+workspace-current-name) +workspaces-main))))))'

    assert_true "Slides starts in the library without opening a deck and q returns home" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (and (equal (+workspace-current-name) +workspaces-main)
                (progn
                  (+workspace-switch "slides")
                  (set-buffer (window-buffer))
                  (and (derived-mode-p (quote workbench-slide-library-mode))
                       (not (get-buffer workbench-slides--name))
                       (not workbench-slide-library--scan)
                       (string-search "Add a local folder" (buffer-string))
                       (progn (call-interactively (key-binding "q"))
                              (equal (+workspace-current-name) +workspaces-main))))))'

    assert_true "retrying startup leaves the active workspace and running agent intact" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (let ((name (+workspace-current-name))
                 (agent (get-buffer (format "*%s*" workbench/default-ai-tool))))
               (let ((workbench-startup-workspaces (quote (agenda repos files slide-library web ai))))
                (cl-letf (((symbol-function (quote workbench-workspace-activate))
                        (lambda (&rest _) (throw (quote duplicate) nil))))
               (catch (quote duplicate)
                 (workbench/open-startup-workspaces)
                 (and (equal (+workspace-current-name) name)
                      (buffer-live-p agent)
                      (eq agent (get-buffer (format "*%s*" workbench/default-ai-tool)))))))))'

    assert_true "home returns to the right profile without a second Jira request" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (let ((refreshes 0))
             (cl-letf (((symbol-function (quote workbench-cc-refresh))
                        (lambda () (cl-incf refreshes))))
               (+workspace-switch "repos")
               (set-buffer (window-buffer))
               (call-interactively (key-binding (kbd "SPC w h")))
               (and (equal (+workspace-current-name) +workspaces-main)
                    (zerop refreshes)
                    (eq (buffer-local-value (quote major-mode) (window-buffer)) (quote workbench-home-mode))
                    (not (get-buffer "*command-centre*"))))))'

    if [[ "$PROFILE" == work ]]; then
        test_open_pace
    fi
}

test_open_pace() {
    assert_true "selecting PACE on Home creates its own tab" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (execute-kbd-macro (kbd "p"))
           (and (equal (+workspace-current-name) "PACE")
                (eq (window-buffer) (get-buffer "*command-centre*"))))'
}
