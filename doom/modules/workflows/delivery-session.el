;;; workflows/delivery-session.el --- Planning and refresh lifecycle -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'seq)
(require 'subr-x)

(defvar doom-user-dir)
(defvar workbench-cc--data)
(defvar workbench-cc--buffer-name)
(defvar workbench-cc--latest-refresh)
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
(declare-function workbench-delivery--held-rows "delivery-model")
(declare-function workbench-delivery--api-held "delivery-api")
(declare-function workbench-delivery--comment-page "delivery-evidence")
(declare-function workbench-delivery-render "delivery")
(declare-function workbench-delivery--by-id "delivery-plan")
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
  "Recent resolutions by the linked people: (:rows :fetched :limited :accounts :error).
Not the page return stack, which is `workbench-delivery--history'.")
(defvar-local workbench-delivery--resolutions-pending nil)
(defvar-local workbench-delivery--held nil
  "Features assigned to the linked people: (:rows :keys :fetched :accounts :error).")
(defvar-local workbench-delivery--held-pending nil)
(defvar workbench-jira-refresh-interval)
(defvar workbench-jira-project)
(defvar-local workbench-delivery--page 'overview)
(defvar-local workbench-delivery--selected nil "Selected workflow ID.")
(defvar-local workbench-delivery--target nil "Selected person, choice or ticket key.")
(defvar-local workbench-delivery--ticket nil "Ticket displayed in detail.")
(defvar-local workbench-delivery--history nil)
(defvar-local workbench-delivery--allocation nil)
(defvar-local workbench-delivery--pending nil)
(defvar-local workbench-delivery--detail-error nil)
(defvar-local workbench-delivery--new-page nil)
(defvar-local workbench-delivery--expanded nil)
(defvar-local workbench-delivery--layout-mode 'auto)
(defvar-local workbench-delivery--canvas nil)
(defvar-local workbench-delivery--zoom nil)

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

(defun workbench-delivery--row ()
  "Return the currently selected workflow row, or nil."
  (workbench-delivery--by-id (plist-get workbench-delivery--model :rows)
                             workbench-delivery--selected))

(defun workbench-delivery--arguments ()
  "Pass only issue references and update stamps into the collection worker."
  (with-current-buffer workbench-cc--buffer-name
    (workbench-delivery--ensure-plan)
    (let ((flows (workbench-delivery--flows workbench-delivery--plan)))
      (list (cl-loop for f in flows append (copy-sequence (plist-get f :items)))
            (delq nil (mapcar (lambda (f) (plist-get f :next)) flows))
            (workbench-delivery--known workbench-cc--data)
            ;; Features by hand, plus the ones the people are assigned in this project.
            (delete-dups
             (append (delq nil (mapcar (lambda (f) (plist-get f :feature)) flows))
                     (seq-filter (lambda (key) (string-prefix-p (concat workbench-jira-project "-") key))
                                 (plist-get workbench-delivery--held :keys))))
            (cl-loop for person in (plist-get workbench-delivery--plan :people)
                     for id = (plist-get person :id)
                     when (string-prefix-p "jira:" id) collect (substring id 5))))))

(defun workbench-delivery--worker-setup ()
  "Set up only the read path in a clean asynchronous child."
  `(progn
     ,@(mapcar (lambda (file) `(load ,(expand-file-name
                                       (concat "modules/workflows/delivery-" file ".el")
                                       doom-user-dir) nil t))
               '("evidence" "stories" "data"))
     (setq workbench-delivery-fields ',workbench-delivery-fields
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
      (setf (plist-get fresh :signature)
            (workbench-delivery--signature (workbench-delivery--index workbench-cc--data) key)
            (plist-get workbench-cc--data :evidence)
            (cons (cons key fresh) (assoc-delete-all key (copy-sequence entries)))))))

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
    (when (and (memq workbench-delivery--page '(detail source)) key
               (not workbench-delivery--pending)
               (or force thread (not (plist-get cached :full)) (plist-get cached :unavailable)))
      (setq workbench-delivery--pending request workbench-delivery--detail-error nil)
      (workbench-delivery--fetch-ticket
       key
       (lambda (result waiting)
         (when (workbench-cc--owner-p owner)
           (with-current-buffer owner
             (when (eq request workbench-delivery--pending)
               (if (not (and (eq generation workbench-cc--latest-refresh)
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

(defun workbench-delivery--request-history (&optional force)
  "Read recent resolutions for the planned people in one request.
Skip while a request is pending or the last answer is fresh and covers the
same people. FORCE ignores freshness."
  (let* ((accounts (workbench-delivery--history-accounts))
         (owner (current-buffer))
         (fresh (and (not force) (plist-get workbench-delivery--resolutions :fetched)
                     (equal accounts (plist-get workbench-delivery--resolutions :accounts))
                     (< (- (float-time) (plist-get workbench-delivery--resolutions :fetched))
                        workbench-jira-refresh-interval))))
    (cond
     ((null accounts) (setq workbench-delivery--resolutions nil))
     ((or fresh workbench-delivery--resolutions-pending))
     (t
      (setq workbench-delivery--resolutions-pending accounts)
      (workbench-delivery--api-history
       accounts
       (lambda (reply)
         (when (workbench-cc--owner-p owner)
           (with-current-buffer owner
             (setq workbench-delivery--resolutions-pending nil)
             (setq workbench-delivery--resolutions
                   (if (hash-table-p reply)
                       (list :rows (workbench-delivery--history-rows reply) :accounts accounts
                             :fetched (float-time)
                             :limited (eq (gethash "isLast" reply) :false))
                     (list :error reply :accounts accounts)))
             (workbench-delivery-render)))))))))

(defun workbench-delivery--request-held (&optional force)
  "Read the Features assigned to the planned people, in one request.
Skip while one is pending or the last answer is fresh for the same people. When
the set of Features changes, refresh once so their Stories are read too."
  (let* ((accounts (workbench-delivery--history-accounts))
         (owner (current-buffer))
         (fresh (and (not force) (plist-get workbench-delivery--held :fetched)
                     (equal accounts (plist-get workbench-delivery--held :accounts))
                     (< (- (float-time) (plist-get workbench-delivery--held :fetched))
                        workbench-jira-refresh-interval))))
    (cond
     ((null accounts) (setq workbench-delivery--held nil))
     ((or fresh workbench-delivery--held-pending))
     (t
      (setq workbench-delivery--held-pending accounts)
      (workbench-delivery--api-held
       accounts
       (lambda (reply)
         (when (workbench-cc--owner-p owner)
           (with-current-buffer owner
             (setq workbench-delivery--held-pending nil)
             (let* ((rows (and (hash-table-p reply) (workbench-delivery--held-rows reply)))
                    (keys (sort (delete-dups (mapcar (lambda (r) (plist-get r :key)) rows)) #'string<))
                    (changed (and (hash-table-p reply)
                                  (not (equal keys (plist-get workbench-delivery--held :keys))))))
               (setq workbench-delivery--held
                     (if (hash-table-p reply)
                         (list :rows rows :keys keys :accounts accounts :fetched (float-time)
                               :limited (eq (gethash "isLast" reply) :false))
                       (list :error reply :accounts accounts
                             :keys (plist-get workbench-delivery--held :keys))))
               (workbench-delivery-render)
               ;; Read a new Feature's Stories now, not at the next scheduled refresh.
               (when changed (workbench-cc-refresh)))))))))))

(defun workbench-delivery--after-refresh ()
  "Top up changed evidence for the one open issue and report partial reads."
  (unless (plist-get workbench-cc--data :refresh-failed)
    (workbench-delivery--request-detail (equal workbench-delivery--detail-error
                                                workbench-delivery--ticket)))
  (workbench-delivery--request-history)
  (workbench-delivery--request-held)
  (message "%s" (plist-get workbench-delivery--model :freshness)))

(provide 'workbench-delivery-session)
;;; delivery-session.el ends here
