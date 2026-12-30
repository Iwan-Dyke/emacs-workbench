;;; agenda-data.el --- Private work-only KNOT requests and validation -*- lexical-binding: t; -*-

(require 'cl-lib)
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

(defun workbench-agenda--timestamp-p (value)
  "Only display and order timestamps supplied as UTC by the adapter."
  (and (stringp value)
       (string-match-p
        (rx string-start (= 4 digit) "-" (= 2 digit) "-" (= 2 digit)
            "T" (= 2 digit) ":" (= 2 digit) ":" (= 2 digit)
            (? "." (+ digit)) (or "Z" "+00:00") string-end)
        value)))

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
       (or (null (plist-get row :due))
           (and (stringp (plist-get row :due))
                (string-match-p (rx string-start (= 4 digit) "-" (= 2 digit) "-" (= 2 digit)
                                    string-end) (plist-get row :due))))
       (member (plist-get row :priority) workbench-agenda-priorities)
       (assoc (plist-get row :kind) workbench-agenda-kinds)
       (assoc (plist-get row :status) workbench-agenda-sections)
       (if (plist-get row :changed)
           (workbench-agenda--timestamp-p (plist-get row :changed))
         (member (plist-get row :status) '("open" "review")))))

(defun workbench-agenda--decode (text)
  "Decode the bounded reply. Never relay diagnostics or a conflicting body."
  (ignore-errors
    (let* ((reply (json-parse-string text :object-type 'plist :null-object nil))
           (items (plist-get reply :items))
           (head (plist-get reply :expected))
           (seen (make-hash-table :test 'equal)))
      (when (eql (plist-get reply :version) 1)
        (cond
         ((equal (plist-get reply :state) "conflict") 'conflict)
         ((equal (plist-get reply :state) "invalid_evidence") 'evidence)
         ((equal (plist-get reply :state) "incompatible_tasks") 'task-contract)
         ((equal (plist-get reply :state) "invalid_checklist") 'checklist)
         ((and (equal (plist-get reply :state) "agenda")
               (plist-member reply :expected)
               (or (null head) (workbench-agenda--revision-p head))
               (vectorp items)
               (seq-every-p (lambda (item)
                              (and (workbench-agenda--item-p item)
                                   (not (gethash (plist-get item :id) seen))
                                   (puthash (plist-get item :id) t seen)))
                            items))
          (list :expected head :items (append items nil))))))))

(defun workbench-agenda-request (grant owner update receive)
  "Read GRANT or send UPDATE. Deliver only to the same authorised OWNER.
The caller also checks its current generation before installing the result."
  (unless (and grant (equal grant (workbench-agenda-grant)))
    (user-error "Configure a local work KNOT grant first"))
  (let ((default-directory (file-name-directory workbench-agenda--bridge))
        (input (append (list :version 1 :op (if update "agenda_update" "agenda")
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
