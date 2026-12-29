;;; test-project-links.el --- Pinned projects and Feature evidence -*- lexical-binding: t; -*-

(require 'test-helper)
(require 'org)
(provide 'org-roam)
(unless (fboundp 'org-roam-db-sync) (defun org-roam-db-sync () nil))
(defvar org-roam-directory nil)
(defvar org-roam-db-location nil)
(dolist (name '("tools/terminals" "tools/editor-context" "tools/jira"
                "tools/canvas-draw" "workflows/ai" "workflows/ai-context"
                "workflows/project-links" "workflows/repos" "workflows/coding"
                "workflows/org" "workflows/links-resume" "workflows/links-feature" "workflows/command-centre"))
  (workbench-test-load-module (concat "modules/" name)))

(ert-deftest project-links/settings-and-lazy-consumers-load-independently ()
  (workbench-test-fresh-emacs
   '(progn
      (workbench-test-load-module "modules/workflows/project-links")
      (should (boundp 'workbench-resume-projects))
      (should (boundp 'workbench-feature-links))
      (should-not (fboundp 'workbench/resume))
      (should-not (fboundp 'workbench/feature-links))))
  (workbench-test-fresh-emacs
   '(progn
      (workbench-test-load-module "modules/workflows/links-resume")
      (should (boundp 'workbench-resume-projects))
      (should-not (featurep 'workbench-links-feature))))
  (workbench-test-fresh-emacs
   '(progn
      (workbench-test-load-module "modules/workflows/links-feature")
      (should (boundp 'workbench-feature-links))
      (should-not (featurep 'workbench-links-resume)))))

(defmacro wb-links-in-project (&rest body)
  (declare (indent 0))
  `(workbench-test-with-temp-dir base
     (let* ((workbench/profile "personal")
            (root (expand-file-name "studio/atlas" base))
            (other (expand-file-name "tools/atlas" base))
            (workbench-resume-projects (list root other))
            (workbench--workspace-directories (make-hash-table :test #'equal))
            (workbench-test--current-workspace "renamed")
            (workbench-repos--statuses nil)
            (workbench-repos--scan-time nil)
            (workbench-repos--stale-reason nil)
            (workbench-feature-links nil)
            (workbench-context-exclude-regexp nil)
            (process-environment (copy-sequence process-environment)))
       (setenv "XDG_STATE_HOME" base)
       (dolist (dir (list root other))
         (make-directory (expand-file-name ".git" dir) t)
         (make-directory (expand-file-name "design_decisions" dir) t)
         (with-temp-file (expand-file-name "code.el" dir)
           (insert ";;; code.el\n(defun demo () 1)\n")))
       (puthash "renamed" (file-name-as-directory root) workbench--workspace-directories)
       ,@body)))

(defmacro wb-links-in-pace (&rest body)
  (declare (indent 0))
  `(wb-links-in-project
     (let* ((workbench/profile "work")
            (workbench-jira-project "WB") (workbench-jira-team-id "t")
            (workbench/command-centre-view 'delivery)
            (workbench-feature-links
             (list (list :team "t" :key "WB-1" :root root :scan-decisions t
                         :links '((source "code.el" 2 "Compute" "demo")
                                  (test "test.el" 1 "Check the result")))))
            (key '("a" . "WB-1")))
       (with-temp-buffer
         (setq-local major-mode 'workbench-cc-mode
                     workbench-delivery--page 'overview
                     workbench-delivery--selected "a"
                     workbench-delivery--target nil
                     workbench-delivery--model
                     (copy-tree '(:rows ((:id "a" :flow (:name "Example") :feature-keys ("WB-1")
                                         :tickets ((:key "WB-3" :parent "WB-1") (:key "WB-9"))
                                         :feature-objects ((:key "WB-1" :summary "Example Feature"
                                                            :complete t :doing ((:key "WB-3" :summary "Example")))))))))
         ,@body))))

(ert-deftest links/explicit-profile-and-roots ()
  (wb-links-in-project
    (let ((workbench-resume-projects nil))
      (should-not (plist-get (workbench-links--resume) :rows)))
    (should-error (workbench-links--mappings "WB-1") :type 'user-error)
    (let ((workbench/profile "work"))
      (should-error (workbench/resume) :type 'user-error)
      (should-error (workbench-links--state-file) :type 'user-error)
      (should-error (workbench/remember-project "next") :type 'user-error))))

(ert-deftest links/same-basename-and-distinct-git-state ()
  (wb-links-in-project
    (setq workbench-repos--statuses
          (list (list :path other :branch "b" :state 'dirty :untracked 2)
                (list :path root :branch "a" :state 'clean :compared t :ahead 1)))
    (let ((rows (plist-get (workbench-links--resume) :rows)))
      (should (equal (mapcar (lambda (row) (plist-get row :id)) rows) (list root other)))
      (should-not (equal (plist-get (car rows) :name) (plist-get (cadr rows) :name)))
      (should (string-match-p "1 ahead" (plist-get (car rows) :right)))
      (should (string-match-p "2 untracked" (plist-get (cadr rows) :right))))))

(ert-deftest links/missing-unknown-and-failed-scans ()
  (wb-links-in-project
    (let ((workbench-repos--stale-reason 'scan)
          (workbench-resume-projects (list (expand-file-name "gone" base) root)))
      (let* ((model (workbench-links--resume)) (rows (plist-get model :rows)))
        (should (string-match-p "Scan failed" (plist-get model :caption)))
        (should (equal "Checkout missing" (plist-get (car rows) :tag)))
        (should (equal "Git unavailable" (plist-get (cadr rows) :right)))
        (should-not (string-match-p "Clean" (workbench-links--git-label '(:state unknown))))))))

(ert-deftest links/upstream-must-be-known ()
  (should-not (string-match-p "ahead" (workbench-links--git-label '(:state clean :ahead 9))))
  (should (string-match-p "No comparison" (workbench-links--git-label '(:state dirty :untracked 1))))
  (should (string-match-p "3 behind" (workbench-links--git-label '(:state clean :compared t :behind 3)))))

(ert-deftest links/reject-unsafe-links-and-checkout-escapes ()
  (wb-links-in-project
    (should-not (workbench-links--root "/ssh:example.invalid:/remote"))
    (should-not (workbench-links--root "~/"))
    (should-not (workbench-links--root "/"))
    (make-symbolic-link (expand-file-name "code.el" other) (expand-file-name "link.el" root))
    (make-directory (expand-file-name "nested/.git" root) t)
    (dolist (name '("nested/code.el" ".env" "secret.json" "id_rsa" "config.pem" "omit.el"))
      (with-temp-file (expand-file-name name root) (insert "ignored")))
    (let ((workbench-context-exclude-regexp "omit"))
      (dolist (name (list "nested/code.el" ".env" "secret.json" "id_rsa" "config.pem"
                          "omit.el" "link.el" "/etc/hosts" "../atlas/code.el" "code.el\n"
                          "/ssh:example.invalid:/remote"))
        (should-not (workbench-links--file root name))))
    (should (workbench-links--file root "code.el"))))

(ert-deftest links/link-replaced-after-selection ()
  (wb-links-in-project
    (let ((item (list :file "code.el" :root root :line 2)))
      (delete-file (expand-file-name "code.el" root))
      (make-symbolic-link (expand-file-name "code.el" other) (expand-file-name "code.el" root))
      (cl-letf (((symbol-function 'workbench/open-project-workspace)
                 (lambda (&rest _) (ert-fail "Should not leave the view"))))
        (should-error (workbench-links--open item) :type 'user-error)))))

(ert-deftest links/save-only-intent-and-count-unsaved ()
  (wb-links-in-project
    (with-temp-buffer
      (setq buffer-file-name (expand-file-name "code.el" root))
      (insert "unsaved buffer text never copied\nline 2")
      (workbench/remember-project "Check the branch on Monday")
      (let* ((path (workbench-links--state-file))
             (stop (car (workbench-links--read-stops path)))
             (row (car (plist-get (workbench-links--resume) :rows))))
        (should (equal (file-modes path) #o600))
        (should (= (plist-get stop :line) 2))
        (should (equal (plist-get stop :file) "code.el"))
        (should-not (string-match-p "never copied" (workbench-state-read-bytes path)))
        (should (= 1 (plist-get row :live)))
        (should (buffer-modified-p)))
      (set-buffer-modified-p nil))
    (let ((row (car (plist-get (workbench-links--resume) :rows))))
      (should (= 0 (plist-get row :live)))
      (should (equal (plist-get row :heading) "Check the branch on Monday")))))

(ert-deftest links/matching-timestamps-still-resume-the-latest-save ()
  (wb-links-in-project
    (dolist (dir (list root other))
      (workbench-links--save-stop dir (list :root dir :file "code.el" :line 1 :saved 888 :next "Test")))
    (should (equal (plist-get (car (plist-get (workbench-links--resume) :rows)) :root) other))
    (workbench-links--save-stop other nil)
    (should (equal (plist-get (car (plist-get (workbench-links--resume) :rows)) :root) root))
    (let ((workbench-resume-projects (list other)))
      (should-not (plist-get (car (plist-get (workbench-links--resume) :rows)) :saved)))))

(ert-deftest links/stop-write-failure-and-unknown-schema-are-nondestructive ()
  (wb-links-in-project
    (let ((path (workbench-links--state-file)))
      (workbench-links--save-stop root (list :root root :file "code.el" :line 1 :saved 999 :next "First"))
      (cl-letf (((symbol-function 'rename-file) (lambda (&rest _) (signal 'file-error '("Failure")))))
        (should-error (workbench-links--save-stop root nil) :type 'file-error))
      (should (equal (plist-get (car (workbench-links--read-stops path)) :next) "First"))
      (with-temp-file path (insert "{\"profile\":\"work\",\"version\":2}"))
      (should-error (workbench-links--save-stop root nil) :type 'user-error)
      (should (string-match-p "work" (workbench-state-read-bytes path))))))

(ert-deftest links/ambiguous-and-invalid-stops-do-not-get-overwritten ()
  (wb-links-in-project
    (let* ((path (workbench-links--state-file))
           (entry (list :root root :file "code.el" :line 1 :saved 1 :next "First")))
      (dolist (rows (list (vector entry entry)
                          (vector (plist-put (copy-sequence entry) :file "../code.el"))
                          (vector (plist-put (copy-sequence entry) :saved 253402300800))))
        (let ((bytes (encode-coding-string
                      (json-serialize (list :version 1 :profile "personal" :stops rows))
                      'utf-8-unix)))
          (workbench-state-write-bytes path bytes)
          (should-error (workbench-links--resume) :type 'user-error)
          (should-error (workbench-links--save-stop root entry) :type 'user-error)
          (should (equal bytes (workbench-state-read-bytes path))))))))

(ert-deftest links/resuming-a-narrowed-editor-preserves-point-and-restriction ()
  (wb-links-in-project
    (save-window-excursion
      (let ((buffer (find-file-noselect (expand-file-name "code.el" root))))
        (unwind-protect
            (progn
              (with-current-buffer buffer
                (narrow-to-region 2 9)
                (goto-char 6))
              (cl-letf (((symbol-function 'workbench/open-project-workspace) #'ignore)
                        ((symbol-function 'workbench--select-main-window) #'ignore))
                (workbench-links--open (list :root root :file "code.el" :line 2)))
              (should (eq (current-buffer) buffer))
              (should (equal (list (point-min) (point) (point-max)) '(2 6 9))))
          (kill-buffer buffer))))))

(ert-deftest links/stop-rejects-another-project-and-multiline-notes ()
  (wb-links-in-project
    (with-temp-buffer
      (setq buffer-file-name (expand-file-name "code.el" other))
      (should-error (workbench/remember-project "Outside") :type 'user-error)
      (setq buffer-file-name (expand-file-name "code.el" root))
      (should-error (workbench/remember-project "a\nb") :type 'user-error)
      (should-error (workbench/remember-project "") :type 'user-error)
      (should-not (file-exists-p (workbench-links--state-file))))))

(ert-deftest links/pace-workflow-and-child-select-only-a-known-parent ()
  (wb-links-in-pace
    (should (equal (workbench-links--selected-feature) key))
    (setq workbench-delivery--target '("a" . "WB-3"))
    (should (equal (workbench-links--selected-feature) key))
    (setq workbench-delivery--target '("a" . "WB-9"))
    (should-error (workbench-links--selected-feature) :type 'user-error)))

(ert-deftest links/pace-empty-and-multiple-features ()
  (wb-links-in-pace
    (let ((row (workbench-delivery--row)))
      (setf (plist-get row :feature-keys) nil)
      (should-error (workbench-links--selected-feature) :type 'user-error)
      (should-error (workbench-links--feature key) :type 'user-error)
      (setf (plist-get row :feature-keys) '("WB-1" "WB-2"))
      (cl-letf (((symbol-function 'completing-read) (lambda (&rest _) "WB-2")))
        (should (equal (workbench-links--selected-feature) '("a" . "WB-2")))))))

(ert-deftest links/other-teams-and-projects-are-out-of-scope ()
  (wb-links-in-pace
    (let ((workbench-jira-team-id "other"))
      (should-not (workbench-links--mappings "WB-1")))
    (let ((workbench-jira-project "Z"))
      (should-not (workbench-links--mappings "WB-1")))
    (should-not (workbench-links--mappings "WB-10"))
    (should (= 1 (length (workbench-links--mappings "WB-1"))))))

(ert-deftest links/decision-candidates-have-exact-keys-and-separate-counts ()
  (wb-links-in-pace
    (dolist (pair '(("a.md" . "WB-1 Key decision") ("b.md" . "WB-10 Unrelated")
                    ("c.md" . "AWB-1 Unrelated") ("d.md" . "WB-1A Unrelated")
                    ("README.md" . "WB-1 Index")))
      (with-temp-file (expand-file-name (concat "design_decisions/" (car pair)) root)
        (insert "# " (cdr pair))))
    (let* ((model (workbench-links--feature key)) (rows (plist-get model :rows)))
      (should (= 3 (length rows)))
      (should (equal '("Mapped" "Unavailable" "Possible match")
                     (mapcar (lambda (r) (plist-get r :tag)) rows)))
      (should (equal '(1 0 0) (mapcar #'car (plist-get model :stats)))))
    (with-temp-file (expand-file-name "test.el" root) (insert "test"))
    (let ((rows (plist-get (workbench-links--feature key) :rows)))
      (should (equal "Not run" (plist-get (cadr rows) :tag))))))

(ert-deftest links/decision-scans-are-optional-and-bounded ()
  (wb-links-in-pace
    (dotimes (i 27)
      (with-temp-file (expand-file-name (format "design_decisions/%02d.md" i) root)
        (insert "# Example decision\n")))
    (let ((n 0))
      (cl-letf (((symbol-function 'workbench-org--adr-title)
                 (lambda (_file) (cl-incf n) "Example decision")))
        (should (string-match-p "24" (plist-get (workbench-links--feature key) :notice)))
        (should (= n 24))
        (setf (plist-get (car workbench-feature-links) :scan-decisions) nil)
        (workbench-links--feature key)
        (should (= n 24))))))

(ert-deftest links/partial-feature-data-is-labelled ()
  (wb-links-in-pace
    (let ((feature (car (plist-get (workbench-delivery--row) :feature-objects))))
      (setf (plist-get feature :complete) nil)
      (let ((model (workbench-links--feature key)))
        (should-not (plist-get model :focus))
        (should (string-match-p "incomplete" (plist-get model :caption)))))))

(ert-deftest links/feature-multiple-same-name-checkouts ()
  (wb-links-in-pace
    (let ((second (copy-tree (car workbench-feature-links))))
      (setf (plist-get second :root) other)
      (push second workbench-feature-links)
      (let* ((model (workbench-links--feature key)) (rows (plist-get model :rows)))
        (should (equal '(2 0 0) (mapcar #'car (plist-get model :stats))))
        (should (string-match-p "tools/atlas/code.el" (plist-get (car rows) :left)))
        (should (string-match-p "studio/atlas/code.el" (plist-get (nth 2 rows) :left)))))))

(ert-deftest links/feature-uses-last-known-warning-on-failed-refresh ()
  (wb-links-in-pace
    (setf (plist-get workbench-delivery--model :partial) t
          (plist-get workbench-delivery--model :freshness) "Refresh failed")
    (let ((model (workbench-links--feature key)))
      (should (equal "Refresh failed" (plist-get model :warning)))
      (should (string-prefix-p "Last known" (plist-get model :focus))))
    (setf (plist-get (workbench-delivery--row) :feature-objects) nil)
    (let ((model (workbench-links--feature key)))
      (should (string-match-p "unavailable" (plist-get model :caption)))
      (should-not (plist-get model :focus)))))

(ert-deftest links/redraw-and-selection-dont-collect ()
  (wb-links-in-pace
    (let ((model (workbench-links--feature key)))
      (with-temp-buffer
        (workbench-links-mode)
        (setq workbench-links--data model)
        (cl-letf (((symbol-function 'workbench-shell) (lambda (&rest _) (ert-fail "Unexpected command")))
                  ((symbol-function 'workbench-async-run) (lambda (&rest _) (ert-fail "Unexpected worker")))
                  ((symbol-function 'workbench-links--file) (lambda (&rest _) (ert-fail "Unexpected read")))
                  ((symbol-function 'workbench-links--width) (lambda () 43)))
          (workbench-links--render)
          (workbench-links--goto (car (cadr workbench-links--positions)))
          (let ((focus (workbench-links--id)))
            (workbench-links--render)
            (should (equal focus (workbench-links--id)))
            (should (string-match-p "WB-1" (buffer-string)))
            (should (string-match-p "Unavailable" (buffer-string)))
            (should (cl-every (lambda (s) (<= (string-width s) 45))
                              (split-string (buffer-string) "\n")))))))))

(ert-deftest links/models-do-not-launch-processes-or-share ()
  (wb-links-in-pace
    (let ((workbench-context--share nil))
      (cl-letf (((symbol-function 'call-process) (lambda (&rest _) (ert-fail "Unexpected process")))
                ((symbol-function 'make-process) (lambda (&rest _) (ert-fail "Unexpected process")))
                ((symbol-function 'workbench-cc-refresh) (lambda () (ert-fail "Unexpected Jira"))))
        (workbench-links--feature key)
        (let ((workbench/profile "personal")) (workbench-links--resume))
        (should-not workbench-context--share)))))

(ert-deftest links/visible-home-adopts-a-late-local-scan-without-another-worker ()
  (wb-links-in-project
    (save-window-excursion
      (with-temp-buffer
        (switch-to-buffer (current-buffer))
        (workbench-links-mode)
        (let ((workbench-repos--refresh-generation 2)
              (workbench-repos-snapshot-functions '(workbench-links--after-repos)))
          (cl-letf (((symbol-function '+workspace-current) (lambda () 'home))
                    ((symbol-function 'workbench-async-eval)
                     (lambda (&rest _) (ert-fail "Duplicate scan"))))
            (setq workbench-links--rebuild #'workbench-links--resume
                  workbench-links--frame (selected-frame)
                  workbench-links--workspace 'home)
            (workbench-links-refresh)
            (workbench-links--goto other)
            (should (string-search "No local scan" (buffer-string)))
            (should (string-search "PINNED PROJECTS" (buffer-string)))
            (workbench-repos--accept-snapshot
             2 nil 'scan (list t (list :path root :branch "demo" :state 'dirty :modified 2)))
            (should (string-search "2 changed" (buffer-string)))
            (should (equal (workbench-links--id) other))
            (workbench-repos--accept-snapshot 1 nil 'scan nil)
            (should-not (string-search "Scan failed" (buffer-string)))))))))

(ert-deftest links/hidden-changes-apply-once-and-only-in-the-owning-view ()
  (save-window-excursion
    (with-temp-buffer
      (workbench-links-mode)
      (let* ((count 0)
             (owner 'other)
             (rebuild (lambda () (cl-incf count) '(:rows nil))))
        (setq workbench-links--frame (selected-frame)
              workbench-links--workspace 'mine
              workbench-links--rebuild rebuild)
        (cl-letf (((symbol-function '+workspace-current) (lambda () owner))
                  ((symbol-function 'workbench-links--render) #'ignore))
          (workbench-links-update-visible rebuild)
          (workbench-links-update-visible rebuild)
          (should workbench-links--pending)
          (switch-to-buffer (current-buffer))
          (workbench-links--refresh-pending (selected-window))
          (should (zerop count))
          (setq owner 'mine)
          (workbench-links--refresh-pending)
          (workbench-links--refresh-pending (selected-window))
          (should (= count 1))
          (should-not workbench-links--pending)
          (cl-letf (((symbol-function 'workbench-links--render)
                     (lambda () (error "Temporary display error"))))
            (workbench-links-update-visible rebuild))
          (should (string-match-p "r retry" (workbench-links--strip)))
          (workbench-links--refresh-pending)
          (should (= count 2))
          (workbench-links-refresh)
          (should-not workbench-links--pending))))))

(ert-deftest links/cannot-forget-a-concurrently-updated-stop ()
  (wb-links-in-project
    (let* ((first (list :root root :file "code.el" :line 1 :saved 1000 :next "First"))
           (later (plist-put (copy-sequence first) :next "Newer")))
      (workbench-links--save-stop root first)
      (workbench-links--save-stop root later)
      (should-error (workbench-links--save-stop root nil first) :type 'user-error)
      (should (equal later (car (workbench-links--read-stops (workbench-links--state-file))))))))

(ert-deftest links/directory-overrides-cannot-select-projects-teams-or-profiles ()
  (wb-links-in-project
    (with-temp-buffer
      (setq-local workbench-resume-projects (list "/tmp/untrusted"))
      (should (equal (list root other) (workbench-links--projects)))
      (setq-local workbench/profile "work")
      (should-error (workbench-links--mappings "WB-1") :type 'user-error)))
  (wb-links-in-pace
    (setq-local workbench-feature-links '((:team "t" :key "WB-1" :root "/tmp/untrusted")))
    (should (equal root (plist-get (car (workbench-links--mappings "WB-1")) :root)))
    (setq-local workbench-jira-team-id "different")
    (should-not (workbench-links--mappings "WB-1"))))

(ert-deftest links/feature-command-revalidates-owner-before-a-later-visit ()
  (wb-links-in-pace
    (let (rebuild)
      (cl-letf (((symbol-function 'workbench-links-show)
                 (lambda (_name _data reader) (setq rebuild reader))))
        (workbench/feature-links)
        (should (equal key (plist-get (funcall rebuild) :owner)))
        (setf (plist-get (workbench-delivery--row) :feature-keys) '("WB-2"))
        (should-error (funcall rebuild) :type 'user-error)
        (setq major-mode 'fundamental-mode)
        (should-error (funcall rebuild) :type 'user-error)))))

;;; test-project-links.el ends here
