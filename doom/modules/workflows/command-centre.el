;;; workflows/command-centre.el -*- lexical-binding: t; -*-

;; The work dashboard owns the shared Jira refresh cycle. Delivery adds
;; local workflow planning without changing the individual or legacy views.
;; ADR 0058.

(require 'button)
(require 'workbench-display
         (expand-file-name "../tools/display" (file-name-directory (macroexp-file-name))))
(require 'workbench-command-centre-surface
         (expand-file-name "command-centre-surface" (file-name-directory (macroexp-file-name))))
(require 'workbench-command-centre-text
         (expand-file-name "command-centre-text" (file-name-directory (macroexp-file-name))))
(require 'workbench-command-centre-team
         (expand-file-name "command-centre-team" (file-name-directory (macroexp-file-name))))
(require 'workbench-command-centre-svg
         (expand-file-name "command-centre-svg" (file-name-directory (macroexp-file-name))))
(unless (featurep 'workbench-workspace-navigation) (load! "../tools/workspace-navigation"))
(declare-function workbench-workspace-leave-view "../tools/workspace-navigation")
(declare-function workbench-jira-valid-key-p "../tools/jira")
(declare-function workbench-cc-canvas-active-p "command-centre-canvas")
(declare-function workbench-cc-canvas-open-selected "command-centre-canvas")
(declare-function workbench-delivery-read-board-ticket "delivery-session")
(declare-function workbench-cc-canvas-move "command-centre-canvas")
(declare-function workbench-cc--collect-all "command-centre-data")
(declare-function workbench-cc--collect-team-lead "command-centre-data")
(declare-function workbench-cc--render-jira-canvas "command-centre-canvas")
(declare-function workbench-cc-canvas--viewport "command-centre-canvas")
(declare-function workbench-cc-canvas-bind-keys "command-centre-canvas")
(declare-function workbench-cc-canvas-clear "command-centre-canvas")
(declare-function workbench-cc--collect-jira-canvas "command-centre-data")
(declare-function workbench-jira--config-form "../tools/jira")
(declare-function workbench-jira-start-timer "../tools/jira")
(declare-function workbench-async-cancel "../tools/async-eval")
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
(declare-function workbench-delivery--after-refresh "delivery")
(declare-function workbench-delivery--viewport "delivery")
(declare-function workbench-delivery--leave "delivery")
(declare-function workbench-delivery--stop-session "delivery-session")
(defvar workbench-jira--timer)
(defvar workbench-cc-canvas--state)
(defvar workbench-jira-external-refresh-p)
(defvar workbench-jira-project)
(defvar workbench-jira-refresh-interval)
(defvar workbench-jira-user)

(load! "command-centre-data")
(load! "command-centre-canvas")

;;; ── Lifecycle ──────────────────────────────────────────────────────────────

(defvar workbench-cc--buffer-name "*command-centre*")
(defvar workbench-cc--timer nil "Auto-refresh timer.")
(defvar workbench-cc--data nil "Cached dashboard data.")

(defvar-local workbench-cc--last-viewport nil
  "Last dashboard viewport, or column count for a text team board.")

(defun workbench-cc--viewport (window)
  "Return pixel dimensions, SVG backing scale and type zoom for WINDOW.
The wide layout needs room for its repository status and timestamp columns."
  (let* ((width (window-body-width window t))
         (frame (window-frame window))
         (zoom (max 100 (workbench-view-font-zoom frame))))
    (list width (window-body-height window t)
          (and (>= (* 100 width) (* 680 zoom))
               (workbench-view-graphics-p frame) (image-type-available-p 'svg)
               (max 1 (or (and (fboundp 'frame-scale-factor) (frame-scale-factor frame)) 1)))
          zoom)))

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

(defun workbench-cc--theme-changed ()
  "Re-evaluate the display medium and colours without collecting Jira data."
  (when (timerp workbench-cc--theme-timer)
    (cancel-timer workbench-cc--theme-timer)
    (setq workbench-cc--theme-timer nil))
  (when-let* ((buffer (get-buffer workbench-cc--buffer-name)))
    (with-current-buffer buffer
      (when (derived-mode-p 'workbench-cc-mode)
        (cond
         ((get-buffer-window buffer 'visible)
          (workbench-cc--render-current))
         ;; Recolour a cached, hidden SVG at its original dimensions.  Never
         ;; size it to an unrelated window or spawn a dashboard on theme load.
         ((and workbench-cc--data (eq workbench/command-centre-view 'ic)
               (consp workbench-cc--last-viewport) (nth 2 workbench-cc--last-viewport))
          (if (workbench-view-text-only-p)
              (progn
                (workbench-cc--render-compact workbench-cc--data)
                (setq workbench-cc--last-viewport nil))
            (apply #'workbench-cc--render-svg workbench-cc--data workbench-cc--last-viewport))))))))

(defun workbench-cc--theme-changed-soon (&rest _)
  "Coalesce plain theme changes.  Doom's synchronous hook supersedes this."
  (when (timerp workbench-cc--theme-timer) (cancel-timer workbench-cc--theme-timer))
  (setq workbench-cc--theme-timer
        (and (get-buffer workbench-cc--buffer-name)
             (run-at-time 0.15 nil #'workbench-cc--theme-changed))))

(add-hook 'doom-load-theme-hook #'workbench-cc--theme-changed)
(add-hook 'enable-theme-functions #'workbench-cc--theme-changed-soon)
(add-hook 'disable-theme-functions #'workbench-cc--theme-changed-soon)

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

;; The controller routes input to either the board or the native ticket rows.
(defun workbench-cc--choose-ticket ()
  "Offer tickets from the visible queues when no ticket is under point."
  (let (choices)
    (dolist (field (if (plist-member workbench-cc--data :wip)
                       '(:wip :next :done) '(:tickets :next :done)))
      (let ((tickets (plist-get workbench-cc--data field)))
        (unless (workbench-jira-error-p tickets)
          (dolist (ticket tickets)
            (let ((key (plist-get ticket :key)))
              (push (cons (format "%s  %s" key (plist-get ticket :summary)) key)
                    choices))))))
    (unless choices (user-error "No tickets available. Refresh with R"))
    (setq choices (nreverse choices))
    (cdr (assoc (completing-read "Open ticket: " choices nil t) choices))))

(defun workbench-cc--open-ticket (key)
  "Open a validated Jira KEY from a row or the ticket chooser."
  (unless (workbench-jira-valid-key-p key)
    (user-error "Invalid ticket key format: %s" key))
  (start-process "jira-open" nil "jira" "open" key)
  (message "Opening %s..." key))

(defun workbench-cc--inspect-ticket-at-point ()
  "Read a work ticket inside Emacs on the legacy text fallback."
  (interactive)
  (when-let* ((key (or (workbench-cc--ticket-on-line) (workbench-cc--choose-ticket))))
    (workbench-delivery-read-board-ticket key)))

(defun workbench-cc--open-ticket-at-point ()
  "Open the current ticket or choose one from the visible queues."
  (interactive)
  (if (workbench-cc-canvas-active-p)
      (workbench-cc-canvas-open-selected)
    (workbench-cc--open-ticket (or (workbench-cc--ticket-on-line)
                                   (workbench-cc--choose-ticket)))))

(define-button-type 'workbench-cc-ticket
  'face nil 'follow-link t 'action #'workbench-cc--open-ticket)

(defun workbench-cc-next-ticket (&optional backwards)
  "Move to the next ticket, or the previous one when BACKWARDS."
  (interactive)
  (cond
   ((workbench-cc-canvas-active-p) (workbench-cc-canvas-move (if backwards 'prev 'next)))
   ((not (forward-button (if backwards -1 1) t nil t))
    (user-error "No ticket rows here. Press RET to choose a ticket"))))

(defun workbench-cc-previous-ticket ()
  "Move to the previous ticket."
  (interactive)
  (workbench-cc-next-ticket t))

(defun workbench-cc-quit ()
  "Leave PACE without discarding the overview."
  (interactive)
  (workbench-workspace-leave-view 'pace))

(defvar workbench-cc-mode-map (make-sparse-keymap))
(workbench-view-bind-keys
 workbench-cc-mode-map
 '(("r" workbench-cc-redraw) ("R" workbench-cc-refresh)
   (("TAB" [tab]) workbench-cc-next-ticket) ([backtab] workbench-cc-previous-ticket)
   ("RET" workbench-cc--open-ticket-at-point) ("q" workbench-cc-quit)
   (("h" [left]) workbench-cc-canvas-left) (("l" [right]) workbench-cc-canvas-right)
   (("k" [up]) workbench-cc-canvas-up) (("j" [down]) workbench-cc-canvas-down))
 'workbench-cc-mode)
(workbench-cc-canvas-bind-keys workbench-cc-mode-map)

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
      (workbench-jira-stop-timer 'pace-fallback))
    (add-hook 'kill-buffer-hook #'workbench-cc--cancel-timer-on-kill nil t)))

(load! "delivery")
(require 'workbench-delivery-people
         (expand-file-name "delivery-people" (file-name-directory (macroexp-file-name))))
(require 'workbench-delivery-actions
         (expand-file-name "delivery-actions" (file-name-directory (macroexp-file-name))))
(load! "delivery-input")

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
  "Release this dashboard, handing Jira back only to live clients."
  (workbench-delivery--stop-session)
  (workbench-async-cancel 'cc)
  (when (timerp workbench-cc--timer)
    (cancel-timer workbench-cc--timer))
  (setq workbench-cc--timer nil workbench-cc--latest-refresh nil
        workbench-jira-external-refresh-p nil)
  (workbench-jira-stop-timer 'pace-fallback))

(defun workbench-cc-close ()
  "Closing PACE releases its renderer and collectors, retaining cached evidence."
  (workbench-view-release workbench-cc--buffer-name 'workbench-cc-mode))

(defun workbench-cc-home-status ()
  "Describe only the most recent verified delivery snapshot."
  (let ((last (plist-get workbench-cc--data :last-good)))
    (cond ((or (> workbench-cc--fetch-failure-count 0)
               (plist-get workbench-cc--data :failures))
           (if last (format-time-string "Partial · %H:%M" last) "Unavailable"))
          (last (format-time-string "Cached %H:%M" last))
          ((timerp workbench-cc--timer) "No verified update"))))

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
(add-hook 'workbench-frame-font-change-functions #'workbench-cc--on-resize)
(add-hook 'window-buffer-change-functions #'workbench-cc--on-resize)
(add-hook 'after-delete-frame-functions #'workbench-cc--on-resize)

(provide 'workbench-command-centre)
;;; workflows/command-centre.el ends here
