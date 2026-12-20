;;; workflows/repos.el -*- lexical-binding: t; -*-

;; Multi-repo operations dashboard (ADR 0040).
;; Text-based buffer showing all repos under configured roots with status,
;; filtering, sorting, fetch, and pull. Emacs equivalent of grafft TUI.

(require 'seq)
(require 'cl-lib)

(unless (fboundp 'workbench-repos--scan-roots)
  (load! "repos-data"))

(declare-function workbench/open-project-workspace "modules/workflows/coding")
(declare-function workbench/toggle-popup-magit "modules/tools/git")

(defvar workbench-repos-ignore) ; Defined by repos-data.el, loaded above.

;;; ── State ──────────────────────────────────────────────────────────────────

(defvar workbench-repos--buffer-name "*repos*"
  "Name of the repos dashboard buffer.")

(defvar workbench-repos--statuses nil
  "Cached list of repo status plists.")

(defvar workbench-repos--refresh-generation 0
  "Generation of the latest scan or nonempty fetch allowed to publish statuses.")

(defvar workbench-repos--scan-failed-p nil
  "Non-nil when the latest scan failed and rows may be out of date.")

(defvar-local workbench-repos--rendered-width nil
  "Usable width for the last table, capped at the full layout width.")

(defvar-local workbench-repos--resize-timer nil
  "Pending resize update for this dashboard.")

(defvar workbench-repos--current-filter 'all
  "Current filter applied to the repos view.")

(defvar workbench-repos--current-sort 'name
  "Current sort applied to the repos view.")

(defvar workbench-repos--current-search ""
  "Current search string for filtering repos.")

;;; ── Faces ──────────────────────────────────────────────────────────────────

(defface workbench-repos-clean
  '((t :inherit success))
  "Face for clean repo status indicators.")

(defface workbench-repos-dirty
  '((t :inherit warning))
  "Face for dirty repo status indicators.")

(defface workbench-repos-behind
  '((t :inherit error))
  "Face for repos behind remote.")

(defface workbench-repos-branch
  '((t :inherit font-lock-constant-face))
  "Face for branch names.")

(defface workbench-repos-name
  '((t :inherit bold))
  "Face for repo names.")

(defface workbench-repos-dim
  '((t :inherit shadow))
  "Face for secondary information.")

;;; ── Rendering ──────────────────────────────────────────────────────────────

(defun workbench-repos--width (&optional window)
  "Return the useful number of columns for WINDOW, up to the full layout."
  (min 106 (window-body-width (or window (get-buffer-window (current-buffer) t)))))

(defun workbench-repos--cancel-resize ()
  "Cancel any pending table redraw before this dashboard disappears."
  (when (timerp workbench-repos--resize-timer)
    (cancel-timer workbench-repos--resize-timer)
    (setq workbench-repos--resize-timer nil)))

(defun workbench-repos--needs-resize-p (window)
  "Return non-nil if WINDOW shows a cached table at an obsolete width."
  (and (window-live-p window) (eq (current-buffer) (window-buffer window))
       workbench-repos--statuses workbench-repos--rendered-width
       (/= workbench-repos--rendered-width (workbench-repos--width window))))

(defun workbench-repos--on-resize (window)
  "Reflow the cached table only when WINDOW has changed usable width."
  (let ((buffer (window-buffer window)))
    (with-current-buffer buffer
      (when (workbench-repos--needs-resize-p window)
        (workbench-repos--cancel-resize)
        (setq workbench-repos--resize-timer
              (run-at-time
               0.15 nil
               (lambda ()
                 (when (buffer-live-p buffer)
                   (with-current-buffer buffer
                     (setq workbench-repos--resize-timer nil)
                     (when (workbench-repos--needs-resize-p window)
                       (with-selected-window window (workbench-repos--redraw))))))))))))

(defun workbench-repos--render (repos)
  "Render REPOS, keeping the selected checkout when it is still visible."
  (let ((buf (get-buffer-create workbench-repos--buffer-name)))
    (with-current-buffer buf
      (unless (derived-mode-p 'workbench-repos-mode)
        (workbench-repos-mode))
      (let ((inhibit-read-only t)
            (selected (workbench-repos--path-at-point)))
        (setq workbench-repos--rendered-width (workbench-repos--width))
        (erase-buffer)
        (when (and workbench-repos--statuses workbench-repos--scan-failed-p)
          (insert (propertize "  Scan failed. Showing cached rows. Press [r] to retry.\n"
                              'face 'warning)))
        (if (null repos)
            (workbench-repos--render-empty)
          (workbench-repos--render-header repos)
          (workbench-repos--render-toolbar)
          (workbench-repos--render-footer)
          (insert "\n")
          (workbench-repos--render-table repos))
        (workbench-repos--select-row selected)))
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
  (with-current-buffer (get-buffer-create workbench-repos--buffer-name)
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
  "Insert GROUPS, keeping each label together within LIMIT or the window."
  (let ((width (min (or limit 106) (- workbench-repos--rendered-width 2)))
        (used 0))
    (dolist (group (delq nil groups))
      ;; Icon fonts can consume more space than their character width.
      (let ((size (+ 2 (if (display-graphic-p)
                           (ceiling (string-pixel-width group) (frame-char-width))
                         (string-width group)))))
        (when (and (> used 0) (> (+ used size) width))
          (insert "\n")
          (setq used 0))
        (insert "  " group)
        (cl-incf used size)))
    (insert "\n")))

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
         ;; Reserve the status pip, separators and one spare column.
         (names (- width status-width sync-width (if compact 6 7)))
         (name-width (cond (wide 24) (compact (max 5 names)) (t (min 30 (/ names 2))))))
    (make-vtable
     :use-header-line nil
     :face 'default
     :separator-width (if wide 2 1)
     :objects repos
     :actions '("RET" workbench-repos--action-open
                "g" workbench-repos--action-magit)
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
            (list :name "Repository" :width name-width
                  :getter (lambda (repo _table) (plist-get repo :name))
                  :formatter (lambda (name) (propertize name 'face 'workbench-repos-name)))
            (unless compact
              (list :name "Branch" :width (if wide 24 (- names name-width))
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

(defun workbench-repos-info ()
  "Show the full path, branch, sync counts and last commit of the current row."
  (interactive)
  (if-let* ((repo (and (fboundp 'vtable-current-object) (vtable-current-object))))
      (message "%s  %s" (abbreviate-file-name (plist-get repo :path))
               (string-join
                (seq-remove #'string-empty-p
                            (list (plist-get repo :branch) (workbench-repos--sync-label repo)
                                  (or (plist-get repo :last-commit) "")
                                  (or (plist-get repo :last-msg) "")))
                "  "))
    (user-error "No repo at point")))

(defun workbench-repos--action-open (repo)
  "Open REPO as a project workspace."
  (workbench/open-project-workspace (plist-get repo :path)))

(defun workbench-repos--action-magit (repo)
  "Open magit for REPO."
  (let ((default-directory (plist-get repo :path)))
    (workbench/toggle-popup-magit)))

(defconst workbench-repos--commands
  '(("r" "refresh" workbench-repos-refresh)
    ("f" "filter" workbench-repos-cycle-filter)
    ("s" "sort" workbench-repos-cycle-sort)
    ("/" "search" workbench-repos-search)
    ("c" "clear" workbench-repos-reset-filters)
    ("u" "fetch all" workbench-repos-fetch-all)
    ("p" "pull" workbench-repos-pull-selected)
    ("P" "pull all" workbench-repos-pull-all)
    ("RET" "open" workbench-repos-open-project)
    ("g" "git" workbench-repos-magit)
    ("i" "info" workbench-repos-info)
    ("q" "quit" quit-window))
  "Key, label and command shared by the footer and both keymaps.")

(defun workbench-repos--render-footer ()
  "Wrap shortcuts between commands, keeping each key with its label."
  (workbench-repos--insert-groups
   (mapcar (lambda (entry)
             (concat (propertize (format "[%s]" (car entry)) 'face 'font-lock-keyword-face)
                     " " (cadr entry)))
           workbench-repos--commands)
   78))

;;; ── Mode ───────────────────────────────────────────────────────────────────

(defvar workbench-repos-mode-map
  (let ((map (make-sparse-keymap)))
    (dolist (entry workbench-repos--commands)
      (define-key map (kbd (car entry)) (nth 2 entry)))
    map)
  "Keymap for repos dashboard.")

(define-derived-mode workbench-repos-mode special-mode "Repos"
  "Major mode for the workbench repos dashboard."
  (setq-local cursor-type nil)
  (setq-local truncate-lines nil
              truncate-partial-width-windows nil
              word-wrap t
              buffer-read-only t)
  (add-hook 'window-size-change-functions #'workbench-repos--on-resize nil t)
  (add-hook 'kill-buffer-hook #'workbench-repos--cancel-resize nil t))

(after! evil
  (evil-set-initial-state 'workbench-repos-mode 'normal)
  (dolist (entry workbench-repos--commands)
    (evil-define-key 'normal workbench-repos-mode-map (kbd (car entry)) (nth 2 entry)))
  (evil-define-key 'normal workbench-repos-mode-map
    "j" #'next-line
    "k" #'previous-line))

;; Evil Snipe's global modes can turn back on after the major-mode hook.
(with-eval-after-load 'evil-snipe
  (add-to-list 'evil-snipe-disabled-modes 'workbench-repos-mode))

;;; ── Commands ───────────────────────────────────────────────────────────────

(defun workbench-repos--roots ()
  "Return the configured roots to scan."
  (or workbench-repos-roots
      (list (expand-file-name (or (bound-and-true-p workbench-jira-code-root) "~/code/")))))

(defun workbench-repos--filtered-view ()
  "Return the current view: filtered, sorted, searched."
  (let* ((filtered (workbench-repos--filter workbench-repos--current-filter
                                            workbench-repos--statuses))
         (searched (workbench-repos--search workbench-repos--current-search filtered))
         (sorted (workbench-repos--sort workbench-repos--current-sort searched)))
    sorted))

(defun workbench-repos--redraw ()
  "Redraw the repos buffer from cached data."
  (workbench-repos--render (workbench-repos--filtered-view)))

(defun workbench-repos-refresh ()
  "Rescan and refresh all repo statuses asynchronously.
Spawns a child Emacs to do the scanning so the UI is not blocked."
  (interactive)
  (message "Repos: scanning...")
  (unless workbench-repos--statuses
    (workbench-repos--show-message "Scanning repos…"))
  (let* ((generation (cl-incf workbench-repos--refresh-generation))
         (shell-file (expand-file-name "modules/tools/shell.el" doom-user-dir))
         (data-file (expand-file-name "modules/workflows/repos-data.el" doom-user-dir))
         (roots (workbench-repos--roots))
         (form `(progn
                  (require 'seq)
                  (require 'cl-lib)
                  (load ,shell-file nil t)
                  (setq workbench-repos-roots ',roots
                        workbench-repos-ignore ',workbench-repos-ignore)
                  (load ,data-file nil t)
                  (let ((paths (workbench-repos--scan-roots ',roots)))
                    ;; A successful scan may return an empty list.
                    (cons t (workbench-repos--get-all-statuses paths))))))
    (workbench-async-eval
     'repos form
     (lambda (result)
       (when (= generation workbench-repos--refresh-generation)
         (setq workbench-repos--scan-failed-p (not result))
         (if result
             (progn
               (setq workbench-repos--statuses (cdr result))
               (workbench-repos--redraw)
               (message "Repos: %d found" (length workbench-repos--statuses)))
           (if workbench-repos--statuses
               (workbench-repos--redraw)
             (workbench-repos--show-message "Scan failed. Press [r] to retry."))
           (message "Repos: scan failed"))))
     30 "Repos scan")))

(defun workbench-repos-cycle-filter ()
  "Cycle to the next filter."
  (interactive)
  (let* ((names workbench-repos-filter-names)
         (idx (cl-position workbench-repos--current-filter names))
         (next (nth (mod (1+ (or idx 0)) (length names)) names)))
    (setq workbench-repos--current-filter next)
    (workbench-repos--redraw)
    (message "Filter: %s" next)))

(defun workbench-repos-cycle-sort ()
  "Cycle to the next sort order."
  (interactive)
  (let* ((names workbench-repos-sort-names)
         (idx (cl-position workbench-repos--current-sort names))
         (next (nth (mod (1+ (or idx 0)) (length names)) names)))
    (setq workbench-repos--current-sort next)
    (workbench-repos--redraw)
    (message "Sort: %s" next)))

(defun workbench-repos-reset-filters ()
  "Clear search and filter without changing sort order or fetching data."
  (interactive)
  (setq workbench-repos--current-filter 'all
        workbench-repos--current-search "")
  (workbench-repos--redraw))

(defun workbench-repos-search ()
  "Prompt for a search string and filter repos."
  (interactive)
  (let ((query (read-string "Search repos: " workbench-repos--current-search)))
    (setq workbench-repos--current-search query)
    (workbench-repos--redraw)))

(defun workbench-repos--path-at-point ()
  "Return the repo path at point, or nil."
  (or (when (fboundp 'vtable-current-object)
        (when-let* ((obj (vtable-current-object)))
          (plist-get obj :path)))
      (get-text-property (line-beginning-position) 'workbench-repos-path)))

(defun workbench-repos-open-project ()
  "Open the repo at point as a project workspace."
  (interactive)
  (if-let* ((path (workbench-repos--path-at-point)))
      (workbench/open-project-workspace path)
    (user-error "No repo at point")))

(defun workbench-repos-magit ()
  "Open magit for the repo at point."
  (interactive)
  (if-let* ((path (workbench-repos--path-at-point)))
      (let ((default-directory path))
        (workbench/toggle-popup-magit))
    (user-error "No repo at point")))

(defvar workbench-repos--fetch-in-progress nil
  "Non-nil when an async fetch-all operation is running.")

(defvar workbench-repos-fetch-timeout 60
  "Maximum seconds to wait for each Git fetch before reporting failure.")

(defun workbench-repos--fetch-one (repo complete)
  "Fetch REPO and call COMPLETE exactly once with its success flag."
  (let ((name (plist-get repo :name))
        (path (plist-get repo :path))
        (process-connection-type nil)
        (process-environment (cons "GIT_TERMINAL_PROMPT=0" process-environment))
        timer completed proc)
    (cl-labels ((finish (ok)
                  (unless completed
                    (setq completed t)
                    (when (timerp timer) (cancel-timer timer))
                    (funcall complete ok))))
      (condition-case err
          (progn
            (setq proc
                  (make-process
                   :name (format "repos-fetch-%s" name)
                   :command (list "git" "-C" path "fetch" "--quiet")
                   :noquery t
                   :sentinel
                   (lambda (child _event)
                     (when (memq (process-status child) '(exit signal))
                       (finish (and (eq (process-status child) 'exit)
                                    (zerop (process-exit-status child))))))))
            (unless completed
              (setq timer
                    (run-at-time
                     workbench-repos-fetch-timeout nil
                     (lambda ()
                       (when (and (not completed) (process-live-p proc))
                         (message "Repos: fetch timed out for %s" name)
                         ;; Deletion may deliver the terminal event immediately.
                         (unwind-protect (delete-process proc) (finish nil))))))))
        (error
         (message "Repos: cannot fetch %s: %s" name (error-message-string err))
         (finish nil))))))

(defun workbench-repos-fetch-all ()
  "Fetch all repos asynchronously in parallel.
After all fetches complete, refreshes repo statuses asynchronously in a
child Emacs (same pattern as `workbench-repos-refresh') to avoid blocking
the UI. The `workbench-repos--fetch-in-progress' guard is only cleared
once the async status refresh finishes, preventing concurrent operations."
  (interactive)
  (when workbench-repos--fetch-in-progress
    (user-error "Fetch already in progress"))
  (let* ((repos workbench-repos--statuses)
         (paths (mapcar (lambda (repo) (plist-get repo :path)) repos))
         (total (length repos))
         (finished 0)
         (succeeded 0)
         (failed 0)
         (generation nil))
    (if (zerop total)
        (message "Repos: nothing to fetch")
      (setq workbench-repos--fetch-in-progress t
            generation (cl-incf workbench-repos--refresh-generation))
      (message "Repos: fetching %d remotes..." total)
      (let ((complete
             (lambda (ok)
               (if ok (cl-incf succeeded) (cl-incf failed))
               (cl-incf finished)
               (when (= finished total)
                 ;; Complete the original operation without replacing a newer
                 ;; scan or fetch publication with its older set of paths.
                 (condition-case err
                     (workbench-repos--async-status-refresh
                      paths
                      (lambda (result)
                        (unwind-protect
                            (progn
                              (when (and result
                                         (= generation workbench-repos--refresh-generation))
                                (setq workbench-repos--statuses result)
                                (workbench-repos--redraw))
                              (message "Repos: fetched %d%s"
                                       succeeded
                                       (if (> failed 0)
                                           (format " (%d failed)" failed)
                                         "")))
                          (setq workbench-repos--fetch-in-progress nil))))
                   (error
                    (setq workbench-repos--fetch-in-progress nil)
                    (message "Repos: status refresh failed: %s"
                             (error-message-string err))))))))
        (dolist (repo repos)
          (workbench-repos--fetch-one repo complete))))))

(defun workbench-repos--async-status-refresh (paths callback)
  "Collect repo statuses for PATHS asynchronously, then call CALLBACK with result.
Spawns a child Emacs to run `workbench-repos--get-all-statuses' without
blocking the UI. CALLBACK receives the list of status plists, or nil on failure."
  (let* ((shell-file (expand-file-name "modules/tools/shell.el" doom-user-dir))
         (data-file (expand-file-name "modules/workflows/repos-data.el" doom-user-dir))
         (form `(progn
                  (require 'seq)
                  (require 'cl-lib)
                  (load ,shell-file nil t)
                  (load ,data-file nil t)
                  (let ((statuses (workbench-repos--get-all-statuses ',paths)))
                    statuses))))
    (workbench-async-eval 'repos-status form callback 30 "Repos status")))

(defun workbench-repos-pull-selected ()
  "Pull the repo at point (only if clean and behind)."
  (interactive)
  (if-let* ((path (workbench-repos--path-at-point)))
      (let ((repo (seq-find (lambda (r) (equal (plist-get r :path) path))
                            workbench-repos--statuses)))
        (cond
         ((not repo) (user-error "Repo not found"))
         ((eq (plist-get repo :state) 'dirty)
          (user-error "Cannot pull — repo is dirty"))
         ((not (eq (plist-get repo :state) 'clean))
          (user-error "Cannot pull — Git status unavailable"))
         ((= (plist-get repo :behind) 0)
          (message "Already up to date"))
         (t
          (message "Pulling %s..." (plist-get repo :name))
          (let ((result (workbench-repos--pull path)))
            (if (car result)
                (progn
                  (message "Pulled %s" (plist-get repo :name))
                  (workbench-repos-refresh))
              (user-error "Pull failed: %s" (cdr result)))))))
    (user-error "No repo at point")))

(defun workbench-repos-pull-all ()
  "Pull all clean repos that are behind."
  (interactive)
  (let ((pullable (workbench-repos--pullable workbench-repos--statuses)))
    (if (null pullable)
        (message "No repos to pull")
      (message "Pulling %d repos..." (length pullable))
      (let ((pulled 0) (failed 0))
        (dolist (repo pullable)
          (let ((result (workbench-repos--pull (plist-get repo :path))))
            (if (car result)
                (cl-incf pulled)
              (cl-incf failed))))
        (workbench-repos-refresh)
        (message "Pulled %d%s"
                 pulled (if (> failed 0) (format " (%d failed)" failed) ""))))))

;;; ── Entry point ────────────────────────────────────────────────────────────

(defun workbench/open-repos ()
  "Open the repos dashboard in its own workspace."
  (interactive)
  (+workspace-switch "repos" t)
  (let ((buf (get-buffer workbench-repos--buffer-name)))
    (if (and buf (buffer-live-p buf) workbench-repos--statuses)
        (progn
          (switch-to-buffer buf)
          ;; Doom can restore a workspace point saved on the loading screen.
          (unless (workbench-repos--path-at-point)
            (workbench-repos--select-row)))
      (switch-to-buffer (get-buffer-create workbench-repos--buffer-name))
      (when workbench-repos--statuses (workbench-repos--redraw))
      (workbench-repos-refresh)))
  (delete-other-windows))

(provide 'workbench-repos)
;;; repos.el ends here
