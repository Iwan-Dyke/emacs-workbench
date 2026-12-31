;;; delivery-facts.el --- Issue evidence, dates, queues and status -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'workbench-delivery-stories
         (expand-file-name "delivery-stories" (file-name-directory (macroexp-file-name))))
(defvar workbench-jira-status-wip)
(defvar workbench-jira-status-backlog)
(defvar workbench-jira-project)
(declare-function workbench-jira-valid-key-p "../tools/jira")
(defvar workbench-jira-status-done)
(defvar workbench-jira-refresh-interval)
(defvar workbench-jira-stale-days)
(declare-function workbench-jira-queue-status "../tools/jira")
(declare-function workbench-delivery--time "delivery-evidence")
(declare-function workbench-delivery--index "delivery-data")
(declare-function workbench-jira-error-p "../tools/jira")

(declare-function workbench-delivery--pace "delivery-pace")
(defvar workbench-delivery-time-zone)

(defcustom workbench-delivery-workflow-routes nil
  "Send tickets whose summary matches a pattern to one named workflow.
Each entry is (REGEXP . WORKFLOW-NAME). The first matching entry wins.
A routed ticket belongs to that live workflow and to no other, whoever
is assigned. An explicit local start still takes precedence. A route to
a missing or archived workflow is ignored. Matching is case-sensitive.
Keep organisation-specific patterns in a private local.el."
  :type '(alist :key-type regexp :value-type string) :group 'workbench)

(defun workbench-delivery--route-name (issue names)
  "Return the workflow name in NAMES that ISSUE's summary is routed to."
  (let ((summary (plist-get issue :summary)) (case-fold-search nil))
    (when (stringp summary)
      (cl-loop for (pattern . name) in workbench-delivery-workflow-routes
               when (string-match-p pattern summary)
               return (seq-find (lambda (n) (string-equal-ignore-case n name)) names)))))

(defun workbench-delivery--route-row (issue rows)
  "Return the row in ROWS whose workflow ISSUE is routed to, if any."
  (when workbench-delivery-workflow-routes
    (let* ((names (mapcar (lambda (r) (plist-get (plist-get r :flow) :name)) rows))
           (name (workbench-delivery--route-name issue names)))
      (and name (seq-find (lambda (r) (equal name (plist-get (plist-get r :flow) :name))) rows)))))

(defun workbench-delivery--project-key-p (key)
  "Accept only a Jira KEY from the configured project."
  (and (workbench-jira-valid-key-p key)
       (or (not workbench-jira-project)
           (string-prefix-p (concat workbench-jira-project "-") key))))

(defun workbench-delivery--approved-ticket-types ()
  "Return the issue types allowed below a workflow heading."
  (seq-uniq (append workbench-delivery-story-types '("Task" "Bug")
                    workbench-delivery-extra-ticket-types)))

(defun workbench-delivery--type-violation-p (ticket)
  "Return non-nil only for a known, unapproved Jira type on TICKET."
  (let ((type (plist-get ticket :type)))
    (and (stringp type) (not (string-blank-p type))
         (not (member type workbench-delivery-feature-types))
         (not (member type (workbench-delivery--approved-ticket-types))))))

(defun workbench-delivery--feature-active-p (feature)
  "Use only Jira's In Progress status or category on FEATURE."
  (and (not (plist-get feature :wrong-type))
       (not (equal (plist-get feature :category) "done"))
       (or (equal (plist-get feature :status) workbench-jira-status-wip)
           (equal (plist-get feature :category) "indeterminate"))))

(defun workbench-delivery--task-p (issue)
  "Recognise only an exact Jira Task in the current project."
  (and (equal (plist-get issue :type) "Task")
       (workbench-delivery--project-key-p (plist-get issue :key))))

(defun workbench-delivery--age-label (date)
  "Return an elapsed time for DATE without equating an unknown age with today."
  (if-let* ((stamp (workbench-delivery--time date))
            (elapsed (- (float-time) stamp))
            ((>= elapsed 0)))
      (cond ((< elapsed 60) "now")
            ((< elapsed 3600) (format "%dm ago" (floor elapsed 60)))
            ((< elapsed 86400) (format "%dh ago" (floor elapsed 3600)))
            (t (format "%dd ago" (floor elapsed 86400))))
    "unknown"))

