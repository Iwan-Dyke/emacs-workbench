;;; test-chiasmus-flow.el --- Cross-file call trees and route selection -*- lexical-binding: t; -*-

(require 'test-helper)
(workbench-test-load-module "modules/workflows/chiasmus")

(defun workbench-test-flow-page (&optional edges)
  ;; A caller, two branches with identical names, a join and a cycle.
  (let* ((graph (workbench-graph-read
                 (json-serialize
                  (list :version 1 :kind "explore" :languages ["python"] :skipped 0 :ambiguous 0
                        :scope ["app.py" "service.py" "a/format.py" "b/format.py" "store.py" "test.py"]
                        :nodes [[0 1 "run" "entry" 4] [1 4 "report" "definition" 11]
                                [2 2 "render" "definition" 3] [3 2 "render" "definition" 3]
                                [4 8 "save" "definition" 9] [5 1 "test" "test" 4]
                                [0 9 "launch" "entry" 12] [1 15 "unrelated" "definition" 17]]
                        :edges (or edges [[0 1] [1 2] [2 4] [3 4] [4 2] [5 1] [6 0]])
                        :possible [[1 3 6 "conditional"]]))))
         (nodes (workbench-graph-nodes graph))
         (observed (workbench-graph-observed graph (list (cons (aref nodes 0) (aref nodes 1))) 'local)))
    (workbench-graph-page (list :graph observed)
                          (workbench-graph-focus observed (aref nodes 1)) 'function nil nil)))

(defun workbench-test-flow-ids (page &optional field)
  (mapcar (lambda (card) (plist-get (plist-get card :item) :id)) (plist-get page (or field :items))))

(ert-deftest chiasmus-flow/grows-in-both-directions-folds-one-branch-and-stops-cycles ()
  (let* ((entry (workbench-test-flow-page))
         (page (workbench-flow-start entry))
         (root (plist-get page :root)))
    (should (equal (workbench-test-flow-ids page) '(1 0 2 3)))
    (setq page (workbench-flow-toggle (workbench-flow-move page 'left)))
    (should (eq (workbench-graph-step-kind page (plist-get page :choice)) 'observed))
    (setq page (workbench-flow-move page 'left))
    (should (equal (workbench-test-flow-ids page :route) '(6 0 1)))
    (setq page (workbench-flow-select page root))
    (setq page (workbench-flow-toggle (workbench-flow-move page 'right)))
    (setq page (workbench-flow-toggle (workbench-flow-move page 'down)))
    (should (eq (workbench-graph-step-kind page (plist-get page :choice)) 'possible))
    (should (equal (workbench-test-flow-ids page) '(1 0 6 2 4 3 4)))
    (setq page (workbench-flow-toggle page))
    (should (equal (workbench-test-flow-ids page) '(1 0 6 2 4 3)))
    (setq page (workbench-flow-move page 'up))
    (setq page (workbench-flow-toggle (workbench-flow-move page 'right)))
    (setq page (workbench-flow-move page 'right))
    (should (equal (workbench-test-flow-ids page :route) '(6 0 1 2 4 2)))
    (should (plist-get (plist-get page :column) :cycle))
    (setq page (workbench-flow-toggle page))
    (should (eq (plist-get page :column) (nth 3 (plist-get page :items))))
    (should (eq (plist-get page :root) root))
    (should (eq (plist-get page :return) entry))
    (should-not (plist-get entry :branches))))

(ert-deftest chiasmus-flow/shortest-paths-never-mix-direction-or-guess-identity ()
  (let* ((page (workbench-flow-start (workbench-test-flow-page)))
         (choices (workbench-flow-paths page))
         (find (lambda (name) (cdr (seq-find (lambda (c) (string-search name (car c))) choices)))))
    (should (= 5 (length choices)))
    (should-not (funcall find "unrelated"))
    (should-not (funcall find "test.py"))
    (should (funcall find "a/format.py"))
    (should (funcall find "b/format.py"))
    (setq page (workbench-flow-reveal page (funcall find "launch")))
    (setq page (workbench-flow-reveal page (funcall find "save")))
    (should (equal (workbench-test-flow-ids page :route) '(6 0 1 2 4)))
    (should (equal "save" (plist-get (plist-get page :choice) :name)))
    (should (equal '(observed static possible)
                   (mapcar (lambda (card) (workbench-graph-kind (plist-get card :fact)))
                           (workbench-flow-children page (plist-get page :root)))))
    (should (eq 'static (workbench-graph-step-kind page (plist-get page :choice))))))

(ert-deftest chiasmus-flow/filtering-is-reversible-and-refresh-only-follows-current-evidence ()
  (let* ((page (workbench-flow-start (workbench-test-flow-page)))
         (graph (plist-get page :graph))
         (route (cdr (seq-find (lambda (c) (string-search "save" (car c))) (workbench-flow-paths page))))
         (open (workbench-flow-reveal page route))
         (filtered (workbench-flow-rebind open (workbench-graph-project graph 'possible)))
         (cleared (workbench-flow-rebind filtered (workbench-graph-observed graph nil nil)))
         (changed (plist-get (workbench-test-flow-page [[1 3] [0 1]]) :graph))
         (fresh (workbench-flow-rebind open changed)))
    (should (equal (workbench-test-flow-ids filtered) '(1 3)))
    (should (eq (workbench-flow-rebind filtered graph) open))
    (should (equal (workbench-test-flow-ids cleared :route) '(1 2 4)))
    (should-not (plist-get cleared :unfiltered))
    (should (equal (workbench-test-flow-ids fresh) '(1 0 3)))
    (should (eq (plist-get fresh :column) (plist-get fresh :root)))
    (dolist (step (plist-get fresh :items))
      (let ((item (plist-get step :item)))
        (should (eq item (aref (workbench-graph-nodes changed) (plist-get item :id))))))
    (setf (plist-get (aref (workbench-graph-nodes changed) 1) :name) "other")
    (should-not (workbench-flow-rebind open changed))))

(provide 'test-chiasmus-flow)
;;; test-chiasmus-flow.el ends here
