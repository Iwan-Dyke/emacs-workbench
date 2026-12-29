# shellcheck shell=bash
# Sourced by test/run-behaviour-tests.sh in the disposable test environment.

test_popup_terminal() {
    info "── Popup Terminal ──"

    # Switch to a project workspace first
    eval_or_fail "setup workspace" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (+workspace-switch +workspaces-main t)
        t)'

    # Toggle popup terminal ON
    local result
    eval_or_fail "toggle terminal on" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (condition-case err
          (progn (workbench/toggle-popup-terminal) "ok")
          (error (format "ERROR: %S" err))))' result || return

    if [[ "$result" == '"ok"' ]]; then
        pass "popup terminal toggle on succeeds"
    else
        fail "popup terminal toggle on (got: $result)"
        return
    fi

    sleep 1  # Let vterm initialise

    # Check vterm buffer exists and is visible
    assert_not_nil "popup terminal buffer is in vterm-mode" \
        '(with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
           (let ((buf (get-buffer (format "*workbench-popup-term:%s*" (+workspace-current-name)))))
             (and buf (with-current-buffer buf (derived-mode-p (quote vterm-mode))))))'

    assert_true "ordinary terminals keep their own Alt+Esc binding" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (with-current-buffer (workbench--popup-terminal-buffer-name)
             (not (eq (key-binding [M-escape]) (quote vterm-send-escape)))))'

    # Toggle OFF — should restore layout
    eval_or_fail "toggle terminal off" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (condition-case err
          (progn (workbench/toggle-popup-terminal) "ok")
          (error (format "ERROR: %S" err))))' result || return

    if [[ "$result" == '"ok"' ]]; then
        pass "popup terminal toggle off succeeds"
    else
        fail "popup terminal toggle off (got: $result)"
    fi

    # Popup buffer should no longer be visible
    assert_equal "popup terminal not visible after toggle off" \
        '(with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
           (let ((buf (get-buffer (format "*workbench-popup-term:%s*" (+workspace-current-name)))))
             (and buf (not (null (get-buffer-window buf))))))' \
        "nil"

    assert_true "Ctrl-t twice returns to the same editor in insert state" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (save-window-excursion
             (let ((editor (generate-new-buffer " *test-ctrl-t*")))
               (unwind-protect
                   (progn
                     (switch-to-buffer editor)
                     (markdown-mode)
                     (evil-insert-state)
                     (execute-kbd-macro (kbd "C-t"))
                     (and (derived-mode-p (quote vterm-mode))
                          (progn (execute-kbd-macro (kbd "C-t"))
                                 (and (eq (window-buffer) editor) (eq evil-state (quote insert))
                                      (zerop (buffer-size))))))
                 (when (buffer-live-p editor) (kill-buffer editor))))))'

    assert_true "Ctrl-t from a tool restores both panes and selects the editor at its saved point" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (save-window-excursion
             (let ((tool (generate-new-buffer " *popup tool*"))
                   (editor (generate-new-buffer " *popup editor*")))
               (unwind-protect
                   (progn
                     (delete-other-windows)
                     (switch-to-buffer tool)
                     (special-mode)
                     (evil-normal-state)
                     (with-current-buffer editor
                       (emacs-lisp-mode)
                       (insert ";; synthetic split")
                       (goto-char 6))
                     (set-window-buffer (split-window-below) editor)
                     (execute-kbd-macro (kbd "C-t"))
                     (and (derived-mode-p (quote vterm-mode))
                          (progn (execute-kbd-macro (kbd "C-t"))
                                 (and (eq (window-buffer) editor)
                                      (= 6 (window-point))
                                      (get-buffer-window tool) t))))
                 (kill-buffer tool)
                 (kill-buffer editor)))))'

    assert_true "a retained vterm transcript survives shell restart" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (let* ((vterm-kill-buffer-on-exit nil)
                  (name (workbench--popup-terminal-buffer-name))
                  (old (get-buffer name)))
             (delete-process (get-buffer-process old))
             (workbench/toggle-popup-terminal)
             (unwind-protect
                 (and (buffer-live-p old)
                      (not (eq (get-buffer name) old))
                      (process-live-p (get-buffer-process (get-buffer name)))
                      t)
               (workbench/toggle-popup-terminal))))'

    assert_true "closing a workspace releases its name without killing a retained shell" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (let ((workspace "disposable-shell"))
             (+workspace-switch workspace t)
             (workbench/toggle-popup-terminal)
             (let* ((name (workbench--popup-terminal-buffer-name))
                    (buffer (get-buffer name))
                    (process (get-buffer-process buffer))
                    (key (workbench-popup-key)))
               (workbench/toggle-popup-terminal)
               (+workspace-switch +workspaces-main)
               (+workspace-kill workspace t)
               (and (buffer-live-p buffer)
                    (process-live-p process)
                    (not (get-buffer name))
                    (not (buffer-local-value (quote workbench--workspace-buffer-role) buffer))
                    (not (gethash key workbench--popup-terminal-configs))))))'
}

test_popup_magit() {
    info "── Popup Magit ──"

    # The first call loads Magit and its dependencies in the fresh daemon.
    local TIMEOUT=15

    # Set up the project and toggle Magit in the same eval. Each client eval
    # starts with the client cwd, so the project context must be set here.
    local result
    eval_or_fail "toggle magit on" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (+workspace-switch "magit-test" t)
        (dired (getenv "WORKBENCH_TEST_ROOT"))
        (condition-case err
          (let ((default-directory (file-name-as-directory (getenv "WORKBENCH_TEST_ROOT"))))
            (workbench/toggle-popup-magit)
            "ok")
          (error (format "ERROR: %S" err))))' result || return

    if [[ "$result" == '"ok"' ]]; then
        pass "popup magit toggle on succeeds"
    else
        fail "popup magit toggle on (got: $result)"
        return
    fi

    sleep 1

    # Check magit-status buffer is visible
    assert_not_nil "magit-status buffer visible" \
        '(with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
           (workbench--popup-magit-showing-p))'

    # Toggle OFF
    eval_or_fail "toggle magit off" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (condition-case err
          (progn (workbench/toggle-popup-magit) "ok")
          (error (format "ERROR: %S" err))))' result || return

    if [[ "$result" == '"ok"' ]]; then
        pass "popup magit toggle off succeeds"
    else
        fail "popup magit toggle off (got: $result)"
    fi

    # Magit should not be visible now
    assert_equal "magit not visible after toggle off" \
        '(with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
           (workbench--popup-magit-showing-p))' \
        "nil"

    assert_true "Reopening a checkout reuses the same live Magit status buffer" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (let* ((default-directory (file-name-as-directory (getenv "WORKBENCH_TEST_ROOT")))
                  (existing (magit-get-mode-buffer (quote magit-status-mode))))
             (workbench/toggle-popup-magit)
             (prog1 (and (buffer-live-p existing) (eq existing (workbench--popup-magit-showing-p)))
               (workbench/toggle-popup-magit))))'

    assert_true "Magit can still be dismissed after its layout is lost" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (let ((default-directory (file-name-as-directory (getenv "WORKBENCH_TEST_ROOT"))))
             (workbench/toggle-popup-magit)
             (let ((status (workbench--popup-magit-showing-p)))
               (remhash (workbench-popup-key) workbench--popup-magit-configs)
               (workbench/toggle-popup-magit)
               (and (buffer-live-p status) (not (get-buffer-window status))))))'
}
