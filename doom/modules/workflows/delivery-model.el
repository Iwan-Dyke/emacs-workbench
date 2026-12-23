;;; workflows/delivery-model.el --- Workflow and team signals -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(defvar workbench-jira-team-name)
(defvar workbench-jira-team-wip-limit)
(defvar workbench-jira-status-wip)
(defvar workbench-jira-status-backlog)
(defvar workbench-delivery-story-types)
(defvar workbench-delivery-feature-types)
(defvar workbench-jira-project)
(defvar workbench-delivery--history-days)
(declare-function workbench-delivery--string "delivery-evidence")
(declare-function workbench-delivery--get "delivery-evidence")
(defvar workbench-delivery-fields)
(defvar workbench-jira-status-done)
(defvar workbench-jira-refresh-interval)
(defvar workbench-jira-stale-days)
(declare-function workbench-cc-canvas--column-name "command-centre-canvas-model")
(declare-function workbench-delivery--time "delivery-evidence")
(declare-function workbench-delivery--flows "delivery-plan")
(declare-function workbench-delivery--display-name "delivery-plan")
(declare-function workbench-delivery--rows "delivery-data")
(declare-function workbench-delivery--index "delivery-data")
(declare-function workbench-jira-error-p "../tools/jira")

(declare-function workbench-delivery--feature "delivery-stories")
(declare-function workbench-delivery--story-group "delivery-stories")
(declare-function workbench-delivery--todo-p "delivery-stories")
(declare-function workbench-delivery--over-day-p "delivery-stories")

(defun workbench-delivery--age (date)
  "Return whole elapsed days since Jira DATE. Reject absent or future data."
  (when-let* ((stamp (workbench-delivery--time date))
              (elapsed (- (float-time) stamp))
              ((>= elapsed 0)))
    (floor elapsed 86400)))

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

