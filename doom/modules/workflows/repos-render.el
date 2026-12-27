;;; workflows/repos-render.el -*- lexical-binding: t; -*-

;; Repos owns state and user actions. This module lays out cached rows and
;; exposes row identity without launching scans, fetches or other processes.

(require 'cl-lib)
(require 'seq)
(declare-function workbench-view-window "../tools/display")
(declare-function workbench-view-text-only-p "../tools/display")
(declare-function workbench-view-save-selections "../tools/display")
(declare-function workbench-view-restore-selections "../tools/display")
(declare-function workbench-view-save-starts "../tools/display")
(declare-function workbench-view-restore-starts "../tools/display")
(declare-function make-vtable "vtable")
(declare-function workbench-icon "../tools/display")
(declare-function workbench-insert-groups "../tools/display")
(declare-function workbench-panel-columns "dashboard-canvas")
(declare-function workbench-panel-insert "dashboard-canvas")
(declare-function workbench-panel-hit "dashboard-canvas")
(declare-function workbench-panel-emblem "dashboard-design")
(declare-function workbench-panel-frame "dashboard-design")
(declare-function workbench-canvas-grid "../tools/canvas-ui")
(declare-function workbench-canvas-label-at "../tools/canvas-ui")
(declare-function workbench-panel-style-selection "dashboard-canvas")
(declare-function workbench-repos--search "repos-data")
(declare-function workbench-repos--filter "repos-data")
(declare-function workbench-repos--pullable "repos-data")
(declare-function workbench-repos--checkout-p "repos-data")

(defvar workbench-repos-filter-names)
(defvar workbench-repos--scan-time)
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
    (workbench-panel-columns (workbench-view-window buffer) 184)))

