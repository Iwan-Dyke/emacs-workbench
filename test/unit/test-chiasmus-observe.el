;;; test-chiasmus-observe.el --- Scoped single-action evidence -*- lexical-binding: t; -*-

(require 'test-helper)
(workbench-test-load-module "modules/workflows/chiasmus-observe")

(defun workbench-test-observation-graph (root)
  (let* ((files ["report.el" "formats.el"])
         (hashes (seq-map (lambda (name)
                            (with-temp-buffer
                              (insert-file-contents-literally (expand-file-name name root))
                              (secure-hash 'sha256 (current-buffer))))
                          files)))
    (workbench-graph-read
     (json-serialize
      (list :kind "explore" :version 1 :languages ["elisp"] :scope files :hashes (vconcat hashes)
            :skipped 0 :ambiguous 0
            :nodes [[0 3 "wb-demo/report" "entry" 6] [0 8 "wb-demo/forward" "definition" 9]
                    [1 3 "wb-demo/table" "definition" 3] [1 4 "wb-demo/csv" "definition" 4]
                    [1 5 "wb-demo/save" "definition" 5] [1 6 "wb-demo/extra" "definition" 6]]
            :edges [[0 4]] :possible [[0 2 6 "funcall"] [0 3 6 "funcall"]])))))

(defmacro workbench-test-with-observation (&rest body)
  (declare (indent 0) (debug t))
  `(workbench-test-with-temp-dir dir
     (let* ((root (file-name-as-directory (file-truename dir)))
            (default-directory root)
            (workbench-context-exclude-regexp nil)
            (workspace (list 'observe))
            (scope (workbench-context--make-scope
                    :frame (selected-frame) :root root :checkout root
                    :profile workbench/profile :workspace workspace))
            (load-history load-history))
       (make-directory ".git")
       (unwind-protect
           (cl-letf (((symbol-function '+workspace-current) (lambda () workspace)))
             (dolist (path '("formats.el" "report.el"))
               (copy-file (expand-file-name (concat "test/fixtures/chiasmus/" path) workbench-test-root) path)
               (load (expand-file-name path) nil t t))
             (let* ((graph (workbench-test-observation-graph root))
                    (since (current-time))
                    (live (workbench-graph-observe-targets graph scope since)))
               (should (= 6 (hash-table-count live)))
               ,@body))
         (dolist (name '(wb-demo/report wb-demo/forward wb-demo/save wb-demo/csv wb-demo/table wb-demo/extra))
           (fmakunbound name))))))

(ert-deftest chiasmus-observe/dispatched-direct-and-runtime-only-calls-use-exact-identities ()
  (workbench-test-with-observation
    (dolist (compiled '(nil t))
      (when compiled (byte-compile 'wb-demo/report) (byte-compile 'wb-demo/forward))
      (let* ((a (gethash 'wb-demo/report live)) (b (gethash 'wb-demo/forward live))
             (table (gethash 'wb-demo/table live)) (csv (gethash 'wb-demo/csv live))
             (save (gethash 'wb-demo/save live)) (extra (gethash 'wb-demo/extra live))
             (seen (workbench-graph-observe-run
                    graph scope since live
                    (lambda ()
                      (should (eq (wb-demo/report) 'table))
                      (wb-demo/report)
                      (wb-demo/forward #'wb-demo/extra)
                      ;; A call through an unmapped closure is not a direct link.
                      (wb-demo/forward (lambda () (wb-demo/csv)))))))
        (should (= 2 (alist-get 'observed (workbench-graph-totals seen))))
        (should (eq (caar (workbench-graph-between seen a table)) 'observed))
        (should (eq (caar (workbench-graph-between seen a csv)) 'possible))
        (should (eq (caar (workbench-graph-between seen a save)) 'static))
        (should (eq (caar (workbench-graph-between seen b extra)) 'observed))
        (should-not (workbench-graph-between seen b csv))
        (should-not (workbench-graph-between graph b extra))
        (let ((again (workbench-graph-observe-run seen scope since live (lambda () (wb-demo/report t)))))
          (should (= 4 (alist-get 'observed (workbench-graph-totals again))))
          (should (workbench-graph-fact-static (cadar (workbench-graph-between again a save)))))
        (should-not workbench-graph-observe--active)))))

(ert-deftest chiasmus-observe/matching-ignores-other-checkouts-duplicates-aliases-and-autoloads ()
  (workbench-test-with-observation
    (maphash (lambda (symbol node)
               (should (equal (symbol-file symbol 'defun) (expand-file-name (plist-get node :file) root))))
             live)
    (let* ((load-history (cons '("/different/checkout/report.el" (defun . wb-demo/report)) load-history))
           (other (workbench-graph-observe-targets graph scope since)))
      (should (= 5 (hash-table-count other)))
      (should-not (gethash 'wb-demo/report other)))
    (cl-letf (((symbol-function 'wb-demo/csv) 'wb-demo/table)
              ((symbol-function 'wb-demo/save) '(autoload "must-not-load" nil nil nil)))
      (let* ((nodes (workbench-graph-nodes graph))
             (duplicate (copy-workbench-graph graph)))
        (setf (workbench-graph-nodes duplicate) (vconcat nodes (vector (aref nodes 2))))
        (should (equal (sort (hash-table-keys (workbench-graph-observe-targets duplicate scope since))
                             :key #'symbol-name)
                       '(wb-demo/extra wb-demo/forward wb-demo/report)))))))

(ert-deftest chiasmus-observe/quit-error-and-nesting-restore-original-functions-and-existing-advice ()
  (workbench-test-with-observation
    (let ((previous (symbol-function 'wb-demo/report)) (n 0)
          (counter nil))
      (setq counter (lambda (&rest _) (cl-incf n)))
      (advice-add 'wb-demo/table :before counter)
      (unwind-protect
          (dolist (failure '(error quit nested))
            (should
             (eq failure
                 (condition-case nil
                     (workbench-graph-observe-action
                      live scope (lambda ()
                                   (wb-demo/report)
                                   (if (eq failure 'nested)
                                       (workbench-graph-observe-action live scope #'ignore)
                                     (signal failure nil))))
                   (user-error 'nested) (quit 'quit) (error 'error))))
            (should (eq previous (symbol-function 'wb-demo/report)))
            (should (advice-member-p counter 'wb-demo/table))
            (should-not workbench-graph-observe--active))
        (advice-remove 'wb-demo/table counter))
      (should (= n 3))
      (should (eq (wb-demo/report) 'table))
      (should (= n 3)))))

(ert-deftest chiasmus-observe/outside-workspace-changed-policies-and-empty-runs-never-claim-evidence ()
  (workbench-test-with-observation
    (should-error (workbench-graph-observe-run graph scope since live #'ignore) :type 'user-error)
    (should-not
     (workbench-graph-observe-action
      live scope
      (lambda ()
        (let ((old workspace))
          (setq workspace 'other)
          (wb-demo/report)
          (setq workspace old))
        (let ((workbench-context-exclude-regexp "formats")) (wb-demo/report))
        (let ((workbench/profile "different")) (wb-demo/report)))))
    (should-error (let ((workbench-context-exclude-regexp "formats"))
                    (workbench-graph-observe-targets graph scope since)) :type 'user-error)
    (should-error (let ((workbench/profile "different"))
                    (workbench-graph-observe-targets graph scope since)) :type 'user-error)
    (let ((old (file-attribute-modification-time (file-attributes "formats.el"))))
      (should-error (workbench-graph-observe-run
                     graph scope since live
                     (lambda () (wb-demo/report)
                       (with-temp-file "formats.el" (insert ";; checkout changed\n"))
                       (set-file-times "formats.el" old))) :type 'user-error))
    (should-error (workbench-graph-observe-targets graph scope since) :type 'user-error)
    (should-not (alist-get 'observed (workbench-graph-totals graph)))))

(ert-deftest chiasmus-observe/local-import-rebinds-exactly-and-rejects-one-bad-row-atomically ()
  (workbench-test-with-observation
    (let* ((file (expand-file-name "calls.json" root))
           (digest (lambda (name) (plist-get (workbench-graph-find graph name) :hash)))
           (input (list :version 1 :kind "chiasmus-run"
                        :files (vector (vector "formats.el" (funcall digest "formats.el"))
                                       (vector "report.el" (funcall digest "report.el")))
                        :nodes [[0 3 "wb-demo/table"] [1 3 "wb-demo/report"]]
                        :edges [[1 0] [1 0]]))
           (read-one (lambda () (workbench-graph-observe-import graph scope since file))))
      (with-temp-file file (insert (json-serialize input)))
      (let* ((seen (funcall read-one))
             (groups (workbench-graph-between seen (gethash 'wb-demo/report live) (gethash 'wb-demo/table live))))
        (should (eq 'observed (caar groups)))
        (should (equal "Observed · local run + possible" (workbench-graph-fact-label (cadar groups))))
        (should (= 1 (alist-get 'observed (workbench-graph-totals seen)))))
      (should-error (let ((workbench-context-exclude-regexp "report")) (funcall read-one)) :type 'user-error)
      (should-error (let ((workbench/profile "other")) (funcall read-one)) :type 'user-error)
      (pcase-dolist (`(,key ,bad)
                     '((:version 2) (:kind "explore") (:edges [[1 0] [1 2]])
                       (:edges [[0 0]]) (:edges [[1 -1]]) (:edges [[0]]) (:edges [])
                       (:files [["../formats.el" "invalid"]]) (:files [["report.el" "stale"]])
                       (:nodes [[0 3 "wb-demo/table"] [1 4 "wb-demo/report"]])
                       (:nodes [[0 3 "wb-demo/table"] [1 3 "wrong-name"]])
                       (:nodes [[0 3 "wb-demo/table"] [0 3 "wb-demo/table"]])))
        (with-temp-file file (insert (json-serialize (plist-put (copy-sequence input) key bad))))
        (should-error (funcall read-one) :type 'user-error))
      (with-temp-file file (insert "bad sensitive content"))
      (should-not (string-search "sensitive" (error-message-string (should-error (funcall read-one)))))
      (with-temp-file file (insert (make-string 2000000 ?a)))
      (should-error (funcall read-one) :type 'user-error)
      (make-symbolic-link "calls.json" "alias.json")
      (should-error (workbench-graph-observe--read "alias.json") :type 'user-error)
      (should-error (workbench-graph-observe--read "/ssh:invalid:/run.json") :type 'user-error)
      (should-not (alist-get 'observed (workbench-graph-totals graph))))))

(provide 'test-chiasmus-observe)
;;; test-chiasmus-observe.el ends here
