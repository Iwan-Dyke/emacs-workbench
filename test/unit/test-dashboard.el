;;; test/unit/test-dashboard.el --- Unit tests for project-dashboard-data.el and command-centre-svg.el -*- lexical-binding: t; -*-

(require 'test-helper)

(workbench-test-load-module "modules/tools/files")
(workbench-test-load-module "modules/workflows/repos-data")
(workbench-test-load-module "modules/workflows/project-dashboard")
(workbench-test-load-module "modules/workflows/command-centre-svg")

(defun test-dashboard--description (directory)
  (plist-get (plist-get (workbench--dashboard-snapshot directory) :overview) :description))

(ert-deftest dashboard-description/extracts-from-pyproject-toml ()
  (workbench-test-with-temp-dir dir
    (with-temp-file (expand-file-name "pyproject.toml" dir)
      (insert "[project]\nname = \"myapp\"\ndescription = \"A fast build tool\"\nversion = \"1.0\"\n"))
    (should (equal (test-dashboard--description dir) "A fast build tool"))))

(ert-deftest dashboard-description/extracts-from-package-json ()
  (workbench-test-with-temp-dir dir
    (with-temp-file (expand-file-name "package.json" dir)
      (insert "{\n  \"name\": \"mylib\",\n  \"description\": \"Utility library for Node\",\n  \"version\": \"2.0.0\"\n}\n"))
    (should (equal (test-dashboard--description dir) "Utility library for Node"))))

(ert-deftest dashboard-description/extracts-from-readme-first-non-heading ()
  (workbench-test-with-temp-dir dir
    (with-temp-file (expand-file-name "README.md" dir)
      (insert "# My Project\n\nA powerful framework for building web apps.\n\n## Installation\n"))
    (should (equal (test-dashboard--description dir)
                   "A powerful framework for building web apps."))))

(ert-deftest dashboard-description/joins-a-wrapped-first-paragraph ()
  (workbench-test-with-temp-dir dir
    (let ((file (expand-file-name "README.md" dir)))
      (with-temp-file file
        (insert "# Dashboard\n\n[![Build](status.png)](ci)\n\n"
                "A project for editing,\nfiles and terminals.\n\nMore text.\n"))
      (should (equal (test-dashboard--description dir)
                     "A project for editing, files and terminals."))
      (with-temp-file file
        (insert (make-string 240 ?x) "\n"))
      (let ((description (test-dashboard--description dir)))
        (should (string-suffix-p "…" description))
        (should (<= (string-width description) 160))))))

(ert-deftest dashboard-description/prefers-pyproject-over-readme ()
  (workbench-test-with-temp-dir dir
    (with-temp-file (expand-file-name "pyproject.toml" dir)
      (insert "[project]\ndescription = \"From pyproject\"\n"))
    (with-temp-file (expand-file-name "README.md" dir)
      (insert "# Title\n\nFrom README.\n"))
    (should (equal (test-dashboard--description dir) "From pyproject"))))

(ert-deftest dashboard-description/returns-nil-when-no-sources ()
  (workbench-test-with-temp-dir dir
    (should-not (test-dashboard--description dir))))

;;; ── workbench--dashboard-languages ─────────────────────────────────────────

(ert-deftest dashboard-languages/counts-extensions-sorted-by-frequency ()
  (workbench-test-with-temp-dir dir
    ;; Create a git repo with tracked files
    (let ((default-directory dir))
      (call-process "git" nil nil nil "init" "-q")
      (call-process "git" nil nil nil "config" "user.email" "test@test.com")
      (call-process "git" nil nil nil "config" "user.name" "Test")
      ;; Create files with different extensions
      (dolist (f '("a.py" "b.py" "c.py" "d.js" "e.js" "f.el"))
        (with-temp-file (expand-file-name f dir)
          (insert "content")))
      (call-process "git" nil nil nil "add" ".")
      (call-process "git" nil nil nil "commit" "-m" "init" "-q"))
    (let ((result (workbench--dashboard-languages (workbench--dashboard-files dir))))
      (should result)
      ;; py should be first (3 files), js second (2), el third (1)
      (should (equal (car (nth 0 result)) "py"))
      (should (= (cdr (nth 0 result)) 3))
      (should (equal (car (nth 1 result)) "js"))
      (should (= (cdr (nth 1 result)) 2))
      (should (equal (car (nth 2 result)) "el"))
      (should (= (cdr (nth 2 result)) 1)))))

;;; ── workbench--dashboard-cicd ──────────────────────────────────────────────

(ert-deftest dashboard-cicd/parses-drone-yml ()
  (workbench-test-with-temp-dir dir
    (with-temp-file (expand-file-name ".drone.yml" dir)
      (insert "kind: pipeline\nname: build-and-test\n\nsteps:\n  - name: lint\n    image: python:3.11\n    commands:\n      - make lint\n\n  - name: test\n    image: python:3.11\n    commands:\n      - make test\n\ntrigger:\n  event:\n    - push\n    - pull_request\n"))
    (let ((result (workbench--dashboard-cicd dir)))
      (should result)
      (should (equal (plist-get result :source) ".drone.yml"))
      (should (equal (plist-get result :pipeline) "build-and-test"))
      (should (equal (plist-get result :steps) '("lint" "test")))
      (should (equal (plist-get result :trigger) '("push" "pull_request"))))))

(ert-deftest dashboard-cicd/returns-nil-when-no-drone-yml ()
  (workbench-test-with-temp-dir dir
    (should-not (workbench--dashboard-cicd dir))))

;;; ── workbench-cc--darken ───────────────────────────────────────────────────

(ert-deftest cc-darken/darkens-white-by-half ()
  (should (equal (workbench-cc--darken "#ffffff" 0.5) "#808080")))

(ert-deftest cc-darken/darkens-colour-correctly ()
  ;; #ff8040 darkened by 0.25 → r=255*0.75=191, g=128*0.75=96, b=64*0.75=48
  (should (equal (workbench-cc--darken "#ff8040" 0.25) "#bf6030")))

(ert-deftest cc-darken/zero-amount-no-change ()
  (should (equal (workbench-cc--darken "#aabbcc" 0.0) "#aabbcc")))

(ert-deftest cc-darken/full-amount-returns-black ()
  (should (equal (workbench-cc--darken "#aabbcc" 1.0) "#000000")))

(ert-deftest cc-darken/handles-nil-input ()
  (should (equal (workbench-cc--darken nil 0.5) "#333333")))

(ert-deftest cc-darken/handles-invalid-non-hex-input ()
  (should (equal (workbench-cc--darken "not-a-colour" 0.5) "not-a-colour")))

(ert-deftest cc-theme/short-hex-and-unset-faces-are-safe-on-the-svg-path ()
  (should (equal (workbench-cc--darken "#fff" 0.5) "#808080"))
  (should (equal (workbench-cc--lighten "#0af" 0.4) "#66ccff"))
  (should (equal (workbench-cc--lighten "navy" 0.4) "navy"))
  (cl-letf (((symbol-function 'face-attribute) (lambda (&rest _) 'unspecified)))
    (should (equal "#ffffff" (workbench-cc--theme-colour 'shadow :foreground)))))

;;; ── workbench-cc--lighten ──────────────────────────────────────────────────

(ert-deftest cc-lighten/lightens-black-by-half ()
  ;; #000000 lightened by 0.5 → r=0+(255-0)*0.5=128, same for g,b
  (should (equal (workbench-cc--lighten "#000000" 0.5) "#808080")))

(ert-deftest cc-lighten/lightens-colour-correctly ()
  ;; #804020 lightened by 0.5 → r=128+(255-128)*0.5=192, g=64+(255-64)*0.5=160, b=32+(255-32)*0.5=144
  (should (equal (workbench-cc--lighten "#804020" 0.5) "#c0a090")))

(ert-deftest cc-lighten/zero-amount-no-change ()
  (should (equal (workbench-cc--lighten "#aabbcc" 0.0) "#aabbcc")))

(ert-deftest cc-lighten/full-amount-returns-white ()
  (should (equal (workbench-cc--lighten "#000000" 1.0) "#ffffff")))

(ert-deftest cc-lighten/handles-nil-input ()
  (should (equal (workbench-cc--lighten nil 0.5) "#444444")))

(ert-deftest dashboard/makefile-discovery-is-passive ()
  (workbench-test-with-temp-dir dir
    (with-temp-file (expand-file-name "Makefile" dir)
      (insert "VALUE := $(shell echo touched > marker)\n"
              ".PHONY: build test\nbuild test: dep\n\t@echo ok\n"
              "lint: ## lint\n\n%.o: %.c\n"))
    (let ((runner (workbench--dashboard-detect-task-runner dir)))
      (should-not (file-exists-p (expand-file-name "marker" dir)))
      (should (equal runner '("Makefile" "build" "test" "lint"))))))

(ert-deftest dashboard/size-counts-text-including-an-unterminated-line ()
  (workbench-test-with-temp-dir dir
    (should (eq 0 (call-process "git" nil nil nil "init" "-q" dir)))
    (with-temp-file (expand-file-name "--help" dir) (insert "hello\nworld"))
    (with-temp-file (expand-file-name "two\nlines" dir) (insert "one\ntwo\n"))
    (with-temp-file (expand-file-name "binary" dir) (insert "\0\n"))
    (should (eq 0 (call-process "git" nil nil nil "-C" dir "add" ".")))
    (should (equal (workbench--dashboard-size dir (workbench--dashboard-files dir)) '(:files 3 :lines 4)))))

(ert-deftest dashboard/readme-action-agrees-with-preview ()
  (workbench-test-with-temp-dir dir
    (let ((readme (expand-file-name "README" dir))
          (default-directory (file-name-as-directory dir)))
      (with-temp-file readme (insert "A plain README.\n"))
      (should (equal (test-dashboard--description dir) "A plain README."))
      (cl-letf (((symbol-function 'find-file) #'identity))
        (should (equal (workbench--dashboard-open-readme) readme)))
      (with-temp-buffer
        (workbench--dashboard-render-readme (workbench--dashboard-preview dir))
        (should (string-match-p "A plain README" (buffer-string)))))))

(ert-deftest dashboard/description-action-and-preview-use-one-read ()
  (workbench-test-with-temp-dir dir
    (let ((readme (expand-file-name "README.md" dir))
          (insert-file (symbol-function 'insert-file-contents)) (reads 0))
      (with-temp-file readme (insert "# Title\n\nFirst revision.\n"))
      (cl-letf (((symbol-function 'insert-file-contents)
                 (lambda (file &rest args)
                   (prog1 (apply insert-file file args)
                     (when (equal file readme)
                       (cl-incf reads)
                       (with-temp-file readme (insert "# Title\n\nNew revision.\n")))))))
        (let* ((data (workbench--dashboard-snapshot dir))
               (overview (plist-get data :overview)))
          (should (equal "First revision." (plist-get overview :description)))
          (should (plist-get overview :has-readme))
          (should (string-search "First revision." (cdr (plist-get data :readme))))
          (should (= 1 reads)))))))

(ert-deftest dashboard/a-readme-removed-during-collection-does-not-discard-the-project ()
  (workbench-test-with-temp-dir dir
    (cl-letf (((symbol-function 'workbench--dashboard-readme)
               (lambda (root) (expand-file-name "gone.md" root))))
      (let* ((data (workbench--dashboard-snapshot dir))
             (overview (plist-get data :overview)))
        (should (plist-get overview :name))
        (should-not (plist-get data :readme))
        (should-not (plist-get overview :has-readme))))))

(ert-deftest dashboard/cache-canonicalizes-paths-and-includes-commands ()
  (workbench-test-with-temp-dir dir
    (let ((workbench--dashboard-cache (make-hash-table :test 'equal))
          (calls 0))
      (cl-letf (((symbol-function 'workbench--dashboard-detect-task-runner)
                 (lambda (_) (cl-incf calls) '("Makefile" "test"))))
        (let ((data (workbench--dashboard-collect (directory-file-name dir))))
          (should (eq data (workbench--dashboard-collect (file-name-as-directory dir))))
          (should (equal (plist-get data :commands) '("Makefile" "test")))
          (should (= calls 1))
          (workbench--dashboard-cache-invalidate dir)
          (workbench--dashboard-collect dir)
          (should (= calls 2)))))))

(ert-deftest dashboard/package-description-respects-json-escaping ()
  (workbench-test-with-temp-dir dir
    (with-temp-file (expand-file-name "package.json" dir)
      (insert "{\"nested\":{\"description\":\"wrong\"},\"description\":\"A \\\"small\\\" app\"}"))
    (should (equal (test-dashboard--description dir) "A \"small\" app"))))

(ert-deftest dashboard/extension-mix-includes-other-files-and-unquoted-names ()
  (workbench-test-with-temp-dir dir
    (should (zerop (call-process "git" nil nil nil "init" "-q" dir)))
    (dolist (name '("a.py" "b.py" "π.py" "new\nline.el" "c.el" "a.rb"
                    "a.go" "a.ts" "a.cpp" "a.json" "README"))
      (with-temp-file (expand-file-name name dir) (insert "x\n")))
    (should (zerop (call-process "git" nil nil nil "-C" dir "add" ".")))
    (let ((languages (workbench--dashboard-languages (workbench--dashboard-files dir))))
      (should (equal (seq-take languages 2) '(("py" . 3) ("el" . 2))))
      (should (equal (cdr (assoc "Other" languages)) 2))
      (should (= (apply #'+ (mapcar #'cdr languages)) 10))
      (with-temp-buffer
        (workbench--dashboard-render-languages languages)
        (should (string-match-p "\\.py .*30%" (buffer-string)))
        (should (string-match-p "Other .*20%" (buffer-string)))))))

(ert-deftest dashboard/single-git-snapshot-for-cached-sections ()
  (workbench-test-with-temp-dir dir
    (let ((workbench--dashboard-cache (make-hash-table :test 'equal))
          (original (symbol-function 'workbench-shell-run))
          calls)
      (should (zerop (call-process "git" nil nil nil "init" "-q" dir)))
      (with-temp-file (expand-file-name "one.py" dir) (insert "first\n"))
      (should (zerop (call-process "git" nil nil nil "-C" dir "add" ".")))
      (should (zerop (call-process "git" nil nil nil "-C" dir "-c" "user.name=Taylor"
                                   "-c" "user.email=fixture@example.invalid" "commit" "-qm" "First")))
      (with-temp-file (expand-file-name "one.py" dir) (insert "changed\n"))
      (cl-letf (((symbol-function 'workbench-shell-run)
                 (lambda (root args &rest options)
                   (push args calls)
                   (apply original root args options))))
        (let* ((data (workbench--dashboard-collect dir))
               (git (plist-get data :git))
               (recent (plist-get data :recent)))
          (should (eq data (workbench--dashboard-collect dir)))
          (should (eq 'dirty (plist-get git :state)))
          (should (string-search "First" (plist-get git :last-commit)))
          (should (equal (plist-get recent :changed) '("one.py")))
          (should (string-search "First" (car (plist-get recent :commits))))
          (dolist (cmd '("rev-parse" "ls-files" "log" "status" "grep" "shortlog" "diff"))
            (should (= (cl-count-if (lambda (args) (member cmd args)) calls) 1))))))))

(ert-deftest dashboard/git-snapshot-ignores-inherited-checkout-and-index ()
  (workbench-test-with-temp-dir root
    (let* ((project (expand-file-name "project" root))
           (other (expand-file-name "other" root))
           (source (expand-file-name "src" project))
           (process-environment (copy-sequence process-environment)))
      (should (zerop (call-process "git" nil nil nil "init" "-q" "-b" "selected" project)))
      (should (zerop (call-process "git" nil nil nil "init" "-q" "-b" "unrelated" other)))
      (make-directory source)
      (setenv "GIT_DIR" (expand-file-name ".git" other))
      (setenv "GIT_COMMON_DIR" (getenv "GIT_DIR"))
      (setenv "GIT_WORK_TREE" other)
      (dolist (directory (list project source))
        (let ((snapshot (workbench--dashboard-git-snapshot directory)))
          (should (equal "selected" (plist-get (plist-get snapshot :git) :branch)))))
      (should (equal (getenv "GIT_WORK_TREE") other)))))

(ert-deftest dashboard/justfile-reports-missing-tool-and-empty-results ()
  (workbench-test-with-temp-dir dir
    (with-temp-file (expand-file-name "Justfile" dir) (insert "# no commands\n"))
    (dolist (result '((:error "just not found") (:error "just exited 1")
                      (:ok "") (:ok "build run\ntest")))
      (with-temp-buffer
        (cl-letf (((symbol-function 'workbench-shell-or-error)
                   (lambda (&rest _) result)))
          (workbench--dashboard-render-commands (workbench--dashboard-detect-task-runner dir)))
        (should (string-search "Commands (Justfile)" (buffer-string)))
        (cond
         ((eq (car result) :error)
          (should (string-search (cadr result) (buffer-string))))
         ((string-empty-p (cadr result))
          (should (string-search "No public recipes" (buffer-string))))
         (t (dolist (word '("build" "run" "test"))
              (should (string-search word (buffer-string))))))))))

(ert-deftest dashboard/task-file-variants-stay-inside-the-project ()
  (workbench-test-with-temp-dir dir
    (with-temp-file (expand-file-name "GNUmakefile" dir)
      (insert "VAR := $(shell echo run > marker)\ncompile:\n"))
    (should (equal (workbench--dashboard-detect-task-runner dir) '("GNUmakefile" "compile")))
    (should-not (file-exists-p (expand-file-name "marker" dir)))
    (when (executable-find "just")
      (with-temp-file (expand-file-name "Justfile" dir)
        (insert "build:\n  @echo ready\n"))
      (should (equal (workbench--dashboard-detect-task-runner dir) '("Justfile" "build"))))))

(ert-deftest dashboard/existing-notes-are-not-a-dashboard ()
  (workbench-test-with-temp-dir dir
    (let* ((workbench-test--current-workspace "notes-dashboard")
           (notes (get-buffer-create "*workbench:notes-dashboard*")))
      (unwind-protect
          (save-window-excursion
            (with-current-buffer notes (insert "A draft"))
            (should-error (workbench/open-project-dashboard dir) :type 'user-error)
            (should (equal (with-current-buffer notes (buffer-string)) "A draft")))
        (kill-buffer notes)))))

(ert-deftest dashboard/after-pull-invalidates-open-projects-and-subdirectories-only ()
  (workbench-test-with-temp-dir root
    (let* ((workbench-test--current-workspace "pull-refresh")
           (workbench--dashboard-cache (make-hash-table :test 'equal))
           (checkout (expand-file-name "lib/" (file-truename root)))
           (child (expand-file-name "src/" checkout))
           (sibling (expand-file-name "library/" (file-truename root)))
           (name (workbench--workspace-buffer-name "workbench")))
      (make-directory child t)
      (make-directory sibling t)
      (unwind-protect
          (save-window-excursion
            (workbench/open-project-dashboard child)
            (puthash checkout '(:old t) workbench--dashboard-cache)
            (puthash sibling '(:other t) workbench--dashboard-cache)
            (should (gethash child workbench--dashboard-cache))
            (run-hook-with-args 'workbench-repos-after-pull-hook (directory-file-name checkout))
            (should-not (gethash checkout workbench--dashboard-cache))
            (should-not (gethash child workbench--dashboard-cache))
            (should (gethash sibling workbench--dashboard-cache))
            (should (string-search "Press [R]" header-line-format))
            (call-interactively (key-binding "R"))
            (should (gethash child workbench--dashboard-cache))
            (should-not (and (stringp header-line-format)
                             (string-search "Press [R]" header-line-format))))
        (when (get-buffer name) (kill-buffer name))))))

(ert-deftest dashboard/render-refresh-and-activate-a-project ()
  "Exercise all sections with real files and invoke the actions they advertise."
  (workbench-test-with-temp-dir dir
    (let* ((workbench-test--current-workspace "dashboard-fixture")
           (case-fold-search nil)
           (workbench--dashboard-cache (make-hash-table :test 'equal))
           (name (workbench--workspace-buffer-name "workbench"))
           (readme (expand-file-name "README" dir))
           (key (file-name-as-directory (file-truename dir)))
           opened)
      (unwind-protect
          (save-window-excursion
            (should (zerop (call-process "git" nil nil nil "init" "-q" dir)))
            (with-temp-file readme (insert "Example project.\n"))
            (with-temp-file (expand-file-name "pyproject.toml" dir)
              (insert "[project]\ndescription = \"First description\"\n"))
            (with-temp-file (expand-file-name "Makefile" dir) (insert "test:\n"))
            (with-temp-file (expand-file-name ".drone.yml" dir)
              (insert "name: validation\nsteps:\n  - name: check\n"))
            (should (zerop (call-process "git" nil nil nil "-C" dir "add" ".")))
            (should (zerop (call-process "git" nil nil nil "-C" dir "-c" "user.name=Taylor"
                                         "-c" "user.email=fixture@example.invalid" "commit" "-qm" "Initial setup")))
            (workbench/open-project-dashboard dir)
            (should (derived-mode-p 'workbench-project-dashboard-mode))
            (should buffer-read-only)
            (should-not truncate-partial-width-windows)
            (should (equal default-directory key))
            (should (gethash key workbench--dashboard-cache))
            (dolist (text '("First description" "4 files" "Taylor" "clean" "Initial setup"
                            "Languages" ".toml" "Commands (Makefile)" "test" "Dependencies"
                            "uv sync" "CI/CD" "validation" "check" "Recent" "Example project."))
              (should (string-search text (buffer-string))))
            (should-not (string-search "[error:" (buffer-string)))
            (dolist (entry workbench--dashboard-actions)
              (should (eq (lookup-key (current-local-map) (kbd (car entry))) (nth 2 entry)))
              (goto-char (point-min))
              (search-forward (format "[%s]" (car entry)))
              (let ((button (button-at (1- (point)))))
                (should button)
                (should (eq (button-get button 'button-data) (nth 2 entry)))))
            (cl-letf (((symbol-function 'find-file) (lambda (file) (setq opened file))))
              (goto-char (point-min))
              (search-forward "[r] readme")
              (button-activate (button-at (1- (point)))))
            (should (equal opened (file-truename readme)))
            (with-temp-file (expand-file-name "pyproject.toml" dir)
              (insert "[project]\ndescription = \"New description\"\n"))
            (call-interactively (key-binding "R"))
            (should (string-search "New description" (buffer-string)))
            (should (string-search "1 modified" (buffer-string)))
            (kill-buffer (current-buffer))
            (should-not (gethash key workbench--dashboard-cache)))
        (when (get-buffer name) (kill-buffer name))))))

(ert-deftest dashboard/no-readme-means-no-readme-action ()
  (with-temp-buffer
    (workbench--dashboard-render-actions workbench--dashboard-actions nil)
    (should-not (string-search "[r] readme" (buffer-string)))
    (should (string-search "[R] refresh" (buffer-string)))
    (erase-buffer)
    (workbench--dashboard-render-actions '(("k" "supplied" ignore)) nil)
    (should (string-search "[k] supplied" (buffer-string)))
    (should-not (string-search "[R] refresh" (buffer-string)))))

;;; test-dashboard.el ends here
