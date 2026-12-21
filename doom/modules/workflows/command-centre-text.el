;;; workflows/command-centre-text.el -*- lexical-binding: t; -*-

;; Shared board actions and text components.  The compact individual view
;; is also usable on terminals where Emacs cannot display an SVG.

(require 'text-property-search)
(declare-function workbench-jira-valid-key-p "../tools/jira")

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

(defun workbench-cc--tl-separator ()
  "Insert a visual separator line."
  (insert "  " (propertize "────────────────────────────────────────────────────────\n" 'face 'shadow)))

(defun workbench-cc--infra-pip (label state)
  "Return a status indicator for LABEL, including absent tools."
  (concat (pcase state
            ('unavailable (propertize "○" 'face 'shadow))
            ('nil (propertize "●" 'face 'error))
            (_ (propertize "●" 'face 'success)))
          " "
          (propertize label 'face (if (eq state t) 'default 'shadow))
          (when (eq state 'unavailable) (propertize " n/a" 'face 'shadow))))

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

(defun workbench-cc--open-ticket-at-point ()
  "Open the current ticket or choose one from the visible queues."
  (interactive)
  (let ((key (or (workbench-cc--ticket-on-line) (workbench-cc--choose-ticket))))
    (unless (workbench-jira-valid-key-p key)
      (user-error "Invalid ticket key format: %s" key))
    (start-process "jira-open" nil "jira" "open" key)
    (message "Opening %s..." key)))

(defun workbench-cc--insert-infra (infra)
  "Insert a service status line for INFRA."
  (let ((containers (plist-get infra :containers)))
    (insert "  "
            (workbench-cc--icon 'nerd-icons-mdicon "nf-md-server" 'shadow)
            " "
            (propertize "INFRA" 'face '(:weight bold))
            "   "
            (workbench-cc--infra-pip "Colima" (plist-get infra :colima))
            "   "
            (workbench-cc--infra-pip "Docker" (plist-get infra :docker))
            (if (> (length containers) 0)
                (propertize (format " (%d)" (length containers)) 'face 'shadow) "")
            "   "
            (workbench-cc--infra-pip "Spark" (plist-get infra :spark))
            "\n\n")))

(defun workbench-cc--insert-footer ()
  "Show the available board actions."
  (insert "  "
          (propertize "[r]" 'face 'font-lock-keyword-face) "edraw  "
          (propertize "[R]" 'face 'font-lock-keyword-face) "efetch  "
          (propertize "[RET]" 'face 'font-lock-keyword-face) " open ticket  "
          (propertize "[q]" 'face 'font-lock-keyword-face) "uit"
          "\n"))

(defun workbench-cc--restore-ticket (selected)
  "Return to SELECTED after redrawing, or the top if it has disappeared."
  (goto-char (point-min))
  (when selected
    (when-let* ((match (text-property-search-forward
                        'workbench-cc-ticket-key selected #'equal)))
      (goto-char (prop-match-beginning match)))))

(defun workbench-cc--insert-queue (heading tickets)
  "Insert HEADING and the individual TICKETS as navigable text."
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
        (when-let* ((days (plist-get ticket :days-stale)))
          (insert (propertize (format "  %.0fd" days) 'face (if (> days 2) 'warning 'shadow))))
        (insert "\n")
        (dolist (field '(:parent :comment))
          (when-let* ((value (plist-get ticket field))
                      ((not (string-empty-p value))))
            (insert "      " (propertize value 'face 'shadow) "\n")))
        (put-text-property start (point) 'workbench-cc-ticket-key key)))))
  (insert "\n"))

(defun workbench-cc--render-compact (data)
  "Render individual DATA in a single column without image support."
  (with-current-buffer (get-buffer-create workbench-cc--buffer-name)
    (let ((inhibit-read-only t)
          (selected (workbench-cc--ticket-on-line))
          (tickets (plist-get data :tickets)))
      (erase-buffer)
      (setq-local truncate-lines nil word-wrap t wrap-prefix "      ")
      (insert "\n  " (propertize (workbench-cc--greeting) 'face '(:weight bold :height 1.2))
              "\n  " (propertize (or (plist-get data :time) "") 'face 'shadow) "\n\n")
      (workbench-cc--insert-queue
       (format "%s  %s/%d" (workbench-cc--queue-label :wip)
               (if (workbench-jira-error-p tickets) "?" (length tickets))
               workbench-jira-wip-limit)
       tickets)
      (workbench-cc--insert-queue (workbench-cc--queue-label :next) (plist-get data :next))
      (workbench-cc--insert-queue (workbench-cc--queue-label :done) (plist-get data :done))
      (when-let* ((repos (plist-get data :repos)))
        (insert "  " (propertize "REPOSITORIES\n" 'face 'font-lock-keyword-face))
        (dolist (repo repos)
          (insert "    " (propertize (plist-get repo :name) 'face 'bold)
                  "  " (plist-get repo :branch) "\n      "
                  (cond ((eq (plist-get repo :state) 'unknown) "unknown")
                        ((zerop (plist-get repo :dirty)) "clean")
                        (t (format "%d changed" (plist-get repo :dirty))))
                  (format "  ↑%d ↓%d  %s\n" (plist-get repo :ahead) (plist-get repo :behind)
                          (or (plist-get repo :last-commit) "")))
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
      (workbench-cc--restore-ticket selected))
    (current-buffer)))

(provide 'workbench-command-centre-text)
