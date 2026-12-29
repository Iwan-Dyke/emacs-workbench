;;; test/unit/test-session.el --- Unit tests for workflows/session.el -*- lexical-binding: t; -*-

(require 'test-helper)

;; Load dependencies
(workbench-test-load-module "modules/tools/files")
(workbench-test-load-module "modules/tools/git")
(workbench-test-load-module "modules/tools/terminals")
(workbench-test-load-module "modules/workflows/coding")
(workbench-test-load-module "modules/workflows/repos")

;; Stub AI workspace function before loading session
(unless (fboundp 'workbench/open-default-ai-workspace)
  (defun workbench/open-default-ai-workspace () nil))

;; Stub org agenda function
(unless (fboundp 'workbench-org/open-agenda)
  (defun workbench-org/open-agenda () nil))

(workbench-test-load-module "modules/workflows/session")
(workbench-test-load-module "modules/workflows/home")

(defvar persp-buffer-props-hash)

(ert-deftest session/switch-retires-only-dead-buffer-metadata ()
  (let ((persp-buffer-props-hash (make-hash-table :test #'eq)))
    (puthash (current-buffer) 'draft persp-buffer-props-hash)
    (puthash 'other 'metadata persp-buffer-props-hash)
    (dotimes (_ 14)
      (with-temp-buffer
        (puthash (current-buffer) 'preview persp-buffer-props-hash)))
    (run-hook-with-args 'persp-activated-functions 'frame)
    (should (= (hash-table-count persp-buffer-props-hash) 2))
    (should (eq (gethash (current-buffer) persp-buffer-props-hash) 'draft))
    (should (eq (gethash 'other persp-buffer-props-hash) 'metadata))))

(ert-deftest session/frame-cleanup-covers-both-popups-and-all-workspaces ()
  (let* ((workbench--popup-terminal-configs (make-hash-table :test 'equal))
         (workbench--popup-magit-configs (make-hash-table :test 'equal))
         (workbench--popup-magit-buffers (make-hash-table :test 'equal))
         (tables (list workbench--popup-terminal-configs workbench--popup-magit-configs
                       workbench--popup-magit-buffers))
         (other (workbench-popup-key "shared" 'other-frame)))
    (dolist (table tables)
      (let ((value (if (eq table workbench--popup-magit-buffers)
                       (current-buffer) (current-window-configuration))))
        (puthash (workbench-popup-key "shared") value table)
        (puthash (workbench-popup-key "another") value table)
        (puthash other value table)))
    (should (memq #'workbench-popup-clear-frame delete-frame-functions))
    (workbench-popup-clear-frame (selected-frame))
    (dolist (table tables)
      (should (equal (list other) (hash-table-keys table))))))

(ert-deftest session/rename-and-delete-release-owned-names-across-frames ()
  (let* ((workbench--workspace-directories (make-hash-table :test 'equal))
         (workbench--popup-terminal-configs (make-hash-table :test 'equal))
         (workbench--popup-magit-configs (make-hash-table :test 'equal))
         (workbench--popup-magit-buffers (make-hash-table :test 'equal))
         (owned (get-buffer-create "*project-codex:old-project*"))
         (custom (get-buffer-create "my-shell"))
         (unrelated (get-buffer-create "*workbench:old-project*")))
    (unwind-protect
        (progn
          (with-current-buffer owned (setq-local workbench--workspace-buffer-role "project-codex"))
          (with-current-buffer custom (setq-local workbench--workspace-buffer-role "workbench-popup-term"))
          (puthash "old-project" "/tmp/project/" workbench--workspace-directories)
          (puthash (workbench-popup-key "old-project" 'a) 'layout workbench--popup-terminal-configs)
          (puthash (workbench-popup-key "old-project" 'b) 'layout workbench--popup-magit-configs)
          (puthash (workbench-popup-key "old-project" 'a) custom workbench--popup-magit-buffers)
          (workbench--workspace-state-change nil "old-project" "renamed")
          (should-not (gethash "old-project" workbench--workspace-directories))
          (should (equal (gethash "renamed" workbench--workspace-directories) "/tmp/project/"))
          (should (eq owned (get-buffer "*project-codex:renamed*")))
          (should (eq custom (get-buffer "my-shell")))
          (should (eq unrelated (get-buffer "*workbench:old-project*")))
          (should (gethash (workbench-popup-key "renamed" 'a) workbench--popup-terminal-configs))
          (should (gethash (workbench-popup-key "renamed" 'b) workbench--popup-magit-configs))
          (should (eq custom (gethash (workbench-popup-key "renamed" 'a) workbench--popup-magit-buffers)))
          (cl-letf (((symbol-function 'safe-persp-name) (lambda (_) "renamed")))
            (workbench--workspace-before-kill 'test))
          (should (buffer-live-p owned))
          (should-not (get-buffer "*project-codex:renamed*"))
          (should (zerop (hash-table-count workbench--workspace-directories)))
          (should (zerop (hash-table-count workbench--popup-terminal-configs)))
          (should (zerop (hash-table-count workbench--popup-magit-configs)))
          (should (zerop (hash-table-count workbench--popup-magit-buffers))))
      (mapc #'kill-buffer (list owned custom unrelated)))))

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

(defmacro workbench-test-with-workspaces (&rest body)
  "Model only Doom's tab storage.  Use real Workbench lifecycle functions."
  (declare (indent 0))
  `(let ((workbench-test--workspaces '("Home"))
         (workbench-test--current-workspace "Home")
         (+workspaces-main "Home")
         (workbench--workspace-destinations (copy-tree workbench--workspace-destinations))
         (workbench-workspace-change-hook nil)
         (workbench-knot-startup nil)
         (workbench/profile "personal")
         (workbench-startup-workspaces nil)
         (routes (frame-parameter nil 'workbench-workspace-returns)))
     (unwind-protect
         (cl-letf (((symbol-function '+workspace-switch)
                    (lambda (name &optional create)
                      (unless (member name workbench-test--workspaces)
                        (unless create (error "Missing workspace"))
                        (setq workbench-test--workspaces
                              (append workbench-test--workspaces (list name))))
                      (setq workbench-test--current-workspace name)))
                   ((symbol-function '+workspace-kill)
                    (lambda (name &optional keep)
                      (should keep)
                      (setq workbench-test--workspaces (remove name workbench-test--workspaces))
                      t)))
           ,@body)
       (set-frame-parameter nil 'workbench-workspace-returns routes))))

(defvar workbench-knot-startup)
(defvar +workspaces-main)
(defvar workbench-workspace-change-hook)

(defun workbench-test--startup-events (&optional fail)
  "Record startup launch order, optionally failing the opener named FAIL."
  (let (events)
    (cl-flet ((opened (step)
                (push step events)
                (when (eq fail step) (error "Failed to open %s" step))))
      (cl-letf (((symbol-function '+workspace/display) (lambda () (push 'display events)))
                ((symbol-function 'workbench/open-default-ai-workspace) (lambda () (opened 'ai)))
                ((symbol-function 'workbench/open-files) (lambda () (opened 'files)))
                ((symbol-function 'workbench/open-slide-library) (lambda () (opened 'slide-library)))
                ((symbol-function 'workbench/open-web) (lambda () (opened 'web)))
                ((symbol-function 'workbench-org/open-agenda) (lambda () (opened 'agenda)))
                ((symbol-function 'workbench/open-repos) (lambda () (opened 'repos))))
        (workbench/open-startup-workspaces)
        (should (equal workbench-test--current-workspace "Home"))
        (nreverse events)))))

(ert-deftest session/startup-workspaces/creates-correct-workspaces ()
  (workbench-test-with-workspaces
    (should-not (workbench-test--startup-events))
    (should (equal workbench-test--workspaces '("Home")))
    (setq workbench-startup-workspaces '(agenda knot repos files slide-library web ai))
    (should (equal (workbench-test--startup-events)
                   '(agenda repos files slide-library web ai display)))
    (should (equal workbench-test--workspaces
                   '("Home" "agenda" "repos" "files" "slides" "web" "ai")))
    (should (equal (workbench-test--startup-events) '(display)))))

(ert-deftest session/startup-workspaces/web-respects-custom-order-failure-and-retry ()
  (workbench-test-with-workspaces
    (setq workbench-startup-workspaces '(web web ai))
    (should (equal (workbench-test--startup-events 'web) '(web ai display)))
    (should (eq (workbench-workspace-state 'web) 'failed))
    (should-not (+workspace-exists-p "web"))
    (should (equal (workbench-test--startup-events) '(web display)))
    (should (eq (workbench-workspace-state 'web) 'inactive))
    (should (equal (workbench-test--startup-events) '(display)))))

(ert-deftest session/startup-workspaces/viewer-can-replace-the-library ()
  (workbench-test-with-workspaces
    (let ((workbench-startup-workspaces '(slides slide-library)) opened)
      (cl-letf (((symbol-function 'workbench/open-slides) (lambda () (setq opened t))))
        (should (equal (workbench-test--startup-events) '(display)))
        (should opened)))))

(ert-deftest session/startup-workspaces/library-shares-slides-and-leaves-live-decks-alone ()
  (workbench-test-with-workspaces
    (setq workbench-startup-workspaces '(slide-library))
    (should (equal (workbench-test--startup-events) '(slide-library display)))
    (should (equal (workbench-test--startup-events) '(display)))))

(ert-deftest session/daily-order-respects-profile-and-grant ()
  (dolist (profile '("work" "personal"))
    (workbench-test-with-workspaces
      (setq workbench/profile profile workbench-knot-startup t
            workbench-startup-workspaces '(knot weeknote repos ai repos files)
            workbench-test--workspaces '("Home" "ai"))
      (let (visits)
        (cl-letf (((symbol-function 'workbench/open-knot) (lambda () (push 'knot visits)))
                  ((symbol-function 'workbench-org/open-weeknote) (lambda () (push 'note visits))))
          (should (equal (workbench-test--startup-events) '(repos files display)))
          (should (equal visits (if (equal profile "work") '(note) '(note knot)))))))))

(ert-deftest session/home-uses-a-name-and-never-opens-jira ()
  (workbench-test-with-workspaces
    (dolist (profile '("personal" "work"))
      (setq workbench/profile profile workbench-test--current-workspace "editing")
      (let (shown)
        (cl-letf (((symbol-function 'workbench-home-show) (lambda () (setq shown t)))
                  ((symbol-function 'workbench-cc-open)
                   (lambda () (ert-fail "Home opened PACE"))))
          (workbench/open-home)
          (should shown)
          (should (equal (+workspace-current-name) "Home")))))))

(ert-deftest session/activation-rejects-recursion-and-a-quit-restores-the-original-state ()
  (workbench-test-with-workspaces
    (let ((n 0))
      (workbench-register-workspace 'demo :label "Test" :icon "T" :description "Synthetic"
        :command (lambda ()
                   (cl-incf n)
                   (should (eq (workbench-workspace-state 'demo) 'opening))
                   (should-error (workbench-workspace-activate 'demo) :type 'user-error)
                   (when (= n 1) (signal 'quit nil))))
      (should (condition-case nil (progn (workbench-workspace-activate 'demo) nil) (quit t)))
      (should (equal '("Home") workbench-test--workspaces))
      (should (eq (workbench-workspace-state 'demo) 'registered))
      (workbench-workspace-activate 'demo)
      (workbench-workspace-activate 'demo)
      (should (= n 2))
      (should (equal (+workspace-current-name) "demo")))))

(ert-deftest session/rollback-error-cannot-leave-the-workspace-permanently-opening ()
  (workbench-test-with-workspaces
    (let ((n 0))
      (workbench-register-workspace 'demo :label "Test" :icon "T" :description "Synthetic"
        :command (lambda () (when (= 1 (cl-incf n)) (error "Failed to initialise"))))
      (cl-letf (((symbol-function '+workspace-kill)
                 (lambda (name &optional _keep)
                   (setq workbench-test--workspaces (remove name workbench-test--workspaces))
                   (error "Late cleanup error"))))
        (should-error (workbench-workspace-activate 'demo)))
      (should (equal (+workspace-current-name) "Home"))
      (should (eq 'failed (workbench-workspace-state 'demo)))
      (workbench-workspace-activate 'demo)
      (should (eq 'active (workbench-workspace-state 'demo)))
      (should (= n 2)))))

(ert-deftest session/startup-restores-workspace-after-quit ()
  (let ((workbench-startup-workspaces '(weeknote))
        (workbench-test--current-workspace "editing"))
    (cl-letf (((symbol-function '+workspace-switch)
               (lambda (name &optional _create) (setq workbench-test--current-workspace name)))
              ((symbol-function 'workbench-org/open-weeknote) (lambda () (signal 'quit nil))))
      (condition-case nil (workbench/open-startup-workspaces) (quit nil))
      (should (equal workbench-test--current-workspace "editing")))))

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
  "A single failed opener must not prevent the other steps or final return."
  (dolist (failure '(agenda ai files repos slide-library web))
    (workbench-test-with-workspaces
      (setq workbench-startup-workspaces '(agenda repos files slide-library web ai))
      (should (equal (workbench-test--startup-events failure)
                     '(agenda repos files slide-library web ai display)))
      (should (= 6 (length workbench-test--workspaces))))))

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
        (positions (make-hash-table :test 'equal))
        rebuilds
        restored)
    (cl-letf (((symbol-function 'selected-frame) (lambda () selected))
              ((symbol-function 'select-frame) (lambda (frame &rest _) (setq selected frame)))
              ((symbol-function 'frame-live-p) (lambda (_) t))
              ((symbol-function 'display-graphic-p) (lambda () t))
              ((symbol-function 'set-frame-parameter)
               (lambda (frame param value) (puthash (cons (or frame selected) param) value positions)))
              ((symbol-function 'frame-parameter)
               (lambda (frame param) (gethash (cons (or frame selected) param) positions)))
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

(ert-deftest session/startup-workspaces/returns-after-failed-switch ()
  "Recover even when Doom fails to switch to Repos before its opener runs."
  (let ((workbench-test--current-workspace "original")
        (workbench--workspace-destinations (copy-tree workbench--workspace-destinations))
        (workbench-startup-workspaces '(repos)))
    (cl-letf (((symbol-function '+workspace-switch)
               (lambda (name &optional _create)
                 (when (equal name "repos") (error "Cannot create Repos"))
                 (setq workbench-test--current-workspace name)))
              ((symbol-function '+workspace/display) #'ignore)
              ((symbol-function 'workbench-org/open-agenda) #'ignore)
              ((symbol-function 'workbench/open-default-ai-workspace) #'ignore)
              ((symbol-function 'workbench/open-slide-library) #'ignore)
              ((symbol-function 'workbench/open-web) #'ignore)
              ((symbol-function 'workbench/open-files) #'ignore))
      (workbench/open-startup-workspaces)
      (should (equal workbench-test--current-workspace "original")))))

;;; test/unit/test-session.el ends here
