;;; workflows/delivery-evidence.el --- Read only what Jira actually says -*- lexical-binding: t; -*-

;; Pure extraction used in both the batch collector and explicit issue reads.
;; JSON keys remain strings. Unrecognised fields are discarded at this boundary.
(require 'cl-lib)
(require 'seq)
(require 'json)
(require 'subr-x)
(declare-function workbench-jira-valid-key-p "../tools/jira")

(defcustom workbench-delivery-fields nil
  "Map evidence keys to exact Jira field IDs.
For example, ((:value . \"customfield_12345\")).
These fields take precedence over sections. Some CLI builds omit custom
fields from searches. Opening the issue reads the original fields."
  :type '(alist :key-type symbol :value-type string) :group 'workbench)

(defcustom workbench-delivery-headings
  '((:value "Value" "Business value" "Business benefit" "Customer value" "Problem")
    (:customer "Customer" "Beneficiary" "Who benefits")
    (:outcome "Outcome" "Intended outcome" "Goal")
    (:acceptance "Acceptance criteria" "Definition of done")
    (:action "Next action" "Next step" "Next steps")
    (:dependency "Dependencies" "Dependency")
    (:decision "Decision needed" "Decisions needed" "Decision required")
    (:helper "Who can help" "Help from" "Decision owner" "Escalate to"))
  "Map Jira description headings to evidence keys, ignoring case."
  :type '(repeat (cons symbol (repeat string))) :group 'workbench)

(defun workbench-delivery--string (text)
  "Return nonblank TEXT as plain text, stripping presentation controls."
  (when (stringp text)
    (let ((plain (string-trim (replace-regexp-in-string
                               "[\0-\x08\x0b\x0c\x0e-\x1f\x7f]" "" text))))
      (unless (string-empty-p plain) plain))))

(defun workbench-delivery--get (object key)
  "Read KEY of an untrusted JSON OBJECT when it is present."
  (when (hash-table-p object) (gethash key object)))

(defun workbench-delivery--array (object key)
  "Read KEY only when OBJECT contains an array."
  (let ((v (workbench-delivery--get object key))) (when (vectorp v) v)))

(defun workbench-delivery--plain (value)
  "Project Jira plain text, named fields and Atlassian Document Format to text.
Keep paragraph, list and heading boundaries. Never execute embedded content."
  (cond
   ((stringp value) value)
   ((numberp value) (number-to-string value))
   ((vectorp value) (mapconcat #'workbench-delivery--plain value "\n"))
   ((hash-table-p value)
    (let* ((type (gethash "type" value))
           (content (workbench-delivery--array value "content"))
           (body (mapconcat #'workbench-delivery--plain content "")))
      (pcase type
        ("text" (if (stringp (gethash "text" value)) (gethash "text" value) ""))
        ("hardBreak" "\n")
        ("heading" (concat "\n## " body "\n"))
        ((or "paragraph" "codeBlock" "tableRow" "blockquote") (concat body "\n"))
        ("listItem" (concat "• " body))
        ("mention" (or (workbench-delivery--string (workbench-delivery--get
                                                   (gethash "attrs" value) "text")) ""))
        ("inlineCard" (or (workbench-delivery--string (workbench-delivery--get
                                                      (gethash "attrs" value) "url")) ""))
        (_ (or (and content body)
               (cl-loop for key in '("value" "name" "displayName" "text")
                        thereis (workbench-delivery--string (gethash key value))) "")))))
   (t "")))

(defun workbench-delivery--heading (label)
  "Return the configured field key for the exact heading LABEL."
  (let ((clean (downcase (string-trim label "[* \t]+" "[* \t:]+"))))
    (cl-loop for (key . aliases) in workbench-delivery-headings
             when (member clean (mapcar #'downcase aliases)) return key)))

(defun workbench-delivery--sections (description)
  "Extract recorded sections without guessing from unstructured prose."
  (let (current lines result)
    (cl-labels ((flush ()
                  (when-let* ((key current)
                              (text (workbench-delivery--string (string-join (nreverse lines) "\n"))))
                    (setq result (plist-put result key
                                            (if-let* ((old (plist-get result key)))
                                                (concat old "\n" text) text))))
                  (setq current nil lines nil)))
      (dolist (line (split-string (or description "") "\r?\n"))
        (let* ((trim (string-trim line))
               (heading (string-match "\\`\\(?:#+[ \t]+\\|h[1-6]\\.[ \t]+\\)" trim))
               (title (if heading (substring trim (match-end 0)) trim))
               (colon (string-match ":" title))
               (label (if colon (substring title 0 colon) title))
               (key (workbench-delivery--heading label)))
          (cond
           ((or key heading
                (and colon (string-match-p "\\`[[:alpha:]][[:alnum:] _-]\\{1,45\\}\\'" label)
                     (not (string-match-p "\\`https?\\'" label))))
            (flush)
            (setq current key)
            (when (and key colon)
              (push (string-trim-left (substring title (1+ colon)) "\\*?[ \t]*") lines)))
           (current (push line lines)))))
      (flush))
    result))

(defun workbench-delivery--extract (fields description)
  "Extract quotations and their sources from FIELDS and DESCRIPTION."
  (let ((sections (workbench-delivery--sections description)) sources)
    (dolist (entry workbench-delivery-fields)
      (when-let* ((value (workbench-delivery--string
                          (workbench-delivery--plain (workbench-delivery--get fields (cdr entry))))))
        (setq sections (plist-put sections (car entry) value))
        (push (cons (car entry) (cdr entry)) sources)))
    (plist-put sections :sources sources)))

(defun workbench-delivery--time (stamp)
  "Return a numeric instant for a parseable, dated Jira STAMP, otherwise nil."
  (when (and (stringp stamp)
             (string-match-p "\\`[0-9]\\{4\\}-[0-9][0-9]-[0-9][0-9][ T][0-9][0-9]:[0-9][0-9]" stamp))
    (condition-case nil (float-time (date-to-time stamp)) (error nil))))

(defun workbench-delivery--comments (fields)
  "Return verified recent comments or a precise missing/partial state.
jira-cli emits null comments even for an omitted field. Only an explicit
empty array with a zero total establishes that there were no comments."
  (let* ((page (workbench-delivery--get fields "comment"))
         (entries (workbench-delivery--array page "comments"))
         (total (workbench-delivery--get page "total"))
         (comments
          (cl-loop for entry across (or entries [])
                   for created = (workbench-delivery--get entry "created")
                   for stamp = (workbench-delivery--time created)
                   for author = (workbench-delivery--get entry "author")
                   for body = (workbench-delivery--string
                               (workbench-delivery--plain (workbench-delivery--get entry "body")))
                   when (and stamp body)
                   collect (list :author (workbench-delivery--string
                                          (workbench-delivery--get author "displayName"))
                                 :created created :stamp stamp
                                 :body (truncate-string-to-width body 520 nil nil "…"))))
         (ordered (sort comments (lambda (a b) (< (plist-get a :stamp) (plist-get b :stamp)))))
         (complete (and entries (natnump total) (= total (length entries) (length ordered))
                        (equal (or (workbench-delivery--get page "startAt") 0) 0))))
    (list :comment-state (cond ((and complete (zerop total)) 'empty)
                               (complete 'verified) (ordered 'partial) (t 'unavailable))
          :comments (last ordered 3)
          :latest (and complete (car (last ordered))))))

(defun workbench-delivery--status-since (issue status)
  "Return the last change to STATUS only with a complete changelog on ISSUE."
  (let* ((log (workbench-delivery--get issue "changelog"))
         (histories (workbench-delivery--array log "histories"))
         (total (workbench-delivery--get log "total"))
         last invalid)
    (when (and histories (natnump total) (= total (length histories))
               (equal (or (workbench-delivery--get log "startAt") 0) 0))
      (seq-doseq (history histories)
        (let ((date (workbench-delivery--get history "created")))
          (seq-doseq (item (workbench-delivery--array history "items"))
            (when (equal (workbench-delivery--get item "field") "status")
              (if-let* ((stamp (workbench-delivery--time date)))
                  (when (or (not last) (> stamp (car last)))
                    (setq last (list stamp date (workbench-delivery--get item "toString"))))
                (setq invalid t))))))
      (and (not invalid) status (equal status (nth 2 last)) (cadr last)))))

(defun workbench-delivery--related (fields)
  "Read parent, child and linked keys with the relationship Jira supplies."
  (let (rows)
    (cl-labels ((add (relation issue)
                  (let ((key (workbench-delivery--get issue "key")))
                    (when (workbench-jira-valid-key-p key)
                      (push (list :relation (or relation "Linked") :key key
                                  :summary (workbench-delivery--string
                                            (workbench-delivery--get
                                             (workbench-delivery--get issue "fields") "summary")))
                            rows)))))
      (add "Parent" (gethash "parent" fields))
      (seq-doseq (child (or (workbench-delivery--array fields "subtasks")
                            (workbench-delivery--array fields "Subtasks")))
        (add "Child" child))
      (seq-doseq (link (or (workbench-delivery--array fields "issuelinks")
                           (workbench-delivery--array fields "issueLinks")))
        (dolist (dir '("inward" "outward"))
          (add (workbench-delivery--string (workbench-delivery--get
                                            (workbench-delivery--get link "type") dir))
               (workbench-delivery--get link (concat dir "Issue"))))))
    (delete-dups (nreverse rows))))

(defun workbench-delivery--parse-issue (object &optional full)
  "Select needed evidence from a Jira search OBJECT or FULL original issue."
  (let* ((key (workbench-delivery--get object "key"))
         (fields (workbench-delivery--get object "fields")))
    (when (and (workbench-jira-valid-key-p key) (hash-table-p fields))
      (cl-labels ((text (id) (workbench-delivery--string (gethash id fields)))
                  (name (id) (workbench-delivery--string (workbench-delivery--get
                                                         (gethash id fields) "name"))))
        (let* ((description (workbench-delivery--string
                             (workbench-delivery--plain (gethash "description" fields))))
               (assignee (gethash "assignee" fields))
               (status (name "status"))
               (category (workbench-delivery--get (gethash "status" fields) "statusCategory")))
          (append
           (list :key key :summary (text "summary") :status status :priority (name "priority")
                 :type (or (name "issuetype") (name "issueType"))
                 :parent (let ((parent (workbench-delivery--get (gethash "parent" fields) "key")))
                           (and (workbench-jira-valid-key-p parent) parent))
                 :assignee-known (not (eq (gethash "assignee" fields 'absent) 'absent))
                 :category (workbench-delivery--string (workbench-delivery--get category "key"))
                 :assignee (workbench-delivery--string (workbench-delivery--get assignee "displayName"))
                 :account-id (workbench-delivery--string (workbench-delivery--get assignee "accountId"))
                 :created (text "created") :updated (text "updated") :due (text "duedate")
                 :resolved (text "resolutiondate") :status-since (workbench-delivery--status-since object status)
                 :evidence (workbench-delivery--extract fields description)
                 :description (and full description) :full full
                 :related (workbench-delivery--related fields))
           (workbench-delivery--comments fields)))))))

(provide 'workbench-delivery-evidence)
;;; delivery-evidence.el ends here
