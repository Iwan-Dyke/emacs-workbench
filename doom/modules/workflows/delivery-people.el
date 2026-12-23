;;; workflows/delivery-people.el --- Project picker and local allocation -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(defvar workbench-cc--data)
(defvar workbench-delivery--plan)
(defvar workbench-delivery--page)
(defvar workbench-delivery--history)
(defvar workbench-delivery--target)
(defvar workbench-delivery--allocation)
(defvar workbench-delivery--people-page-size)
(defvar workbench-jira-refresh-interval)
(declare-function workbench-delivery--row "delivery-session")
(declare-function workbench-delivery--scope "delivery-plan")
(declare-function workbench-delivery--person "delivery-plan")
(declare-function workbench-delivery--by-id "delivery-plan")
(declare-function workbench-delivery--id "delivery-plan")
(declare-function workbench-delivery--text-p "delivery-plan")
(declare-function workbench-delivery--flows "delivery-plan")
(declare-function workbench-delivery--read "delivery-actions")
(declare-function workbench-delivery--choose-person "delivery-actions")
(declare-function workbench-delivery--save "delivery-session")
(declare-function workbench-delivery--api-people "delivery-api")
(declare-function workbench-delivery--goto "delivery")
(declare-function workbench-delivery-render "delivery")
(declare-function workbench-cc--owner-p "command-centre")
(declare-function workbench-async-cancel "../tools/async-eval")

(defvar-local workbench-delivery--directory nil "One private page of project suggestions.")
(defvar-local workbench-delivery--people-request nil)

(defun workbench-delivery--account (account name)
  "Project an exact ACCOUNT and NAME onto the two local identity fields."
  (when (and (workbench-delivery--text-p account 195)
             (not (string-match-p "[[:space:]]" account))
             (workbench-delivery--text-p name 100))
    (list :id (concat "jira:" account) :name name)))

