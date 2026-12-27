;;; workflows/delivery-session.el --- Planning and refresh lifecycle -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(defvar workbench-delivery--detail-error)
(defvar workbench-delivery--page)
(defvar workbench-delivery--pending)
(defvar workbench-delivery--ticket)
(declare-function workbench-delivery--read-issue "delivery-data")
(declare-function workbench-delivery--work-profile-p "delivery-api")
(declare-function workbench-delivery--ink "delivery-text-core")
(declare-function workbench-delivery--muted "delivery-text-core")
(declare-function workbench-delivery--ticket-body "delivery-ticket")

(defvar workbench-cc--data)
(defvar workbench-cc--buffer-name)
(defvar workbench-cc--latest-refresh)
(declare-function workbench-cc--publish-issue "command-centre")
(defvar workbench-delivery-fields)
(defvar workbench-delivery-headings)
(defvar workbench-delivery-feature-types)
(defvar workbench-delivery-story-types)
(defvar workbench-delivery-todo-statuses)
(defvar workbench-delivery-queue-order)
(defvar workbench-delivery-ready-depth)
(declare-function workbench-cc--owner-p "command-centre")
(declare-function workbench-cc-refresh "command-centre")
(declare-function workbench-jira--config-form "../tools/jira")
(declare-function workbench-async-eval "../tools/async-eval")
(declare-function workbench-async-cancel "../tools/async-eval")
(declare-function workbench-delivery--api-comments "delivery-api")
(declare-function workbench-delivery--api-history "delivery-api")
(declare-function workbench-delivery--history-rows "delivery-model")
(defvar workbench/profile)
(declare-function workbench-delivery--comment-page "delivery-evidence")
(declare-function workbench-delivery-render "delivery")
(declare-function workbench-delivery--scope "delivery-plan")
(declare-function workbench-delivery--change "delivery-plan")
(declare-function workbench-delivery--flows "delivery-plan")
(declare-function workbench-delivery--load "delivery-store")
(declare-function workbench-delivery--store "delivery-store")
(declare-function workbench-delivery--collect "delivery-data")
(declare-function workbench-delivery--index "delivery-data")
(declare-function workbench-delivery--signature "delivery-data")
(declare-function workbench-delivery--merge "delivery-data")
(declare-function workbench-delivery--known "delivery-data")
(declare-function workbench-delivery--preserve-evidence "delivery-data")

