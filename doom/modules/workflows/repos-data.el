;;; workflows/repos-data.el -*- lexical-binding: t; -*-

;; Data collection for the repos workspace: scanning, status, filtering, sorting.
;; Mirrors grafft's core layer (scanner.py, git.py, models.py, filters.py).

(require 'seq)
(require 'cl-lib)

;;; ── Config ─────────────────────────────────────────────────────────────────

(defvar workbench-repos-roots nil
  "List of root directories to scan for git repos.
Falls back to `workbench-jira-code-root' if nil.")

(defvar workbench-repos-ignore
  '("node_modules" ".venv" "venv" "__pycache__" ".tox" ".mypy_cache"
    ".ruff_cache" ".pytest_cache" "dist" "build" ".eggs" "site-packages"
    ".cargo" ".rustup" "target" ".local" ".emacs.d")
  "Directory names to skip during scanning.")

;;; ── Scanner ────────────────────────────────────────────────────────────────

(defun workbench-repos--scan-roots (roots)
  "Scan ROOTS for checkouts with a .git directory or gitfile.
Returns a list of paths, including linked worktrees.
Stops descending once a .git is found (no nested repo discovery).
Skips directories listed in `workbench-repos-ignore'."
  (let ((found '())
        (seen (make-hash-table :test 'equal)))
    (dolist (root roots)
      (let ((expanded (expand-file-name root)))
        (when (file-directory-p expanded)
          (setq found (workbench-repos--walk expanded found seen)))))
    (nreverse found)))

(defun workbench-repos--checkout-p (directory)
  "Recognize Git directories and gitfiles, including linked worktrees."
  (let ((marker (expand-file-name ".git" directory)))
    (or (file-directory-p marker) (file-regular-p marker))))

(defun workbench-repos--walk (directory found seen)
  "Recursively walk DIRECTORY looking for .git directories or gitfiles.
Returns FOUND with any new repos prepended. SEEN prevents cycles."
  (let ((resolved (directory-file-name (file-truename directory))))
    (if (gethash resolved seen)
        found  ; already visited
      (puthash resolved t seen)
      (if (workbench-repos--checkout-p directory)
          ;; Found a repo — add it and stop descending
          (cons resolved found)
        ;; Not a repo — scan children
        (condition-case nil
            (let ((entries (directory-files directory t "^[^.]" t)))
              (dolist (entry entries)
                (when (and (file-directory-p entry)
                           (not (file-symlink-p entry))
                           (not (member (file-name-nondirectory entry)
                                        workbench-repos-ignore)))
                  (setq found (workbench-repos--walk entry found seen))))
              found)
          (file-error found))))))

;;; ── Status ─────────────────────────────────────────────────────────────────

(defun workbench-repos--parse-status (output)
  "Parse Git porcelain v2 OUTPUT. Missing branch headers mean unknown status."
  (let ((ahead 0) (behind 0) (stash 0) (modified 0) (untracked 0) branch oid upstream compared)
    ;; Without -z Git quotes unusual paths, including embedded newlines.
    ;; A rename is one record, so its old name cannot be counted twice.
    (dolist (line (and output (split-string output "\n" t)))
      (cond
       ((string-prefix-p "# branch.oid " line)
        (setq oid (substring line (length "# branch.oid "))))
       ((string-prefix-p "# branch.upstream " line)
        (setq upstream (substring line (length "# branch.upstream "))))
       ((string-prefix-p "# branch.head " line)
        (setq branch (substring line (length "# branch.head "))))
       ((string-match "^# branch\\.ab +\\+\\([0-9]+\\) -\\([0-9]+\\)$" line)
        (setq compared t ahead (string-to-number (match-string 1 line))
              behind (string-to-number (match-string 2 line))))
       ((string-prefix-p "# stash " line)
        (setq stash (string-to-number (substring line 8))))
       ((string-prefix-p "? " line) (cl-incf untracked))
       ((string-match-p "^[12u] " line) (cl-incf modified))))
    (list :branch (or branch "—") :oid oid :upstream upstream :compared compared
          :state (cond ((not branch) 'unknown)
                       ((> (+ modified untracked) 0) 'dirty)
                       (t 'clean))
          :dirty (+ modified untracked) :modified modified :untracked untracked
          :ahead ahead :behind behind :stash stash)))

(defun workbench-repos--working-state (path)
  "Read the branch and working tree together, without locking the index."
  (workbench-repos--parse-status
   (workbench-shell path "git" "--no-optional-locks" "status" "--porcelain=v2"
                    "--branch" "--ahead-behind" "--show-stash" "--untracked-files=normal")))

(defun workbench-repos--git-environment (&optional discover)
  "Ignore the caller's checkout, worktree, index and object store.
Pin queued operations to .git, including linked worktrees. Only a project
dashboard may DISCOVER its checkout from a subdirectory."
  ;; A bare name removes even frame-local values for these subprocesses.
  (append (list (if discover "GIT_DIR" "GIT_DIR=.git"))
          '("GIT_COMMON_DIR" "GIT_WORK_TREE" "GIT_IMPLICIT_WORK_TREE" "GIT_INDEX_FILE"
            "GIT_OBJECT_DIRECTORY" "GIT_ALTERNATE_OBJECT_DIRECTORIES" "GIT_GRAFT_FILE"
            "GIT_SHALLOW_FILE" "GIT_REPLACE_REF_BASE" "GIT_PREFIX"
            "GIT_TERMINAL_PROMPT=0" "GIT_NO_LAZY_FETCH=1")
          process-environment))

(defun workbench-repos--repo-status (path)
  "Get Git status and the latest commit for PATH."
  (let* ((process-environment (workbench-repos--git-environment))
         (state (workbench-repos--working-state path))
         (log-line (workbench-shell path "git" "log" "-1" "--format=%ar%x09%s"))
         (separator (and log-line (string-search "\t" log-line))))
    (append (list :name (file-name-nondirectory (directory-file-name path))
                  :path path
                  :last-commit (if separator (substring log-line 0 separator) (or log-line ""))
                  :last-msg (if separator (substring log-line (1+ separator)) ""))
            state)))

(defun workbench-repos--get-all-statuses (paths)
  "Get status for all PATHS. Returns list of status plists."
  (mapcar #'workbench-repos--repo-status paths))

;;; ── Filtering ──────────────────────────────────────────────────────────────

(defun workbench-repos--filter (filter-type repos)
  "Filter REPOS by FILTER-TYPE. Returns filtered list.
FILTER-TYPE is one of all, dirty, clean, behind, ahead and unknown."
  (pcase filter-type
    ('all repos)
    ('dirty (seq-filter (lambda (r) (eq (plist-get r :state) 'dirty)) repos))
    ('clean (seq-filter (lambda (r) (eq (plist-get r :state) 'clean)) repos))
    ('behind (seq-filter (lambda (r) (> (plist-get r :behind) 0)) repos))
    ('ahead (seq-filter (lambda (r) (> (plist-get r :ahead) 0)) repos))
    ('unknown (seq-filter (lambda (r) (eq (plist-get r :state) 'unknown)) repos))
    (_ repos)))

(defconst workbench-repos-filter-names '(all dirty clean behind ahead unknown)
  "Available filter names in cycle order.")

;;; ── Sorting ────────────────────────────────────────────────────────────────

(defun workbench-repos--sort (sort-type repos)
  "Sort REPOS by SORT-TYPE. Returns sorted copy.
SORT-TYPE is one of: name, status, dirty."
  (let ((copy (copy-sequence repos)))
    (pcase sort-type
      ('name
       (sort copy (lambda (a b)
                    (string< (plist-get a :name) (plist-get b :name)))))
      ('status
       (sort copy (lambda (a b)
                    (> (workbench-repos--status-priority a)
                       (workbench-repos--status-priority b)))))
      ('dirty
       (sort copy (lambda (a b)
                    (> (plist-get a :dirty) (plist-get b :dirty)))))
      (_ copy))))

(defun workbench-repos--status-priority (repo)
  "Return sort priority for REPO. Higher = more attention needed."
  (let ((state (plist-get repo :state))
        (behind (plist-get repo :behind)))
    (cond
     ((eq state 'unknown) 40)
     ((eq state 'dirty) 30)
     ((> behind 0) 20)
     (t 10))))

(defvar workbench-repos-sort-names '(name status dirty)
  "Available sort names in cycle order.")

;;; ── Search ─────────────────────────────────────────────────────────────────

(defun workbench-repos--search (query repos)
  "Filter REPOS whose name matches QUERY (case-insensitive substring)."
  (if (or (null query) (string-empty-p query))
      repos
    (let ((q (downcase query)))
      (seq-filter (lambda (r)
                    (string-match-p (regexp-quote q)
                                    (downcase (plist-get r :name))))
                  repos))))

;;; ── Pull eligibility ───────────────────────────────────────────────────────

(defun workbench-repos--pullable-p (repo)
  "Whether REPO is clean, tracking a branch and strictly behind."
  (and (eq (plist-get repo :state) 'clean)
       (plist-get repo :upstream)
       (zerop (or (plist-get repo :ahead) 0))
       (> (plist-get repo :behind) 0)))

(defun workbench-repos--pullable (repos)
  "Return the branches in REPOS eligible for fast-forward."
  (seq-filter #'workbench-repos--pullable-p repos))

(defun workbench-repos--tally (rows &optional count-pulls)
  "Count statuses in ROWS in `workbench-repos-filter-names' order.
A checkout can be both ahead and behind. Only the cards request COUNT-PULLS."
  (let ((total (length rows)) (clean 0) (dirty 0) (behind 0) (ahead 0) (stashed 0) (eligible 0))
    (dolist (row rows)
      (pcase (plist-get row :state)
        ('dirty (cl-incf dirty))
        ('clean (cl-incf clean)
                (when (and count-pulls (workbench-repos--pullable-p row)) (cl-incf eligible))))
      (when (> (plist-get row :behind) 0) (cl-incf behind))
      (when (> (plist-get row :ahead) 0) (cl-incf ahead))
      (when (> (or (plist-get row :stash) 0) 0) (cl-incf stashed)))
    (list :filters `((all . ,total) (dirty . ,dirty) (clean . ,clean)
                     (behind . ,behind) (ahead . ,ahead) (unknown . ,(- total clean dirty)))
          :eligible (and count-pulls eligible) :stashed stashed)))

;;; ── Fetch/Pull operations ──────────────────────────────────────────────────

(defun workbench-repos--pull-refusal (path expected)
  "Return a safe refusal message if PATH no longer matches EXPECTED.
Recheck branch, local commit, upstream and working tree before invoking Git.
Only local Git operations are allowed here."
  (let* ((process-environment (workbench-repos--git-environment))
         (live (and (workbench-repos--checkout-p path)
                    (workbench-repos--working-state path))))
    (cond
     ((not (eq 'clean (plist-get live :state)))
      "Working tree is dirty or unavailable")
     ((or (not (plist-get live :upstream))
          (not (plist-get live :oid))
          (seq-some (lambda (key) (not (equal (plist-get live key) (plist-get expected key))))
                    '(:branch :oid :upstream)))
      "Checkout changed since the scan. Press [r] to refresh")
     ((not (workbench-repos--pullable-p live))
      "No fast-forward available. Press [r] to refresh"))))

(provide 'workbench-repos-data)
;;; repos-data.el ends here
