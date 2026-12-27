# shellcheck shell=bash
# Sourced by test/run-behaviour-tests.sh in the disposable test environment.

test_trace() {
    info "── Local feature trace ──"
    assert_true "SPC a t opens Trace beside the project agent without sharing" \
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
             (execute-kbd-macro (kbd "SPC a t"))
             (and (eq major-mode (quote workbench-trace-mode))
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
                        (progn (execute-kbd-macro (kbd "n o"))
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
               (+workspace-switch "ai")
               (+workspace-kill "trace-test" t))))'
}
