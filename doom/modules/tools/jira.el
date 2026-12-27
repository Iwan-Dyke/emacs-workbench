;;; tools/jira.el -*- lexical-binding: t; -*-

;; Shared Jira fetch module (ADR 0064).
;; Provides config variables, shell helpers, data fetching with caching,
;; and a single refresh timer. Both command centre and org consume this.

(require 'seq)
(require 'cl-lib)
(require 'ansi-color)

;;; ── Config ─────────────────────────────────────────────────────────────────

(defvar workbench-jira-project nil
  "Jira project key. Set in profiles/local.el.")
(defvar workbench-jira-user nil
  "Jira username (email). Set in profiles/local.el.")
(defvar workbench-jira-git-author nil
  "Git author name fragment for filtering commits. Set in profiles/local.el.")
(defvar workbench-jira-code-root (if (boundp 'workbench-code-root) workbench-code-root "~/code/")
  "Root directory to scan for git repositories.
Defaults to `workbench-code-root'. Override in profiles/local.el if different.")
(defvar workbench-jira-spark-url "http://localhost:8888"
  "URL to health-check the local Spark environment.")

;; Board config
(defvar workbench-jira-wip-limit 9
  "Total board WIP limit (all teams combined).")

(defvar workbench-jira-stale-days 14
  "Days without update before a ticket is considered stale (two-week rule).")

;; Team config
(defvar workbench-jira-team-name nil
  "Team display name. Set in profiles/local.el.")
(defvar workbench-jira-team-id nil
  "Jira team UUID for JQL filtering. Set in profiles/local.el.")
(defvar workbench-jira-team-wip-limit 2
  "WIP limit for the team.")
(defvar workbench-jira-team-members nil
  "List of team member display names. Set in profiles/local.el.")

;; Status names
(defvar workbench-jira-status-next "Next"
  "Status name for the team's upcoming work column.")
(defvar workbench-jira-status-wip "In Progress"
  "Status name for the team's active work column.")
(defvar workbench-jira-status-backlog "Backlog"
  "Status name for the team's unprioritised column.")
(defvar workbench-jira-status-review "Review"
  "Status name for the team's review column.")
(defvar workbench-jira-status-done "Done"
  "Status name for the team's completed column.")

(defun workbench-jira-queue-status (queue)
  "Return the configured Jira status name for QUEUE."
  (pcase queue
    (:backlog workbench-jira-status-backlog) (:next workbench-jira-status-next)
    (:wip workbench-jira-status-wip) (:review workbench-jira-status-review)
    (:done workbench-jira-status-done)))

;; Cache TTL
(defvar workbench-jira-refresh-interval 300
  "Seconds between automatic Jira data refreshes (default 5 minutes).")

;;; ── Shell Helpers ──────────────────────────────────────────────────────────

;;; ── Error helpers ──────────────────────────────────────────────────────────

(defun workbench-jira-error-p (result)
  "Return non-nil if RESULT is an error plist from a fetch function."
  (and (consp result) (eq :error (car result))))

(defun workbench-jira-error-reason (result)
  "Return the error reason string from RESULT."
  (cadr result))

;;; ── TSV Parsing ────────────────────────────────────────────────────────────

(defun workbench-jira--csv-rows (output)
  "Parse CSV OUTPUT into a list of rows of strings.
Handle quoted fields containing commas, doubled quotes and newlines."
  (let ((rows nil) (row nil) (field nil) (quoted nil) (i 0) (n (length output)))
    (while (< i n)
      (let ((c (aref output i)))
        (cond
         ((and quoted (eq c ?\") (< (1+ i) n) (eq (aref output (1+ i)) ?\"))
          (push c field) (setq i (1+ i)))
         ((eq c ?\") (setq quoted (not quoted)))
         ((and (not quoted) (eq c ?,))
          (push (concat (nreverse field)) row) (setq field nil))
         ((and (not quoted) (memq c '(?\n ?\r)))
          (unless (and (eq c ?\r) (< (1+ i) n) (eq (aref output (1+ i)) ?\n))
            (push (concat (nreverse field)) row)
            (push (nreverse row) rows)
            (setq row nil field nil)))
         (t (push c field))))
      (setq i (1+ i)))
    (when (or field row)
      (push (concat (nreverse field)) row)
      (push (nreverse row) rows))
    (nreverse rows)))

(defun workbench-jira--parse-csv (output keys)
  "Parse jira-cli CSV OUTPUT into a list of plists.
KEYS is a list of keywords mapping to each column (e.g. (:key :summary :type)).
Return nil for empty output.  Empty fields stay empty strings."
  (when (and output (not (string-empty-p output)))
    (mapcar (lambda (parts)
              (let ((idx -1))
                (mapcan (lambda (key)
                          (list key (string-trim (or (nth (setq idx (1+ idx)) parts) ""))))
                        keys)))
            (workbench-jira--csv-rows output))))

;;; ── Fetch Functions ────────────────────────────────────────────────────────

(defun workbench-jira--empty-query-p (status stderr)
  "Recognize jira-cli's empty-query diagnostic, keeping other failures distinct."
  (and (eq status 1)
       (string-match-p
        "\\`\\(?:✗[ \t]+\\)?No result found for given query in project \"[^\n\"]*\"\\'"
        (ansi-color-filter-apply stderr))))

(defun workbench-jira-valid-key-p (key)
  "Return non-nil for a Jira issue KEY, including legacy project underscores."
  (and (stringp key) (string-match-p "\\`[A-Z][A-Z0-9_]*-[0-9]+\\'" key)))

(defun workbench-jira--list (fields filters &optional limit)
  "Query jira-cli using FILTERS, deriving columns and parsing from FIELDS.
Return up to LIMIT tickets, or a single error plist for an invalid response."
  (let* ((columns (mapconcat (lambda (field) (upcase (substring (symbol-name field) 1)))
                             fields ","))
         (args (append '("jira" "issue" "list") filters
                       (list "--csv" "--no-headers" "--columns" columns)))
         (result (workbench-shell-run nil args #'workbench-jira--empty-query-p)))
    (if (workbench-jira-error-p result)
        result
      (let ((items (workbench-jira--parse-csv (cadr result) fields)))
        (cond
         ((seq-some (lambda (item) (not (workbench-jira-valid-key-p (plist-get item :key)))) items)
          '(:error "Unexpected Jira list output"))
         (limit (seq-take items limit))
         (t items))))))

(defun workbench-jira--fetch-personal (status fields &optional limit)
  "Fetch the user's issues at STATUS, selecting FIELDS and applying LIMIT."
  (if (and workbench-jira-project workbench-jira-user)
      (workbench-jira--list fields (list "-p" workbench-jira-project
                                         "-a" workbench-jira-user "-s" status)
                            limit)
    '(:error "Jira project/user not configured")))

(defun workbench-jira--fetch-tickets ()
  "Fetch personal In Progress tickets."
  (workbench-jira--fetch-personal workbench-jira-status-wip '(:key :summary :type :updated)))

(defun workbench-jira--fetch-done ()
  "Fetch the last three personal Done tickets."
  (workbench-jira--fetch-personal workbench-jira-status-done '(:key :summary) 3))

(defun workbench-jira--fetch-next ()
  "Fetch the first three issues in the project queue."
  (if workbench-jira-project
      (workbench-jira--list '(:key :summary :type)
                            (list "-p" workbench-jira-project "-s" workbench-jira-status-next) 3)
    '(:error "Jira project not configured")))

(defun workbench-jira--fetch-team-by-status (status)
  "Fetch team tickets in STATUS via JQL."
  (if (and workbench-jira-project workbench-jira-team-id)
      (workbench-jira--list
       '(:key :summary :assignee :updated)
       (list "--jql" (format "project = %s AND team = %s AND status = %s"
                             (prin1-to-string workbench-jira-project)
                             (prin1-to-string workbench-jira-team-id)
                             (prin1-to-string status))))
    '(:error "Jira project/team not configured")))

(defun workbench-jira--fetch-board-by-status (status)
  "Fetch every project ticket in STATUS, whichever team owns it."
  (if workbench-jira-project
      (workbench-jira--list
       '(:key :summary :assignee :updated)
       (list "-p" workbench-jira-project "-s" status))
    '(:error "Jira project not configured")))

(defun workbench-jira--parse-details (text)
  "Extract the parent and latest comment fields from a plain issue view."
  (let* ((output (ansi-color-filter-apply text))
         (parent (when (string-match "\\(?:Parent:\\|👪\\)[ \t]*\\([A-Z][A-Z0-9_]*-[0-9]+\\)" output)
                   (match-string 1 output)))
         author date comment)
    (when (string-match
           "^[ \t]*\\([^•\n]+\\) • \\([^•\n]+\\) • Latest comment[ \t]*$" output)
      (setq author (string-trim (match-string 1 output))
            date (string-trim (match-string 2 output)))
      (when (string-match "[^ \t\n\r][^\n\r]*" output (match-end 0))
        (setq comment (string-trim (match-string 0 output)))))
    (list :parent parent :author author :date date :comment comment)))

(defun workbench-jira--ticket-details (key)
  "Fetch the parent and latest comment for KEY in one issue view."
  (when-let* ((output (workbench-shell
                       nil "jira" "issue" "view" key "--comments" "1" "--plain")))
    (workbench-jira--parse-details output)))

(defun workbench-jira--comment-age (date)
  "Count local calendar days since the latest jira-cli comment DATE.
Return nil for absent, unrecognised or future dates.  The CLI gives a
calendar date with no time of day, including on daylight-saving changes."
  (when date
    (condition-case nil
        (let ((days (- (time-to-days (current-time)) (time-to-days (date-to-time date)))))
          (when (>= days 0) days))
      (error nil))))

(defun workbench-jira--team-ticket-last-comment (key)
  "Get the last comment snippet and author for KEY."
  (when-let* ((details (workbench-jira--ticket-details key)))
    (list :author (plist-get details :author) :snippet (plist-get details :comment))))

(defun workbench-jira-days-since-update (updated-str)
  "Return days since UPDATED-STR, or nil if unparseable.
jira-cli plain lists normally contain YYYY-MM-DD HH:MM:SS timestamps.
Relative date strings are left unknown."
  (condition-case nil
      (let* ((time (date-to-time updated-str))
             (diff (time-subtract (current-time) time)))
        (/ (float-time diff) 86400.0))
    (error nil)))

(defun workbench-jira-stale-p (days)
  "Return non-nil for a known update age DAYS older than the configured limit."
  (and days (> days workbench-jira-stale-days)))

;;; ── Cache ──────────────────────────────────────────────────────────────────

(defvar workbench-jira--cache nil
  "Cached Jira data plist. Populated by `workbench-jira-refresh'.")

(defvar workbench-jira--cache-time nil
  "Time when `workbench-jira--cache' was last populated.")

(defvar workbench-jira--request-number 0
  "Sequence shared by the Jira timer, manual sync and command centre.")

(defvar workbench-jira--field-updates nil
  "Plist mapping each queue to its last successful (REQUEST . TIME).")

(defun workbench-jira--queue-scope (&optional starting)
  "Identify the configured queue.  Refuse a redirected buffer when STARTING."
  (let ((keys '(workbench/profile workbench-jira-project workbench-jira-user
                workbench-jira-team-id)))
    (if (cl-every (lambda (key)
                    (or (not (local-variable-p key))
                        (and (default-boundp key) (boundp key)
                             (equal (symbol-value key) (default-value key)))))
                  keys)
        (mapcar (lambda (key) (and (default-boundp key) (default-value key))) keys)
      (when starting (user-error "Use the daemon's Jira profile for this refresh")))))

(defun workbench-jira-refresh-consumer (callback)
  "Bind CALLBACK to the queue that requested a refresh.
Check again before publication, including hooks that update Org."
  (let ((scope (workbench-jira--queue-scope t)))
    (lambda (result)
      (when (equal scope (workbench-jira--queue-scope))
        (funcall callback result)))))

(defun workbench-jira-begin-refresh ()
  "Allocate an ordering token before starting a Jira collection."
  (workbench-jira--queue-scope t)
  (cl-incf workbench-jira--request-number))

(defvar workbench-jira--timer nil
  "Timer for automatic Jira refresh.")

(defvar workbench-jira--timer-request nil
  "Ordering token of the Jira worker owned by the automatic timer, if any.")

(defvar workbench-jira-after-refresh-hook nil
  "Hook run after Jira data is refreshed. Called with no arguments.
Consumers (command centre, org) add functions here to react to new data.")

(defvar workbench-jira-external-refresh-p nil
  "When non-nil, another module owns the Jira refresh lifecycle.
The auto-refresh timer will not start.")

(defun workbench-jira-cache ()
  "Return the current Jira cache plist, or nil if not yet populated."
  workbench-jira--cache)

(defun workbench-jira-cache-tickets ()
  "Return cached In Progress tickets (list of plists), or nil."
  (plist-get workbench-jira--cache :tickets))

(defun workbench-jira-cache-fresh-p (&optional field)
  "Return non-nil when FIELD, or any queue if omitted, was refreshed recently."
  (let ((time (if field
                  (and (plist-member workbench-jira--cache field)
                       (cdr (plist-get workbench-jira--field-updates field)))
                workbench-jira--cache-time)))
    (and time (< (float-time (time-subtract (current-time) time))
                 workbench-jira-refresh-interval))))

(defun workbench-jira-merge-cache (result &optional request)
  "Publish successful personal queues in RESULT once, in request order.
A present nil value means a successful empty queue.  Absent, failed and
superseded fields preserve both their previous value and freshness.  A slow
request can still fill queues a newer request did not successfully fetch.
Pass the token from `workbench-jira-begin-refresh' for deferred results."
  (let ((id (or request (workbench-jira-begin-refresh)))
        (now (current-time))
        (merged (copy-sequence workbench-jira--cache))
        (updates (copy-sequence workbench-jira--field-updates))
        succeeded)
    (dolist (key '(:tickets :done :next))
      (when (and (plist-member result key)
                 (not (workbench-jira-error-p (plist-get result key)))
                 (> id (or (car (plist-get updates key)) 0)))
        (setq merged (plist-put merged key (plist-get result key))
              updates (plist-put updates key (cons id now))
              succeeded t)))
    (when succeeded
      (setq workbench-jira--cache merged
            workbench-jira--field-updates updates
            workbench-jira--cache-time now)
      (run-hooks 'workbench-jira-after-refresh-hook))))

(defun workbench-jira-set-cache (tickets done next)
  "Update the shared Jira cache with TICKETS, DONE, and NEXT data."
  (workbench-jira-merge-cache (list :tickets tickets :done done :next next)))

(defun workbench-jira-refresh-sync ()
  "Refresh the Jira cache synchronously, publishing only successful queues."
  (interactive)
  (let ((request (workbench-jira-begin-refresh)))
    (funcall
     (workbench-jira-refresh-consumer
      (lambda (result) (workbench-jira-merge-cache result request)))
     (list :tickets (workbench-jira--fetch-tickets)
           :done (workbench-jira--fetch-done)
           :next (workbench-jira--fetch-next)))))

(defun workbench-jira--config-form ()
  "Return a form that sets Jira collection configuration in a child Emacs."
  `(setq workbench-jira-project ,workbench-jira-project
         workbench-jira-user ,workbench-jira-user
         workbench-jira-git-author ,workbench-jira-git-author
         workbench-jira-code-root ,workbench-jira-code-root
         workbench-jira-spark-url ,workbench-jira-spark-url
         workbench-jira-team-name ,workbench-jira-team-name
         workbench-jira-team-id ,workbench-jira-team-id
         workbench-jira-team-wip-limit ,workbench-jira-team-wip-limit
         workbench-jira-team-members ',workbench-jira-team-members
         workbench-jira-stale-days ,workbench-jira-stale-days
         workbench-jira-status-backlog ,workbench-jira-status-backlog
         workbench-jira-status-next ,workbench-jira-status-next
         workbench-jira-status-review ,workbench-jira-status-review
         workbench-jira-status-wip ,workbench-jira-status-wip
         workbench-jira-status-done ,workbench-jira-status-done))

(defun workbench-jira-refresh (&optional automatic)
  "Refresh the Jira cache asynchronously and run hooks when done.
AUTOMATIC marks a job owned by the timer, not a user's manual refresh.
Spawns a child Emacs (batch) via `workbench-async-eval' that runs the
three fetch calls and returns the result as a plist."
  (interactive)
  (let* ((request (workbench-jira-begin-refresh))
         (shell-file (expand-file-name "modules/tools/shell.el" doom-user-dir))
         (jira-file (expand-file-name "modules/tools/jira.el" doom-user-dir))
         (form `(progn
                  (load ,shell-file nil t)
                  ,(workbench-jira--config-form)
                  (load ,jira-file nil t)
                  (let ((result (list :tickets (workbench-jira--fetch-tickets)
                                      :done (workbench-jira--fetch-done)
                                      :next (workbench-jira--fetch-next))))
                    result))))
    (setq workbench-jira--timer-request (and automatic request))
    (workbench-async-eval
     'jira form
     (workbench-jira-refresh-consumer
      (lambda (data)
        (when (or (not automatic) (eql workbench-jira--timer-request request))
          (when automatic (setq workbench-jira--timer-request nil))
          (workbench-jira-merge-cache data request))))
     60 "Jira refresh")))

(defun workbench-jira-ensure-cache (&optional field)
  "Refresh synchronously if FIELD, or the entire cache if omitted, is stale."
  (unless (workbench-jira-cache-fresh-p field)
    (workbench-jira-refresh-sync)))

(defun workbench-jira--maybe-refresh ()
  "Refresh if Emacs is not in the middle of user input."
  (when (and (timerp workbench-jira--timer) (not (input-pending-p)))
    (workbench-jira-refresh t)))

(defvar workbench-jira--timer-clients nil
  "Explicit timer clients.  Merely configuring Jira never requests collection.")

(defun workbench-jira--sync-timer ()
  "Keep one timer while requested and no dashboard owns the collection."
  (if (and workbench-jira--timer-clients workbench-jira-project workbench-jira-user
           (not workbench-jira-external-refresh-p))
      (unless (timerp workbench-jira--timer)
        (setq workbench-jira--timer
              (run-at-time workbench-jira-refresh-interval workbench-jira-refresh-interval
                           #'workbench-jira--maybe-refresh)))
    (when (timerp workbench-jira--timer)
      (cancel-timer workbench-jira--timer)
      (setq workbench-jira--timer nil))
    (when workbench-jira--timer-request
      (setq workbench-jira--timer-request nil)
      (workbench-async-cancel 'jira))))

(defun workbench-jira-start-timer (&optional client)
  "Request background refresh for CLIENT, or for the interactive user."
  (interactive)
  (cl-pushnew (or client 'manual) workbench-jira--timer-clients)
  (workbench-jira--sync-timer))

(defun workbench-jira-stop-timer (&optional client)
  "Release CLIENT's demand for refresh.  Interactive use stops all requests."
  (interactive)
  (setq workbench-jira--timer-clients
        (and client (delq client workbench-jira--timer-clients)))
  (workbench-jira--sync-timer))

(provide 'workbench-jira)
