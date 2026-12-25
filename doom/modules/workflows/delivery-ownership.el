;;; delivery-ownership.el --- Index one verified set of workflow rows -*- lexical-binding: t; -*-

;; Build the relationship evidence once, before either policy decorates a row.
;; Tasks and the visible ticket report deliberately have different admission
;; rules. In particular an account cannot move a Task out of another Feature.
(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(declare-function workbench-delivery--rows "delivery-data")
(declare-function workbench-delivery--same-status-version-p "delivery-data")
(declare-function workbench-delivery--keys "delivery-facts")
(declare-function workbench-delivery--project-key-p "delivery-facts")

(defun workbench-delivery--claim (table key row)
  "Record the first verified claim of KEY by ROW in TABLE."
  (when (and row (workbench-delivery--project-key-p key) (not (gethash key table)))
    (puthash key row table)))

(defun workbench-delivery--observed-account (rows &optional issue)
  "Return the sole account observed in ROWS, if any.
An ISSUE restricts the comparison to its exact status and update time.
Ambiguous duplicate records cannot assign a ticket by list order."
  (let (account)
    (catch 'ambiguous
      (dolist (row rows account)
        (let ((id (plist-get row :account-id)))
          (when (and (stringp id) (not (string-blank-p id))
                     (or (not issue) (workbench-delivery--same-status-version-p issue row)))
            (when (and account (not (equal account id))) (throw 'ambiguous nil))
            (setq account id)))))))

(defun workbench-delivery--ownership (rows data)
  "Index planning, Feature membership and verified home accounts in ROWS.
Only direct family records in DATA extend the parent index. Supporting
members and local display names confer no Jira ownership."
  (let ((planned (make-hash-table :test 'equal))
        (direct (make-hash-table :test 'equal))
        (features (make-hash-table :test 'equal))
        (accounts (make-hash-table :test 'equal))
        (homes (make-hash-table :test 'equal))
        (families (plist-get (plist-get data :families) :rows))
        (assigned (workbench-delivery--rows data :assigned))
        (observations (make-hash-table :test 'equal)))
    ;; Explicit starts take priority, independent of workflow display order.
    (dolist (row rows)
      (dolist (key (plist-get (plist-get row :flow) :items))
        (workbench-delivery--claim planned key row)
        (workbench-delivery--claim direct key row))
      (dolist (person (plist-get row :members))
        (let ((id (plist-get person :id)))
          (when (and (stringp id) (string-prefix-p "jira:" id) (> (length id) 5))
            (puthash (substring id 5) row accounts)))))
    (dolist (row rows)
      (dolist (key (plist-get row :feature-keys))
        (workbench-delivery--claim features key row)
        (workbench-delivery--claim direct key row))
      (dolist (key (workbench-delivery--keys (plist-get row :items)))
        (workbench-delivery--claim direct key row)))
    (dolist (issue assigned)
      (let ((key (plist-get issue :key)))
        (when (workbench-delivery--project-key-p key)
          (push issue (gethash key observations)))))
    (maphash (lambda (key issues)
               (when-let* ((id (workbench-delivery--observed-account issues))
                           (home (gethash id accounts)))
                 (puthash key home homes)))
             observations)
    (let ((parents (copy-hash-table direct)))
      (dolist (row rows)
        (let ((feature (plist-get row :feature)))
          (dolist (group '(:doing :done :left :unknown))
            (dolist (issue (plist-get feature group))
              (workbench-delivery--claim parents (plist-get issue :key) row)))))
      (dolist (issue families)
        (workbench-delivery--claim parents (plist-get issue :key)
                                   (gethash (plist-get issue :parent) features)))
      (list :planned planned :direct direct :features features :parents parents
            :accounts accounts :homes homes :observations observations
            :families families :assigned assigned))))

(defun workbench-delivery--assigned-home (issue ownership)
  "Resolve ISSUE by exact account, using only matching versions as fallback."
  (let* ((rows (gethash (plist-get issue :key) (plist-get ownership :observations)))
         (account (or (plist-get issue :account-id)
                      (workbench-delivery--observed-account rows issue))))
    (gethash account (plist-get ownership :accounts))))

(provide 'workbench-delivery-ownership)
;;; delivery-ownership.el ends here
