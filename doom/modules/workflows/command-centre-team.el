;;; workflows/command-centre-team.el -*- lexical-binding: t; -*-

;; Team lead text renderer for the command centre.

(require 'nerd-icons nil t)

(declare-function workbench-cc--prepare-text "command-centre-surface")
(declare-function workbench-view-window "../tools/display")
(declare-function workbench-view-buffer "../tools/display")
(declare-function workbench-view-save-selections "../tools/display")
(declare-function workbench-view-restore-selections "../tools/display")
(declare-function workbench-cc--queue-label "command-centre-text")
(declare-function workbench-insert-groups "../tools/display")
(declare-function workbench-cc--icon "command-centre-text")
(declare-function workbench-cc--insert-footer "command-centre-text")
(declare-function workbench-cc--insert-infra "command-centre-text")
(declare-function workbench-cc--render-fetch-error "command-centre-text")
(declare-function workbench-cc--restore-ticket "command-centre-text")
(declare-function workbench-cc--selected-ticket "command-centre-text")
(declare-function workbench-cc--ticket-button "command-centre-text")
(defvar workbench-cc--last-viewport)

(defvar workbench-jira-stale-days)
(defvar workbench-jira-team-name)
(defvar workbench-jira-team-wip-limit)

(defvar workbench-cc--buffer-name)
(defvar workbench-cc--data)

(declare-function workbench-cc--greeting "command-centre")
(declare-function workbench-jira-stale-p "../tools/jira")
(declare-function workbench-jira-days-since-update "../tools/jira")
(declare-function workbench-jira-error-p "../tools/jira")
(declare-function workbench-jira-error-reason "../tools/jira")

;;; ── Team Lead Renderer ─────────────────────────────────────────────────────

(defun workbench-cc--team-heading (queue tickets)
  "Format a team QUEUE with a count when TICKETS are available."
  (propertize (format "%s (%s)" (workbench-cc--queue-label queue t)
                      (if (workbench-jira-error-p tickets) "?" (length tickets)))
              'face '(:weight bold :height 1.1)))

(defun workbench-cc--team-rule (width)
  "Separate board sections within WIDTH columns."
  (insert "  " (propertize (make-string (max 1 (- width 5)) ?─) 'face 'shadow) "\n"))

(defun workbench-cc--team-header (data width)
  "Show the team, timestamp and WIP gauge for DATA in WIDTH columns."
  (let* ((tickets (plist-get data :wip))
         (count (unless (workbench-jira-error-p tickets) (length tickets)))
         (limit workbench-jira-team-wip-limit)
         (face (cond ((null count) 'shadow)
                     ((>= count (+ limit 2)) 'error)
                     ((> count limit) 'warning)
                     (t 'success)))
         (gauge (max 4 (min 24 (- width 20))))
         (filled (min gauge (round (* gauge (/ (float (or count 0)) (max 1 limit)))))))
    (insert "\n  " (workbench-cc--icon 'nerd-icons-mdicon "nf-md-view_dashboard" 'font-lock-keyword-face)
            " " (propertize (workbench-cc--greeting) 'face '(:weight bold :height 1.3))
            "\n")
    (workbench-insert-groups
     (list (propertize (if workbench-jira-team-name
                           (concat "Team Lead · " workbench-jira-team-name)
                         "Team Lead")
                       'face 'shadow)
           (propertize (or (plist-get data :time) "") 'face 'shadow))
     (- width 3))
    (insert "\n  " (workbench-cc--icon 'nerd-icons-mdicon "nf-md-gauge" face)
            " WIP " (propertize (if count (number-to-string count) "?")
                                'face (list :inherit face :weight 'bold))
            (propertize (format "/%d  " limit) 'face 'shadow)
            (propertize (make-string filled ?█) 'face face)
            (propertize (make-string (- gauge filled) ?░) 'face 'shadow))
    (when (and count (> count limit))
      (insert (propertize (format "  %d over limit" (- count limit)) 'face face)))
    (insert "\n\n")))

(defun workbench-cc--team-row (queue ticket width)
  "Lay out one interactive TICKET in QUEUE within WIDTH columns."
  (let* ((start (point))
         (key (plist-get ticket :key))
         (summary (or (plist-get ticket :reason) (plist-get ticket :summary) ""))
         (owner (or (plist-get ticket :assignee) ""))
         (days (or (plist-get ticket :days)
                   (workbench-jira-days-since-update (plist-get ticket :updated))))
         (face (cond ((eq queue :done) 'success)
                     ((eq queue :next) 'shadow)
                     ((or (workbench-jira-stale-p days)
                          (and days (> days (/ workbench-jira-stale-days 2)))) 'error)
                     ((or (eq queue :attention) (and days (> days 3))) 'warning)
                     ((null days) 'shadow)
                     (t 'success)))
         (badge (pcase queue (:next "○") (:done "✓") (:attention "!") (_ "●")))
         (meta (concat (if (string-empty-p owner) "Unassigned" owner)
                       (and days (format "  ·  %dd" (max 0 (floor days)))))))
    (insert "  " (propertize badge 'face face) " "
            (propertize key 'face (if (eq queue :done) 'success 'font-lock-constant-face))
            "  " (propertize summary 'face (if (eq queue :done) 'shadow 'default)))
    (let ((space (- width (current-column) (string-width meta) 3)))
      (insert (if (and (>= width 75) (>= space 3)) (make-string space ?\s) "\n    ")
              (propertize meta 'face 'shadow) "\n"))
    (when (eq queue :wip)
      (let ((author (plist-get ticket :comment-author))
            (comment (plist-get ticket :comment-snippet)))
        (insert "    " (workbench-cc--icon 'nerd-icons-octicon "nf-oct-comment" 'shadow)
                " " (propertize (if (and comment author) (concat author " · ") "") 'face 'shadow)
                (propertize (or comment "No comment available") 'face 'shadow) "\n")))
    (workbench-cc--ticket-button start key queue)))

(defun workbench-cc--team-queue (queue data width)
  "Render one QUEUE from DATA with the board's available WIDTH."
  (let* ((attention (eq queue :attention))
         (tickets (plist-get data queue))
         (failed (workbench-jira-error-p tickets))
         (unknown (and attention (workbench-jira-error-p (plist-get data :wip))))
         (icon (pcase queue
                 (:wip "nf-md-lightning_bolt") (:next "nf-md-target")
                 (:attention "nf-md-alert") (:done "nf-md-trophy")))
         (face (cond ((or failed unknown) 'error)
                     (attention (if tickets 'warning 'success))
                     ((eq queue :done) 'success)
                     (t 'font-lock-keyword-face))))
    (workbench-cc--team-rule width)
    (insert "  " (workbench-cc--icon 'nerd-icons-mdicon icon face) " "
            (if attention
                (propertize (format "ATTENTION (%s)" (if unknown "?" (length tickets)))
                            'face (list :inherit face :weight 'bold :height 1.1))
              (workbench-cc--team-heading queue tickets))
            "\n\n")
    (cond
     (failed (workbench-cc--render-fetch-error (workbench-jira-error-reason tickets)))
     (unknown (insert (propertize "    Attention unavailable until the active queue loads.\n"
                                  'face 'shadow)))
     ((and attention (not tickets))
      (insert (propertize "    ✓ No items need attention\n" 'face 'success)))
     ((not tickets) (insert (propertize "    No tickets\n" 'face 'shadow)))
     (t (dolist (ticket tickets) (workbench-cc--team-row queue ticket width))))
    (insert "\n")))

(defun workbench-cc--render-team-lead (data)
  "Display a navigable team board for DATA in the command centre."
  (let* ((buffer (workbench-view-buffer workbench-cc--buffer-name 'workbench-cc-mode))
         (available (window-body-width (workbench-view-window buffer)))
         (width (min 116 available)))
    (with-current-buffer buffer
      (let ((inhibit-read-only t)
            (selected (workbench-view-save-selections #'workbench-cc--selected-ticket)))
        (erase-buffer)
        (workbench-cc--prepare-text (/ (- available width) 2))
        (setq workbench-cc--last-viewport available)
        (workbench-cc--team-header data width)
        (dolist (queue '(:wip :attention :next :done))
          (workbench-cc--team-queue queue data width))
        (workbench-cc--team-rule width)
        (workbench-cc--insert-infra (plist-get data :infra) (- width 3))
        (workbench-cc--insert-footer (- width 3))
        (workbench-view-restore-selections selected #'workbench-cc--restore-ticket)))
    buffer))

(provide 'workbench-command-centre-team)
;;; workflows/command-centre-team.el ends here