(defun workbench-repos--path-at-point ()
  "Return the repo path at point, or nil."
  (or (when (fboundp 'vtable-current-object)
        (when-let* ((obj (vtable-current-object)))
          (plist-get obj :path)))
      (get-text-property (line-beginning-position) 'workbench-repos-path)))

(defun workbench-repos--selected-checkout (repo)
  "Resolve a vtable REPO or the current row and reject stale paths."
  (let ((path (or (plist-get repo :path) (workbench-repos--path-at-point))))
    (unless path (user-error "No repo at point"))
    (unless (workbench-repos--checkout-p path)
      (user-error "Checkout is no longer available. Press [r] to refresh"))
    path))

(defun workbench-repos--render-table-view (repos on-filter)
  "Draw REPOS with ON-FILTER, retaining selection in each visible window."
  (let ((inhibit-read-only t)
        (selected (workbench-view-save-selections #'workbench-repos--path-at-point))
        (starts (workbench-view-save-starts #'workbench-repos--path-at-point)))
    (erase-buffer)
    (let ((graphic (and workbench-repos--statuses (workbench-repos--summary-panel on-filter))))
      (setq workbench-repos--rendered-width (workbench-repos--width))
      (when (and workbench-repos--statuses workbench-repos--stale-reason)
        (workbench-insert-groups
         (mapcar (lambda (label) (propertize label 'face 'warning))
                 (list (if (eq workbench-repos--stale-reason 'scan)
                           "Scan failed." "Status refresh failed.")
                       "Showing cached rows." "Press [r] to retry."))
         workbench-repos--rendered-width))
      (setq-local line-spacing (when graphic 0.16))
      (workbench-panel-style-selection graphic)
      (unless graphic
        (when repos (workbench-repos--render-header repos))
        (when (or repos workbench-repos--statuses) (workbench-repos--render-toolbar)))
      (if (null repos)
          (workbench-repos--render-empty)
        (workbench-repos--render-footer (length repos) graphic)
        (insert "\n")
        (workbench-repos--render-table repos)))
    (workbench-view-restore-selections selected #'workbench-repos--select-row)
    (workbench-view-restore-starts starts (lambda (path) (workbench-repos--select-row path t)))))

(defun workbench-repos--select-row (&optional selected scroll)
  "Find SELECTED or the first row. When restoring SCROLL, keep headers visible."
  (goto-char (point-min))
  (unless (and scroll (not selected))
    (let (first match)
      (while (and (not match) (not (eobp)))
        (when-let* ((path (workbench-repos--path-at-point)))
          (unless first (setq first (point)))
          (when (or (null selected) (equal path selected))
            (setq match (point))))
        (forward-line 1))
      (goto-char (or match (unless scroll first) (point-min))))))

(defun workbench-repos--render-empty ()
  "Distinguish a filtered view from a scan with no checkouts."
  (if workbench-repos--statuses
      (insert "\n  No matches. Press [c] to clear search and filters.\n")
    (insert "\n  " (propertize "No repos found" 'face 'shadow) "\n\n"
            "  Configure roots in profiles/local.el and press [r] to rescan.\n"
            "    (setq workbench-repos-roots '(\"~/code/\"))\n")))

(defalias 'workbench-repos--icon #'workbench-icon)

(defun workbench-repos--counts ()
  "Summarize the current name search before applying its status filter."
  (let ((rows (workbench-repos--search workbench-repos--current-search workbench-repos--statuses)))
    (list :filters (mapcar (lambda (key)
                             (cons key (length (workbench-repos--filter key rows))))
                           workbench-repos-filter-names)
          :eligible (length (workbench-repos--pullable rows))
          :stashed (cl-count-if (lambda (r) (> (or (plist-get r :stash) 0) 0)) rows))))

(defun workbench-repos--panel-height (width)
  "Return the height of the summary at logical WIDTH."
  (if (< width 660) 209 134))

(defun workbench-repos--paint (brush width counts on-filter)
  "Draw clickable status filters with BRUSH and COUNTS within WIDTH."
  (let* ((compact (< width 660))
         (columns (if compact 3 6))
         (cells (workbench-canvas-grid (- width 4) columns (if (< width 900) 7 10)))
         (mark (if compact 0 (workbench-panel-emblem brush 4 30 34)))
         (offset (if (> mark 0) (+ mark 13) 0))
         (search (unless (string-empty-p workbench-repos--current-search)
                   (concat "Matching " workbench-repos--current-search "    ")))
         (summary (format "%s%d eligible for pull    %d with stashes"
                          (or search "") (plist-get counts :eligible) (plist-get counts :stashed)))
         (time (if workbench-repos--scan-time
                   (format-time-string "Local scan  %H:%M" workbench-repos--scan-time)
                 "Local status")))
    (workbench-canvas-label-at brush 2 "Repositories" (+ 3 offset) 21 (- width 146 offset) :fg)
    (workbench-canvas-label-at brush 0 time (- width 144) 21 140 :muted 'right)
    (workbench-canvas-label-at brush 0 summary (+ 4 offset) 45 (- width offset (if compact 8 187)) :muted)
    (workbench-canvas-label-at brush 0 (format "Sorted by %s" workbench-repos--current-sort)
                              (if compact 4 (- width 184)) (if compact 65 45)
                              180 :muted (unless compact 'right))
    (cl-loop for (key . n) in (plist-get counts :filters) for i from 0
             for cell = (nth (% i columns) cells)
             for x = (+ 2 (car cell))
             for y = (+ (if compact 83 64) (* (/ i columns) 62))
             for w = (cdr cell)
             for active = (eq key workbench-repos--current-filter)
             for tone = (and (> n 0) (pcase key
                                       ('unknown :bad) ((or 'dirty 'behind) :warn)
                                       ('ahead :accent)))
             do
             (workbench-panel-frame brush x y w 55 active 8)
             (workbench-canvas-label-at brush 0 (capitalize (symbol-name key))
                                        (+ x 11) (+ y 15) (- w 30) (if active :accent :muted))
             (workbench-canvas-label-at brush 0 (number-to-string (1+ i))
                                        (- (+ x w) 23) (+ y 15) 13 :muted 'right)
             (workbench-canvas-label-at brush 2 (number-to-string n) (+ x 11) (+ y 37) (- w 21)
                                        (or tone (if active :accent :fg)))
             (let ((filter key))
               (workbench-panel-hit x y w 55 (lambda () (funcall on-filter filter)))))))

(defun workbench-repos--summary-panel (on-filter)
  "Insert the graphical Repos summary when there is room."
  (let ((counts (workbench-repos--counts)))
    (workbench-panel-insert
     #'workbench-repos--panel-height
     (lambda (brush width) (workbench-repos--paint brush width counts on-filter))
     (concat "Repositories  " workbench-repos--current-search "  "
             (mapconcat (lambda (entry) (format "%d %s" (cdr entry) (car entry)))
                        (plist-get counts :filters) "  "))
     t)))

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
            (propertize "REPOS" 'face 'workbench-dashboard-title)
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

(defun workbench-repos--short-name (name width)
  "Fit NAME to WIDTH, retaining both a readable prefix and a distinct suffix."
  (let* ((clean (replace-regexp-in-string "[[:cntrl:]]+" " " name))
         (size (string-width clean))
         (tail (min 10 (max 1 (/ width 3)))))
    (if (<= size width) clean
      (concat (truncate-string-to-width clean (- width tail 1)) "…"
              (truncate-string-to-width clean size (- size tail))))))

(defun workbench-repos--names (rows)
  "Count duplicate checkout names across ROWS, independent of filtering."
  (let ((names (make-hash-table :test 'equal)))
    (dolist (row rows names)
      (cl-incf (gethash (plist-get row :name) names 0)))))

(defun workbench-repos--display-name (row counts width)
  "Fit ROW to WIDTH.  Include its parent when COUNTS shows a collision."
  (let ((name (plist-get row :name)) (path (plist-get row :path)))
    (workbench-repos--short-name
     (if (and path (> (gethash name counts 0) 1))
         (concat name " · " (file-name-nondirectory
                             (directory-file-name (file-name-directory (directory-file-name path)))))
       name)
     width)))

(defun workbench-repos--render-table (repos)
  "Render REPOS as a vtable, prioritizing status and sync in narrow splits."
  (require 'vtable)
  (let* ((width workbench-repos--rendered-width)
         (wide (>= width 106))
         (rows (or workbench-repos--statuses repos))
         (counts (workbench-repos--names rows))
         (compact (< width 68))
         (tiny (< width 44))
         ;; On wide displays align the two identifiers with the first
         ;; two filter cards. Each short field takes half a card, less
         ;; the two-column separator. The subject uses the remaining space.
         (slot (/ width 6))
         (half-slot (- (/ slot 2) 2))
         (status-width (if tiny 8 (max 12 half-slot)))
         (sync-width (if (< width 36) 8 (max 11 half-slot)))
         (age-width (max 18 half-slot))
         ;; Start at a readable phrase and reserve two fifths of any
         ;; additional columns for the commit subject.
         (subject-budget
          (when (and (>= width 144)
                     (seq-some (lambda (row) (not (string-empty-p (or (plist-get row :last-msg) ""))))
                               rows))
            (+ 38 (/ (* (- width 144) 2) 5))))
         ;; Reserve the pip, separators and breathing room.
         (room (- width status-width sync-width (cond (wide (+ 16 age-width)) (compact 6) (t 7))))
         (names (if subject-budget
                    (min (* 2 (max 34 (- slot 2))) (- room 2 subject-budget))
                  room))
         (name-width (cond (compact (max 5 names)) (wide (/ names 2)) (t (min 30 (/ names 2)))))
         (branch-width (- names name-width))
         subject-width)
    ;; Protect the original 34-column allowance when a checkout actually
    ;; needs it. Measure the complete snapshot to keep filters from jumping.
    (when subject-budget
      (dolist (row rows)
        (let ((name (plist-get row :name)))
          (setq name-width (max name-width
                                (if (> (gethash name counts 0) 1) 34
                                  (min 34 (string-width name))))
                branch-width (max branch-width (min 34 (string-width (or (plist-get row :branch) "")))))))
      (setq subject-width (- room 2 name-width branch-width)))
    ;; Return styled strings directly. vtable can reuse its initial width
    ;; measurements when no formatter changes the string at insertion.
    (make-vtable
     :use-header-line nil
     :face 'default
     :separator-width (if wide 2 1)
     :objects repos
     ;; :actions wraps commands in anonymous functions, hiding them from
     ;; describe-key and search.  Both named commands already resolve the
     ;; object at point, including if it changed during a refresh.
     :keymap (let ((map (make-sparse-keymap)))
               (dolist (key '("RET" "g"))
                 (define-key map (kbd key) (nth 2 (assoc key workbench-repos--commands))))
               map)
     :columns
     (delq nil
           (list
            (list :name "" :width 1
                  :getter (lambda (repo _table)
                            (pcase (plist-get repo :state)
                              ('clean (propertize "●" 'face 'workbench-repos-clean))
                              ('dirty (propertize "●" 'face 'workbench-repos-dirty))
                              (_ (propertize "?" 'face 'workbench-repos-dirty)))))
            (list :name "Repository" :width name-width
                  :getter (lambda (repo _table)
                            (propertize (workbench-repos--display-name repo counts name-width)
                                        'face 'workbench-repos-name)))
            (unless compact
              (list :name "Branch" :width branch-width
                    :getter (lambda (repo _table)
                              (propertize (or (plist-get repo :branch) "—") 'face 'workbench-repos-branch))))
            (list :name "Status" :width status-width
                  :getter (lambda (repo _table)
                            (pcase (plist-get repo :state)
                              ('clean (propertize "Clean" 'face 'workbench-repos-dim))
                              ('dirty (propertize
                                       (format (if tiny "%d dirty" "%d changed") (plist-get repo :dirty))
                                       'face 'workbench-repos-dirty))
                              (_ (propertize "unknown" 'face 'workbench-repos-dirty)))))
            (list :name "Sync" :width sync-width
                  :getter (lambda (repo _table)
                            (propertize (workbench-repos--sync-label repo)
                                        'face (if (> (plist-get repo :behind) 0)
                                                  'workbench-repos-behind
                                                'workbench-repos-dim))))
            (when wide
              (list :name "Last Commit" :width age-width
                    :getter (lambda (repo _table)
                              (propertize (or (plist-get repo :last-commit) "") 'face 'workbench-repos-dim))))
            (when subject-width
              (list :name "Subject" :width subject-width
                    :getter (lambda (repo _table)
                              (propertize (truncate-string-to-width
                                           (replace-regexp-in-string
                                            "[\t\r\n]+" " " (or (plist-get repo :last-msg) ""))
                                           subject-width nil nil "…")
                                          'face 'workbench-repos-dim)))))))))

(defun workbench-repos--sync-label (repo)
  "Return the outgoing, incoming and stashed counts for REPO."
  (let ((ahead (plist-get repo :ahead))
        (behind (plist-get repo :behind))
        (stash (or (plist-get repo :stash) 0)))
    (string-join (delq nil (list (when (and (zerop ahead) (zerop behind))
                                   (cond ((eq (plist-get repo :state) 'unknown) "—")
                                         ((not (plist-get repo :upstream)) "local")
                                         ((and (plist-member repo :compared)
                                               (not (plist-get repo :compared))) "unknown")
                                         (t "Even")))
                                 (when (> ahead 0) (format "↑%d" ahead))
                                 (when (> behind 0) (format "↓%d" behind))
                                 (when (> stash 0) (format "⚑%d" stash))))
                 " ")))

(defun workbench-repos--render-footer (matches &optional graphic)
  "Show remote scopes before a batch starts, including all MATCHES.
Fit one GRAPHIC row by dropping less common hints before the help key.
The commands themselves remain available in every layout."
  (let* ((all workbench-repos--statuses)
         (labels
          (cl-loop for (key label) in workbench-repos--commands
                   for count = (pcase key
                                 ("F" matches)
                                 ("u" (length all))
                                 ("P" (length (workbench-repos--pullable all))))
                   when (and (equal key "C-c v") (workbench-view-text-only-p))
                   do (setq key "SPC w t" label "theme")
                   collect (cons key (concat (propertize (format "[%s]" key)
                                                         'face 'font-lock-keyword-face)
                                             " " label (when count (format " (%d)" count))))))
         (groups
          (if graphic
              (cl-loop for keys in '(("RET" "o" "/" "i" "r" "F" "u" "P" "?")
                                     ("RET" "o" "/" "i" "r" "F" "?")
                                     ("RET" "/" "F" "?") ("/" "F" "?")
                                     ("RET" "/" "?"))
                       for row = (mapcar (lambda (key) (cdr (assoc key labels))) keys)
                       when (<= (cl-loop for item in row sum (+ 2 (string-width item)))
                                (- workbench-repos--rendered-width 2))
                       return row
                       finally return (list (cdr (assoc "?" labels))))
            (mapcar #'cdr labels))))
    (workbench-repos--insert-groups groups (if graphic workbench-repos--rendered-width 78))))

(provide 'workbench-repos-render)
;;; repos-render.el ends here
