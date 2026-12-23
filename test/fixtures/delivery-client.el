;;; delivery-client.el --- Real CLI against a local fixture only -*- lexical-binding: t; -*-

;; Loaded by test-delivery-cli.py after the work-profile unit helpers.
(unless (and (equal (getenv "JIRA_API_TOKEN") "synthetic")
             (getenv "JIRA_CONFIG_FILE"))
  (error "Run with just test-delivery-cli"))
(workbench-test-load-module "modules/tools/shell")
(test-delivery--work
  (let ((workbench-delivery-fields '((:value . "customfield_12345"))))
    (cl-letf (((symbol-function 'workbench-cc--infra-status) #'ignore))
      (cl-labels ((refresh (prior request)
                    (workbench-delivery--merge
                     prior (workbench-delivery--collect
                            '("WB-101" "WB-102" "WB-103") '("WB-105")
                            (workbench-delivery--known prior) '("WB-10" "WB-20" "WB-30"))
                     request)))
        (let* ((first (refresh nil 1))
               (second (refresh first 2))
               (model (workbench-delivery--model (workbench-test-delivery-plan) second))
               (rows (plist-get model :rows))
               (ingestion (cadr rows))
               (issue (plist-get ingestion :focus))
               (full (workbench-delivery--read-issue "WB-102")))
          (should-not (plist-get first :failures))
          (should-not (plist-get second :failures))
          (should-not (plist-get second :requested))
          ;; The third Feature stays in progress between Stories.
          (should (= 3 (plist-get model :wip)))
          (should (plist-get (nth 2 rows) :pull-ready))
          (should (= 1 (plist-get model :outside-count)))
          (should (= 2 (plist-get model :due-count)))
          (should (= 3 (plist-get model :recent-count)))
          (should (= 1 (plist-get ingestion :wip)))
          (should (= 2 (plist-get ingestion :task-count)))
          (should (plist-get ingestion :task-excess))
          ;; A real jira-cli search can spell both Subtasks and issueType
          ;; differently from the Cloud response. Keep the child, never
          ;; import the linked dependency, and de-duplicate Task results.
          (should (equal '("WB-102" "WB-201" "WB-202" "WB-111" "WB-211" "WB-109")
                         (workbench-delivery--keys (plist-get ingestion :tickets))))
          (should (equal '("WB-211")
                         (workbench-delivery--keys (plist-get ingestion :type-violations))))
          (should (equal '("WB-201") (workbench-delivery--keys (plist-get model :task-violations))))
          (should (equal "Dev" (plist-get (plist-get issue :latest) :author)))
          (should (equal "Value from a mapped field" (workbench-delivery--value full)))
          (should (equal "Harper" (plist-get full :assignee)))
          (should (equal '("WB-111") (workbench-delivery--keys (plist-get ingestion :candidates))))
          (should (equal '("WB-106" "WB-110")
                         (workbench-delivery--keys (plist-get (car rows) :candidates)))))))))

;;; delivery-client.el ends here
