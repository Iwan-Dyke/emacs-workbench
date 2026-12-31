;;; workflows/delivery-model.el --- Workflow and team signals -*- lexical-binding: t; -*-

(require 'calendar)
(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'workbench-delivery-facts
         (expand-file-name "delivery-facts" (file-name-directory (macroexp-file-name))))
(require 'workbench-delivery-plan
         (expand-file-name "delivery-plan" (file-name-directory (macroexp-file-name))))
(defvar workbench-jira-team-name)
(defvar workbench-jira-team-wip-limit)
(defvar workbench-jira-status-wip)
(defvar workbench-delivery-story-types)
(defvar workbench-delivery-feature-types)
(declare-function workbench-jira-valid-key-p "../tools/jira")
(declare-function workbench-delivery--string "delivery-evidence")
(declare-function workbench-delivery--get "delivery-evidence")
(defvar workbench-jira-refresh-interval)
(declare-function workbench-delivery--time "delivery-evidence")

(declare-function workbench-delivery--rows "delivery-data")
(declare-function workbench-delivery--index "delivery-data")
(declare-function workbench-delivery--ownership "delivery-ownership")

(declare-function workbench-delivery--feature "delivery-stories")
(declare-function workbench-delivery--todo-p "delivery-stories")
(declare-function workbench-delivery--pace "delivery-pace")
(declare-function workbench-delivery--weekdays "delivery-pace")
(declare-function workbench-delivery--task-map "delivery-tasks")
(declare-function workbench-delivery--report-rows "delivery-report")
(declare-function workbench-delivery--add-start "delivery-data")
(defvar workbench-delivery-time-zone)

(defun workbench-delivery--members (plan id field)
  "Select members of PLAN attached to ID through FIELD, the lead first.
Everyone else keeps their plan order."
  (let* ((members (cl-loop for person in (plist-get plan :people)
                           when (equal id (plist-get person field))
                           collect (plist-put (copy-sequence person) :label
                                              (workbench-delivery--display-name plan person))))
         (lead (plist-get (workbench-delivery--by-id (plist-get plan :flows) id) :lead)))
    (if-let* ((first (workbench-delivery--by-id members lead)))
        (cons first (delq first members))
      members)))

(defun workbench-delivery--latest-resolutions (data)
  "Index the last visible resolved ticket for each account in DATA.
This is a reference to Jira evidence, never a measure of participation."
  (let ((history (plist-get data :history)) (by-id (make-hash-table :test 'equal)))
    (when (and (plist-get history :fetched) (not (plist-get history :error)))
      (dolist (row (plist-get history :rows))
        (let* ((id (plist-get row :account-id)) (last (gethash id by-id)))
          (when (and id (or (not last) (> (plist-get row :time) (plist-get last :time))))
            (puthash id row by-id)))))
    by-id))

(defun workbench-delivery--assignments (data)
  "Group active records and latest resolutions by exact account in DATA."
  (list :known (workbench-delivery--known-p data :assigned)
        :latest (workbench-delivery--latest-resolutions data)
        :active (seq-group-by (lambda (issue) (plist-get issue :account-id))
                              (workbench-delivery--rows data :assigned))))

(defun workbench-delivery--assignment-note (issue family)
  "Label work outside FAMILY only when ISSUE provides enough evidence.
The CLI can omit parents, so also check the Feature's own Story list."
  (let ((parent (plist-get issue :parent)))
    (cond ((member (plist-get issue :key) family) nil)
          ((member (plist-get issue :type) workbench-delivery-feature-types) nil)
          ((and parent (member parent family)) nil)
          ((equal (plist-get issue :type) "Task") (and parent (concat "Parent " parent)))
          (parent (concat "Feature " parent))
          (t "not under this Feature"))))

(defun workbench-delivery--assigned-people (members feature assignments &optional keep)
  "Show MEMBERS' ASSIGNMENTS against FEATURE. Never match by name.
KEEP, when given, filters out tickets that belong to another workflow."
  (let ((family (and feature
                     (append (or (plist-get feature :keys) (list (plist-get feature :key)))
                             (cl-loop for group in '(:done :doing :todo :left)
                                      append (workbench-delivery--keys (plist-get feature group)))))))
    (cl-loop for person in members
             for id = (plist-get person :id)
             for account = (and (string-prefix-p "jira:" id) (substring id 5))
             for stories = (and account (cdr (assoc account (plist-get assignments :active))))
             collect
             (list :id id :name (or (plist-get person :label) (plist-get person :name))
                   :last-resolution (and account (gethash account (plist-get assignments :latest)))
                   :linked (and account t) :known (plist-get assignments :known)
                   :stories
                   (seq-sort-by
                    (lambda (s) (if (equal (plist-get s :status) workbench-jira-status-wip) 0 1))
                    #'< (cl-loop for issue in stories
                                 when (or (not keep) (funcall keep issue)) collect
                                 (plist-put (copy-sequence issue) :note
                                            (workbench-delivery--assignment-note issue family))))))))

(defcustom workbench-delivery-count-weekends nil
  "Include weekends in the workflow's last resolution age when non-nil."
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

(defun workbench-delivery--days-without (last today)
  "Count calendar dates after LAST through TODAY, both YYYY-MM-DD.
These are dates in the Jira zone already. Avoid converting them again
in the machine zone or comparing translated weekday names."
  (cl-flet ((count-to (date)
              (pcase-let* ((`(,y ,m ,d) (mapcar #'string-to-number (split-string date "-")))
                           (n (calendar-absolute-from-gregorian (list m d y))))
                (if workbench-delivery-count-weekends n (workbench-delivery--weekdays n)))))
    (max 0 (- (count-to today) (count-to last)))))

(defun workbench-delivery--delivery-state (members data &optional name names)
  "Summarise resolutions linked to MEMBERS in the history in DATA.
Include known state, reason, yesterday, recent rows and the last date.
Only members with a Jira account can be read. Nothing is matched by name.
With NAME and the live workflow NAMES, a resolution routed to another
workflow is left out and one routed to NAME is kept whoever resolved it."
  (let* ((history (plist-get data :history))
         (ids (cl-loop for p in members
                       for id = (plist-get p :id)
                       when (string-prefix-p "jira:" id) collect (substring id 5)))
         (routed (and name (seq-some (lambda (route) (string-equal-ignore-case (cdr route) name))
                                     workbench-delivery-workflow-routes)))
         (checked (or (plist-get data :checked) (float-time)))
         (today (workbench-delivery--date-of checked))
         (yesterday (workbench-delivery--previous-date checked)))
    (cond
     ((and (null ids) (not routed)) (list :known nil :reason 'unlinked))
     ((plist-get history :error) (list :known nil :reason 'unavailable))
     ((not (plist-get history :fetched)) (list :known nil :reason 'pending))
     (t
      (let* ((rows (workbench-delivery--distinct
                    (seq-filter (lambda (r)
                                  (let ((route (and names (workbench-delivery--route-name r names))))
                                    (if route (equal route name) (member (plist-get r :account-id) ids))))
                                (plist-get history :rows))))
             (last (car (seq-sort-by (lambda (r) (plist-get r :time)) #'> rows)))
             (last-date (and last (workbench-delivery--date-of (plist-get last :time)))))
        (list :known t :limited (plist-get history :limited)
              :yesterday (seq-filter (lambda (r) (equal yesterday (workbench-delivery--date-of
                                                                   (plist-get r :time))))
                                     rows)
              :recent (seq-filter (lambda (r) (> (plist-get r :time) (- checked (* 7 86400)))) rows)
              :last last :last-date last-date :today (equal last-date today)
              :days (and last-date (workbench-delivery--days-without last-date today))))))))

(defun workbench-delivery--held-features (members assignments)
  "Return active Features held by MEMBERS, in member and ASSIGNMENTS order."
  (let (out)
    (dolist (person members)
      (let ((id (plist-get person :id)))
        (when (string-prefix-p "jira:" id)
          (dolist (issue (cdr (assoc (substring id 5) (plist-get assignments :active))))
            (let ((key (plist-get issue :key)))
              (when (and (member (plist-get issue :type) workbench-delivery-feature-types)
                         (workbench-delivery--project-key-p key)
                         (workbench-delivery--feature-active-p issue)
                         (not (assoc key out)))
                (push (cons key (or (plist-get person :label) (plist-get person :name))) out)))))))
    (nreverse out)))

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
      (dolist (field '(:doing :done :left :unknown :todo :backlog))
        (setf (plist-get merged field)
              (workbench-delivery--distinct
               (cl-loop for o in objects append (copy-sequence (plist-get o field))))))
      merged))))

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

(defun workbench-delivery--project-feature (key data index)
  "Join KEY's family and the active assignment read from DATA and INDEX."
  (let* ((feature (workbench-delivery--feature key data))
         (held (seq-find (lambda (r) (equal (plist-get r :key) key))
                         (workbench-delivery--rows data :assigned)))
         (issue (workbench-delivery--issue data key index)))
    ;; A newer ticket read can supersede a family snapshot. Do not graft
    ;; an older transition onto a newer status, even on the same key.
    (let* ((source (cond ((and (plist-get issue :type) (plist-get issue :status)
                              (not (plist-get issue :unknown))) issue)
                         ((plist-get feature :status) feature)
                         (held held) (t feature)))
           (dated (workbench-delivery--add-start
                   (workbench-delivery--add-start (copy-sequence source) feature) held)))
      (dolist (field '(:type :summary :status :category :status-since :progress-since
                       :created :updated :comment-state :latest))
        (setf (plist-get feature field) (plist-get dated field))))
    (when (and (plist-get feature :type)
               (not (member (plist-get feature :type) workbench-delivery-feature-types)))
      (setf (plist-get feature :wrong-type) t
            (plist-get feature :complete) nil))
    (when (workbench-delivery--feature-active-p feature)
      (setf (plist-get feature :state) 'active
            (plist-get feature :pace) (unless (plist-get data :refresh-failed)
                                        (workbench-delivery--pace feature))))
    feature))

(defun workbench-delivery--capacity (features items people outcome)
  "Project one reservation per active Feature and parallel Story capacity.
FEATURES must have verified keys.  Group only direct Stories in ITEMS by
those keys. Standalone work and a local OUTCOME keep their own slots.
PEOPLE includes home and supporting participants, never Jira assignees."
  (let* ((keys (workbench-delivery--keys features))
         (slots (workbench-delivery--keys
                 (seq-filter #'workbench-delivery--feature-active-p features)))
         (limit (length (delete-dups (mapcar (lambda (p) (plist-get p :id)) people))))
         stories)
    (dolist (issue (workbench-delivery--distinct items))
      (unless (or (eq (plist-get issue :state) 'done) (workbench-delivery--task-p issue))
        (let ((story (member (plist-get issue :type) workbench-delivery-story-types))
              (parent (plist-get issue :parent)))
          (push (if (and story (member parent keys)) parent (plist-get issue :key)) slots)
          (when (and story (memq (plist-get issue :state) '(active next)))
            (push issue stories)))))
    (let ((count (+ (if outcome 1 0) (length (delete-dups slots)))))
      (list :wip count :story-limit limit :story-count (length stories)
            :story-excess (> (length stories) limit)
            :open-stories (nreverse stories)))))

(defun workbench-delivery--workflow-rows (plan flows data index ready)
  "Join the active FLOWS of PLAN to one snapshot of DATA, INDEX and READY.
Collect all claims before offering any queue choices. An explicit Feature
link wins over a home assignment regardless of workflow display order."
  (let ((explicit (mapcar (lambda (f) (plist-get f :feature)) flows))
        (claims (make-hash-table :test 'equal))
        (reserved (cl-loop for f in flows append (plist-get f :items)))
        (assignments (workbench-delivery--assignments data))
        allocations)
    (dolist (flow flows)
      (let* ((id (plist-get flow :id))
             (members (workbench-delivery--members plan id :home))
             (held (workbench-delivery--held-features members assignments))
             (link (plist-get flow :feature))
             (entries (seq-remove (lambda (pair) (member (car pair) explicit)) held)))
        (dolist (key (delq nil (cons link (cons (plist-get flow :next) (mapcar #'car held)))))
          (puthash key (if (equal id (gethash key claims id)) id 'shared) claims))
        (when link (push (cons link 'explicit) entries))
        (push (list :flow flow :members members :features entries
                    :support (workbench-delivery--members plan id :support))
              allocations)))
    ;; A routed ticket is only ever offered to its own workflow.
    (when workbench-delivery-workflow-routes
      (let ((names (mapcar (lambda (f) (plist-get f :name)) flows)))
        (dolist (issue (append ready (plist-get (plist-get data :families) :rows)))
          (when-let* ((name (workbench-delivery--route-name issue names))
                      (flow (seq-find (lambda (f) (equal name (plist-get f :name))) flows)))
            (puthash (plist-get issue :key) (plist-get flow :id) claims)))))
    (let ((queue (list :ready ready :reserved reserved :claims claims
                       :names (mapcar (lambda (f) (plist-get f :name)) flows))))
      (mapcar (lambda (allocation) (workbench-delivery--workflow allocation data index queue assignments))
              (nreverse allocations)))))

(defun workbench-delivery--candidates (id features active queue data index)
  "Offer Next work to ID in source order, respecting other workflows' claims.
Use the family read in DATA for linked FEATURES, otherwise the team QUEUE.
INDEX joins ticket details and ACTIVE keys include planned local starts."
  (let ((claims (plist-get queue :claims))
        (taken (append active (plist-get queue :reserved))))
    (cl-flet ((elsewhere (key) (not (equal id (gethash key claims id)))))
      (if features
          (cl-loop for child in (plist-get (plist-get data :families) :rows)
                   for key = (plist-get child :key)
                   for issue = (and (member (plist-get child :parent) features)
                                    (not (member key taken)) (not (elsewhere key))
                                    (workbench-delivery--todo-p child)
                                    (or (member (plist-get child :type) workbench-delivery-story-types)
                                        (workbench-delivery--task-p child))
                                    (workbench-delivery--issue data key index))
                   when (eq (plist-get issue :state) 'next) collect issue)
        (seq-remove (lambda (issue)
                      (let ((key (plist-get issue :key)))
                        (or (member key taken) (elsewhere key)
                            (elsewhere (plist-get issue :parent)))))
                    (plist-get queue :ready))))))

(defun workbench-delivery--workflow (allocation data index queue assignments)
  "Project ALLOCATION using DATA, INDEX, QUEUE and ASSIGNMENTS."
  (let* ((flow (plist-get allocation :flow))
         (id (plist-get flow :id))
         (entries (plist-get allocation :features))
         (feature-keys (mapcar #'car entries))
         (feature-objects (mapcar (lambda (key) (workbench-delivery--project-feature key data index))
                                  feature-keys))
         (feature (workbench-delivery--merge-features feature-objects entries))
         (family-ok (or (not feature) (plist-get feature :complete)))
         (planned (plist-get flow :items))
         (active (workbench-delivery--keys (plist-get feature :doing)))
         (foreign (seq-difference (plist-get queue :reserved) planned #'equal))
         (conflict (seq-intersection active foreign #'equal))
         (doing (seq-difference active conflict #'equal))
         (keys (delete-dups (append planned (copy-sequence doing))))
         (issues (mapcar (lambda (key) (workbench-delivery--issue data key index)) keys))
         (open (seq-remove (lambda (i) (eq (plist-get i :state) 'done)) issues))
         (local (plist-get flow :outcome))
         (current-done (and (not open) (or issues (plist-get feature :done))))
         (members (plist-get allocation :members))
         (support (plist-get allocation :support))
         (capacity (workbench-delivery--capacity feature-objects open (append members support) local))
         (wip (plist-get capacity :wip))
         (state (cond ((or (not family-ok) conflict) 'unknown)
                      ((and (not (plist-get assignments :known))
                            (seq-some (lambda (p) (string-prefix-p "jira:" (plist-get p :id))) members))
                       'unknown)
                      ((seq-some (lambda (i) (eq (plist-get i :state) 'unknown)) open) 'unknown)
                      ((and (not (or open local)) (plist-get feature :unknown)) 'unknown)
                      ((or open local (> wip 0)) 'active)
                      ((not (workbench-delivery--known-p data :wip)) 'unknown)
                      ((or issues (plist-get feature :done)) 'done)
                      (t 'empty)))
         (candidates (workbench-delivery--candidates id feature-keys keys queue data index))
         ;; A nomination can move in Jira before the next stand-up. Show the
         ;; remaining ranked choices without rewriting the local agreement.
         (choice (plist-get flow :next))
         (agreed (and choice (seq-find (lambda (i) (equal choice (plist-get i :key)))
                                       candidates)))
         (name (plist-get flow :name))
         (names (plist-get queue :names))
         (delivered (workbench-delivery--delivery-state members data name names))
         (queue-known (and family-ok (workbench-delivery--known-p data :next)))
         (scope (append keys (workbench-delivery--keys (plist-get feature :done))
                        (workbench-delivery--keys (plist-get feature :left))))
         (yesterday (and family-ok (workbench-delivery--known-p data :yesterday)
                         (seq-filter (lambda (i) (member (plist-get i :key) scope))
                                     (workbench-delivery--rows data :yesterday)))))
    (append
     capacity
     (list :id id :flow flow :state state :focus (or (car open) (car issues)) :items issues
          :tasks nil :tasks-known nil :task-count 0 :task-excess nil
          :tickets nil :report nil :type-violations nil
          :pull-ready (and current-done (not local) queue-known candidates t)
          :feature feature
          :conflict conflict
          :mismatch (and feature (seq-some (lambda (item)
                                             (and (not (workbench-delivery--task-p item))
                                                  (plist-get item :parent)
                                                  (not (member (plist-get item :parent)
                                                               feature-keys)))) open))
          :feature-keys feature-keys
          :features entries
          :feature-objects feature-objects
          :feature-warning (and (cdr feature-keys) t)
          :members members
          :assigned (workbench-delivery--assigned-people
                     members feature assignments
                     (lambda (issue) (member (workbench-delivery--route-name issue names) (list nil name))))
          :delivered delivered
          :support support
          :yesterday-known (or (plist-get delivered :known)
                               (and family-ok (workbench-delivery--known-p data :yesterday)
                                    (not (memq :yesterday (plist-get data :limited)))))
          :yesterday (workbench-delivery--distinct
                      (append yesterday (plist-get delivered :yesterday)))
          :events (workbench-delivery--events
                   issues (workbench-delivery--previous-date (plist-get data :checked)))
          :queue-known queue-known
          :previous-choice (and queue-known (not agreed) choice)
          :candidates candidates :next agreed))))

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

(defun workbench-delivery--model (plan data)
  "Compute the same decision signals for Canvas, tree and text from PLAN and DATA."
  (let* ((index (workbench-delivery--index data))
         (flows (workbench-delivery--flows plan))
         (ready (cl-loop for row in (workbench-delivery--distinct
                                      (workbench-delivery--rows data :next))
                         for key = (plist-get row :key)
                         when (eq (car (gethash key index)) :next)
                         collect (workbench-delivery--issue data key index)))
         (rows (workbench-delivery--workflow-rows plan flows data index ready))
         (ownership (workbench-delivery--ownership rows data))
         (task-map (workbench-delivery--task-map rows data index ownership))
         (reports (workbench-delivery--report-rows rows data index ownership))
         (stories (cl-loop for row in rows append (copy-sequence (plist-get row :open-stories))))
         (items (workbench-delivery--distinct
                 (cl-loop for row in rows append (copy-sequence (plist-get row :items)))))
         (assigned (append (workbench-delivery--keys items)
                           (cl-loop for row in reports
                                    append (cl-loop for i in (plist-get row :tickets)
                                                    unless (plist-get i :also-assigned)
                                                    collect (plist-get i :key)))
                           (cl-loop for row in rows append (workbench-delivery--keys (plist-get row :tasks)))
                           (cl-loop for row in rows append (copy-sequence (plist-get row :feature-keys)))))
         (wip (cl-loop for row in rows sum (plist-get row :wip)))
         (active (cl-count-if (lambda (row) (> (plist-get row :wip) 0)) rows))
         (capacity (cl-loop for f in flows sum (plist-get f :limit)))
         (free (seq-remove (lambda (p) (or (plist-get p :home) (plist-get p :support)))
                           (plist-get plan :people)))
         (uncertain (or (not (workbench-delivery--known-p data :wip))
                        (seq-some (lambda (row) (eq (plist-get row :state) 'unknown)) rows))))
    (cl-labels ((slice (field) (workbench-delivery--distinct (workbench-delivery--rows data field)))
                (known (q) (workbench-delivery--known-p data q)))
      (let ((due (slice :due)) (recent (slice :recent))
            (outside (cl-loop for ticket in (slice :wip) for key = (plist-get ticket :key)
                              when (and (eq (car (gethash key index)) :wip)
                                        (not (member key assigned)))
                              collect (workbench-delivery--issue data key index))))
        (append
         task-map
         (list :name (or workbench-jira-team-name "Team delivery")
              :rows reports :active active
              :type-violations (cl-loop for row in reports
                                        append (copy-sequence (plist-get row :type-violations)))
              :wip wip :capacity capacity
              :feature-exceptions (cl-count-if (lambda (r) (plist-get r :feature-warning)) rows)
              :limited (plist-get data :limited)
              :team-limit (or workbench-jira-team-wip-limit capacity) :free free
              :decisions (seq-filter (lambda (i) (workbench-delivery--note i :decision)) items)
              :dependencies (seq-filter (lambda (i) (workbench-delivery--note i :dependency)) items)
              :violations (seq-filter (lambda (i) (eq (plist-get (plist-get i :pace) :band) 'violation))
                                      stories)
              :unknown-starts (seq-filter (lambda (i) (eq (plist-get (plist-get i :pace) :band) 'unknown))
                                          stories)
              :over-range (cl-loop for row in rows
                                   append (seq-filter
                                           (lambda (f) (eq (plist-get (plist-get f :pace) :band) 'over-range))
                                           (plist-get row :feature-objects)))
              :stale (seq-filter #'workbench-delivery--stale-p
                                 (workbench-delivery--distinct (append items (plist-get task-map :tasks))))
              :outside outside :outside-count (and (known :wip) (not uncertain) (length outside))
              :due due :due-count (and (known :due) (length due))
              :recent recent :recent-count (and (known :recent) (length recent))
              :ready ready :ready-known (known :next) :uncertain uncertain
              :partial (or (not (plist-get data :last-good)) (plist-get data :failures)
                           (plist-get data :refresh-failed)
                           (> (- (float-time) (plist-get data :last-good))
                              workbench-jira-refresh-interval))
              :freshness (workbench-delivery--freshness data)))))))

(provide 'workbench-delivery-model)
;;; delivery-model.el ends here
