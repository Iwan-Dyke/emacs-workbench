;;; delivery-plan.el --- Synthetic team for private tests only -*- lexical-binding: t; -*-

(defun workbench-test-delivery-plan ()
  "Construct six fictional people, three Features and three current Stories."
  (let ((plan (workbench-delivery--empty-plan)))
    (dolist (op '((create "A" "Reconciliation")
                  (create "B" "Ingestion")
                  (create "C" "Reporting")
                  (feature "A" "WB-10") (feature "B" "WB-20") (feature "C" "WB-30")
                  (register "jira:one" "Mina") (register "jira:two" "Ivo")
                  (register "jira:three" "Noor") (register "jira:four" "Dev")
                  (register "jira:five" "Pia") (register "jira:six" "Jules")
                  (move "jira:one" "A") (move "jira:two" "A")
                  (move "jira:three" "B") (move "jira:four" "B") (move "jira:five" "B")
                  (move "jira:six" "C")
                  (lead "A" "jira:one") (lead "B" "jira:three") (lead "C" "jira:six")
                  (start "A" "WB-101") (start "B" "WB-102") (start "C" "WB-103")
                  (next "C" "WB-105")))
      (setq plan (apply #'workbench-delivery--change plan op)))
    plan))

;;; delivery-plan.el ends here
