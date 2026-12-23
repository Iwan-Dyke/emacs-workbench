;;; workflows/delivery-actions.el --- Local planning commands -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'seq)
(require 'subr-x)

(defvar workbench-cc--data)
(defvar workbench-delivery--plan)
(defvar workbench-delivery--page)
(defvar workbench-delivery--selected)
(defvar workbench-delivery--target)
(defvar workbench-delivery--allocation)
(defvar workbench-delivery--new-page)
(defvar workbench-delivery--ticket)
(defvar workbench-delivery--model)
(defvar workbench-jira-refresh-interval)
(defvar workbench-delivery-story-types)
(defvar workbench-delivery-feature-types)
(declare-function workbench-delivery--row "delivery-session")
(declare-function workbench-delivery--save "delivery-session")
(declare-function workbench-delivery--person "delivery-plan")
(declare-function workbench-delivery--display-name "delivery-plan")
(declare-function workbench-delivery--id "delivery-plan")
(declare-function workbench-delivery--flows "delivery-plan")
(declare-function workbench-delivery--by-id "delivery-plan")
(declare-function workbench-delivery--planned-count "delivery-plan")
(declare-function workbench-delivery--issue "delivery-model")
(declare-function workbench-delivery--known-p "delivery-model")
(declare-function workbench-delivery--keys "delivery-model")
(declare-function workbench-delivery--index "delivery-data")
(declare-function workbench-delivery--rows "delivery-data")
(declare-function workbench-delivery--goto "delivery")
(declare-function workbench-delivery-back "delivery")
(declare-function workbench-delivery-overview "delivery")
(declare-function workbench-delivery--open-detail "delivery")
(declare-function workbench-delivery-render "delivery")
(declare-function workbench-cc-refresh "command-centre")
(declare-function workbench-cc--open-ticket "command-centre-text")
(declare-function workbench-jira-valid-key-p "../tools/jira")

(defun workbench-delivery--current-flow ()
  "Return the selected flow or point to the workflow creation command."
  (or (plist-get (workbench-delivery--row) :flow)
      (user-error "Press W to create a workflow first")))

(defun workbench-delivery--read (prompt &optional initial)
  "Read one private planning line using PROMPT and optional INITIAL."
  (let ((history-length 0))
    (string-trim (read-string prompt initial t))))

(defun workbench-delivery--choose (prompt entries)
  "Select one of ENTRIES by its unique label with PROMPT. Return its ID."
  (unless entries (user-error "There are no options here"))
  (let* ((history-length 0)
         (completion-extra-properties '(:category workbench-delivery
                                         :display-sort-function identity))
         (answer (completing-read prompt entries nil t nil t)))
    (cdr (or (assoc answer entries) (user-error "Select an entry")))))

(defun workbench-delivery--person-name (person)
  "Return the local display label for PERSON."
  (workbench-delivery--display-name workbench-delivery--plan person))