(defun workbench-delivery--stale-p (issue)
  "Use the shared inactivity threshold for an open ISSUE."
  (and (not (eq (plist-get issue :state) 'done))
       (when-let* ((stamp (workbench-delivery--time (plist-get issue :updated))))
         (> (- (float-time) stamp) (* 86400 workbench-jira-stale-days)))))

(defun workbench-delivery--signal (evidence key)
  "Return a direct statement in EVIDENCE under KEY, ignoring empty markers."
  (when-let* ((value (plist-get evidence key)))
    (unless (member (downcase (string-trim value))
                    '("none" "none." "-" "no" "n/a" "not applicable" "tbd" "tbc"
                      "no dependencies" "no decision needed" "none required"))
      value)))

(defun workbench-delivery--note (issue field)
  "Return only an explicit FIELD on current ISSUE, without inferring a stage."
  (and (not (plist-get issue :unavailable))
       (memq (plist-get issue :state) '(active next))
       (workbench-delivery--signal (plist-get issue :evidence) field)))

(defun workbench-delivery--done-status-p (issue)
  "Return whether ISSUE's last observed Jira status was Done.
This does not establish that the observation is still current."
  (or (equal (plist-get issue :category) "done")
      (and workbench-jira-status-done (equal (plist-get issue :status) workbench-jira-status-done))))

(defun workbench-delivery--issue-state (issue)
  "Return the delivery stage of ISSUE based solely on the source."
  (let ((status (plist-get issue :status)))
    (cond
     ((plist-get issue :unknown) 'unknown)
     ((workbench-delivery--done-status-p issue) 'done)
     ((equal status workbench-jira-status-wip) 'active)
     ((equal status workbench-jira-status-backlog) 'backlog)
     ((workbench-delivery--todo-p issue) 'next)
     ((workbench-delivery--task-p issue)
      (pcase (plist-get issue :category)
        ("indeterminate" 'active) ("new" 'open) (_ 'unknown)))
     ((member (plist-get issue :type) workbench-delivery-story-types)
      (pcase (workbench-delivery--story-group issue)
        ('doing 'active) ('done 'done) (_ 'unknown)))
     ((equal (plist-get issue :category) "indeterminate") 'active)
     (t 'unknown))))

(defun workbench-delivery--add-reference (issue source data)
  "Fill gaps in the private ISSUE copy from a Jira reference in DATA.
A reference can supply missing metadata. It cannot override a returned
status, a known unassigned owner or a failed refresh."
  (dolist (field '(:type :parent :summary :resolved))
    (unless (plist-get issue field)
      (setf (plist-get issue field) (plist-get source field))))
  (when (and (not (plist-get issue :assignee-known)) (not (plist-get issue :assignee)))
    (setf (plist-get issue :assignee) (or (plist-get source :assignee)
                                         (plist-get source :owner))))
  (when (and (plist-get issue :unknown) (not (plist-get data :refresh-failed))
             (plist-get source :status))
    (dolist (field '(:status :category :created :updated :status-since :progress-since))
      (setf (plist-get issue field) (plist-get source field)))
    (setf (plist-get issue :unknown) nil))
  issue)

(defun workbench-delivery--issue (data key &optional index reference)
  "Join Jira KEY in DATA to its fields without creating an assignment.
INDEX holds the current queues. Merge an optional child, assignment or
resolution REFERENCE before calculating status and working time once."
  (when key
    (let* ((entry (gethash key (or index (workbench-delivery--index data))))
           (row (cdr entry))
           (queue (car entry))
           (detail (cdr (assoc key (plist-get data :evidence))))
           (fresh (and detail (not (plist-get detail :unavailable))))
           (issue (copy-sequence (if fresh detail row))))
      (setf (plist-get issue :key) key
            (plist-get issue :queue) queue
            (plist-get issue :unknown) (or (plist-get data :refresh-failed)
                                           (not (or row fresh)))
            (plist-get issue :unavailable) (not fresh)
            (plist-get issue :status) (or (plist-get issue :status)
                                          (and queue (workbench-jira-queue-status queue)))
            (plist-get issue :summary) (or (plist-get issue :summary)
                                           (plist-get row :summary) (plist-get detail :summary)))
      (when reference
        (setq issue (workbench-delivery--add-reference issue reference data)))
      (when (or (plist-get data :refresh-failed) (plist-get detail :unavailable))
        (setf (plist-get issue :comment-state) 'unavailable
              (plist-get issue :comments) (plist-get detail :comments)
              (plist-get issue :latest) nil))
      (let ((e (plist-get issue :evidence)))
        (setf (plist-get issue :state) (workbench-delivery--issue-state issue)
              (plist-get issue :pace) (workbench-delivery--pace issue)
              (plist-get issue :prepared)
              (and fresh (memq queue '(:next :todo)) (eq (plist-get issue :state) 'next)
                   (when-let* ((checked (plist-get data :checked)))
                     (<= (- (float-time) checked) workbench-jira-refresh-interval))
                   (workbench-delivery--signal e :value)
                   (workbench-delivery--signal e :acceptance) t)))
      issue)))

(defun workbench-delivery--date-of (time)
  "Return the calendar date of TIME in the configured zone as YYYY-MM-DD."
  (format-time-string "%F" (seconds-to-time time) workbench-delivery-time-zone))

(defun workbench-delivery--known-p (data queue)
  "A successful empty read of QUEUE in DATA is distinct from a failure."
  (and (plist-member data queue)
       (not (workbench-jira-error-p (plist-get data queue)))
       (not (plist-get data :refresh-failed))))

(defun workbench-delivery--keys (items)
  "Return the Jira keys of ITEMS in order."
  (mapcar (lambda (item) (plist-get item :key)) items))

(defun workbench-delivery--previous-date (checked)
  "Return the previous local calendar date relative to CHECKED, including DST."
  (let* ((zone workbench-delivery-time-zone)
         (date (decode-time (and checked (seconds-to-time checked)) zone)))
    (format-time-string "%F" (encode-time 0 0 12 (1- (nth 3 date)) (nth 4 date) (nth 5 date) zone)
                        zone)))

(defun workbench-delivery--distinct (rows)
  "Keep the first occurrence of each Jira key in ROWS, in source order."
  (let ((seen (make-hash-table :test 'equal)))
    (cl-loop for row in rows for key = (plist-get row :key)
             unless (gethash key seen)
             do (puthash key t seen) and collect row)))

(provide 'workbench-delivery-facts)
;;; delivery-facts.el ends here