(defvar-local workbench-delivery--active nil)
(defvar-local workbench-delivery--plan nil)
(defvar-local workbench-delivery--token nil)
(defvar-local workbench-delivery--plan-error nil)
(defvar-local workbench-delivery--model nil)
(defvar-local workbench-delivery--resolutions nil
  "Recent Jira resolutions for the linked people.
Not the page return stack, which is `workbench-delivery--history'.")
(defvar-local workbench-delivery--resolutions-pending nil)
(defvar workbench-jira-refresh-interval)
(defvar workbench-jira-project)
(defun workbench-delivery--install (pair)
  "Publish a validated, durable plan and revision token from PAIR."
  (setq workbench-delivery--plan (car pair)
        workbench-delivery--token (cdr pair)
        workbench-delivery--plan-error nil))

(defun workbench-delivery--ensure-plan ()
  "Load local state once. Do not silently replace unreadable state."
  (unless (or workbench-delivery--plan-error
              (and workbench-delivery--plan
                   (equal (plist-get workbench-delivery--plan :scope)
                          (workbench-delivery--scope))))
    (condition-case nil
        (workbench-delivery--install (workbench-delivery--load))
      (error (setq workbench-delivery--plan nil workbench-delivery--token nil
                   workbench-delivery--plan-error t)))))

(defun workbench-delivery--save (action &rest args)
  "Apply a local ACTION with ARGS. Never call Jira from an allocation edit."
  (when (or workbench-delivery--plan-error (not workbench-delivery--plan))
    (user-error "Plan unavailable. Reload or recover it before editing"))
  (let ((plan (apply #'workbench-delivery--change workbench-delivery--plan action args)))
    (workbench-delivery--install (workbench-delivery--store plan workbench-delivery--token))))

(defun workbench-delivery-reload ()
  "Reload the current local plan from disk and refresh its Jira evidence."
  (interactive)
  (with-current-buffer workbench-cc--buffer-name
    (workbench-delivery--install (workbench-delivery--load))
    (workbench-delivery-render)
    (workbench-cc-refresh)))

(defun workbench-delivery-recover ()
  "Recover the previous local revision and keep the replaced bytes separately."
  (interactive)
  (with-current-buffer workbench-cc--buffer-name
    (when (yes-or-no-p "Replace this local plan with its previous saved revision? ")
      (workbench-delivery--install (workbench-delivery--store nil nil t))
      (workbench-delivery-render)
      (workbench-cc-refresh))))

(defun workbench-delivery--arguments ()
  "Pass only issue references and update stamps into the collection worker."
  (with-current-buffer workbench-cc--buffer-name
    (workbench-delivery--ensure-plan)
    (let* ((flows (workbench-delivery--flows workbench-delivery--plan))
           (current (cl-loop for f in flows append (copy-sequence (plist-get f :items))))
           (features (delq nil (mapcar (lambda (f) (plist-get f :feature)) flows))))
      (list current
            (delq nil (mapcar (lambda (f) (plist-get f :next)) flows))
            (workbench-delivery--known workbench-cc--data (append current features))
            features (workbench-delivery--history-accounts)))))

(defun workbench-delivery--worker-setup ()
  "Set up only the read path in a clean asynchronous child."
  `(progn
     (load ,(expand-file-name "modules/tools/async-eval.el" doom-user-dir) nil t)
     ,@(mapcar (lambda (file) `(load ,(expand-file-name
                                       (concat "modules/workflows/delivery-" file ".el")
                                       doom-user-dir) nil t))
               '("evidence" "api" "stories" "data"))
     (setq workbench/profile ,workbench/profile
           workbench-delivery-fields ',workbench-delivery-fields
           workbench-delivery-headings ',workbench-delivery-headings
           workbench-delivery-feature-types ',workbench-delivery-feature-types
           workbench-delivery-story-types ',workbench-delivery-story-types
           workbench-delivery-todo-statuses ',workbench-delivery-todo-statuses
           workbench-delivery-queue-order ,workbench-delivery-queue-order
           workbench-delivery-ready-depth ,workbench-delivery-ready-depth)))

(defun workbench-delivery--collect-form ()
  "Build the delivery branch of the existing Command Centre collection."
  `(progn ,(workbench-delivery--worker-setup)
          (apply #'workbench-delivery--collect ',(workbench-delivery--arguments))))

(defun workbench-delivery--sync (request)
  "Collect and merge synchronously for the developer command with REQUEST."
  (workbench-delivery--merge workbench-cc--data
                             (apply #'workbench-delivery--collect
                                    (workbench-delivery--arguments))
                             request))

(defun workbench-delivery--cancel-detail ()
  "Invalidate outstanding detail reads without cancelling a shared refresh."
  (when workbench-delivery--pending
    (setq workbench-delivery--pending nil)
    (workbench-async-cancel 'delivery-issue)
    (workbench-async-cancel 'delivery-comments)))

(defun workbench-delivery--accept-detail (key issue)
  "Merge one explicitly requested ISSUE for KEY with verified evidence."
  (let* ((entries (plist-get workbench-cc--data :evidence))
         (old (cdr (assoc key entries)))
         (fresh (and (equal key (plist-get issue :key))
                     (workbench-delivery--preserve-evidence issue old))))
    (if (or (not fresh) (plist-get fresh :unavailable))
        (setq workbench-delivery--detail-error key)
      (setq workbench-delivery--detail-error nil)
      (workbench-cc--publish-issue
       key (plist-put fresh :signature
                      (workbench-delivery--signature
                       (workbench-delivery--index workbench-cc--data) key))))))

(defun workbench-delivery--fetch-ticket (key callback &optional more)
  "Read original KEY. Deliver (issue waiting-for-comments) to CALLBACK.
If the raw issue has a partial thread, publish its fields immediately and
request just the first page. With MORE, extend that issue by one page."
  (cl-labels
      ((comments (issue offset)
         (workbench-delivery--api-comments
          key offset
          (lambda (page)
            (funcall callback (workbench-delivery--comment-page issue page offset) nil)))))
    (if more (comments more (plist-get more :comment-offset))
      (workbench-async-eval
       'delivery-issue
       `(progn
          (load ,(expand-file-name "modules/tools/shell.el" doom-user-dir) nil t)
          ,(workbench-jira--config-form)
          (load ,(expand-file-name "modules/tools/jira.el" doom-user-dir) nil t)
          ,(workbench-delivery--worker-setup)
          (workbench-delivery--read-issue ,key))
       (lambda (result)
         (if (and (equal (plist-get result :key) key)
                  (memq (plist-get result :comment-state) '(partial unavailable)))
             (when (funcall callback result t) (comments result 0))
           (funcall callback result nil)))
       30 "Jira detail"))))

(defun workbench-delivery--request-detail (&optional force more)
  "Read the selected issue unless cached or pending.
FORCE retries an explicit request. MORE extends a partial comment thread.
Reject a late response even if the user has since selected the same key."
  (let* ((key workbench-delivery--ticket)
         (cached (cdr (assoc key (plist-get workbench-cc--data :evidence))))
         (owner (current-buffer))
         (generation workbench-cc--latest-refresh)
         ;; A user can leave after the issue arrives but before the first
         ;; thread page does. Resume only that page on the next visit.
         (thread (or more
                     (and (not force) (plist-get cached :full)
                          (not (or (plist-get cached :unavailable)
                                   (plist-get cached :comment-offset)
                                   (plist-get cached :comment-error)))
                          (memq (plist-get cached :comment-state) '(partial unavailable))
                          (plist-put (copy-sequence cached) :comment-offset 0))))
         (request (cons key generation)))
    (when (and workbench-delivery--pending (not (equal workbench-delivery--pending request)))
      (workbench-delivery--cancel-detail))
    (when (and (workbench-delivery--work-profile-p)
               (memq workbench-delivery--page '(detail source)) key
               (not workbench-delivery--pending)
               (or force thread (not (plist-get cached :full)) (plist-get cached :unavailable)))
      (setq workbench-delivery--pending request workbench-delivery--detail-error nil)
      (workbench-delivery--fetch-ticket
       key
       (lambda (result waiting)
         (when (workbench-cc--owner-p owner)
           (with-current-buffer owner
             (when (eq request workbench-delivery--pending)
               (if (not (and (workbench-delivery--work-profile-p)
                             (eq generation workbench-cc--latest-refresh)
                             (equal key workbench-delivery--ticket)))
                   (setq workbench-delivery--pending nil)
                 (workbench-delivery--accept-detail key result)
                 (unless (and waiting (not workbench-delivery--detail-error))
                   (setq workbench-delivery--pending nil))
                 (workbench-delivery-render)
                 (eq request workbench-delivery--pending))))))
       thread))))

(defun workbench-delivery-more-comments ()
  "Load one earlier page of the current ticket's comments."
  (interactive)
  (let ((issue (cdr (assoc workbench-delivery--ticket (plist-get workbench-cc--data :evidence)))))
    (unless (and (eq workbench-delivery--page 'source) (plist-get issue :comment-offset)
                 (not (plist-get issue :unavailable)))
      (user-error "No earlier page of comments available"))
    (workbench-delivery--request-detail nil issue)
    (workbench-delivery-render)))

(defun workbench-delivery--history-accounts ()
  "Return the linked Jira account IDs of every person in the local plan."
  (cl-loop for person in (plist-get workbench-delivery--plan :people)
           for id = (plist-get person :id)
           when (string-prefix-p "jira:" id) collect (substring id 5)))

(defun workbench-delivery--cancel-history ()
  "Release the optional history request and invalidate its callback first."
  (when workbench-delivery--resolutions-pending
    (setq workbench-delivery--resolutions-pending nil)
    (workbench-async-cancel 'delivery-history)))

(defun workbench-delivery--request-history (&optional force)
  "Read recent resolutions once for the plan. FORCE skips a fresh answer.
A different owner, account set, project or refresh invalidates the reply."
  (let* ((accounts (and (workbench-delivery--work-profile-p) (workbench-delivery--history-accounts)))
         (scope (and accounts (workbench-delivery--scope)))
         (request (list workbench-cc--latest-refresh scope accounts))
         (owner (current-buffer))
         (history workbench-delivery--resolutions)
         (fresh (and (not force) (plist-get history :fetched)
                     (equal accounts (plist-get history :accounts))
                     (equal scope (plist-get history :scope))
                     (< (- (float-time) (plist-get history :fetched)) workbench-jira-refresh-interval))))
    (unless (equal request workbench-delivery--resolutions-pending)
      (workbench-delivery--cancel-history))
    (cond
     ((null accounts) (setq workbench-delivery--resolutions nil))
     ((or fresh workbench-delivery--resolutions-pending))
     (t
      (setq workbench-delivery--resolutions-pending request)
      (workbench-delivery--api-history
       accounts
       (lambda (reply)
         (when (workbench-cc--owner-p owner)
           (with-current-buffer owner
             (when (eq request workbench-delivery--resolutions-pending)
               (setq workbench-delivery--resolutions-pending nil)
               (when (and workbench-delivery--active (workbench-delivery--work-profile-p)
                          (eq (car request) workbench-cc--latest-refresh)
                          (equal scope (workbench-delivery--scope))
                          (equal accounts (workbench-delivery--history-accounts)))
                 (let* ((issues (and (hash-table-p reply) (gethash "issues" reply)))
                        (rows (and (vectorp issues) (workbench-delivery--history-rows reply))))
                   (setq workbench-delivery--resolutions
                         (if (and (vectorp issues) (= (length rows) (length issues))
                                  (cl-every (lambda (r)
                                              (and (member (plist-get r :account-id) accounts)
                                                   (string-prefix-p (concat workbench-jira-project "-")
                                                                    (plist-get r :key))))
                                            rows))
                             (list :rows rows :accounts accounts :scope scope :fetched (float-time)
                                   :limited (or (eq (gethash "isLast" reply) :false)
                                                (gethash "nextPageToken" reply)))
                           (list :error 'unavailable :accounts accounts :scope scope))))
                 (workbench-delivery-render)))))))))))

(defun workbench-delivery--after-refresh ()
  "Top up changed evidence for the one open issue and report partial reads."
  (unless (plist-get workbench-cc--data :refresh-failed)
    (workbench-delivery--request-detail (equal workbench-delivery--detail-error
                                                workbench-delivery--ticket)))
  (workbench-delivery--request-history)
  (message "%s" (plist-get workbench-delivery--model :freshness)))

(defun workbench-delivery-read-board-ticket (key &optional more)
  "Read KEY from the standalone Canvas board, optionally extending MORE.
This older view does not own a delivery plan or its evidence cache."
  (unless (workbench-delivery--work-profile-p) (user-error "Jira details require the work profile"))
  (let ((owner (get-buffer workbench-cc--buffer-name)) (help-window-select t)
        (request (list key)) buffer)
    (with-help-window "*Jira ticket*"
      (with-current-buffer standard-output
        (setq buffer (current-buffer))
        (setq-local word-wrap t truncate-lines nil truncate-partial-width-windows nil
                    line-prefix "  " wrap-prefix "  " workbench-delivery--pending request)
        (add-hook 'kill-buffer-hook #'workbench-delivery--cancel-detail nil t)
        (add-hook 'quit-window-hook #'workbench-delivery--cancel-detail nil t)
        (insert "\n" key "    Reading ticket…\n")))
    (workbench-delivery--fetch-ticket
     key
     (lambda (issue waiting)
       (when (and (buffer-live-p buffer) (workbench-cc--owner-p owner))
         (with-current-buffer buffer
           (when (and (eq request workbench-delivery--pending)
                      (workbench-delivery--work-profile-p))
             (let ((inhibit-read-only t)
                   (ok (equal key (plist-get issue :key)))
                   (saved (point)))
               (unless waiting (setq workbench-delivery--pending nil))
               (erase-buffer)
               (insert "\n" (workbench-delivery--ink key 'font-lock-keyword-face)
                       (workbench-delivery--muted "    ·    q back to board\n\n")
                       (workbench-delivery--ink (or (plist-get issue :summary) "Ticket unavailable")
                                                'workbench-delivery-title) "\n")
               (when ok (workbench-delivery--ticket-body issue nil #'workbench-delivery-read-board-ticket))
               (goto-char (min saved (point-max)))
               (set-buffer-modified-p nil)
               ok)))))
     more)))

(provide 'workbench-delivery-session)
;;; delivery-session.el ends here
