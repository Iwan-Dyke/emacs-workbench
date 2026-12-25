;;; workflows/delivery-data.el --- Bounded Jira reads and snapshot merge -*- lexical-binding: t; -*-

;; Loaded by the asynchronous Command Centre worker, without the UI or plan.
;; Use the existing CLI and scoped Cloud client.  No duplicate credentials.
(require 'cl-lib)
(require 'json)
(require 'seq)

(defvar workbench-jira-project)
(defvar workbench/profile)
(defvar workbench-delivery-story-types)
(defvar workbench-delivery-feature-types)
(declare-function workbench-delivery--worker-search "delivery-api")
(declare-function workbench-delivery--api-assigned "delivery-api")
(declare-function workbench-delivery--api-starts "delivery-api")
(defvar workbench-jira-status-wip)
(defvar workbench-jira-status-backlog)
(defvar workbench-jira-status-done)
(defvar workbench-jira-user)
(defvar workbench-jira-team-id)
(defvar workbench-jira-refresh-interval)
(defvar workbench-delivery-headings)
(defvar workbench-delivery-fields)
(declare-function workbench-cc--collect-jira-canvas "command-centre-data")
(declare-function workbench-jira--list "../tools/jira")
(declare-function workbench-jira--empty-query-p "../tools/jira")
(declare-function workbench-jira-error-p "../tools/jira")
(declare-function workbench-jira-valid-key-p "../tools/jira")
(declare-function workbench-shell-run "../tools/shell")
(declare-function workbench-delivery--parse-issue "delivery-evidence")
(declare-function workbench-delivery--families "delivery-stories")
(declare-function workbench-delivery--outline "delivery-stories")
(declare-function workbench-delivery--todo-p "delivery-stories")
(declare-function workbench-delivery--time "delivery-evidence")

(defcustom workbench-delivery-queue-order "Rank"
  "Jira order field for Next, ascending. Use a field available on your board."
  :type 'string :group 'workbench)

(defcustom workbench-delivery-ready-depth 12
  "How many Next items to inspect in the automatic evidence batch.
Chosen next tickets and current items have priority over this preview."
  :type 'integer :group 'workbench)

(defconst workbench-delivery--queues '(:backlog :next :wip :done))
(defconst workbench-delivery--sources
  '(:backlog :next :wip :done :due :recent :yesterday :assigned))

(defun workbench-delivery--query (clause order &optional ascending fields project-wide)
  "Fetch one scoped Jira queue matching CLAUSE, ordered by ORDER.
Use ASCENDING order on request. FIELDS selects columns. PROJECT-WIDE skips
the team filter when explicit local workflow keys already scope the query."
  (if (and workbench-jira-project (stringp order)
           (string-match-p "\\`[[:alnum:]_.-]+\\'" order))
      (workbench-jira--list
       (or fields '(:key :summary :assignee :updated))
       (append (list "-p" workbench-jira-project "--jql"
                     (concat (when (and workbench-jira-team-id (not project-wide))
                               (format "team = %s AND " (prin1-to-string workbench-jira-team-id)))
                             clause)
                     "--order-by" order)
               (when ascending '("--reverse"))))
    '(:error "Configure a project and Jira order field")))

(defun workbench-delivery--next-queue ()
  "Read ranked To Do work, explicitly separating the team's Backlog.
Using the category avoids JQL errors from aliases the project does not use."
  (let ((rows (workbench-delivery--query
               (format "statusCategory = \"To Do\" AND status != %s"
                       (prin1-to-string workbench-jira-status-backlog))
               workbench-delivery-queue-order t '(:key :summary :assignee :updated :status))))
    (cond ((workbench-jira-error-p rows) rows)
          ((seq-some (lambda (row) (string-blank-p (or (plist-get row :status) ""))) rows)
           '(:error "Jira status unavailable"))
          (t (seq-filter #'workbench-delivery--todo-p rows)))))

(defun workbench-delivery--resolved-window (current features window &optional keys-only)
  "Read WINDOW for CURRENT keys and children of FEATURES, optionally KEYS-ONLY.
Jira evaluates calendar boundaries in the authenticated user's timezone."
  (when (or current features)
    (workbench-delivery--query
     (concat window " AND ("
             (string-join
              (delq nil (list (when current (concat "key in (" (string-join current ",") ")"))
                              (when features (concat "parent in (" (string-join features ",") ")"))))
              " OR ")
             ")") "resolved" nil (when keys-only '(:key)) t)))

(defun workbench-delivery--completion-windows (current features families recent)
  "Date workflow completions even when jira-cli omits resolutiondate.
Keep the existing yesterday read. Only missing dates in FAMILIES can
require up to two more key-only searches, regardless of ticket count.
RECENT is team throughput and excludes subtasks and other teams."
  (let* ((yesterday (workbench-delivery--resolved-window
                     current features "resolved >= startOfDay(\"-1d\") AND resolved < startOfDay()"))
         (missing (cl-loop for row in (plist-get families :rows)
                           when (and (or (equal (plist-get row :status) workbench-jira-status-done)
                                         (equal (plist-get row :category) "done"))
                                     (not (member (plist-get row :type) workbench-delivery-feature-types))
                                     (not (workbench-delivery--time (plist-get row :resolved))))
                           collect (plist-get row :key))))
    (cl-labels ((exclude (rows)
                  (unless (workbench-jira-error-p rows)
                    (dolist (row rows) (setq missing (delete (plist-get row :key) missing))))))
      (exclude yesterday)
      (let ((today (when missing
                     (workbench-delivery--resolved-window
                      current features "resolved >= startOfDay() AND resolved <= now()" t))))
        (exclude today)
        (exclude recent)
        (list :yesterday yesterday :today today
              :workflow-week (when missing
                               (workbench-delivery--resolved-window
                                current features "resolved >= -7d AND resolved <= now()" t)))))))

(defun workbench-delivery--raw (args &optional kind)
  "Parse a read-only Jira query with ARGS.
KIND is full for one original issue, page for a paged search, nil otherwise.
Keep a verified empty page distinct from a failed read."
  (let ((reply (workbench-shell-run nil (cons "jira" args)
                                    (and (eq kind 'page) #'workbench-jira--empty-query-p))))
    (unless (workbench-jira-error-p reply)
      (condition-case nil
          (let ((json (if (and (eq kind 'page) (string-empty-p (cadr reply))) []
                        (json-parse-string (cadr reply) :object-type 'hash-table
                                           :array-type 'array :null-object nil :false-object nil))))
            (cond ((eq kind 'full) (workbench-delivery--parse-issue json t))
                  ((and (vectorp json) (eq kind 'page))
                   (vconcat (mapcar #'workbench-delivery--parse-issue json)))
                  ((vectorp json) (delq nil (mapcar #'workbench-delivery--parse-issue json)))))
        (error nil)))))

(defun workbench-delivery--assigned (accounts)
  "Read active work once for exact ACCOUNTS. Retain CLI-only installations."
  (let ((ids (seq-filter (lambda (id)
                           (and (stringp id) (string-match-p "\\`[A-Za-z0-9:_-]+\\'" id)))
                         (delete-dups (copy-sequence accounts)))))
    (when (and ids (equal workbench/profile "work"))
      (let* ((reply (and (<= (length ids) 30)
                         (workbench-delivery--worker-search #'workbench-delivery--api-assigned ids)))
             (issues (and (hash-table-p reply) (gethash "issues" reply))))
        (cond
         ;; The legacy CLI cannot project accountId. Only use its per-account
         ;; queries when the Cloud client is not configured, never after denial.
         ((eq reply 'configuration)
          (workbench-delivery--assigned-cli ids))
         ((or (not (vectorp issues)) (eq :false (gethash "isLast" reply))
              (gethash "nextPageToken" reply))
          '(:error "Assigned work unavailable or incomplete"))
         (t
          (let ((rows (mapcar #'workbench-delivery--parse-issue issues)))
            (if (cl-every (lambda (issue)
                            (and (member (plist-get issue :account-id) ids)
                                 (string-prefix-p (concat workbench-jira-project "-")
                                                  (plist-get issue :key))
                                 (plist-get issue :type)
                                 (equal "indeterminate" (plist-get issue :category))))
                          rows)
                rows
              '(:error "Assigned work could not be verified")))))))))

(defun workbench-delivery--assigned-cli (ids)
  "Read active work for exact IDS when only the CLI is configured."
  (let (rows failed)
    (dolist (id ids)
      (unless failed
        (let ((page (and workbench-jira-project
                         (workbench-delivery--raw
                          (list "issue" "list" "-p" workbench-jira-project "--raw" "--jql"
                                (format "assignee = %s AND statusCategory = \"In Progress\""
                                        (prin1-to-string id)))
                          'page))))
          (if (and page (< (length page) 100) (cl-every #'identity page))
              (dolist (story (append page nil))
                (push (plist-put (copy-sequence story) :account-id id) rows))
            (setq failed t)))))
    (cond (failed '(:error "Assigned tickets unavailable"))
          (ids (nreverse rows)))))

(defun workbench-delivery--open-tasks (families current assigned)
  "Read only open Tasks in scope, oldest first, in one bounded query.
Include team work, children of FAMILIES (including Stories), CURRENT
planning keys and active Tasks from ASSIGNED. Never use a display name."
  (let* ((valid (lambda (key)
                  (and (workbench-jira-valid-key-p key)
                       (string-prefix-p (concat workbench-jira-project "-") key))))
         (parents (seq-filter valid
                              (mapcar (lambda (i) (plist-get i :key))
                                      (plist-get families :rows))))
         (keys (delete-dups
                (seq-filter valid
                            (append current
                                    (unless (workbench-jira-error-p assigned)
                                      (cl-loop for i in assigned
                                               when (equal (plist-get i :type) "Task")
                                               collect (plist-get i :key)))))))
         (scope (delq nil
                      (list (when workbench-jira-team-id
                              (format "team = %s" (prin1-to-string workbench-jira-team-id)))
                            (when parents (format "parent in (%s)" (string-join parents ",")))
                            (when keys (format "key in (%s)" (string-join keys ",")))))))
    (cond
     ((not (equal workbench/profile "work")) nil)
     ((not (and scope workbench-jira-project)) '(:error "No Task scope available"))
     (t
      (let* ((query (format "issuetype = \"Task\" AND statusCategory != Done AND (%s)"
                            (string-join scope " OR ")))
             (page (workbench-delivery--raw
                    (list "issue" "list" "-p" workbench-jira-project "--raw" "--jql" query
                          "--order-by" "created" "--reverse" "--paginate" "0:100") 'page)))
        (if (and (vectorp page)
                 (cl-every (lambda (i) (and (funcall valid (plist-get i :key))
                                            (equal (plist-get i :type) "Task")
                                            (plist-get i :status)
                                            (not (equal (plist-get i :category) "done"))
                                            (not (equal (plist-get i :status) workbench-jira-status-done))))
                           page))
            (append page nil)
          '(:error "Open Tasks unavailable")))))))

(defun workbench-delivery--read-issue (key)
  "Fetch one original issue after a user selects KEY. Never called in a loop."
  (when (workbench-jira-valid-key-p key)
    (let ((result (workbench-delivery--raw (list "issue" "view" key "--raw") 'full)))
      (when (equal (plist-get result :key) key) result))))

(defun workbench-delivery--rows (data field)
  "Return verified rows from DATA for FIELD only."
  (let ((rows (plist-get data field)))
    (unless (workbench-jira-error-p rows) rows)))

(defun workbench-delivery--outlines (data)
  "Return scoped raw rows or their retained outlines from DATA."
  (append (plist-get (plist-get data :families) :rows)
          (workbench-delivery--rows data :tasks)))

(defun workbench-delivery--index (data)
  "Index issue keys in DATA by the last successful status query."
  (let ((table (make-hash-table :test 'equal)))
    (dolist (q workbench-delivery--queues)
      (dolist (row (workbench-delivery--rows data q))
        (puthash (plist-get row :key) (cons q row) table)))
    (dolist (story (workbench-delivery--outlines data))
      (let* ((key (plist-get story :key))
             (entry (gethash key table)))
        (if entry
            ;; Keep the precise Jira version from the family alongside the
            ;; later CSV observation, which only has whole seconds.
            (let ((compatible (workbench-delivery--consistent-p table story)))
              (puthash key (append entry (list :family-version (plist-get story :updated)
                                               :parent (plist-get story :parent)
                                               :type (plist-get story :type)
                                               :created (plist-get story :created))
                                   (when compatible (workbench-delivery--outline story))) table))
          (puthash key (cons (cond ((workbench-delivery--todo-p story) :todo)
                                   ((equal (plist-get story :type) "Task") :task)
                                   (t :story)) story) table))))
    table))

(defun workbench-delivery--signature (index key)
  "Return a version for KEY from the queue INDEX, or nil if unverified."
  (when-let* ((entry (gethash key index))
              (updated (plist-get (cdr entry) :updated))
              ((workbench-delivery--time updated)))
    ;; Jira's CSV clock can identify two different revisions by the same
    ;; second. Keep a change of type or parent from inheriting old policy.
    (let ((row (cdr entry)))
      (if (or (plist-get row :family-version) (memq (car entry) '(:story :task :todo)))
          (list (car entry) updated (plist-get row :family-version)
                (plist-get row :type) (plist-get row :parent))
        (cons (car entry) updated)))))

(defun workbench-delivery--consistent-p (index issue)
  "Check a family ISSUE against subsequent queue reads in INDEX.
Jira can move an issue during collection. Avoid reusing an earlier read
as verified evidence for a different queue."
  (let ((status (plist-get issue :status)))
    (pcase (car (gethash (plist-get issue :key) index))
      (:wip (equal status workbench-jira-status-wip))
      (:done (equal status workbench-jira-status-done))
      (:backlog (equal status workbench-jira-status-backlog))
      (:next (workbench-delivery--todo-p issue))
      (_ t))))

(defun workbench-delivery--timed-p (issue)
  "Return non-nil for in-progress Features and Stories in this project."
  (and (or (member (plist-get issue :type) workbench-delivery-feature-types)
           (member (plist-get issue :type) workbench-delivery-story-types))
       (equal workbench-jira-status-wip (plist-get issue :status))
       (string-prefix-p (concat workbench-jira-project "-") (plist-get issue :key))))

(defun workbench-delivery--batch (data current next known)
  "Fetch changed evidence in one request, prioritising CURRENT then NEXT.
KNOWN contains only verified update stamps, never text or assignments."
  (let* ((index (workbench-delivery--index data))
         (keys (delete-dups
                (append current
                        (cl-loop for story in (workbench-delivery--outlines data)
                                 when (equal workbench-jira-status-wip (plist-get story :status))
                                 collect (plist-get story :key))
                        next
                        (mapcar (lambda (row) (plist-get row :key))
                                (append (seq-take (workbench-delivery--rows data :next)
                                                  (max 0 workbench-delivery-ready-depth))
                                        (workbench-delivery--rows data :wip)
                                        (seq-take
                                         (seq-filter #'workbench-delivery--todo-p
                                                     (plist-get (plist-get data :families) :rows))
                                         (max 0 workbench-delivery-ready-depth)))))))
         (valid (seq-filter #'workbench-jira-valid-key-p keys))
         (changed (seq-remove
                   (lambda (key)
                     (when-let* ((stamp (workbench-delivery--signature index key)))
                       (equal stamp (cdr (assoc key known)))))
                   valid))
         (supplied (seq-filter (lambda (issue)
                                 (and (member (plist-get issue :key) changed)
                                      (workbench-delivery--consistent-p index issue)))
                               (workbench-delivery--outlines data)))
         (provided (mapcar (lambda (i) (plist-get i :key)) supplied))
         (missing (seq-remove (lambda (id) (member id provided)) changed))
         (requested (seq-take missing 100))
         (response (when (and requested workbench-jira-project)
                     (workbench-delivery--raw
                      (list "issue" "list" "-p" workbench-jira-project "--raw" "--jql"
                            (concat "key in (" (string-join requested ",") ")")))))
         (seen nil) results)
    (dolist (issue (append supplied response))
      (let ((key (plist-get issue :key)))
        (when (and (member key changed) (not (member key seen)))
          (push key seen)
          (push (cons key (plist-put issue :signature (workbench-delivery--signature index key)))
                results))))
    (list :wanted valid :requested changed :evidence results
          :deferred (nthcdr 100 missing)
          :missed (seq-remove (lambda (key) (member key seen)) requested))))

(defun workbench-delivery--same-status-version-p (a b)
  "Only combine A and B if they describe the same Jira version and status."
  (and (equal (plist-get a :key) (plist-get b :key))
       (plist-get a :status) (equal (plist-get a :status) (plist-get b :status))
       (when-let* ((updated (workbench-delivery--time (plist-get a :updated))))
         (equal updated (workbench-delivery--time (plist-get b :updated))))))

(defun workbench-delivery--add-start (issue source)
  "Add only a matching, dated In Progress start from SOURCE to ISSUE."
  (when (workbench-delivery--same-status-version-p issue source)
    (dolist (field '(:status-since :progress-since))
      (let ((date (plist-get source field)))
        (when (and (not (workbench-delivery--time (plist-get issue field)))
                   (workbench-delivery--time date))
          (setq issue (plist-put issue field date))))))
  issue)

(defun workbench-delivery--with-starts (batch current families assigned)
  "Enrich changed active work in BATCH from ASSIGNED or one scoped read.
Only CURRENT items and the workflow FAMILIES need clocks. Never send
Backlog, Next, completed or unrelated queue keys. Do not replace fields
or comments from another clock read, even when its revision is newer."
  (let ((scope (append current (mapcar (lambda (r) (plist-get r :key))
                                       (plist-get families :rows))))
        (people (unless (workbench-jira-error-p assigned) assigned))
        missing)
    (pcase-dolist (`(,key . ,issue) (plist-get batch :evidence))
      (when (and (member key scope)
                 (workbench-delivery--timed-p issue)
                 (not (or (workbench-delivery--time (plist-get issue :status-since))
                          (workbench-delivery--time (plist-get issue :progress-since)))))
        (let* ((held (seq-find (lambda (r) (equal key (plist-get r :key))) people))
               (row (workbench-delivery--add-start issue held)))
          (if (or (workbench-delivery--time (plist-get row :status-since))
                  (workbench-delivery--time (plist-get row :progress-since)))
              (setcdr (assoc key (plist-get batch :evidence)) row)
            (push key missing)))))
    (when missing
      (let* ((keys (seq-take missing 100))
             (answer (workbench-delivery--worker-search #'workbench-delivery--api-starts keys))
             (raw (and (hash-table-p answer) (gethash "issues" answer)))
             (records (and (vectorp raw) (mapcar #'workbench-delivery--parse-issue raw))))
        (dolist (key missing)
          (let* ((entry (assoc key (plist-get batch :evidence)))
                 (matches (seq-filter (lambda (r) (equal key (plist-get r :key))) records))
                 (source (and (member key keys) (not (cdr matches)) (car matches)))
                 (row (workbench-delivery--add-start (cdr entry) source)))
            ;; No Cloud integration is a known limitation, not a failed
            ;; refresh. Retry transient failure or version skew next time.
            (when (and (not (eq answer 'configuration))
                       (not (workbench-delivery--same-status-version-p row source)))
              (setq row (plist-put row :clock-failed t)))
            (setcdr entry (plist-put row :clock-checked t))))))
    batch))

(defun workbench-delivery--collect (current next known &optional features accounts)
  "Collect the four stages, ranked children, evidence and bounded date windows.
ACCOUNTS are the linked Jira account IDs whose active tickets are listed."
  (let* ((assigned (workbench-delivery--assigned accounts))
         ;; A Feature a linked person holds joins the workflow's Features, so its
         ;; children are read together with any Feature linked by hand.
         (held (and (not (workbench-jira-error-p assigned))
                    (cl-loop for story in assigned
                             when (member (plist-get story :type) workbench-delivery-feature-types)
                             collect (plist-get story :key))))
         (families (workbench-delivery--families (delete-dups (append features held))
                                                 #'workbench-delivery--raw))
         (tasks (workbench-delivery--open-tasks families current assigned))
         (base (append (workbench-cc--collect-jira-canvas #'workbench-delivery--next-queue t)
                       (list :queues workbench-delivery--queues :next-label "Next for development"
                             :families families :tasks tasks)))
         (batch (workbench-delivery--with-starts
                 (workbench-delivery--batch base current next known) current families assigned))
         (top "issuetype not in subTaskIssueTypes() AND ")
         (due (workbench-delivery--query
               (concat top "statusCategory != Done AND due >= startOfDay()"
                       " AND due < startOfDay(\"+7d\")") "duedate" t))
         (recent (workbench-delivery--query
                  (concat top "statusCategory = Done AND resolved >= -7d AND resolved <= now()")
                  "resolved")))
    ;; No full descriptions or unneeded comments from the child-list request.
    (when families
      (let ((index (workbench-delivery--index base)))
        (unless (seq-every-p (lambda (issue) (workbench-delivery--consistent-p index issue))
                             (plist-get families :rows))
          (setf (plist-get families :state) 'partial))
        (setf (plist-get families :rows)
              (mapcar #'workbench-delivery--outline (plist-get families :rows)))))
    (unless (workbench-jira-error-p tasks)
      (setf (plist-get base :tasks) (mapcar #'workbench-delivery--outline tasks)))
    (append base batch (list :due due :recent recent :assigned assigned)
            (workbench-delivery--completion-windows current (delete-dups (append features held))
                                                    families recent)
            (list :checked (float-time)))))

(defun workbench-delivery--known (data &optional current)
  "Return only usable signatures. CURRENT may bring new keys into scope.
A queue item cached before it joined the workflow still needs its first
timing check. A failed read or partial thread must be retried."
  (cl-loop for (key . issue) in (plist-get data :evidence)
           when (and (plist-get issue :signature)
                     (not (plist-get issue :unavailable))
                     (not (plist-get issue :clock-failed))
                     (not (and (member key current) (workbench-delivery--timed-p issue)
                               (not (or (plist-get issue :clock-checked)
                                        (workbench-delivery--time (plist-get issue :status-since))
                                        (workbench-delivery--time (plist-get issue :progress-since))))))
                     (memq (plist-get issue :comment-state) '(verified empty)))
           collect (cons key (plist-get issue :signature))))

(defun workbench-delivery--preserve-evidence (fresh previous)
  "Keep a last verified copy when FRESH cannot replace PREVIOUS.
Retain earlier excerpts explicitly marked unavailable after a comment error."
  (cond
   ((null fresh) (when previous (plist-put (copy-sequence previous) :unavailable t)))
   ((and previous (workbench-delivery--time (plist-get previous :updated))
         (or (not (workbench-delivery--time (plist-get fresh :updated)))
             (> (workbench-delivery--time (plist-get previous :updated))
                (workbench-delivery--time (plist-get fresh :updated)))))
    (plist-put (copy-sequence previous) :unavailable t))
   ;; A scheduled search may have started before the user opened the issue.
   ;; Do not replace a verified full response with a projection of the same version.
   ((and (plist-get previous :full) (not (plist-get fresh :full))
         (not (plist-get previous :unavailable))
         (memq (plist-get previous :comment-state) '(verified empty))
         (workbench-delivery--time (plist-get previous :updated))
         (equal (plist-get previous :status) (plist-get fresh :status))
         (or (null (plist-get fresh :type))
             (equal (plist-get previous :type) (plist-get fresh :type)))
         (or (null (plist-get fresh :parent))
             (equal (plist-get previous :parent) (plist-get fresh :parent)))
         (equal (plist-get previous :updated) (plist-get fresh :updated)))
    (let ((copy (workbench-delivery--add-start (copy-sequence previous) fresh)))
      (setq copy (plist-put copy :clock-failed (plist-get fresh :clock-failed)))
      (when (plist-get fresh :clock-checked) (setq copy (plist-put copy :clock-checked t)))
      (plist-put copy :signature (plist-get fresh :signature))))
   (t
    (let ((copy (workbench-delivery--add-start (copy-sequence fresh) previous)))
      (if (and (eq (plist-get fresh :comment-state) 'unavailable)
               (plist-get previous :comments))
          (plist-put copy :comments (plist-get previous :comments))
        copy)))))

(defun workbench-delivery--merge (previous result request)
  "Merge RESULT from REQUEST without silently converting failures to emptiness.
Keep the last verified rows separately so board error states stay intact."
  (cond
   ((<= request (or (plist-get previous :request) -1)) previous)
   ((not result)
    (let ((copy (copy-sequence previous)))
      (setq copy (plist-put copy :refresh-failed t))
      (plist-put copy :request request)))
   (t
    (let ((merged (copy-sequence result))
          (prior (plist-get previous :evidence))
          (new (plist-get result :evidence))
          (last (copy-sequence (plist-get previous :last-rows)))
          (failures nil) limited saved)
      (dolist (q (append workbench-delivery--sources
                         (seq-filter (lambda (key) (plist-member result key))
                                     '(:tasks :today :workflow-week))))
        (if (or (not (plist-member result q)) (workbench-jira-error-p (plist-get result q)))
            (push q failures)
          (when (>= (length (plist-get result q)) 100) (push q limited))
          (setq last (plist-put last q (plist-get result q)))))
      (when (and workbench-jira-team-id (null (plist-get result :board-wip-count)))
        (push :board failures))
      (when (and workbench-jira-user (workbench-jira-error-p (plist-get result :tickets)))
        (push :personal failures))
      (when (eq (plist-get (plist-get result :families) :state) 'partial)
        (push :stories failures))
      (dolist (key (plist-get result :wanted))
        (let* ((old (cdr (assoc key prior)))
               (issue (if (or (member key (plist-get result :requested))
                              (member key (plist-get result :deferred)))
                          (workbench-delivery--preserve-evidence (cdr (assoc key new)) old)
                        old)))
          (when issue (push (cons key issue) saved))))
      ;; Explicit drilldowns outside the preview depth can stay open on
      ;; an unchanged ticket without another issue-view request per refresh.
      (let ((index (workbench-delivery--index result)))
        (dolist (entry prior)
          (let ((key (car entry)) (issue (cdr entry)))
            (when (and (not (member key (plist-get result :wanted)))
                       (plist-get issue :full) (plist-get issue :signature)
                       (equal (plist-get issue :signature) (workbench-delivery--signature index key)))
              (push entry saved)))))
      (when (seq-some (lambda (entry) (plist-get (cdr entry) :clock-failed)) saved)
        (push :timing failures))
      (when (or (plist-get result :missed) (plist-get result :deferred)
                (seq-some (lambda (entry)
                            (or (plist-get (cdr entry) :unavailable)
                                (memq (plist-get (cdr entry) :comment-state) '(unavailable partial))))
                          saved))
        (push :evidence failures))
      (setf (plist-get merged :request) request
            (plist-get merged :limited) limited
            (plist-get merged :last-rows) last
            (plist-get merged :failures) (nreverse failures)
            (plist-get merged :last-good) (if (plist-get merged :failures)
                                               (plist-get previous :last-good)
                                             (plist-get result :checked))
            (plist-get merged :evidence) saved)
      merged))))

(provide 'workbench-delivery-data)
;;; delivery-data.el ends here
