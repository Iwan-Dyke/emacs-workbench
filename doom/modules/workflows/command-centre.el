;;; workflows/command-centre.el -*- lexical-binding: t; -*-

;; SVG command centre dashboard replacing the Doom dashboard (work profile only).
;; Shows: Jira tickets, git repo status, recent commits, infrastructure health.
;; ADR 0058.

(load! "command-centre-data")
(load! "command-centre-svg")
(load! "command-centre-team")

;;; ── Lifecycle ──────────────────────────────────────────────────────────────

(defvar workbench-cc--buffer-name "*command-centre*")
(defvar workbench-cc--timer nil "Auto-refresh timer.")
(defvar workbench-cc--resize-timer nil "Debounce timer for resize re-render.")
(defvar workbench-cc--data nil "Cached dashboard data.")
(defvar workbench-cc--async-process nil "Current async fetch process, or nil.")
(defvar workbench-cc--async-timeout nil "Timeout timer for the current async fetch.")

(defun workbench-cc--render-current ()
  "Render the current cached data without refetching."
  (when workbench-cc--data
    (pcase workbench/command-centre-view
      ('team-lead (workbench-cc--render-team-lead workbench-cc--data))
      (_ (workbench-cc--render workbench-cc--data)))))

(defun workbench-cc--async-collect (callback)
  "Run data collection asynchronously, calling CALLBACK with the result plist.
Spawns a child Emacs via `workbench-async-eval' that loads the data module
and runs the appropriate collect function. CALLBACK receives the parsed
plist on success, or nil on failure."
  (let* ((shell-file (expand-file-name "modules/tools/shell.el" doom-user-dir))
         (jira-file (expand-file-name "modules/tools/jira.el" doom-user-dir))
         (repos-data-file (expand-file-name "modules/workflows/repos-data.el" doom-user-dir))
         (data-file (expand-file-name "modules/workflows/command-centre-data.el"
                                      doom-user-dir))
         (view workbench/command-centre-view)
         (form `(progn
                  (require 'seq)
                  (load ,shell-file nil t)
                  (setq workbench-jira-project ,workbench-jira-project
                        workbench-jira-user ,workbench-jira-user
                        workbench-jira-git-author ,workbench-jira-git-author
                        workbench-jira-code-root ,workbench-jira-code-root
                        workbench-jira-spark-url ,workbench-jira-spark-url
                        workbench-jira-team-name ,workbench-jira-team-name
                        workbench-jira-team-id ,workbench-jira-team-id
                        workbench-jira-team-wip-limit ,workbench-jira-team-wip-limit
                        workbench-jira-team-members ',workbench-jira-team-members
                        workbench-jira-status-next ,workbench-jira-status-next
                        workbench-jira-status-wip ,workbench-jira-status-wip
                        workbench-jira-status-done ,workbench-jira-status-done)
                  (load ,jira-file nil t)
                  (load ,repos-data-file nil t)
                  (load ,data-file nil t)
                  (let ((result ,(pcase view
                                   ('team-lead '(workbench-cc--collect-team-lead))
                                   (_ '(workbench-cc--collect-all)))))
                    result))))
    (workbench-async-eval 'cc form callback 60 "Command centre")))

(defvar workbench-cc--fetch-failure-count 0
  "Count of consecutive CC fetch failures. Used to re-enable Jira timer fallback.")

(defun workbench-cc--owner-p (buffer)
  "Return non-nil if BUFFER is the current command centre refresh owner."
  (and (buffer-live-p buffer)
       (eq buffer (get-buffer workbench-cc--buffer-name))
       (timerp workbench-cc--timer)
       (with-current-buffer buffer (derived-mode-p 'workbench-cc-mode))))

(defun workbench-cc-refresh ()
  "Refetch data asynchronously and refresh the command centre dashboard."
  (interactive)
  (message "Command centre: fetching...")
  (let ((view workbench/command-centre-view)
        (owner (get-buffer workbench-cc--buffer-name)))
    (workbench-cc--async-collect
     (lambda (data)
       (if data
           (progn
             ;; A late result may still update the personal cache, but only its
             ;; original live owner may change refresh ownership or render.
             ;; Team :done/:next are board-scoped; use the captured view.
             (workbench-jira-merge-cache
              (if (eq view 'team-lead)
                  (when (plist-member data :tickets)
                    (list :tickets (plist-get data :tickets)))
                data))
             (when (workbench-cc--owner-p owner)
               (setq workbench-cc--fetch-failure-count 0)
               ;; A successful owner refresh ends the independent Jira fallback.
               (setq workbench-jira-external-refresh-p t)
               (workbench-jira-stop-timer)
               (setq workbench-cc--data data)
               (workbench-cc--render-current))
             (message "Command centre: refreshed"))
         (when (workbench-cc--owner-p owner)
           (cl-incf workbench-cc--fetch-failure-count)
           (message "Command centre: fetch failed (%d consecutive)"
                    workbench-cc--fetch-failure-count)
           ;; Keep retrying CC, with independent Jira refresh after three failures.
           (when (and (>= workbench-cc--fetch-failure-count 3)
                      (not workbench-jira--timer))
             (message "Command centre: enabling Jira timer fallback")
             (setq workbench-jira-external-refresh-p nil)
             (workbench-jira--maybe-start-timer))))))))

(defun workbench-cc-refresh-sync ()
  "Refetch data synchronously (blocking). Use for startup or debugging."
  (interactive)
  (message "Command centre: fetching data...")
  (setq workbench-cc--data
        (pcase workbench/command-centre-view
          ('team-lead (workbench-cc--collect-team-lead))
          (_ (workbench-cc--collect-all))))
  (workbench-cc--render-current)
  (message "Command centre: refreshed"))

(defun workbench-cc-redraw ()
  "Redraw the command centre from cached data (instant)."
  (interactive)
  (if workbench-cc--data
      (workbench-cc--render-current)
    (workbench-cc-refresh)))

(defun workbench-cc--maybe-refresh (&rest _)
  "Refresh while the command centre owns the shared Jira data service.
Continue when hidden so Org consumers receive current personal tickets."
  (when (workbench-cc--owner-p (get-buffer workbench-cc--buffer-name))
    (workbench-cc-refresh)))

(defvar workbench-cc-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map "r" #'workbench-cc-redraw)
    (define-key map "R" #'workbench-cc-refresh)
    (define-key map (kbd "RET") #'workbench-cc--open-ticket-at-point)
    (define-key map "q" #'quit-window)
    map))

(define-derived-mode workbench-cc-mode special-mode "CommandCentre"
  "Mode for the workbench command centre."
  (setq-local cursor-type nil)
  (setq-local truncate-lines t)
  (setq-local buffer-read-only t)
  (when (eq (current-buffer) (get-buffer workbench-cc--buffer-name))
    ;; Both startup and manual opening initialize through this mode.  Reentry
    ;; preserves an active Jira fallback until a collection actually succeeds.
    (unless (timerp workbench-cc--timer)
      (setq workbench-cc--timer
            (run-at-time workbench-jira-refresh-interval
                         workbench-jira-refresh-interval
                         #'workbench-cc--maybe-refresh))
      (setq workbench-cc--fetch-failure-count 0
            workbench-jira-external-refresh-p t)
      (workbench-jira-stop-timer))
    (add-hook 'kill-buffer-hook #'workbench-cc--cancel-timer-on-kill nil t)))

(after! evil
  (evil-set-initial-state 'workbench-cc-mode 'normal))

(after! evil
  (evil-define-key 'normal workbench-cc-mode-map
    "r" #'workbench-cc-redraw
    "R" #'workbench-cc-refresh
    (kbd "RET") #'workbench-cc--open-ticket-at-point
    "q" #'quit-window))

(defun workbench-cc-open ()
  "Open the command centre dashboard."
  (interactive)
  (let ((buf (get-buffer-create workbench-cc--buffer-name)))
    (switch-to-buffer buf)
    (workbench-cc-mode)
    (if workbench-cc--data
        (progn
          (workbench-cc--render-current)
          ;; Refresh in background — existing data is shown immediately
          (workbench-cc-refresh))
      ;; First open — show placeholder and fetch async
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert "Command centre loading..."))
      (workbench-cc-refresh))))

(defun workbench-cc--cancel-timer-on-kill ()
  "Clean up command centre timers and return refresh ownership to Jira."
  (when (timerp workbench-cc--timer)
    (cancel-timer workbench-cc--timer))
  (when (timerp workbench-cc--resize-timer)
    (cancel-timer workbench-cc--resize-timer))
  (setq workbench-cc--timer nil
        workbench-cc--resize-timer nil
        workbench-jira-external-refresh-p nil)
  (workbench-jira--maybe-start-timer))

(defun workbench-cc--startup ()
  "Show command centre on startup (work profile only).
Suppresses Doom's dashboard immediately but defers SVG rendering until after
startup workspaces have been created. This avoids a race where session.el
switches back to the dashboard workspace and buries the command centre buffer."
  (when (string= workbench/profile "work")
    ;; Jira keeps its own timer until a live command centre takes ownership.
    (setq +dashboard-functions nil
          initial-buffer-choice nil)
    ;; Prevent Doom from reopening the dashboard buffer on workspace switch
    (advice-add '+dashboard-init-h :override #'ignore)
    (if (daemonp)
        ;; Daemon: hook after startup workspaces via an advice that fires once.
        (advice-add 'workbench/open-startup-workspaces :after
                    #'workbench-cc--after-startup-workspaces)
      ;; Non-daemon fallback
      (add-hook 'window-setup-hook #'workbench-cc--show-on-frame))))

(defun workbench-cc--after-startup-workspaces (&rest _)
  "Show the command centre after startup workspaces have been created.
Self-removing — runs once then removes itself. Deferred with `run-at-time'
so it executes after all frame/persp hooks have settled."
  (advice-remove 'workbench/open-startup-workspaces
                 #'workbench-cc--after-startup-workspaces)
  (run-at-time 0.1 nil #'workbench-cc--show-on-frame))

(defun workbench-cc--show-on-frame ()
  "Render and show the command centre in the new frame.
Uses async fetch so the frame is responsive immediately.
Switches to the main (dashboard) workspace first so the command centre
replaces the Doom dashboard rather than appearing in whatever workspace
happens to be current."
  (remove-hook 'server-after-make-frame-hook #'workbench-cc--show-on-frame)
  ;; Ensure we're in the first/default workspace
  (when (fboundp '+workspace/switch-to)
    (+workspace/switch-to 0))
  ;; Kill the Doom dashboard buffer if it's squatting in the window
  (when-let* ((doom-buf (get-buffer "*doom*")))
    (when (eq doom-buf (window-buffer))
      (kill-buffer doom-buf)))
  ;; Show a placeholder buffer immediately so the user sees something
  (let ((buf (get-buffer-create workbench-cc--buffer-name)))
    (with-current-buffer buf
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert "Command centre loading...")))
    (switch-to-buffer buf)
    (workbench-cc-mode))
  ;; Fetch data without blocking
  (workbench-cc-refresh))

;; Run early so it suppresses doom dashboard before it renders
(add-hook 'doom-init-ui-hook #'workbench-cc--startup -90)

;; Redraw on window resize (debounced)
(defun workbench-cc--on-resize (&optional _frame)
  "Schedule a debounced redraw if command centre is visible."
  (when (and workbench-cc--data
             (eq workbench/command-centre-view 'ic)
             (get-buffer-window workbench-cc--buffer-name))
    (when (timerp workbench-cc--resize-timer)
      (cancel-timer workbench-cc--resize-timer))
    (setq workbench-cc--resize-timer
          (run-at-time 0.3 nil
                       (lambda ()
                         (setq workbench-cc--resize-timer nil)
                         (when (get-buffer-window workbench-cc--buffer-name)
                           (workbench-cc--render workbench-cc--data)))))))

(add-hook 'window-size-change-functions #'workbench-cc--on-resize)

(provide 'workbench-command-centre)
;;; workflows/command-centre.el ends here
