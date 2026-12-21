;;; workflows/repos-render.el -*- lexical-binding: t; -*-

;; Repos owns state and user actions. This module lays out cached rows and
;; exposes row identity without launching scans, fetches or other processes.

(require 'cl-lib)
(require 'seq)
(declare-function workbench-view-window "../tools/display")
(declare-function workbench-view-buffer "../tools/display")
(declare-function workbench-view-save-selections "../tools/display")
(declare-function workbench-view-restore-selections "../tools/display")
(declare-function make-vtable "vtable")
(declare-function workbench-repos-mode "repos")
(declare-function workbench-icon "../tools/display")
(declare-function workbench-insert-groups "../tools/display")

(defvar workbench-repos--buffer-name)
(defvar workbench-repos--statuses)
(defvar workbench-repos--stale-reason)
(defvar workbench-repos--commands)
(defvar workbench-repos--current-filter)
(defvar workbench-repos--current-sort)
(defvar workbench-repos--current-search)
(defvar workbench-repos--rendered-width)

;;; ── Faces ──────────────────────────────────────────────────────────────────

(defgroup workbench-repos nil
  "Faces for the workbench Repos dashboard."
  :group 'workbench)

(defface workbench-repos-clean
  '((t :inherit success))
  "Face for clean repo status indicators."
  :group 'workbench-repos)

(defface workbench-repos-dirty
  '((t :inherit warning))
  "Face for dirty repo status indicators."
  :group 'workbench-repos)

(defface workbench-repos-behind
  '((t :inherit error))
  "Face for repos behind remote."
  :group 'workbench-repos)

(defface workbench-repos-branch
  '((t :inherit font-lock-constant-face))
  "Face for branch names."
  :group 'workbench-repos)

(defface workbench-repos-name
  '((t :inherit bold))
  "Face for repo names."
  :group 'workbench-repos)

(defface workbench-repos-dim
  '((t :inherit shadow))
  "Face for secondary information."
  :group 'workbench-repos)

;;; ── Rendering ──────────────────────────────────────────────────────────────

(defun workbench-repos--width (&optional window)
  "Fit the table to all visible copies of the buffer displayed by WINDOW."
  (let ((buffer (if window (window-buffer window) (current-buffer))))
    (min 150 (window-body-width (workbench-view-window buffer)))))

(defun workbench-repos--path-at-point ()
  "Return the repo path at point, or nil."
  (or (when (fboundp 'vtable-current-object)
        (when-let* ((obj (vtable-current-object)))
          (plist-get obj :path)))
      (get-text-property (line-beginning-position) 'workbench-repos-path)))

(defun workbench-repos--render (repos)
  "Render REPOS, keeping the selected checkout when it is still visible."
  (let ((buf (workbench-view-buffer workbench-repos--buffer-name 'workbench-repos-mode)))
    (with-current-buffer buf
      (unless (derived-mode-p 'workbench-repos-mode)
        (workbench-repos-mode))
      (let ((inhibit-read-only t)
            (selected (workbench-view-save-selections #'workbench-repos--path-at-point)))
        (setq workbench-repos--rendered-width (workbench-repos--width))
        (erase-buffer)
        (when (and workbench-repos--statuses workbench-repos--stale-reason)
          (workbench-insert-groups
           (mapcar (lambda (label) (propertize label 'face 'warning))
                   (list (if (eq workbench-repos--stale-reason 'scan)
                             "Scan failed." "Status refresh failed.")
                         "Showing cached rows." "Press [r] to retry."))
           workbench-repos--rendered-width))
        (if (null repos)
            (workbench-repos--render-empty)
          (workbench-repos--render-header repos)
          (workbench-repos--render-toolbar)
          (workbench-repos--render-footer)
          (insert "\n")
          (workbench-repos--render-table repos))
        (workbench-view-restore-selections selected #'workbench-repos--select-row)))
    buf))

(defun workbench-repos--select-row (&optional selected)
  "Select the row for SELECTED path or the first row still visible."
  (goto-char (point-min))
  (let (first match)
    (while (and (not match) (not (eobp)))
      (when-let* ((path (workbench-repos--path-at-point)))
        (unless first (setq first (point)))
        (when (or (null selected) (equal path selected))
          (setq match (point))))
      (forward-line 1))
    (goto-char (or match first (point-min)))))

(defun workbench-repos--show-message (text)
  "Display TEXT in an actionable Repos buffer before a successful scan."
  (with-current-buffer (workbench-view-buffer workbench-repos--buffer-name 'workbench-repos-mode)
    (unless (derived-mode-p 'workbench-repos-mode)
      (workbench-repos-mode))
    (let ((inhibit-read-only t))
      (erase-buffer)
      (insert "\n  " text "\n")
      (goto-char (point-min)))))

(defun workbench-repos--render-empty ()
  "Distinguish a filtered view from a scan with no checkouts."
  (if workbench-repos--statuses
      (progn
        (workbench-repos--render-toolbar)
        (insert "\n  No matches. Press [c] to clear search and filters.\n"))
    (insert "\n  " (propertize "No repos found" 'face 'shadow) "\n\n"
            "  Configure roots in profiles/local.el and press [r] to rescan.\n"
            "    (setq workbench-repos-roots '(\"~/code/\"))\n")))

(defalias 'workbench-repos--icon #'workbench-icon)

(defun workbench-repos--separator ()
  "Insert a visual separator."
  (insert "  " (propertize (make-string (max 1 (min 64 (- workbench-repos--rendered-width 4))) ?─)
                           'face 'shadow)
          "\n"))

(defun workbench-repos--insert-groups (groups &optional limit)
  "Insert GROUPS within LIMIT columns and the table's rendered width."
  (workbench-insert-groups groups (min (or limit 106) (- workbench-repos--rendered-width 2))))

(defun workbench-repos--stat (count label face family icon)
  "Build a single COUNT and LABEL with FACE and an optional FAMILY ICON."
  (let ((glyph (workbench-repos--icon family icon face)))
    (concat (unless (string-empty-p glyph) (concat glyph " "))
            (propertize (format "%d %s" count label) 'face face))))

(defun workbench-repos--render-header (repos)
  "Render the summary header for REPOS."
  (let* ((total (length repos))
         (dirty (cl-count-if (lambda (r) (eq (plist-get r :state) 'dirty)) repos))
         (clean (cl-count-if (lambda (r) (eq (plist-get r :state) 'clean)) repos))
         (unknown (- total dirty clean))
         (behind (cl-count-if (lambda (r) (> (plist-get r :behind) 0)) repos))
         (ahead (cl-count-if (lambda (r) (> (plist-get r :ahead) 0)) repos))
         (stashed (cl-count-if (lambda (r) (> (or (plist-get r :stash) 0) 0)) repos)))
    (insert "\n")
    (insert "  "
            (workbench-repos--icon 'nerd-icons-octicon "nf-oct-repo" 'font-lock-keyword-face)
            " "
            (propertize "REPOS" 'face '(:weight bold :height 1.3))
            "\n\n")
    (workbench-repos--insert-groups
     (list (concat (propertize (format "%d" total) 'face '(:weight bold))
                   (propertize (if (= total 1) " repo" " repos") 'face 'shadow))
           (workbench-repos--stat clean "clean" 'workbench-repos-clean
                                  'nerd-icons-octicon "nf-oct-check")
           (when (> unknown 0) (propertize (format "%d unknown" unknown) 'face 'warning))
           (when (> dirty 0)
             (workbench-repos--stat dirty "dirty" 'workbench-repos-dirty
                                    'nerd-icons-octicon "nf-oct-dot_fill"))
           (when (> behind 0)
             (workbench-repos--stat behind "behind" 'workbench-repos-behind
                                    'nerd-icons-codicon "nf-cod-arrow_down"))
           (when (> ahead 0)
             (workbench-repos--stat ahead "ahead" 'workbench-repos-dim
                                    'nerd-icons-codicon "nf-cod-arrow_up"))
           (when (> stashed 0)
             (workbench-repos--stat stashed "stashed" 'workbench-repos-dim
                                    'nerd-icons-octicon "nf-oct-archive"))))
    (insert "\n")))

(defun workbench-repos--render-toolbar ()
  "Render the filter/sort toolbar."
  (insert "  "
          (workbench-repos--icon 'nerd-icons-mdicon "nf-md-filter" 'shadow) " "
          (propertize (capitalize (symbol-name workbench-repos--current-filter))
                      'face 'font-lock-keyword-face)
          "    "
          (workbench-repos--icon 'nerd-icons-mdicon "nf-md-sort" 'shadow) " "
          (propertize (capitalize (symbol-name workbench-repos--current-sort))
                      'face 'font-lock-keyword-face))
  (when (not (string-empty-p workbench-repos--current-search))
    (insert "    "
            (workbench-repos--icon 'nerd-icons-mdicon "nf-md-magnify" 'shadow) " "
            (propertize workbench-repos--current-search
                        'face 'font-lock-keyword-face)))
  (insert "\n")
  (workbench-repos--separator))

(defun workbench-repos--render-table (repos)
  "Render REPOS as a vtable, prioritizing status and sync in narrow splits."
  (require 'vtable)
  (let* ((width workbench-repos--rendered-width)
         (wide (>= width 106))
         (compact (< width 58))
         (tiny (< width 44))
         (status-width (if tiny 8 12))
         (sync-width (if (< width 36) 8 11))
         ;; Reserve the pip, separators and breathing room.  The wide
         ;; layout also has a timestamp and double-width separators.
         (names (- width status-width sync-width (cond (wide 34) (compact 6) (t 7))))
         (name-width (if compact (max 5 names) (min (if wide 42 30) (/ names 2))))
         (branch-width (- names name-width)))
    (make-vtable
     :use-header-line nil
     :face 'default
     :separator-width (if wide 2 1)
     :objects repos
     :actions '("RET" workbench-repos-open-project
                "g" workbench-repos-magit)
     :columns
     (delq nil
           (list
            (list :name "" :width (if wide 3 1)
                  :getter (lambda (repo _table) (plist-get repo :state))
                  :formatter (lambda (state)
                               (propertize (if (eq state 'unknown) "?" "●")
                                           'face (if (eq state 'clean)
                                                     'workbench-repos-clean
                                                   'workbench-repos-dirty))))
            (list :name "Repository" :min-width (min 24 name-width) :max-width name-width
                  :getter (lambda (repo _table) (plist-get repo :name))
                  :formatter (lambda (name) (propertize name 'face 'workbench-repos-name)))
            (unless compact
              (list :name "Branch" :min-width (min 24 branch-width) :max-width branch-width
                    :getter (lambda (repo _table) (plist-get repo :branch))
                    :formatter (lambda (branch) (propertize branch 'face 'workbench-repos-branch))))
            (list :name "Status" :width status-width
                  :getter (lambda (repo _table)
                            (pcase (plist-get repo :state)
                              ('clean "✓ clean")
                              ('dirty (format (if tiny "%d dirty" "%d changed") (plist-get repo :dirty)))
                              (_ "unknown")))
                  :formatter (lambda (status)
                               (propertize status 'face (if (string-prefix-p "✓" status)
                                                            'workbench-repos-clean
                                                          'workbench-repos-dirty))))
            (list :name "Sync" :width sync-width
                  :getter (lambda (repo _table) (workbench-repos--sync-label repo))
                  :formatter (lambda (sync)
                               (propertize sync 'face (if (string-match-p "↓" sync)
                                                          'workbench-repos-behind
                                                        'workbench-repos-dim))))
            (when wide
              (list :name "Last Commit" :width 18
                    :getter (lambda (repo _table) (or (plist-get repo :last-commit) ""))
                    :formatter (lambda (time) (propertize time 'face 'workbench-repos-dim)))))))))

(defun workbench-repos--sync-label (repo)
  "Return the outgoing, incoming and stashed counts for REPO."
  (let ((ahead (plist-get repo :ahead))
        (behind (plist-get repo :behind))
        (stash (or (plist-get repo :stash) 0)))
    (string-join (delq nil (list (when (> ahead 0) (format "↑%d" ahead))
                                 (when (> behind 0) (format "↓%d" behind))
                                 (when (> stash 0) (format "⚑%d" stash))))
                 " ")))

(defun workbench-repos--render-footer ()
  "Wrap shortcuts between commands, keeping each key with its label."
  (workbench-repos--insert-groups
   (mapcar (lambda (entry)
             (concat (propertize (format "[%s]" (car entry)) 'face 'font-lock-keyword-face)
                     " " (cadr entry)))
           workbench-repos--commands)
   78))

(provide 'workbench-repos-render)
;;; repos-render.el ends here
