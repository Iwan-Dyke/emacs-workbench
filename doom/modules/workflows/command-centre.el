;;; workflows/command-centre.el -*- lexical-binding: t; -*-

;; The work dashboard owns the shared Jira refresh cycle. Delivery adds
;; local workflow planning without changing the individual or legacy views.
;; ADR 0058.

(defvar +dashboard-functions)
(declare-function workbench-cc-canvas-available-p "command-centre-surface")
(declare-function workbench-view-window "../tools/display")
(declare-function workbench-view-buffer "../tools/display")
(declare-function workbench-view-highlight-rows "../tools/display")
(declare-function workbench-view-resize "../tools/display")
(declare-function workbench-cc--ticket-on-line "command-centre-text")
(declare-function workbench-cc--collect-all "command-centre-data")
(declare-function workbench-cc--collect-team-lead "command-centre-data")
(declare-function workbench-cc-next-ticket "command-centre-text")
(declare-function workbench-cc-previous-ticket "command-centre-text")
(declare-function workbench-cc--open-ticket-at-point "command-centre-text")
(declare-function workbench-cc--render-compact "command-centre-text")
(declare-function workbench-cc--render-svg "command-centre-svg")
(declare-function workbench-cc--render-team-lead "command-centre-team")
(declare-function workbench-cc--render-jira-canvas "command-centre-canvas")
(declare-function workbench-cc-canvas--viewport "command-centre-canvas")
(declare-function workbench-cc-canvas-left "command-centre-canvas")
(declare-function workbench-cc-canvas-right "command-centre-canvas")
(declare-function workbench-cc-canvas-up "command-centre-canvas")
(declare-function workbench-cc-canvas-down "command-centre-canvas")
(declare-function workbench-cc-canvas-bind-keys "command-centre-canvas")
(declare-function workbench-cc-canvas-clear "command-centre-canvas")
(declare-function workbench-cc--collect-jira-canvas "command-centre-data")
(declare-function workbench-jira--config-form "../tools/jira")
(declare-function workbench-jira--maybe-start-timer "../tools/jira")
(declare-function workbench-jira-begin-refresh "../tools/jira")
(declare-function workbench-jira-refresh-consumer "../tools/jira")
(declare-function workbench-jira-error-p "../tools/jira")
(declare-function workbench-jira-merge-cache "../tools/jira")
(declare-function workbench-jira-stop-timer "../tools/jira")

(declare-function workbench-delivery-render "delivery")
(declare-function workbench-delivery--work-profile-p "delivery-api")
(declare-function workbench-delivery--collect-form "delivery-session")
(declare-function workbench-delivery--sync "delivery-session")
(declare-function workbench-delivery--merge "delivery-data")
(declare-function workbench-delivery--after-refresh "delivery-session")
(declare-function workbench-delivery--viewport "delivery")
(declare-function workbench-delivery--leave "delivery")
(declare-function workbench-delivery--cancel-people "delivery-people")
(declare-function workbench-delivery--cancel-detail "delivery-session")
(declare-function workbench-delivery--cancel-history "delivery-session")
(defvar workbench-jira--timer)
(defvar workbench-cc-canvas--state)
(defvar workbench-jira-external-refresh-p)
(defvar workbench-jira-project)
(defvar workbench-jira-refresh-interval)
(defvar workbench-jira-user)

(defun workbench-cc--greeting ()
  "Return a greeting, omitting the name on machines without account details."
  (let* ((hour (string-to-number (format-time-string "%H")))
         (greeting (cond ((< hour 12) "Good morning")
                         ((< hour 17) "Good afternoon")
                         (t "Good evening")))
         (name (car (split-string (or user-full-name "")))))
    (if name (concat greeting ", " name) greeting)))

(load! "command-centre-data")
(load! "command-centre-svg")
(load! "command-centre-surface")
(load! "command-centre-text")
(load! "command-centre-team")
(load! "command-centre-canvas")

;;; ── Lifecycle ──────────────────────────────────────────────────────────────

(defvar workbench-cc--buffer-name "*command-centre*")
(defvar +workspaces-main)
(defvar workbench-cc--timer nil "Auto-refresh timer.")
(defvar workbench-cc--data nil "Cached dashboard data.")

(defvar-local workbench-cc--last-viewport nil
  "Last dashboard viewport, or column count for a text team board.")

