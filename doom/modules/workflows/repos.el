;;; workflows/repos.el -*- lexical-binding: t; -*-

;; Multi-repo operations dashboard (ADR 0066).
;; A native, searchable table with a responsive Canvas summary.

(require 'seq)
(require 'cl-lib)
(unless (featurep 'workbench-workspace-navigation) (load! "../tools/workspace-navigation"))
(unless (featurep 'workbench-dashboard-canvas) (load! "dashboard-canvas"))

(unless (fboundp 'workbench-repos--scan-roots)
  (load! "repos-data"))

(declare-function workbench-view-buffer "../tools/display")
(declare-function workbench-workspace-enter "../tools/workspace-navigation")
(declare-function workbench-workspace-leave-view "../tools/workspace-navigation")
(declare-function workbench-view-highlight-rows "../tools/display")
(declare-function face-remap-add-relative "face-remap")
(declare-function workbench-canvas--resize "../tools/canvas-ui")
(declare-function workbench-canvas-watch "../tools/canvas-ui")
(declare-function workbench-panel-toggle "dashboard-canvas")
(declare-function workbench-panel--changed "dashboard-canvas")
(declare-function workbench-repos--progress-line "repos-queue")
(declare-function workbench-repos--update-header "repos-queue")
(declare-function workbench-repos--schedule "repos-queue")
(declare-function workbench-repos-stop "repos-queue")
(declare-function workbench-repos-retire "repos-queue")
(declare-function workbench-repos--checkout-p "repos-data")
(declare-function workbench-repos--filter "repos-data")
(declare-function workbench-repos--git-environment "repos-data")
(declare-function workbench-repos--path-at-point "repos-render")
(declare-function workbench-repos--pull-refusal "repos-data")
(declare-function workbench-repos--pullable "repos-data")
(declare-function workbench-repos--render-table-view "repos-render")
(declare-function workbench-repos--selected-checkout "repos-render")
(declare-function workbench-repos--accept-snapshot "repos-cache")
(declare-function workbench-repos-begin-refresh "repos-cache")
(defvar workbench-repos--statuses)
(defvar workbench-repos--refresh-generation)
(defvar workbench-repos--stale-reason)
(defvar workbench-repos-snapshot-functions)
(declare-function workbench-repos--search "repos-data")
(declare-function workbench-repos--select-row "repos-render")
(declare-function workbench-repos--sort "repos-data")
(declare-function workbench-repos--sync-label "repos-render")
(declare-function workbench-repos--width "repos-render")

(defvar workbench-repos-filter-names)
(defvar workbench-repos-roots)
(defvar workbench-repos-sort-names)
(defvar workbench-repos--failures)
(defvar workbench-panel-keys)
(defvar evil-normal-state-cursor)
(defvar evil-snipe-disabled-modes)

(declare-function workbench/open-project-workspace "coding")
(declare-function workbench/open-project-workspace-full-layout "coding")
(declare-function workbench/toggle-popup-magit "../tools/git")

(defvar workbench-repos-ignore) ; Defined by repos-data.el, loaded above.

;;; ── State ──────────────────────────────────────────────────────────────────

(defvar workbench-repos--buffer-name "*repos*"
  "Name of the repos dashboard buffer.")

(defvar-local workbench-repos--rendered-width nil
  "Usable width for the last table in text columns.")

(defvar workbench-repos--current-filter 'all
  "Current filter applied to the repos view.")

(defvar workbench-repos--current-sort 'name
  "Current sort applied to the repos view.")

(defvar workbench-repos--current-search ""
  "Current search string for filtering repos.")

;;; ── Resize and row actions ─────────────────────────────────────────────────

(defun workbench-repos--needs-resize-p (window)
  "Return non-nil if WINDOW shows a cached table at an obsolete width."
  (and (window-live-p window) (eq (current-buffer) (window-buffer window))
       workbench-repos--statuses workbench-repos--rendered-width
       (or (/= workbench-repos--rendered-width (workbench-repos--width window))
           (workbench-panel--changed window))))

(defalias 'workbench-repos--on-resize #'workbench-canvas--resize)

(defun workbench-repos-info ()
  "Show the full path, branch, sync counts and last commit of the current row."
  (interactive)
  (if-let* ((repo (and (fboundp 'vtable-current-object) (vtable-current-object))))
      (let ((message-log-max nil))
        (message "%s  %s" (abbreviate-file-name (plist-get repo :path))
                 (string-join
                  (seq-remove #'string-empty-p
                              (list (plist-get repo :branch) (or (plist-get repo :upstream) "")
                                    (workbench-repos--sync-label repo)
                                    (or (plist-get repo :last-commit) "")
                                    (or (plist-get repo :last-msg) "")))
                  "  ")))
    (user-error "No repo at point")))

(defun workbench-repos-quit ()
  "Return to the caller, keeping filters and selection."
  (interactive)
  (workbench-workspace-leave-view 'repos))

(defconst workbench-repos--commands
  '(("r" "refresh" workbench-repos-refresh)
    ("f" "filter" workbench-repos-cycle-filter)
    ("s" "sort" workbench-repos-cycle-sort)
    ("/" "search" workbench-repos-search)
    ("c" "clear" workbench-repos-reset-filters)
    ("u" "fetch all" workbench-repos-fetch-all)
    ("U" "fetch one" workbench-repos-fetch-selected)
    ("F" "fetch matches" workbench-repos-fetch-visible)
    ("!" "next failure" workbench-repos-next-failure)
    ("p" "pull one" workbench-repos-pull-selected)
    ("P" "pull all…" workbench-repos-pull-all)
    ("x" "stop queue" workbench-repos-stop)
    ("RET" "open" workbench-repos-open-project)
    ("o" "code" workbench/open-project-workspace-full-layout)
    ("g" "git" workbench-repos-magit)
    ("i" "info" workbench-repos-info)
    ("C-c v" "view" workbench-panel-toggle)
    ("?" "keys" workbench-repos-help)
    ("q" "back" workbench-repos-quit))
  "Key, label and command shared by the footer and both keymaps.")

(load! "repos-cache")
(load! "repos-render")
(load! "repos-queue")

;;; ── Mode ───────────────────────────────────────────────────────────────────

(defun workbench-repos--move (delta)
  "Move by DELTA rows.  Keep point on a checkout at either end."
  (let ((from (point)))
    (forward-line delta)
    (unless (workbench-repos--path-at-point)
      (goto-char from)
      (unless (workbench-repos--path-at-point)
        (workbench-repos--select-row)))))

(defun workbench-repos-next ()
  "Select the next checkout."
  (interactive)
  (workbench-repos--move 1))

(defun workbench-repos-previous ()
  "Select the previous checkout."
  (interactive)
  (workbench-repos--move -1))

(defconst workbench-repos--navigation
  (append workbench-panel-keys
          '(("j" workbench-repos-next) ("k" workbench-repos-previous)
            ("<down>" workbench-repos-next) ("<up>" workbench-repos-previous))
          (cl-loop for filter in workbench-repos-filter-names for index from 1
                   collect (let ((choice filter))
                             (list (number-to-string index)
                                   (lambda () (interactive) (workbench-repos--apply-filter choice))))))
  "Direct keyboard equivalents for the summary filters and row navigation.")

(defvar workbench-repos-mode-map
  (let ((map (make-sparse-keymap)))
    (dolist (entry workbench-repos--navigation)
      (define-key map (kbd (car entry)) (cadr entry)))
    (dolist (entry workbench-repos--commands)
      (define-key map (kbd (car entry)) (nth 2 entry)))
    map)
  "Keymap for repos dashboard.")

(define-derived-mode workbench-repos-mode special-mode "Repos"
  "Major mode for the workbench repos dashboard."
  (workbench-view-highlight-rows #'workbench-repos--path-at-point)
  ;; The inline vtable heading ends just before the row's safety padding.
  (face-remap-add-relative 'header-line :extend t)
  (workbench-canvas-watch #'workbench-repos--redraw-if-ready #'workbench-repos--needs-resize-p)
  (workbench-repos--update-header)
  (setq-local cursor-type nil cursor-in-non-selected-windows nil evil-normal-state-cursor '(nil))
  (setq-local truncate-lines nil
              truncate-partial-width-windows nil
              word-wrap t
              buffer-read-only t))

(after! evil
  (evil-set-initial-state 'workbench-repos-mode 'normal)
  (dolist (entry workbench-repos--commands)
    (evil-define-key 'normal workbench-repos-mode-map (kbd (car entry)) (nth 2 entry)))
  (dolist (entry workbench-repos--navigation)
    (evil-define-key 'normal workbench-repos-mode-map (kbd (car entry)) (cadr entry))))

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

(defun workbench-repos--view ()
  "Claim or initialise the dashboard without stealing another buffer."
  (with-current-buffer (workbench-view-buffer workbench-repos--buffer-name 'workbench-repos-mode)
    (unless (derived-mode-p 'workbench-repos-mode) (workbench-repos-mode))
    (current-buffer)))

(defun workbench-repos--render (repos)
  "Display REPOS in the dashboard, dispatching filters here."
  (with-current-buffer (workbench-repos--view)
    (workbench-repos--render-table-view repos #'workbench-repos--apply-filter)
    (current-buffer)))

(defun workbench-repos--show-message (text)
  "Display TEXT in an actionable Repos buffer before a successful scan."
  (with-current-buffer (workbench-repos--view)
    (let ((inhibit-read-only t))
      (erase-buffer)
      (insert "\n  " text "\n")
      (goto-char (point-min)))))

(defun workbench-repos--redraw ()
  "Redraw the repos buffer from cached data."
  (workbench-repos--render (workbench-repos--filtered-view)))

(defun workbench-repos--update-owner (owner)
  "Repaint only the original, still-live OWNER after collection."
  (when (and (buffer-live-p owner) (eq owner (get-buffer workbench-repos--buffer-name)))
    (if (and (null workbench-repos--statuses) (eq 'scan workbench-repos--stale-reason))
        (workbench-repos--show-message "Scan failed. Press [r] to retry.")
      (workbench-repos--redraw))))

(add-hook 'workbench-repos-snapshot-functions #'workbench-repos--update-owner)

(defun workbench-repos--redraw-if-ready ()
  "Keep the scan placeholder or error until there is an actual table."
  (when (and workbench-repos--rendered-width workbench-repos--statuses)
    (workbench-repos--redraw)))

(defun workbench-repos-help ()
  "Display the Repos keyboard reference without moving off the selection."
  (interactive)
  (with-help-window "*Repos keys*"
    (princ "Repositories\n\nj / k   Move between checkouts\n")
    (princ "1 – 6   All, dirty, clean, behind, ahead, unknown\n")
    (princ "+ − 0   Larger, smaller, reset to default size\n")
    (princ "↑ outgoing   ↓ incoming   ⚑ stashes   local = no upstream\n\n")
    (dolist (entry workbench-repos--commands)
      (princ (format "%-8s%s\n" (car entry) (cadr entry))))
    (princ "\nRefresh scans locally. Fetch all and P include hidden rows.\n")
    (princ "P previews eligible checkouts and asks before starting Git.\n")
    (princ "Use / then F to fetch just the matching checkouts. ! visits failures in this view.\n")
    (princ "Sync compares local tracking refs. Fetch to update them.\n")
    (princ "Pull only fast-forwards clean branches. Stop leaves active Git running.")))

(defun workbench-repos-refresh ()
  "Rescan and refresh all repo statuses asynchronously.
Spawns a child Emacs to do the scanning so the UI is not blocked."
  (interactive)
  (message "Repos: scanning...")
  (unless workbench-repos--statuses
    (workbench-repos--show-message "Scanning repos…"))
  (let* ((owner (workbench-view-buffer workbench-repos--buffer-name 'workbench-repos-mode))
         (generation (workbench-repos-begin-refresh))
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
       (when (workbench-repos--accept-snapshot generation owner 'scan result)
         (if result
             (message "Repos: %d found" (length workbench-repos--statuses))
           (message "Repos: scan failed"))))
     30 "Repos scan")))

(defun workbench-repos--apply-filter (filter)
  "Select FILTER while keeping the current search and sort."
  (setq workbench-repos--current-filter filter)
  (workbench-repos--redraw))

(defun workbench-repos-cycle-filter ()
  "Cycle to the next filter."
  (interactive)
  (let* ((names workbench-repos-filter-names)
         (idx (cl-position workbench-repos--current-filter names))
         (next (nth (mod (1+ (or idx 0)) (length names)) names)))
    (workbench-repos--apply-filter next)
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

(defun workbench-repos-open-project (&optional repo)
  "Open REPO or the checkout at point as a project workspace."
  (interactive)
  (workbench/open-project-workspace (workbench-repos--selected-checkout repo)))

(defun workbench-repos-magit (&optional repo)
  "Open Magit for REPO or the checkout at point."
  (interactive)
  (let ((default-directory (file-name-as-directory (workbench-repos--selected-checkout repo))))
    (workbench/toggle-popup-magit)))

(defun workbench-repos--selected-row ()
  "Return the cached row at point, or fail before scheduling anything."
  (let ((path (workbench-repos--path-at-point)))
    (or (and path (seq-find (lambda (row) (equal path (plist-get row :path)))
                            workbench-repos--statuses))
        (user-error "No repo at point"))))

(defun workbench-repos-fetch-selected ()
  "Fetch just the selected checkout."
  (interactive)
  (workbench-repos--schedule 'fetch (list (workbench-repos--selected-row))))

(defun workbench-repos-fetch-visible ()
  "Snapshot and fetch only rows matching the current filters and search."
  (interactive)
  (workbench-repos--schedule 'fetch (workbench-repos--filtered-view)))

(defun workbench-repos-next-failure ()
  "Move to the next visible checkout that failed, without retrying Git."
  (interactive)
  (unless workbench-repos--failures (user-error "No failures in the last batch"))
  (let* ((paths (cl-loop for row in (workbench-repos--filtered-view)
                         for path = (plist-get row :path)
                         when (member path workbench-repos--failures) collect path))
         (next (or (cadr (member (workbench-repos--path-at-point) paths)) (car paths))))
    (unless next (user-error "No failed rows in this view. Press [c] to clear filters"))
    (workbench-repos--select-row next)
    (message "Last remote operation failed here. Press [g] to inspect")))

(defun workbench-repos-fetch-all ()
  "Fetch all cached checkouts, spacing out network starts across remotes."
  (interactive)
  (workbench-repos--schedule 'fetch workbench-repos--statuses))

(defun workbench-repos-pull-selected ()
  "Queue a fast-forward of the checkout at point."
  (interactive)
  (let ((repo (workbench-repos--selected-row)))
    (cond
     ((eq (plist-get repo :state) 'dirty)
      (user-error "Cannot pull — repo is dirty"))
     ((not (eq (plist-get repo :state) 'clean))
      (user-error "Cannot pull — Git status unavailable"))
     ((not (plist-get repo :upstream))
      (user-error "No upstream configured for this branch"))
     ((and (plist-member repo :compared) (not (plist-get repo :compared)))
      (user-error "Tracking comparison unavailable. Press [U] to fetch this checkout"))
     ((zerop (plist-get repo :behind))
      (message "No incoming commits in local tracking data. Press [U] to fetch"))
     ((> (plist-get repo :ahead) 0)
      (user-error "Branches have diverged. Press [g] to inspect in Magit"))
     (t (workbench-repos--schedule 'pull (list repo) t)))))

(defun workbench-repos--confirm-pulls (rows)
  "Preview all eligible ROWS, identifying checkouts outside the current view."
  (let ((visible (workbench-repos--filtered-view))
        (hidden 0)
        (use-dialog-box nil)
        (use-short-answers nil))
    (with-temp-buffer
      (insert (propertize "Review fast-forwards" 'face 'bold)
              "\n\nAll eligible checkouts, including those hidden by search or filters.\n"
              "C-M-v scrolls the list.  C-g cancels.\n\n")
      (dolist (row rows)
        (if (memq row visible)
            (insert "        ")
          (cl-incf hidden)
          (insert (propertize "Hidden  " 'face 'warning)))
        (insert (propertize (or (plist-get row :branch) "—") 'face 'bold)
                (format "   ↓%d   " (plist-get row :behind))
                (replace-regexp-in-string "[[:cntrl:]]" "?" (plist-get row :path)) "\n"))
      (goto-char (point-min))
      (setq buffer-read-only t)
      (save-window-excursion
        (switch-to-buffer (current-buffer) t)
        (let ((minibuffer-scroll-window (selected-window)))
          (yes-or-no-p (format "Fast-forward %d checkout%s (%d hidden)? "
                               (length rows) (if (cdr rows) "s" "") hidden)))))))

(defun workbench-repos-pull-all (&optional preview)
  "Queue all eligible fast-forwards, including hidden rows.
Interactive calls always PREVIEW the exact batch before starting Git."
  (interactive (list t))
  (let* ((snapshot workbench-repos--statuses)
         (generation workbench-repos--refresh-generation)
         (rows (workbench-repos--pullable snapshot)))
    (cond
     ((and preview rows (not (workbench-repos--confirm-pulls rows)))
      (message "Repos: pull cancelled"))
     ((or (/= generation workbench-repos--refresh-generation)
          (not (eq snapshot workbench-repos--statuses)))
      (user-error "Checkout list changed. Press P to review it again"))
     (t (workbench-repos--schedule 'pull rows)))))

;;; ── Entry point ────────────────────────────────────────────────────────────

(declare-function workbench-workspace-name "../system/workspace-registry")
(declare-function workbench-view-release "../tools/display")
(declare-function workbench-async-cancel "../tools/async-eval")
(defvar workbench-repos--scan-time)
(defvar workbench-repos--fetch-in-progress)

(defun workbench-repos-home-status ()
  "Report only the existing local snapshot, including stale or empty results."
  (cond (workbench-repos--stale-reason "Scan stale")
        (workbench-repos--scan-time
         (format "%d cached · %s" (length workbench-repos--statuses)
                 (format-time-string "%H:%M" workbench-repos--scan-time)))))

(defun workbench-repos-close ()
  "Stop scans and pending Git starts.  Never interrupt an active pull."
  (workbench-async-cancel 'repos)
  (if workbench-repos--fetch-in-progress
      (workbench-repos-retire)
    (workbench-repos-begin-refresh))
  (workbench-view-release workbench-repos--buffer-name 'workbench-repos-mode))

(defun workbench/open-repos ()
  "Open Repos, preserving its splits and the selection in each window."
  (interactive)
  (let ((buffer (workbench-view-buffer workbench-repos--buffer-name 'workbench-repos-mode))
        (new (not (+workspace-exists-p (workbench-workspace-name 'repos)))))
    (workbench-workspace-enter (workbench-workspace-name 'repos))
    (if-let* ((window (get-buffer-window buffer)))
        (select-window window)
      (switch-to-buffer buffer))
    (when new (delete-other-windows))
    (if (and (derived-mode-p 'workbench-repos-mode) workbench-repos--statuses)
        ;; Doom may restore a point that was saved on the loading screen.
        (unless (workbench-repos--path-at-point)
          (workbench-repos--select-row))
      (when workbench-repos--statuses (workbench-repos--redraw))
      (workbench-repos-refresh))))

(provide 'workbench-repos)
;;; repos.el ends here
