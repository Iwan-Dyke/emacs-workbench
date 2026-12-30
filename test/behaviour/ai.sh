# shellcheck shell=bash
# Sourced by test/run-behaviour-tests.sh in the disposable test environment.

assert_ai_escape() {
    # Capture libvterm output just before it goes to the shell.
    assert_equal "$1 sends one Escape on Alt+Esc and keeps Esc for Evil" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (let ((window (if (equal (+workspace-current-name) "AI")
                             (get-buffer-window (format "*%s*" workbench/default-ai-tool))
                           (workbench--project-ai-window)))
                 (output ""))
             (unless window (error "AI window missing"))
             (with-selected-window window
               (cl-letf (((symbol-function (quote vterm--flush-output))
                          (lambda (bytes) (setq output (concat output bytes)))))
                 (execute-kbd-macro [M-escape])
                 (list evil-state (string-to-list output)
                       (key-binding [escape]) (key-binding (kbd "C-c C-c")))))))' \
        "(insert (27) evil-normal-state vterm-send-C-c)"

    if [[ "$PROFILE" == personal ]]; then
        assert_equal "$1 preserves Codex history, scrolls up and resumes input" \
            '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
               (with-selected-window (if (equal (+workspace-current-name) "AI")
                                         (get-buffer-window "*codex*")
                                       (workbench--project-ai-window))
                 (let ((start (window-start)) (output ""))
                   (cl-letf (((symbol-function (quote vterm--flush-output))
                              (lambda (bytes) (setq output (concat output bytes)))))
                     (execute-kbd-macro (kbd "C-c t")))
                   (execute-kbd-macro (kbd "<escape> C-u"))
                   (workbench--vterm-resize (current-buffer) (selected-window))
                   (redisplay t)
                   (list (string-to-list output)
                         (save-excursion (goto-char (point-min))
                                         (and (search-forward "Answer line 1" nil t) t))
                         evil-state vterm-copy-mode (< (window-start) start)
                         (progn (execute-kbd-macro "i") evil-state)
                         vterm-copy-mode))))' \
            "((20) t normal t t insert nil)"
    fi
}