(defun workbench-delivery--directory-rows (users)
  "Keep only active human USERS with a usable account ID. Drop emails and metadata."
  (let (rows)
    (seq-doseq (user users)
      (when-let* (((hash-table-p user))
                  ((eq t (gethash "active" user)))
                  ((member (gethash "accountType" user) '(nil "atlassian")))
                  (person (workbench-delivery--account (gethash "accountId" user)
                                                        (gethash "displayName" user)))
                  ((not (workbench-delivery--by-id rows (plist-get person :id)))))
        (push person rows)))
    (sort rows (lambda (a b) (string-lessp (downcase (plist-get a :name))
                                          (downcase (plist-get b :name)))))))

(defun workbench-delivery--ticket-people (query)
  "Find verified assignees on already opened issues matching QUERY locally."
  (let ((case-fold-search t) people)
    (dolist (entry (plist-get workbench-cc--data :evidence))
      (when-let* ((issue (cdr entry)) ((plist-get issue :full))
                  ((not (plist-get issue :unavailable)))
                  (person (workbench-delivery--account (plist-get issue :account-id)
                                                        (plist-get issue :assignee)))
                  ((string-match-p (regexp-quote query) (plist-get person :name)))
                  ((not (workbench-delivery--by-id people (plist-get person :id)))))
        (push person people)))
    people))

(defun workbench-delivery--cancel-people ()
  "Invalidate a directory read before navigating away or changing scope."
  (when workbench-delivery--people-request
    (setq workbench-delivery--people-request nil)
    (workbench-async-cancel 'delivery-people)))

(defun workbench-delivery--browse-people (query offset &optional force)
  "Fetch one page of project accounts matching QUERY at OFFSET.
Reuse a recent response for the same scope unless FORCE is non-nil."
  (let* ((scope (workbench-delivery--scope))
         (page workbench-delivery--directory)
         (same (and (equal scope (plist-get page :scope))
                    (equal query (plist-get page :query))
                    (equal offset (plist-get page :offset))))
         (verified (and same (plist-get page :verified)))
         (owner (current-buffer))
         (request (list scope query offset)))
    (unless (and same (not force)
                 (or workbench-delivery--people-request
                     (and verified (< (- (float-time) verified) workbench-jira-refresh-interval))))
      (workbench-delivery--cancel-people)
      (setq workbench-delivery--people-request request
            workbench-delivery--directory
            (list :scope scope :query query :offset offset :verified verified
                  :people (and verified (plist-get page :people)) :error nil))
      (unless same (setq workbench-delivery--target nil))
      (workbench-delivery--api-people
       query offset
       (lambda (result)
         (when (workbench-cc--owner-p owner)
           (with-current-buffer owner
             (when (and (eq request workbench-delivery--people-request)
                        (eq workbench-delivery--page 'directory)
                        (equal scope (workbench-delivery--scope)))
               (setq workbench-delivery--people-request nil)
               (if (vectorp result)
                   (setf (plist-get workbench-delivery--directory :verified) (float-time)
                         (plist-get workbench-delivery--directory :people)
                         (workbench-delivery--directory-rows result))
                 (setf (plist-get workbench-delivery--directory :error)
                       (if (and result (symbolp result)) result 'invalid))
                 (unless verified
                   (setf (plist-get workbench-delivery--directory :people)
                         (workbench-delivery--ticket-people query))))
               (workbench-delivery-render)))))))
    (workbench-delivery-render)))

(defun workbench-delivery-add-account ()
  "Browse project accounts without registering or moving anybody yet."
  (interactive)
  (unless (eq workbench-delivery--page 'directory)
    (workbench-delivery--goto 'directory))
  (workbench-delivery--browse-people "" 0))

(defun workbench-delivery-search-people ()
  "Filter the project directory by name. An empty search returns to the list."
  (interactive)
  (let ((query (workbench-delivery--read "Search Jira by name (empty for all): ")))
    (when (> (length query) 100) (user-error "Search with up to 100 characters"))
    (workbench-delivery--browse-people query 0)))

(defun workbench-delivery--people-page (step)
  "Change the Jira project search range by STEP pages or retry with zero."
  (let ((offset (+ (plist-get workbench-delivery--directory :offset)
                   (* step workbench-delivery--people-page-size))))
    (unless (and (>= offset 0) (< offset 1000)) (user-error "End of Jira search range"))
    (workbench-delivery--browse-people (plist-get workbench-delivery--directory :query)
                                       offset (zerop step))))

(defun workbench-delivery-people ()
  "Show allocations with the selected workflow's members in reach."
  (interactive)
  (let ((member (car (plist-get (workbench-delivery--row) :members))))
    (workbench-delivery--goto 'people (plist-get member :id))))

(defun workbench-delivery--show-person (id)
  "Focus ID in People, dropping any finished picker from the return path."
  (let ((history workbench-delivery--history))
    (while (memq (caar history) '(people directory allocate)) (setq history (cdr history)))
    (workbench-delivery--goto 'people id)
    (setq workbench-delivery--history history)))

(defun workbench-delivery--register ()
  "Create a local collaborator with just a name, never guessing a Jira ID."
  (let ((name (workbench-delivery--read "Name for the local plan: "))
        (id (workbench-delivery--id)))
    (unless (workbench-delivery--text-p name 100) (user-error "Enter a name up to 100 characters"))
    (workbench-delivery--save 'register id name)
    (workbench-delivery--show-person id)))

(defun workbench-delivery--name-only ()
  "Return name-only collaborators. Do not infer account matches from names."
  (seq-filter (lambda (person) (string-prefix-p "local:" (plist-get person :id)))
              (plist-get workbench-delivery--plan :people)))

(defun workbench-delivery--directory-person ()
  "Resolve only the selected suggestion from this work scope."
  (when (eq workbench-delivery--page 'directory)
    (unless (equal (workbench-delivery--scope) (plist-get workbench-delivery--directory :scope))
      (user-error "Reopen the Jira directory for this project"))
    (or (workbench-delivery--by-id (plist-get workbench-delivery--directory :people)
                                   workbench-delivery--target)
        (user-error "Select a Jira person first"))))

(defun workbench-delivery-connect ()
  "Explicitly link a name-only collaborator to the selected Jira account."
  (interactive)
  (let* ((account (workbench-delivery--directory-person))
         (id (plist-get account :id))
         (locals (workbench-delivery--name-only))
         (message-log-max nil))
    (unless (and account locals) (user-error "Choose a Jira account to link to a local name"))
    (when (workbench-delivery--by-id (plist-get workbench-delivery--plan :people) id)
      (user-error "This Jira account is already in your plan"))
    (let* ((old (workbench-delivery--choose-person locals "Link local name: "))
           (person (workbench-delivery--person workbench-delivery--plan old)))
      (when (yes-or-no-p
             (format "Link %s locally to %s [%s] and keep their workflow roles? "
                     (plist-get person :name) (plist-get account :name) id))
        (workbench-delivery--save 'connect old id (plist-get account :name))
        (workbench-delivery--show-person id)))))

(defun workbench-delivery-forget ()
  "Remove the selected person from the local plan after confirmation.
Only people with no home or support allocation can be forgotten. Jira is untouched."
  (interactive)
  (unless (eq workbench-delivery--page 'people) (user-error "Open People to forget someone"))
  (let ((person (workbench-delivery--person workbench-delivery--plan workbench-delivery--target)))
    (when (yes-or-no-p (format "Forget %s [%s] from the local plan? Jira is not changed. "
                               (plist-get person :name) (plist-get person :id)))
      (workbench-delivery--save 'forget (plist-get person :id))
      (workbench-delivery--goto 'people nil))))

(defun workbench-delivery--allocate (action)
  "Preview local ACTION on a person with a keyboard-driven workflow picker."
  (unless (workbench-delivery--flows workbench-delivery--plan)
    (user-error "Press W to create a workflow first"))
  (let* ((people (plist-get workbench-delivery--plan :people))
         (id (if (memq workbench-delivery--page '(people directory))
                 workbench-delivery--target
               (workbench-delivery--choose-person people "Collaborator: ")))
         (existing (workbench-delivery--by-id people id))
         (candidate (workbench-delivery--directory-person)))
    (unless (or existing candidate) (user-error "Select a person first"))
    (setq workbench-delivery--allocation
          (list :action action :id id :new (unless existing candidate)
                :scope (workbench-delivery--scope)))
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
  (let* ((action (plist-get workbench-delivery--allocation :action))
         (id (plist-get workbench-delivery--allocation :id))
         (candidate (plist-get workbench-delivery--allocation :new))
         (target workbench-delivery--target))
    (unless (equal (plist-get workbench-delivery--allocation :scope) (workbench-delivery--scope))
      (user-error "The project changed. Reopen People"))
    (unless (and target (not (and candidate (eq target 'clear))))
      (user-error "Select a workflow first"))
    (workbench-delivery--save action id (unless (eq target 'clear) target)
                              (plist-get candidate :name))
    (workbench-delivery--show-person id)))

(provide 'workbench-delivery-people)
;;; delivery-people.el ends here
