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

(defun workbench-repos--render (repos)
  "Render REPOS into the *repos* buffer. Returns the buffer."
  (let ((buf (get-buffer-create workbench-repos--buffer-name)))
    (with-current-buffer buf
      (let ((inhibit-read-only t))
        (erase-buffer)
        (if (null repos)
            (workbench-repos--render-empty)
          (workbench-repos--render-header repos)
          (workbench-repos--render-toolbar)
          (workbench-repos--render-footer)
          (insert "\n")
          (workbench-repos--render-table repos)))
      ;; Position point on first data row
      (goto-char (point-min))
      (workbench-repos-mode)
      (let ((found nil))
        (while (and (not found) (not (eobp)))
          (when (and (fboundp 'vtable-current-object) (vtable-current-object))
            (setq found t))
          (unless found (forward-line 1)))))
    buf))

(defun workbench-repos--render-empty ()
  "Render empty state message."
  (insert "\n")
  (insert "  " (propertize "No repos found" 'face 'shadow) "\n\n")
  (insert "  Configure roots in profiles/local.el:\n")
  (insert "    (setq workbench-repos-roots '(\"~/code/\"))\n"))

(defalias 'workbench-repos--icon #'workbench-icon)

(defun workbench-repos--separator ()
  "Insert a visual separator."
  (insert "  " (propertize "────────────────────────────────────────────────────────────────\n"
                            'face 'shadow)))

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
    ;; Stats line with icons
    (insert "  "
            (propertize (format "%d" total) 'face '(:weight bold))
            (propertize " repos" 'face 'shadow)
            "   "
            (workbench-repos--icon 'nerd-icons-octicon "nf-oct-check" 'workbench-repos-clean)
            " " (propertize (format "%d clean" clean) 'face 'workbench-repos-clean))
    (when (> unknown 0)
      (insert "   " (propertize (format "%d unknown" unknown) 'face 'warning)))
    (when (> dirty 0)
      (insert "   "
              (workbench-repos--icon 'nerd-icons-octicon "nf-oct-dot_fill" 'workbench-repos-dirty)
              " " (propertize (format "%d dirty" dirty) 'face 'workbench-repos-dirty)))
    (when (> behind 0)
      (insert "   "
              (workbench-repos--icon 'nerd-icons-codicon "nf-cod-arrow_down" 'workbench-repos-behind)
              " " (propertize (format "%d behind" behind) 'face 'workbench-repos-behind)))
    (when (> ahead 0)
      (insert "   "
              (workbench-repos--icon 'nerd-icons-codicon "nf-cod-arrow_up" 'workbench-repos-dim)
              " " (propertize (format "%d ahead" ahead) 'face 'workbench-repos-dim)))
    (when (> stashed 0)
      (insert "   "
              (workbench-repos--icon 'nerd-icons-octicon "nf-oct-archive" 'workbench-repos-dim)
              " " (propertize (format "%d stashed" stashed) 'face 'workbench-repos-dim)))
    (insert "\n\n")))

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
  "Render REPOS as a vtable."
  (require 'vtable)
  (make-vtable
   :use-header-line nil
   :face 'default
   :separator-width 2
   :objects repos
   :actions '("RET" workbench-repos--action-open
              "g" workbench-repos--action-magit)
   :columns
   (list
    (list :name ""
          :width 3
          :getter (lambda (repo _table)
                    (plist-get repo :state))
          :formatter (lambda (state)
                       (let ((face (if (eq state 'clean)
                                       'workbench-repos-clean
                                     'workbench-repos-dirty)))
                         (propertize "●" 'face face))))
    (list :name "Repository"
          :width 24
          :getter (lambda (repo _table)
                    (plist-get repo :name))
          :formatter (lambda (name)
                       (propertize name 'face 'workbench-repos-name)))
    (list :name "Branch"
          :width 24
          :getter (lambda (repo _table)
                    (plist-get repo :branch))
          :formatter (lambda (branch)
                       (propertize branch 'face 'workbench-repos-branch)))
    (list :name "Status"
          :width 12
          :getter (lambda (repo _table)
                    (let ((state (plist-get repo :state))
                          (dirty (plist-get repo :dirty)))
                      (pcase state
                        ('clean "✓ clean")
                        ('dirty (format "%d changed" dirty))
                        (_ "unknown"))))
          :formatter (lambda (status)
                       (if (string-prefix-p "✓" status)
                           (propertize status 'face 'workbench-repos-clean)
                         (propertize status 'face 'workbench-repos-dirty))))
    (list :name "Sync"
          :width 10
          :getter (lambda (repo _table)
                    (let ((ahead (plist-get repo :ahead))
                          (behind (plist-get repo :behind))
                          (stash (or (plist-get repo :stash) 0)))
                      (concat
                       (if (> ahead 0) (format "↑%d " ahead) "")
                       (if (> behind 0) (format "↓%d " behind) "")
                       (if (> stash 0) (format "⚑%d" stash) ""))))
          :formatter (lambda (sync)
                       (if (string-empty-p sync)
                           ""
                         (propertize sync 'face
                                     (if (string-match-p "↓" sync)
                                         'workbench-repos-behind
                                       'workbench-repos-dim)))))
    (list :name "Last Commit"
          :width 12
          :getter (lambda (repo _table)
                    (or (plist-get repo :last-commit) ""))
          :formatter (lambda (time)
                       (propertize time 'face 'workbench-repos-dim))))))

(defun workbench-repos--action-open (repo)
  "Open REPO as a project workspace."
  (workbench/open-project-workspace (plist-get repo :path)))

(defun workbench-repos--action-magit (repo)
  "Open magit for REPO."
  (let ((default-directory (plist-get repo :path)))
    (workbench/toggle-popup-magit)))

(defun workbench-repos--render-footer ()
  "Render the keybinding footer."
  (workbench-repos--separator)
  (insert "\n  "
          (propertize "[r]" 'face 'font-lock-keyword-face) "efresh  "
          (propertize "[f]" 'face 'font-lock-keyword-face) "ilter  "
          (propertize "[s]" 'face 'font-lock-keyword-face) "ort  "
          (propertize "[u]" 'face 'font-lock-keyword-face) "pdate  "
          (propertize "[p]" 'face 'font-lock-keyword-face) "ull  "
          (propertize "[P]" 'face 'font-lock-keyword-face) "ull all  "
          (propertize "[/]" 'face 'font-lock-keyword-face) "search  "
          (propertize "[RET]" 'face 'font-lock-keyword-face) " open  "
          (propertize "[g]" 'face 'font-lock-keyword-face) "it  "
          (propertize "[q]" 'face 'font-lock-keyword-face) "uit\n"))

;;; ── Mode ───────────────────────────────────────────────────────────────────

(defvar workbench-repos-mode-map
  (let ((map (make-sparse-keymap)))
    ;; Non-evil fallback bindings (minimal — evil-define-key is canonical)
    (define-key map "q" #'quit-window)
    (define-key map (kbd "RET") #'workbench-repos-open-project)
    map)
  "Keymap for repos dashboard.")

(define-derived-mode workbench-repos-mode special-mode "Repos"
  "Major mode for the workbench repos dashboard."
  (setq-local cursor-type nil)
  (setq-local truncate-lines t)
  (setq-local buffer-read-only t))

(after! evil
  (evil-set-initial-state 'workbench-repos-mode 'normal)
  ;; Single source of truth for all repos keybindings in evil normal state.
  (evil-define-key 'normal workbench-repos-mode-map
    "r" #'workbench-repos-refresh
    "f" #'workbench-repos-cycle-filter
    "s" #'workbench-repos-cycle-sort
    "u" #'workbench-repos-fetch-all
    "p" #'workbench-repos-pull-selected
    "P" #'workbench-repos-pull-all
    "/" #'workbench-repos-search
    (kbd "RET") #'workbench-repos-open-project
    "g" #'workbench-repos-magit
    "q" #'quit-window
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
         (if result
             (progn
               (setq workbench-repos--statuses (cdr result))
               (workbench-repos--redraw)
               (message "Repos: %d repos found" (length workbench-repos--statuses)))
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
          (let ((path (plist-get repo :path))
                (name (plist-get repo :name))
                (completed nil))
            (condition-case err
                (make-process
                 :name (format "repos-fetch-%s" name)
                 :command (list "git" "-C" path "fetch" "--quiet")
                 :noquery t
                 :sentinel
                 (lambda (proc _event)
                   ;; Sentinels also receive stop/continue notifications.
                   (when (and (not completed)
                              (memq (process-status proc) '(exit signal)))
                     (setq completed t)
                     (funcall complete (and (eq (process-status proc) 'exit)
                                            (zerop (process-exit-status proc)))))))
              (error
               (unless completed
                 (setq completed t)
                 (message "Repos: cannot fetch %s: %s"
                          name (error-message-string err))
                 (funcall complete nil))))))))))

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
        (switch-to-buffer buf)
      ;; Create placeholder buffer immediately, refresh populates it async
      (let ((buf (get-buffer-create workbench-repos--buffer-name)))
        (with-current-buffer buf
          (let ((inhibit-read-only t))
            (erase-buffer)
            (insert "\n  Scanning repos...")))
        (switch-to-buffer buf)
        (workbench-repos-refresh))))
  (delete-other-windows))

(provide 'workbench-repos)
;;; repos.el ends here
