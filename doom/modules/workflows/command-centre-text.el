;;; workflows/command-centre-text.el -*- lexical-binding: t; -*-

;; Shared board actions and text components.  The compact individual view
;; is also usable on terminals where Emacs cannot display an SVG.

(require 'button)
(require 'text-property-search)
(declare-function workbench-view-buffer "../tools/display")
(declare-function workbench-view-save-selections "../tools/display")
(declare-function workbench-view-restore-selections "../tools/display")
(declare-function workbench-icon "../tools/display")
(declare-function workbench-insert-groups "../tools/display")
(declare-function workbench-jira-valid-key-p "../tools/jira")
(declare-function workbench-cc-canvas-active-p "command-centre-canvas")
(declare-function workbench-cc-canvas-open-selected "command-centre-canvas")
(declare-function workbench-delivery-read-board-ticket "delivery-ticket")
(declare-function workbench-cc-canvas-move "command-centre-canvas")

(defvar workbench-cc--buffer-name)
(defvar workbench-cc--data)
(defvar workbench-jira-wip-limit)
(defvar workbench-jira-status-wip)
(defvar workbench-jira-status-next)
(defvar workbench-jira-status-done)

(declare-function workbench-cc--greeting "command-centre")
(declare-function workbench-jira-error-p "../tools/jira")
(declare-function workbench-jira-error-reason "../tools/jira")

;;; ── Helpers ────────────────────────────────────────────────────────────────

(defalias 'workbench-cc--icon #'workbench-icon)

(defun workbench-cc--queue-label (queue &optional team)
  "Name QUEUE using the configured Jira column and optional TEAM wording."
  (upcase
   (pcase queue
     (:wip workbench-jira-status-wip)
     (:next (if (and (not team) (equal workbench-jira-status-next "Next"))
                "Next up" workbench-jira-status-next))
     (:done (if (and (not team) (equal workbench-jira-status-done "Done"))
                "Recently done" workbench-jira-status-done)))))

(defun workbench-cc--comment-status (ticket)
  "Return a label and face for TICKET's last comment on the individual board."
  (let ((days (plist-get ticket :days-stale)))
    (cond
     ((plist-get ticket :comment-unavailable) '("comment unknown" . shadow))
     ((plist-get ticket :logged-today) '("comment today" . success))
     ((null days) '("no comment" . shadow))
     (t (cons (format "comment %dd ago" days) (if (>= days 2) 'warning 'shadow))))))

(defun workbench-cc--prepare-text (&optional margin)
  "Wrap text, including in narrow side-by-side windows, with optional MARGIN."
  (let ((indent (or margin 0)))
    (setq-local truncate-lines nil
                truncate-partial-width-windows nil
                word-wrap t
                line-prefix (and (> indent 0) (make-string indent ?\s))
                wrap-prefix (make-string (+ indent 6) ?\s))))

(defun workbench-cc--repo-sync (repo)
  "Describe the REPO comparison without suggesting an untracked branch is synced."
  (cond
   ((eq (plist-get repo :state) 'unknown) "?")
   ((and (null (plist-get repo :upstream))
         (zerop (plist-get repo :ahead)) (zerop (plist-get repo :behind))) "local")
   (t (format "↑%d ↓%d" (plist-get repo :ahead) (plist-get repo :behind)))))

(defun workbench-cc--service-label (state)
  "Describe STATE independently of the indicator colour."
  (pcase state ('unavailable "n/a") ('nil "down") (_ "up")))

(defun workbench-cc--infra-pip (label state)
  "Return a status indicator for LABEL, including absent tools."
  (concat (pcase state
            ('unavailable (propertize "○" 'face 'shadow))
            ('nil (propertize "●" 'face 'error))
            (_ (propertize "●" 'face 'success)))
          " "
          (propertize label 'face (if (eq state t) 'default 'shadow))
          (propertize (concat " " (workbench-cc--service-label state)) 'face 'shadow)))

(defun workbench-cc--render-fetch-error (reason)
  "Insert an error indicator for a failed Jira fetch with REASON."
  (insert "    "
          (workbench-cc--icon 'nerd-icons-mdicon "nf-md-alert_circle" 'error)
          " "
          (propertize (format "Fetch failed: %s" reason) 'face 'error)
          "\n"))

(defun workbench-cc--ticket-on-line ()
  "Return the ticket key anywhere on the current line."
  (when-let* ((pos (text-property-not-all (line-beginning-position) (line-end-position)
                                         'workbench-cc-ticket-key nil)))
    (get-text-property pos 'workbench-cc-ticket-key)))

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

(defun workbench-cc--ticket-button (start key queue)
  "Make the entry from START a button for KEY, optionally within QUEUE."
  (make-text-button start (1- (point)) :type 'workbench-cc-ticket
                    'workbench-cc-ticket-key key 'workbench-cc-ticket-queue queue
                    'button-data key
                    'help-echo (format "Open %s in Jira" key)))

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

(defun workbench-cc--insert-infra (infra &optional width)
  "Insert service indicators for INFRA within WIDTH columns."
  (let ((containers (plist-get infra :containers)))
    (workbench-insert-groups
     (list (concat (workbench-cc--icon 'nerd-icons-mdicon "nf-md-server" 'shadow)
                   " " (propertize "INFRA" 'face '(:weight bold)))
           (workbench-cc--infra-pip "Colima" (plist-get infra :colima))
           (concat (workbench-cc--infra-pip "Docker" (plist-get infra :docker))
                   (when containers
                     (propertize (format " (%d)" (length containers)) 'face 'shadow)))
           (workbench-cc--infra-pip "Spark" (plist-get infra :spark)))
     width)
    (insert "\n")))

(defun workbench-cc--insert-footer (&optional width)
  "Show the board actions, keeping each key with its label in WIDTH columns."
  (workbench-insert-groups
   (mapcar (lambda (action)
             (concat (propertize (format "[%s]" (car action)) 'face 'font-lock-keyword-face)
                     " " (cdr action)))
           '(("TAB" . "next") ("RET" . "open") ("r" . "redraw")
             ("R" . "refresh") ("q" . "quit")))
   width))

(defun workbench-cc--selected-ticket ()
  "Return the current ticket and its queue, or nil outside ticket rows."
  (when-let* ((key (workbench-cc--ticket-on-line)))
    (cons key (get-text-property (line-beginning-position) 'workbench-cc-ticket-queue))))

(defun workbench-cc--restore-ticket (selection)
  "Prefer SELECTION in its original queue, then anywhere it has moved.
A ticket can appear under both In Progress and Attention."
  (goto-char (point-min))
  (when selection
    (let ((selected (car selection)) (queue (cdr selection))
          match first preferred)
      (while (and (not preferred)
                  (setq match (text-property-search-forward
                               'workbench-cc-ticket-key selected #'equal)))
        (let ((start (prop-match-beginning match)))
          (unless first (setq first start))
          (when (eq queue (get-text-property start 'workbench-cc-ticket-queue))
            (setq preferred start))))
      (goto-char (or preferred first (point-min))))))

(defun workbench-cc--insert-queue (queue heading tickets)
  "Insert HEADING and the individual TICKETS as navigable text for QUEUE."
  (insert "  " (propertize heading 'face 'font-lock-keyword-face) "\n")
  (cond
   ((workbench-jira-error-p tickets)
    (workbench-cc--render-fetch-error (workbench-jira-error-reason tickets)))
   ((null tickets) (insert (propertize "    No tickets\n" 'face 'shadow)))
   (t
    (dolist (ticket tickets)
      (let ((key (plist-get ticket :key))
            (start (point)))
        (insert "    " (propertize key 'face 'link) "  " (plist-get ticket :summary))
        (when (plist-member ticket :days-stale)
          (let ((status (workbench-cc--comment-status ticket)))
            (insert "  " (propertize (car status) 'face (cdr status)))))
        (insert "\n")
        (dolist (field '(:parent :comment))
          (when-let* ((value (plist-get ticket field))
                      ((not (string-empty-p value))))
            (insert "      " (propertize value 'face 'shadow) "\n")))
        (workbench-cc--ticket-button start key queue)))))
  (insert "\n"))

(defun workbench-cc--render-compact (data)
  "Render individual DATA in a single column without image support."
  (with-current-buffer (workbench-view-buffer workbench-cc--buffer-name 'workbench-cc-mode)
    (let ((inhibit-read-only t)
          (selected (workbench-view-save-selections #'workbench-cc--selected-ticket))
          (tickets (plist-get data :tickets)))
      (erase-buffer)
      (workbench-cc--prepare-text)
      (insert "\n  " (propertize (workbench-cc--greeting) 'face '(:weight bold :height 1.2))
              "\n  " (propertize (or (plist-get data :time) "") 'face 'shadow) "\n\n")
      (workbench-cc--insert-queue
       :wip
       (format "%s  %s/%d" (workbench-cc--queue-label :wip)
               (if (workbench-jira-error-p tickets) "?" (length tickets))
               workbench-jira-wip-limit)
       tickets)
      (workbench-cc--insert-queue :next (workbench-cc--queue-label :next) (plist-get data :next))
      (workbench-cc--insert-queue :done (workbench-cc--queue-label :done) (plist-get data :done))
      (when-let* ((repos (plist-get data :repos)))
        (insert "  " (propertize "REPOSITORIES\n" 'face 'font-lock-keyword-face))
        (dolist (repo repos)
          (insert "    " (propertize (plist-get repo :name) 'face 'bold)
                  "  " (plist-get repo :branch) "\n      "
                  (cond ((eq (plist-get repo :state) 'unknown) "unknown")
                        ((zerop (plist-get repo :dirty)) "clean")
                        (t (format "%d changed" (plist-get repo :dirty))))
                  "  " (workbench-cc--repo-sync repo) "  "
                  (or (plist-get repo :last-commit) "") "\n")
          (when-let* ((message (plist-get repo :last-msg)))
            (insert "      " (propertize message 'face 'shadow) "\n")))
        (insert "\n"))
      (when-let* ((commits (plist-get data :commits)))
        (insert "  " (propertize "STANDUP\n" 'face 'font-lock-keyword-face))
        (dolist (commit commits)
          (insert "    " (plist-get commit :repo) "  "
                  (propertize (plist-get commit :time) 'face 'shadow)
                  "\n      " (plist-get commit :msg) "\n"))
        (insert "\n"))
      (workbench-cc--insert-infra (plist-get data :infra))
      (workbench-cc--insert-footer)
      (workbench-view-restore-selections selected #'workbench-cc--restore-ticket))
    (current-buffer)))

(provide 'workbench-command-centre-text)