test_ai_workspace() {
    info "── AI Workspace ──"

    # This journey requested the AI workspace through the explicit startup list.
    assert_true "AI workspace exists" \
        '(not (null (+workspace-exists-p "AI")))'

    # Switch to it and check for a vterm buffer
    assert_not_nil "AI workspace has a vterm buffer" \
        '(progn
           (+workspace-switch "AI")
           (seq-some (lambda (buf)
             (with-current-buffer buf
               (and (derived-mode-p (quote vterm-mode))
                    (string-prefix-p "*" (buffer-name)))))
             (buffer-list)))'

    # The AI buffer should be named after the default tool
    assert_not_nil "AI workspace buffer named for default tool" \
        '(get-buffer (format "*%s*" workbench/default-ai-tool))'
    assert_true "default AI fixture actually runs in vterm" \
        '(file-exists-p (expand-file-name
                         (format "~/agent-%s.log" (workbench--ai-command workbench/default-ai-tool))))'
    if [[ "$PROFILE" == personal ]]; then
        assert_true "AI workspace opens on the latest answer after hidden startup" \
            '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
               (with-selected-window (get-buffer-window "*codex*")
                 (redisplay t)
                 (save-excursion
                   (and (search-backward "Answer line 400" nil t)
                        (pos-visible-in-window-p (point))))))'
    fi
    assert_ai_escape "AI workspace"

    # Test project AI pane toggle and resize on re-open
    eval_or_fail "setup project workspace for AI pane test" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (+workspace-switch "ai-test" t)
        (find-file (expand-file-name "README.md" (getenv "WORKBENCH_TEST_ROOT")))
        t)'

    sleep 1

    # Toggle AI pane on
    local ai_result
    eval_or_fail "toggle AI pane on" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (+workspace-switch "ai-test")
        ;; emacsclient evaluates in its server buffer even with a frame selected.
        (set-buffer (window-buffer))
        (condition-case err
          (progn
            (evil-normal-state)
            (execute-kbd-macro (vconcat (kbd "SPC ?") "open ai" (kbd "RET")))
            (let ((pane (workbench--project-ai-window)))
              (when (and (window-live-p pane)
                         (equal (buffer-local-value (quote workbench-ai-terminal-tool)
                                                    (window-buffer pane))
                                workbench/default-ai-tool))
                "ok")))
          (error (format "ERROR: %S" err))))' ai_result || return

    if [[ "$ai_result" == '"ok"' ]]; then
        pass "Searching for open ai starts the profile assistant beside code"
    else
        fail "AI pane toggle on (got: $ai_result)"
        return
    fi

    sleep 2

    # Toggle off
    assert_true "Ctrl-X ? in the assistant offers to hide the open pane and keeps the session" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (+workspace-switch "ai-test")
        (with-selected-window (workbench--project-ai-window)
          (let ((agent (current-buffer)))
            (and (eq evil-state (quote insert))
                 (assoc (concat "Hide AI pane · " (capitalize workbench/default-ai-tool))
                        (workbench-actions--choices))
                 (progn (execute-kbd-macro (vconcat (kbd "C-x ?") "hide ai" (kbd "RET")))
                        (and (not (workbench--project-ai-window)) (buffer-live-p agent)))))))'

    sleep 1

    # Toggle back on — this is the re-open path that triggers deferred resize
    eval_or_fail "toggle AI pane back on (re-open)" '
      (with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
        (+workspace-switch "ai-test")
        ;; emacsclient evaluates in its server buffer even with a frame selected.
        (set-buffer (window-buffer))
        (condition-case err
          (progn (workbench/toggle-project-ai) "ok")
          (error (format "ERROR: %S" err))))' ai_result || return

    if [[ "$ai_result" == '"ok"' ]]; then
        pass "AI pane re-open succeeds"
        assert_ai_escape "Reopened project AI pane"
        if command -v stty >/dev/null; then
            assert_true "a reopened agent wraps at its pane edge and honours local overrides" \
                '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
                   (let* ((pane (workbench--project-ai-window))
                          (buffer (window-buffer pane))
                          (tty (process-tty-name (get-buffer-process buffer)))
                          (width (window-max-chars-per-line pane)))
                     (cl-labels ((columns ()
                                   (with-temp-buffer
                                     (and tty (zerop (call-process "stty" tty t nil "size"))
                                          (string-to-number (cadr (split-string (buffer-string))))))))
                       (with-current-buffer buffer
                         (unwind-protect
                             (and (= (columns) width)
                                  (let ((vterm-min-window-width (+ 5 width)))
                                    (workbench--vterm-resize buffer pane)
                                    (= (columns) vterm-min-window-width)))
                           (workbench--vterm-resize buffer pane))))))'
        fi
        assert_true "switching AI tools reuses the pane and hiding it still starts the tool" \
            '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
               (set-buffer (window-buffer))
               (let* ((pane (workbench--project-ai-window))
                      (tool (if (equal workbench/default-ai-tool "codex") "claude" "codex"))
                      (log (expand-file-name (format "~/agent-%s.log" (workbench--ai-command tool))))
                      (limit (+ (float-time) 3)))
                 (workbench--toggle-project-ai tool)
                 (when (eq pane (workbench--project-ai-window))
                   (workbench--toggle-project-ai tool)
                   (while (and (not (file-exists-p log)) (< (float-time) limit))
                     (accept-process-output nil 0.05))
                   (and (not (workbench--project-ai-window))
                        (file-exists-p log)
                        (with-temp-buffer
                          (insert-file-contents log)
                          (equal (split-string (buffer-string) "\n" t)
                                 (list (getenv "WORKBENCH_TEST_ROOT"))))))))'
        assert_true "a failed right split leaves the editors and live agent intact" \
            '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
               (save-window-excursion
                 (let* ((buffer (get-buffer (workbench--project-ai-buffer-name workbench/default-ai-tool)))
                        (process (get-buffer-process buffer))
                        (editor (selected-window))
                        (split (split-window-below))
                        (windows (window-list))
                        (buffers (mapcar (function window-buffer) windows))
                        (window-min-width (frame-width)))
                   (and (condition-case nil (progn (workbench/toggle-project-ai) nil)
                          (user-error t))
                        (eq editor (selected-window))
                        (window-live-p split)
                        (equal windows (window-list))
                        (equal buffers (mapcar (function window-buffer) windows))
                        (process-live-p process)
                        (eq process (get-buffer-process buffer))))))'
        assert_true "project and popup toggles leave a namesake notes window intact" \
            '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
               (save-window-excursion
                 (let* ((workbench/ai-commands (cons (cons "notes" "notes") workbench/ai-commands))
                        (other (split-window-below))
                        (notes (generate-new-buffer " *notes-fixture*")))
                   (unwind-protect
                       (with-current-buffer notes
                         (insert "Meeting notes")
                         (rename-buffer (workbench--project-ai-buffer-name "notes"))
                         (set-window-buffer other notes)
                         (and (condition-case nil (progn (workbench--toggle-project-ai "notes") nil)
                                (user-error t))
                              (eq (window-buffer other) notes)
                              (rename-buffer (workbench--popup-terminal-buffer-name))
                              (condition-case nil (progn (workbench/toggle-popup-terminal) nil)
                                (user-error t))
                              (eq (window-buffer other) notes)
                              (equal (buffer-string) "Meeting notes")))
                     (kill-buffer notes)))))'
    else
        fail "AI pane re-open (got: $ai_result)"
    fi
}

