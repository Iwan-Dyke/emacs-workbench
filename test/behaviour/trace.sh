# shellcheck shell=bash
# Sourced by test/run-behaviour-tests.sh in the disposable test environment.

test_trace() {
    info "── Local feature trace ──"
    assert_true "SPC c T opens Trace beside the project agent without sharing" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (+workspace-switch "trace-test" t)
           (find-file (expand-file-name "doom/modules/tools/editor-context.el"
                                       (getenv "WORKBENCH_TEST_ROOT")))
           (goto-char (point-min))
           (search-forward "defun workbench-context--sele")
           (let ((editor (selected-window)))
             (workbench/toggle-project-ai)
             (select-window editor)
             (setq workbench-test-trace-agent (get-buffer-process
                                               (window-buffer (workbench--project-ai-window)))
                   workbench-trace-program (getenv "WORKBENCH_TEST_LAUNCHER"))
             (save-excursion (goto-char (point-max)) (insert "\n;; unsaved draft\n"))
             (execute-kbd-macro (kbd "SPC c T"))
             (and (eq major-mode (quote workbench-trace-mode))
                  (eq (key-binding "?") (quote workbench/find-action))
                  (eq (key-binding "r") (key-binding "g"))
                  (eq (key-binding "n") (key-binding "j"))
                  (eq (key-binding "p") (key-binding "k"))
                  (eq (key-binding "i") (key-binding "o"))
                  (equal (workbench-action-keys
                          (cdr (assoc "Preview the selected location" (workbench-actions--choices))))
                         (list "i" "o"))
                  (eq (window-parameter nil (quote window-side)) (quote bottom))
                  (eq editor workbench-trace--editor)
                  (equal workbench-trace--target "workbench-context--selection")
                  (process-live-p workbench-test-trace-agent)
                  (not workbench-context--share))))'

    if [[ -f "$REPO_ROOT/tools/chiasmus/node_modules/chiasmus/dist/mcp-server.js" ]]; then
        # Allow the real exclusion and graph jobs (5s and 20s) to settle.
        # The client must outlive the check inside this disposable daemon.
        local TIMEOUT=30
        assert_true "Trace follows the requested entry, previews a caller and flags unsaved code" \
            '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
               (set-buffer (window-buffer))
               (defun workbench-test-await-trace ()
                 (let ((view (current-buffer)))
                   (with-timeout (26 (error "Trace did not finish within its worker deadlines"))
                     (while (gethash view workbench-async--processes)
                       (accept-process-output nil 0.05)))
                   (unless (and (eq view (current-buffer)) workbench-trace--data)
                     (error "Trace completed without a verified result"))))
               (execute-kbd-macro (vconcat (kbd "f") "workbench/preview-ai-context" (kbd "RET")))
               (let ((view (current-buffer)))
                 (workbench-test-await-trace)
                 (let ((source workbench-trace--editor))
                   (and (equal (plist-get (car (plist-get workbench-trace--data :flow)) :name)
                               "workbench/preview-ai-context")
                        (string-match-p "unsaved" (workbench-trace--header))
                        (plist-get workbench-trace--data :relatedTests)
                        (progn (execute-kbd-macro (kbd "j i"))
                               (and (eq (current-buffer) view)
                                    (with-selected-window source
                                      (looking-at-p "(defun workbench-context--inspect"))))))))'

        assert_true "RET jumps to source and Magit restores the same Trace and agent" \
            '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
               (set-buffer (window-buffer))
               (let ((view (current-buffer)) (source workbench-trace--editor))
                 (execute-kbd-macro (kbd "p RET"))
                 (and (eq source (selected-window))
                      (looking-at-p "(defun workbench/preview-ai-context")
                      (progn (execute-kbd-macro (kbd "SPC g g"))
                             (derived-mode-p (quote magit-status-mode)))
                      (progn (execute-kbd-macro (kbd "SPC g g"))
                             (select-window (get-buffer-window view))
                             (eq view (current-buffer)))
                      (eq workbench-test-trace-agent
                          (get-buffer-process (window-buffer (workbench--project-ai-window)))))))'

        assert_true "Tab reaches the tests and refresh keeps the selected row after redisplay" \
            '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
               (set-buffer (window-buffer))
               (let ((steps 0))
                 (while (and (< steps 8)
                             (not (eq :relatedTests (car (get-text-property (point) (quote workbench-row))))))
                   (execute-kbd-macro (kbd "<tab>"))
                   (cl-incf steps))
                 (execute-kbd-macro (kbd "6 n"))
                 (redisplay t)
                 (let ((row (get-text-property (point) (quote workbench-row))))
                   (execute-kbd-macro (kbd "g"))
                   (workbench-test-await-trace)
                   (redisplay t)
                   (and (eq :relatedTests (car row))
                        (equal row (get-text-property (point) (quote workbench-row)))
                        (pos-visible-in-window-p (point))))))'

        assert_true "y copies the scoped review request without code or a live grant" \
            '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
               (set-buffer (window-buffer))
               (let ((kill-ring nil) (interprogram-cut-function nil))
                 (execute-kbd-macro (kbd "y"))
                 (and (string-search "doom/modules/tools/editor-context.el" (car kill-ring))
                      (string-search "workbench-context--selection" (car kill-ring))
                      (string-search "workbench/preview-ai-context" (car kill-ring))
                      (not (string-search "unsaved draft" (car kill-ring)))
                      (not workbench-context--share))))'

        assert_true "t accepts the selected test as a new target" \
            '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
               (set-buffer (window-buffer))
               (let ((name (nth 1 (get-text-property (point) (quote workbench-row)))))
                 (execute-kbd-macro (kbd "t RET"))
                 (workbench-test-await-trace)
                 (and (string-prefix-p "test/" name)
                      (equal name (plist-get (plist-get workbench-trace--data :target) :name)))))'
    else
        assert_true "an unconfigured Trace explains setup without installing anything" \
            '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
               (set-buffer (window-buffer))
               (let ((deadline (+ 3 (float-time))))
                 (while (and (gethash (current-buffer) workbench-async--processes)
                             (< (float-time) deadline))
                   (accept-process-output nil 0.05)))
               (and (not workbench-trace--data)
                    (or (string-search "just setup-trace" (buffer-string))
                        (string-search "Node.js 22" (buffer-string))) t))'
    fi
    assert_true "q cancels a new trace and preserves the source and agent" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (select-window (get-buffer-window (workbench-trace--buffer)))
           (let ((view (current-buffer)) (source (get-file-buffer
                 (expand-file-name "doom/modules/tools/editor-context.el" (getenv "WORKBENCH_TEST_ROOT")))))
             (unwind-protect
                 (progn
                   (execute-kbd-macro (kbd "g q"))
                   (and (not (buffer-live-p view))
                        (not (gethash view workbench-async--processes))
                        (not workbench-context--share)
                        (buffer-modified-p source)
                        (process-live-p workbench-test-trace-agent) t))
               (when (buffer-live-p source)
                 (with-current-buffer source (set-buffer-modified-p nil)))
               (setq workbench-trace-program nil)
               (+workspace-switch "AI")
               (+workspace-kill "trace-test" t))))'
}

