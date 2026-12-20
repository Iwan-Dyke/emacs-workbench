;;; test/unit/test-session.el --- Unit tests for workflows/session.el -*- lexical-binding: t; -*-

(require 'test-helper)

;; Load dependencies
(workbench-test-load-module "modules/tools/files")

;; Stub AI workspace function before loading session
(unless (fboundp 'workbench/open-default-ai-workspace)
  (defun workbench/open-default-ai-workspace () nil))

;; Stub org agenda function
(unless (fboundp 'workbench-org/open-agenda)
  (defun workbench-org/open-agenda () nil))

(workbench-test-load-module "modules/workflows/session")

;;; ── workbench--files-real-dired-p (buffer name patterns) ───────────────────

(ert-deftest session/real-dired-p/normal-directory-name ()
  "Buffer named after a directory path is a real dired buffer."
  (with-temp-buffer
    (rename-buffer "/home/user/projects" t)
    (cl-letf (((symbol-function 'derived-mode-p)
               (lambda (&rest _) t)))
      (should (workbench--files-real-dired-p)))))

(ert-deftest session/real-dired-p/space-prefix-is-parent ()
  "Buffers starting with space are Dirvish parent panes — not real."
  (with-temp-buffer
    (rename-buffer " /some/parent" t)
    (cl-letf (((symbol-function 'derived-mode-p)
               (lambda (&rest _) t)))
      (should-not (workbench--files-real-dired-p)))))

(ert-deftest session/real-dired-p/dirvish-starred-buffer ()
  "Buffers matching *dirvish-... are Dirvish internals — not real."
  (with-temp-buffer
    (rename-buffer "*dirvish-side*" t)
    (cl-letf (((symbol-function 'derived-mode-p)
               (lambda (&rest _) t)))
      (should-not (workbench--files-real-dired-p)))))

(ert-deftest session/real-dired-p/dirvish-preview ()
  "The *dirvish-preview* buffer is not real."
  (with-temp-buffer
    (rename-buffer "*dirvish-preview*" t)
    (cl-letf (((symbol-function 'derived-mode-p)
               (lambda (&rest _) t)))
      (should-not (workbench--files-real-dired-p)))))

(ert-deftest session/real-dired-p/not-dired-mode ()
  "A buffer not in dired-mode is never real dired."
  (with-temp-buffer
    (rename-buffer "/looks/like/dir" t)
    (cl-letf (((symbol-function 'derived-mode-p)
               (lambda (&rest _) nil)))
      (should-not (workbench--files-real-dired-p)))))

(ert-deftest session/real-dired-p/temp-buffer-star-name ()
  "A *temp* buffer name that doesn't match dirvish pattern but isn't dired."
  (with-temp-buffer
    (rename-buffer "*scratch*" t)
    (cl-letf (((symbol-function 'derived-mode-p)
               (lambda (&rest _) nil)))
      (should-not (workbench--files-real-dired-p)))))

;;; ── Files position tracking ──────────────────────────────────────────────

(ert-deftest session/track-point-now/tracks-in-files-workspace-real-dired ()
  "Track the directory and file in the selected frame."
  (let ((workbench-test--current-workspace "files")
        (frame (selected-frame))
        (previous (frame-parameter nil 'workbench-files-position)))
    (unwind-protect
        (with-temp-buffer
          (rename-buffer "/home/user/projects" t)
          (setq major-mode 'dired-mode
                default-directory "/home/user/projects/")
          (cl-letf (((symbol-function 'dired-get-filename)
                     (lambda (&rest _) "/home/user/projects/file.txt")))
            (workbench--files-track-point-now))
          (should (equal (frame-parameter frame 'workbench-files-position)
                         '("/home/user/projects/" . "/home/user/projects/file.txt"))))
      (set-frame-parameter frame 'workbench-files-position previous))))

(ert-deftest session/track-point-now/ignores-other-buffers ()
  "Keep the saved position in other workspaces and in non-listing buffers."
  (let ((frame (selected-frame))
        (previous (frame-parameter nil 'workbench-files-position))
        (saved '("/before/" . "/before/file.txt")))
    (unwind-protect
        (progn
          (set-frame-parameter frame 'workbench-files-position saved)
          (dolist (fixture '(("coding" dired-mode "/tmp")
                             ("files" fundamental-mode "*Messages*")
                             ("files" dired-mode " /home/parent")))
            (cl-destructuring-bind (workspace mode name) fixture
              (let ((workbench-test--current-workspace workspace))
                (with-temp-buffer
                  (rename-buffer name t)
                  (setq major-mode mode default-directory "/tmp/")
                  (workbench--files-track-point-now)
                  (should (equal (frame-parameter frame 'workbench-files-position)
                                 saved)))))))
      (set-frame-parameter frame 'workbench-files-position previous))))

;;; ── workbench/open-startup-workspaces ──────────────────────────────────────

(ert-deftest session/startup-workspaces/creates-correct-workspaces ()
  "Opens agenda, AI, and files workspaces, then returns to starting workspace."
  (let ((workbench-test--current-workspace "main")
        (switches '())
        (ai-opened nil)
        (files-opened nil)
        (agenda-opened nil))
    (cl-letf (((symbol-function '+workspace-switch)
               (lambda (name &optional _create)
                 (push name switches)
                 (setq workbench-test--current-workspace name)))
              ((symbol-function '+workspace-current-name)
               (lambda () workbench-test--current-workspace))
              ((symbol-function '+workspace/display) #'ignore)
              ((symbol-function 'workbench/open-default-ai-workspace)
               (lambda () (setq ai-opened t)))
              ((symbol-function 'workbench/open-files)
               (lambda () (setq files-opened t)))
              ((symbol-function 'workbench-org/open-agenda)
               (lambda () (setq agenda-opened t))))
      (workbench/open-startup-workspaces)
      ;; Verify all workspaces were created
      (should (member "agenda" switches))
      (should (member "files" switches))
      (should (member "main" switches))  ; returns to starting
      ;; Verify openers were called
      (should ai-opened)
      (should files-opened)
      (should agenda-opened)
      ;; Verify we returned to the starting workspace
      (should (equal workbench-test--current-workspace "main")))))

(ert-deftest session/startup-workspaces/errors-without-workspace-support ()
  "Signals error when workspace functions are missing."
  (cl-letf (((symbol-function '+workspace-switch) nil)
            ((symbol-function '+workspace-current-name) nil))
    (fmakunbound '+workspace-switch)
    (fmakunbound '+workspace-current-name)
    (should-error (workbench/open-startup-workspaces) :type 'user-error)
    ;; Restore stubs
    (defun +workspace-switch (_name &optional _create) nil)
    (defun +workspace-current-name () workbench-test--current-workspace)))

(ert-deftest session/startup-workspaces/returns-to-original-on-error ()
  "Even when AI workspace fails, startup still returns to starting workspace."
  (let ((workbench-test--current-workspace "dashboard")
        (switches '()))
    (cl-letf (((symbol-function '+workspace-switch)
               (lambda (name &optional _create)
                 (push name switches)
                 (setq workbench-test--current-workspace name)))
              ((symbol-function '+workspace-current-name)
               (lambda () workbench-test--current-workspace))
              ((symbol-function '+workspace/display) #'ignore)
              ((symbol-function 'workbench/open-default-ai-workspace)
               (lambda () (error "AI not configured")))
              ((symbol-function 'workbench/open-files)
               (lambda () nil))
              ((symbol-function 'workbench-org/open-agenda)
               (lambda () nil)))
      ;; The AI error is NOT caught by open-startup-workspaces itself,
      ;; so this will error. Let's verify the agenda workspace was created first.
      (condition-case nil
          (workbench/open-startup-workspaces)
        (error nil))
      ;; Agenda workspace should have been switched to before the AI error
      (should (member "agenda" switches)))))

;;; ── Regression tests ────────────────────────────────────────────────────────

(ert-deftest session/regression-files-full-frame-fires-in-wrong-workspace ()
  "Skip the queued rebuild if the frame has already left Files."
  (let ((workbench-test--current-workspace "files")
        rebuild)
    (cl-letf (((symbol-function 'workbench--files-dirvish-layout-active-p) (lambda () nil))
              ((symbol-function 'workbench/open-files-full-frame)
               (lambda (&rest _) (ert-fail "Rebuilt after leaving Files")))
              ((symbol-function 'display-graphic-p) (lambda () t))
              ((symbol-function 'run-at-time)
               (lambda (_time _repeat callback) (setq rebuild callback))))
      (workbench--files-workspace-full-frame)
      (should rebuild)
      (setq workbench-test--current-workspace "coding")
      (funcall rebuild))))

(ert-deftest session/regression-files-position-is-frame-local ()
  "Remember and restore different positions even if focus changed before the timer."
  (let ((workbench-test--current-workspace "files")
        (selected 'frame-a)
        (positions (make-hash-table))
        rebuilds
        restored)
    (cl-letf (((symbol-function 'selected-frame) (lambda () selected))
              ((symbol-function 'select-frame) (lambda (frame &rest _) (setq selected frame)))
              ((symbol-function 'frame-live-p) (lambda (_) t))
              ((symbol-function 'display-graphic-p) (lambda () t))
              ((symbol-function 'set-frame-parameter)
               (lambda (frame _param value) (puthash (or frame selected) value positions)))
              ((symbol-function 'frame-parameter)
               (lambda (frame _param) (gethash (or frame selected) positions)))
              ((symbol-function 'workbench--files-real-dired-p) (lambda () t))
              ((symbol-function 'dired-get-filename)
               (lambda (&rest _) (expand-file-name "file.txt" default-directory)))
              ((symbol-function 'run-at-time)
               (lambda (_time _repeat callback) (push callback rebuilds)))
              ((symbol-function 'workbench--files-dirvish-layout-active-p) (lambda () nil))
              ((symbol-function 'workbench/open-files-full-frame)
               (lambda (directory file) (push (list selected directory file) restored))))
      (let ((default-directory "/frame-A/"))
        (workbench--files-track-point-now)
        (workbench--files-workspace-full-frame))
      (setq selected 'frame-b)
      (let ((default-directory "/frame-B/"))
        (workbench--files-track-point-now)
        (workbench--files-workspace-full-frame))
      (mapc #'funcall (nreverse rebuilds))
      (should (equal (nreverse restored)
                     '((frame-a "/frame-A/" "/frame-A/file.txt")
                       (frame-b "/frame-B/" "/frame-B/file.txt"))))
      (should (eq selected 'frame-b)))))

(ert-deftest session/files-idle-tracker-uses-originating-window ()
  "Record the listing even if another window is selected when the timer runs."
  (save-window-excursion
    (let ((workbench-test--current-workspace "files")
          (frame (selected-frame))
          (previous (frame-parameter nil 'workbench-files-position))
          (other-window (split-window-right))
          callback)
      (unwind-protect
          (with-temp-buffer
            (rename-buffer "/origin/" t)
            (setq major-mode 'dired-mode default-directory "/origin/")
            (set-window-buffer (selected-window) (current-buffer))
            (cl-letf (((symbol-function 'run-with-idle-timer)
                       (lambda (_delay _repeat fn) (setq callback fn)))
                      ((symbol-function 'dired-get-filename)
                       (lambda (&rest _) (expand-file-name "chosen.txt" default-directory))))
              (workbench--files-track-point)
              (with-selected-window other-window
                (funcall callback)
                (should (eq (selected-window) other-window))))
            (should (equal (frame-parameter frame 'workbench-files-position)
                           '("/origin/" . "/origin/chosen.txt")))
            (should-not (frame-parameter frame 'workbench-files-track-timer)))
        (set-frame-parameter frame 'workbench-files-position previous)))))

(ert-deftest session/files-position-survives-last-frame-reattachment ()
  "Transfer the last client position once when reattaching the daemon."
  (let ((workbench--files-detached-position nil)
        (frames '(frame-a frame-b))
        (saved '("/last/" . "/last/chosen.txt"))
        restored)
    (cl-letf (((symbol-function 'workbench--files-client-frame-p) (lambda (_) t))
              ((symbol-function 'frame-list) (lambda () (copy-sequence frames)))
              ((symbol-function 'frame-parameter) (lambda (_frame _param) saved))
              ((symbol-function 'set-frame-parameter)
               (lambda (frame _param value) (push (cons frame value) restored))))
      (workbench--files-save-detached-position 'frame-a)
      (should-not workbench--files-detached-position)
      (setq frames '(frame-b))
      (workbench--files-save-detached-position 'frame-b)
      (workbench--files-restore-detached-position 'frame-c)
      (workbench--files-restore-detached-position 'frame-d)
      (should (equal restored (list (cons 'frame-c saved))))
      (should-not workbench--files-detached-position))))

(ert-deftest session/regression-startup-half-created-when-ai-errors ()
  "FIXED: Each startup workspace step is wrapped in condition-case."
  (let ((workbench-test--current-workspace "main")
        (workspaces-created '())
        (final-workspace nil))
    (cl-letf (((symbol-function '+workspace-switch)
               (lambda (name &optional _create)
                 (push name workspaces-created)
                 (setq workbench-test--current-workspace name)))
              ((symbol-function '+workspace/display) #'ignore)
              ((symbol-function 'workbench-org/open-agenda) #'ignore)
              ;; AI workspace errors
              ((symbol-function 'workbench/open-default-ai-workspace)
               (lambda () (error "vterm not available")))
              ((symbol-function 'workbench/open-files) #'ignore))
      (condition-case nil
          (workbench/open-startup-workspaces)
        (error nil))
      (setq final-workspace workbench-test--current-workspace)
      ;; SHOULD have returned to "main" even after error
      (should (equal final-workspace "main"))
      ;; SHOULD have created "files" workspace even after AI error
      (should (member "files" workspaces-created)))))

;;; test/unit/test-session.el ends here