assert_shared_selection() {
    local label=$1 client=$2 context_bin=$3 reply
    if reply=$(cd "$WORKBENCH_TEST_ROOT" && PATH="$context_bin:$PATH" \
            TEST_CLIENT="$client" TEST_SOCKET="$SOCKET" "$REPO_ROOT/bin/workbench" context) &&
       python3 -I -c '
import json, sys
view = json.load(sys.stdin)
assert view["profile"] == sys.argv[1]
editor = view["editor"]
assert editor["modified"] and editor["path"] == "context-test.el"
assert editor["excerpt"]["kind"] == "selection"
assert editor["excerpt"]["text"] == "unsaved-λ"
' "$PROFILE" <<<"$reply"; then
        pass "$label"
    else
        fail "$label"
    fi
}

test_ai_context() {
    info "── Live project context ──"
    local client context_bin="$RUN_DIR/context-bin"
    client=$(command -v emacsclient) || die "Missing test client"
    mkdir -p "$context_bin" || die "Cannot isolate the context client"
    # Keep the production command and profile validation. Redirect only its
    # named socket to the test daemon, never to a running user profile.
    cat > "$context_bin/emacsclient" <<'CLIENT'
#!/usr/bin/env bash
set -eu
[[ $1 == --socket-name && $2 == "workbench-$WORKBENCH_PROFILE" ]] || exit 2
shift 2
exec "$TEST_CLIENT" --socket-name "$TEST_SOCKET" "$@"
CLIENT
    chmod +x "$context_bin/emacsclient" || die "Cannot prepare the context client"

    assert_true "AI context commands are available and sharing starts off" \
        '(and (eq (lookup-key doom-leader-map "as") (quote workbench/toggle-ai-context))
              (eq (lookup-key doom-leader-map "av") (quote workbench/preview-ai-context))
              (eq (lookup-key doom-leader-map "ar") (quote workbench/copy-ai-review-prompt))
              (eq (workbench-context-query workbench/profile) (quote disabled)))'

    assert_true "preview shows exactly the Evil selection and leaves sharing off" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (+workspace-switch "context-test" t)
           (find-file (expand-file-name "context-test.el" (getenv "WORKBENCH_TEST_ROOT")))
           (insert "unsaved-λ\nother text\n")
           (goto-char 1)
           (evil-visual-select 1 10 (quote inclusive))
           (execute-kbd-macro (kbd "SPC a v"))
           (let ((readable (and (eq (current-buffer) (workbench-context--preview-buffer))
                                (string-match-p "unsaved-λ" (buffer-string))))
                 preview)
             (execute-kbd-macro (kbd "<tab>"))
             (setq preview (json-parse-buffer :object-type (quote plist)))
             (execute-kbd-macro (kbd "q"))
             (and (not workbench-context--share)
                  readable (not (workbench-context--preview-buffer))
                  (equal "unsaved-λ" (plist-get (plist-get (plist-get preview :editor)
                                                           :excerpt) :text)))))'

    assert_true "sharing starts explicitly in the current profile" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (set-buffer (window-buffer))
           (execute-kbd-macro (kbd "SPC a s"))
           (and workbench-context--share
                (string-match-p "AI shared" (format-mode-line mode-line-format))
                (equal (getenv "WORKBENCH_PROFILE") workbench/profile)))'

    assert_true "the sharing label precedes the filename and pauses on both sides of a preview" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (set-buffer (window-buffer))
           (redisplay t)
           (let* ((editor (selected-window))
                  (label (format-mode-line mode-line-format))
                  (prefix (string-match-p "AI shared" label))
                  (name (string-match-p "context-test.el" label)))
             (execute-kbd-macro (kbd "SPC a v"))
             (unwind-protect
                 (progn
                   (redisplay t)
                   (and prefix name (< prefix name)
                        (eq (workbench-context-query workbench/profile) (quote paused))
                        (string-match-p "AI paused" (format-mode-line mode-line-format))
                        (with-selected-window editor
                          (string-match-p "AI paused" (format-mode-line mode-line-format))) t))
               (execute-kbd-macro (kbd "q")))))'

    assert_shared_selection "launcher reads unsaved Unicode from the shared editor" "$client" "$context_bin"
    if (cd "$HOME" && PATH="$context_bin:$PATH" TEST_CLIENT="$client" \
            TEST_SOCKET="$SOCKET" "$REPO_ROOT/bin/workbench" context) \
            >"$RUN_DIR/outside.json" 2>"$RUN_DIR/outside.log" ||
       [[ -s "$RUN_DIR/outside.json" ]] ||
       ! grep -q 'project shared' "$RUN_DIR/outside.log"; then
        fail "context escaped the shared project or gave the wrong error"
    else
        pass "the same launcher refuses a different directory"
    fi

    assert_true "cached Flycheck data is scoped to the active file" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (with-current-buffer (window-buffer)
             (require (quote flycheck))
             (let* ((flycheck-mode t)
                    (flycheck-current-errors
                     (list (flycheck-error-new-at 1 3 (quote warning) "example")
                           (flycheck-error-new-at 2 1 (quote error) "other" :filename "other.el")))
                    (items (plist-get (workbench-context--diagnostics) :items)))
               (and (= 1 (length items)) (equal "example" (plist-get (aref items 0) :message))))))'

    assert_true "copying the review prompt and focusing the agent keeps the source editor" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (set-buffer (window-buffer))
           (let ((editor (selected-window)) (kill-ring nil)
                 (interprogram-cut-function nil) (interprogram-paste-function nil))
             (execute-kbd-macro (kbd "SPC a r SPC a p"))
             (and (eq (selected-window) (workbench--project-ai-window))
                  (string-match-p "workbench_context" (car kill-ring))
                  (not (string-match-p "unsaved-λ" (car kill-ring)))
                  (eq editor (workbench-context--editor)))))'

    assert_shared_selection "launcher still reads the selection with the agent focused" "$client" "$context_bin"

    assert_true "switching projects pauses access and closing the workspace revokes it" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (let ((default-directory (getenv "WORKBENCH_TEST_ROOT")))
             (+workspace-switch "AI")
             (let ((blocked (workbench-context-query workbench/profile)))
               (with-current-buffer (get-file-buffer (expand-file-name "context-test.el"
                                                                     (getenv "WORKBENCH_TEST_ROOT")))
                 (set-buffer-modified-p nil))
               (+workspace-kill "context-test" t)
               (and (eq blocked (quote paused)) (not workbench-context--share)))))'
}
