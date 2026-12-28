;;; command-centre-session.el --- Jira snapshot, ownership and refresh ordering -*- lexical-binding: t; -*-

(require 'cl-lib)
(declare-function workbench-jira-valid-key-p "../tools/jira")
(declare-function workbench-jira-begin-refresh "../tools/jira")
(declare-function workbench-jira-start-timer "../tools/jira")
(declare-function workbench-jira-stop-timer "../tools/jira")
(declare-function workbench-jira-merge-cache "../tools/jira")
(declare-function workbench-jira-error-p "../tools/jira")
(defvar workbench-jira--timer)
(defvar workbench-jira-external-refresh-p)
(defvar workbench-jira-project)
(defvar workbench-jira-refresh-interval)
(defvar workbench-jira-user)

(defvar workbench-cc--buffer-name "*command-centre*")
(defvar workbench-cc--timer nil "Auto-refresh timer.")
(defvar workbench-cc--data nil "Cached dashboard data.")

(defvar workbench-cc--fetch-failure-count 0
  "Count of consecutive CC fetch failures. Used to re-enable Jira timer fallback.")

(defun workbench-cc--owner-p (buffer)
  "Return non-nil if BUFFER is the current command centre refresh owner."
  (and (buffer-live-p buffer)
       (eq buffer (get-buffer workbench-cc--buffer-name))
       (timerp workbench-cc--timer)
       (with-current-buffer buffer (derived-mode-p 'workbench-cc-mode))))

(defun workbench-cc--record-refresh (data)
  "Track personal ticket availability independently of board rendering."
  (if (or (not (and workbench-jira-project workbench-jira-user))
          (and (plist-member data :tickets)
               (not (workbench-jira-error-p (plist-get data :tickets)))))
      (progn
        (setq workbench-cc--fetch-failure-count 0
              workbench-jira-external-refresh-p t)
        (workbench-jira-stop-timer 'pace-fallback))
    (cl-incf workbench-cc--fetch-failure-count)
    (when (and (>= workbench-cc--fetch-failure-count 3)
               (not workbench-jira--timer))
      (message "Command centre: enabling Jira timer fallback")
      (setq workbench-jira-external-refresh-p nil)
      (workbench-jira-start-timer 'pace-fallback))))

(defvar workbench-cc--latest-refresh nil
  "Request token of the most recently started dashboard refresh.")

(defun workbench-cc--merge-personal-data (view data request)
  "Share only personal queues from VIEW's DATA, respecting REQUEST order."
  (workbench-jira-merge-cache
   (if (memq view '(team-lead jira-canvas delivery))
       (when (plist-member data :tickets)
         (list :tickets (plist-get data :tickets)))
     data)
   request))

(defun workbench-cc--acquire (tick)
  "Take over periodic Jira reads, preserving a running fallback on reentry."
  (unless (timerp workbench-cc--timer)
    (setq workbench-cc--timer
          (run-at-time workbench-jira-refresh-interval workbench-jira-refresh-interval tick)
          workbench-cc--fetch-failure-count 0
          workbench-jira-external-refresh-p t)
    (workbench-jira-stop-timer 'pace-fallback)))

(defun workbench-cc--release ()
  "Retire pending dashboard results and return refresh to live subscribers."
  (when (timerp workbench-cc--timer) (cancel-timer workbench-cc--timer))
  (setq workbench-cc--timer nil workbench-cc--latest-refresh nil
        workbench-jira-external-refresh-p nil)
  (workbench-jira-stop-timer 'pace-fallback))

(defun workbench-cc--begin-refresh ()
  "Claim a dashboard generation only after the Jira scope check succeeds."
  (setq workbench-cc--latest-refresh (workbench-jira-begin-refresh)))

(defun workbench-cc--publish (request data)
  "Install DATA only if REQUEST still owns the dashboard. Return success."
  (when (eq request workbench-cc--latest-refresh)
    (setq workbench-cc--data data)
    t))

(defun workbench-cc--publish-issue (key issue)
  "Replace evidence for KEY with ISSUE, leaving earlier snapshots intact."
  (let ((entries (plist-get workbench-cc--data :evidence)))
    (setq workbench-cc--data
          (plist-put (copy-sequence workbench-cc--data) :evidence
                     (cons (cons key issue) (assoc-delete-all key (copy-sequence entries)))))))

(defun workbench-cc-home-status ()
  "Describe only the most recent verified delivery snapshot."
  (let ((last (plist-get workbench-cc--data :last-good)))
    (cond ((or (> workbench-cc--fetch-failure-count 0)
               (plist-get workbench-cc--data :failures))
           (if last (format-time-string "Partial · %H:%M" last) "Unavailable"))
          (last (format-time-string "Cached %H:%M" last))
          ((timerp workbench-cc--timer) "No verified update"))))

(defun workbench-cc--open-ticket (key)
  "Open a validated Jira KEY from a row or the ticket chooser."
  (unless (workbench-jira-valid-key-p key)
    (user-error "Invalid ticket key format: %s" key))
  (start-process "jira-open" nil "jira" "open" key)
  (message "Opening %s..." key))

(provide 'workbench-command-centre-session)
;;; command-centre-session.el ends here
