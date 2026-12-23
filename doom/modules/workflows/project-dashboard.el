;;; workflows/project-dashboard.el -*- lexical-binding: t; -*-

;; Project intelligence dashboard: overview, git, languages, deps, CI/CD.
;; Split into data collection and rendering sub-modules.

(require 'subr-x)
(unless (featurep 'workbench-dashboard-canvas) (load! "dashboard-canvas"))

(declare-function workbench-view-buffer "../tools/display")
(declare-function workbench-view-save-selections "../tools/display")
(declare-function workbench-view-restore-selections "../tools/display")
(declare-function workbench-async-eval "../tools/async-eval")
(declare-function workbench-async-cancel "../tools/async-eval")
(declare-function workbench-panel-toggle "dashboard-canvas")
(declare-function workbench-panel-watch "dashboard-canvas")
(declare-function workbench-panel--changed "dashboard-canvas")
(declare-function cursor-intangible-mode "cursor-sensor")
(defvar workbench-panel-keys)
(defvar workbench-panel--image)
(declare-function workbench--dashboard-snapshot "project-dashboard-data")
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
(declare-function workbench--dashboard-panel "project-dashboard-paint")
(declare-function workbench--workspace-buffer-name "../system/core")
(defvar doom-user-dir)

(load! "project-dashboard-data")
(load! "project-dashboard-paint")
(load! "project-dashboard-render")

;;; Local snapshots

(defvar workbench--dashboard-cache (make-hash-table :test 'equal)
  "Last successful snapshots, keyed by the canonical checkout directory.")

(defvar workbench--dashboard-pending (make-hash-table :test 'equal)
  "One pending request per checkout, shared across views.")

(defvar-local workbench--dashboard-directory nil
  "Canonical directory of the displayed project.")

(defvar-local workbench--dashboard-data nil
  "Visible snapshot.  Retain it while a replacement is being collected.")

(defun workbench--dashboard-viewers (directory)
  "Return the live dashboard buffers for canonical DIRECTORY."
  (seq-filter (lambda (buffer)
                (equal directory (buffer-local-value 'workbench--dashboard-directory buffer)))
              (buffer-list)))

(defun workbench--dashboard-cache-invalidate (directory)
  "Expire DIRECTORY and retire any response already in flight."
  (let ((key (file-name-as-directory (file-truename directory))))
    (when-let* ((job (gethash key workbench--dashboard-pending)))
      (remhash key workbench--dashboard-pending)
      (workbench-async-cancel job))
    (remhash key workbench--dashboard-cache)))

(defun workbench--dashboard-collect (directory)
  "Get a cached local snapshot for DIRECTORY, synchronously in batch."
  (let ((key (file-name-as-directory (file-truename directory))))
    (or (gethash key workbench--dashboard-cache)
        (when-let* ((data (workbench--dashboard-snapshot key)))
          (puthash key data workbench--dashboard-cache)))))

;;; Keyboard actions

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
    (dolist (key workbench-panel-keys)
      (define-key map (kbd (car key)) (cadr key)))
    (define-key map [backtab] #'backward-button)
    map)
  "Keymap for the project dashboard buffer.")

(defun workbench--dashboard-after-pull (path)
  "Expire project snapshots within the checkout at PATH."
  (let ((root (file-name-as-directory (file-truename path))))
    (dolist (dir (append (hash-table-keys workbench--dashboard-cache)
                         (hash-table-keys workbench--dashboard-pending)))
      (when (string-prefix-p root dir)
        (workbench--dashboard-cache-invalidate dir)))
    (dolist (buffer (buffer-list))
      (with-current-buffer buffer
        (when (and workbench--dashboard-directory
                   (derived-mode-p 'workbench-project-dashboard-mode)
                   (string-prefix-p root workbench--dashboard-directory))
          (setq-local header-line-format
                      (propertize "  Repository updated. Press [R] to refresh." 'face 'warning)))))))

(add-hook 'workbench-repos-after-pull-hook #'workbench--dashboard-after-pull)

(defun workbench--dashboard-release-cache ()
  "Cancel the job and expire cached data once the last viewer closes."
  (when workbench--dashboard-directory
    (unless (delq (current-buffer) (workbench--dashboard-viewers workbench--dashboard-directory))
      (workbench--dashboard-cache-invalidate workbench--dashboard-directory))
    (setq workbench--dashboard-directory nil workbench--dashboard-data nil)))

(define-derived-mode workbench-project-dashboard-mode special-mode "Project Dashboard"
  "Major mode for the workbench project dashboard."
  (setq-local truncate-lines nil truncate-partial-width-windows nil word-wrap t)
  (workbench-panel-watch #'workbench--dashboard-redraw
                         (lambda (w) (and workbench--dashboard-data (workbench-panel--changed w))))
  (cursor-intangible-mode 1)
  (add-hook 'change-major-mode-hook #'workbench--dashboard-release-cache nil t)
  (add-hook 'kill-buffer-hook #'workbench--dashboard-release-cache nil t))

(with-eval-after-load 'evil-snipe
  (add-to-list 'evil-snipe-disabled-modes 'workbench-project-dashboard-mode))

(after! evil
  (evil-set-initial-state 'workbench-project-dashboard-mode 'normal)
  (dolist (action workbench--dashboard-actions)
    (evil-define-key 'normal workbench-project-dashboard-mode-map
      (kbd (car action)) (nth 2 action)))
  (dolist (key workbench-panel-keys)
    (evil-define-key 'normal workbench-project-dashboard-mode-map (kbd (car key)) (cadr key)))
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
  (when workbench--dashboard-directory
    (workbench--dashboard-cache-invalidate workbench--dashboard-directory)
    (workbench--dashboard-request workbench--dashboard-directory)))

(defun workbench--dashboard-render-section (fn &rest args)
  "Render FN with ARGS, retaining a stable section identity."
  (let ((start (point)))
    (condition-case nil
        (apply fn args)
      (error (insert (propertize "  Section unavailable. Press [R] to retry.\n" 'face 'warning))))
    (put-text-property start (point) 'workbench-section fn)))

(defun workbench--dashboard-anchor ()
  "Identify point by its section and character offset within that section."
  (let ((section (get-text-property (point) 'workbench-section)))
    (when section
      (cons section (- (point) (or (previous-single-property-change
                                    (1+ (point)) 'workbench-section) (point-min)))))))

(defun workbench--dashboard-goto (anchor &optional scroll)
  "Move to the position represented by ANCHOR, falling back to the top."
  (goto-char (point-min))
  (if-let* ((anchor)
            (start (text-property-any (point-min) (point-max) 'workbench-section (car anchor))))
      (goto-char (min (+ start (cdr anchor))
                      (1- (or (next-single-property-change start 'workbench-section) (point-max)))))
    ;; An Evil box cursor on an image outlines the entire canvas.
    (when (and workbench-panel--image (not scroll))
      (forward-line 1)
      (skip-chars-forward " "))))

(defun workbench--dashboard-redraw ()
  "Reflow the local snapshot without switching windows or starting any jobs."
  (when workbench--dashboard-directory
    (let* ((directory workbench--dashboard-directory)
           (data workbench--dashboard-data)
           (overview (or (plist-get data :overview)
                         (list :name (file-name-nondirectory (directory-file-name directory))
                               :path (abbreviate-file-name directory))))
           (inhibit-read-only t)
           (selection (workbench-view-save-selections #'workbench--dashboard-anchor))
           (starts (mapcar (lambda (w)
                             (cons w (save-excursion
                                       (goto-char (window-start w))
                                       (workbench--dashboard-anchor))))
                           (get-buffer-window-list nil nil t))))
      (erase-buffer)
      (let ((graphic (and data (workbench--dashboard-panel data))))
        (unless graphic
          (workbench--dashboard-render-section #'workbench--dashboard-render-overview overview))
        (workbench--dashboard-render-section #'workbench--dashboard-render-actions directory overview)
        (when data
          (unless graphic
            (workbench--dashboard-render-section #'workbench--dashboard-render-git (plist-get data :git))
            (workbench--dashboard-render-section #'workbench--dashboard-render-languages
                                                 (plist-get data :languages)))
          (workbench--dashboard-render-section #'workbench--dashboard-render-commands
                                               (plist-get data :commands))
          (workbench--dashboard-render-section #'workbench--dashboard-render-dependencies
                                               (plist-get data :deps))
          (workbench--dashboard-render-section #'workbench--dashboard-render-cicd (plist-get data :cicd))
          (workbench--dashboard-render-section #'workbench--dashboard-render-recent
                                               (plist-get data :recent)
                                               (and graphic (plist-get overview :contributors)))
          (workbench--dashboard-render-section #'workbench--dashboard-render-readme
                                               directory (plist-get data :readme))))
      (workbench-view-restore-selections selection #'workbench--dashboard-goto)
      (save-excursion
        (dolist (entry starts)
          (when (window-live-p (car entry))
            (workbench--dashboard-goto (cdr entry) t)
            (set-window-start (car entry) (point) t)))))))

(defun workbench--dashboard-publish (directory key data)
  "Only publish DATA if KEY still owns the request for DIRECTORY."
  (when (eq key (gethash directory workbench--dashboard-pending))
    (remhash directory workbench--dashboard-pending)
    (when data (puthash directory data workbench--dashboard-cache))
    (dolist (buffer (workbench--dashboard-viewers directory))
      (with-current-buffer buffer
        (if data
            (progn
              (setq workbench--dashboard-data data header-line-format nil)
              (workbench--dashboard-redraw))
          (setq header-line-format
                (propertize (if workbench--dashboard-data
                                "  Refresh failed. Showing cached data. Press [R] to retry."
                              "  Project details unavailable. Press [R] to retry.")
                            'face 'warning)))))))

(defun workbench--dashboard-request (directory)
  "Share a local worker for DIRECTORY.  Leave the editor usable while it runs."
  (let ((active (gethash directory workbench--dashboard-pending)))
    (dolist (buffer (workbench--dashboard-viewers directory))
      (with-current-buffer buffer
        (setq header-line-format "  Reading local project details…")
        (unless workbench--dashboard-data (workbench--dashboard-redraw))))
    (unless active
      (let ((key (make-symbol "project-dashboard")))
        (puthash directory key workbench--dashboard-pending)
        (if (or noninteractive (file-remote-p directory))
            (workbench--dashboard-publish directory key
                                          (ignore-errors (workbench--dashboard-collect directory)))
          (let ((form (list 'progn
                            (list 'load (expand-file-name "modules/tools/shell.el" doom-user-dir) nil t)
                            (list 'load (expand-file-name "modules/workflows/repos-data.el" doom-user-dir) nil t)
                            (list 'load (expand-file-name "modules/workflows/project-dashboard-data.el"
                                                         doom-user-dir) nil t)
                            (list 'workbench--dashboard-snapshot directory))))
            (condition-case nil
                (workbench-async-eval key form
                                      (lambda (data) (workbench--dashboard-publish directory key data))
                                      45 "Project snapshot")
              (error (workbench--dashboard-publish directory key nil)))))))))

(defun workbench/open-project-dashboard (directory)
  "Show project actions immediately and reuse or collect DIRECTORY's snapshot."
  (let* ((root (file-name-as-directory (file-truename directory)))
         (name (workbench--workspace-buffer-name "workbench" (+workspace-current-name)))
         (buffer (workbench-view-buffer name 'workbench-project-dashboard-mode)))
    (switch-to-buffer buffer)
    (unless (derived-mode-p 'workbench-project-dashboard-mode)
      (workbench-project-dashboard-mode))
    (unless (equal workbench--dashboard-directory root)
      (workbench--dashboard-release-cache)
      (let ((inhibit-read-only t)) (erase-buffer)))
    (setq-local workbench--workspace-buffer-role "workbench"
                default-directory root workbench--dashboard-directory root)
    (if-let* ((cached (gethash root workbench--dashboard-cache)))
        (progn
          (setq workbench--dashboard-data cached header-line-format nil)
          (workbench--dashboard-redraw))
      (workbench--dashboard-request root))
    buffer))

(provide 'workbench-project-dashboard)
