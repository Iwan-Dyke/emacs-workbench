;;; workflows/project-dashboard-data.el -*- lexical-binding: t; -*-

;; Data collection for the project dashboard: shell helpers, git status,
;; overview, languages, dependencies, CI/CD, recent activity.

(declare-function workbench--directory-name "modules/tools/files")

;;; ── Shell Helpers ──────────────────────────────────────────────────────────

(defun workbench--dashboard-git-p (directory)
  "Return non-nil if DIRECTORY is inside a git repository."
  (workbench-shell directory "git" "rev-parse" "--git-dir"))

;;; ── Overview ───────────────────────────────────────────────────────────────

(defun workbench--dashboard-readme (directory)
  "Find the first readable README supported by all dashboard actions."
  (seq-some (lambda (name)
              (let ((path (expand-file-name name directory)))
                (and (file-regular-p path) (file-readable-p path) path)))
            '("README.md" "README.org" "README")))

(defun workbench--dashboard-description (directory)
  "Extract a one-line description from README or project config in DIRECTORY."
  (or
   ;; pyproject.toml description
   (let ((pyproject (expand-file-name "pyproject.toml" directory)))
     (when (and (file-regular-p pyproject) (file-readable-p pyproject))
       (with-temp-buffer
         (insert-file-contents pyproject)
         (when (re-search-forward "^description\\s-*=\\s-*\"\\(.+?\\)\"" nil t)
           (match-string 1)))))
   ;; package.json description
   (let ((pkg (expand-file-name "package.json" directory)))
     (when (and (file-regular-p pkg) (file-readable-p pkg))
       (with-temp-buffer
         (insert-file-contents pkg)
         (condition-case nil
             (let* ((object (json-parse-buffer))
                    (description (and (hash-table-p object) (gethash "description" object))))
               (when (and (stringp description) (not (string-empty-p description)))
                 (string-trim (replace-regexp-in-string "[\n\r]+" " " description))))
           (json-error nil)))))
   ;; First meaningful line from README
   (let ((readme (workbench--dashboard-readme directory)))
     (when readme
       (with-temp-buffer
         (insert-file-contents readme nil 0 2000)
         (goto-char (point-min))
         (let (found)
           (while (and (not found) (not (eobp)))
             (when-let* ((raw (thing-at-point 'line t)))
               (let ((line (string-trim raw)))
                 (when (and (not (string-empty-p line))
                            (not (string-prefix-p "#" line))
                            (not (string-prefix-p "=" line))
                            (not (string-prefix-p "*" line))
                            (not (string-prefix-p "[" line))
                            (not (string-prefix-p "!" line)))
                   (setq found (truncate-string-to-width line 80)))))
             (forward-line 1))
           found))))))

(defun workbench--dashboard-size (directory)
  "Count tracked files and working-tree text lines in DIRECTORY.
Git quotes odd filenames in ls-files, and grep -z separates names from counts
with NUL.  No filenames are passed as options or expanded by a shell."
  (when-let* ((files (workbench-shell-lines directory "git" "ls-files")))
    (let ((counts (workbench-shell directory "git" "grep" "-I" "-c" "-z" "-e" "^" "--"))
          (lines 0)
          (start 0))
      (while (and counts (string-match "\0\\([0-9]+\\)" counts start))
        (cl-incf lines (string-to-number (match-string 1 counts)))
        (setq start (match-end 0)))
      (list :files (length files) :lines lines))))

(defun workbench--dashboard-contributors (directory)
  "Get top 3 contributors by commit count in DIRECTORY."
  (when (workbench--dashboard-git-p directory)
    (workbench-shell-lines directory
      "git" "shortlog" "-sn" "--no-merges" "HEAD")))

(defun workbench--dashboard-overview (directory)
  "Collect project overview for DIRECTORY."
  (let ((type (cond
               ((file-exists-p (expand-file-name "justfile" directory)) "justfile")
               ((file-exists-p (expand-file-name "pyproject.toml" directory)) "python (pyproject)")
               ((file-exists-p (expand-file-name "go.mod" directory)) "go")
               ((file-exists-p (expand-file-name "Cargo.toml" directory)) "rust")
               ((file-exists-p (expand-file-name "package.json" directory)) "node")
               ((file-exists-p (expand-file-name "Makefile" directory)) "make")
               ((file-directory-p (expand-file-name ".terraform" directory)) "terraform")
               (t nil))))
    (list :name (workbench--directory-name directory)
          :path (abbreviate-file-name directory)
          :type type
          :description (workbench--dashboard-description directory)
          :size (workbench--dashboard-size directory)
          :contributors (seq-take (workbench--dashboard-contributors directory) 3)
          :has-readme (and (workbench--dashboard-readme directory) t))))

;;; ── Git ────────────────────────────────────────────────────────────────────

(declare-function workbench-repos--working-state "repos-data")

(defun workbench--dashboard-git (directory)
  "Collect the same working tree state shown by the Repos dashboard."
  (when (workbench--dashboard-git-p directory)
    (append (workbench-repos--working-state directory)
            (list :last-commit (workbench-shell directory "git" "log" "-1"
                                                "--format=%h %s (%ar)")))))

;;; ── Languages ──────────────────────────────────────────────────────────────

(defun workbench--dashboard-languages (directory)
  "Collect language breakdown from git ls-files in DIRECTORY.
Returns alist of (language . count) sorted by count descending, top 5."
  (when-let* ((files (workbench-shell-lines directory "git" "ls-files")))
    (let ((counts (make-hash-table :test 'equal)))
      (dolist (file files)
        (when-let* ((ext (file-name-extension file)))
          (puthash ext (1+ (gethash ext counts 0)) counts)))
      (let (pairs)
        (maphash (lambda (k v) (push (cons k v) pairs)) counts)
        (setq pairs (sort pairs (lambda (a b) (> (cdr a) (cdr b)))))
        (seq-take pairs 5)))))

;;; ── Commands ───────────────────────────────────────────────────────────────

(defun workbench--dashboard-commands-justfile (directory)
  "Parse justfile recipe names from DIRECTORY."
  (when (file-exists-p (expand-file-name "justfile" directory))
    (workbench-shell-lines directory "just" "--summary")))

(defun workbench--dashboard-make-targets (directory)
  "Read literal Make targets without evaluating project code.
Even make -q can execute shell functions during Makefile expansion."
  (with-temp-buffer
    (insert-file-contents (expand-file-name "Makefile" directory))
    (let ((target "[[:alnum:]_][[:alnum:]_.-]*")
          (case-fold-search nil)
          names)
      (while (re-search-forward
              (concat "^\\(" target "\\(?: +" target "\\)*\\) *:\\(?:[^=:]\\|$\\)")
              nil t)
        (dolist (name (split-string (match-string 1)))
          (push name names)))
      (delete-dups (nreverse names)))))

(defun workbench--dashboard-detect-task-runner (directory)
  "Detect the task runner in DIRECTORY. Returns (name . recipes) or nil."
  (cond
   ((file-exists-p (expand-file-name "justfile" directory))
    (cons "justfile" (workbench--dashboard-commands-justfile directory)))
   ((file-regular-p (expand-file-name "Makefile" directory))
    (cons "Makefile" (workbench--dashboard-make-targets directory)))))

;;; ── Dependencies ───────────────────────────────────────────────────────────

(defun workbench--dashboard-dependencies (directory)
  "Collect dependency/environment status for DIRECTORY."
  (let (items)
    ;; Python
    (when (file-exists-p (expand-file-name "pyproject.toml" directory))
      (let* ((venv (expand-file-name ".venv" directory))
             (has-venv (file-directory-p venv)))
        (push (list :tool "python"
                    :file "pyproject.toml"
                    :ready has-venv
                    :hint (if has-venv ".venv" "run: uv sync"))
              items)))
    ;; Node
    (when (file-exists-p (expand-file-name "package.json" directory))
      (let ((has-nm (file-directory-p (expand-file-name "node_modules" directory))))
        (push (list :tool "node"
                    :file "package.json"
                    :ready has-nm
                    :hint (if has-nm "node_modules" "run: npm install"))
              items)))
    ;; Go
    (when (file-exists-p (expand-file-name "go.mod" directory))
      (push (list :tool "go" :file "go.mod" :ready t :hint "modules") items))
    ;; Rust
    (when (file-exists-p (expand-file-name "Cargo.toml" directory))
      (let ((has-target (file-directory-p (expand-file-name "target" directory))))
        (push (list :tool "rust"
                    :file "Cargo.toml"
                    :ready has-target
                    :hint (if has-target "target" "run: cargo build"))
              items)))
    ;; Terraform
    (when (file-directory-p (expand-file-name ".terraform" directory))
      (push (list :tool "terraform" :file ".terraform" :ready t :hint "initialised") items))
    (nreverse items)))

;;; ── CI/CD ──────────────────────────────────────────────────────────────────

(defun workbench--dashboard-cicd (directory)
  "Parse .drone.yml in DIRECTORY. Returns plist or nil."
  (let ((drone-file (expand-file-name ".drone.yml" directory)))
    (when (file-exists-p drone-file)
      (condition-case nil
          (let* ((content (with-temp-buffer
                            (insert-file-contents drone-file)
                            (buffer-string)))
                 (pipeline-name nil)
                 (steps nil)
                 (trigger nil))
            ;; Parse pipeline name
            (when (string-match "^name:\\s-*\\(.+\\)" content)
              (setq pipeline-name (string-trim (match-string 1 content))))
            ;; Parse step names
            (let ((pos 0))
              (while (string-match "^  - name:\\s-*\\(.+\\)" content pos)
                (push (string-trim (match-string 1 content)) steps)
                (setq pos (match-end 0))))
            ;; Parse trigger events
            (when (string-match "^trigger:\n\\(?:  .*\n\\)*?  event:\n\\(\\(?:    .*\n?\\)+\\)" content)
              (let ((block (match-string 1 content))
                    (tpos 0))
                (while (string-match "- \\(.+\\)" block tpos)
                  (push (string-trim (match-string 1 block)) trigger)
                  (setq tpos (match-end 0)))))
            (list :source ".drone.yml"
                  :pipeline (or pipeline-name "default")
                  :steps (nreverse steps)
                  :trigger (nreverse trigger)))
        (error nil)))))

;;; ── Recent Activity ────────────────────────────────────────────────────────

(defun workbench--dashboard-recent (directory)
  "Collect recent activity for DIRECTORY."
  (when (workbench--dashboard-git-p directory)
    (list :commits (workbench-shell-lines directory
                     "git" "log" "--oneline" "-5")
          :changed (workbench-shell-lines directory
                     "git" "diff" "--name-only" "HEAD"))))
