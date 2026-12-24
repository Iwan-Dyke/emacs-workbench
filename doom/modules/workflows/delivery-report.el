;;; workflows/delivery-report.el --- One ticket list per workflow -*- lexical-binding: t; -*-

;; The plan and Jira own the relationships. The report projects them onto
;; the existing snapshot, without reserving WIP or fetching more tickets.
(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(defvar workbench-jira-project)
(defvar workbench-jira-status-backlog)
(defvar workbench-delivery-feature-types)
(defvar workbench-delivery-story-types)
(defvar workbench-delivery--week-flows)
(defvar workbench-delivery-time-zone)
(declare-function workbench-jira-valid-key-p "../tools/jira")
(declare-function workbench-delivery--date-of "delivery-model")
(declare-function workbench-delivery--previous-date "delivery-model")
(declare-function workbench-delivery--stale-p "delivery-model")
(declare-function workbench-delivery--keys "delivery-model")
(declare-function workbench-delivery--rows "delivery-data")
(declare-function workbench-delivery--time "delivery-evidence")
(declare-function workbench-delivery--issue "delivery-model")
(declare-function workbench-delivery--issue-state "delivery-model")
(declare-function workbench-delivery--done-status-p "delivery-model")
(declare-function workbench-delivery--pace "delivery-pace")

(defcustom workbench-delivery-extra-ticket-types nil
  "Additional Jira issue type names approved in a workflow.
The configured Story types and exact Task are already approved. Extra
types are visible without a type warning and have no inferred time limit.
Features always stay on the workflow heading."
  :type '(repeat string) :group 'workbench)

(defun workbench-delivery--approved-ticket-types ()
  "Return the issue types allowed below a workflow heading."
  (seq-uniq (append workbench-delivery-story-types '("Task")
                    workbench-delivery-extra-ticket-types)))

(defun workbench-delivery--type-violation-p (ticket)
  "Return non-nil only for a known, unapproved Jira type on TICKET."
  (let ((type (plist-get ticket :type)))
    (and (stringp type) (not (string-blank-p type))
         (not (member type workbench-delivery-feature-types))
         (not (member type (workbench-delivery--approved-ticket-types))))))

(defun workbench-delivery--type-alert (row)
  "Summarise the distinct type violations visible under ROW."
  (when-let* ((issues (plist-get row :type-violations)))
    (let ((count (length issues)))
      (format "%d type violation%s   ·   %s" count (if (= count 1) "" "s")
              (string-join (delete-dups (mapcar (lambda (i) (plist-get i :type)) issues))
                           ", ")))))

(defun workbench-delivery--ticket-stage (issue row)
  "Use the same Jira and local stage labels in every rendering of ROW."
  (cond ((plist-get issue :local) "Local start")
        ((eq (plist-get issue :state) 'active) "In progress")
        ((eq (plist-get issue :state) 'next)
         (if (equal (plist-get issue :key) (plist-get (plist-get row :next) :key))
             "Next · Chosen" "Next"))
        ((eq (plist-get issue :state) 'done) "Done")
        (t (or (plist-get issue :status) "Unknown"))))

(defun workbench-delivery--report-issue (source data index)
  "Join SOURCE to the current ticket in DATA using INDEX.
Assignments, child references and resolutions may be outside the board.
Use a returned reference only to fill gaps, never to suppress a newer
status or invent a comment, an owner or a working-time start."
  (let* ((key (plist-get source :key))
         (issue (workbench-delivery--issue data key index)))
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
    (setf (plist-get issue :state) (workbench-delivery--issue-state issue)
          (plist-get issue :pace) (workbench-delivery--pace issue)
          (plist-get issue :type-violation) (workbench-delivery--type-violation-p issue))
    issue))

(defun workbench-delivery--report-order (ticket)
  "Sort TICKET by stage. Preserve Jira order within equal ranks.
Keep today's Stories first, then other active work, then Next and Done."
  (let ((state (plist-get ticket :state)))
    (cond
     ((or (plist-get ticket :local) (eq state 'active))
      (cond ((member (plist-get ticket :type) workbench-delivery-story-types)
             (pcase (plist-get (plist-get ticket :pace) :band)
               ('violation 0) ('past-target 1) (_ 2)))
            ((plist-get ticket :type-violation) 3)
            ((eq (plist-get (plist-get ticket :pace) :band) 'violation) 4)
            (t 5)))
     ((eq state 'next) 7)
     ((eq state 'done) 8)
     (t 6))))

(defun workbench-delivery--report-sort (tickets)
  "Order TICKETS for navigation and place latest completions first."
  (let ((done (seq-filter (lambda (i) (eq (plist-get i :state) 'done)) tickets)))
    (append (seq-sort-by #'workbench-delivery--report-order #'<
                         (seq-remove (lambda (i) (eq (plist-get i :state) 'done)) tickets))
            (seq-sort-by (lambda (i) (or (workbench-delivery--time (plist-get i :resolved)) 0))
                         #'> done))))

(defun workbench-delivery--report-slice (tickets data)
  "Project TICKETS onto the working view at DATA's collection time.
Keep the full joined list for ownership, search, Feature totals and WIP.
Bucket each ticket once, preserving Jira rank within each priority.
An edit, a comment and an undated Done status cannot date a completion."
  (let* ((checked (or (plist-get data :checked) (float-time)))
         (today (workbench-delivery--date-of checked))
         (yesterday (workbench-delivery--previous-date checked))
         (since (- checked (* 7 86400)))
         (resolved-today (workbench-delivery--keys (workbench-delivery--rows data :today)))
         (resolved-yesterday (workbench-delivery--keys (workbench-delivery--rows data :yesterday)))
         (resolved-week (workbench-delivery--keys (append (workbench-delivery--rows data :recent)
                                                         (workbench-delivery--rows data :workflow-week))))
         (history (plist-get data :history))
         (records (and (plist-get history :fetched) (not (plist-get history :error))
                       (plist-get history :rows)))
         violations investigate other next finished previous earlier undated expired)
    (dolist (issue tickets)
      (let ((state (plist-get issue :state))
            (band (plist-get (plist-get issue :pace) :band)))
        (cond
         ;; A failed refresh keeps state unknown. Still apply the date
         ;; window to cached Done rows so they never return as open work.
         ((or (eq state 'done)
              (and (eq state 'unknown) (workbench-delivery--done-status-p issue)))
          (let* ((key (plist-get issue :key))
                 (time (or (workbench-delivery--time (plist-get issue :resolved))
                           ;; The first child search may omit the resolution
                           ;; already present in verified account history.
                           (unless (or (member key resolved-today) (member key resolved-yesterday))
                             (plist-get (seq-find (lambda (record) (equal key (plist-get record :key)))
                                                  records) :time))))
                 (date (and time (<= time checked) (workbench-delivery--date-of time))))
            (cond
             ((and time (< time since)) (push key expired))
             ((or (equal date today) (and (not time) (member key resolved-today)))
              (push (cons "Today" issue) finished))
             ((or (equal date yesterday) (and (not time) (member key resolved-yesterday)))
              (push (cons "Yesterday" issue) previous))
             (date
              (push (cons (format-time-string "%d %b" (seconds-to-time time)
                                              workbench-delivery-time-zone) issue) earlier))
             ((and (not time) (member key resolved-week))
              (push (cons "Past 7 days" issue) earlier))
             (t (push issue undated)))))
         ((eq band 'violation) (push issue violations))
         ((and (eq state 'next) (not (plist-get issue :local))) (push issue next))
         ((plist-get issue :type-violation) (push issue violations))
         ((or (eq band 'past-target) (workbench-delivery--stale-p issue)) (push issue investigate))
         (t (push issue other)))))
    (cl-flet ((dated (pairs)
                (mapcar (lambda (pair) (append (list :completed-label (car pair)) (cdr pair)))
                        (nreverse pairs))))
      (list :current (append (nreverse violations) (nreverse investigate) (nreverse other)
                             (nreverse next) (dated finished) (dated previous))
            :earlier (dated earlier) :undated (length undated) :expired expired))))

(defun workbench-delivery--visible-tickets (row)
  "The single ordered list for ROW's keyboard, mouse, Canvas and text views."
  (if-let* ((report (plist-get row :report)))
      (if (member (plist-get row :id) workbench-delivery--week-flows)
          (append (plist-get report :current) (plist-get report :earlier))
        (plist-get report :current))
    (plist-get row :tickets)))

(defun workbench-delivery--week-hint (row)
  "Explain ROW's folded completions and missing resolution dates."
  (let* ((report (plist-get row :report))
         (n (length (plist-get report :earlier)))
         (missing (or (plist-get report :undated) 0)))
    (when (or (> n 0) (> missing 0))
      (string-join
       (delq nil (list (when (> n 0)
                         (if (member (plist-get row :id) workbench-delivery--week-flows)
                             "H  Fold past week" (format "H  +%d done in 7d" n)))
                       (when (> missing 0) (format "%d older or undated" missing))))
       "  ·  "))))

(defun workbench-delivery--report-rows (rows data index)
  "Populate ROWS with unique, scoped tickets from DATA and INDEX.
An explicit local item takes precedence over a parent, then a verified
home account. Supporting someone never imports their other assignments.
A team queue or a linked issue alone cannot put a ticket in a workflow."
  (let* ((owners (make-hash-table :test 'equal))
         (features (make-hash-table :test 'equal))
         (homes (make-hash-table :test 'equal))
         (seen (make-hash-table :test 'equal))
         (families (plist-get (plist-get data :families) :rows))
         (assigned (workbench-delivery--rows data :assigned))
         ;; A partial family search can still have verified children in a
         ;; successful queue or evidence read. Only a parent can admit them.
         (other (append (cl-loop for row in rows append (copy-sequence (plist-get row :tasks)))
                        (cl-loop for (_ . issue) in (plist-get data :evidence)
                                 unless (plist-get issue :unavailable) collect issue)
                        (workbench-delivery--rows data :wip)
                        (workbench-delivery--rows data :next)
                        (workbench-delivery--rows data :done)))
         (sources (append families assigned other))
         children)
    (cl-labels
        ((valid (key)
           (and (workbench-jira-valid-key-p key)
                (or (not workbench-jira-project)
                    (string-prefix-p (concat workbench-jira-project "-") key))))
         (claim (key row)
           (when (and row (valid key) (not (gethash key owners)))
             (puthash key row owners)))
         (add (source &optional home)
           (let* ((key (plist-get source :key))
                  (row (or (gethash key owners) (gethash key homes) home)))
             (when (and row (valid key) (not (gethash key seen)))
               (let* ((issue (workbench-delivery--report-issue source data index))
                      (state (plist-get issue :state))
                      (local (and (eq state 'next)
                                  (member key (plist-get (plist-get row :flow) :items)))))
                 (puthash key t seen)
                 ;; A saved Feature key can be reclassified in Jira. Show
                 ;; the new type below the link once Jira confirms it.
                 (unless (or (member (plist-get issue :type) workbench-delivery-feature-types)
                             (and (not (plist-get issue :type)) (gethash key features))
                             (eq state 'backlog)
                             (and workbench-jira-status-backlog
                                  (equal (plist-get issue :status) workbench-jira-status-backlog)))
                   (setf (plist-get issue :local) (and local t)
                         (plist-get issue :also-assigned) (not (gethash key owners)))
                   (push issue (plist-get row :tickets)))))))
         (references (source)
           (let* ((key (plist-get source :key))
                  (parent (gethash key owners))
                  (home (gethash key homes)))
             (when (or parent home)
               (dolist (ref (plist-get source :related))
                 (let ((child (plist-get ref :key)))
                   (when (and (equal (plist-get ref :relation) "Child") (valid child))
                     (if parent (claim child parent)
                       (unless (gethash child homes) (puthash child home homes)))
                     (push (plist-put (copy-sequence ref) :parent key) children))))))))
      ;; Claim every workflow before falling back to an assignee. Moving a
      ;; person must not move an issue explicitly planned in another group.
      (dolist (row rows)
        (dolist (key (plist-get row :feature-keys))
          (puthash key t features)
          (claim key row))
        (dolist (issue (plist-get row :items)) (claim (plist-get issue :key) row)))
      (dolist (row rows)
        (dolist (task (plist-get row :tasks)) (claim (plist-get task :key) row))
        (claim (plist-get (plist-get row :next) :key) row)
        (dolist (person (plist-get row :assigned))
          (dolist (issue (plist-get person :stories))
            (puthash (plist-get issue :key) row homes))))
      (dolist (issue sources)
        (claim (plist-get issue :key) (gethash (plist-get issue :parent) owners)))
      (dolist (issue sources) (references issue))
      ;; Preserve the family search's rank, even for a nominated Story.
      (dolist (issue families) (add issue))
      (dolist (row rows)
        (dolist (issue (append (plist-get row :items) (plist-get row :tasks)
                               (when (plist-get row :next) (list (plist-get row :next)))))
          (add issue)))
      (dolist (issue assigned) (add issue))
      ;; An embedded child can supply the type missing from CSV queues.
      (dolist (child (nreverse children)) (add child))
      (dolist (issue other) (add issue))
      (dolist (row rows)
        (dolist (issue (plist-get (plist-get row :delivered) :recent))
          (add issue row)))
      (dolist (row rows)
        (let* ((tickets (workbench-delivery--report-sort (nreverse (plist-get row :tickets))))
               (report (workbench-delivery--report-slice tickets data))
               (current (seq-find (lambda (ticket)
                                    (and (not (plist-get ticket :also-assigned))
                                         (or (plist-get ticket :local)
                                             (eq (plist-get ticket :state) 'active))))
                                  tickets)))
          ;; An open Task or another Jira type can still need attention
          ;; after the last Story closed. This never creates a Feature slot.
          (when current
            (setf (plist-get row :pull-ready) nil)
            (when (or (not (plist-get row :focus))
                      (eq (plist-get (plist-get row :focus) :state) 'done))
              (setf (plist-get row :focus) current))
            (when (memq (plist-get row :state) '(empty done))
              (setf (plist-get row :state) 'active)))
          (setf (plist-get row :tickets) tickets
                (plist-get row :report) report
                (plist-get row :type-violations)
                (seq-filter (lambda (i) (plist-get i :type-violation))
                            (append (plist-get report :current) (plist-get report :earlier)))))))
    rows))

(defun workbench-delivery--empty-report (row)
  "Explain a ticket-free branch of ROW without giving a false all-clear."
  (cond ((or (eq (plist-get row :state) 'unknown) (not (plist-get row :queue-known))
             (and (plist-member row :tasks-known) (not (plist-get row :tasks-known))))
         "Ticket data incomplete   ·   R to refresh")
        ((workbench-delivery--week-hint row))
        ((plist-get row :feature) "No tickets to show   ·   n for Next   ·   u for Backlog")
        (t "No tickets linked   ·   F to link a Feature   ·   a to add work")))

(provide 'workbench-delivery-report)
;;; delivery-report.el ends here
