;;; test/unit/test-repos.el --- Tests for repos workspace -*- lexical-binding: t; -*-

(require 'ert)
(require 'cl-lib)

;; Load test helper and source
(require 'test-helper)
(workbench-test-load-module "modules/workflows/repos-data.el")
(workbench-test-load-module "modules/workflows/repos.el")

(ert-deftest repos/cache-lookup-never-recurses-or-mutates-the-row ()
  (let ((workbench-repos--statuses '((:path "/example/root/" :state clean)))
        (workbench-repos--stale-reason 'scan))
    (should-not (workbench-repos-cached-status "/example/root/sub"))
    (let ((row (workbench-repos-cached-status "/example/root")))
      (should (eq (plist-get row :stale-reason) 'scan))
      (setf (plist-get row :state) 'unknown)
      (should (eq (plist-get (car workbench-repos--statuses) :state) 'clean))
      (should-not (plist-member (car workbench-repos--statuses) :stale-reason)))))

(defun workbench-test--scan-without-display ()
  "Run the real scan without leaving a dashboard for other tests."
  (with-temp-buffer
    (let ((workbench-repos--buffer-name (buffer-name)))
      (workbench-repos-refresh))))

;;; ── Scanner ────────────────────────────────────────────────────────────────

(ert-deftest repos/scan-finds-real-gitfile-checkouts ()
  "Linked worktrees and separate-git-dir checkouts remain visible once each."
  (skip-unless (executable-find "git"))
  (workbench-test-with-temp-dir root
    (let* ((main (expand-file-name "main" root))
           (linked (expand-file-name "linked" root))
           (separate (expand-file-name "separate" root))
           (process-environment (copy-sequence process-environment)))
      (setenv "GIT_CONFIG_GLOBAL" "/dev/null")
      (setenv "GIT_CONFIG_SYSTEM" "/dev/null")
      (should (eq 0 (call-process "git" nil nil nil "init" "--quiet" main)))
      (should (eq 0 (call-process "git" nil nil nil "-C" main
                                 "-c" "user.name=Workbench Test"
                                 "-c" "user.email=test@example.invalid"
                                 "commit" "--quiet" "--allow-empty" "-m" "fixture")))
      (should (eq 0 (call-process "git" nil nil nil "-C" main "worktree"
                                 "add" "--quiet" "--detach" linked)))
      (should (eq 0 (call-process "git" nil nil nil "init" "--quiet"
                                 "--separate-git-dir" (expand-file-name ".metadata" root)
                                 separate)))
      (should (file-regular-p (expand-file-name ".git" linked)))
      (should (file-regular-p (expand-file-name ".git" separate)))
      (dolist (checkout (list main linked separate))
        (should (eq 'clean (plist-get (workbench-repos--repo-status checkout) :state))))
      ;; A gitfile is a traversal boundary, just like a .git directory.
      (make-directory (expand-file-name "vendor/nested/.git" linked) t)
      (let ((found (workbench-repos--scan-roots (list root linked root))))
        (should (equal (sort found #'string<)
                       (sort (mapcar #'file-truename (list main linked separate))
                             #'string<)))))))

(defun workbench-test--fetch-checkout (path)
  "Wait for the dashboard's async fetch of PATH and return its success flag."
  (let ((deadline (+ (float-time) 5))
        (outcome 'pending))
    (workbench-repos--fetch-one (list :path path :name (file-name-nondirectory path))
                                (lambda (ok) (setq outcome ok)))
    (while (and (eq outcome 'pending) (< (float-time) deadline))
      (accept-process-output nil 0.02))
    (should-not (eq outcome 'pending))
    outcome))

(ert-deftest repos/lost-checkout-cannot-report-or-fetch-its-parent ()
  "Git normally discovers a parent checkout if the selected .git disappears."
  (workbench-test-with-temp-dir parent
    (let ((child (expand-file-name "old checkout" parent)))
      (should (zerop (call-process "git" nil nil nil "init" "--quiet" parent)))
      (make-directory child)
      (should (eq 'unknown (plist-get (workbench-repos--repo-status child) :state)))
      (should-not (workbench-test--fetch-checkout child))
      (should-not (file-exists-p (expand-file-name ".git/FETCH_HEAD" parent))))))

(ert-deftest repos/async-scan-preserves-ignore-policy ()
  "The generated child scan respects custom and explicitly empty ignores."
  (workbench-test-with-temp-dir root
    (make-directory (expand-file-name "generated/repo/.git" root) t)
    (make-directory (expand-file-name "node_modules/repo/.git" root) t)
    (dolist (policy '(("generated") nil))
      (let ((workbench-repos-roots (list root))
            (workbench-repos-ignore policy)
            form)
        (cl-letf (((symbol-function 'workbench-async-eval)
                   (lambda (_key child-form &rest _) (setq form child-form))))
          (workbench-test--scan-without-display))
        ;; Model a fresh child, where the parent override is not inherited.
        (let* ((workbench-repos-ignore '("node_modules"))
               (result (eval form t))
               (paths (mapcar (lambda (repo) (plist-get repo :path)) (cdr result))))
          (should (car result))
          (should (member (file-truename (expand-file-name "node_modules/repo" root)) paths))
          (should (= (length paths) (if policy 1 2))))))))

(ert-deftest repos/scan-finds-git-dirs ()
  "Scanner finds directories containing .git."
  (workbench-test-with-temp-dir root
    (let ((repo1 (expand-file-name "project-a" root))
          (repo2 (expand-file-name "project-b" root))
          (not-repo (expand-file-name "notes" root)))
      (make-directory repo1)
      (make-directory (expand-file-name ".git" repo1))
      (make-directory repo2)
      (make-directory (expand-file-name ".git" repo2))
      (make-directory not-repo)
      (let ((found (workbench-repos--scan-roots (list root))))
        (should (= (length found) 2))
        (should (member (file-truename repo1) (mapcar #'file-truename found)))
        (should (member (file-truename repo2) (mapcar #'file-truename found)))))))

(ert-deftest repos/scan-ignores-nested-git ()
  "Scanner does not descend into repos (no nested .git discovery)."
  (workbench-test-with-temp-dir root
    (let ((repo (expand-file-name "project" root))
          (nested (expand-file-name "project/vendor/dep" root)))
      (make-directory repo)
      (make-directory (expand-file-name ".git" repo))
      (make-directory nested t)
      (make-directory (expand-file-name ".git" nested))
      (let ((found (workbench-repos--scan-roots (list root))))
        (should (= (length found) 1))
        (should (equal (file-truename (car found)) (file-truename repo)))))))

(ert-deftest repos/scan-ignores-standard-dirs ()
  "Scanner skips node_modules, .venv, etc."
  (workbench-test-with-temp-dir root
    (let ((ignored (expand-file-name "node_modules/some-pkg" root)))
      (make-directory ignored t)
      (make-directory (expand-file-name ".git" ignored))
      (let ((found (workbench-repos--scan-roots (list root))))
        (should (= (length found) 0))))))

(ert-deftest repos/scan-handles-missing-root ()
  "Scanner gracefully handles non-existent root directories."
  (let ((found (workbench-repos--scan-roots (list "/nonexistent/path/xyz"))))
    (should (= (length found) 0))))

(ert-deftest repos/scan-multiple-roots ()
  "Scanner merges repos from multiple root directories."
  (workbench-test-with-temp-dir root1
    (workbench-test-with-temp-dir root2
      (let ((repo1 (expand-file-name "a" root1))
            (repo2 (expand-file-name "b" root2)))
        (make-directory repo1)
        (make-directory (expand-file-name ".git" repo1))
        (make-directory repo2)
        (make-directory (expand-file-name ".git" repo2))
        (let ((found (workbench-repos--scan-roots (list root1 root2))))
          (should (= (length found) 2)))))))

;;; ── Status parsing ─────────────────────────────────────────────────────────

(ert-deftest repos/parse-status-clean ()
  "Parses a clean repo status from git output."
  (cl-letf (((symbol-function 'workbench-shell)
             (lambda (_dir &rest args)
               (when (member "status" args)
                 "# branch.head main\n# branch.ab +0 -0"))))
    (let ((status (workbench-repos--repo-status "/tmp/fake-repo")))
      (should (equal (plist-get status :branch) "main"))
      (should (equal (plist-get status :state) 'clean))
      (should (= (plist-get status :dirty) 0))
      (should (= (plist-get status :ahead) 0))
      (should (= (plist-get status :behind) 0)))))

(ert-deftest repos/parse-status-dirty ()
  "Parses a dirty repo with modified and untracked files."
  (cl-letf (((symbol-function 'workbench-shell)
             (lambda (_dir &rest args)
               (when (member "status" args)
                 "# branch.head feature/x\n# branch.ab +2 -1\n# stash 2\n1 .M file1.py\n? new.txt\n1 .M file2.py"))))
    (let ((status (workbench-repos--repo-status "/tmp/fake-repo")))
      (should (equal (plist-get status :branch) "feature/x"))
      (should (equal (plist-get status :state) 'dirty))
      (should (= (plist-get status :dirty) 3))
      (should (= (plist-get status :ahead) 2))
      (should (= (plist-get status :behind) 1))
      (should (= (plist-get status :stash) 2)))))

(ert-deftest repos/parse-status-no-remote ()
  "Handles repos with no upstream (rev-list fails)."
  (cl-letf (((symbol-function 'workbench-shell)
             (lambda (_dir &rest args)
               (when (member "status" args)
                 "# branch.head main"))))
    (let ((status (workbench-repos--repo-status "/tmp/fake-repo")))
      (should (= (plist-get status :ahead) 0))
      (should (= (plist-get status :behind) 0)))))

(ert-deftest repos/parse-status-detached-head ()
  "Handles detached HEAD (branch is empty)."
  (cl-letf (((symbol-function 'workbench-shell)
             (lambda (_dir &rest args)
               (when (member "status" args)
                 "# branch.head (detached)"))))
    (let ((status (workbench-repos--repo-status "/tmp/fake-repo")))
      (should (equal (plist-get status :branch) "(detached)")))))

;;; ── Filtering ──────────────────────────────────────────────────────────────

(defvar test-repos--sample-statuses
  (list (list :name "alpha" :state 'clean :dirty 0 :ahead 0 :behind 0 :branch "main")
        (list :name "beta" :state 'dirty :dirty 3 :ahead 0 :behind 0 :branch "dev")
        (list :name "gamma" :state 'clean :dirty 0 :ahead 0 :behind 2 :branch "main"
              :upstream "origin/main")
        (list :name "delta" :state 'dirty :dirty 1 :ahead 1 :behind 0 :branch "feature/x")))

(ert-deftest repos/filter-all ()
  "Filter 'all' returns everything."
  (let ((result (workbench-repos--filter 'all test-repos--sample-statuses)))
    (should (= (length result) 4))))

(ert-deftest repos/filter-dirty ()
  "Filter 'dirty' returns only dirty repos."
  (let ((result (workbench-repos--filter 'dirty test-repos--sample-statuses)))
    (should (= (length result) 2))
    (should (cl-every (lambda (r) (eq (plist-get r :state) 'dirty)) result))))

(ert-deftest repos/filter-behind ()
  "Filter 'behind' returns repos with behind > 0."
  (let ((result (workbench-repos--filter 'behind test-repos--sample-statuses)))
    (should (= (length result) 1))
    (should (equal (plist-get (car result) :name) "gamma"))))

(ert-deftest repos/filter-clean ()
  "Filter 'clean' returns only clean repos."
  (let ((result (workbench-repos--filter 'clean test-repos--sample-statuses)))
    (should (= (length result) 2))
    (should (cl-every (lambda (r) (eq (plist-get r :state) 'clean)) result))))

(ert-deftest repos/filter-ahead ()
  "Filter 'ahead' returns repos with ahead > 0."
  (let ((result (workbench-repos--filter 'ahead test-repos--sample-statuses)))
    (should (= (length result) 1))
    (should (equal (plist-get (car result) :name) "delta"))))

;;; ── Sorting ────────────────────────────────────────────────────────────────

(ert-deftest repos/sort-by-name ()
  "Sort by name is alphabetical."
  (let ((result (workbench-repos--sort 'name test-repos--sample-statuses)))
    (should (equal (mapcar (lambda (r) (plist-get r :name)) result)
                   '("alpha" "beta" "delta" "gamma")))))

(ert-deftest repos/sort-by-status ()
  "Sort by status puts dirty first, then behind, then clean."
  (let ((result (workbench-repos--sort 'status test-repos--sample-statuses)))
    ;; dirty repos first
    (should (eq (plist-get (car result) :state) 'dirty))
    (should (eq (plist-get (cadr result) :state) 'dirty))))

(ert-deftest repos/sort-by-dirty-count ()
  "Sort by dirty count puts highest first."
  (let ((result (workbench-repos--sort 'dirty test-repos--sample-statuses)))
    (should (>= (plist-get (car result) :dirty)
                (plist-get (cadr result) :dirty)))))

;;; ── Search/fuzzy matching ──────────────────────────────────────────────────

(ert-deftest repos/search-matches-substring ()
  "Search filters repos by name substring."
  (let ((result (workbench-repos--search "alph" test-repos--sample-statuses)))
    (should (= (length result) 1))
    (should (equal (plist-get (car result) :name) "alpha"))))

(ert-deftest repos/search-case-insensitive ()
  "Search is case-insensitive."
  (let ((result (workbench-repos--search "BETA" test-repos--sample-statuses)))
    (should (= (length result) 1))))

(ert-deftest repos/search-empty-returns-all ()
  "Empty search returns all repos."
  (let ((result (workbench-repos--search "" test-repos--sample-statuses)))
    (should (= (length result) 4))))

(ert-deftest repos/search-no-match-returns-empty ()
  "Non-matching search returns empty list."
  (let ((result (workbench-repos--search "zzzzz" test-repos--sample-statuses)))
    (should (= (length result) 0))))

;;; ── Fetch/Pull eligibility ─────────────────────────────────────────────────

(ert-deftest repos/pullable-repos ()
  "Only clean repos with behind > 0 are pullable."
  (let ((result (workbench-repos--pullable test-repos--sample-statuses)))
    (should (= (length result) 1))
    (should (equal (plist-get (car result) :name) "gamma"))))

(ert-deftest repos/pullable-excludes-dirty ()
  "Dirty repos are never pullable even if behind."
  (let ((repos (list (list :name "x" :state 'dirty :dirty 1 :ahead 0 :behind 5 :branch "main"))))
    (should (= (length (workbench-repos--pullable repos)) 0))))

;;; ── Scanner edge cases ─────────────────────────────────────────────────────

(ert-deftest repos/scan-canonicalizes-trailing-directory-slashes ()
  (workbench-test-with-temp-dir root
    (make-directory (expand-file-name ".git" root))
    (should (equal (workbench-repos--scan-roots
                    (list (file-name-as-directory root) (directory-file-name root)))
                   (list (directory-file-name (file-truename root)))))))

(ert-deftest repos/scan-skips-symlinks ()
  "Scanner does not follow symlinks to avoid cycles."
  (workbench-test-with-temp-dir root
    (let ((repo (expand-file-name "real-project" root)))
      (make-directory repo)
      (make-directory (expand-file-name ".git" repo))
      ;; Create a symlink pointing back to root (cycle)
      (condition-case nil
          (make-symbolic-link root (expand-file-name "loop" root))
        (file-already-exists nil))
      (let ((found (workbench-repos--scan-roots (list root))))
        (should (= (length found) 1))))))

(ert-deftest repos/scan-deep-nesting ()
  "Scanner finds repos several levels deep."
  (workbench-test-with-temp-dir root
    (let ((deep (expand-file-name "org/team/project" root)))
      (make-directory deep t)
      (make-directory (expand-file-name ".git" deep))
      (let ((found (workbench-repos--scan-roots (list root))))
        (should (= (length found) 1))))))

(ert-deftest repos/scan-empty-root ()
  "Scanner handles empty root directory."
  (workbench-test-with-temp-dir root
    (let ((found (workbench-repos--scan-roots (list root))))
      (should (= (length found) 0)))))

(ert-deftest repos/scan-deduplicates ()
  "Scanner does not return the same repo twice even with overlapping roots."
  (workbench-test-with-temp-dir root
    (let ((repo (expand-file-name "project" root)))
      (make-directory repo)
      (make-directory (expand-file-name ".git" repo))
      ;; Scan the same root twice
      (let ((found (workbench-repos--scan-roots (list root root))))
        (should (= (length found) 1))))))

;;; ── Status edge cases ──────────────────────────────────────────────────────

(ert-deftest repos/parse-status-name-from-path ()
  "Status extracts repo name from the directory path."
  (cl-letf (((symbol-function 'workbench-shell) (lambda (&rest _) nil)))
    (let ((status (workbench-repos--repo-status "/Users/dev/code/my-project")))
      (should (equal (plist-get status :name) "my-project")))))

(ert-deftest repos/parse-status-path-preserved ()
  "Status preserves the full path."
  (cl-letf (((symbol-function 'workbench-shell) (lambda (&rest _) nil)))
    (let ((status (workbench-repos--repo-status "/Users/dev/code/my-project")))
      (should (equal (plist-get status :path) "/Users/dev/code/my-project")))))

(ert-deftest repos/parse-status-all-nil-is-safe ()
  "Status handles all git commands returning nil (broken repo)."
  (cl-letf (((symbol-function 'workbench-shell) (lambda (&rest _) nil)))
    (let ((status (workbench-repos--repo-status "/tmp/broken-repo")))
      (should (equal (plist-get status :branch) "—"))
      (should (equal (plist-get status :state) 'unknown))
      (should (= (plist-get status :dirty) 0))
      (should (= (plist-get status :ahead) 0))
      (should (= (plist-get status :behind) 0))
      (should (= (plist-get status :stash) 0))
      (should (equal (plist-get status :last-commit) "")))))

(ert-deftest repos/parse-status-only-untracked ()
  "Repo with only untracked files is dirty."
  (cl-letf (((symbol-function 'workbench-shell)
             (lambda (_dir &rest args)
               (when (member "status" args)
                 "# branch.head main\n? newfile.txt"))))
    (let ((status (workbench-repos--repo-status "/tmp/repo")))
      (should (eq (plist-get status :state) 'dirty))
      (should (= (plist-get status :dirty) 1)))))

;;; ── Filter combinations ────────────────────────────────────────────────────

(ert-deftest repos/filter-unknown-returns-all ()
  "Unknown filter type returns all repos unchanged."
  (let ((result (workbench-repos--filter 'nonexistent test-repos--sample-statuses)))
    (should (= (length result) 4))))

(ert-deftest repos/filter-empty-list ()
  "Filtering an empty list returns empty."
  (should (null (workbench-repos--filter 'dirty '()))))

;;; ── Sort stability ─────────────────────────────────────────────────────────

(ert-deftest repos/sort-unknown-returns-copy ()
  "Unknown sort type returns a copy (not nil, not error)."
  (let ((result (workbench-repos--sort 'nonexistent test-repos--sample-statuses)))
    (should (= (length result) 4))))

(ert-deftest repos/sort-single-item ()
  "Sorting a single-item list works."
  (let ((repos (list (list :name "solo" :state 'clean :dirty 0 :ahead 0 :behind 0 :branch "main"))))
    (should (= (length (workbench-repos--sort 'name repos)) 1))))

(ert-deftest repos/sort-does-not-mutate ()
  "Sort returns a new list, doesn't mutate input."
  (let* ((repos (list (list :name "b" :state 'clean :dirty 0 :ahead 0 :behind 0 :branch "main")
                      (list :name "a" :state 'dirty :dirty 1 :ahead 0 :behind 0 :branch "dev")))
         (original-first (plist-get (car repos) :name)))
    (workbench-repos--sort 'name repos)
    (should (equal (plist-get (car repos) :name) original-first))))

;;; ── Search edge cases ──────────────────────────────────────────────────────

(ert-deftest repos/search-nil-query-returns-all ()
  "Nil query returns all repos."
  (let ((result (workbench-repos--search nil test-repos--sample-statuses)))
    (should (= (length result) 4))))

(ert-deftest repos/search-special-regex-chars ()
  "Search with regex special characters doesn't error."
  (let ((result (workbench-repos--search "al.ha" test-repos--sample-statuses)))
    ;; Should not match because . is escaped (not regex wildcard)
    (should (= (length result) 0))))

(ert-deftest repos/search-partial-match ()
  "Matches anywhere in name, not just prefix."
  (let ((result (workbench-repos--search "pha" test-repos--sample-statuses)))
    (should (= (length result) 1))
    (should (equal (plist-get (car result) :name) "alpha"))))

;;; ── Pullable edge cases ────────────────────────────────────────────────────

(ert-deftest repos/pullable-empty-list ()
  "Pullable on empty list returns empty."
  (should (null (workbench-repos--pullable '()))))

(ert-deftest repos/pullable-clean-not-behind ()
  "Clean repos with behind=0 are not pullable."
  (let ((repos (list (list :name "x" :state 'clean :dirty 0 :ahead 0 :behind 0 :branch "main"))))
    (should (null (workbench-repos--pullable repos)))))

;;; ── get-all-statuses ───────────────────────────────────────────────────────

(ert-deftest repos/get-all-statuses-maps-paths ()
  "get-all-statuses calls repo-status for each path."
  (let ((called '()))
    (cl-letf (((symbol-function 'workbench-repos--repo-status)
               (lambda (path)
                 (push path called)
                 (list :name (file-name-nondirectory path) :path path
                       :branch "main" :state 'clean :dirty 0
                       :ahead 0 :behind 0 :stash 0 :last-commit ""))))
      (let ((result (workbench-repos--get-all-statuses '("/a" "/b" "/c"))))
        (should (= (length result) 3))
        (should (= (length called) 3))))))

;;; ── Command logic ──────────────────────────────────────────────────────────

(ert-deftest repos/cycle-filter-wraps ()
  "Cycling filter wraps from last to first."
  (let ((workbench-repos--current-filter 'unknown))
    (cl-letf (((symbol-function 'workbench-repos--redraw) #'ignore))
      (workbench-repos-cycle-filter)
      (should (eq workbench-repos--current-filter 'all)))))

(ert-deftest repos/cycle-filter-advances ()
  "Cycling filter moves to next."
  (let ((workbench-repos--current-filter 'all))
    (cl-letf (((symbol-function 'workbench-repos--redraw) #'ignore))
      (workbench-repos-cycle-filter)
      (should (eq workbench-repos--current-filter 'dirty)))))

(ert-deftest repos/cycle-sort-wraps ()
  "Cycling sort wraps from last to first."
  (let ((workbench-repos--current-sort 'dirty))
    (cl-letf (((symbol-function 'workbench-repos--redraw) #'ignore))
      (workbench-repos-cycle-sort)
      (should (eq workbench-repos--current-sort 'name)))))

(ert-deftest repos/cycle-sort-advances ()
  "Cycling sort moves to next."
  (let ((workbench-repos--current-sort 'name))
    (cl-letf (((symbol-function 'workbench-repos--redraw) #'ignore))
      (workbench-repos-cycle-sort)
      (should (eq workbench-repos--current-sort 'status)))))

(ert-deftest repos/path-at-point-from-vtable ()
  "path-at-point returns :path from vtable-current-object."
  (cl-letf (((symbol-function 'vtable-current-object)
             (lambda () '(:name "test" :path "/code/test" :branch "main"))))
    (should (equal (workbench-repos--path-at-point) "/code/test"))))

(ert-deftest repos/path-at-point-nil-when-no-object ()
  "path-at-point returns nil when not on a vtable row."
  (cl-letf (((symbol-function 'vtable-current-object)
             (lambda () nil)))
    (should (null (workbench-repos--path-at-point)))))

(ert-deftest repos/filtered-view-applies-all-transforms ()
  "filtered-view applies filter, search, and sort in sequence."
  (let ((workbench-repos--statuses test-repos--sample-statuses)
        (workbench-repos--current-filter 'dirty)
        (workbench-repos--current-sort 'name)
        (workbench-repos--current-search ""))
    (let ((result (workbench-repos--filtered-view)))
      (should (= (length result) 2))
      (should (cl-every (lambda (r) (eq (plist-get r :state) 'dirty)) result)))))

(ert-deftest repos/filtered-view-with-search ()
  "filtered-view respects search term."
  (let ((workbench-repos--statuses test-repos--sample-statuses)
        (workbench-repos--current-filter 'all)
        (workbench-repos--current-sort 'name)
        (workbench-repos--current-search "gamma"))
    (let ((result (workbench-repos--filtered-view)))
      (should (= (length result) 1))
      (should (equal (plist-get (car result) :name) "gamma")))))

(ert-deftest repos/invalid-fetch-limit-cannot-strand-the-operation ()
  (let ((workbench-repos--statuses '((:name "a" :path "/a")))
        (workbench-repos--fetch-in-progress nil))
    (dolist (workbench-repos-fetch-concurrency '(0 -1 1.5 nil))
      (should-error (workbench-repos-fetch-all) :type 'user-error)
      (should-not workbench-repos--fetch-in-progress))))

(ert-deftest repos/fetch-limits-parallelism-and-refreshes-once ()
  (let ((workbench-repos--statuses (make-list 8 '(:name "a" :path "/a")))
        (workbench-repos--stale-reason nil)
        (workbench-repos--next-start 0)
        (workbench-repos--fetch-in-progress nil)
        (workbench-repos-fetch-concurrency 3)
        (workbench-repos-network-interval 0)
        (refreshes 0)
        waiting)
    (cl-letf (((symbol-function 'workbench-repos--fetch-one)
               (lambda (_repo complete) (push complete waiting)))
              ((symbol-function 'workbench-repos--async-status-refresh)
               (lambda (_paths done) (cl-incf refreshes)
                 (funcall done workbench-repos--statuses))))
      (workbench-repos-fetch-all)
      (dotimes (index 8)
        (should workbench-repos--fetch-in-progress)
        (should (= (length waiting) (min 3 (- 8 index))))
        (should (zerop refreshes))
        (funcall (pop waiting) (zerop (% index 2))))
      (should (= refreshes 1))
      (should-not waiting)
      (should-not workbench-repos--fetch-in-progress))))

(ert-deftest repos/fetch-does-not-recurse-through-synchronous-failures ()
  (let ((workbench-repos--statuses (make-list 1000 '(:name "a" :path "/a")))
        (workbench-repos--stale-reason nil)
        (workbench-repos--next-start 0)
        (workbench-repos--fetch-in-progress nil)
        (attempts 0)
        (workbench-repos-network-interval 0)
        (refreshes 0))
    (cl-letf (((symbol-function 'workbench-repos--fetch-one)
               ;; Break each run of failures before the third would stop the queue.
               (lambda (_repo complete) (cl-incf attempts)
                 (funcall complete (zerop (% attempts 3)))))
              ((symbol-function 'workbench-repos--async-status-refresh)
               (lambda (_paths done) (cl-incf refreshes)
                 (funcall done workbench-repos--statuses))))
      (workbench-repos-fetch-all)
      (should (= attempts 1000))
      (should (= refreshes 1))
      (should-not workbench-repos--fetch-in-progress))))

(ert-deftest repos/fetch-all-recovers-from-a-failed-launch ()
  "A failed launch counts toward completion and leaves other fetches running."
  (let ((workbench-repos--statuses '((:name "broken" :path "/broken")
                                    (:name "working" :path "/working")))
        (workbench-repos--stale-reason nil)
        (workbench-repos--next-start 0)
        (workbench-repos--fetch-in-progress nil)
        (workbench-repos-network-interval 0)
        (status 'run)
        sentinel
        refresh)
    (cl-letf (((symbol-function 'make-process)
               (lambda (&rest options)
                 (when (member "/broken" (plist-get options :command))
                   (signal 'file-error '("failed to start Git")))
                 (setq sentinel (plist-get options :sentinel))))
              ((symbol-function 'process-status) (lambda (_) status))
              ((symbol-function 'process-exit-status) (lambda (_) 0))
              ((symbol-function 'workbench-repos--async-status-refresh)
               (lambda (paths callback)
                 (should (equal paths '("/broken" "/working")))
                 (setq refresh callback))))
      (workbench-repos-fetch-all)
      (should workbench-repos--fetch-in-progress)
      (should-error (workbench-repos-fetch-all) :type 'user-error)
      (setq status 'stop)
      (funcall sentinel nil "stopped\n")
      (should-not refresh)
      (setq status 'exit)
      (funcall sentinel nil "finished\n")
      (should refresh)
      (should workbench-repos--fetch-in-progress)
      (funcall refresh nil)
      (should-not workbench-repos--fetch-in-progress))))

(ert-deftest repos/fetch-all-recovers-when-no-process-starts ()
  "A batch of failed launches can be retried."
  (let ((workbench-repos--statuses '((:name "broken" :path "/broken")))
        (workbench-repos--stale-reason nil)
        (workbench-repos--next-start 0)
        (workbench-repos--fetch-in-progress nil)
        (workbench-repos-network-interval 0)
        (refreshes 0))
    (cl-letf (((symbol-function 'make-process)
               (lambda (&rest _) (signal 'file-error '("failed to start Git"))))
              ((symbol-function 'workbench-repos--async-status-refresh)
               (lambda (_paths callback)
                 (cl-incf refreshes)
                 (funcall callback nil))))
      (dotimes (_ 2)
        (workbench-repos-fetch-all)
        (should-not workbench-repos--fetch-in-progress))
      (should (= refreshes 2)))))
;;; ── Fetch lifecycle ────────────────────────────────────────────────────────

(ert-deftest repos/cache-publishes-only-the-current-generation ()
  (let* ((workbench-repos--refresh-generation 0)
         (workbench-repos--statuses nil)
         (workbench-repos--stale-reason nil)
         (workbench-repos--scan-time nil)
         (workbench-repos-snapshot-functions nil)
         (first (workbench-repos-begin-refresh))
         (second (workbench-repos-begin-refresh)))
    (should (workbench-repos--accept-snapshot second nil 'scan '(t)))
    (should-not (workbench-repos--accept-snapshot first nil 'scan nil))
    (should-not workbench-repos--stale-reason)))

(ert-deftest repos/new-scan-survives-late-fetch-status-refresh ()
  "An older fetch cannot repopulate repositories removed by a newer scan."
  (let ((workbench-repos--statuses '((:name "old" :path "/old")))
        (workbench-repos-roots '("/new-roots"))
        (workbench-repos--stale-reason nil)
        (workbench-repos--next-start 0)
        (workbench-repos--fetch-in-progress nil)
        (workbench-repos--refresh-generation 0)
        sentinel scan-callback status-callback requests)
    (cl-letf (((symbol-function 'make-process)
               (lambda (&rest args)
                 (setq sentinel (plist-get args :sentinel))
                 'fetch-process))
              ((symbol-function 'process-status) (lambda (_) 'exit))
              ((symbol-function 'process-exit-status) (lambda (_) 0))
              ((symbol-function 'workbench-repos--redraw) #'ignore)
              ((symbol-function 'workbench-async-eval)
               (lambda (key _form callback &rest _)
                 (push key requests)
                 (pcase key
                   ('repos (setq scan-callback callback))
                   ('repos-status (setq status-callback callback))))))
      (workbench-repos-fetch-all)
      (should workbench-repos--fetch-in-progress)
      (workbench-test--scan-without-display)
      (funcall scan-callback '(t))
      (should-not workbench-repos--statuses)
      ;; The scan request came after the fetch, before its terminal event.
      (funcall sentinel 'fetch-process "finished\n")
      (should (equal (reverse requests) '(repos repos-status)))
      (funcall status-callback '((:name "old" :path "/old")))
      (should-not workbench-repos--fetch-in-progress)
      (should-not workbench-repos--statuses))))

(ert-deftest repos/new-scan-survives-already-pending-fetch-status-result ()
  "New scan results supersede an already running older status collection."
  (let ((workbench-repos--statuses '((:name "old" :path "/old")))
        (workbench-repos-roots '("/new-roots"))
        (workbench-repos--stale-reason nil)
        (workbench-repos--next-start 0)
        (workbench-repos--fetch-in-progress nil)
        (workbench-repos--refresh-generation 0)
        sentinel scan-callback status-callback)
    (cl-letf (((symbol-function 'make-process)
               (lambda (&rest args)
                 (setq sentinel (plist-get args :sentinel))
                 'fetch-process))
              ((symbol-function 'process-status) (lambda (_) 'exit))
              ((symbol-function 'process-exit-status) (lambda (_) 0))
              ((symbol-function 'workbench-repos--redraw) #'ignore)
              ((symbol-function 'workbench-async-eval)
               (lambda (key _form callback &rest _)
                 (pcase key
                   ('repos (setq scan-callback callback))
                   ('repos-status (setq status-callback callback))))))
      (workbench-repos-fetch-all)
      (funcall sentinel 'fetch-process "finished\n")
      (should status-callback)
      (workbench-test--scan-without-display)
      (funcall scan-callback '(t))
      (funcall status-callback '((:name "old" :path "/old")))
      (should-not workbench-repos--fetch-in-progress)
      (should-not workbench-repos--statuses))))

(ert-deftest repos/new-fetch-supersedes-older-scan-result ()
  "An earlier scan cannot overwrite the status published by a newer fetch."
  (let ((workbench-repos--statuses '((:name "current" :path "/current")))
        (workbench-repos-roots '("/roots"))
        (workbench-repos--stale-reason nil)
        (workbench-repos--next-start 0)
        (workbench-repos--fetch-in-progress nil)
        (workbench-repos--refresh-generation 0)
        sentinel scan-callback status-callback)
    (cl-letf (((symbol-function 'make-process)
               (lambda (&rest args)
                 (setq sentinel (plist-get args :sentinel))
                 'fetch-process))
              ((symbol-function 'process-status) (lambda (_) 'exit))
              ((symbol-function 'process-exit-status) (lambda (_) 0))
              ((symbol-function 'workbench-repos--redraw) #'ignore)
              ((symbol-function 'workbench-async-eval)
               (lambda (key _form callback &rest _)
                 (pcase key
                   ('repos (setq scan-callback callback))
                   ('repos-status (setq status-callback callback))))))
      (workbench-test--scan-without-display)
      (workbench-repos-fetch-all)
      (funcall sentinel 'fetch-process "finished\n")
      (funcall status-callback '((:name "updated" :path "/current")))
      (funcall scan-callback '(t (:name "stale" :path "/stale")))
      (should-not workbench-repos--fetch-in-progress)
      (should (equal workbench-repos--statuses
                     '((:name "updated" :path "/current")))))))

(ert-deftest repos/no-op-fetch-keeps-pending-scan-valid ()
  "Fetching an empty cache does not supersede a scan that is still pending."
  (let ((workbench-repos--statuses nil)
        (workbench-repos-roots '("/roots"))
        (workbench-repos--stale-reason nil)
        (workbench-repos--next-start 0)
        (workbench-repos--fetch-in-progress nil)
        (workbench-repos--refresh-generation 0)
        scan-callback)
    (cl-letf (((symbol-function 'workbench-repos--redraw) #'ignore)
              ((symbol-function 'workbench-async-eval)
               (lambda (_key _form callback &rest _)
                 (setq scan-callback callback))))
      (workbench-test--scan-without-display)
      (workbench-repos-fetch-all)
      (funcall scan-callback '(t (:name "new" :path "/new")))
      (should-not workbench-repos--fetch-in-progress)
      (should (equal workbench-repos--statuses '((:name "new" :path "/new")))))))

(ert-deftest repos/fetch-recovers-from-all-launch-failures ()
  "Failed process creation still reaches status refresh and releases the guard."
  (let ((workbench-repos--statuses '((:name "a" :path "/a")
                                     (:name "b" :path "/b")))
        (workbench-repos--stale-reason nil)
        (workbench-repos--next-start 0)
        (workbench-repos--fetch-in-progress nil)
        (workbench-repos-network-interval 0)
        refresh-paths refresh-callback)
    (cl-letf (((symbol-function 'make-process)
               (lambda (&rest _) (error "Cannot launch git")))
              ((symbol-function 'workbench-repos--async-status-refresh)
               (lambda (paths callback)
                 (setq refresh-paths paths refresh-callback callback))))
      (workbench-repos-fetch-all)
      (should (equal refresh-paths '("/a" "/b")))
      (should workbench-repos--fetch-in-progress)
      (funcall refresh-callback nil)
      (should-not workbench-repos--fetch-in-progress))))

(ert-deftest repos/fetch-recovers-from-one-launch-failure ()
  "One failed launch does not prevent another fetch completing normally."
  (let ((workbench-repos--statuses '((:name "a" :path "/a")
                                     (:name "b" :path "/b")))
        (workbench-repos--stale-reason nil)
        (workbench-repos--next-start 0)
        (workbench-repos--fetch-in-progress nil)
        (workbench-repos-network-interval 0)
        sentinel refresh-callback messages)
    (cl-letf (((symbol-function 'make-process)
               (lambda (&rest args)
                 (if sentinel
                     (error "Cannot launch git")
                   (setq sentinel (plist-get args :sentinel))
                   'fetch-a)))
              ((symbol-function 'process-status) (lambda (_) 'exit))
              ((symbol-function 'process-exit-status) (lambda (_) 0))
              ((symbol-function 'workbench-repos--async-status-refresh)
               (lambda (_paths callback) (setq refresh-callback callback)))
              ((symbol-function 'message)
               (lambda (format &rest args)
                 (push (apply #'format format args) messages))))
      (workbench-repos-fetch-all)
      (should-not refresh-callback)
      (should workbench-repos--fetch-in-progress)
      (funcall sentinel 'fetch-a "finished\n")
      (should refresh-callback)
      (funcall refresh-callback workbench-repos--statuses)
      (should-not workbench-repos--fetch-in-progress)
      (should (member "Repos: fetched 1 (1 failed)" messages)))))

(ert-deftest repos/fetch-counts-only-one-terminal-event-per-repo ()
  "Stop/continue and duplicate events cannot finish the operation early."
  (let ((workbench-repos--statuses '((:name "a" :path "/a")
                                     (:name "b" :path "/b")))
        (workbench-repos--stale-reason nil)
        (workbench-repos--next-start 0)
        (workbench-repos--fetch-in-progress nil)
        (workbench-repos-network-interval 0)
        (workbench-repos-fetch-concurrency 2)
        (status 'stop)
        (exit-code 0)
        (refreshes 0)
        sentinels refresh-paths refresh-callback messages)
    (cl-letf (((symbol-function 'make-process)
               (lambda (&rest args)
                 (push (plist-get args :sentinel) sentinels)
                 'fetch-process))
              ((symbol-function 'process-status) (lambda (_) status))
              ((symbol-function 'process-exit-status) (lambda (_) exit-code))
              ((symbol-function 'workbench-repos--async-status-refresh)
               (lambda (paths callback)
                 (cl-incf refreshes)
                 (setq refresh-paths paths refresh-callback callback)))
              ((symbol-function 'message)
               (lambda (format &rest args)
                 (push (apply #'format format args) messages))))
      (workbench-repos-fetch-all)
      (funcall (car sentinels) 'fetch-process "stopped\n")
      (setq status 'run)
      (funcall (car sentinels) 'fetch-process "continued\n")
      (should (= refreshes 0))
      (setq status 'exit)
      ;; Status/exit code is authoritative, even if event text is unusual.
      (funcall (car sentinels) 'fetch-process "completed\n")
      (funcall (car sentinels) 'fetch-process "completed again\n")
      (should (= refreshes 0))
      ;; A separate refresh may replace the view while fetches are running.
      (setq workbench-repos--statuses '((:name "other" :path "/other"))
            exit-code 1)
      (funcall (cadr sentinels) 'fetch-process "failed\n")
      (should (= refreshes 1))
      (should (equal refresh-paths '("/a" "/b")))
      (funcall refresh-callback workbench-repos--statuses)
      (should-not workbench-repos--fetch-in-progress)
      (should (member "Repos: fetched 1 (1 failed)" messages)))))

(ert-deftest repos/fetch-releases-guard-after-refresh-launch-error ()
  "Status refresh launch failure cannot strand the operation."
  (let ((workbench-repos--statuses '((:name "a" :path "/a")))
        (workbench-repos--stale-reason nil)
        (workbench-repos--next-start 0)
        (workbench-repos--fetch-in-progress nil)
        sentinel)
    (cl-letf (((symbol-function 'make-process)
               (lambda (&rest args)
                 (setq sentinel (plist-get args :sentinel)) 'fetch-a))
              ((symbol-function 'process-status) (lambda (_) 'exit))
              ((symbol-function 'process-exit-status) (lambda (_) 0))
              ((symbol-function 'workbench-repos--async-status-refresh)
               (lambda (&rest _) (error "Cannot launch refresh"))))
      (workbench-repos-fetch-all)
      (ignore-errors (funcall sentinel 'fetch-a "finished\n"))
      (should-not workbench-repos--fetch-in-progress))))

(ert-deftest repos/fetch-releases-guard-after-redraw-error ()
  "A failed redraw after status delivery cannot strand the operation."
  (with-temp-buffer
    (let ((workbench-repos--buffer-name (buffer-name))
          (workbench-repos--statuses '((:name "a" :path "/a")))
          (workbench-repos--stale-reason nil)
          (workbench-repos--next-start 0)
          (workbench-repos--fetch-in-progress nil)
          sentinel refresh-callback attempted)
      (cl-letf (((symbol-function 'make-process)
                 (lambda (&rest args)
                   (setq sentinel (plist-get args :sentinel)) 'fetch-a))
                ((symbol-function 'process-status) (lambda (_) 'signal))
                ((symbol-function 'process-exit-status) (lambda (_) 9))
                ((symbol-function 'workbench-repos--async-status-refresh)
                 (lambda (_paths callback) (setq refresh-callback callback)))
                ((symbol-function 'workbench-repos--redraw)
                 (lambda () (setq attempted t) (error "Cannot render"))))
        (workbench-repos-fetch-all)
        (funcall sentinel 'fetch-a "killed\n")
        (ignore-errors (funcall refresh-callback '((:name "updated" :path "/a"))))
        (should attempted)
        (should-not workbench-repos--fetch-in-progress)
        (should (equal (plist-get (car workbench-repos--statuses) :name) "updated"))))))

(ert-deftest repos/hidden-untracked-files-still-make-a-checkout-dirty ()
  (workbench-test-with-temp-dir root
    (should (zerop (call-process "git" nil nil nil "init" "--quiet" root)))
    (should (zerop (call-process "git" nil nil nil "-C" root
                                "config" "status.showUntrackedFiles" "no")))
    (with-temp-file (expand-file-name "draft.txt" root) (insert "draft"))
    (should (eq 'dirty (plist-get (workbench-repos--working-state root) :state)))))

(ert-deftest repos/diverged-branches-are-ineligible-for-fast-forward ()
  (should-not (workbench-repos--pullable '((:state clean :ahead 1 :behind 2)))))

(ert-deftest repos/status-failure-is-never-clean ()
  (workbench-test-with-temp-dir dir
    (let ((status (workbench-repos--repo-status dir)))
      (should (eq (plist-get status :state) 'unknown))
      (should-not (workbench-repos--filter 'clean (list status)))
      (should-not (workbench-repos--pullable (list (plist-put status :behind 1)))))))

(ert-deftest repos/only-successful-pulls-publish-the-changed-checkout ()
  (let* ((workbench-repos--statuses
          '((:name "a" :path "/a" :state clean :behind 1 :ahead 0 :upstream "origin/main")
            (:name "b" :path "/b" :state clean :behind 1 :ahead 0 :upstream "origin/main")))
         changed
         (workbench-repos-network-interval 0)
         (workbench-repos--next-start 0)
         (workbench-repos-after-pull-hook (list (lambda (path) (push path changed)))))
    (cl-letf (((symbol-function 'workbench-repos--path-at-point) (lambda () "/a"))
              ((symbol-function 'workbench-repos--pull-refusal) #'ignore)
              ((symbol-function 'workbench-repos--git-job)
               (lambda (_kind row done) (funcall done (equal "/a" (plist-get row :path)))))
              ((symbol-function 'workbench-repos--async-status-refresh)
               (lambda (_paths done) (funcall done workbench-repos--statuses))))
      (workbench-repos-pull-selected)
      (should (equal changed '("/a")))
      (workbench-repos-pull-all)
      (should (equal changed '("/a" "/a"))))))

(ert-deftest repos/real-status-and-quiet-fetch ()
  "Compare the shared status with a real local upstream, stash and rename."
  (workbench-test-with-temp-dir root
    (let* ((remote (expand-file-name "remote" root))
           (local (expand-file-name "local" root))
           (process-environment (copy-sequence process-environment)))
      (setenv "GIT_CONFIG_GLOBAL" "/dev/null")
      (setenv "GIT_CONFIG_SYSTEM" "/dev/null")
      (cl-flet ((git (dir &rest args)
                  (should (eq 0 (apply #'call-process "git" nil nil nil "-C" dir
                                       "-c" "user.name=Test" "-c" "user.email=test@example.invalid"
                                       args)))))
        (git root "init" "-q" "-b" "main" remote)
        (with-temp-file (expand-file-name "one" remote) (insert "file\n"))
        (git remote "add" "one")
        (git remote "commit" "-qm" "Initial | commit")
        (git root "clone" "-q" remote local)
        (git remote "commit" "-qm" "next" "--allow-empty")
        (should (workbench-test--fetch-checkout local))
        ;; Both branches track the same remote commit and have identical
        ;; clean, behind states.  A stale selection must not advance the other.
        (let ((workbench-repos--statuses (list (workbench-repos--repo-status local))))
          (git local "checkout" "-qb" "alternate")
          (git local "branch" "--set-upstream-to=origin/main")
          (cl-letf (((symbol-function 'workbench-repos--path-at-point) (lambda () local))
                    ((symbol-function 'workbench-repos--async-status-refresh)
                     (lambda (_paths done) (funcall done workbench-repos--statuses))))
            (should-error (workbench-repos-pull-selected) :type 'user-error)
            (workbench-repos-pull-all)
            (should (equal (workbench-shell local "git" "log" "-1" "--format=%s")
                           "Initial | commit"))))
        (git local "checkout" "-q" "main")
        (git local "mv" "one" "two")
        (git local "stash" "push" "-q")
        (git local "mv" "one" "another name")
        (with-temp-file (expand-file-name "extra\nline" local) (insert "more"))
        (let ((status (workbench-repos--repo-status local)))
          (should (equal (plist-get status :branch) "main"))
          (should (= 1 (plist-get status :behind)))
          (should (= 1 (plist-get status :stash)))
          (should (= 1 (plist-get status :untracked)))
          (should (= 1 (plist-get status :modified)))
          (should (= 2 (plist-get status :dirty)))
          (should (equal (plist-get status :last-msg) "Initial | commit")))
        ;; A clean cached row can become dirty before the user presses p.
        (should (string-match-p "dirty" (workbench-repos--pull-refusal local nil)))
        (should (equal (workbench-shell local "git" "log" "-1" "--format=%s")
                       "Initial | commit"))))))

(ert-deftest repos/fetch-timeout-releases-guard-once ()
  (let ((workbench-repos--statuses '((:name "slow" :path "/slow")))
        (workbench-repos--stale-reason nil)
        (workbench-repos--next-start 0)
        (workbench-repos--fetch-in-progress nil)
        (refreshes 0) timeout sentinel deleted)
    (cl-letf (((symbol-function 'make-process)
               (lambda (&rest options)
                 (setq sentinel (plist-get options :sentinel))
                 'slow))
              ((symbol-function 'run-at-time)
               (lambda (_delay _repeat callback &rest args)
                 (setq timeout (lambda () (apply callback args)))))
              ((symbol-function 'process-live-p) (lambda (_) t))
              ((symbol-function 'delete-process)
               (lambda (proc)
                 (setq deleted proc)
                 (funcall sentinel proc "killed")))
              ((symbol-function 'process-status) (lambda (_) 'signal))
              ((symbol-function 'workbench-repos--async-status-refresh)
               (lambda (_paths callback)
                 (cl-incf refreshes)
                 (funcall callback nil))))
      (workbench-repos-fetch-all)
      (should timeout)
      (funcall timeout)
      (should (eq deleted 'slow))
      (funcall sentinel 'slow "killed")
      (should (= 1 refreshes))
      (should-not workbench-repos--fetch-in-progress))))

(provide 'test-repos)
;;; test-repos.el ends here
