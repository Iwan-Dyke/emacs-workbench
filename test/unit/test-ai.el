;;; test/unit/test-ai.el --- Unit tests for workflows/ai.el -*- lexical-binding: t; -*-

(require 'test-helper)

;; Load the module under test
(workbench-test-load-module "modules/tools/terminals")
(workbench-test-load-module "modules/workflows/ai")
(defvar vterm-min-window-width 80)

;;; ── workbench--ai-command ──────────────────────────────────────────────────

(ert-deftest ai-command/returns-claude-command ()
  (should (equal (workbench--ai-command "claude") "claude")))

(ert-deftest ai-command/returns-kiro-command ()
  (should (equal (workbench--ai-command "kiro") "kiro-cli")))

(ert-deftest ai-command/codex-preserves-terminal-scrollback ()
  (should (equal (workbench--ai-command "codex") "codex --no-alt-screen"))
  (let ((workbench/ai-commands '(("codex" . "/opt/bin/codex"))))
    (should (equal (workbench--ai-command "codex") "/opt/bin/codex --no-alt-screen"))))

(ert-deftest ai-command/rejects-shell-arguments-before-adding-codex-flag ()
  (let ((workbench/ai-commands '(("codex" . "codex ; echo unexpected"))))
    (should-error (workbench--ai-command "codex") :type 'user-error)))

(ert-deftest ai-command/errors-on-unknown-tool ()
  (should-error (workbench--ai-command "unknown-tool") :type 'user-error))

;;; ── workbench--project-ai-buffer-name ──────────────────────────────────────

(ert-deftest project-ai-buffer-name/includes-tool-and-workspace ()
  (let ((workbench-test--current-workspace "my-project"))
    (should (equal (workbench--project-ai-buffer-name "claude")
                   "*project-claude:my-project*"))))

(ert-deftest project-ai-buffer-name/includes-kiro-tool ()
  (let ((workbench-test--current-workspace "backend"))
    (should (equal (workbench--project-ai-buffer-name "kiro")
                   "*project-kiro:backend*"))))

(ert-deftest project-ai-buffer-name/different-workspace-different-name ()
  (let ((workbench-test--current-workspace "ws-a"))
    (let ((name-a (workbench--project-ai-buffer-name "claude")))
      (let ((workbench-test--current-workspace "ws-b"))
        (let ((name-b (workbench--project-ai-buffer-name "claude")))
          (should-not (equal name-a name-b)))))))

;;; ── workbench--project-ai-window ───────────────────────────────────────────

(ert-deftest project-ai-window/returns-nil-when-no-ai-buffer ()
  "No AI pane buffers exist at all — should return nil."
  (let ((workbench-test--current-workspace "empty-ws"))
    (should-not (workbench--project-ai-window))))

(ert-deftest project-ai-window/returns-nil-when-buffer-exists-but-not-visible ()
  "AI buffer exists but is not shown in any window — should return nil."
  (let ((workbench-test--current-workspace "hidden-ws"))
    (let ((buf (get-buffer-create "*project-claude:hidden-ws*")))
      (unwind-protect
          (should-not (workbench--project-ai-window))
        (kill-buffer buf)))))

;;; ── Buffer naming isolation between workspaces ─────────────────────────────

(ert-deftest ai-buffer-isolation/different-workspaces-separate-buffers ()
  "Each workspace gets its own AI buffer — no cross-workspace bleed."
  (let ((workbench-test--current-workspace "project-alpha"))
    (let ((buf-alpha (get-buffer-create (workbench--project-ai-buffer-name "codex"))))
      (unwind-protect
          (let ((workbench-test--current-workspace "project-beta"))
            (let ((buf-beta (get-buffer-create (workbench--project-ai-buffer-name "codex"))))
              (unwind-protect
                  (progn
                    (should-not (eq buf-alpha buf-beta))
                    (should (equal (buffer-name buf-alpha) "*project-codex:project-alpha*"))
                    (should (equal (buffer-name buf-beta) "*project-codex:project-beta*")))
                (kill-buffer buf-beta))))
        (kill-buffer buf-alpha)))))

(ert-deftest ai-buffer-isolation/same-workspace-same-buffer ()
  "Same workspace and tool always resolves to the same buffer name."
  (let ((workbench-test--current-workspace "shared"))
    (should (equal (workbench--project-ai-buffer-name "kiro")
                   (workbench--project-ai-buffer-name "kiro")))))

;;; ── Regression tests ────────────────────────────────────────────────────────

(ert-deftest ai/agent-and-pane-leave-unrelated-buffers-alone ()
  (let* ((workbench-test--current-workspace "meeting")
         (workbench/ai-commands '(("notes" . "example")))
         (agent (get-buffer-create "*notes*"))
         (pane (get-buffer-create (workbench--project-ai-buffer-name "notes"))))
    (unwind-protect
        (cl-letf (((symbol-function '+workspace-switch) #'ignore)
                  ((symbol-function 'workbench--project-root) (lambda () temporary-file-directory))
                  ((symbol-function 'workbench--launch-vterm-agent) #'ignore)
                  ((symbol-function 'workbench--project-ai-display-buffer) (lambda (_) (selected-window))))
          (with-current-buffer agent (insert "meeting notes"))
          (with-current-buffer pane
            (insert "saved elsewhere")
            (set-buffer-modified-p nil))
          (should-error (workbench--open-agent-workspace "notes") :type 'user-error)
          (should-error (workbench--show-project-ai "notes") :type 'user-error)
          (should (equal (with-current-buffer agent (buffer-string)) "meeting notes"))
          (should (equal (with-current-buffer pane (buffer-string)) "saved elsewhere")))
      (mapc (lambda (buf) (when (buffer-live-p buf) (kill-buffer buf))) (list agent pane)))))

(ert-deftest ai/regression-show-project-ai-reuses-dead-process-buffer ()
  "FIXED: existing buffer with dead process is killed and relaunched."
  (let ((workbench-test--current-workspace "test")
        (vterm-mode-called nil))
    (let ((buf (get-buffer-create "*project-claude:test*")))
      (unwind-protect
          (cl-letf (((symbol-function 'workbench--project-root) (lambda () "/tmp/"))
                    ((symbol-function 'workbench--project-ai-display-buffer)
                     (lambda (_) (selected-window)))
                    ((symbol-function 'select-window) #'ignore)
                    ((symbol-function 'workbench--vterm-resize) #'ignore)
                    ((symbol-function 'vterm-mode) (lambda () (setq vterm-mode-called t)))
                    ((symbol-function 'vterm-send-string) #'ignore)
                    ((symbol-function 'vterm-send-return) #'ignore)
                    ((symbol-function 'run-at-time) (lambda (&rest _) nil))
                    ;; Buffer exists but has NO process (simulating dead CLI)
                    ((symbol-function 'get-buffer-process) (lambda (_) nil)))
            (workbench--show-project-ai "claude")
            ;; It SHOULD detect the dead process and relaunch
            (should vterm-mode-called))
        (kill-buffer buf)))))

(ert-deftest ai-pane/lookup-is-confined-to-the-selected-frame ()
  (let ((workbench-test--current-workspace "lookup"))
    (with-temp-buffer
      (rename-buffer (workbench--project-ai-buffer-name "claude"))
      (setq major-mode 'vterm-mode workbench--workspace-buffer-role "project-claude")
      (let ((agent (current-buffer)) request)
        (cl-letf (((symbol-function 'get-buffer-window)
                   (lambda (buffer &optional frame) (setq request (list buffer frame)) nil)))
          (should-not (workbench--project-ai-window "claude"))
          (should (equal request (list agent (selected-frame)))))))))

(ert-deftest ai/regression-open-agent-workspace-deletes-windows-when-already-in-ai ()
  "If already in the AI workspace, open-agent-workspace still calls delete-other-windows.
This is correct behaviour (ensures full-frame), documenting it."
  (let ((workbench-test--current-workspace "AI")
        (deleted nil)
        (vterm-called nil))
    (cl-letf (((symbol-function '+workspace-switch) #'ignore)
              ((symbol-function 'get-buffer) (lambda (_) nil))
              ((symbol-function 'vterm)
               (lambda (name) (setq vterm-called t) (get-buffer-create name)))
              ((symbol-function 'vterm-send-string) #'ignore)
              ((symbol-function 'vterm-send-return) #'ignore)
              ((symbol-function 'delete-other-windows) (lambda () (setq deleted t))))
      (workbench--open-agent-workspace "claude")
      ;; delete-other-windows IS called (expected — ensures full-frame in the AI workspace)
      (should deleted)
      (should vterm-called)
      (when (get-buffer "*claude*") (kill-buffer "*claude*")))))

(ert-deftest ai/regression-display-buffer-called-with-dead-buffer-then-killed ()
  "FIXED: dead buffer is killed BEFORE display-buffer. Window always shows live buffer."
  (let ((workbench-test--current-workspace "test")
        (displayed-buffer nil))
    (let ((dead-buf (get-buffer-create "*project-claude:test*")))
      ;; Simulate: buffer exists, no process (dead CLI)
      (unwind-protect
          (cl-letf (((symbol-function 'workbench--project-root) (lambda () "/tmp/"))
                    ((symbol-function 'workbench--project-ai-display-buffer)
                     (lambda (buf) (setq displayed-buffer buf) (selected-window)))
                    ((symbol-function 'select-window) #'ignore)
                    ((symbol-function 'workbench--vterm-resize) #'ignore)
                    ((symbol-function 'vterm-mode) #'ignore)
                    ((symbol-function 'vterm-send-string) #'ignore)
                    ((symbol-function 'vterm-send-return) #'ignore)
                    ((symbol-function 'run-at-time) (lambda (&rest _) nil))
                    ((symbol-function 'get-buffer-process) (lambda (_) nil)))
            (workbench--show-project-ai "claude")
            ;; The buffer passed to display-buffer should be live
            (should (buffer-live-p displayed-buffer)))
        (when (get-buffer "*project-claude:test*")
          (kill-buffer "*project-claude:test*"))))))

(ert-deftest ai-pane/toggle-hides-a-docked-or-maximised-agent ()
  (let ((workbench-test--current-workspace "toggle"))
    (with-temp-buffer
      (rename-buffer (workbench--project-ai-buffer-name "claude"))
      (setq major-mode 'vterm-mode workbench--workspace-buffer-role "project-claude")
      (let ((agent (current-buffer)))
        (save-window-excursion
          (delete-other-windows)
          (let ((editor (selected-window))
                (file (window-buffer))
                (side (split-window-right)))
            (set-window-buffer side agent)
            (workbench--toggle-project-ai "claude")
            (should-not (window-live-p side))
            (set-window-buffer editor agent)
            (workbench--toggle-project-ai "claude")
            (should (eq file (window-buffer editor)))
            (should (buffer-live-p agent))))))))

;;; ── workbench--ai-pane-window-width ─────────────────────────────────────────

(ert-deftest ai-pane-width/uses-full-frame-when-no-treemacs ()
  (should (= (workbench--ai-pane-window-width 200) 60)))

(ert-deftest ai-pane-width/subtracts-treemacs-width ()
  "Use the editing area after the 25-column tree has been excluded."
  (cl-letf (((symbol-function 'window-total-width) (lambda (_window) 175)))
    (should (<= 52 (workbench--ai-pane-window-width) 53))))

(ert-deftest ai-pane-width/respects-minimum-40-columns ()
  (should (= (workbench--ai-pane-window-width 100) 40)))

(ert-deftest ai-pane-width/minimum-even-with-treemacs ()
  (should (= (workbench--ai-pane-window-width 95) 40)))

;;; ── Delayed command launch (text cutoff fix) ───────────────────────────────

(ert-deftest ai/show-project-ai-delays-command-send ()
  "Command is sent via run-at-time, not inline, to avoid pty width race."
  (let ((workbench-test--current-workspace "test")
        (timer-scheduled nil)
        (inline-send nil))
    (let ((buf (get-buffer-create "*project-claude:test*")))
      (unwind-protect
          (cl-letf (((symbol-function 'workbench--project-root) (lambda () "/tmp/"))
                    ((symbol-function 'workbench--project-ai-display-buffer)
                     (lambda (_) (selected-window)))
                    ((symbol-function 'select-window) #'ignore)
                    ((symbol-function 'workbench--vterm-resize) #'ignore)
                    ((symbol-function 'vterm-mode) #'ignore)
                    ((symbol-function 'vterm-send-string)
                     (lambda (_s) (setq inline-send t)))
                    ((symbol-function 'vterm-send-return) #'ignore)
                    ((symbol-function 'get-buffer-process) (lambda (_) nil))
                    ((symbol-function 'run-at-time)
                     (lambda (_time _repeat fn &rest _args)
                       (setq timer-scheduled t)
                       nil)))
            (workbench--show-project-ai "claude")
            ;; Command should NOT be sent inline
            (should-not inline-send)
            ;; Instead, a timer should be scheduled for the deferred send
            (should timer-scheduled))
        (kill-buffer buf)))))

(ert-deftest ai/show-project-ai-resizes-before-scheduling-command ()
  "vterm-resize is called immediately during launch, before the deferred command."
  (let ((workbench-test--current-workspace "test")
        (resize-called nil))
    (let ((buf (get-buffer-create "*project-claude:test*")))
      (unwind-protect
          (cl-letf (((symbol-function 'workbench--project-root) (lambda () "/tmp/"))
                    ((symbol-function 'workbench--project-ai-display-buffer)
                     (lambda (_) (selected-window)))
                    ((symbol-function 'select-window) #'ignore)
                    ((symbol-function 'workbench--vterm-resize)
                     (lambda (_b _w) (setq resize-called t)))
                    ((symbol-function 'vterm-mode) #'ignore)
                    ((symbol-function 'vterm-send-string) #'ignore)
                    ((symbol-function 'vterm-send-return) #'ignore)
                    ((symbol-function 'get-buffer-process) (lambda (_) nil))
                    ((symbol-function 'run-at-time) (lambda (&rest _) nil)))
            (workbench--show-project-ai "claude")
            ;; Resize must fire synchronously before the timer
            (should resize-called))
        (kill-buffer buf)))))

;;; ── Resize on re-open ──────────────────────────────────────────────────────

(ert-deftest ai-pane/reopen-triggers-deferred-resize ()
  "Re-opening a pane with live process triggers retry-with-backoff resizes."
  (let ((resize-count 0)
        (timer-delays '())
        (buf (get-buffer-create "*project-kiro:main*")))
    (with-current-buffer buf
      (setq major-mode 'vterm-mode
            workbench--workspace-buffer-role "project-kiro"))
    (make-pipe-process :name "test-agent" :buffer buf :noquery t)
    (unwind-protect
        (cl-letf (((symbol-function 'window-buffer) (lambda (&optional _) buf))
                  ((symbol-function 'workbench--project-root) (lambda () "/tmp/"))
                  ((symbol-function 'workbench--project-ai-display-buffer)
                   (lambda (_) (selected-window)))
                  ((symbol-function 'select-window) #'ignore)
                  ((symbol-function 'workbench--vterm-resize)
                   (lambda (_b _w) (cl-incf resize-count)))
                  ((symbol-function 'run-at-time)
                   (lambda (delay _repeat fn)
                     (push delay timer-delays)
                     (funcall fn)
                     nil)))
          (workbench--show-project-ai "kiro")
          ;; Should have multiple resizes: immediate + retries
          (should (>= resize-count 2))
          ;; Retry schedule uses backoff delays (0.1, 0.5, 2.0)
          (should (member 0.1 timer-delays)))
      (kill-buffer buf))))

(ert-deftest ai-pane/reopen-does-not-relaunch-process ()
  "Re-opening a pane with live process does NOT launch vterm-mode or send commands."
  (let ((vterm-mode-called nil)
        (send-called nil)
        (buf (get-buffer-create "*project-claude:main*")))
    (with-current-buffer buf
      (setq major-mode 'vterm-mode
            workbench--workspace-buffer-role "project-claude"))
    (make-pipe-process :name "test-agent" :buffer buf :noquery t)
    (unwind-protect
        (cl-letf (((symbol-function 'window-buffer) (lambda (&optional _) buf))
                  ((symbol-function 'workbench--project-root) (lambda () "/tmp/"))
                  ((symbol-function 'workbench--project-ai-display-buffer)
                   (lambda (_) (selected-window)))
                  ((symbol-function 'select-window) #'ignore)
                  ((symbol-function 'workbench--vterm-resize) #'ignore)
                  ((symbol-function 'run-at-time) (lambda (&rest _) nil))
                  ((symbol-function 'vterm-mode) (lambda () (setq vterm-mode-called t)))
                  ((symbol-function 'vterm-send-string) (lambda (&rest _) (setq send-called t)))
                  ((symbol-function 'vterm-send-return) (lambda () (setq send-called t))))
          (workbench--show-project-ai "claude")
          (should-not vterm-mode-called)
          (should-not send-called))
      (kill-buffer buf))))

;;; ── AI tool list derivation ────────────────────────────────────────────────

(ert-deftest ai/project-ai-window-checks-all-configured-tools ()
  "workbench--project-ai-window checks buffers for all tools in workbench/ai-commands."
  (let ((workbench/ai-commands '(("foo" . "foo-cmd") ("bar" . "bar-cmd")))
        (checked-tools nil))
    (cl-letf (((symbol-function '+workspace-current-name) (lambda () "test"))
              ((symbol-function 'get-buffer)
               (lambda (name) (push name checked-tools) nil)))
      (workbench--project-ai-window)
      (should (member "*project-foo:test*" checked-tools))
      (should (member "*project-bar:test*" checked-tools)))))

;;; ── Launch helper ──────────────────────────────────────────────────────────

(ert-deftest ai/launch-vterm-agent-calls-vterm-with-buffer-name ()
  "workbench--launch-vterm-agent creates a vterm buffer with the given name."
  (let ((workbench--agent-workspace-buffer nil)
        (vterm-buffer-name nil)
        (resize-called nil)
        (timer-scheduled nil))
    (cl-letf (((symbol-function 'vterm)
               (lambda (name) (setq vterm-buffer-name name) (current-buffer)))
              ((symbol-function 'workbench--vterm-resize)
               (lambda (_buf _win) (setq resize-called t)))
              ((symbol-function 'run-at-time)
               (lambda (_time _repeat _fn) (setq timer-scheduled t))))
      (workbench--launch-vterm-agent "*test-agent*" "claude" "claude")
      (should (equal vterm-buffer-name "*test-agent*"))
      (should resize-called)
      (should timer-scheduled))))

(ert-deftest ai/close-releases-pending-handoff-and-leaves-borrowed-vterm-alone ()
  (let ((workbench--agent-workspace-buffer nil)
        (workbench/ai-commands '(("fixture" . "fixture"))))
    (with-temp-buffer
      (let ((borrowed (current-buffer)))
        (setq major-mode 'vterm-mode workbench-ai-terminal-tool "fixture")
        (cl-letf (((symbol-function 'workbench--terminal-for-reuse) (lambda (_) borrowed))
                  ((symbol-function 'switch-to-buffer) #'ignore)
                  ((symbol-function 'delete-other-windows) #'ignore))
          (workbench--open-agent-workspace "fixture")
          (workbench-ai-close)
          (should (buffer-live-p borrowed)))))
    (let ((owned (generate-new-buffer " *pending-agent*")))
      (unwind-protect
          (cl-letf (((symbol-function 'vterm) (lambda (_) owned))
                    ((symbol-function 'workbench--vterm-resize) #'ignore))
            (with-current-buffer owned (setq major-mode 'vterm-mode))
            (workbench--launch-vterm-agent "*pending*" "fixture" "fixture")
            (let ((timer (buffer-local-value 'workbench--ai-launch-timer owned)))
              (should (timerp timer))
              (workbench-ai-close)
              (should-not (memq timer timer-list))
              (should-not (buffer-live-p owned))))
        (when (buffer-live-p owned) (kill-buffer owned))))))

(ert-deftest ai-pane-width/preserve-unlocked-tree-and-stacked-editors ()
  "Opening an agent must leave the side window outside the editor split."
  (with-temp-buffer
    (let ((tree-buffer (current-buffer)))
      (with-temp-buffer
        (save-window-excursion
          (delete-other-windows)
          (let* ((agent (current-buffer))
                 (editor (selected-window))
                 (tree (display-buffer
                        tree-buffer
                        '((display-buffer-in-side-window)
                          (side . left) (window-width . 21) (dedicated . t))))
                 (width (window-total-width tree))
                 (split (split-window-below)))
            (dotimes (_ 2)
              (let ((pane (workbench--project-ai-display-buffer agent)))
                (should (= (window-total-width tree) width))
                (should (= (window-total-width editor) (window-total-width split)))
                (should (eq (window-buffer pane) agent))
                (should (= (window-total-height pane)
                           (+ (window-total-height editor) (window-total-height split))))
                (delete-window pane)
                (should (= (window-total-width tree) width))))))))))

(ert-deftest ai-pane-width/docked-width-is-local-and-respects-mode-hooks ()
  (let* ((workbench-test--current-workspace "agent-sizing")
         (name (workbench--project-ai-buffer-name "codex"))
         (ordinary (default-value 'vterm-min-window-width)))
    (dolist (custom '(nil 42))
      (unwind-protect
          (cl-letf (((symbol-function 'workbench--project-root) (lambda () temporary-file-directory))
                    ((symbol-function 'workbench--project-ai-display-buffer) (lambda (_) (selected-window)))
                    ((symbol-function 'workbench--start-ai-terminal) #'ignore)
                    ((symbol-function 'workbench--ai-pane-ensure-resize) #'ignore)
                    ((symbol-function 'vterm-mode)
                     (lambda () (when custom (setq-local vterm-min-window-width custom)))))
            (workbench--show-project-ai "codex")
            (should (= (buffer-local-value 'vterm-min-window-width (get-buffer name))
                       (or custom 1)))
            (should (equal (default-value 'vterm-min-window-width) ordinary)))
        (when (get-buffer name) (kill-buffer name))))))

(ert-deftest ai-pane-width/leaves-editing-room-on-small-frames ()
  (should (= (workbench--ai-pane-window-width 54) 27)))

(ert-deftest ai/invalid-tool-keeps-current-pane-and-workspace ()
  (let (changed)
    (cl-letf (((symbol-function 'workbench--project-ai-window) #'selected-window)
              ((symbol-function 'delete-window) (lambda (_) (setq changed t)))
              ((symbol-function '+workspace-switch) (lambda (&rest _) (setq changed t))))
      (should-error (workbench--show-project-ai "missing") :type 'user-error)
      (should-error (workbench--open-agent-workspace "missing") :type 'user-error)
      (should-not changed))))

(ert-deftest ai/launch-stays-with-original-terminal-when-hidden-or-replaced ()
  (dolist (scenario '(hidden replaced exited))
    (with-temp-buffer
      (let ((terminal (current-buffer))
            (process 'original)
            callback sent returned resizes launched-tool)
        (setq-local workbench-ai-terminal-hook
                    (list (lambda () (setq launched-tool workbench-ai-terminal-tool))))
        (cl-letf (((symbol-function 'get-buffer-process)
                   (lambda (buf) (and (eq buf terminal) process)))
                  ((symbol-function 'run-at-time)
                   (lambda (_delay _repeat fn) (setq callback fn)))
                  ((symbol-function 'workbench--vterm-resize)
                   (lambda (_buf win) (push win resizes)))
                  ((symbol-function 'vterm-send-string)
                   (lambda (cmd) (setq sent (cons (current-buffer) cmd))))
                  ((symbol-function 'vterm-send-return)
                   (lambda () (setq returned t))))
          (workbench--start-ai-terminal terminal (selected-window) "codex" "codex --no-alt-screen")
          (should (equal launched-tool "codex"))
          (should (memq #'workbench--ai-restore-live-cursor window-buffer-change-functions))
          (should-not sent)
          (setq process (pcase scenario ('hidden 'original) ('replaced 'other) (_ nil)))
          ;; The original window now displays something else.
          (funcall callback)
          (should (= (length resizes) 1))
          (if (eq scenario 'hidden)
              (progn (should (equal sent (cons terminal "codex --no-alt-screen"))) (should returned))
            (should-not sent)
            (should-not returned)))))))

(ert-deftest ai/redisplay-follows-the-live-cursor-only-while-typing ()
  (save-window-excursion
    (with-temp-buffer
      (let ((process (make-pipe-process :name "test-agent" :buffer (current-buffer)
                                        :noquery t :sentinel #'ignore))
            (window (selected-window))
            cursor)
        (insert "history\n> ")
        (setq cursor (point))
        (insert "input\n")
        (goto-char (point-min))
        (setq-local workbench-ai-terminal-tool "codex" evil-state 'insert)
        (cl-letf (((symbol-function 'vterm-reset-cursor-point)
                   (lambda () (goto-char cursor))))
          ;; The previous buffer also gets the window change notification.
          (let ((before (window-point window)))
            (workbench--ai-restore-live-cursor window)
            (should (= (window-point window) before)))
          (set-window-buffer window (current-buffer))
          ;; On Emacs 30 a server request can still be current at redisplay.
          (with-temp-buffer
            (insert "client request")
            (workbench--ai-restore-live-cursor window)
            (should (= (point) (point-max))))
          (should (= (window-point window) cursor))
          (goto-char 3)
          (setq-local evil-state 'normal)
          (workbench--ai-restore-live-cursor window)
          (should (= (window-point window) 3))
          (setq-local evil-state 'insert vterm-copy-mode t)
          (workbench--ai-restore-live-cursor window)
          (should (= (window-point window) 3))
          (setq-local vterm-copy-mode nil)
          (delete-process process)
          (workbench--ai-restore-live-cursor window)
          (should (= (window-point window) 3)))))))

(ert-deftest ai/resize-retries-stop-when-the-window-changes-buffer ()
  (with-temp-buffer
    (let ((workbench--ai-pane-resize-timer (timer-create)))
      (cl-letf (((symbol-function 'workbench--vterm-resize)
                 (lambda (&rest _) (ert-fail "Resized a different pane"))))
        (workbench--ai-pane-resize-retry (current-buffer) (selected-window) '(2.0))
        (should-not workbench--ai-pane-resize-timer)))))

(ert-deftest ai/display-failure-does-not-strand-an-empty-buffer ()
  (let ((workbench-test--current-workspace "no-room"))
    (cl-letf (((symbol-function 'workbench--project-root) (lambda () temporary-file-directory))
              ((symbol-function 'workbench--split-project-ai-window) #'ignore))
      (should-error (workbench--show-project-ai "claude") :type 'user-error)
      (should-not (get-buffer (workbench--project-ai-buffer-name "claude"))))))

(ert-deftest ai-pane/no-space-leaves-both-editors-visible ()
  (save-window-excursion
    (delete-other-windows)
    (let* ((workbench-test--current-workspace "no-agent-room")
           (name (workbench--project-ai-buffer-name "kiro"))
           (first (selected-window))
           (second (split-window-below))
           (original (mapcar #'window-buffer (list first second)))
           (window-min-width (1+ (/ (frame-width) 2)))
           launched)
      (unwind-protect
          (cl-letf (((symbol-function 'workbench--project-root) (lambda () temporary-file-directory))
                    ((symbol-function 'vterm-mode) (lambda () (setq launched t)))
                    ((symbol-function 'workbench--start-ai-terminal) #'ignore)
                    ((symbol-function 'workbench--ai-pane-ensure-resize) #'ignore))
            (should-error (workbench--show-project-ai "kiro") :type 'user-error)
            (should-not launched)
            (should-not (get-buffer name))
            (should (eq first (selected-window)))
            (should (equal (window-list) (list first second)))
            (should (equal original (mapcar #'window-buffer (window-list)))))
        (when (get-buffer name) (kill-buffer name))))))

(ert-deftest ai-pane/toggle-does-not-hide-unrelated-windows ()
  (let ((workbench-test--current-workspace "writing"))
    (with-temp-buffer
      (rename-buffer (workbench--project-ai-buffer-name "claude"))
      (insert "Meeting notes")
      (let ((notes (current-buffer)))
        (save-window-excursion
          (let ((other (split-window-below)))
            (set-window-buffer other notes)
            (cl-letf (((symbol-function 'workbench--project-root) (lambda () temporary-file-directory)))
              (should-not (workbench--project-ai-window))
              (should-error (workbench--toggle-project-ai "claude") :type 'user-error)
              (should (eq notes (window-buffer other)))
              (with-current-buffer notes
                (erase-buffer)
                (set-buffer-modified-p nil)
                (should-error (workbench--toggle-project-ai "claude") :type 'user-error)
                (should (eq notes (window-buffer other)))
                (setq major-mode 'vterm-mode)
                (should-not (workbench--project-ai-window))
                (should-error (workbench--toggle-project-ai "claude") :type 'user-error)
                (should (eq notes (window-buffer other)))))))))))

;;; test-ai.el ends here
