;;; workflows/delivery-plan.el --- Local delivery planning -*- lexical-binding: t; -*-

;; The only durable state of the delivery view.  The reducer takes a copy,
;; validates the entire result, and knows nothing about the Jira client.

(require 'cl-lib)
(require 'seq)
(require 'json)
(require 'subr-x)
(unless (featurep 'workbench-profile-state) (load! "../tools/profile-state"))
(declare-function workbench-state-file "../tools/profile-state")

(defvar workbench/profile)
(defvar workbench-jira-project)
(defvar workbench-jira-team-id)
(declare-function workbench-jira-valid-key-p "../tools/jira")

(defcustom workbench-delivery-default-limit 1
  "Default limit for concurrent Features or standalone outcomes."
  :type 'integer :group 'workbench)

(defcustom workbench-delivery-state-directory nil
  "Optional private directory for local workflow plans.
Defaults to the emacs-workbench directory under $XDG_STATE_HOME,
or ~/.local/state/emacs-workbench."
  :type '(choice (const nil) directory) :group 'workbench :risky t)

(defun workbench-delivery--scope ()
  "Identify the local allocation independently of any Jira users."
  (unless (and (equal (default-value 'workbench/profile) "work")
               (equal workbench/profile "work"))
    (user-error "Delivery plans are only available in the work profile"))
  (secure-hash 'sha256
               (prin1-to-string
                (list workbench/profile (default-value 'workbench-jira-project)
                      (default-value 'workbench-jira-team-id)))))

(defun workbench-delivery--path ()
  "Return the local private path for this profile, project and team."
  (workbench-state-file (concat "delivery/" (workbench-delivery--scope) ".json")
                        (default-value 'workbench-delivery-state-directory)))

(defun workbench-delivery--empty-plan ()
  "Start with no allocations.  Never infer people from display names."
  (list :version 1 :scope (workbench-delivery--scope) :revision 0 :flows nil :people nil))

(defun workbench-delivery--flows (plan)
  "Return non-archived workflows in PLAN in display order."
  (seq-remove (lambda (flow) (plist-get flow :archived)) (plist-get plan :flows)))

(defun workbench-delivery--by-id (records id)
  "Look up ID in RECORDS, comparing stable IDs only."
  (and id (seq-find (lambda (rec) (equal id (plist-get rec :id))) records)))

(defun workbench-delivery--flow (plan id)
  "Return the live workflow with ID in PLAN, or refuse a stale edit."
  (or (workbench-delivery--by-id (workbench-delivery--flows plan) id)
      (user-error "Select a current workflow")))

(defun workbench-delivery--person (plan id)
  "Return person ID from PLAN, or refuse a stale edit."
  (or (workbench-delivery--by-id (plist-get plan :people) id)
      (user-error "Select a person")))

(defun workbench-delivery--name-only (plan)
  "Return name-only collaborators. Do not infer account matches from names."
  (seq-filter (lambda (person) (string-prefix-p "local:" (plist-get person :id)))
              (plist-get plan :people)))

(defun workbench-delivery--display-name (plan person)
  "Use a stable identifier only to distinguish matching names in PLAN."
  (let ((name (plist-get person :name)))
    (if (> (cl-count name (plist-get plan :people)
                     :key (lambda (p) (plist-get p :name)) :test #'equal) 1)
        (format "%s  [%s]" name (plist-get person :id))
      name)))

(defun workbench-delivery--text-p (value &optional length)
  "Accept only single line planning text up to LENGTH characters."
  (and (stringp value) (not (string-blank-p value))
       (not (string-match-p "[[:cntrl:]]" value)) (<= (length value) (or length 200))))

(defun workbench-delivery--planned-count (flow)
  "Conservative reservation count for FLOW when no Jira snapshot is available."
  (+ (length (plist-get flow :items)) (if (plist-get flow :outcome) 1 0)))

(defun workbench-delivery--check-fields (record allowed)
  "Reject duplicate or unexpected fields in RECORD against ALLOWED."
  (unless (and (proper-list-p record) (cl-evenp (length record)))
    (user-error "Invalid local plan record"))
  (let (seen)
    (cl-loop for (field _) on record by #'cddr do
             (unless (and (memq field allowed) (not (memq field seen)))
               (user-error "Unexpected local plan field"))
             (push field seen))))

(defun workbench-delivery--validate (plan)
  "Check all references in PLAN before saving or installing it in memory."
  (workbench-delivery--check-fields plan '(:version :revision :scope :flows :people))
  (unless (and (eql (plist-get plan :version) 1)
               (natnump (plist-get plan :revision))
               (equal (plist-get plan :scope) (workbench-delivery--scope))
               (proper-list-p (plist-get plan :flows)) (proper-list-p (plist-get plan :people)))
    (user-error "Invalid or foreign delivery plan"))
  (let ((case-fold-search nil) ids names keys)
    (dolist (flow (plist-get plan :flows))
      (workbench-delivery--check-fields
       flow '(:id :name :intent :limit :lead :feature :items :outcome :next :exception :archived))
      (let ((id (plist-get flow :id)) (name (plist-get flow :name))
            (limit (plist-get flow :limit)))
        (unless (and (workbench-delivery--text-p id) (not (member id ids))
                     (workbench-delivery--text-p name 80)
                     (memq (plist-get flow :archived) '(t nil))
                     (integerp limit) (<= 1 limit 99)
                     (proper-list-p (plist-get flow :items)))
          (user-error "Check the workflow name, ID and positive WIP limit"))
        (push id ids)
        (dolist (field '(:intent :outcome :exception))
          (when (and (plist-get flow field)
                     (not (workbench-delivery--text-p (plist-get flow field) 500)))
            (user-error "Use one line of planning text, up to 500 characters")))
        (when (and (plist-get flow :outcome) (plist-get flow :items))
          (user-error "Finish the local outcome before starting a ticket"))
        ;; Ticket references alone cannot establish WIP on restore. Siblings
        ;; can share a parent, and membership/status can change outside Emacs.
        ;; Check capacity when adding work or lowering the limit instead.
        (dolist (key (append (when-let* ((feature (plist-get flow :feature))) (list feature))
                             (plist-get flow :items)
                             (when-let* ((next (plist-get flow :next))) (list next))))
          (unless (workbench-jira-valid-key-p key) (user-error "Invalid Jira issue key"))
          (unless (plist-get flow :archived)
            (when (member key keys) (user-error "Ticket is already planned"))
            (push key keys)))
        (unless (plist-get flow :archived)
          (when (member (downcase name) names) (user-error "Workflow name already in use"))
          (push (downcase name) names)
          (when-let* ((lead (plist-get flow :lead)))
            ;; A supporting member can lead, e.g. someone split across two workflows.
            (let ((person (workbench-delivery--person plan lead)))
              (unless (member id (list (plist-get person :home) (plist-get person :support)))
                (user-error "The lead must belong to this workflow")))))))
    (dolist (person (plist-get plan :people))
      (workbench-delivery--check-fields person '(:id :name :home :support))
      (let ((id (plist-get person :id)) (home (plist-get person :home))
            (support (plist-get person :support)))
        (unless (and (workbench-delivery--text-p id) (not (member id ids))
                     (workbench-delivery--text-p (plist-get person :name) 100))
          (user-error "Use a name and a unique account ID"))
        (push id ids)
        (when home (workbench-delivery--flow plan home))
        (when support
          (workbench-delivery--flow plan support)
          (when (equal home support) (user-error "Choose a different workflow to support"))))))
  plan)

(defun workbench-delivery--id ()
  "Generate an opaque stable ID for local entities."
  (concat "local:" (substring (secure-hash 'sha256
                                           (prin1-to-string (list (current-time) (emacs-pid)
                                                                  (random))))
                              0 32)))

(defun workbench-delivery--editable-copy (original)
  "Copy ORIGINAL and materialise optional slots absent from compact JSON.
Emacs may prepend a new plist key. Edits to a nested record must therefore
either update a known slot or replace the record in its parent as well."
  (let ((plan (copy-tree original)))
    (dolist (field '(:flows :people))
      ;; Compact plans also omit entire collections until their first edit.
      (unless (plist-member plan field) (setf (plist-get plan field) nil))
      (dolist (record (plist-get plan field))
        (dolist (key (if (eq field :flows)
                         '(:intent :lead :feature :items :outcome :next :exception :archived)
                       '(:home :support)))
          (unless (plist-member record key)
            (nconc record (list key nil))))))
    plan))

(defun workbench-delivery--add-person (plan id name)
  "Append a new ID and NAME to the editable PLAN and return the record."
  (let ((person (list :id id :name name :home nil :support nil)))
    (setf (plist-get plan :people) (append (plist-get plan :people) (list person)))
    person))

(defun workbench-delivery--edit-flow (plan action id value details)
  "Apply ACTION to a live workflow ID in the editable PLAN.
VALUE is the new setting or ticket.  For a start, DETAILS begins with
completed keys.  Both start and limit then accept an exception reason and
a live capacity projection, which is never stored in the plan."
  (let ((flow (workbench-delivery--flow plan id)))
    (pcase action
      ('archive
       (setf (plist-get flow :archived) t (plist-get flow :lead) nil)
       (dolist (person (plist-get plan :people))
         (dolist (field '(:home :support))
           (when (equal (plist-get person field) id) (setf (plist-get person field) nil)))))
      ('order
       (let* ((others (delq flow (workbench-delivery--flows plan)))
              (slot (max 0 (min value (length others)))))
         (setf (plist-get plan :flows)
               (append (seq-take others slot) (list flow) (nthcdr slot others)
                       (seq-filter (lambda (f) (plist-get f :archived)) (plist-get plan :flows))))))
      ('rename (setf (plist-get flow :name) value))
      ('intent (setf (plist-get flow :intent) value))
      ('lead (setf (plist-get flow :lead) value))
      ('feature (setf (plist-get flow :feature) value))
      ('next (setf (plist-get flow :next) value))
      ('exception (setf (plist-get flow :exception) value))
      ('release
       (if value
           (setf (plist-get flow :items) (remove value (plist-get flow :items)))
         (setf (plist-get flow :outcome) nil))
       (when (<= (workbench-delivery--planned-count flow) (plist-get flow :limit))
         (setf (plist-get flow :exception) nil)))
      ('outcome
       (when (and value (plist-get flow :items))
         (user-error "Release the current ticket before planning a local outcome"))
       (setf (plist-get flow :outcome) value))
      ('limit (setf (plist-get flow :limit) value))
      ('start
       (let* ((finished (pop details))
              (kept (seq-remove (lambda (key) (member key finished)) (plist-get flow :items))))
         (setf (plist-get flow :items) (append kept (list value)))
         (when (equal value (plist-get flow :next)) (setf (plist-get flow :next) nil))))
      (_ (user-error "Unknown planning action")))
    (when (memq action '(start limit))
      (let* ((reason (car details)) (capacity (cadr details))
             (count (or (plist-get capacity :wip) (workbench-delivery--planned-count flow)))
             (excess (or (plist-get capacity :story-excess) (plist-get capacity :task-excess))))
        (when (and (not reason)
                   (or (> count (plist-get flow :limit)) (and (eq action 'start) excess)))
          (user-error "Capacity reached. Record a reason to make an exception"))
        ;; Raising the Feature limit cannot resolve a Story or Task exception.
        (setf (plist-get flow :exception) (or reason (and excess (plist-get flow :exception))))))))

(defun workbench-delivery--change (original action id &optional value &rest details)
  "Apply ACTION to ID with VALUE and DETAILS.  Validate a copy of ORIGINAL."
  (let ((plan (workbench-delivery--editable-copy original)))
    (pcase action
      ('create
       (setf (plist-get plan :flows)
             (append (plist-get plan :flows)
                     (list (list :id id :name value :limit workbench-delivery-default-limit)))))
      ('register (workbench-delivery--add-person plan id value))
      ('connect
       (let ((person (workbench-delivery--person plan id)))
         (unless (and (string-prefix-p "local:" id)
                      (stringp value) (string-prefix-p "jira:" value) (> (length value) 5)
                      (not (workbench-delivery--by-id (plist-get plan :people) value)))
           (user-error "Choose an unregistered Jira account and a name-only person"))
         (setf (plist-get person :id) value (plist-get person :name) (car details))
         (dolist (old (plist-get plan :flows))
           (when (equal (plist-get old :lead) id) (setf (plist-get old :lead) value)))))
      ('forget
       (let ((person (workbench-delivery--person plan id)))
         (when (or (plist-get person :home) (plist-get person :support))
           (user-error "Clear this person's home and support before forgetting them"))
         (setf (plist-get plan :people) (remq person (plist-get plan :people)))))
      ((or 'move 'support)
       ;; A directory choice remains a preview until the destination is
       ;; confirmed. Registration and allocation are one validated revision.
       (let ((person (if (car details)
                         (workbench-delivery--add-person plan id (car details))
                       (workbench-delivery--person plan id))))
         (if (eq action 'support)
             (let ((previous (plist-get person :support)))
               (dolist (old (workbench-delivery--flows plan))
                 (when (and previous (equal (plist-get old :id) previous)
                            (not (equal previous value)) (equal (plist-get old :lead) id))
                   (setf (plist-get old :lead) nil)))
               (setf (plist-get person :support) value))
           (dolist (old (workbench-delivery--flows plan))
             (when (and (equal (plist-get old :lead) id)
                        (not (member (plist-get old :id) (list value (plist-get person :support)))))
               (setf (plist-get old :lead) nil)))
           (setf (plist-get person :home) value)
           (when (equal value (plist-get person :support))
             (setf (plist-get person :support) nil)))))
      (_ (workbench-delivery--edit-flow plan action id value details)))
    (workbench-delivery--validate plan)))

(provide 'workbench-delivery-plan)
;;; delivery-plan.el ends here
