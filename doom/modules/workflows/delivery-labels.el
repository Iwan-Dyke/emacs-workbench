;;; delivery-labels.el --- Shared wording for the native and Canvas views -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'workbench-delivery-facts
         (expand-file-name "delivery-facts" (file-name-directory (macroexp-file-name))))
(defvar workbench-delivery-fields)
(defvar workbench-delivery--history-days)
(defvar workbench-delivery-count-weekends)
(declare-function workbench-delivery--pace-label "delivery-pace")

;; The overview and native pages use the same roles. A monochrome theme
;; can make exceptions stand out without changing the editor's error face.
(defface workbench-delivery-violation
  '((t (:inherit error)))
  "Confirmed PACE time or ticket type violation." :group 'workbench)
(defface workbench-delivery-warning
  '((t (:inherit warning)))
  "PACE caution, such as a late target or incomplete evidence." :group 'workbench)

(defun workbench-delivery--marker (issue &optional omit-pace)
  "Show explicit evidence and exceptions on ISSUE.  OMIT-PACE avoids repetition."
  (let* ((pace (plist-get issue :pace))
         (note (cond ((workbench-delivery--note issue :decision) "Decision note")
                     ((workbench-delivery--note issue :dependency) "Dependency")
                     ((plist-get issue :unavailable) "Partial")))
         (age (and (not omit-pace) (eq (plist-get pace :band) 'violation)
                   (workbench-delivery--pace-label pace t))))
    (string-join (delq nil (list note age)) "  ·  ")))

(defun workbench-delivery--readiness (issue)
  "Name the missing requirement for ISSUE or show what still needs a read."
  (let* ((evidence (plist-get issue :evidence))
         (value (workbench-delivery--signal evidence :value))
         (criteria (workbench-delivery--signal evidence :acceptance)))
    (cond ((or (plist-get issue :unavailable) (plist-get issue :unknown)) "Inspect")
          ((not (eq (plist-get issue :state) 'next)) "Check queue")
          ((and (not (plist-get issue :full))
                (or (and (not value) (assq :value workbench-delivery-fields))
                    (and (not criteria) (assq :acceptance workbench-delivery-fields))))
           "Inspect fields")
          ((and value criteria) (if (plist-get issue :prepared) "Prepared" "Refresh"))
          (value "Needs criteria")
          (criteria "Needs value")
          (t "Needs both"))))

(defun workbench-delivery--comment-summary (issue)
  "Return the status of the latest actual comment on ISSUE."
  (pcase (plist-get issue :comment-state)
    ('verified
     (let ((last (plist-get issue :latest)))
       (format "%s commented %s" (or (plist-get last :author) "Unknown author")
               (workbench-delivery--age-label (plist-get last :created)))))
    ('empty "No comments")
    ('partial "Latest comment unavailable")
    (_ "Comments unavailable")))

(defun workbench-delivery--last-comment (issue)
  "Keep the actual comment time readable even with a long author name."
  (if-let* (((eq (plist-get issue :comment-state) 'verified))
            (last (plist-get issue :latest)))
      (format "Comment %s · %s" (workbench-delivery--age-label (plist-get last :created))
              (or (plist-get last :author) "Unknown"))
    (workbench-delivery--comment-summary issue)))

(defun workbench-delivery--value (issue)
  "Show the recorded benefit, its absence, or unavailable evidence."
  (or (workbench-delivery--signal (plist-get issue :evidence) :value)
      (if (or (plist-get issue :unavailable) (not issue)
              (and (not (plist-get issue :full)) (assq :value workbench-delivery-fields)))
          "Value unavailable" "Value not recorded")))

(defun workbench-delivery--outcome (row)
  "Return the stated purpose of ROW, or the current Jira summary."
  (let ((issue (plist-get row :focus)) (flow (plist-get row :flow)))
    (or (plist-get flow :outcome)
        (plist-get (plist-get issue :evidence) :outcome)
        (plist-get issue :summary)
        ;; With nothing started yet, the workflow's work is the Feature it is in.
        (when-let* (((eq (plist-get row :state) 'active))
                    (features (seq-filter #'workbench-delivery--feature-active-p
                                          (plist-get row :feature-objects)))
                    (first (car features)))
          (format "%s%s" (or (plist-get first :summary) (plist-get first :key))
                  (if (cdr features) (format "   +%d more" (length (cdr features))) "")))
        (pcase (plist-get row :state)
          ('empty (if (plist-get row :tickets) "No planned work" "No current work"))
          ('done "Choose the next Story")
          (_ "Current work unavailable")))))

(defun workbench-delivery--assigned-summary (row)
  "Summarise active work assigned to the home members of ROW, or nil."
  (when-let* ((people (plist-get row :assigned)))
    (if (not (plist-get (car people) :known))
        "Assigned Stories unavailable"
      (mapconcat
       (lambda (p)
         (let ((stories (plist-get p :stories)) (name (plist-get p :name)))
           (cond ((not (plist-get p :linked)) (format "%s  link a Jira account" name))
                 ((null stories) (format "%s  no active Jira assignment" name))
                 (t (format "%s  %s%s" name
                            (mapconcat (lambda (s) (plist-get s :key)) (seq-take stories 2) ", ")
                            (if (cddr stories) (format "  +%d" (- (length stories) 2)) ""))))))
       people "     ·     "))))

(defun workbench-delivery--person-context (person)
  "Label Jira assignments for PERSON without inferring who did the work."
  (let ((ticket (plist-get person :last-resolution)))
    (string-join
     (delq nil
           (list (cond ((not (plist-get person :linked)) "Link a Jira account")
                       ((not (plist-get person :known)) "Assignments unavailable")
                       ((null (plist-get person :stories)) "No active Jira assignment"))
                 (when ticket
                   (format "%s resolved %s" (plist-get ticket :key)
                           (workbench-delivery--date-of (plist-get ticket :time))))))
     "    ·    ")))

(defun workbench-delivery--delivery-summary (row)
  "Describe recent Jira resolutions in ROW without scoring the people involved."
  (let* ((state (plist-get row :delivered))
         (n (length (plist-get state :yesterday)))
         (key (plist-get (plist-get state :last) :key))
         (days (plist-get state :days)))
    (cond
     ((not (plist-get state :known))
      (pcase (plist-get state :reason)
        ('unavailable "Delivery history unavailable")
        ('unlinked "Link Jira accounts to see resolutions")))
     ((plist-get state :limited) "Partial resolution history")
     ((> n 0) (format "%d issue%s resolved yesterday" n (if (= n 1) "" "s")))
     ((not key) (format "No recorded resolutions in %d days" workbench-delivery--history-days))
     ((plist-get state :today) (format "%s resolved today" key))
     ((zerop days) (format "%s resolved %s" key (plist-get state :last-date)))
     (t (format "%s resolved %d %sday%s ago" key days
                (if workbench-delivery-count-weekends "" "working ")
                (if (= 1 days) "" "s"))))))

(defun workbench-delivery--assigned-count (row)
  "Count active Jira assignments in ROW, or nil when unknown."
  (let ((people (plist-get row :assigned)))
    (when (and people (plist-get (car people) :known))
      (cl-loop for p in people sum (length (plist-get p :stories))))))

(defun workbench-delivery--wip-label (row)
  "Format ROW's workflow WIP with the work its people actively hold in Jira."
  (let ((count (workbench-delivery--assigned-count row)))
    (concat "WIP  " (workbench-delivery--row-wip row)
            (when (and count (> count 0)) (format "   ·   %d active" count)))))

(defun workbench-delivery--people-label (row &optional compact)
  "Summarise home and supporting people from ROW. Use + when COMPACT."
  (let* ((lead (plist-get (plist-get row :flow) :lead))
         (home (mapconcat (lambda (person)
                            (concat (or (plist-get person :label) (plist-get person :name))
                                    (when (equal lead (plist-get person :id)) " (lead)")))
                          (plist-get row :members) ", "))
         (support (mapconcat (lambda (person) (or (plist-get person :label) (plist-get person :name)))
                             (plist-get row :support) ", ")))
    (concat (if (string-empty-p home) "No members allocated" home)
            (unless (string-empty-p support)
              (concat (if compact " + " "  ·  Support  ") support)))))

(defun workbench-delivery--story-total (row)
  "Return a capacity label for ROW without implying one task per person."
  (let ((count (or (plist-get row :story-count) 0))
        (limit (or (plist-get row :story-limit) 0)))
    (cond ((plist-get (plist-get row :feature) :wrong-type) "Check Feature type · F to relink")
          ((eq (plist-get row :state) 'unknown) "Stories unknown")
          ((plist-get row :story-excess)
           (format "%d %s · limit %d" count (if (= 1 count) "Story" "Stories") limit))
          ((plist-get row :pull-ready) "Ready to pull · no active Stories")
          ((zerop count) "No active Stories")
          ((= count 1) (if (> limit 1) (format "1 active Story · up to %d" limit) "1 active Story"))
          (t (format "%d active Stories · up to %d" count limit)))))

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

(defun workbench-delivery--delivery-day (row)
  "Return the recorded previous-day result for ROW without inferring activity."
  (let ((items (plist-get row :yesterday)) (event (car (plist-get row :events))))
    (cond ((not (plist-get row :yesterday-known)) "Resolutions unavailable")
          (items (concat (or (plist-get (car items) :summary) (plist-get (car items) :key))
                         (when (cdr items) (format "  +%d" (1- (length items))))))
          (event
           (if-let* ((text (plist-get (cdr event) :body)))
               (format "%s commented    %s" (or (plist-get (cdr event) :author) "Unknown author") text)
             (format "%s updated in Jira" (car event))))
          (t "No resolution recorded"))))

(defun workbench-delivery--queue-count (row)
  "Distinguish a known empty queue in ROW from a failed read."
  (if (plist-get row :queue-known) (length (plist-get row :candidates)) "—"))

(defun workbench-delivery--next-label (row)
  "Identify an agreed pull or the first Jira candidate from ROW."
  (let ((issue (or (plist-get row :next) (car (plist-get row :candidates)))))
    (cond ((not (plist-get row :queue-known)) "Next unavailable")
          (issue (or (plist-get issue :summary) (plist-get issue :key)))
          (t "Nothing queued"))))

(defun workbench-delivery--choice-warning (row)
  "Flag a nomination that left the verified queue in ROW."
  (when-let* ((key (plist-get row :previous-choice)))
    (concat "Check choice " key)))

(defun workbench-delivery--next-preview (row)
  "Lead with a displaced choice in ROW, then qualify a team suggestion."
  (concat (when-let* ((warning (workbench-delivery--choice-warning row)))
            (concat warning " · "))
          (when (and (plist-get row :queue-known) (plist-get row :candidates)
                     (not (or (plist-get row :feature) (plist-get row :next))))
            "Team queue · ")
          (workbench-delivery--next-label row)))

(defun workbench-delivery--allocation-warning (row)
  "Explain conflicting local planning or Jira parent evidence in ROW."
  (cond ((plist-get row :conflict) "Check allocation")
        ((plist-get row :mismatch) "Check Feature link")))

(defun workbench-delivery--row-label (row)
  "Distinguish work started in the plan from a change of Jira status in ROW."
  (let ((item (plist-get row :focus)) (flow (plist-get row :flow)))
    (cond ((workbench-delivery--allocation-warning row))
          ((and (plist-get row :pull-ready) (not (eq (plist-get row :state) 'unknown))) "Ready to pull")
          ((and (eq (plist-get row :state) 'empty)
                (seq-some (lambda (i) (and (plist-get i :also-assigned)
                                            (eq (plist-get i :state) 'active)))
                          (plist-get row :tickets)))
           "Other assigned work")
          ((not (eq (plist-get row :state) 'active))
           (workbench-delivery--label (plist-get row :state)))
          ((plist-get flow :outcome) "Local outcome")
          ((eq (plist-get item :state) 'next) "Started locally")
          ((eq (plist-get item :state) 'backlog) "Back in Backlog")
          (t "In progress"))))

(defun workbench-delivery--row-wip (row)
  "Format ROW capacity without presenting missing work as free capacity."
  (format "%s/%s" (if (eq (plist-get row :state) 'unknown) "?"
                    (plist-get row :wip))
          (plist-get (plist-get row :flow) :limit)))

(defun workbench-delivery--label (state)
  "Return a short text label for STATE, independently of colour."
  (pcase state
    ('done "Ready to pull") ('empty "Empty") ('next "Next for development")
    ('backlog "Backlog") ('active "In progress") (_ "Unavailable")))

(defun workbench-delivery--violation-count (model &optional tasks)
  "Report verified Story or TASKS violations, avoiding a false zero."
  (let ((n (length (plist-get model (if tasks :task-violations :violations)))))
    (if (if tasks (or (plist-get model :task-uncertain) (plist-get model :task-unknown))
          (or (plist-get model :uncertain) (plist-get model :unknown-starts)))
        (if (> n 0) (format "%d+" n) "—")
      (number-to-string n))))

(defun workbench-delivery--count-label (model source)
  "Return a measured count, explicit unknown or a lower bound for SOURCE."
  (let* ((field (pcase source (:wip :outside-count) (:due :due-count) (:recent :recent-count)))
         (value (plist-get model field)))
    (cond ((not (numberp value)) "—")
          ((memq source (plist-get model :limited)) (format "%s+" value))
          (t (number-to-string value)))))

(provide 'workbench-delivery-labels)
;;; delivery-labels.el ends here