(defun workbench-cc--viewport (window)
  "Return the available pixel dimensions and SVG scale for WINDOW.
The wide layout needs room for its repository status and timestamp columns."
  (let ((width (window-body-width window t))
        (frame (window-frame window)))
    (list width (window-body-height window t)
          (and (>= width 680) (display-graphic-p frame) (image-type-available-p 'svg)
               (max 1 (or (and (fboundp 'frame-scale-factor) (frame-scale-factor frame)) 1))))))

(defun workbench-cc--render (data)
  "Render individual DATA for the actual window displaying the dashboard."
  (let* ((buffer (workbench-view-buffer workbench-cc--buffer-name 'workbench-cc-mode))
         (window (workbench-view-window buffer))
         (viewport (workbench-cc--viewport window)))
    (with-current-buffer buffer
      (if (nth 2 viewport)
          (apply #'workbench-cc--render-svg data viewport)
        (workbench-cc--render-compact data))
      (setq workbench-cc--last-viewport viewport))
    buffer))

(defun workbench-cc--publish-issue (key issue)
  "Replace evidence for KEY with ISSUE, leaving earlier snapshots intact."
  (let ((entries (plist-get workbench-cc--data :evidence)))
    (setq workbench-cc--data
          (plist-put (copy-sequence workbench-cc--data) :evidence
                     (cons (cons key issue) (assoc-delete-all key (copy-sequence entries)))))))

(defun workbench-cc--effective-view ()
  "Return the view to use, falling back from `jira-canvas' to `team-lead'.
The canvas board needs a graphical frame and Emacs with the `canvas' image type."
  (cond ((and (eq workbench/command-centre-view 'delivery)
              (not (workbench-delivery--work-profile-p))) 'ic)
        ((and (eq workbench/command-centre-view 'jira-canvas)
              (not (workbench-cc-canvas-available-p))) 'team-lead)
        (t workbench/command-centre-view)))

(defun workbench-cc--render-current ()
  "Render the current cached data without refetching."
  (when (or workbench-cc--data (eq (workbench-cc--effective-view) 'delivery))
    (when-let* (((not (eq (workbench-cc--effective-view) 'delivery)))
                (buffer (get-buffer workbench-cc--buffer-name)))
      (with-current-buffer buffer (workbench-delivery--leave)))
    (pcase (workbench-cc--effective-view)
      ('delivery (workbench-delivery-render))
      ('jira-canvas (workbench-cc--render-jira-canvas workbench-cc--data))
      (view
       ;; Drop the board state so its keys stop taking over the text view.
       (when-let* ((buffer (get-buffer workbench-cc--buffer-name)))
         (with-current-buffer buffer (workbench-cc-canvas-clear)))
       (if (eq view 'team-lead)
           (workbench-cc--render-team-lead workbench-cc--data)
         (workbench-cc--render workbench-cc--data))))))

(defvar workbench-cc--theme-timer nil)
(defvar workbench-cc--theme-stamp 0 "Time of the last theme redraw.")

(defun workbench-cc--theme-changed ()
  "Rebuild an existing image from cache after its embedded colours change."
  (setq workbench-cc--theme-stamp (float-time))
  (when (and (eq workbench/command-centre-view 'delivery)
             (get-buffer-window workbench-cc--buffer-name t))
    (workbench-cc--render-current))
  (when-let* ((data workbench-cc--data)
              ((eq workbench/command-centre-view 'ic))
              (buffer (get-buffer workbench-cc--buffer-name)))
    (with-current-buffer buffer
      (when (and (derived-mode-p 'workbench-cc-mode)
                 (consp workbench-cc--last-viewport)
                 (nth 2 workbench-cc--last-viewport))
        (apply #'workbench-cc--render-svg data workbench-cc--last-viewport)))))

(defun workbench-cc--theme-changed-soon (&rest _)
  "Redraw after a plain `load-theme' unless Doom's hook already did."
  (when (timerp workbench-cc--theme-timer) (cancel-timer workbench-cc--theme-timer))
  (setq workbench-cc--theme-timer
        (run-with-idle-timer
         0.3 nil
         (lambda ()
           (when (> (- (float-time) workbench-cc--theme-stamp) 1.0)
             (workbench-cc--theme-changed))))))

(add-hook 'doom-load-theme-hook #'workbench-cc--theme-changed)
(add-hook 'enable-theme-functions #'workbench-cc--theme-changed-soon)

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
         (view (workbench-cc--effective-view))
         (form `(progn
                  (require 'seq)
                  (load ,shell-file nil t)
                  ,(workbench-jira--config-form)
                  (load ,jira-file nil t)
                  (load ,repos-data-file nil t)
                  (load ,data-file nil t)
                  (let ((result ,(pcase view
                                   ('delivery (workbench-delivery--collect-form))
                                   ('jira-canvas '(workbench-cc--collect-jira-canvas))
                                   ('team-lead '(workbench-cc--collect-team-lead))
                                   (_ '(workbench-cc--collect-all)))))
                    result))))
    (workbench-async-eval 'cc form (workbench-jira-refresh-consumer callback)
                          60 "Command centre")))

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
        (workbench-jira-stop-timer))
    (cl-incf workbench-cc--fetch-failure-count)
    (when (and (>= workbench-cc--fetch-failure-count 3)
               (not workbench-jira--timer))
      (message "Command centre: enabling Jira timer fallback")
      (setq workbench-jira-external-refresh-p nil)
      (workbench-jira--maybe-start-timer))))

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

(defun workbench-cc--report-refresh (view buffer)
  "Report any incomplete queues in the refreshed VIEW displayed by BUFFER."
  (if-let* (((eq view 'jira-canvas))
            ((buffer-live-p buffer))
            (state (buffer-local-value 'workbench-cc-canvas--state buffer))
            (warning (plist-get (plist-get state :model) :warning)))
      (message "Jira board: %s. Press R to retry." warning)
    (message "Command centre: refreshed")))

(defun workbench-cc-refresh ()
  "Refetch data asynchronously and refresh the command centre dashboard."
  (interactive)
  (message "Command centre: fetching...")
  (let ((view (workbench-cc--effective-view))
        (request (workbench-jira-begin-refresh))
        (owner (get-buffer workbench-cc--buffer-name)))
    (setq workbench-cc--latest-refresh request)
    (workbench-cc--async-collect
     (lambda (data)
       (workbench-cc--merge-personal-data view data request)
       (when (and (eq request workbench-cc--latest-refresh)
                  (workbench-cc--owner-p owner))
         (workbench-cc--record-refresh data)
         (cond
          ((not (eq view (workbench-cc--effective-view)))
           (workbench-cc-refresh))
          ((eq view 'delivery)
           (setq workbench-cc--data (workbench-delivery--merge workbench-cc--data data request))
           (workbench-cc--render-current)
           (with-current-buffer owner (workbench-delivery--after-refresh)))
          (data
           (setq workbench-cc--data data)
           (workbench-cc--render-current)
           (workbench-cc--report-refresh view owner))
          (t
           (when (and workbench-cc--data (eq view 'jira-canvas))
             ;; Keep the last snapshot and make the failure survive redisplay.
             (setq workbench-cc--data
                   (plist-put (copy-sequence workbench-cc--data) :refresh-failed t))
             (workbench-cc--render-current))
           (unless workbench-cc--data
             (with-current-buffer owner
               (let ((inhibit-read-only t))
                 (erase-buffer)
                 (insert "Command centre unavailable. Press R to retry."))))
           (message "Command centre: fetch failed. Press R to retry."))))))))

(defun workbench-cc-refresh-sync ()
  "Refetch data synchronously (blocking). Use for startup or debugging."
  (interactive)
  (message "Command centre: fetching data...")
  (let ((view (workbench-cc--effective-view))
        (request (workbench-jira-begin-refresh)))
    (setq workbench-cc--latest-refresh request)
    (funcall
     (workbench-jira-refresh-consumer
      (lambda (data)
        (setq workbench-cc--data data)
        (workbench-cc--merge-personal-data view data request)
        (workbench-cc--render-current)
        (workbench-cc--report-refresh view (get-buffer workbench-cc--buffer-name))))
     (pcase view
       ('delivery (workbench-delivery--sync request))
       ('jira-canvas (workbench-cc--collect-jira-canvas))
       ('team-lead (workbench-cc--collect-team-lead))
       (_ (workbench-cc--collect-all))))))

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
    (define-key map (kbd "TAB") #'workbench-cc-next-ticket)
    (define-key map [tab] #'workbench-cc-next-ticket)
    (define-key map [backtab] #'workbench-cc-previous-ticket)
    (define-key map (kbd "RET") #'workbench-cc--open-ticket-at-point)
    (define-key map "q" #'quit-window)
    (define-key map "h" #'workbench-cc-canvas-left)
    (define-key map "l" #'workbench-cc-canvas-right)
    (define-key map "k" #'workbench-cc-canvas-up)
    (define-key map "j" #'workbench-cc-canvas-down)
    (define-key map [left] #'workbench-cc-canvas-left)
    (define-key map [right] #'workbench-cc-canvas-right)
    (define-key map [up] #'workbench-cc-canvas-up)
    (define-key map [down] #'workbench-cc-canvas-down)
    (workbench-cc-canvas-bind-keys
     (lambda (key binding) (define-key map key binding)))
    map))

(define-derived-mode workbench-cc-mode special-mode "PACE"
  "Mode for the workbench command centre."
  (workbench-view-highlight-rows #'workbench-cc--ticket-on-line)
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
  (workbench-cc-canvas-bind-keys
   (lambda (key binding)
     (evil-define-key 'normal workbench-cc-mode-map key binding)))
  (evil-define-key 'normal workbench-cc-mode-map
    "r" #'workbench-cc-redraw
    "R" #'workbench-cc-refresh
    (kbd "TAB") #'workbench-cc-next-ticket
    [tab] #'workbench-cc-next-ticket
    [backtab] #'workbench-cc-previous-ticket
    (kbd "RET") #'workbench-cc--open-ticket-at-point
    "h" #'workbench-cc-canvas-left
    "l" #'workbench-cc-canvas-right
    "k" #'workbench-cc-canvas-up
    "j" #'workbench-cc-canvas-down
    [left] #'workbench-cc-canvas-left
    [right] #'workbench-cc-canvas-right
    [up] #'workbench-cc-canvas-up
    [down] #'workbench-cc-canvas-down
    "q" #'quit-window))

(load! "delivery")

(defun workbench-cc-open ()
  "Open the command centre dashboard."
  (interactive)
  (let ((buf (workbench-view-buffer workbench-cc--buffer-name 'workbench-cc-mode)))
    (switch-to-buffer buf)
    (unless (derived-mode-p 'workbench-cc-mode) (workbench-cc-mode))
    (if (or workbench-cc--data (eq (workbench-cc--effective-view) 'delivery))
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
  (workbench-delivery--cancel-detail)
  (workbench-delivery--cancel-people)
  (workbench-delivery--cancel-history)
  (when (timerp workbench-cc--timer)
    (cancel-timer workbench-cc--timer))
  (setq workbench-cc--timer nil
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
  (let ((frame (selected-frame)))
    (run-at-time 0.1 nil
                 (lambda ()
                   (when (frame-live-p frame)
                     (with-selected-frame frame
                       (when (equal (+workspace-current-name) +workspaces-main)
                         (workbench-cc--show-on-frame))))))))

(defun workbench-cc--show-on-frame ()
  "Render and show the command centre in the new frame.
Uses async fetch so the frame is responsive immediately.
Target the named home even if the user has reordered their workspaces."
  (remove-hook 'server-after-make-frame-hook #'workbench-cc--show-on-frame)
  (when (and (bound-and-true-p +workspaces-main) (fboundp '+workspace-switch))
    (+workspace-switch +workspaces-main t))
  ;; Switching away is sufficient. A same-named buffer may belong to the user.
  ;; Show a placeholder buffer immediately so the user sees something
  (let ((buf (workbench-view-buffer workbench-cc--buffer-name 'workbench-cc-mode)))
    (with-current-buffer buf
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert "Command centre loading...")))
    (switch-to-buffer buf)
    (workbench-cc-mode))
  (when (eq (workbench-cc--effective-view) 'delivery)
    (workbench-cc--render-current))
  ;; Fetch data without blocking
  (workbench-cc-refresh))

;; Run early so it suppresses doom dashboard before it renders
(add-hook 'doom-init-ui-hook #'workbench-cc--startup -90)

(defun workbench-cc--needs-resize-p (window)
  "Return non-nil if WINDOW still displays an outdated dashboard layout."
  (and workbench-cc--data
       (window-live-p window)
       (eq (window-buffer window) (get-buffer workbench-cc--buffer-name))
       (let* ((buffer (window-buffer window))
              (target (workbench-view-window buffer))
              (viewport (pcase (workbench-cc--effective-view)
                          ('delivery (with-current-buffer buffer
                                       (workbench-delivery--viewport target)))
                          ('jira-canvas (workbench-cc-canvas--viewport target))
                          ('team-lead (window-body-width target))
                          (_ (workbench-cc--viewport target)))))
         (not (equal viewport (buffer-local-value 'workbench-cc--last-viewport buffer))))))

(defun workbench-cc--on-resize (&optional _frame)
  "Fit cached data to the windows that still show Command Centre."
  (workbench-view-resize workbench-cc--buffer-name 'workbench-cc-mode 0.3
                         #'workbench-cc--needs-resize-p #'workbench-cc--render-current))

(add-hook 'window-size-change-functions #'workbench-cc--on-resize)
(add-hook 'window-buffer-change-functions #'workbench-cc--on-resize)
(add-hook 'after-delete-frame-functions #'workbench-cc--on-resize)

(provide 'workbench-command-centre)
;;; workflows/command-centre.el ends here
