;;; test-chiasmus-data.el --- Data Flow projections and controls -*- lexical-binding: t; -*-

(require 'test-helper)
(workbench-test-load-module "modules/workflows/chiasmus")

(defun workbench-test-data-json (&optional owners)
  "Two branches from the same staging job and one unresolved read."
  (let ((hash (make-string 64 ?a)))
    (json-serialize
     (list :kind "lineage" :version 1 :skipped 0 :ambiguous 0 :partial 1
           :scope ["stage.py" "sales.sql"] :hashes (vector hash hash)
           :kinds ["Python" "DLT SQL" "SQL" "SQL" "Unresolved"]
           :datasets '(:nodes [[0 1 "base" "definition" 4] [1 3 "prices" "definition" 6]
                                [1 9 "report" "definition" 13] [1 15 "counts" "definition" 16]
                                [0 1 "Unknown input" "definition" 4]]
                       :edges [[0 1] [1 2] [0 3]] :possible [[4 0 1 "dynamic-input"]])
           :columns '(:nodes [[0 1 "base.cost" "definition" 4] [1 3 "prices.net" "definition" 6]
                               [1 9 "report.total" "definition" 13] [0 1 "base.id" "definition" 4]
                               [1 15 "counts.n" "definition" 16]]
                      :edges [[0 1] [1 2] [3 4]])
           :owners (or owners [0 1 2 0 3])))))

(defun workbench-test-data-page ()
  (workbench-data-read (workbench-test-data-json) '(:file "sales.sql" :line 4) nil))

(ert-deftest chiasmus-data/dataset-impact-and-columns-keep-the-branch-and-source ()
  (let* ((page (workbench-test-data-page)) (impact (workbench-data-impact page))
         (items (plist-get page :items)) (base (workbench-data-select page (car items)))
         (column (workbench-data-column page (cdar (workbench-data-fields page))))
         (layout (workbench-graph-definition-layout (plist-get column :graph) (plist-get column :items))))
    (should (equal (plist-get (plist-get page :target) :name) "prices"))
    (should (equal (plist-get impact :items) (list (nth 1 items) (nth 2 items))))
    (should (eq page (workbench-data-impact impact)))
    (should (= 3 (plist-get base :downstream)))
    (should (equal (mapcar #'car (workbench-data-fields base)) '("base.cost" "base.id")))
    (should (equal (mapcar (lambda (i) (plist-get i :name)) (plist-get column :items))
                   '("base.cost" "prices.net" "report.total")))
    (should (eq (workbench-data-root (workbench-data-impact column)) page))
    (should (= 3 (hash-table-count (workbench-graph-layout-boxes layout))))
    (should (eq 'start (gethash (car (plist-get column :items)) (workbench-graph-layout-roles layout))))
    (should (eq 'end (gethash (nth 2 (plist-get column :items)) (workbench-graph-layout-roles layout))))
    (should (equal (workbench-graph-at (plist-get column :target)) "sales.sql:3"))
    (should (string-match-p "1 partial" (workbench-data-summary column)))))

(ert-deftest chiasmus-data/reject-incompatible-and-inconsistent-graphs ()
  (dolist (text (list (workbench-test-data-json [0 0 2 0 3])
                      (workbench-test-data-json [0 1 2 0 99])
                      (replace-regexp-in-string "stage.py" "../stage.py" (workbench-test-data-json))
                      (replace-regexp-in-string "\"version\":1" "\"version\":2" (workbench-test-data-json))))
    (should-error (workbench-data-read text nil nil) :type 'user-error))
  (should-error (workbench-data-read (workbench-test-data-json) '(:file "other.sql") nil) :type 'user-error))

(ert-deftest chiasmus-data/filters-do-not-mutate-the-parent-or-invent-evidence ()
  (let* ((page (workbench-test-data-page))
         (root (workbench-data-select page (car (plist-get page :items))))
         (only (workbench-data-filter root 'possible))
         (link (car (workbench-graph-relations only))))
    (should (eq (nth 3 link) 'possible))
    (should (equal (workbench-graph-fact-label (plist-get (workbench-graph-inspect only link) :fact))
                   "Possible · dynamic-input L1"))
    (should (= 0 (plist-get only :downstream)))
    (should (= 3 (plist-get (workbench-data-filter only nil) :downstream)))
    (should (= 3 (plist-get root :downstream)))
    (should-not (workbench-graph-filter (plist-get page :graph)))))

(ert-deftest chiasmus-data/enter-back-follow-and-refresh-restore-the-exact-dataset ()
  (with-temp-buffer
    (let* ((page (workbench-test-data-page))
           (workbench-chiasmus--policy workbench-context-exclude-regexp)
           (workbench-chiasmus--page page)
           (workbench-chiasmus--data t))
      (cl-letf (((symbol-function 'workbench-chiasmus--require-owner) #'ignore))
        (should (eq (lookup-key workbench-chiasmus-mode-map "D") #'workbench/chiasmus-data))
        (workbench/chiasmus-enter)
        (should (equal "prices.net" (plist-get (plist-get workbench-chiasmus--page :target) :name)))
        (workbench/chiasmus-impact)
        (should (= 2 (length (plist-get workbench-chiasmus--page :items))))
        (workbench/chiasmus-up)
        (workbench/chiasmus-up)
        (should (eq workbench-chiasmus--page page))
        (workbench/chiasmus-section)
        (workbench/chiasmus-enter)
        (should (equal "base" (plist-get (plist-get workbench-chiasmus--page :target) :name)))
        (workbench-chiasmus--result 0 (workbench-test-data-json) workbench-chiasmus--page)
        (should (equal "base" (plist-get (plist-get workbench-chiasmus--page :target) :name)))
        (should-error (workbench/chiasmus-observe) :type 'user-error)))))

(ert-deftest chiasmus-data/accessible-compact-views-report-evidence-and-locations ()
  (let ((first (workbench-flow-name '(:name "prices.net_amount" :data-kind "SQL") 12 #'string-width))
        (last (workbench-flow-name '(:name "paid.net_amount" :data-kind "Python") 12 #'string-width)))
    (should-not (equal first last)))
  (dolist (width '(52 80 135))
    (let* ((page (workbench-test-data-page)) (workbench-graph--views nil)
           (page (append (list :data-summary (workbench-data-summary page)) page)))
      (with-temp-buffer
        (cl-letf (((symbol-function 'window-body-width) (lambda (&rest _) width))
                  ((symbol-function 'window-body-height) (lambda (&rest _) 23)))
          (workbench-graph-text-definitions page (selected-window))
          (should (seq-every-p (lambda (s) (< (string-width s) width)) (split-string (buffer-string) "\n")))
          (dolist (label '("Data flow" "RET column" "i impact" "1 partial" "sales.sql:3"))
            (should (string-search label (buffer-string))))
          (should-not (string-match-p "Observed\\|calls from\\|candidate tests" (buffer-string))))))))

(provide 'test-chiasmus-data)
;;; test-chiasmus-data.el ends here