(defun workbench-delivery--choose-person (people prompt &optional clear)
  "Read a stable ID from PEOPLE using PROMPT, optionally offering CLEAR."
  (workbench-delivery--choose
   prompt (append (mapcar (lambda (p)
                            (cons (workbench-delivery--person-name p) (plist-get p :id))) people)
                  (when clear '(("No lead" . nil))))))

(defun workbench-delivery--issue-options (&optional planning)
  "Offer loaded tickets once by key. Limit PLANNING to the working queues."
  (let ((index (workbench-delivery--index workbench-cc--data)) options)
    (unless planning
      ;; A commitment, recent resolution or explicit issue may be outside
      ;; the first page of the ordinary queues. Finding it takes no new read.
      (dolist (q '(:due :recent :yesterday))
        (dolist (row (workbench-delivery--rows workbench-cc--data q))
          (let ((key (plist-get row :key)))
            (unless (gethash key index) (puthash key (cons q row) index)))))
      (dolist (entry (plist-get workbench-cc--data :evidence))
        (unless (or (gethash (car entry) index) (plist-get (cdr entry) :unavailable))
          (puthash (car entry) entry index))))
    (maphash (lambda (key pair)
               (when (or (not planning)
                         (let ((item (workbench-delivery--issue workbench-cc--data key index)))
                           (and (memq (plist-get item :state) '(active next))
                                (not (member (plist-get item :type)
                                             workbench-delivery-feature-types)))))
                 (push (cons (format "%s  %s" key (or (plist-get (cdr pair) :summary) "")) key)
                       options)))
             index)
    (sort options (lambda (a b) (string-lessp (car a) (car b))))))

(defun workbench-delivery-find ()
  "Find a ticket in the current snapshot. Read only the selected issue."
  (interactive)
  (workbench-delivery--open-detail
   (workbench-delivery--choose "Ticket: " (workbench-delivery--issue-options))))

(defun workbench-delivery--key ()
  "Return the key in focus, independently of the Jira assignee."
  (pcase workbench-delivery--page
    ((or 'detail 'source) workbench-delivery--ticket)
    ((or 'queue 'ready 'stories 'signals 'backlog 'board 'yesterday)
     (or (cdr-safe workbench-delivery--target) workbench-delivery--target))
    ('overview (or (cdr-safe workbench-delivery--target)
                   (plist-get (plist-get (workbench-delivery--row) :focus) :key)))))

(defun workbench-delivery-open-jira ()
  "Explicitly open the original issue using the existing Jira client."
  (interactive)
  (let ((key (workbench-delivery--key)) (message-log-max nil))
    (unless key (user-error "Select a Jira issue first"))
    (workbench-cc--open-ticket key)))

(defun workbench-delivery-create ()
  "Append a local workflow with the configured WIP limit."
  (interactive)
  (let ((id (workbench-delivery--id)))
    (workbench-delivery--save 'create id (workbench-delivery--read "Workflow name: "))
    (setq workbench-delivery--selected id)
    (workbench-delivery-overview)))

(defun workbench-delivery-feature ()
  "Link a Feature key to this workflow. Empty input removes the link."
  (interactive)
  (let* ((flow (workbench-delivery--current-flow))
         (focus (plist-get (workbench-delivery--row) :focus))
         (key (upcase (workbench-delivery--read
                       "Jira Feature key (empty to unlink): "
                       (or (plist-get flow :feature) (plist-get focus :parent))))))
    (workbench-delivery--save 'feature workbench-delivery--selected
                              (unless (string-empty-p key) key))
    (workbench-delivery-render)
    (workbench-cc-refresh)))

(defun workbench-delivery-lead ()
  "Name a local work lead from the home members. Jira ownership is untouched."
  (interactive)
  (let* ((person (and (eq workbench-delivery--page 'people)
                      (workbench-delivery--person workbench-delivery--plan
                                                  workbench-delivery--target)))
         (id (if person (or (plist-get person :home) (user-error "Allocate a home first"))
               (plist-get (workbench-delivery--current-flow) :id)))
         (row (workbench-delivery--by-id (plist-get workbench-delivery--model :rows) id))
         (lead (if person (plist-get person :id)
                 (workbench-delivery--choose-person (plist-get row :members) "Work lead: " t))))
    (workbench-delivery--save 'lead id lead)
    (workbench-delivery-render)))

(defun workbench-delivery--exception ()
  "Require an explicit local reason when exceeding a workflow's limit."
  (let ((reason (workbench-delivery--read "WIP limit reached. Exception reason (empty cancels): ")))
    (if (string-empty-p reason) (user-error "WIP limit unchanged") reason)))

(defun workbench-delivery--start (key &optional prepared)
  "Start KEY in the local plan, optionally requiring a PREPARED queue entry.
Release only Jira-verified completions. Never pull another Story automatically."
  (let* ((row (workbench-delivery--row))
         (flow (workbench-delivery--current-flow))
         (id (plist-get flow :id))
         (checked (plist-get workbench-cc--data :checked))
         (items (plist-get row :items))
         (issue (workbench-delivery--issue workbench-cc--data key))
         (done (cl-loop for i in items when (eq (plist-get i :state) 'done)
                        collect (plist-get i :key)))
         (count (+ (plist-get row :wip) (if (member key (plist-get row :observed)) 0 1))))
    (unless (and checked (workbench-delivery--known-p workbench-cc--data :wip)
                 (<= (- (float-time) checked) workbench-jira-refresh-interval)
                 (not (eq (plist-get row :state) 'unknown)))
      (user-error "Refresh before changing current work"))
    (when (or (not key) (memq (plist-get issue :state) '(done unknown)))
      (user-error "Choose an open Jira item"))
    (when (member key (plist-get flow :items)) (user-error "Already current"))
    (when (plist-get flow :outcome)
      (user-error "Release the local outcome before choosing current work"))
    (when (member (plist-get issue :type) workbench-delivery-feature-types)
      (user-error "Use F to link a Feature, then choose a Story"))
    (when (seq-some (lambda (other)
                      (and (not (equal id (plist-get other :id)))
                           (or (member key (workbench-delivery--keys (plist-get other :items)))
                               (and (plist-get issue :parent)
                                    (equal (plist-get issue :parent)
                                           (plist-get (plist-get other :flow) :feature))))))
                    (plist-get workbench-delivery--model :rows))
      (user-error "This work belongs to a different workflow"))
    (when (and (plist-get flow :feature)
               (not (and (equal (plist-get flow :feature) (plist-get issue :parent))
                         (member (plist-get issue :type) workbench-delivery-story-types))))
      (user-error "Select a direct Story of this Feature"))
    (when (or prepared (eq (plist-get issue :state) 'next))
      (unless (and (plist-get row :queue-known) (plist-get issue :prepared)
                   (member key (workbench-delivery--keys (plist-get row :candidates))))
        (user-error "Inspect Next first. A ranked Story, value and acceptance criteria are required")))
    (when (eq (plist-get issue :state) 'backlog)
      (user-error "Backlog stays separate. Choose a Story from Next"))
    (let ((reason (when (> count (plist-get flow :limit)) (workbench-delivery--exception))))
      (when (yes-or-no-p
             (format "Start %s in %s locally (WIP %s/%s)? Jira stays unchanged. "
                     key (plist-get flow :name) count (plist-get flow :limit)))
        (workbench-delivery--save 'start id key done reason)
        (workbench-delivery-overview)))))

(defun workbench-delivery-start ()
  "Deliberately start the agreed next ticket, if prepared."
  (interactive)
  (let ((key (plist-get (workbench-delivery--current-flow) :next)))
    (unless key (user-error "Use n to choose a next Story first"))
    (workbench-delivery--start key t)))

(defun workbench-delivery--register ()
  "Register a collaborator with an explicit Jira ID or a new local ID."
  (let* ((name (workbench-delivery--read "Display name: "))
         (account (workbench-delivery--read "Jira account ID (empty for a local ID): "))
         (id (if (string-empty-p account) (workbench-delivery--id) (concat "jira:" account))))
    (workbench-delivery--save 'register id name)
    (setq workbench-delivery--target id)
    (workbench-delivery-render)))

(defun workbench-delivery-add-account ()
  "Add an exact Jira account from already opened tickets, with no directory scan."
  (interactive)
  (unless (eq workbench-delivery--page 'people) (user-error "Open People with p first"))
  (let (options)
    (dolist (entry (plist-get workbench-cc--data :evidence))
      (let* ((issue (cdr entry))
             (account (plist-get issue :account-id))
             (name (plist-get issue :assignee))
             (id (and account (concat "jira:" account))))
        (when (and name id (plist-get issue :full) (not (plist-get issue :unavailable))
                   (not (workbench-delivery--by-id (plist-get workbench-delivery--plan :people) id)))
          (cl-pushnew (cons (format "%s   [%s]" name account) (cons id name)) options :test #'equal))))
    (unless options
      (user-error "No new verified accounts. Inspect a ticket first or use a to add a person"))
    (let ((choice (workbench-delivery--choose "Add Jira account locally: " options)))
      (workbench-delivery--save 'register (car choice) (cdr choice))
      (setq workbench-delivery--target (car choice))
      (workbench-delivery-render))))

(defun workbench-delivery-add ()
  "Register a person on People or associate existing current work."
  (interactive)
  (if (eq workbench-delivery--page 'people)
      (workbench-delivery--register)
    (workbench-delivery--current-flow)
    (workbench-delivery--start
     (if (memq workbench-delivery--page '(detail stories signals))
         (workbench-delivery--key)
       (workbench-delivery--choose "Current Jira ticket: " (workbench-delivery--issue-options t))))))

(defun workbench-delivery-next ()
  "Show this workflow's ranked Next queue or choose the highlighted Story."
  (interactive)
  (let* ((row (workbench-delivery--row)) (flow (workbench-delivery--current-flow)))
    (unless (plist-get row :queue-known) (user-error "Next unavailable. Press R to retry"))
    (if (eq workbench-delivery--page 'queue)
        (let ((key workbench-delivery--target))
          (unless (member key (workbench-delivery--keys (plist-get row :candidates)))
            (user-error "Choose an item in Next"))
          (workbench-delivery--save 'next (plist-get flow :id) key)
          (workbench-delivery-overview))
      (workbench-delivery--goto 'queue (plist-get flow :next)))))

(defun workbench-delivery-organise ()
  "Manage the current workflow and its local planning context."
  (interactive)
  (if (not (workbench-delivery--row)) (workbench-delivery-create)
    (let* ((flow (workbench-delivery--current-flow)) (id (plist-get flow :id))
           (action (workbench-delivery--choose
                    "Workflow: "
                    '(("Create workflow" . create) ("Rename" . rename)
                      ("Link or change Feature" . feature) ("Purpose" . intent)
                      ("Set local outcome" . outcome) ("Reorder" . order)
                      ("Nominate or clear work lead" . lead) ("WIP limit" . limit)
                      ("Edit WIP exception" . exception)
                      ("Clear next choice" . clear) ("Release local work" . release)
                      ("Archive workflow" . archive)))))
      (pcase action
        ('create (workbench-delivery-create))
        ('feature (workbench-delivery-feature))
        ('lead (workbench-delivery-lead))
        ('rename (workbench-delivery--save 'rename id
                                           (workbench-delivery--read "Name: " (plist-get flow :name))))
        ('clear (workbench-delivery--save 'next id nil))
        ((or 'intent 'outcome)
         (when (and (eq action 'outcome) (not (plist-get flow :outcome))
                    (plist-get flow :feature))
           (let ((row (workbench-delivery--row)))
             (when (or (eq (plist-get row :state) 'unknown) (> (plist-get row :wip) 0))
               (user-error "Check the current Feature work before setting a local outcome"))))
         (let ((text (workbench-delivery--read "Local planning text: "
                                                 (plist-get flow (if (eq action 'intent) :intent :outcome)))))
           (workbench-delivery--save action id (unless (string-empty-p text) text))))
        ('order (workbench-delivery--save 'order id (1- (read-number "Position (from 1): "))))
        ('exception
         (let ((reason (workbench-delivery--read "Exception reason (empty clears): "
                                                (plist-get flow :exception))))
           (workbench-delivery--save 'exception id (unless (string-empty-p reason) reason))))
        ('limit
         (let ((limit (read-number "Active work limit: " (plist-get flow :limit))))
           (workbench-delivery--save 'limit id limit
                                     (when (> (max (workbench-delivery--planned-count flow)
                                                   (plist-get (workbench-delivery--row) :wip)) limit)
                                       (workbench-delivery--exception)))))
        ('release
         (let ((key (unless (plist-get flow :outcome)
                      (workbench-delivery--choose "Remove from local plan: "
                                                  (mapcar (lambda (k) (cons k k))
                                                          (plist-get flow :items))))))
           (when (yes-or-no-p "Release locally only? In-progress Stories stay visible. ")
             (workbench-delivery--save 'release id key))))
        ('archive
         (when (yes-or-no-p "Archive the workflow and free its local allocations? ")
           (workbench-delivery--save 'archive id)
           (workbench-delivery-overview))))
      (workbench-delivery-render))))

(defun workbench-delivery-people ()
  "Show allocations with the selected workflow's members in reach."
  (interactive)
  (let ((member (car (plist-get (workbench-delivery--row) :members))))
    (workbench-delivery--goto 'people (plist-get member :id))))

(defun workbench-delivery--allocate (action)
  "Preview local ACTION on a person with a keyboard-driven workflow picker."
  (let* ((id (if (eq workbench-delivery--page 'people) workbench-delivery--target
               (workbench-delivery--choose-person
                (plist-get workbench-delivery--plan :people) "Collaborator: ")))
         (person (workbench-delivery--person workbench-delivery--plan id)))
    (setq workbench-delivery--allocation (cons action (plist-get person :id)))
    (workbench-delivery--goto 'allocate)))

(defun workbench-delivery-move ()
  "Choose a new local home or remove a home allocation."
  (interactive)
  (workbench-delivery--allocate 'move))

(defun workbench-delivery-support ()
  "Choose temporary support or end it without moving the home allocation."
  (interactive)
  (workbench-delivery--allocate 'support))

(defun workbench-delivery--confirm-allocation ()
  "Save exactly one local move or support request from the picker."
  (let ((action (car workbench-delivery--allocation))
        (id (cdr workbench-delivery--allocation))
        (target workbench-delivery--target))
    (unless target (user-error "Select a workflow or clear the allocation"))
    (workbench-delivery--save action id (unless (eq target 'clear) target))
    (workbench-delivery-back)
    (unless (eq workbench-delivery--page 'people) (workbench-delivery--goto 'people id))))

(provide 'workbench-delivery-actions)
;;; delivery-actions.el ends here
