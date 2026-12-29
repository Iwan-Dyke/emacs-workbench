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
(require 'workbench-command-centre-svg
         (expand-file-name "command-centre-svg" (file-name-directory (macroexp-file-name))))
(unless (featurep 'workbench-workspace-navigation) (load! "../tools/workspace-navigation"))
(declare-function workbench-workspace-leave-view "../tools/workspace-navigation")
(declare-function workbench-jira-error-p "../tools/jira")
(declare-function workbench-async-cancel "../tools/async-eval")
(defvar workbench/profile)

(require 'workbench-command-centre-session
         (expand-file-name "command-centre-session" (file-name-directory (macroexp-file-name))))
(require 'workbench-command-centre-refresh
         (expand-file-name "command-centre-refresh" (file-name-directory (macroexp-file-name))))
(declare-function workbench-cc-canvas--card-at "command-centre-canvas-model")
(declare-function workbench-cc-canvas--inside-p "command-centre-canvas-model")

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

(defun workbench-cc--inspect-ticket-at-point ()
  "Read a work ticket inside Emacs on the legacy text fallback."
  (interactive)
  (when-let* ((key (or (workbench-cc--ticket-on-line) (workbench-cc--choose-ticket))))
    (workbench-delivery-read-board-ticket key)))

(defun workbench-cc-canvas-info ()
  "Read the selected ticket in Emacs. Keep the board as the return point."
  (interactive)
  (let* ((state workbench-cc-canvas--state)
         (key (plist-get state :selected)))
    (cond ((not key) (workbench-cc-canvas-help))
          ((plist-get (plist-get state :model) :embedded) (workbench-delivery-inspect))
          (t (workbench-delivery-read-board-ticket key)))))

(defun workbench-cc-canvas-click (event)
  "Open a card, page a queue or adjust the board size at EVENT."
  (interactive "e")
  (let* ((posn (event-start event))
         (window (posn-window posn)))
    (when (window-live-p window) (select-window window))
    (let* ((point (posn-point posn))
           (step (and (integerp point) (get-text-property point 'workbench-cc-zoom-step)))
           (layout (plist-get workbench-cc-canvas--state :layout))
           (xy (workbench-cc-canvas--pointer event)))
      (cond
       (step (workbench-cc-canvas--zoom step))
       ((null xy) (mouse-set-point event))
       (t
        (let* ((x (car xy)) (y (cdr xy))
               (key (workbench-cc-canvas--card-at layout x y))
               (lane (seq-find (lambda (col)
                                 (workbench-cc-canvas--inside-p (plist-get col :more) x y))
                               (plist-get layout :columns))))
          (cond
           (key (workbench-cc-canvas-select key)
                (if (plist-get (plist-get workbench-cc-canvas--state :model) :embedded)
                    (workbench-delivery-inspect)
                  (workbench-cc--open-ticket key)))
           (lane
            (let* ((rect (plist-get lane :more))
                   (left (< x (+ (car rect) (/ (nth 2 rect) 2))))
                   (back (and (> (plist-get lane :offset) 0)
                              (or left (= (plist-get lane :offset) (plist-get lane :hidden))))))
              (workbench-cc-canvas--page (if back -1 1) lane))))))))))

(defun workbench-cc-canvas--binding (command)
  "Let other views handle the key unless COMMAND applies to a visible board."
  (cond ((workbench-cc-canvas-active-p) command)
        ((and (eq command #'workbench-cc-canvas-info) (equal workbench/profile "work"))
         #'workbench-cc--inspect-ticket-at-point)))

(defun workbench-cc-canvas-bind-keys (map)
  "Install board-only commands on MAP. Leave native keys alone in text views."
  (workbench-view-bind-keys
   map
   (cl-loop for (keys command) in
            '((("/" "C-s") workbench-cc-canvas-find)
              (("-" "s--" "C--" "C-x C--") workbench-cc-canvas-zoom-out)
              (("+" "=" "s-+" "s-=" "C-+" "C-=" "C-x C-+" "C-x C-=") workbench-cc-canvas-zoom-in)
              (("0" "s-0" "C-0" "C-x C-0") workbench-cc-canvas-fit)
              ([pinch] workbench-cc-canvas-pinch)
              (("s" [remap evil-snipe-s]) workbench-cc-canvas-stale)
              (("i" "I") workbench-cc-canvas-info)
              ("?" workbench-cc-canvas-help)
              ([prior] workbench-cc-canvas-page-up)
              ([next] workbench-cc-canvas-page-down)
              (([wheel-up] [wheel-down] [mouse-4] [mouse-5]) workbench-cc-canvas-wheel)
              ([mouse-1] workbench-cc-canvas-click))
            collect (list keys (list 'menu-item "" command :filter #'workbench-cc-canvas--binding)))))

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
    (workbench-cc--acquire #'workbench-cc--maybe-refresh)
    (add-hook 'change-major-mode-hook #'workbench-cc--cancel-timer-on-kill nil t)
    (add-hook 'kill-buffer-hook #'workbench-cc--cancel-timer-on-kill nil t)))

(load! "delivery-input")
(set-keymap-parent workbench-delivery-board-map workbench-cc-mode-map)

(defun workbench-cc-open ()
  "Open the command centre dashboard."
  (interactive)
  (let ((buf (workbench-view-buffer workbench-cc--buffer-name 'workbench-cc-mode)))
    (switch-to-buffer buf)
    (unless (derived-mode-p 'workbench-cc-mode) (workbench-cc-mode))
    (if (or workbench-cc--data (eq (workbench-cc--effective-view) 'delivery))
        (workbench-cc--render-current)
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert "Command centre loading...")))
    (workbench-cc-refresh)))

(defun workbench-cc--cancel-timer-on-kill ()
  "Release this dashboard, handing Jira back only to live clients."
  (workbench-cc--release)
  (workbench-delivery--stop-session)
  (workbench-async-cancel 'cc))

(defun workbench-cc-close ()
  "Closing PACE releases its renderer and collectors, retaining cached evidence."
  (workbench-view-release workbench-cc--buffer-name 'workbench-cc-mode))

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
