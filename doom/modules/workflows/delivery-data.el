;;; workflows/delivery-data.el --- Bounded Jira reads and snapshot merge -*- lexical-binding: t; -*-

;; Loaded by the asynchronous Command Centre worker, without the UI or plan.
;; Requests use the existing authenticated CLI. No transport or credential
;; configuration is duplicated here.
(require 'cl-lib)
(require 'json)
(require 'seq)

(defvar workbench-jira-project)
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

(defun workbench-delivery--yesterday (current features)
  "Read yesterday's resolutions for CURRENT tickets and children of FEATURES.
Jira evaluates both day boundaries in the authenticated user's timezone."
  (when (or current features)
    (workbench-delivery--query
     (concat "resolved >= startOfDay(\"-1d\") AND resolved < startOfDay() AND ("
             (string-join
              (delq nil (list (when current (concat "key in (" (string-join current ",") ")"))
                              (when features (concat "parent in (" (string-join features ",") ")"))))
              " OR ")
             ")") "resolved" nil nil t)))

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
  "Read active work assigned to each Jira account in ACCOUNTS.
Active means the In Progress status category, so To Do, Selected for
Development and Backlog stay out of the cards.
jira-cli search output omits the assignee's account ID, so ask once per
exact account and stamp that ID on its results. Never match display names.
Return nil when no account is linked, or an error plist if any read fails."
  (let ((ids (seq-take (seq-filter (lambda (id)
                                     (and (stringp id) (string-match-p "\\`[A-Za-z0-9:_-]+\\'" id)))
                                   (delete-dups (copy-sequence accounts)))
                       30))
        rows failed)
    (dolist (id ids)
      (unless failed
        (let ((page (and workbench-jira-project
                         (workbench-delivery--raw
                          (list "issue" "list" "-p" workbench-jira-project "--raw" "--jql"
                                (format "assignee = %s AND statusCategory = \"In Progress\""
                                        (prin1-to-string id)))
                          'page))))
          (if page
              (dolist (story (delq nil (append page nil)))
                (push (plist-put (copy-sequence story) :account-id id) rows))
            (setq failed t)))))
    (cond (failed '(:error "Assigned Stories unavailable"))
          (ids (nreverse rows)))))

(defun workbench-delivery--read-issue (key)
  "Fetch one original issue after a user selects KEY. Never called in a loop."
  (when (workbench-jira-valid-key-p key)
    (let ((result (workbench-delivery--raw (list "issue" "view" key "--raw") 'full)))
      (when (equal (plist-get result :key) key) result))))

(defun workbench-delivery--rows (data field)
  "Return verified rows from DATA for FIELD only."
  (let ((rows (plist-get data field)))
    (unless (workbench-jira-error-p rows) rows)))

(defun workbench-delivery--index (data)
  "Index issue keys in DATA by the last successful status query."
  (let ((table (make-hash-table :test 'equal)))
    (dolist (q workbench-delivery--queues)
      (dolist (row (workbench-delivery--rows data q))
        (puthash (plist-get row :key) (cons q row) table)))
    (dolist (story (plist-get (plist-get data :families) :rows))
      (let* ((key (plist-get story :key))
             (entry (gethash key table)))
        (if entry
            ;; Keep the precise Jira version from the family alongside the
            ;; later CSV observation, which only has whole seconds.
            (puthash key (append entry (list :family-version (plist-get story :updated)
                                             :parent (plist-get story :parent)
                                             :type (plist-get story :type)
                                             :created (plist-get story :created))) table)
          (puthash key (cons (if (workbench-delivery--todo-p story) :todo :story) story) table))))
    table))

(defun workbench-delivery--signature (index key)
  "Return a version for KEY from the queue INDEX, or nil if unverified."
  (when-let* ((entry (gethash key index))
              (updated (plist-get (cdr entry) :updated))
              ((workbench-delivery--time updated)))
    (if-let* ((raw (plist-get (cdr entry) :family-version)))
        (list (car entry) updated raw)
      (cons (car entry) updated))))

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

(defun workbench-delivery--batch (data current next known)
  "Fetch changed evidence in one request, prioritising CURRENT then NEXT.
KNOWN contains only verified update stamps, never text or assignments."
  (let* ((index (workbench-delivery--index data))
         (keys (delete-dups
                (append current
                        (cl-loop for story in (plist-get (plist-get data :families) :rows)
                                 when (and (plist-get story :parent)
                                           (equal workbench-jira-status-wip (plist-get story :status)))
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
                               (plist-get (plist-get data :families) :rows)))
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

(defun workbench-delivery--collect (current next known &optional features accounts)
  "Collect the four stages, ranked Stories, evidence and bounded date windows.
ACCOUNTS are the linked Jira account IDs whose open Stories are listed."
  (let* ((assigned (workbench-delivery--assigned accounts))
         ;; A Feature a linked person holds joins the workflow's Features, so its
         ;; Stories are read together with any Feature linked by hand.
         (held (and (not (workbench-jira-error-p assigned))
                    (cl-loop for story in assigned
                             when (member (plist-get story :type) workbench-delivery-feature-types)
                             collect (plist-get story :key))))
         (families (workbench-delivery--families (delete-dups (append features held))))
         (base (append (workbench-cc--collect-jira-canvas #'workbench-delivery--next-queue t)
                       (list :queues workbench-delivery--queues :next-label "Next for development"
                             :families families)))
         (batch (workbench-delivery--batch base current next known))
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
    (append base batch (list :due due :recent recent
                             :assigned assigned
                             :yesterday (workbench-delivery--yesterday current features)
                             :checked (float-time)))))

(defun workbench-delivery--known (data)
  "Return only usable evidence signatures. Retry missing or partial comments."
  (cl-loop for (key . issue) in (plist-get data :evidence)
           when (and (plist-get issue :signature)
                     (not (plist-get issue :unavailable))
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
         (equal (plist-get previous :updated) (plist-get fresh :updated)))
    (plist-put (copy-sequence previous) :signature (plist-get fresh :signature)))
   ((and previous (eq (plist-get fresh :comment-state) 'unavailable)
         (plist-get previous :comments))
    (plist-put (copy-sequence fresh) :comments (plist-get previous :comments)))
   (t fresh)))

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
      (dolist (q workbench-delivery--sources)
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