(defun workbench-delivery--marker (issue &optional omit-age)
  "Prioritise recorded evidence and the one-day marker for ISSUE.
Use OMIT-AGE when the creation age is already shown separately."
  (let ((note (cond ((workbench-delivery--note issue :decision) "Decision note")
                    ((workbench-delivery--note issue :dependency) "Dependency")
                    ((plist-get issue :unavailable) "Partial")))
        (age (when (and (not omit-age) (plist-get issue :over-day)) ">24h old")))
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

(defun workbench-delivery--issue-state (issue)
  "Return the delivery stage of ISSUE based solely on the source."
  (let ((status (plist-get issue :status)))
    (cond
     ((plist-get issue :unknown) 'unknown)
     ((or (equal (plist-get issue :category) "done")
          (equal status workbench-jira-status-done)) 'done)
     ((equal status workbench-jira-status-wip) 'active)
     ((equal status workbench-jira-status-backlog) 'backlog)
     ((workbench-delivery--todo-p issue) 'next)
     ((member (plist-get issue :type) workbench-delivery-story-types)
      (pcase (workbench-delivery--story-group issue)
        ('doing 'active) ('done 'done) (_ 'unknown)))
     (t 'unknown))))

(defun workbench-delivery--issue (data key &optional index)
  "Join Jira KEY in DATA to its fields without creating an assignment.
INDEX is an optional index of the most recent queue observations."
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
                                          (and queue (workbench-cc-canvas--column-name queue)))
            (plist-get issue :summary) (or (plist-get issue :summary)
                                           (plist-get row :summary) (plist-get detail :summary))
            (plist-get issue :state) (workbench-delivery--issue-state issue))
      (when (or (plist-get data :refresh-failed) (plist-get detail :unavailable))
        (setf (plist-get issue :comment-state) 'unavailable
              (plist-get issue :comments) (plist-get detail :comments)
              (plist-get issue :latest) nil))
      (let ((e (plist-get issue :evidence)))
        (setf (plist-get issue :over-day)
              (and (member (plist-get issue :type) workbench-delivery-story-types)
                   (not (memq (plist-get issue :state) '(done unknown)))
                   (workbench-delivery--over-day-p (plist-get issue :created)))
              (plist-get issue :prepared)
              (and fresh (memq queue '(:next :todo)) (eq (plist-get issue :state) 'next)
                   (when-let* ((checked (plist-get data :checked)))
                     (<= (- (float-time) checked) workbench-jira-refresh-interval))
                   (workbench-delivery--signal e :value)
                   (workbench-delivery--signal e :acceptance) t)))
      issue)))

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
          ('empty "No current work")
          ('done "Choose the next Story")
          (_ "Current work unavailable")))))

(defun workbench-delivery--members (plan id field)
  "Select members of PLAN attached to ID through FIELD, the lead first.
Everyone else keeps their plan order."
  (let* ((members (cl-loop for person in (plist-get plan :people)
                           when (equal id (plist-get person field))
                           collect (plist-put (copy-sequence person) :label
                                              (workbench-delivery--display-name plan person))))
         (lead (and (eq field :home)
                    (plist-get (seq-find (lambda (f) (equal (plist-get f :id) id))
                                         (plist-get plan :flows))
                               :lead))))
    (if-let* ((first (and lead (seq-find (lambda (p) (equal (plist-get p :id) lead)) members))))
        (cons first (seq-remove (lambda (p) (eq p first)) members))
      members)))

(defun workbench-delivery--assigned-people (members feature data)
  "Group active work in DATA under MEMBERS by exact Jira account ID.
Work outside FEATURE is tagged and still listed. jira-cli omits the parent
on a search, so membership comes from the Feature's own Story list and a
parent is named only when one was returned. Members without a Jira account
stay name-only and are never matched by name."
  (let* ((known (workbench-delivery--known-p data :assigned))
         (rows (workbench-delivery--rows data :assigned))
         (family (delq nil (append (or (plist-get feature :keys) (list (plist-get feature :key)))
                                   (workbench-delivery--keys (plist-get feature :done))
                                   (workbench-delivery--keys (plist-get feature :doing))
                                   (workbench-delivery--keys (plist-get feature :todo))
                                   (workbench-delivery--keys (plist-get feature :left))))))
    (mapcar
     (lambda (person)
       (let* ((id (plist-get person :id))
              (account (and (string-prefix-p "jira:" id) (substring id 5)))
              (stories (and account
                            (seq-filter (lambda (s) (equal (plist-get s :account-id) account)) rows))))
         (list :id id :name (or (plist-get person :label) (plist-get person :name))
               :delivered (workbench-delivery--delivery-state (list person) data)
               :linked (and account t) :known known
               :stories
               (seq-sort-by
                (lambda (s) (if (equal (plist-get s :status) workbench-jira-status-wip) 0 1))
                #'< (mapcar (lambda (s)
                              (let ((parent (plist-get s :parent)))
                                (plist-put (copy-sequence s) :note
                                           (cond ((member (plist-get s :key) family) nil)
                                                 ;; A Feature sits above Stories, so it is never "under" one.
                                                 ((member (plist-get s :type) workbench-delivery-feature-types) nil)
                                                 ((and parent (member parent (or (plist-get feature :keys)
                                                                                 (list (plist-get feature :key)))))
                                                  nil)
                                                 (parent (concat "Feature " parent))
                                                 (t "not under this Feature")))))
                            stories)))))
     members)))

(defun workbench-delivery--assigned-summary (row)
  "Summarise active work assigned to the home members of ROW, or nil."
  (when-let* ((people (plist-get row :assigned)))
    (if (not (plist-get (car people) :known))
        "Assigned Stories unavailable"
      (mapconcat
       (lambda (p)
         (let ((stories (plist-get p :stories)) (name (plist-get p :name)))
           (cond ((not (plist-get p :linked)) (format "%s  link a Jira account" name))
                 ((null stories) (format "%s  no active work" name))
                 (t (format "%s  %s%s" name
                            (mapconcat (lambda (s) (plist-get s :key)) (seq-take stories 2) ", ")
                            (if (cddr stories) (format "  +%d" (- (length stories) 2)) ""))))))
       people "     ·     "))))

(defcustom workbench-delivery-count-weekends nil
  "Count Saturdays and Sundays as days without a delivery when non-nil."
  :type 'boolean :group 'workbench)

(defun workbench-delivery--history-rows (json)
  "Read resolved issues from a Jira search reply JSON, keeping only valid rows."
  (when (hash-table-p json)
    (let (rows)
      (seq-doseq (issue (or (gethash "issues" json) []))
        (when (hash-table-p issue)
          (let* ((fields (gethash "fields" issue))
                 (key (gethash "key" issue))
                 (assignee (and (hash-table-p fields) (gethash "assignee" fields)))
                 (stamp (and (hash-table-p fields) (gethash "resolutiondate" fields)))
                 (time (workbench-delivery--time stamp))
                 (account (and (hash-table-p assignee) (gethash "accountId" assignee))))
            (when (and (workbench-jira-valid-key-p key) time (stringp account))
              (push (list :key key :account-id account :time time :resolved stamp
                          :summary (workbench-delivery--string (gethash "summary" fields))
                          :type (workbench-delivery--string
                                 (workbench-delivery--get (gethash "issuetype" fields) "name"))
                          :status "Done" :owner (workbench-delivery--string
                                                 (and (hash-table-p assignee)
                                                      (gethash "displayName" assignee))))
                    rows)))))
      (nreverse rows))))

(defun workbench-delivery--held-rows (json)
  "Read assigned Features from a Jira search reply JSON, keeping only valid rows."
  (when (hash-table-p json)
    (let (rows)
      (seq-doseq (issue (or (gethash "issues" json) []))
        (when (hash-table-p issue)
          (let* ((fields (gethash "fields" issue)) (key (gethash "key" issue))
                 (assignee (and (hash-table-p fields) (gethash "assignee" fields)))
                 (account (and (hash-table-p assignee) (gethash "accountId" assignee))))
            (when (and (workbench-jira-valid-key-p key) (stringp account))
              (push (list :key key :account-id account :type "Feature"
                          :summary (workbench-delivery--string (gethash "summary" fields))
                          :status (workbench-delivery--string
                                   (workbench-delivery--get (gethash "status" fields) "name"))
                          :owner (workbench-delivery--string (gethash "displayName" assignee)))
                    rows)))))
      (nreverse rows))))

(defun workbench-delivery--date-of (time)
  "Return the calendar date of TIME in the configured zone as YYYY-MM-DD."
  (format-time-string "%F" (seconds-to-time time) workbench-delivery-time-zone))

(defun workbench-delivery--days-without (last today)
  "Count days after date LAST up to and including TODAY, as YYYY-MM-DD strings.
Weekends are skipped unless `workbench-delivery-count-weekends' is set."
  (let* ((zone workbench-delivery-time-zone)
         (start (decode-time (date-to-time (concat last " 12:00:00")) zone))
         (count 0))
    (cl-loop for step from 1 to 400
             for day = (encode-time 0 0 12 (+ (nth 3 start) step) (nth 4 start) (nth 5 start) zone)
             for date = (format-time-string "%F" day zone)
             until (string> date today)
             do (when (or workbench-delivery-count-weekends
                          (not (member (format-time-string "%a" day zone) '("Sat" "Sun"))))
                  (cl-incf count)))
    count))

(defun workbench-delivery--delivery-state (members data)
  "Summarise what MEMBERS delivered, from the history in DATA.
Return (:known BOOL :reason SYMBOL :yesterday ROWS :recent ROWS :last ROW :days N).
Only members with a Jira account can be read. Nothing is matched by name."
  (let* ((history (plist-get data :history))
         (ids (cl-loop for p in members
                       for id = (plist-get p :id)
                       when (string-prefix-p "jira:" id) collect (substring id 5)))
         (checked (or (plist-get data :checked) (float-time)))
         (today (workbench-delivery--date-of checked))
         (yesterday (workbench-delivery--previous-date checked)))
    (cond
     ((null ids) (list :known nil :reason 'unlinked))
     ((plist-get history :error) (list :known nil :reason 'unavailable))
     ((not (plist-get history :fetched)) (list :known nil :reason 'pending))
     (t
      (let* ((rows (seq-filter (lambda (r) (member (plist-get r :account-id) ids))
                               (plist-get history :rows)))
             (last (car (seq-sort-by (lambda (r) (plist-get r :time)) #'> rows)))
             (last-date (and last (workbench-delivery--date-of (plist-get last :time)))))
        (list :known t :limited (plist-get history :limited)
              :yesterday (seq-filter (lambda (r) (equal yesterday (workbench-delivery--date-of
                                                                   (plist-get r :time))))
                                     rows)
              :recent (seq-filter (lambda (r) (> (plist-get r :time) (- checked (* 7 86400)))) rows)
              :last last :last-date last-date
              :days (and last-date (workbench-delivery--days-without last-date today))))))))

(defun workbench-delivery--days-text (state)
  "Say how long STATE's people have gone without a delivery."
  (cond ((null (plist-get state :last))
         (format "none in %d days" workbench-delivery--history-days))
        ((zerop (plist-get state :days)) "delivered today")
        (t (format "%d %sday%s since %s" (plist-get state :days)
                   (if workbench-delivery-count-weekends "" "working ")
                   (if (= 1 (plist-get state :days)) "" "s")
                   (plist-get (plist-get state :last) :key)))))

(defun workbench-delivery--person-delivery-text (person)
  "Return (TEXT . TONE) for one PERSON's deliveries, or nil when unknown."
  (let ((state (plist-get person :delivered)))
    (when (and state (plist-get state :known))
      (cond ((eql 0 (plist-get state :days)) (cons "delivered today" 'good))
            ((plist-get state :yesterday)
             (cons (format "delivered %d yesterday" (length (plist-get state :yesterday))) 'good))
            (t (cons (concat "nothing yesterday  ·  " (workbench-delivery--days-text state)) 'warn))))))

(defun workbench-delivery--delivery-summary (row)
  "Return (TEXT . TONE) saying who in ROW delivered yesterday, or nil.
TONE is good, warn or muted. Nothing is claimed while the history is unknown."
  (let* ((state (plist-get row :delivered))
         (people (seq-filter (lambda (p) (plist-get (plist-get p :delivered) :known))
                             (plist-get row :assigned)))
         (done (cl-count-if (lambda (p) (plist-get (plist-get p :delivered) :yesterday)) people)))
    (cond
     ((not state) nil)
     ((not (plist-get state :known))
      (pcase (plist-get state :reason)
        ('unavailable '("Delivery history unavailable" . muted))
        ('unlinked '("Link Jira accounts to see deliveries" . muted))))
     ((and people (= done (length people)))
      (cons (if (cdr people) "Everyone delivered yesterday" "Delivered yesterday") 'good))
     ((and people (> done 0))
      (cons (format "%d of %d delivered yesterday" done (length people)) 'warn))
     (t (cons (concat "Nothing yesterday  ·  " (workbench-delivery--days-text state)) 'warn)))))

(defun workbench-delivery--held-features (members data)
  "Return the Features MEMBERS are working on as (KEY . HOLDER), by account ID.
Only a Feature In Progress counts, whatever its project. One in To Do or Backlog
is not being worked on. If the read is unavailable, fall back to Features in
their active work, so the link never disappears with the network."
  (let* ((held (plist-get data :held))
         (full (and (plist-get held :fetched) (not (plist-get held :error))))
         (rows (if full (plist-get held :rows) (workbench-delivery--rows data :assigned)))
         out)
    (dolist (person members)
      (let ((id (plist-get person :id)))
        (when (string-prefix-p "jira:" id)
          (dolist (s rows)
            (when (and (equal (plist-get s :account-id) (substring id 5))
                       (member (plist-get s :type) workbench-delivery-feature-types)
                       ;; Rows from the fallback carry no status of their own.
                       (or (null (plist-get s :status)) (workbench-delivery--feature-active-p s))
                       (not (assoc (plist-get s :key) out)))
              (push (cons (plist-get s :key) (or (plist-get person :label) (plist-get person :name)))
                    out))))))
    (nreverse out)))

(defun workbench-delivery--flow-features (plan flow data &optional elsewhere)
  "Return (KEY . SOURCE) for every Feature of FLOW, linked by hand or held.
SOURCE is `explicit' or the holder's name. A held Feature that another workflow
links by hand, as listed in ELSEWHERE, belongs to that workflow only."
  (let* ((explicit (plist-get flow :feature))
         (held (workbench-delivery--held-features
                (workbench-delivery--members plan (plist-get flow :id) :home) data)))
    (append (and explicit (list (cons explicit 'explicit)))
            (cl-loop for (key . holder) in held
                     unless (or (equal key explicit) (member key elsewhere))
                     collect (cons key holder)))))

(defun workbench-delivery--merge-features (objects entries)
  "Merge Feature OBJECTS into one record. ENTRIES are (KEY . SOURCE) pairs.
One Feature is returned unchanged. Several carry `:multiple', an exception."
  (cond
   ((null objects) nil)
   ((null (cdr objects)) (plist-put (copy-sequence (car objects)) :source (cdar entries)))
   (t
    (let ((merged (list :key (plist-get (car objects) :key) :multiple t
                        :keys (mapcar (lambda (o) (plist-get o :key)) objects)
                        :summary (mapconcat (lambda (o)
                                              (format "%s %s" (plist-get o :key)
                                                      (or (plist-get o :summary) "")))
                                            objects "  ·  ")
                        :complete (cl-every (lambda (o) (plist-get o :complete)) objects)
                        :wrong-type (cl-some (lambda (o) (plist-get o :wrong-type)) objects)
                        :total (apply #'+ (mapcar (lambda (o) (or (plist-get o :total) 0)) objects)))))
      (dolist (field '(:doing :done :left :unknown :over-day :todo :backlog))
        (setf (plist-get merged field)
              (workbench-delivery--distinct
               (cl-loop for o in objects append (copy-sequence (plist-get o field))))))
      merged))))

(defun workbench-delivery--assigned-count (row)
  "Count active Stories assigned to the members of ROW, or nil when unknown."
  (let ((people (plist-get row :assigned)))
    (when (and people (plist-get (car people) :known))
      (cl-loop for p in people sum (length (plist-get p :stories))))))

(defun workbench-delivery--wip-label (row)
  "Format ROW's workflow WIP with the work its people actively hold in Jira."
  (let ((count (workbench-delivery--assigned-count row)))
    (concat "WIP  " (workbench-delivery--row-wip row)
            (when (and count (> count 0)) (format "   ·   %d active" count)))))

(defun workbench-delivery--ticket-card (issue &optional owner note)
  "Project ISSUE onto the fields a ticket card needs. OWNER and NOTE are optional."
  (list :key (plist-get issue :key) :type (plist-get issue :type)
        :status (plist-get issue :status) :summary (plist-get issue :summary)
        :owner (or owner (plist-get issue :assignee)) :updated (plist-get issue :updated)
        :note (or note (plist-get issue :note)) :over-day (plist-get issue :over-day)))

(defun workbench-delivery--workflow-cards (row)
  "Return ROW's ticket cards as (:active :next :done), each a list of cards.
Active work is what its people hold in Jira plus anything planned here."
  (let* (seen
         (take (lambda (card) (unless (member (plist-get card :key) seen)
                                (push (plist-get card :key) seen) card)))
         (active (delq nil
                       (append
                        (cl-loop for person in (plist-get row :assigned)
                                 append (mapcar (lambda (s)
                                                  (funcall take (workbench-delivery--ticket-card
                                                                 s (plist-get person :name))))
                                                (plist-get person :stories)))
                        (mapcar (lambda (i)
                                  (unless (eq (plist-get i :state) 'done)
                                    (funcall take (workbench-delivery--ticket-card i))))
                                (plist-get row :items)))))
         (chosen (plist-get (plist-get row :next) :key))
         (next (mapcar (lambda (i)
                         (workbench-delivery--ticket-card
                          i nil (and (equal chosen (plist-get i :key)) "Chosen")))
                       (plist-get row :candidates)))
         (done (workbench-delivery--distinct
                (mapcar #'workbench-delivery--ticket-card
                        (append (plist-get (plist-get row :feature) :done)
                                (plist-get (plist-get row :delivered) :recent))))))
    (list :active active :next next :done done)))

(defun workbench-delivery--people-label (row)
  "Summarise home and supporting people from a workflow ROW."
  (let* ((lead (plist-get (plist-get row :flow) :lead))
         (home (mapconcat (lambda (person)
                            (concat (or (plist-get person :label) (plist-get person :name))
                                    (when (equal lead (plist-get person :id)) " (lead)")))
                          (plist-get row :members) ", "))
         (support (mapconcat (lambda (person) (or (plist-get person :label) (plist-get person :name)))
                             (plist-get row :support) ", ")))
    (concat (if (string-empty-p home) "No members allocated" home)
            (unless (string-empty-p support) (concat "  ·  Support  " support)))))

(defun workbench-delivery--known-p (data queue)
  "A successful empty read of QUEUE in DATA is distinct from a failure."
  (and (plist-member data queue)
       (not (workbench-jira-error-p (plist-get data queue)))
       (not (plist-get data :refresh-failed))))

(defun workbench-delivery--keys (items)
  "Return the Jira keys of ITEMS in order."
  (mapcar (lambda (item) (plist-get item :key)) items))

(defcustom workbench-delivery-time-zone nil
  "Timezone for grouping issue updates and comments into calendar days.
Use an IANA name matching the Jira account, or nil for Emacs local time."
  :type '(choice (const nil) string) :group 'workbench)

(defun workbench-delivery--previous-date (checked)
  "Return the previous local calendar date relative to CHECKED, including DST."
  (let* ((zone workbench-delivery-time-zone)
         (date (decode-time (and checked (seconds-to-time checked)) zone)))
    (format-time-string "%F" (encode-time 0 0 12 (1- (nth 3 date)) (nth 4 date) (nth 5 date) zone)
                        zone)))

(defun workbench-delivery--events (items yesterday)
  "List only recorded comments or issue edits on ITEMS on YESTERDAY.
A last edit is a timestamp, never an inferred delivery or a claim of effort."
  (let (events)
    (cl-labels ((matches (stamp)
                  (and stamp (equal yesterday (format-time-string
                                                "%F" (seconds-to-time stamp)
                                                workbench-delivery-time-zone)))))
      (dolist (issue items)
        (let ((key (plist-get issue :key))
              (stamp (workbench-delivery--time (plist-get issue :updated)))
              (seen nil))
          (when (and (not (plist-get issue :unknown)) (not (plist-get issue :unavailable)))
            (when (memq (plist-get issue :comment-state) '(verified partial))
              (dolist (comment (last (plist-get issue :comments) 3))
                (when (matches (plist-get comment :stamp))
                  (setq seen t)
                  (push (cons key comment) events))))
            (when (and (not seen) (matches stamp))
              (push (cons key (list :stamp stamp)) events))))))
    (sort events (lambda (a b) (> (plist-get (cdr a) :stamp) (plist-get (cdr b) :stamp))))))

(defun workbench-delivery--feature-active-p (feature)
  "Return non-nil when FEATURE's own Jira status is an In Progress one."
  (let ((status (plist-get feature :status)))
    (and (stringp status)
         (or (equal status workbench-jira-status-wip)
             (string-match-p "Progress\\|Review" status)))))

(defun workbench-delivery--workflow (plan flow data index ready &optional reserved)
  "Project FLOW onto DATA. PLAN holds only local choices.
INDEX, READY and RESERVED ticket keys are shared across workflows.
A direct Story already planned elsewhere must never reserve two slots."
  (let* ((id (plist-get flow :id))
         (entries (workbench-delivery--flow-features
                   plan flow data
                   (cl-loop for f in (workbench-delivery--flows plan)
                            unless (equal (plist-get f :id) id)
                            when (plist-get f :feature) collect (plist-get f :feature))))
         (feature-keys (mapcar #'car entries))
         (feature-objects
          (mapcar (lambda (key)
                    (let ((object (workbench-delivery--feature key data))
                          (row (seq-find (lambda (r) (equal (plist-get r :key) key))
                                         (plist-get (plist-get data :held) :rows))))
                      ;; Another project's Feature has no Stories here. Keep its title and status.
                      (cond
                       ;; Another project's Feature has no Stories we can read. That is
                       ;; not a failed read, so it must not make the workflow unknown.
                       ((and workbench-jira-project
                             (not (string-prefix-p (concat workbench-jira-project "-") key)))
                        (list :key key :summary (plist-get row :summary) :status (plist-get row :status)
                              :foreign t :complete t :total 0))
                       (row
                        (cl-list* :summary (or (plist-get object :summary) (plist-get row :summary))
                                  :status (plist-get row :status)
                                  (cl-loop for (k v) on object by #'cddr
                                           unless (eq k :summary) append (list k v))))
                       (t object))))
                  feature-keys))
         (feature (workbench-delivery--merge-features feature-objects entries))
         (family-ok (or (not feature) (plist-get feature :complete)))
         (planned (plist-get flow :items))
         (active (workbench-delivery--keys (plist-get feature :doing)))
         (foreign (seq-difference reserved planned #'equal))
         (other-plans (cl-loop for f in (workbench-delivery--flows plan)
                               unless (equal (plist-get f :id) id)
                               append (delq nil (cons (plist-get f :next)
                                                     (mapcar #'car (workbench-delivery--flow-features
                                                                    plan f data))))))
         (conflict (seq-intersection active foreign #'equal))
         (doing (seq-difference active conflict #'equal))
         (keys (delete-dups (append planned (copy-sequence doing))))
         (issues (mapcar (lambda (key) (workbench-delivery--issue data key index)) keys))
         (open (seq-remove (lambda (i) (eq (plist-get i :state) 'done)) issues))
         (local (plist-get flow :outcome))
         (focus (or (car open) (car issues)))
         (wip (+ (length open) (if local 1 0)))
         ;; A Feature in progress is the workflow's one piece of work even before any
         ;; Story under it is started, so it counts as that item rather than adding to it.
         (features-active (cl-count-if #'workbench-delivery--feature-active-p feature-objects))
         (wip-display (max wip features-active))
         (state (cond ((or (not family-ok) conflict) 'unknown)
                      ((seq-some (lambda (i) (eq (plist-get i :state) 'unknown)) open) 'unknown)
                      ((and (not (or open local)) (plist-get feature :unknown)) 'unknown)
                      ((or open local) 'active)
                      ((> features-active 0) 'active)
                      ((not (workbench-delivery--known-p data :wip)) 'unknown)
                      ((or issues (plist-get feature :done)) 'done)
                      (t 'empty)))
         (candidates (if feature
                         (cl-loop for story in (plist-get feature :todo)
                                  for key = (plist-get story :key)
                                  for issue = (workbench-delivery--issue data key index)
                                  when (and (eq (plist-get issue :state) 'next)
                                            (not (member key keys)) (not (member key foreign))
                                            (not (member key other-plans)))
                                  collect issue)
                       (seq-remove (lambda (i) (let ((key (plist-get i :key)))
                                                (or (member key keys) (member key foreign)
                                                    (member key other-plans)
                                                    (member (plist-get i :parent) other-plans))))
                                   ready)))
         ;; A nomination can move in Jira before the next stand-up. Show the
         ;; remaining ranked choices without rewriting the local agreement.
         (choice (plist-get flow :next))
         (agreed (and choice (seq-find (lambda (i) (equal choice (plist-get i :key)))
                                       candidates)))
         (delivered (workbench-delivery--delivery-state
                     (workbench-delivery--members plan id :home) data))
         (queue-known (and family-ok (workbench-delivery--known-p data :next)))
         (scope (append keys (workbench-delivery--keys (plist-get feature :done))
                        (workbench-delivery--keys (plist-get feature :left))))
         (yesterday (and family-ok (workbench-delivery--known-p data :yesterday)
                         (seq-filter (lambda (i) (member (plist-get i :key) scope))
                                     (workbench-delivery--rows data :yesterday)))))
    (list :id id :flow flow :state state :focus focus :items issues :wip wip :wip-display wip-display
          :feature feature
          :observed (seq-difference doing planned #'equal)
          :conflict conflict
          :mismatch (and feature (seq-some (lambda (item)
                                             (and (plist-get item :parent)
                                                  (not (equal (plist-get item :parent)
                                                              feature-keys)))) open))
          :feature-keys feature-keys
          :features entries
          :feature-objects feature-objects
          :feature-warning (and (cdr feature-keys) t)
          :members (workbench-delivery--members plan id :home)
          :assigned (workbench-delivery--assigned-people
                     (workbench-delivery--members plan id :home) feature data)
          :delivered delivered
          :support (workbench-delivery--members plan id :support)
          :yesterday-known (or (plist-get delivered :known)
                               (and family-ok (workbench-delivery--known-p data :yesterday)
                                    (not (memq :yesterday (plist-get data :limited)))))
          :yesterday (workbench-delivery--distinct
                      (append yesterday (plist-get delivered :yesterday)))
          :events (workbench-delivery--events issues
                                               (workbench-delivery--previous-date (plist-get data :checked)))
          :queue-known queue-known
          :previous-choice (and queue-known (not agreed) choice)
          :candidates candidates :next agreed)))

(defun workbench-delivery--row-label (row)
  "Distinguish work started in the plan from a change of Jira status in ROW."
  (let ((item (plist-get row :focus)) (flow (plist-get row :flow)))
    (cond ((plist-get row :conflict) "Check allocation")
          ((not (eq (plist-get row :state) 'active))
           (workbench-delivery--label (plist-get row :state)))
          ((plist-get flow :outcome) "Local outcome")
          ((eq (plist-get item :state) 'next) "Started locally")
          ((eq (plist-get item :state) 'backlog) "Back in Backlog")
          (t "In progress"))))

(defun workbench-delivery--row-wip (row)
  "Format ROW capacity without presenting missing work as free capacity."
  (format "%s/%s" (if (eq (plist-get row :state) 'unknown) "?"
                    (or (plist-get row :wip-display) (plist-get row :wip)))
          (plist-get (plist-get row :flow) :limit)))

(defun workbench-delivery--branch (row)
  "Build the same ordered Story groups for both expandable views of ROW."
  (let* ((feature (plist-get row :feature))
         (current (plist-get row :items))
         (done (append (plist-get feature :done)
                       (seq-filter (lambda (i) (eq (plist-get i :state) 'done)) current))))
    (list (cons "Local start" (seq-filter (lambda (i) (eq (plist-get i :state) 'next)) current))
          (cons "In progress" (seq-filter (lambda (i) (eq (plist-get i :state) 'active)) current))
          (cons "Next" (and (plist-get row :queue-known) (plist-get row :candidates)))
          (cons "Done" (workbench-delivery--distinct done)))))

(defun workbench-delivery--label (state)
  "Return a short text label for STATE, independently of colour."
  (pcase state
    ('done "Ready to pull") ('empty "Empty") ('next "Next for development")
    ('backlog "Backlog") ('active "In progress") (_ "Unavailable")))

(defun workbench-delivery--distinct (rows)
  "Count a returned key at most once, retaining the order of ROWS."
  (cl-delete-duplicates (copy-sequence rows) :test #'equal
                        :key (lambda (row) (plist-get row :key)) :from-end t))

(defun workbench-delivery--freshness (data)
  "Return a conspicuous, factual freshness label for DATA."
  (let* ((last (plist-get data :last-good))
         (at (when last (format-time-string "%d %b %H:%M" (seconds-to-time last))))
         (problem (cond ((plist-get data :refresh-failed) "Refresh failed")
                        ((plist-get data :failures) "Partial data")
                        ((and last (> (- (float-time) last) workbench-jira-refresh-interval))
                         "Stale data"))))
    (cond (problem (concat problem "  ·  " (if at (concat "Last complete " at)
                                             "No complete refresh")))
          (at (concat "Updated " at))
          (t "Waiting for Jira"))))

(defun workbench-delivery--count-label (model source)
  "Return a measured count, explicit unknown or a lower bound for SOURCE."
  (let* ((field (pcase source (:wip :outside-count) (:due :due-count) (:recent :recent-count)))
         (value (plist-get model field)))
    (cond ((not (numberp value)) "—")
          ((memq source (plist-get model :limited)) (format "%s+" value))
          (t (number-to-string value)))))

(defun workbench-delivery--model (plan data)
  "Compute the same decision signals for Canvas, tree and text from PLAN and DATA."
  (let* ((index (workbench-delivery--index data))
         (flows (workbench-delivery--flows plan))
         (ready (cl-loop for row in (workbench-delivery--distinct
                                      (workbench-delivery--rows data :next))
                         for key = (plist-get row :key)
                         when (eq (car (gethash key index)) :next)
                         collect (workbench-delivery--issue data key index)))
         (reserved (cl-loop for flow in flows append (copy-sequence (plist-get flow :items))))
         (rows (mapcar (lambda (f) (workbench-delivery--workflow plan f data index ready reserved))
                       flows))
         (items (workbench-delivery--distinct
                 (cl-loop for row in rows append (copy-sequence (plist-get row :items)))))
         (assigned (append (workbench-delivery--keys items)
                           (cl-loop for row in rows append (copy-sequence (plist-get row :feature-keys)))))
         (wip (+ (cl-count-if (lambda (f) (plist-get f :outcome)) flows)
                 (cl-count-if-not (lambda (i) (eq (plist-get i :state) 'done)) items)))
         (active (cl-count-if (lambda (row) (> (or (plist-get row :wip-display) (plist-get row :wip)) 0)) rows))
         (capacity (cl-loop for f in flows sum (plist-get f :limit)))
         (free (seq-remove (lambda (p) (or (plist-get p :home) (plist-get p :support)))
                           (plist-get plan :people)))
         (uncertain (or (not (workbench-delivery--known-p data :wip))
                        (seq-some (lambda (row) (eq (plist-get row :state) 'unknown)) rows))))
    (cl-labels ((slice (field) (workbench-delivery--distinct (workbench-delivery--rows data field)))
                (known (q) (workbench-delivery--known-p data q)))
      (let ((outside (cl-loop for ticket in (slice :wip) for key = (plist-get ticket :key)
                              when (and (eq (car (gethash key index)) :wip)
                                        (not (member key assigned)))
                              collect (workbench-delivery--issue data key index))))
        (list :name (or workbench-jira-team-name "Team delivery")
              :rows rows :active active
              ;; The team figure adds only what a Feature in progress contributes beyond started work.
              :wip (+ wip (cl-loop for row in rows
                                   sum (max 0 (- (or (plist-get row :wip-display) 0)
                                                 (plist-get row :wip)))))
              :capacity capacity
              :feature-exceptions (cl-count-if (lambda (r) (plist-get r :feature-warning)) rows)
              :limited (plist-get data :limited)
              :team-limit (or workbench-jira-team-wip-limit capacity) :free free
              :decisions (seq-filter (lambda (i) (workbench-delivery--note i :decision)) items)
              :dependencies (seq-filter (lambda (i) (workbench-delivery--note i :dependency)) items)
              :over-day (workbench-delivery--distinct
                         (cl-loop for row in rows
                                  append (copy-sequence (plist-get (plist-get row :feature) :over-day))
                                  append (seq-filter (lambda (i) (plist-get i :over-day))
                                                     (plist-get row :items))))
              :stale (seq-filter #'workbench-delivery--stale-p items)
              :outside outside :outside-count (and (known :wip) (not uncertain) (length outside))
              :due (slice :due) :due-count (and (known :due) (length (slice :due)))
              :recent (slice :recent) :recent-count (and (known :recent) (length (slice :recent)))
              :ready ready :ready-known (known :next) :uncertain uncertain
              :partial (or (not (plist-get data :last-good)) (plist-get data :failures)
                           (plist-get data :refresh-failed)
                           (> (- (float-time) (plist-get data :last-good))
                              workbench-jira-refresh-interval))
              :freshness (workbench-delivery--freshness data))))))

(provide 'workbench-delivery-model)
;;; delivery-model.el ends here
