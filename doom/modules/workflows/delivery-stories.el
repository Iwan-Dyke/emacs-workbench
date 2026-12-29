;;; workflows/delivery-stories.el --- Feature and Story projection -*- lexical-binding: t; -*-

;; Features are context, never a second WIP reservation. The only relationship
;; we accept is Jira's direct parent link. A subtask is not a Story.
(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(defvar workbench-jira-project)
(defvar workbench-jira-status-wip)
(defvar workbench-jira-status-next)
(defvar workbench-jira-status-backlog)
(defvar workbench-jira-status-done)
(declare-function workbench-jira-valid-key-p "../tools/jira")

(defcustom workbench-delivery-feature-types '("Feature")
  "Jira issue types used as workflow projects. Add Epic if appropriate."
  :type '(repeat string) :group 'workbench)

(defcustom workbench-delivery-story-types '("Story")
  "Direct child issue types to include in Feature progress."
  :type '(repeat string) :group 'workbench)

(defcustom workbench-delivery-extra-ticket-types nil
  "Additional Jira issue type names approved in a workflow.
The configured Story types and exact Task are already approved. Extra
types are visible without a type warning and have no inferred time limit.
Features always stay on the workflow heading."
  :type '(repeat string) :group 'workbench)

(defcustom workbench-delivery-todo-statuses
  '("To Do" "Todo" "Next for development" "Selected for Development")
  "Additional Story statuses in each Feature's ranked Next queue.
The board's Next status is always included. Backlog stays separate."
  :type '(repeat string) :group 'workbench)

(defun workbench-delivery--todo-p (story)
  "Return non-nil if STORY is in the Next or To Do queue."
  (when-let* ((status (plist-get story :status)))
    (member-ignore-case status (cons workbench-jira-status-next workbench-delivery-todo-statuses))))

(defcustom workbench-delivery-story-statuses
  '((left "Open") (done "Closed"))
  "Extra exact Jira status names for Story groups.
Standard board status names are also used."
  :type '(repeat (cons symbol (repeat string))) :group 'workbench)

(defun workbench-delivery--story-group (story)
  "Classify STORY by Jira category or exact status, never by assignee."
  (let ((status (plist-get story :status)))
    (or (pcase (plist-get story :category)
          ("done" 'done) ("indeterminate" 'doing) ("new" 'left))
        (cl-loop for (group . names) in workbench-delivery-story-statuses
                 when (and (memq group '(left doing done)) (member status names))
                 return group)
        (cond ((not status) 'unknown)
              ((equal status workbench-jira-status-done) 'done)
              ((or (equal status workbench-jira-status-backlog)
                   (workbench-delivery--todo-p story)) 'left)
              ((equal status workbench-jira-status-wip) 'doing)
              (t 'unknown)))))

(defun workbench-delivery--outline (issue)
  "Keep ticket metadata and direct child references from ISSUE for the report."
  (let ((latest (plist-get issue :latest)))
    (append
     (cl-loop for field in '(:key :parent :type :summary :status :category :created :updated :resolved
                             :assignee :assignee-known :status-since :progress-since :comment-state)
              append (list field (plist-get issue field)))
     ;; Preserve Jira's own subtask references without importing arbitrary
     ;; links or copying discussions across the worker boundary.
     (when-let* ((children (seq-filter (lambda (r) (equal (plist-get r :relation) "Child"))
                                      (plist-get issue :related))))
       (list :related children))
     (when (and (equal (plist-get issue :type) "Task") (not (plist-get issue :parent)))
       (list :account-id (plist-get issue :account-id)))
     ;; Enough to scan every Story without exporting another comment body.
     (when latest (list :latest (list :author (plist-get latest :author)
                                      :created (plist-get latest :created)))))))

(defun workbench-delivery--families (keys order loader)
  "Use LOADER to read KEYS and their direct children, regardless of membership.
Preserve Jira ORDER. Some Cloud versions ignore a numeric offset.
Never equate a missing parent, failed page or a hard cap with completion."
  (when keys
    (let* ((valid (seq-filter #'workbench-jira-valid-key-p keys))
           (ids (string-join valid ","))
           ;; Type is a policy check in the report. Filtering it here would
           ;; hide precisely the issues a lead needs to investigate.
           (query (format "(key in (%s) OR parent in (%s))" ids ids))
           (seen (make-hash-table :test 'equal))
           (state (when (and workbench-jira-project (equal valid keys)
                             (stringp order)
                             (string-match-p "\\`[[:alnum:]_.-]+\\'" order)) 'reading))
           (pages 0) rows)
      (while (eq state 'reading)
        (let ((page (funcall loader
                             (list "issue" "list" "-p" workbench-jira-project "--raw"
                                   "--jql" query "--order-by" order
                                   "--reverse" "--paginate" (format "%s:100" (* 100 pages)))
                             'page)))
          (cl-incf pages)
          (if (not (vectorp page))
              (setq state 'partial)
            (seq-doseq (issue page)
              (let ((key (plist-get issue :key)))
                (if (or (not (workbench-jira-valid-key-p key)) (gethash key seen)
                        (not (string-prefix-p (concat workbench-jira-project "-") key))
                        (not (or (member key keys) (member (plist-get issue :parent) keys))))
                    (setq state 'partial)
                  (puthash key issue seen)
                  (push issue rows))))
            (when (eq state 'reading)
              (cond ((< (length page) 100) (setq state 'complete))
                    ((>= pages 5) (setq state 'partial)))))))
      (unless (and state
                   (cl-every (lambda (id)
                               (member (plist-get (gethash id seen) :type)
                                       workbench-delivery-feature-types)) keys))
        (setq state 'partial))
      (list :state state :rows (nreverse rows)))))

(defun workbench-delivery--feature (key data)
  "Group direct child Stories of KEY in DATA for both the card and drilldown."
  (when key
    (let* ((families (plist-get data :families))
           (items (plist-get families :rows))
           (parent (seq-find (lambda (i) (equal (plist-get i :key) key)) items))
           (valid (member (plist-get parent :type) workbench-delivery-feature-types))
           (complete (and valid (eq (plist-get families :state) 'complete)
                          (not (plist-get data :refresh-failed))))
           (children (and valid
                          (seq-filter (lambda (i)
                                        (and (equal key (plist-get i :parent))
                                             (member (plist-get i :type)
                                                     workbench-delivery-story-types))) items)))
           (result (list :key key :type (plist-get parent :type) :summary (plist-get parent :summary)
                         :status (plist-get parent :status) :category (plist-get parent :category)
                         :updated (plist-get parent :updated) :created (plist-get parent :created)
                         :status-since (plist-get parent :status-since)
                         :progress-since (plist-get parent :progress-since)
                         :wrong-type (and (plist-get parent :type) (not valid))
                         :complete complete :total (length children))))
      (dolist (child children)
        (let ((field (pcase (workbench-delivery--story-group child)
                       ('doing :doing) ('done :done) ('left :left) (_ :unknown))))
          (push child (plist-get result field))))
      (dolist (field '(:doing :done :left :unknown))
        (setf (plist-get result field) (nreverse (plist-get result field))))
      (setf (plist-get result :todo)
            (seq-filter #'workbench-delivery--todo-p (plist-get result :left))
            (plist-get result :backlog)
            (seq-filter (lambda (s) (equal (plist-get s :status) workbench-jira-status-backlog))
                        (plist-get result :left)))
      result)))

(defun workbench-delivery--progress (feature)
  "Summarise counts for FEATURE. Omit totals when the read is incomplete."
  (cond ((null feature) "No Feature linked")
        ((plist-get feature :wrong-type) "Check Feature type")
        ((not (plist-get feature :complete)) "Stories unavailable or incomplete")
        (t (let ((unknown (length (plist-get feature :unknown))))
             (format "%d done   ·   %d in progress   ·   %d left%s"
                     (length (plist-get feature :done)) (length (plist-get feature :doing))
                     (length (plist-get feature :left))
                     (if (zerop unknown) "" (format "   %d unknown" unknown)))))))

(provide 'workbench-delivery-stories)
;;; delivery-stories.el ends here