test_chiasmus() {
    info "── Chiasmus workspace popup ──"
    assert_true "Graph is on demand and keeps the Trace and cancel bindings" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (and (not (featurep (quote workbench-chiasmus)))
                (eq (key-binding (kbd "C-S-g")) (quote workbench/toggle-chiasmus))
                (eq (key-binding (kbd "C-g")) (quote doom/escape))))'
    [[ -f "$REPO_ROOT/tools/chiasmus/node_modules/chiasmus/dist/mcp-server.js" ]] || return 0
    local TIMEOUT=45
    assert_true "Ctrl-Shift-G opens the folder map, Evil pans, follows a link and returns to source context" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (setq workbench-test-graph-origin (+workspace-current-name))
           (+workspace-switch "graph-test" t)
           (find-file (expand-file-name "doom/modules/tools/terminals.el" (getenv "WORKBENCH_TEST_ROOT")))
           (goto-char (point-min))
           (search-forward "defun workbench--popup-terminal-buffer-name")
           (backward-char 3)
           (setq workbench-test-graph-editor (selected-window)
                 workbench-test-graph-peer (split-window-below)
                 workbench-trace-program (getenv "WORKBENCH_TEST_LAUNCHER"))
           (set-window-buffer workbench-test-graph-peer (get-buffer-create "*scratch*"))
           (execute-kbd-macro (kbd "C-S-g"))
           (setq workbench-test-graph-buffer (current-buffer))
           (with-timeout (27 (error "Chiasmus did not finish"))
             (while (gethash workbench-test-graph-buffer workbench-async--processes)
               (accept-process-output nil 0.05)))
           (setq workbench-test-graph-data (plist-get workbench-chiasmus--page :graph))
           (load (expand-file-name "~/bin/chiasmus-steps.el") nil t)
           (and (one-window-p) (wb-graph-check-map)
                (eq (plist-get workbench-chiasmus--page :level) (quote function))
                (equal (plist-get (plist-get workbench-chiasmus--page :target) :name)
                       "workbench--popup-terminal-buffer-name")
                (not workbench-context--share)
                (progn (execute-kbd-macro (kbd "<backspace> <backspace> <backspace>"))
                       (eq (plist-get workbench-chiasmus--page :level) (quote repo)))
                (progn (execute-kbd-macro (kbd "RET RET"))
                       (eq (plist-get workbench-chiasmus--page :level) (quote file)))
                (progn (execute-kbd-macro (kbd "RET i <tab>"))
                       (eq (plist-get workbench-chiasmus--page :section) (quote :direct)))
                (progn (execute-kbd-macro (kbd "i i j v"))
                       (and (not workbench-graph--display)
                            (string-search "Candidate tests" (buffer-string))))
                (progn (execute-kbd-macro (kbd "v")) (redisplay t)
                       (if (not (workbench-graph-fit (workbench-graph--geometry (selected-window))))
                           t
                         (progn
                           (wb-graph-flow-event (quote mouse-1) (quote function))
                           (eq (plist-get workbench-chiasmus--page :level) (quote function)))))))'

    assert_true "q restores both editor panes, SPC a g resumes and RET visits a test" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (set-buffer (window-buffer))
           (unless (eq (plist-get workbench-chiasmus--page :level) (quote impact))
             (execute-kbd-macro (kbd "i")))
           (let ((selected (plist-get workbench-chiasmus--page :choice)))
             (execute-kbd-macro (kbd "q"))
             (and selected (eq workbench-test-graph-editor (selected-window))
                  (window-live-p workbench-test-graph-peer)
                  (eq (key-binding (kbd "SPC a t")) (quote workbench/trace))
                  (progn (execute-kbd-macro (kbd "SPC a g"))
                         (eq (current-buffer) workbench-test-graph-buffer))
                  (eq selected (plist-get workbench-chiasmus--page :choice))
                  (eq workbench-test-graph-data (plist-get workbench-chiasmus--page :graph))
                  (progn (execute-kbd-macro (kbd "RET"))
                         (and (equal (file-relative-name buffer-file-name (getenv "WORKBENCH_TEST_ROOT"))
                                     (plist-get selected :file))
                              (= (line-number-at-pos) (plist-get selected :line))
                              (looking-at-p "(ert-deftest"))))))'

    assert_true "Chiasmus observes one real callback, distinguishes all three types and clears the run" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (set-buffer (window-buffer))
           (wb-graph-check-evidence))'

    assert_true "Chiasmus imports an explicit Python run and retires the evidence on refresh" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (set-buffer (window-buffer))
           (wb-graph-check-python))'

    assert_true "Chiasmus expands a five-file call path, reads a middle card and restores the pinned start" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (set-buffer (window-buffer))
           (wb-graph-check-flow))'

    assert_true "Chiasmus follows file starts and ends, zooms independently and opens the same card across views" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (set-buffer (window-buffer))
           (wb-graph-check-file-flow))'

    if [[ -d "$HOME/orders" ]]; then
        assert_true "Data Flow traces a mixed SQL and Python column, isolates impact and visits the saved definition" \
            '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
               (set-buffer (window-buffer))
               (wb-graph-check-data))'
    fi

    assert_true "Closing the workspace discards its graph without starting another service" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (+workspace-switch workbench-test-graph-origin)
           (+workspace-kill "graph-test" t)
           (setq workbench-trace-program nil workbench-test-graph-data nil)
           (and (not (buffer-live-p workbench-test-graph-buffer))
                (not (gethash workbench-test-graph-buffer workbench-async--processes))
                (not workbench-context--share)))'
}
