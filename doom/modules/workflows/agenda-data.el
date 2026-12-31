;;; agenda-data.el --- Private work-only KNOT requests and validation -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'calendar)
(require 'seq)
(require 'subr-x)
(require 'json)
(require 'workbench-agenda-model
         (expand-file-name "agenda-model" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-config
         (expand-file-name "knot-config" (file-name-directory (macroexp-file-name))))
(require 'workbench-async-eval
         (expand-file-name "../tools/async-eval" (file-name-directory (macroexp-file-name))))

(defconst workbench-agenda--bridge
  (expand-file-name "../../../tools/knot_bridge.py" (file-name-directory (file-truename (macroexp-file-name)))))

(defun workbench-agenda-grant ()
  "Use the work daemon's explicit KNOT configuration, never an inherited root."
  (when (and (equal (default-value 'workbench/profile) "work")
             (equal workbench/profile "work"))
    (ignore-errors (workbench-knot--configuration))))

(defun workbench-agenda--revision-p (value)
  (and (stringp value) (string-match-p "\\`urn:knot:note-revision:[0-9a-f]\\{64\\}\\'" value)))

(defun workbench-agenda--date-p (value)
  "Require a real Gregorian date in KNOT's YYYY-MM-DD form."
  (and (stringp value)
       (string-match-p (rx bos (= 4 digit) "-" (= 2 digit) "-" (= 2 digit) eos) value)
       (calendar-date-is-valid-p
        (list (string-to-number (substring value 5 7))
              (string-to-number (substring value 8 10))
              (string-to-number (substring value 0 4))))))

(defun workbench-agenda--timestamp-p (value)
  "Only display and order timestamps supplied as UTC by the adapter."
  (and (stringp value)
       (> (length value) 19)
       (workbench-agenda--date-p (substring value 0 10))
       (string-match-p
        (rx bos "T" (or (seq (any "01") digit) (seq "2" (in "0-3")))
            ":" (in "0-5") digit ":" (in "0-5") digit
            (? "." (+ digit)) (or "Z" "+00:00") eos)
        (substring value 10))))

(defun workbench-agenda--item-p (row)
  "Reject a broken projection as a whole. Do not hide unreadable actions."
  (and (listp row)
       (cl-every (lambda (key)
                   (let ((value (plist-get row key)))
                     (and (stringp value) (not (string-blank-p value)))))
                 '(:id :source :title :why :quote))
       (string-match-p "\\`[0-9a-f]\\{64\\}\\'" (plist-get row :id))
       (workbench-agenda--revision-p (plist-get row :revision))
       (workbench-agenda--timestamp-p (plist-get row :created))
       (let ((line (plist-get row :line)) (page (plist-get row :page)))
         (and (integerp line) (> line 0)
              (or (and (integerp page) (> page 0))
                  (and (null page)
                       (stringp (plist-get row :entity))
                       (string-prefix-p "urn:knot:entity:" (plist-get row :entity))))))
       (or (null (plist-get row :due)) (workbench-agenda--date-p (plist-get row :due)))
       (member (plist-get row :priority) workbench-agenda-priorities)
       (assoc (plist-get row :kind) workbench-agenda-kinds)
       (assoc (plist-get row :status) workbench-agenda-sections)
       (or (not (plist-member row :completion_note))
           (and (equal (plist-get row :status) "done")
                (workbench-agenda-note-p (plist-get row :completion_note) 500)))
       (if (plist-get row :changed)
           (workbench-agenda--timestamp-p (plist-get row :changed))
         (member (plist-get row :status) '("open" "review")))))

(defun workbench-agenda--review-line-p (text)
  "Treat reviewed metadata as plain text, including in the terminal."
  (and (stringp text) (not (string-blank-p text))
       (not (string-match-p "[[:cntrl:]\u2028\u2029\u202a-\u202e\u2066-\u2069]" text))))

(defun workbench-agenda--review-p (reply)
  "Require the whole proposed publication. Reject ambiguous control characters."
  (and (string-match-p (rx string-start (= 64 (any "a-f0-9")) string-end)
                       (plist-get reply :token))
       (string-match-p (rx string-start (+ (any "a-zA-Z0-9._-")) string-end)
                       (plist-get reply :remote))
       (workbench-agenda--review-line-p (plist-get reply :branch))
       (workbench-agenda--review-line-p (plist-get reply :message))
       (vectorp (plist-get reply :notes))
       (seq-every-p #'workbench-agenda--review-line-p (plist-get reply :notes))
       (cl-every (lambda (key)
                   (let ((value (plist-get reply key)))
                     (and (stringp value)
                          (or (string-empty-p value)
                              (cl-every #'workbench-agenda--review-line-p (split-string value "\n"))))))
                 '(:changes :pending))
       (or (not (string-blank-p (plist-get reply :changes)))
           (not (string-blank-p (plist-get reply :pending))))))

(defun workbench-agenda--decode (text)
  "Decode the bounded reply. Never relay diagnostics or a conflicting body."
  (ignore-errors
    (let* ((reply (json-parse-string text :object-type 'plist :null-object nil))
           (items (plist-get reply :items))
           (head (plist-get reply :expected))
           (limit (plist-get reply :note_limit))
           (seen (make-hash-table :test 'equal)))
      (when (eql (plist-get reply :version) 1)
        (cond
         ((equal (plist-get reply :state) "conflict") 'conflict)
         ((equal (plist-get reply :state) "invalid_evidence") 'evidence)
         ((equal (plist-get reply :state) "incompatible_tasks") 'task-contract)
         ((equal (plist-get reply :state) "invalid_checklist") 'checklist)
         ((equal (plist-get reply :state) "sync_review")
          (when (workbench-agenda--review-p reply) reply))
         ((cdr (assoc (plist-get reply :state)
                      '(("sync_pulled" . sync-pulled) ("sync_pushed" . sync-pushed)
                        ("sync_dirty" . sync-dirty) ("sync_changed" . sync-changed)
                        ("sync_clean" . sync-clean) ("sync_setup" . sync-setup)
                        ("sync_unsupported" . sync-unsupported) ("sync_failed" . sync-failed)))))
         ((and (equal (plist-get reply :state) "agenda")
               (plist-member reply :expected)
               (or (null limit) (and (integerp limit) (<= 1 limit 500)))
               (or (null head) (workbench-agenda--revision-p head))
               (vectorp items)
               (seq-every-p (lambda (item)
                              (and (workbench-agenda--item-p item)
                                   (not (gethash (plist-get item :id) seen))
                                   (puthash (plist-get item :id) t seen)))
                            items))
          (append (list :expected head :items (append items nil))
                  (when limit (list :note_limit limit))
                  (when (eq (plist-get reply :sync_available) t) '(:sync_available t)))))))))

(defun workbench-agenda-request (grant owner update receive)
  "Read GRANT or send UPDATE. Deliver only to the same authorised OWNER.
The caller also checks its current generation before installing the result."
  (unless (and grant (equal grant (workbench-agenda-grant)))
    (user-error "Configure a local work KNOT grant first"))
  (let* ((default-directory (file-name-directory workbench-agenda--bridge))
         (operation (cond ((plist-get update :sync) "agenda_sync")
                          (update "agenda_update") (t "agenda")))
         (input (append (list :version 1 :op operation
                             :profile "work" :root (nth 1 grant))
                       update)))
    (workbench-async-run
     owner (list (nth 2 grant) "-I" "-B" "-X" "utf8" workbench-agenda--bridge)
     (lambda (status output)
       (funcall receive
                (cond ((not (equal grant (workbench-agenda-grant))) 'revoked)
                      ((eq status 'limit) 'limit)
                      ((eq status 0) (workbench-agenda--decode output)))))
     :label "Work Agenda" :private t :limit (* 8 1024 1024) :timeout 90
     :input (json-serialize input :null-object nil))))

(provide 'workbench-agenda-data)
;;; agenda-data.el ends here
