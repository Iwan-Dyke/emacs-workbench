;;; test/unit/test-terminals.el --- Unit tests for tools/terminals.el -*- lexical-binding: t; -*-

(require 'test-helper)

;; Stub workbench--project-root before loading the module
(unless (fboundp 'workbench--project-root)
  (defun workbench--project-root () default-directory))

(workbench-test-load-module "modules/tools/terminals")
(workbench-test-load-module "modules/workflows/coding")

(defun workbench-test--popup-vterm (buffer)
  "Give BUFFER the mode and ownership of a popup terminal."
  (with-current-buffer buffer
    (setq major-mode 'vterm-mode workbench--workspace-buffer-role "workbench-popup-term")))

;;; Terminal sizing

(ert-deftest popup-terminal/resize-honours-the-process-sizing-function ()
  "Use the terminal's settings and all windows showing a shared pty."
  (save-window-excursion
    (with-temp-buffer
      (let* ((buffer (current-buffer))
             (proc (make-pipe-process :name "shared-pty" :buffer buffer :noquery t))
             (a (selected-window))
             (b (split-window-below))
             seen applied)
        (set-window-buffer a buffer)
        (set-window-buffer b buffer)
        (process-put proc 'adjust-window-size-function
                     (lambda (process windows)
                       (should (eq process proc))
                       (should (eq (current-buffer) buffer))
                       (setq seen windows)
                       (cons 31 12)))
        (cl-letf (((symbol-function 'set-process-window-size)
                   (lambda (process height width)
                     (setq applied (list process height width)))))
          (workbench--vterm-resize buffer b)
          (should (memq a seen))
          (should (memq b seen))
          (should (equal applied (list proc 12 31)))
          ;; vterm declines the resize in copy mode.
          (setq applied nil)
          (process-put proc 'adjust-window-size-function #'ignore)
          (workbench--vterm-resize buffer a)
          (should-not applied)
          (set-window-buffer b (get-buffer-create "*scratch*"))
          (process-put proc 'adjust-window-size-function
                       (lambda (&rest _) (ert-fail "Window already reassigned")))
          (workbench--vterm-resize buffer b))))))

(ert-deftest popup-terminal/resize-debounces-per-frame ()
  (let ((pending (make-hash-table))
        cancelled)
    (cl-letf (((symbol-function 'run-with-idle-timer)
               (lambda (delay _repeat _callback &rest _args)
                 (should (= delay 0.05))
                 (timer-create)))
              ((symbol-function 'frame-parameter)
               (lambda (frame _) (gethash frame pending)))
              ((symbol-function 'set-frame-parameter)
               (lambda (frame _ value) (puthash frame value pending)))
              ((symbol-function 'cancel-timer)
               (lambda (timer) (push timer cancelled))))
      (workbench--sync-vterm-size 'a)
      (let ((first (gethash 'a pending)))
        (should (timerp first))
        (workbench--sync-vterm-size 'b)
        (should-not cancelled)
        (workbench--sync-vterm-size 'a)
        (should (equal cancelled (list first)))
        (should (timerp (gethash 'b pending)))
        (should-not (eq (gethash 'a pending) first))))))

;;; Buffer naming

(ert-deftest popup-terminal/buffer-name-includes-workspace ()
  "Buffer name includes the current workspace name."
  (let ((workbench-test--current-workspace "project-a"))
    (should (equal (workbench--popup-terminal-buffer-name)
                   "*workbench-popup-term:project-a*"))))

(ert-deftest popup-terminal/different-workspaces-get-different-buffers ()
  "Different workspaces produce different buffer names."
  (let ((workbench-test--current-workspace "ws-one"))
    (let ((name-one (workbench--popup-terminal-buffer-name)))
      (let ((workbench-test--current-workspace "ws-two"))
        (should-not (equal name-one (workbench--popup-terminal-buffer-name)))))))

(ert-deftest popup-terminal/buffer-name-with-spaces-in-workspace ()
  "Workspace names can contain spaces — buffer name should still work."
  (let ((workbench-test--current-workspace "my project"))
    (should (equal (workbench--popup-terminal-buffer-name)
                   "*workbench-popup-term:my project*"))))

(ert-deftest popup-terminal/buffer-name-with-special-chars ()
  "Workspace names with special chars shouldn't break buffer lookup."
  (let ((workbench-test--current-workspace "feat/DPT-42"))
    (should (equal (workbench--popup-terminal-buffer-name)
                   "*workbench-popup-term:feat/DPT-42*"))))

;;; ── Toggle on (show) ───────────────────────────────────────────────────────

(ert-deftest popup-terminal/toggle-on-stores-config ()
  "Toggling on stores window config in the hash table."
  (let ((workbench--popup-terminal-configs (make-hash-table :test 'equal))
        (workbench-test--current-workspace "alpha"))
    (cl-letf (((symbol-function 'workbench--popup-terminal-showing-p) (lambda () nil))
              ((symbol-function 'delete-other-windows) #'ignore)
              ((symbol-function 'workbench--popup-terminal-buffer)
               (lambda () (get-buffer-create "*workbench-popup-term:alpha*"))))
      (workbench/toggle-popup-terminal)
      (should (gethash (workbench-popup-key "alpha") workbench--popup-terminal-configs))
      (kill-buffer "*workbench-popup-term:alpha*"))))

(ert-deftest popup-terminal/toggle-on-creates-buffer ()
  "Toggling on creates the workspace-named buffer."
  (let ((workbench--popup-terminal-configs (make-hash-table :test 'equal))
        (workbench-test--current-workspace "alpha"))
    (cl-letf (((symbol-function 'workbench--popup-terminal-showing-p) (lambda () nil))
              ((symbol-function 'delete-other-windows) #'ignore)
              ((symbol-function 'workbench--popup-terminal-buffer)
               (lambda () (get-buffer-create "*workbench-popup-term:alpha*"))))
      (workbench/toggle-popup-terminal)
      (should (get-buffer "*workbench-popup-term:alpha*"))
      (kill-buffer "*workbench-popup-term:alpha*"))))

(ert-deftest popup-terminal/toggle-on-reuses-existing-buffer ()
  "Toggling on a second time reuses the same buffer, not a new one."
  (let ((workbench--popup-terminal-configs (make-hash-table :test 'equal))
        (workbench-test--current-workspace "alpha")
        (buf (get-buffer-create "*workbench-popup-term:alpha*")))
    (unwind-protect
        (progn
          (workbench-test--popup-vterm buf)
          (make-pipe-process :name "test-terminal" :buffer buf :noquery t)
          (cl-letf (((symbol-function 'workbench--popup-terminal-showing-p) (lambda () nil))
                    ((symbol-function 'delete-other-windows) #'ignore))
            (workbench/toggle-popup-terminal)
            ;; Should still be the same buffer object
            (should (eq (get-buffer "*workbench-popup-term:alpha*") buf))))
      (kill-buffer buf))))

(ert-deftest popup-terminal/toggle-with-stale-entry-takes-hide-branch ()
  "If hash entry exists but popup isn't showing, toggle treats it as hide.
The stale entry is removed so next toggle will cleanly show."
  (let ((workbench--popup-terminal-configs (make-hash-table :test 'equal))
        (workbench-test--current-workspace "test"))
    (let ((buf (get-buffer-create "*workbench-popup-term:test*"))
          (sentinel-value 'i-am-a-stale-config))
      (unwind-protect
          (cl-letf (((symbol-function 'workbench--popup-terminal-showing-p) (lambda () nil))
                    ((symbol-function 'workbench--popup-terminal-buffer) (lambda () buf))
                    ((symbol-function 'delete-other-windows) #'ignore)
                    ((symbol-function 'switch-to-buffer) #'ignore))
            ;; Pre-existing entry (stale — popup not actually visible)
            (puthash (workbench-popup-key "test") sentinel-value workbench--popup-terminal-configs)
            ;; Toggle detects stale entry via or-condition and takes hide branch
            (workbench/toggle-popup-terminal)
            ;; Entry is removed (cleaned up)
            (should-not (gethash (workbench-popup-key "test") workbench--popup-terminal-configs)))
        (kill-buffer buf)))))

(ert-deftest popup-terminal/double-toggle-on-clears-stale-entry ()
  "If showing-p returns nil but a hash entry exists, the second toggle
takes the hide branch and clears the entry (not the show branch)."
  (let ((workbench--popup-terminal-configs (make-hash-table :test 'equal))
        (workbench-test--current-workspace "test"))
    (let ((buf (get-buffer-create "*workbench-popup-term:test*")))
      (unwind-protect
          (cl-letf (((symbol-function 'workbench--popup-terminal-showing-p) (lambda () nil))
                    ((symbol-function 'workbench--popup-terminal-buffer) (lambda () buf))
                    ((symbol-function 'delete-other-windows) #'ignore)
                    ((symbol-function 'switch-to-buffer) #'ignore))
            ;; First toggle-on: saves config and shows popup
            (workbench/toggle-popup-terminal)
            (let ((first-config (gethash (workbench-popup-key "test") workbench--popup-terminal-configs)))
              (should first-config)
              ;; Second toggle with showing-p still nil (simulating stale state):
              ;; the or-condition detects the hash entry and takes hide branch
              (workbench/toggle-popup-terminal)
              ;; Entry is cleared (hide branch remhashes it)
              (should-not (gethash (workbench-popup-key "test") workbench--popup-terminal-configs))))
        (kill-buffer buf)))))

;;; ── Toggle off (hide) ──────────────────────────────────────────────────────

(ert-deftest popup-terminal/toggle-off-removes-config ()
  "Toggling off removes the workspace entry from the hash table."
  (let ((workbench--popup-terminal-configs (make-hash-table :test 'equal))
        (workbench-test--current-workspace "alpha"))
    ;; Pre-populate as if the popup is active
    (puthash (workbench-popup-key "alpha") (current-window-configuration) workbench--popup-terminal-configs)
    (cl-letf (((symbol-function 'workbench--popup-terminal-showing-p) (lambda () t)))
      (workbench/toggle-popup-terminal)
      (should-not (gethash (workbench-popup-key "alpha") workbench--popup-terminal-configs)))))

(ert-deftest popup-terminal/toggle-off-restores-layout ()
  "Toggling off calls set-window-configuration with the saved config."
  (let ((workbench--popup-terminal-configs (make-hash-table :test 'equal))
        (workbench-test--current-workspace "alpha")
        (restored nil)
        (saved-config (current-window-configuration)))
    (puthash (workbench-popup-key "alpha") saved-config workbench--popup-terminal-configs)
    (cl-letf (((symbol-function 'workbench--popup-terminal-showing-p) (lambda () t))
              ((symbol-function 'set-window-configuration)
               (lambda (c) (setq restored c))))
      (workbench/toggle-popup-terminal)
      (should (eq restored saved-config)))))

(ert-deftest popup-terminal/toggle-off-with-lost-layout-really-hides-the-window ()
  (save-window-excursion
    (let* ((workbench--popup-terminal-configs (make-hash-table :test 'equal))
           (workbench-test--current-workspace "orphan")
           (buffer (get-buffer-create (workbench--popup-terminal-buffer-name))))
      (unwind-protect
          (progn
            (workbench-test--popup-vterm buffer)
            (switch-to-buffer buffer)
            (should (workbench--popup-terminal-showing-p))
            (workbench/toggle-popup-terminal)
            (should-not (get-buffer-window buffer))
            (should (buffer-live-p buffer)))
        (kill-buffer buffer)))))

(ert-deftest popup-terminal/toggle-off-with-nil-config-buries-buffer ()
  "If hash entry is nil (cleared by stale check), toggle-off falls through
to bury-buffer path."
  (let ((workbench--popup-terminal-configs (make-hash-table :test 'equal))
        (workbench-test--current-workspace "test")
        (buried nil))
    (let ((buf (get-buffer-create "*workbench-popup-term:test*")))
      (unwind-protect
          (cl-letf (((symbol-function 'workbench--popup-terminal-showing-p) (lambda () t))
                    ((symbol-function 'bury-buffer) (lambda (&optional _) (setq buried t)))
                    ((symbol-function 'other-buffer) (lambda (&rest _) (current-buffer)))
                    ((symbol-function 'switch-to-buffer) #'ignore))
            (workbench/toggle-popup-terminal)
            ;; Should have attempted to bury
            (should buried))
        (kill-buffer buf)))))

(ert-deftest popup-terminal/toggle-off-config-from-different-frame-buries ()
  "If saved config belongs to a frame that no longer exists, falls through
to bury-buffer path instead of crashing."
  (let ((workbench--popup-terminal-configs (make-hash-table :test 'equal))
        (workbench-test--current-workspace "test")
        (buried nil))
    ;; Store a non-window-configuration value (simulating stale frame reference)
    (puthash (workbench-popup-key "test") 'not-a-window-config workbench--popup-terminal-configs)
    (let ((buf (get-buffer-create "*workbench-popup-term:test*")))
      (unwind-protect
          (cl-letf (((symbol-function 'workbench--popup-terminal-showing-p) (lambda () t))
                    ((symbol-function 'bury-buffer) (lambda (&optional _) (setq buried t)))
                    ((symbol-function 'other-buffer) (lambda (&rest _) (current-buffer)))
                    ((symbol-function 'switch-to-buffer) #'ignore))
            (workbench/toggle-popup-terminal)
            ;; Config removed from hash
            (should-not (gethash (workbench-popup-key "test") workbench--popup-terminal-configs))
            ;; Bury path taken
            (should buried))
        (kill-buffer buf)))))

;;; ── Stale state clearing ───────────────────────────────────────────────────

(ert-deftest popup-terminal/clear-stale-removes-orphaned-entry ()
  "Clear-stale removes hash entry when popup buffer is not visible."
  (let ((workbench--popup-terminal-configs (make-hash-table :test 'equal))
        (workbench-test--current-workspace "alpha"))
    ;; Entry exists but no buffer is visible (simulating persp overwrite)
    (puthash (workbench-popup-key "alpha") (current-window-configuration) workbench--popup-terminal-configs)
    (workbench--popup-terminal-clear-stale)
    (should-not (gethash (workbench-popup-key "alpha") workbench--popup-terminal-configs))))

(ert-deftest popup-terminal/clear-stale-keeps-active-entry ()
  "Clear-stale preserves hash entry when popup buffer is actually displayed."
  (let ((workbench--popup-terminal-configs (make-hash-table :test 'equal))
        (workbench-test--current-workspace "alpha")
        (buf (get-buffer-create "*workbench-popup-term:alpha*")))
    (unwind-protect
        (progn
          (puthash (workbench-popup-key "alpha") (current-window-configuration) workbench--popup-terminal-configs)
          (workbench-test--popup-vterm buf)
          (set-window-buffer (selected-window) buf)
          (workbench--popup-terminal-clear-stale)
          (should (gethash (workbench-popup-key "alpha") workbench--popup-terminal-configs)))
      (kill-buffer buf))))

(ert-deftest popup-terminal/clear-stale-no-entry-is-noop ()
  "Clear-stale does nothing when there's no entry for the current workspace."
  (let ((workbench--popup-terminal-configs (make-hash-table :test 'equal))
        (workbench-test--current-workspace "alpha"))
    ;; No entry exists — should not error
    (workbench--popup-terminal-clear-stale)
    (should (= 0 (hash-table-count workbench--popup-terminal-configs)))))

(ert-deftest popup-terminal/clear-stale-when-buffer-killed ()
  "If the popup buffer was killed (vterm exited), stale check should clear the entry."
  (let ((workbench--popup-terminal-configs (make-hash-table :test 'equal))
        (workbench-test--current-workspace "test"))
    (puthash (workbench-popup-key "test") (current-window-configuration) workbench--popup-terminal-configs)
    ;; Buffer doesn't exist at all
    (should-not (get-buffer "*workbench-popup-term:test*"))
    (workbench--popup-terminal-clear-stale)
    ;; Entry should be cleared
    (should-not (gethash (workbench-popup-key "test") workbench--popup-terminal-configs))))

(ert-deftest popup-terminal/clear-stale-buffer-exists-but-not-in-window ()
  "Buffer is live but not displayed in any window — entry should be cleared."
  (let ((workbench--popup-terminal-configs (make-hash-table :test 'equal))
        (workbench-test--current-workspace "test"))
    (puthash (workbench-popup-key "test") (current-window-configuration) workbench--popup-terminal-configs)
    (let ((buf (get-buffer-create "*workbench-popup-term:test*")))
      (unwind-protect
          (progn
            ;; Buffer exists but not in any window (bury it)
            (bury-buffer buf)
            (workbench--popup-terminal-clear-stale)
            (should-not (gethash (workbench-popup-key "test") workbench--popup-terminal-configs)))
        (kill-buffer buf)))))

(ert-deftest popup-terminal/clear-stale-preserves-when-buffer-in-window ()
  "If popup buffer IS visible in a window, entry should be preserved."
  (let ((workbench--popup-terminal-configs (make-hash-table :test 'equal))
        (workbench-test--current-workspace "test"))
    (puthash (workbench-popup-key "test") (current-window-configuration) workbench--popup-terminal-configs)
    (let ((buf (get-buffer-create "*workbench-popup-term:test*")))
      (unwind-protect
          (progn
            (workbench-test--popup-vterm buf)
            (set-window-buffer (selected-window) buf)
            (workbench--popup-terminal-clear-stale)
            ;; Entry preserved because buffer is visible
            (should (gethash (workbench-popup-key "test") workbench--popup-terminal-configs)))
        (kill-buffer buf)))))

;;; ── Frame cleanup ──────────────────────────────────────────────────────────

(ert-deftest popup-terminal/clear-frame-removes-matching-entries ()
  "Clear-frame removes entries whose config belongs to the given frame."
  (let ((workbench--popup-terminal-configs (make-hash-table :test 'equal))
        (frame (selected-frame)))
    ;; current-window-configuration belongs to selected-frame
    (puthash (workbench-popup-key "ws-a") (current-window-configuration) workbench--popup-terminal-configs)
    (puthash (workbench-popup-key "ws-b") (current-window-configuration) workbench--popup-terminal-configs)
    (workbench--popup-terminal-clear-frame frame)
    (should (= 0 (hash-table-count workbench--popup-terminal-configs)))))

(ert-deftest popup-terminal/clear-frame-preserves-other-frame-entries ()
  "Clear-frame only removes entries for the specified frame."
  (let ((workbench--popup-terminal-configs (make-hash-table :test 'equal)))
    ;; Store a real config (belongs to selected-frame)
    (puthash (workbench-popup-key "ws-a") (current-window-configuration) workbench--popup-terminal-configs)
    ;; Store a non-window-configuration value to simulate another frame's entry
    ;; (clear-frame checks window-configuration-p first)
    (puthash (workbench-popup-key "ws-other" (quote other-frame)) 'not-a-config workbench--popup-terminal-configs)
    (workbench--popup-terminal-clear-frame (selected-frame))
    ;; Only the selected frame was deleted.
    (should-not (gethash (workbench-popup-key "ws-a") workbench--popup-terminal-configs))
    (should (gethash (workbench-popup-key "ws-other" (quote other-frame)) workbench--popup-terminal-configs))))

;;; ── Cross-workspace isolation ──────────────────────────────────────────────

(ert-deftest popup-terminal/cross-workspace-state-is-independent ()
  "Popup state in workspace A is independent of workspace B."
  (let ((workbench--popup-terminal-configs (make-hash-table :test 'equal))
        (workbench-test--current-workspace "ws-A"))
    (cl-letf (((symbol-function 'workbench--popup-terminal-showing-p) (lambda () nil))
              ((symbol-function 'delete-other-windows) #'ignore)
              ((symbol-function 'workbench--popup-terminal-buffer)
               (lambda () (get-buffer-create (workbench--popup-terminal-buffer-name)))))
      ;; Toggle on in ws-A
      (workbench/toggle-popup-terminal)
      (should (gethash (workbench-popup-key "ws-A") workbench--popup-terminal-configs))
      ;; Switch to ws-B — ws-B should have no state
      (let ((workbench-test--current-workspace "ws-B"))
        (should-not (gethash (workbench-popup-key "ws-B") workbench--popup-terminal-configs))
        ;; Toggle on in ws-B
        (workbench/toggle-popup-terminal)
        (should (gethash (workbench-popup-key "ws-B") workbench--popup-terminal-configs))
        ;; ws-A state still intact
        (should (gethash (workbench-popup-key "ws-A") workbench--popup-terminal-configs))
        (kill-buffer "*workbench-popup-term:ws-B*")))
    (kill-buffer "*workbench-popup-term:ws-A*")))

(ert-deftest popup-terminal/toggling-off-in-one-ws-preserves-other ()
  "Toggling off in ws-A does not affect ws-B state."
  (let ((workbench--popup-terminal-configs (make-hash-table :test 'equal))
        (workbench-test--current-workspace "ws-A"))
    ;; Both workspaces have active popups
    (puthash (workbench-popup-key "ws-A") (current-window-configuration) workbench--popup-terminal-configs)
    (puthash (workbench-popup-key "ws-B") (current-window-configuration) workbench--popup-terminal-configs)
    (cl-letf (((symbol-function 'workbench--popup-terminal-showing-p) (lambda () t)))
      (workbench/toggle-popup-terminal)
      ;; ws-A cleared, ws-B still present
      (should-not (gethash (workbench-popup-key "ws-A") workbench--popup-terminal-configs))
      (should (gethash (workbench-popup-key "ws-B") workbench--popup-terminal-configs)))))

;;; ── Dead buffer handling ───────────────────────────────────────────────────

(ert-deftest popup-terminal/exited-process-restarts-and-preserves-scrollback ()
  (let* ((workbench-test--current-workspace "exited")
         (workbench--popup-terminal-buffers (make-hash-table :test 'equal))
         (old (get-buffer-create (workbench--popup-terminal-buffer-name)))
         replacement)
    (unwind-protect
        (progn
          (with-current-buffer old (insert "Last command output"))
          (workbench-test--popup-vterm old)
          (setq replacement (workbench--popup-terminal-buffer))
          (should (buffer-live-p replacement))
          (should-not (eq replacement old))
          (should (eq replacement (gethash (workbench-popup-key) workbench--popup-terminal-buffers)))
          (should (equal (buffer-name replacement) (workbench--popup-terminal-buffer-name)))
          (should (buffer-live-p old))
          (should (equal (with-current-buffer old (buffer-string)) "Last command output")))
      (when (buffer-live-p replacement) (kill-buffer replacement))
      (when (buffer-live-p old) (kill-buffer old)))))

(ert-deftest popup-terminal/a-visible-name-collision-stays-in-its-window ()
  (let ((workbench-test--current-workspace "writing")
        (workbench--popup-terminal-configs (make-hash-table :test 'equal)))
    (with-temp-buffer
      (rename-buffer (workbench--popup-terminal-buffer-name))
      (insert "Unrelated notes")
      (let ((notes (current-buffer)))
        (save-window-excursion
          (switch-to-buffer notes)
          (should-not (workbench--popup-terminal-showing-p))
          (should-error (workbench/toggle-popup-terminal) :type 'user-error)
          (should (eq (window-buffer) notes))
          (with-current-buffer notes (erase-buffer) (set-buffer-modified-p nil))
          (should-error (workbench/toggle-popup-terminal) :type 'user-error)
          (should (eq (window-buffer) notes))
          (should-not (gethash (workbench-popup-key) workbench--popup-terminal-configs)))))))

(ert-deftest popup-terminal/never-discard-a-name-collision ()
  (let* ((workbench-test--current-workspace "notes")
         (buffer (get-buffer-create (workbench--popup-terminal-buffer-name))))
    (unwind-protect
        (progn
          (with-current-buffer buffer (insert "Draft"))
          (should-error (workbench--popup-terminal-buffer) :type 'user-error)
          (should (buffer-live-p buffer))
          (should (equal (with-current-buffer buffer (buffer-string)) "Draft")))
      (when (buffer-live-p buffer) (kill-buffer buffer)))))

(ert-deftest popup-terminal/dead-buffer-not-in-vterm-mode-gets-recreated ()
  "If buffer exists but isn't in vterm-mode, it's killed and a fresh one created."
  (let ((workbench-test--current-workspace "test"))
    (cl-letf (((symbol-function 'workbench--project-root) (lambda () "/tmp/")))
      (let ((buf (get-buffer-create "*workbench-popup-term:test*")))
        (unwind-protect
            (progn
              ;; Buffer exists in fundamental-mode (simulating dead vterm)
              (with-current-buffer buf
                (should-not (derived-mode-p 'vterm-mode)))
              ;; popup-terminal-buffer should kill the old and return a fresh buffer
              (let ((result (workbench--popup-terminal-buffer)))
                ;; Old buffer was killed, new one created with same name
                (should-not (eq result buf))
                (should (buffer-live-p result))
                (should (equal (buffer-name result) "*workbench-popup-term:test*"))
                ;; directory is set correctly
                (with-current-buffer result
                  (should (equal default-directory "/tmp/")))
                (kill-buffer result)))
          ;; Cleanup (in case test fails early)
          (when (get-buffer "*workbench-popup-term:test*")
            (kill-buffer "*workbench-popup-term:test*")))))))

(ert-deftest popup-terminal/killed-buffer-creates-fresh ()
  "After buffer is killed, next toggle creates a fresh one."
  (let ((workbench-test--current-workspace "test"))
    (cl-letf (((symbol-function 'workbench--project-root) (lambda () "/tmp/")))
      ;; Create and kill
      (let ((buf (get-buffer-create "*workbench-popup-term:test*")))
        (kill-buffer buf))
      ;; Now get-buffer returns nil, so popup-terminal-buffer creates fresh
      (let ((result (workbench--popup-terminal-buffer)))
        (unwind-protect
            (progn
              (should (buffer-live-p result))
              (should (equal (buffer-name result) "*workbench-popup-term:test*")))
          (kill-buffer result))))))

(ert-deftest popup-terminal/toggle-after-vterm-error-clears-stale-entry ()
  "When vterm-mode errors, toggle restores saved layout and clears hash entry.
The condition-case inside the show branch handles the error: it restores the
saved window config and signals user-error so the user sees a clean message."
  (let ((workbench--popup-terminal-configs (make-hash-table :test 'equal))
        (workbench-test--current-workspace "test")
        (vterm-mode-calls 0)
        (config-restored nil))
    (cl-letf (((symbol-function 'workbench--popup-terminal-showing-p) (lambda () nil))
              ((symbol-function 'workbench--project-root) (lambda () "/tmp/"))
              ((symbol-function 'delete-other-windows) #'ignore)
              ((symbol-function 'switch-to-buffer) #'ignore)
              ((symbol-function 'set-window-configuration)
               (lambda (_c) (setq config-restored t)))
              ;; vterm-mode fails (simulating missing libvterm)
              ((symbol-function 'vterm-mode)
               (lambda () (cl-incf vterm-mode-calls) (error "vterm needs libvterm"))))
      ;; Toggle attempt — vterm-mode errors, condition-case catches it
      (condition-case nil
          (workbench/toggle-popup-terminal)
        (user-error nil))
      ;; vterm-mode was called once
      (should (= vterm-mode-calls 1))
      ;; Hash entry was cleared by the error handler (restored config)
      (should-not (gethash (workbench-popup-key "test") workbench--popup-terminal-configs))
      ;; Window config was restored
      (should config-restored))
    ;; Cleanup
    (when (get-buffer "*workbench-popup-term:test*")
      (kill-buffer "*workbench-popup-term:test*"))))

;;; ── Edge cases (showing-p, rapid toggle, special chars) ────────────────────

(ert-deftest popup-terminal/showing-p-false-when-popup-not-in-window ()
  "showing-p returns nil when popup buffer exists but is not displayed."
  (let ((workbench-test--current-workspace "test"))
    (let ((buf (get-buffer-create "*workbench-popup-term:test*")))
      (unwind-protect
          (progn
            ;; Popup buffer exists and is live, but we're in a different buffer
            (with-current-buffer (get-buffer-create "*other*")
              ;; showing-p should be nil because popup is not in any window
              (should-not (workbench--popup-terminal-showing-p))))
        (kill-buffer buf)
        (when (get-buffer "*other*") (kill-buffer "*other*"))))))

(ert-deftest popup-terminal/showing-p-true-when-popup-in-window ()
  "showing-p returns t when popup buffer is visible in a window."
  (let ((workbench-test--current-workspace "test"))
    (let ((buf (get-buffer-create "*workbench-popup-term:test*")))
      (unwind-protect
          (progn
            (workbench-test--popup-vterm buf)
            (set-window-buffer (selected-window) buf)
            (should (workbench--popup-terminal-showing-p)))
        (kill-buffer buf)))))

(ert-deftest popup-terminal/showing-p-detects-visible-popup-from-other-buffer ()
  "showing-p detects popup in window even when current-buffer is different."
  (let ((workbench-test--current-workspace "test"))
    (let ((buf (get-buffer-create "*workbench-popup-term:test*")))
      (unwind-protect
          (progn
            (workbench-test--popup-vterm buf)
            (set-window-buffer (selected-window) buf)
            ;; But switch current-buffer to something else (simulating focus move)
            (with-current-buffer (get-buffer-create "*other*")
              ;; showing-p SHOULD return t because the popup is visible in a window
              (should (workbench--popup-terminal-showing-p))))
        (kill-buffer buf)
        (when (get-buffer "*other*") (kill-buffer "*other*"))))))

(ert-deftest popup-terminal/rapid-toggle-on-off-restores-clean-state ()
  "Toggle on then immediately off should leave no hash entry."
  (let ((workbench--popup-terminal-configs (make-hash-table :test 'equal))
        (workbench-test--current-workspace "test")
        (showing nil))
    (let ((buf (get-buffer-create "*workbench-popup-term:test*")))
      (unwind-protect
          (cl-letf (((symbol-function 'workbench--popup-terminal-showing-p)
                     (lambda () showing))
                    ((symbol-function 'workbench--popup-terminal-buffer)
                     (lambda () buf))
                    ((symbol-function 'delete-other-windows) #'ignore)
                    ((symbol-function 'switch-to-buffer) #'ignore))
            ;; Toggle on
            (workbench/toggle-popup-terminal)
            (should (gethash (workbench-popup-key "test") workbench--popup-terminal-configs))
            ;; Now popup is "showing"
            (setq showing t)
            ;; Toggle off
            (workbench/toggle-popup-terminal)
            (should-not (gethash (workbench-popup-key "test") workbench--popup-terminal-configs)))
        (kill-buffer buf)))))

(ert-deftest popup-terminal/toggle-with-stale-hash-clears-entry ()
  "If hash entry exists from a stale state, toggle takes hide branch and clears it."
  (let ((workbench--popup-terminal-configs (make-hash-table :test 'equal))
        (workbench-test--current-workspace "test")
        (original-config 'original-saved-config))
    ;; Simulate: a previous toggle saved config
    (puthash (workbench-popup-key "test") original-config workbench--popup-terminal-configs)
    (cl-letf (((symbol-function 'workbench--popup-terminal-showing-p) (lambda () nil))
              ((symbol-function 'workbench--popup-terminal-buffer)
               (lambda () (get-buffer-create "*test-term*")))
              ((symbol-function 'delete-other-windows) #'ignore)
              ((symbol-function 'switch-to-buffer) #'ignore))
      (workbench/toggle-popup-terminal)
      ;; The or-condition detects the hash entry and takes hide branch
      (should-not (gethash (workbench-popup-key "test") workbench--popup-terminal-configs))
      (when (get-buffer "*test-term*") (kill-buffer "*test-term*")))))

;;; ── Regression tests ────────────────────────────────────────────────────────

(ert-deftest popup-terminal/regression-open-terminal-workspace-uses-project-root ()
  "FIXED: open-terminal-workspace now uses current project root."
  (let ((default-directory "/tmp/test-project/")
        (vterm-dir nil))
    (cl-letf (((symbol-function '+workspace/new) #'ignore)
              ((symbol-function 'workbench--popup-terminal-sensible-root)
               (lambda () "/tmp/test-project/"))
              ((symbol-function 'vterm)
               (lambda (_name)
                 (setq vterm-dir default-directory)
                 (get-buffer-create "*terminal*"))))
      (workbench/open-terminal-workspace)
      (should (equal vterm-dir "/tmp/test-project/"))
      (when (get-buffer "*terminal*") (kill-buffer "*terminal*")))))

;;; ── Primary window selection ───────────────────────────────────────────────

(ert-deftest popup-terminal/primary-window-prefers-non-dedicated ()
  "Primary window finder skips dedicated windows (e.g. Treemacs)."
  ;; In batch Emacs we only have one window, so we test the function's logic
  ;; by checking it returns the selected window when it's not dedicated
  (let ((win (selected-window)))
    (set-window-dedicated-p win nil)
    (with-current-buffer (get-buffer-create "*test-code*")
      (set-window-buffer win (current-buffer))
      (should (eq (workbench--popup-terminal-primary-window) win)))
    (kill-buffer "*test-code*")))

(ert-deftest popup-terminal/primary-window-skips-vterm-buffers ()
  "Primary window finder skips windows showing vterm buffers (AI panes)."
  (let ((win (selected-window))
        (buf (get-buffer-create "*project-kiro:test*")))
    (unwind-protect
        (progn
          (set-window-buffer win buf)
          (set-window-dedicated-p win nil)
          ;; Since this is the only window, primary-window falls back to selected
          ;; but would not PREFER it. With one window there's no alternative.
          (let ((result (workbench--popup-terminal-primary-window)))
            ;; Should still return a window (fallback)
            (should (window-live-p result))))
      (kill-buffer buf))))

(ert-deftest popup-terminal/primary-window-skips-popup-term-buffers ()
  "Primary window finder skips windows showing the popup terminal itself."
  (let ((win (selected-window))
        (buf (get-buffer-create "*workbench-popup-term:test*")))
    (unwind-protect
        (progn
          (set-window-buffer win buf)
          (set-window-dedicated-p win nil)
          (let ((result (workbench--popup-terminal-primary-window)))
            ;; Falls back to selected window since there's no alternative
            (should (window-live-p result))))
      (kill-buffer buf))))

(ert-deftest popup-terminal/toggle-on-from-dedicated-window-works ()
  "Toggle-on handles dedicated windows (Treemacs) by selecting a non-dedicated
window first, then clearing dedication after delete-other-windows."
  (let ((workbench--popup-terminal-configs (make-hash-table :test 'equal))
        (workbench-test--current-workspace "test")
        (delete-called nil)
        (switched-to nil)
        (dedication-cleared nil))
    (let ((buf (get-buffer-create "*workbench-popup-term:test*")))
      (unwind-protect
          (progn
            ;; Mark current window as dedicated (simulating Treemacs)
            (set-window-dedicated-p (selected-window) t)
            (cl-letf (((symbol-function 'workbench--popup-terminal-showing-p) (lambda () nil))
                      ((symbol-function 'delete-other-windows)
                       (lambda () (setq delete-called t)))
                      ((symbol-function 'workbench--popup-terminal-buffer) (lambda () buf))
                      ((symbol-function 'switch-to-buffer)
                       (lambda (b) (setq switched-to b)))
                      ((symbol-function 'set-window-dedicated-p)
                       (lambda (win val)
                         (when (not val) (setq dedication-cleared t)))))
              (workbench/toggle-popup-terminal)
              ;; Should have cleared dedication so switch-to-buffer works
              (should dedication-cleared)
              ;; Should have attempted to show the terminal
              (should (eq switched-to buf))))
        ;; Cleanup
        (set-window-dedicated-p (selected-window) nil)
        (kill-buffer buf)))))

(ert-deftest popup-terminal/toggle-off-selects-primary-window ()
  "After restoring layout, toggle-off selects the primary editing window
rather than landing on whichever window was focused when popup was opened."
  (let ((workbench--popup-terminal-configs (make-hash-table :test 'equal))
        (workbench-test--current-workspace "test")
        (primary-called nil))
    (puthash (workbench-popup-key "test") (current-window-configuration) workbench--popup-terminal-configs)
    (cl-letf (((symbol-function 'workbench--popup-terminal-showing-p) (lambda () t))
              ((symbol-function 'workbench-popup-primary-window)
               (lambda () (setq primary-called t) (selected-window))))
      (workbench/toggle-popup-terminal)
      ;; Should have called primary-window selection after restore
      (should primary-called))))

;;; ── sensible-root fallback chain ───────────────────────────────────────────

(ert-deftest popup-terminal/sensible-root-prefers-project-root ()
  (cl-letf (((symbol-function 'workbench--project-root)
             (lambda () temporary-file-directory)))
    (should (equal (workbench--popup-terminal-sensible-root) temporary-file-directory))))

(ert-deftest popup-terminal/sensible-root-falls-back-to-workspace-directory ()
  (let ((workbench--workspace-directories (make-hash-table :test 'equal)))
    (puthash "test-ws" temporary-file-directory workbench--workspace-directories)
    (cl-letf (((symbol-function 'workbench--project-root) (lambda () (expand-file-name "~/")))
              ((symbol-function '+workspace-current-name) (lambda () "test-ws")))
      (should (equal (workbench--popup-terminal-sensible-root) temporary-file-directory)))))

(ert-deftest popup-terminal/sensible-root-falls-back-to-code-root ()
  (let ((workbench--workspace-directories (make-hash-table :test 'equal))
        (workbench-code-root temporary-file-directory))
    (cl-letf (((symbol-function 'workbench--project-root) (lambda () (expand-file-name "~/"))))
      (should (equal (workbench--popup-terminal-sensible-root) temporary-file-directory)))))

(ert-deftest popup-terminal/missing-roots-fall-back-to-home ()
  (let ((workbench--workspace-directories (make-hash-table :test 'equal))
        (workbench-code-root "~/not-created-yet/"))
    (puthash (+workspace-current-name) "/gone/workspace/" workbench--workspace-directories)
    (cl-letf (((symbol-function 'workbench--project-root) (lambda () "/gone/project/")))
      (should (equal (workbench--popup-terminal-sensible-root) (expand-file-name "~/"))))))

(ert-deftest popup-terminal/sensible-root-rejects-root-directory ()
  "sensible-root does not return / as the project root."
  (let ((workbench--workspace-directories (make-hash-table :test 'equal))
        (workbench-code-root "~/code/"))
    (cl-letf (((symbol-function 'workbench--project-root)
               (lambda () "/"))
              ((symbol-function '+workspace-current-name)
               (lambda () "ws")))
      (should-not (equal (workbench--popup-terminal-sensible-root) "/")))))

(ert-deftest popup-terminal/failure-before-vterm-restores-windows ()
  (save-window-excursion
    (delete-other-windows)
    (split-window-below)
    (let ((workbench--popup-terminal-configs (make-hash-table :test 'equal))
          (workbench-test--current-workspace "setup")
          (original (current-window-configuration)))
      (cl-letf (((symbol-function 'workbench--popup-terminal-buffer)
                 (lambda () (error "Cannot create terminal"))))
        (should-error (workbench/toggle-popup-terminal)))
      (should-not (gethash (workbench-popup-key "setup") workbench--popup-terminal-configs))
      (should (compare-window-configurations original (current-window-configuration))))))

(provide 'test-terminals)
;;; test/unit/test-terminals.el ends here
