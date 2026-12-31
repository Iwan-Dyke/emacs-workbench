;;; workflows/project-dashboard-data.el -*- lexical-binding: t; -*-

;; Data collection for the project dashboard: shell helpers, git status,
;; overview, languages, dependencies, CI/CD, recent activity.

(require 'seq)
(require 'cl-lib)
(require 'subr-x)
(declare-function workbench-shell "../tools/shell")
(declare-function workbench-shell-lines "../tools/shell")
(declare-function workbench-shell-run "../tools/shell")
(declare-function workbench-shell-or-error "../tools/shell")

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

(defun workbench--dashboard-preview (directory)
  "Read a bounded README excerpt once per snapshot of DIRECTORY."
  (when-let* ((file (workbench--dashboard-readme directory)))
    (condition-case nil
        (with-temp-buffer
          (insert-file-contents file nil 0 4000)
          (cons file (buffer-string)))
      (file-error nil))))

(defun workbench--dashboard-readme-description (readme)
  "Join the first prose paragraph of README, allowing for hard-wrapped text."
  (with-temp-buffer
    (insert readme)
    (goto-char (point-min))
    (let (lines finished)
      (while (not (or finished (eobp)))
        (let ((line (string-trim (buffer-substring-no-properties
                                  (point) (line-end-position)))))
          (if (or (string-empty-p line)
                  (memq (aref line 0) '(?# ?= ?* ?\[ ?! ?< ?`))
                  (string-match-p "\\`\\(?:---+\\|[-+] \\)" line))
              (setq finished lines)
            (push line lines)))
        (forward-line 1))
      (when lines
        (truncate-string-to-width (string-join (nreverse lines) " ") 160 nil nil "…")))))

(defun workbench--dashboard-description (directory preview)
  "Prefer project configuration in DIRECTORY, then the cached README PREVIEW."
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
   (when preview (workbench--dashboard-readme-description (cdr preview)))))

(defun workbench--dashboard-files (directory)
  "Return unquoted tracked names, preserving whitespace and non-ASCII paths."
  (pcase (workbench-shell-run directory '("git" "ls-files" "-z") nil t)
    (`(:ok ,records) (split-string records "\0" t))))

(defun workbench--dashboard-size (directory files)
  "Count tracked FILES and working-tree text lines in DIRECTORY."
  (when files
    (let ((counts (workbench-shell directory "git" "grep" "-I" "-c" "-z" "-e" "^" "--"))
          (lines 0)
          (start 0))
      ;; Git separates each filename from its count with NUL.
      (while (and counts (string-match "\0\\([0-9]+\\)" counts start))
        (cl-incf lines (string-to-number (match-string 1 counts)))
        (setq start (match-end 0)))
      (list :files (length files) :lines lines))))

(defun workbench--dashboard-overview (directory snapshot preview)
  "Collect the overview for DIRECTORY from the Git SNAPSHOT and README PREVIEW."
  (let ((type (cond
               ((file-exists-p (expand-file-name "justfile" directory)) "justfile")
               ((file-exists-p (expand-file-name "pyproject.toml" directory)) "python (pyproject)")
               ((file-exists-p (expand-file-name "go.mod" directory)) "go")
               ((file-exists-p (expand-file-name "Cargo.toml" directory)) "rust")
               ((file-exists-p (expand-file-name "package.json" directory)) "node")
               ((file-exists-p (expand-file-name "Makefile" directory)) "make")
               ((file-directory-p (expand-file-name ".terraform" directory)) "terraform")
               (t nil))))
    (list :name (file-name-nondirectory (directory-file-name directory))
          :path (abbreviate-file-name directory)
          :type type
          :description (workbench--dashboard-description directory preview)
          :size (plist-get snapshot :size)
          :contributors (plist-get snapshot :contributors)
          :has-readme (and preview t))))

;;; ── Git ────────────────────────────────────────────────────────────────────

(declare-function workbench-repos--working-state "repos-data")
(declare-function workbench-shell-git-environment "../tools/shell")

(defun workbench--dashboard-git-snapshot (directory)
  "Share tracked files, recent commits and Git state across dashboard sections."
  (when-let* ((process-environment (workbench-shell-git-environment))
              ((workbench--dashboard-git-p directory)))
    (let* ((files (workbench--dashboard-files directory))
           (commits (workbench-shell-lines directory "git" "log" "-5" "--format=%h %s (%ar)"))
           (state (workbench-repos--working-state directory)))
      (list :git (append state (list :last-commit (car commits)))
            :size (workbench--dashboard-size directory files)
            :languages (workbench--dashboard-languages files)
            :contributors (seq-take (workbench-shell-lines directory "git" "shortlog"
                                                          "-sn" "--no-merges" "HEAD") 3)
            :recent (list :commits commits
                          :changed (seq-take (workbench-shell-lines directory "git" "diff"
                                                                   "--name-only" "HEAD") 10))))))

;;; ── Languages ──────────────────────────────────────────────────────────────

(defun workbench--dashboard-languages (files)
  "Group tracked FILES by extension.
Keep the five most common types and include the rest in the denominator."
  (let ((counts (make-hash-table :test 'equal))
        pairs)
    (dolist (file files)
      (when-let* ((ext (file-name-extension file))
                  ((not (string-empty-p ext))))
        (puthash ext (1+ (gethash ext counts 0)) counts)))
    (maphash (lambda (k v) (push (cons k v) pairs)) counts)
    (setq pairs (sort pairs (lambda (a b)
                              (if (= (cdr a) (cdr b))
                                  (string-lessp (car a) (car b))
                                (> (cdr a) (cdr b))))))
    (if-let* ((others (nthcdr 5 pairs)))
        (append (seq-take pairs 5)
                (list (cons "Other" (apply #'+ (mapcar #'cdr others)))))
      pairs)))

;;; ── Commands ───────────────────────────────────────────────────────────────

(defun workbench--dashboard-make-targets (file)
  "Read literal Make targets from FILE without evaluating project code.
Even make -q can execute shell functions during Makefile expansion."
  (with-temp-buffer
    (insert-file-contents file)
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
  "Return the task file and public recipes in DIRECTORY, or nil if absent.
On a Just error, return (NAME :error REASON) to distinguish empty results."
  (when-let* ((present (and (file-directory-p directory)
                            (directory-files directory nil "\\`[.GJMjm]" t)))
              (name (seq-find
                     (lambda (name)
                       ;; Match the listed name exactly, since a
                       ;; case-insensitive file system would otherwise
                       ;; report "justfile" for a file named "Justfile".
                       (let ((file (expand-file-name name directory)))
                         (and (member name present)
                              (file-regular-p file) (file-readable-p file))))
                     '("justfile" "Justfile" ".justfile" ".Justfile"
                       "GNUmakefile" "makefile" "Makefile"))))
    (cons name
          (if (string-suffix-p "justfile" name t)
              (pcase (workbench-shell-or-error directory "just" "--justfile" name "--summary")
                (`(:ok ,summary) (split-string summary nil t))
                (`(:error ,reason) (list :error reason)))
            (workbench--dashboard-make-targets (expand-file-name name directory))))))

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

(defun workbench--dashboard-snapshot (directory)
  "Collect one local snapshot of DIRECTORY.  Safe to call in a child Emacs."
  (when (file-accessible-directory-p directory)
    (let* ((process-environment (append '("GIT_NO_LAZY_FETCH=1" "GIT_TERMINAL_PROMPT=0"
                                          "GIT_OPTIONAL_LOCKS=0")
                                        process-environment))
           (snapshot (workbench--dashboard-git-snapshot directory))
           (preview (workbench--dashboard-preview directory)))
      (list :overview (workbench--dashboard-overview directory snapshot preview)
            :git (plist-get snapshot :git)
            :languages (plist-get snapshot :languages)
            :commands (workbench--dashboard-detect-task-runner directory)
            :deps (workbench--dashboard-dependencies directory)
            :cicd (workbench--dashboard-cicd directory)
            :recent (plist-get snapshot :recent)
            :readme preview
            :collected-at (current-time)))))

(provide 'workbench-project-dashboard-data)
;;; project-dashboard-data.el ends here
