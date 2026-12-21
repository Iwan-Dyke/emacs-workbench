;;; workflows/project-dashboard.el -*- lexical-binding: t; -*-

;; Project intelligence dashboard: overview, git, languages, deps, CI/CD.
;; Split into data collection and rendering sub-modules.

(require 'subr-x)

(declare-function workbench-view-buffer "../tools/display")
(declare-function workbench--dashboard-cicd "project-dashboard-data")
(declare-function workbench--dashboard-dependencies "project-dashboard-data")
(declare-function workbench--dashboard-detect-task-runner "project-dashboard-data")
(declare-function workbench--dashboard-git-snapshot "project-dashboard-data")
(declare-function workbench--dashboard-overview "project-dashboard-data")
(declare-function workbench--dashboard-readme "project-dashboard-data")
(declare-function workbench--dashboard-render-actions "project-dashboard-render")
(declare-function workbench--dashboard-render-cicd "project-dashboard-render")
(declare-function workbench--dashboard-render-commands "project-dashboard-render")
(declare-function workbench--dashboard-render-dependencies "project-dashboard-render")
(declare-function workbench--dashboard-render-git "project-dashboard-render")
(declare-function workbench--dashboard-render-languages "project-dashboard-render")
(declare-function workbench--dashboard-render-overview "project-dashboard-render")
(declare-function workbench--dashboard-render-readme "project-dashboard-render")
(declare-function workbench--dashboard-render-recent "project-dashboard-render")
(declare-function workbench/toggle-popup-terminal "../tools/terminals")
(declare-function workbench--directory-name "../tools/files")
(declare-function workbench--project-root "../tools/files")
(declare-function workbench/open-files "../tools/files")
(declare-function workbench/open-project-tree "../tools/files")
(declare-function workbench/toggle-project-ai "ai")


(load! "project-dashboard-data")
(load! "project-dashboard-render")

;;; ── Cache ──────────────────────────────────────────────────────────────────

(defvar workbench--dashboard-cache (make-hash-table :test 'equal)
  "Cache of collected dashboard data, keyed by truename directory.")

(defun workbench--dashboard-cache-invalidate (directory)
  "Remove cached data for DIRECTORY."
  (remhash (file-name-as-directory (file-truename directory)) workbench--dashboard-cache))

(defun workbench--dashboard-collect (directory)
  "Collect all dashboard data for DIRECTORY. Returns plist.
Uses cache if available; call `workbench--dashboard-cache-invalidate' to force
re-collection."
  (let ((key (file-name-as-directory (file-truename directory))))
    (or (gethash key workbench--dashboard-cache)
        (let* ((snapshot (workbench--dashboard-git-snapshot key))
               (data (list :overview (workbench--dashboard-overview key snapshot)
                           :git (plist-get snapshot :git)
                           :languages (plist-get snapshot :languages)
                           :commands (workbench--dashboard-detect-task-runner key)
                           :deps (workbench--dashboard-dependencies key)
                           :cicd (workbench--dashboard-cicd key)
                           :recent (plist-get snapshot :recent))))
          (puthash key data workbench--dashboard-cache)
          data))))

;;; ── Keymap ─────────────────────────────────────────────────────────────────

(defconst workbench--dashboard-actions
  '(("f" "files" project-find-file)
    ("s" "search" project-find-regexp)
    ("g" "git" magit-status)
    ("t" "term" workbench/toggle-popup-terminal)
    ("a" "ai" workbench/toggle-project-ai)
    ("e" "explorer" workbench/open-project-tree)
    ("R" "refresh" workbench/refresh-project-dashboard)
    ("r" "readme" workbench--dashboard-open-readme :has-readme))
  "Key, label, command and optional overview property for each action.")

(defvar workbench-project-dashboard-mode-map
  (let ((map (make-sparse-keymap)))
    (dolist (action workbench--dashboard-actions)
      (define-key map (kbd (car action)) (nth 2 action)))
    (define-key map (kbd "TAB") #'forward-button)
    (define-key map [backtab] #'backward-button)
    map)
  "Keymap for the project dashboard buffer.")

(defvar-local workbench--dashboard-directory nil
  "Canonical directory of the displayed project.")

(defun workbench--dashboard-after-pull (path)
  "Expire project snapshots within the checkout at PATH."
  (let ((root (file-name-as-directory (file-truename path))))
    (dolist (dir (hash-table-keys workbench--dashboard-cache))
      (when (string-prefix-p root dir)
        (remhash dir workbench--dashboard-cache)))
    (dolist (buffer (buffer-list))
      (with-current-buffer buffer
        (when (and workbench--dashboard-directory
                   (derived-mode-p 'workbench-project-dashboard-mode)
                   (string-prefix-p root workbench--dashboard-directory))
          (setq-local header-line-format
                      (propertize "  Repository updated. Press [R] to refresh." 'face 'warning)))))))

(add-hook 'workbench-repos-after-pull-hook #'workbench--dashboard-after-pull)

(defun workbench--dashboard-release-cache ()
  "Discard this project's data when its dashboard closes or changes projects."
  (when workbench--dashboard-directory
    (remhash workbench--dashboard-directory workbench--dashboard-cache)))

(define-derived-mode workbench-project-dashboard-mode special-mode "Project Dashboard"
  "Major mode for the workbench project dashboard."
  (setq-local truncate-lines nil truncate-partial-width-windows nil word-wrap t)
  (add-hook 'kill-buffer-hook #'workbench--dashboard-release-cache nil t))

(with-eval-after-load 'evil-snipe
  (add-to-list 'evil-snipe-disabled-modes 'workbench-project-dashboard-mode))

(after! evil
  (evil-set-initial-state 'workbench-project-dashboard-mode 'normal)
  (dolist (action workbench--dashboard-actions)
    (evil-define-key 'normal workbench-project-dashboard-mode-map
      (kbd (car action)) (nth 2 action)))
  (evil-define-key 'normal workbench-project-dashboard-mode-map
    (kbd "TAB") #'forward-button
    [tab] #'forward-button
    [backtab] #'backward-button))

;;; ── Entry Points ───────────────────────────────────────────────────────────

(defun workbench--dashboard-open-readme ()
  "Open the project README in a separate buffer."
  (interactive)
  (let ((dir (or (bound-and-true-p workbench--dashboard-directory) default-directory)))
    (if-let* ((readme (workbench--dashboard-readme dir)))
        (find-file readme)
      (user-error "No readable README found"))))

(defun workbench/refresh-project-dashboard ()
  "Refresh the current project dashboard (re-collects all data)."
  (interactive)
  (when (bound-and-true-p workbench--dashboard-directory)
    (workbench--dashboard-cache-invalidate workbench--dashboard-directory)
    (workbench/open-project-dashboard workbench--dashboard-directory)))

(defun workbench--dashboard-render-section (fn &rest args)
  "Call FN with ARGS, catching and reporting errors inline."
  (condition-case err
      (apply fn args)
    (error
     (insert (propertize (format "  [error: %s]\n" (error-message-string err))
                         'face 'error)))))

(defun workbench/open-project-dashboard (directory)
  "Open the project intelligence dashboard for DIRECTORY."
  (let* ((project-directory (file-name-as-directory (file-truename directory)))
         (workspace-name (+workspace-current-name))
         (buffer (workbench-view-buffer (workbench--workspace-buffer-name "workbench" workspace-name)
                                        'workbench-project-dashboard-mode))
         (data (workbench--dashboard-collect project-directory))
         (overview (plist-get data :overview))
         (git (plist-get data :git))
         (languages (plist-get data :languages))
         (deps (plist-get data :deps))
         (cicd (plist-get data :cicd))
         (recent (plist-get data :recent)))
    (switch-to-buffer buffer)
    (unless (equal workbench--dashboard-directory project-directory)
      (workbench--dashboard-release-cache))
    (let ((inhibit-read-only t))
      (erase-buffer)
      (workbench--dashboard-render-section #'workbench--dashboard-render-overview overview)
      (workbench--dashboard-render-section #'workbench--dashboard-render-actions project-directory overview)
      (workbench--dashboard-render-section #'workbench--dashboard-render-git git)
      (workbench--dashboard-render-section #'workbench--dashboard-render-languages languages)
      (workbench--dashboard-render-section #'workbench--dashboard-render-commands (plist-get data :commands))
      (workbench--dashboard-render-section #'workbench--dashboard-render-dependencies deps)
      (workbench--dashboard-render-section #'workbench--dashboard-render-cicd cicd)
      (workbench--dashboard-render-section #'workbench--dashboard-render-recent recent)
      (workbench--dashboard-render-section #'workbench--dashboard-render-readme project-directory))
    (goto-char (point-min))
    (workbench-project-dashboard-mode)
    (setq-local workbench--workspace-buffer-role "workbench")
    (setq-local default-directory project-directory)
    (setq-local workbench--dashboard-directory project-directory)))

(provide 'workbench-project-dashboard)
