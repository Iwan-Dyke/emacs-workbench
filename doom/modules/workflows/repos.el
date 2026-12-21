;;; workflows/repos.el -*- lexical-binding: t; -*-

;; Multi-repo operations dashboard (ADR 0066).
;; Text-based buffer showing all repos under configured roots with status,
;; filtering, sorting, fetch, and pull. Emacs equivalent of grafft TUI.

(require 'seq)
(require 'cl-lib)

(unless (fboundp 'workbench-repos--scan-roots)
  (load! "repos-data"))

(declare-function workbench-view-buffer "../tools/display")
(declare-function workbench-view-highlight-rows "../tools/display")
(declare-function workbench-repos--checkout-p "repos-data")
(declare-function workbench-repos--filter "repos-data")
(declare-function workbench-repos--git-environment "repos-data")
(declare-function workbench-repos--path-at-point "repos-render")
(declare-function workbench-repos--pull "repos-data")
(declare-function workbench-repos--pullable "repos-data")
(declare-function workbench-repos--render "repos-render")
(declare-function workbench-repos--search "repos-data")
(declare-function workbench-repos--select-row "repos-render")
(declare-function workbench-repos--show-message "repos-render")
(declare-function workbench-repos--sort "repos-data")
(declare-function workbench-repos--sync-label "repos-render")
(declare-function workbench-repos--width "repos-render")

(defvar workbench-repos-filter-names)
(defvar workbench-repos-roots)
(defvar workbench-repos-sort-names)

(declare-function workbench/open-project-workspace "coding")
(declare-function workbench/toggle-popup-magit "../tools/git")

(defvar workbench-repos-ignore) ; Defined by repos-data.el, loaded above.

;;; ── State ──────────────────────────────────────────────────────────────────

(defvar workbench-repos--buffer-name "*repos*"
  "Name of the repos dashboard buffer.")

(defvar workbench-repos--statuses nil
  "Cached list of repo status plists.")

(defvar workbench-repos--refresh-generation 0
  "Generation of the latest scan or nonempty fetch allowed to publish statuses.")

(defvar workbench-repos--stale-reason nil
  "Latest outstanding data failure, either `scan', `status', or nil.")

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

;;; ── Resize and row actions ─────────────────────────────────────────────────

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

(defun workbench-repos--selected-checkout (repo)
  "Resolve a vtable REPO or the current row and reject stale paths."
  (let ((path (or (plist-get repo :path) (workbench-repos--path-at-point))))
    (unless path (user-error "No repo at point"))
    (unless (workbench-repos--checkout-p path)
      (user-error "Checkout is no longer available. Press [r] to refresh"))
    path))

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

(load! "repos-render")

;;; ── Mode ───────────────────────────────────────────────────────────────────

(defvar workbench-repos-mode-map
  (let ((map (make-sparse-keymap)))
    (dolist (entry workbench-repos--commands)
      (define-key map (kbd (car entry)) (nth 2 entry)))
    map)
  "Keymap for repos dashboard.")

(define-derived-mode workbench-repos-mode special-mode "Repos"
  "Major mode for the workbench repos dashboard."
  (workbench-view-highlight-rows #'workbench-repos--path-at-point)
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
  (let* ((owner (workbench-view-buffer workbench-repos--buffer-name 'workbench-repos-mode))
         (generation (cl-incf workbench-repos--refresh-generation))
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
         (setq workbench-repos--stale-reason (unless result 'scan))
         (when result (setq workbench-repos--statuses (cdr result)))
         ;; A scan can still populate the cache after the user closes Repos.
         (when (eq owner (get-buffer workbench-repos--buffer-name))
           (if (or result workbench-repos--statuses)
               (workbench-repos--redraw)
             (workbench-repos--show-message "Scan failed. Press [r] to retry.")))
         (if result
             (message "Repos: %d found" (length workbench-repos--statuses))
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

(defun workbench-repos-open-project (&optional repo)
  "Open REPO or the checkout at point as a project workspace."
  (interactive)
  (workbench/open-project-workspace (workbench-repos--selected-checkout repo)))

(defun workbench-repos-magit (&optional repo)
  "Open Magit for REPO or the checkout at point."
  (interactive)
  (let ((default-directory (file-name-as-directory (workbench-repos--selected-checkout repo))))
    (workbench/toggle-popup-magit)))

(defvar workbench-repos--fetch-in-progress nil
  "Non-nil when an async fetch-all operation is running.")

(defvar workbench-repos-fetch-timeout 60
  "Maximum seconds to wait for each Git fetch before reporting failure.")

(defun workbench-repos--fetch-one (repo complete)
  "Fetch REPO and call COMPLETE exactly once with its success flag."
  (let ((name (plist-get repo :name))
        (path (plist-get repo :path))
        (process-connection-type nil)
        (process-environment (workbench-repos--git-environment))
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

(defvar workbench-repos-fetch-concurrency 4
  "Maximum simultaneous Git fetches when updating the Repos dashboard.")

(defun workbench-repos--fetch-batch (repos done)
  "Fetch REPOS in batches. Call DONE with success and failure counts."
  (let ((limit workbench-repos-fetch-concurrency)
        (active 0) (succeeded 0) (failed 0) dispatching)
    (cl-labels
        ((dispatch ()
           ;; A launch failure can call complete synchronously. Keep filling
           ;; this batch from the loop instead of recursing through the queue.
           (unless dispatching
             (setq dispatching t)
             (while (and repos (< active limit))
               (cl-incf active)
               (workbench-repos--fetch-one (pop repos) #'complete))
             (setq dispatching nil)
             (when (and (null repos) (zerop active))
               (funcall done succeeded failed))))
         (complete (ok)
           (cl-decf active)
           (if ok (cl-incf succeeded) (cl-incf failed))
           (dispatch)))
      (dispatch))))

(defun workbench-repos--finish-fetch (owner generation summary result)
  "Publish RESULT for OWNER and GENERATION and report SUMMARY.
A fetch can succeed while status collection fails. Keep a visible warning
until the failed operation recovers."
  (unwind-protect
      (progn
        (when (= generation workbench-repos--refresh-generation)
          ;; Refreshing known paths cannot repair a failed directory scan.
          (unless (eq workbench-repos--stale-reason 'scan)
            (setq workbench-repos--stale-reason (unless result 'status)))
          (when result (setq workbench-repos--statuses result))
          (when (and owner (eq owner (get-buffer workbench-repos--buffer-name)))
            (workbench-repos--redraw)))
        (message "Repos: %s%s" summary
                 (if result "" " — status refresh failed. Press [r] to retry.")))
    (setq workbench-repos--fetch-in-progress nil)))

(defun workbench-repos-fetch-all ()
  "Fetch all repos in parallel and refresh their statuses in a child Emacs.
Keep the operation active until the status refresh finishes."
  (interactive)
  (when workbench-repos--fetch-in-progress
    (user-error "Fetch already in progress"))
  (unless (and (integerp workbench-repos-fetch-concurrency)
               (> workbench-repos-fetch-concurrency 0))
    (user-error "Set workbench-repos-fetch-concurrency to a positive integer"))
  (if (null workbench-repos--statuses)
      (message "Repos: nothing to fetch")
    (let ((owner (get-buffer workbench-repos--buffer-name))
          (generation (cl-incf workbench-repos--refresh-generation))
          (paths (mapcar (lambda (repo) (plist-get repo :path)) workbench-repos--statuses)))
      (setq workbench-repos--fetch-in-progress t)
      (message "Repos: fetching %d remotes..." (length paths))
      (workbench-repos--fetch-batch
       workbench-repos--statuses
       (lambda (succeeded failed)
         (let ((summary (format "fetched %d%s" succeeded
                                (if (> failed 0) (format " (%d failed)" failed) ""))))
           (condition-case err
               (workbench-repos--async-status-refresh
                paths (lambda (result)
                        (workbench-repos--finish-fetch owner generation summary result)))
             (error
              (message "Repos: %s" (error-message-string err))
              (when workbench-repos--fetch-in-progress
                (workbench-repos--finish-fetch owner generation summary nil))))))))))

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
                  (workbench-repos--get-all-statuses ',paths))))
    (workbench-async-eval 'repos-status form callback 30 "Repos status")))

(defvar workbench-repos-after-pull-hook nil
  "Functions called with the checkout path after a successful fast-forward.")

(defun workbench-repos--pull-row (repo)
  "Pull REPO and notify consumers only after a successful update."
  (let* ((path (plist-get repo :path))
         (result (workbench-repos--pull path repo)))
    (when (car result)
      (condition-case err
          (run-hook-with-args 'workbench-repos-after-pull-hook path)
        (error (message "Repos: post-pull update failed: %s" (error-message-string err)))))
    result))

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
         ((not (plist-get repo :upstream))
          (user-error "No upstream configured for this branch"))
         ((= (plist-get repo :behind) 0)
          (message "Already up to date"))
         ((> (plist-get repo :ahead) 0)
          (user-error "Branches have diverged. Press [g] to inspect in Magit"))
         (t
          (message "Pulling %s..." (plist-get repo :name))
          (let ((result (workbench-repos--pull-row repo)))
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
          (let ((result (workbench-repos--pull-row repo)))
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
  (let ((buffer (workbench-view-buffer workbench-repos--buffer-name 'workbench-repos-mode)))
    (+workspace-switch "repos" t)
    (switch-to-buffer buffer)
    (if (and (derived-mode-p 'workbench-repos-mode) workbench-repos--statuses)
        ;; Doom may restore a point that was saved on the loading screen.
        (unless (workbench-repos--path-at-point)
          (workbench-repos--select-row))
      (when workbench-repos--statuses (workbench-repos--redraw))
      (workbench-repos-refresh)))
  (delete-other-windows))

(provide 'workbench-repos)
;;; repos.el ends here
