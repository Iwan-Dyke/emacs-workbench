;;; workflows/delivery-evidence.el --- Read only what Jira actually says -*- lexical-binding: t; -*-

;; Pure extraction used in both the batch collector and explicit issue reads.
;; JSON keys remain strings. Unrecognised fields are discarded at this boundary.
(require 'calendar)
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

(defun workbench-delivery--attribute (node key)
  "Read a nonblank text attribute KEY on a Jira NODE."
  (workbench-delivery--string (workbench-delivery--get (workbench-delivery--get node "attrs") key)))

(defun workbench-delivery--node-text (node)
  "Return the original text of NODE, preserving spaces in prose and code."
  (let ((text (workbench-delivery--get node "text")))
    (if (stringp text) text "")))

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
        ("text" (workbench-delivery--node-text value))
        ("hardBreak" "\n")
        ("heading" (concat "\n## " body "\n"))
        ((or "paragraph" "codeBlock" "tableRow" "blockquote") (concat body "\n"))
        ("listItem" (concat "• " body))
        ("mention" (or (workbench-delivery--attribute value "text") ""))
        ("inlineCard" (or (workbench-delivery--attribute value "url") ""))
        ((or "blockCard" "embedCard")
         (if-let* ((url (workbench-delivery--attribute value "url"))) (concat url "\n") ""))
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

(defconst workbench-delivery--stamp-format
  (rx bos (= 4 digit) "-" (= 2 digit) "-" (= 2 digit) (any " T")
      (or (seq (any "01") digit) (seq "2" (in "0-3"))) ":" (in "0-5") digit
      (optional ":" (in "0-5") digit (optional (group "." (+ digit))))
      (optional (optional " ")
                (or "Z" (seq (any "+-") (or (seq "0" digit) (seq "1" (in "0-4")))
                             (optional ":") (in "0-5") digit))) eos)
  "Dated Jira timestamps and the CLI's local calendar time.")

(defun workbench-delivery--time (stamp)
  "Return a numeric instant for Jira STAMP, or nil for invalid evidence."
  (when (and (stringp stamp) (string-match workbench-delivery--stamp-format stamp))
    ;; date-to-time accepts impossible dates and loses fractional seconds.
    ;; Check the date and retain the fraction for Jira revision comparisons.
    (let* ((fraction (match-string 1 stamp))
           (seconds (if fraction (replace-match "" t t stamp 1) stamp))
           (date (list (string-to-number (substring stamp 5 7))
                       (string-to-number (substring stamp 8 10))
                       (string-to-number (substring stamp 0 4)))))
      (when (calendar-date-is-valid-p date)
        (condition-case nil
            (+ (float-time (date-to-time seconds)) (if fraction (string-to-number fraction) 0))
          (error nil))))))

(defun workbench-delivery--event-id (value)
  "Compare an integer Jira ID and its text representation as one identity."
  (if (natnump value) (number-to-string value) (workbench-delivery--string value)))

(defun workbench-delivery--distinct-events-p (events)
  "Accept a complete CLI result without IDs, or one distinct ID per event."
  (let ((ids (cl-loop for event across events
                      for raw = (workbench-delivery--get event "id")
                      ;; jira-cli search encodes an omitted ID as "".
                      unless (or (null raw) (equal raw ""))
                      collect (workbench-delivery--event-id raw))))
    (or (null ids)
        (and (not (memq nil ids)) (= (length events) (length (delete-dups ids)))))))

(defun workbench-delivery--comments (fields &optional full)
  "Return verified recent comments or a precise missing/partial state.
Keep every returned body intact for a FULL, user-selected ticket only.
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
                   for raw = (workbench-delivery--get entry "body")
                   ;; An image-only comment has a document but no text. Keep it
                   ;; so the thread count still matches Jira's total.
                   for body = (or (workbench-delivery--string (workbench-delivery--plain raw))
                                  (and (hash-table-p raw) "[no text: image or attachment]"))
                   when (and stamp body)
                   collect (list :id (and full (workbench-delivery--event-id
                                                (workbench-delivery--get entry "id")))
                                 :author (workbench-delivery--string
                                          (workbench-delivery--get author "displayName"))
                                 :created created :stamp stamp
                                 :body (if full body (truncate-string-to-width body 520 nil nil "…")))))
         (ordered (sort comments (lambda (a b) (< (plist-get a :stamp) (plist-get b :stamp)))))
         (complete (and entries (natnump total) (= total (length entries) (length ordered))
                        (workbench-delivery--distinct-events-p entries)
                        (equal (or (workbench-delivery--get page "startAt") 0) 0))))
    (list :comment-state (cond ((and complete (zerop total)) 'empty)
                               (complete 'verified) (ordered 'partial) (t 'unavailable))
          :comment-total (and (natnump total) total)
          :comments (if full ordered (last ordered 3))
          :latest (and complete (car (last ordered))))))

(defun workbench-delivery--comment-page (issue page offset)
  "Combine ISSUE with one newest-first PAGE at OFFSET or keep the last read.
Reject gaps, duplicate IDs and a changing total. Do not report a verified
latest comment until the complete sequence is known."
  (let* ((fields (make-hash-table :test 'equal))
         (entries (workbench-delivery--array page "comments"))
         (total (workbench-delivery--get page "total"))
         (previous (and (> offset 0) (plist-get issue :comments)))
         (parsed (progn (puthash "comment" page fields)
                        (workbench-delivery--comments fields t)))
         (rows (append (plist-get parsed :comments) previous))
         (ids (delq nil (mapcar (lambda (row) (plist-get row :id)) rows)))
         (count (length rows))
         (fresh (copy-sequence issue)))
    (if (and entries (natnump total) (<= count total)
             (equal offset (workbench-delivery--get page "startAt"))
             (= count (+ offset (length entries)))
             (or (= 0 total) (> (length entries) 0))
             (= offset (length previous))
             (or (not (eq 'partial (plist-get issue :comment-state)))
                 (not (plist-get issue :comment-total))
                 (equal total (plist-get issue :comment-total)))
             ;; Only a complete, independently verified page can lack IDs.
             (or (eq 'verified (plist-get parsed :comment-state))
                 (= count (length (delete-dups ids))))
             (or (not previous) (<= (plist-get (car (last (plist-get parsed :comments))) :stamp)
                                    (plist-get (car previous) :stamp))))
        (setf (plist-get fresh :comments) rows
              (plist-get fresh :comment-total) total
              (plist-get fresh :comment-state) (cond ((zerop total) 'empty)
                                                      ((= count total) 'verified) (t 'partial))
              (plist-get fresh :latest) (when (= count total) (car (last rows)))
              (plist-get fresh :comment-offset) (when (< count total) count)
              (plist-get fresh :comment-error) nil)
      (setf (plist-get fresh :comment-error) t))
    fresh))

(defun workbench-delivery--status-since (issue status)
  "Return the last change to STATUS only with a complete changelog on ISSUE."
  (let* ((log (workbench-delivery--get issue "changelog"))
         (histories (workbench-delivery--array log "histories"))
         (total (workbench-delivery--get log "total"))
         last invalid)
    (when (and histories (natnump total) (= total (length histories))
               (workbench-delivery--distinct-events-p histories)
               (equal (or (workbench-delivery--get log "startAt") 0) 0))
      (seq-doseq (history histories)
        (let ((date (workbench-delivery--get history "created"))
              (items (workbench-delivery--array history "items")))
          (when (seq-empty-p items) (setq invalid t))
          (seq-doseq (item items)
            (pcase (workbench-delivery--string (workbench-delivery--get item "field"))
              ('nil (setq invalid t))
              ("status"
               (let ((stamp (workbench-delivery--time date))
                     (to (workbench-delivery--get item "toString")))
                 (cond ((not stamp) (setq invalid t))
                       ((or (not last) (> stamp (car last))) (setq last (list stamp date to)))
                       ;; Simultaneous conflicting transitions have no known order.
                       ((and (= stamp (car last)) (not (equal to (nth 2 last))))
                        (setf (nth 2 last) nil)))))))))
      (and (not invalid) status (equal status (nth 2 last)) (cadr last)))))

(defun workbench-delivery--related (fields)
  "Read parent, child and linked keys with the relationship Jira supplies."
  (let (rows)
    (cl-labels ((add (relation issue)
                  (let ((key (workbench-delivery--get issue "key")))
                    (when (workbench-jira-valid-key-p key)
                      (let ((fields (workbench-delivery--get issue "fields")))
                        (push (list :relation (or relation "Linked") :key key
                                    :summary (workbench-delivery--string
                                              (workbench-delivery--get fields "summary"))
                                    :status (workbench-delivery--string
                                             (workbench-delivery--get
                                              (workbench-delivery--get fields "status") "name"))
                                    :type (workbench-delivery--string
                                           (workbench-delivery--get
                                            (or (workbench-delivery--get fields "issuetype")
                                               (workbench-delivery--get fields "issueType")) "name")))
                              rows))))))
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

(defun workbench-delivery--marked-text (node)
  "Keep inline whitespace and wrap NODE in a stable order, once per mark."
  (let ((text (workbench-delivery--node-text node))
        (marks (workbench-delivery--array node "marks")) types href)
    (if (or (not marks) (string-blank-p text)) text
      (seq-doseq (mark marks)
        (let ((type (workbench-delivery--get mark "type")))
          (if (equal type "link")
              (setq href (or href (workbench-delivery--attribute mark "href")))
            (push type types))))
      (dolist (rule '(("code" . "`") ("strong" . "**") ("em" . "*") ("strike" . "~~")))
        (when (member (car rule) types)
          (setq text (concat (cdr rule) text (cdr rule)))))
      (if href (format "[%s](%s)" text href) text))))

(defun workbench-delivery--markdown (value)
  "Convert a Jira description VALUE to markdown, keeping its structure.
A string is returned as written. Atlassian Document Format becomes headings,
lists, code, quotes, tables, links and emphasis. Nothing in VALUE is executed."
  (cl-labels
      ((children (node) (workbench-delivery--array node "content"))
       (inline (node)
         (mapconcat #'inline-node (children node) ""))
       (inline-node (node)
         (pcase (workbench-delivery--get node "type")
           ("text" (workbench-delivery--marked-text node))
           ("hardBreak" "  \n")
           ("mention" (or (workbench-delivery--attribute node "text") "@someone"))
           ((or "inlineCard" "blockCard" "embedCard") (or (workbench-delivery--attribute node "url") ""))
           ("emoji" (or (workbench-delivery--attribute node "text")
                        (workbench-delivery--attribute node "shortName") ""))
           ("status" (format "[%s]" (or (workbench-delivery--attribute node "text") "")))
           ("date" (or (workbench-delivery--attribute node "timestamp") ""))
           ((or "media" "mediaInline") "[attachment]")
           (_ (inline node))))
       (indent (text prefix first)
         (let ((lines (split-string text "\n")))
           (mapconcat #'identity
                      (cl-loop for line in lines for i from 0
                               collect (if (string-empty-p line) ""
                                         (concat (if (= i 0) first prefix) line)))
                      "\n")))
       (block (node)
         (pcase (workbench-delivery--get node "type")
           ("paragraph" (inline node))
           ("heading" (let ((level (workbench-delivery--get (gethash "attrs" node) "level")))
                        (concat (make-string (if (integerp level) (max 1 (min 6 level)) 1) ?#)
                                " " (inline node))))
           ("bulletList" (list-items node nil))
           ("orderedList" (list-items node t))
           ("codeBlock" (format "```%s\n%s\n```" (or (workbench-delivery--attribute node "language") "")
                                (mapconcat #'workbench-delivery--node-text (children node) "")))
           ((or "blockquote" "panel") (indent (blocks node) "> " "> "))
           ("rule" "---")
           ("table" (or (table node) ""))
           ((or "mediaSingle" "mediaGroup") "[attachment]")
           ((or "blockCard" "embedCard") (inline-node node))
           (_ (blocks node))))
       (blocks (node)
         (string-join (seq-remove #'string-blank-p (mapcar #'block (children node))) "\n\n"))
       (list-items (node ordered)
         (string-join
          (cl-loop for item across (or (children node) []) for n from 1
                   for marker = (if ordered (format "%d. " n) "- ")
                   for parts = (mapcar #'block (children item))
                   collect (indent (string-join (seq-remove #'string-empty-p parts) "\n")
                                   (make-string (length marker) ?\s) marker))
          "\n"))
       (table (node)
         (let ((rows (mapcar (lambda (row)
                               (mapcar (lambda (cell)
                                         (replace-regexp-in-string "\n+" " " (string-trim (blocks cell))))
                                       (children row)))
                             (children node))))
           (when rows
             (string-join
              (append (list (concat "| " (string-join (car rows) " | ") " |")
                            (concat "|" (mapconcat (lambda (_) " --- |") (car rows) "")))
                      (mapcar (lambda (r) (concat "| " (string-join r " | ") " |")) (cdr rows)))
              "\n")))))
    (let ((text (if (stringp value) value (blocks value))))
      (unless (string-blank-p text) text))))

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
                 :reporter (and full (workbench-delivery--string
                                      (workbench-delivery--get (gethash "reporter" fields) "displayName")))
                 :labels (and full (delq nil (mapcar #'workbench-delivery--string
                                                     (workbench-delivery--array fields "labels"))))
                 :created (text "created") :updated (text "updated") :due (text "duedate")
                 :resolved (text "resolutiondate") :status-since (workbench-delivery--status-since object status)
                 :progress-since (and (equal "indeterminate" (workbench-delivery--get category "key"))
                                      (text "statuscategorychangedate"))
                 :evidence (workbench-delivery--extract fields description)
                 :description (and full description)
                 :description-md (and full (workbench-delivery--markdown (gethash "description" fields)))
                 :description-known (and full (not (eq (gethash "description" fields 'absent) 'absent)))
                 :full full
                 :related (workbench-delivery--related fields))
           (workbench-delivery--comments fields full)))))))

(provide 'workbench-delivery-evidence)
;;; delivery-evidence.el ends here
