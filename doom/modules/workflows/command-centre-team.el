;;; workflows/command-centre-team.el -*- lexical-binding: t; -*-

;; Team lead text renderer for the command centre.

(require 'nerd-icons nil t)

(declare-function workbench-cc--queue-label "command-centre-text")
(declare-function workbench-cc--icon "command-centre-text")
(declare-function workbench-cc--insert-footer "command-centre-text")
(declare-function workbench-cc--insert-infra "command-centre-text")
(declare-function workbench-cc--render-fetch-error "command-centre-text")
(declare-function workbench-cc--restore-ticket "command-centre-text")
(declare-function workbench-cc--ticket-on-line "command-centre-text")
(declare-function workbench-cc--tl-separator "command-centre-text")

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

(defun workbench-cc--render-team-lead (data)
  "Render DATA as a rich text dashboard in the command centre buffer."
  (let* ((buf (get-buffer-create workbench-cc--buffer-name))
         (wip-tickets (plist-get data :wip))
         (next-tickets (plist-get data :next))
         (done-tickets (plist-get data :done))
         (attention (plist-get data :attention))
         (infra (plist-get data :infra))
         (wip-error (workbench-jira-error-p wip-tickets))
         (next-error (workbench-jira-error-p next-tickets))
         (done-error (workbench-jira-error-p done-tickets))
         (wip-count (if wip-error 0 (length wip-tickets)))
         (wip-limit workbench-jira-team-wip-limit)
         (team-label (or workbench-jira-team-name "Team")))
    (with-current-buffer buf
      (let ((inhibit-read-only t)
            (selected (workbench-cc--ticket-on-line)))
        (erase-buffer)
        (setq-local truncate-lines nil word-wrap t wrap-prefix "      ")

        ;; ── Header ──
        (let ((greeting (workbench-cc--greeting)))
          (insert "\n")
          (insert "  "
                  (workbench-cc--icon 'nerd-icons-mdicon "nf-md-view_dashboard" 'font-lock-keyword-face)
                  " "
                  (propertize greeting 'face '(:weight bold :height 1.3))
                  "\n")
          (insert "  "
                  (propertize (format "Team Lead · %s" team-label) 'face 'shadow)
                  "    "
                  (propertize (plist-get data :time) 'face 'shadow)
                  "\n\n"))

        ;; ── WIP Gauge ──
        (let* ((gauge-width 20)
               (filled (min gauge-width (round (* gauge-width (/ (float wip-count) (max 1 wip-limit))))))
               (empty (max 0 (- gauge-width filled)))
               (gauge-face (cond (wip-error 'shadow)
                                 ((>= wip-count (+ wip-limit 2)) 'error)
                                 ((>= wip-count wip-limit) 'warning)
                                 (t 'success))))
          (insert "  "
                  (workbench-cc--icon 'nerd-icons-mdicon "nf-md-gauge" gauge-face)
                  " WIP "
                  (propertize (if wip-error "?" (format "%d" wip-count)) 'face `(:inherit ,gauge-face :weight bold))
                  (propertize (format "/%d " wip-limit) 'face 'shadow)
                  (propertize (make-string filled ?█) 'face gauge-face)
                  (propertize (make-string empty ?░) 'face 'shadow))
          (when (> wip-count wip-limit)
            (insert " " (propertize "⚠ OVER LIMIT" 'face 'error)))
          (insert "\n\n"))

        ;; ── Separator ──
        (workbench-cc--tl-separator)

        ;; ── IN PROGRESS ──
        (insert "  "
                (workbench-cc--icon 'nerd-icons-mdicon "nf-md-lightning_bolt" 'font-lock-keyword-face)
                " "
                (workbench-cc--team-heading :wip wip-tickets)
                "\n\n")
        (cond
         (wip-error
          (workbench-cc--render-fetch-error (workbench-jira-error-reason wip-tickets)))
         ((null wip-tickets)
          (insert "    " (propertize "(empty)" 'face 'shadow) "\n"))
         (t
          (dolist (tkt wip-tickets)
            (let* ((key (plist-get tkt :key))
                   (summary (plist-get tkt :summary))
                   (assignee (plist-get tkt :assignee))
                   (days (workbench-jira-days-since-update (plist-get tkt :updated)))
                   (comment (plist-get tkt :comment-snippet))
                   (stale (and days (> days 3)))
                   (very-stale (and days (> days (/ workbench-jira-stale-days 2))))
                   (status-face (cond (very-stale 'error) (stale 'warning) (t 'success))))
              ;; Line 1: status pip + key + summary
              (insert "  "
                      (propertize "●" 'face status-face)
                      " "
                      (workbench-cc--icon 'nerd-icons-mdicon "nf-md-ticket_outline" status-face)
                      " "
                      (propertize key 'face 'font-lock-constant-face
                                  'workbench-cc-ticket-key key
                                  'mouse-face 'highlight)
                      "  "
                      (propertize (or summary "") 'face 'default)
                      "\n")
              ;; Line 2: assignee + days
              (insert "    "
                      (workbench-cc--icon 'nerd-icons-octicon "nf-oct-person" 'shadow)
                      " "
                      (propertize (or assignee "") 'face 'shadow)
                      "  ")
              (when days
                (insert (workbench-cc--icon 'nerd-icons-octicon "nf-oct-clock" 'shadow)
                        " "
                        (propertize (format "%.0fd" days) 'face status-face)))
              (insert "\n")
              ;; Line 3: last comment
              (if comment
                  (insert "    "
                          (workbench-cc--icon 'nerd-icons-octicon "nf-oct-comment" 'shadow)
                          " "
                          (propertize (truncate-string-to-width comment 80) 'face 'shadow)
                          "\n")
                (insert "    "
                        (workbench-cc--icon 'nerd-icons-octicon "nf-oct-comment" 'shadow)
                        " "
                        (propertize "no comment" 'face '(:inherit shadow :slant italic))
                        "\n"))
              (insert "\n")))))

        ;; ── Separator ──
        (workbench-cc--tl-separator)

        ;; ── NEXT ──
        (insert "  "
                (workbench-cc--icon 'nerd-icons-mdicon "nf-md-target" 'font-lock-keyword-face)
                " "
                (workbench-cc--team-heading :next next-tickets)
                "\n\n")
        (cond
         (next-error
          (workbench-cc--render-fetch-error (workbench-jira-error-reason next-tickets)))
         ((null next-tickets)
          (insert "    " (propertize "(empty)" 'face 'shadow) "\n"))
         (t
          (dolist (tkt next-tickets)
            (let ((key (plist-get tkt :key))
                  (summary (plist-get tkt :summary))
                  (assignee (plist-get tkt :assignee)))
              (insert "  "
                      (propertize "○" 'face 'shadow)
                      " "
                      (workbench-cc--icon 'nerd-icons-mdicon "nf-md-ticket_outline" 'shadow)
                      " "
                      (propertize key 'face 'font-lock-constant-face
                                  'workbench-cc-ticket-key key
                                  'mouse-face 'highlight)
                      "  "
                      (propertize (or summary "") 'face 'default)
                      "  "
                      (workbench-cc--icon 'nerd-icons-octicon "nf-oct-person" 'shadow)
                      " "
                      (propertize (or assignee "") 'face 'shadow)
                      "\n")))))
        (insert "\n")

        ;; ── Separator ──
        (workbench-cc--tl-separator)

        ;; ── DONE ──
        (insert "  "
                (workbench-cc--icon 'nerd-icons-mdicon "nf-md-trophy" 'success)
                " "
                (workbench-cc--team-heading :done done-tickets)
                "\n\n")
        (cond
         (done-error
          (workbench-cc--render-fetch-error (workbench-jira-error-reason done-tickets)))
         ((null done-tickets)
          (insert "    " (propertize "(empty)" 'face 'shadow) "\n"))
         (t
          (dolist (tkt done-tickets)
            (let ((key (plist-get tkt :key))
                  (summary (plist-get tkt :summary)))
              (insert "  "
                      (propertize "✓" 'face 'success)
                      " "
                      (workbench-cc--icon 'nerd-icons-mdicon "nf-md-rocket_launch" 'success)
                      " "
                      (propertize key 'face '(:inherit success :weight bold)
                                  'workbench-cc-ticket-key key
                                  'mouse-face 'highlight)
                      "  "
                      (propertize (or summary "") 'face 'shadow)
                      "\n")))))
        (insert "\n")

        ;; ── Separator ──
        (workbench-cc--tl-separator)

        ;; ── ATTENTION ──
        (insert "  "
                (workbench-cc--icon 'nerd-icons-mdicon "nf-md-alert" (cond (wip-error 'shadow) (attention 'warning) (t 'success)))
                " "
                (propertize (if wip-error "ATTENTION (?)" (format "ATTENTION (%d)" (length attention)))
                            'face `(:weight bold :height 1.1
                                    :foreground ,(face-foreground (cond (wip-error 'shadow) (attention 'warning) (t 'success)) nil t)))
                "\n\n")
        (cond
         (wip-error (insert "    Attention unavailable until the active queue loads.\n"))
         ((null attention)
          (insert "    "
                    (workbench-cc--icon 'nerd-icons-octicon "nf-oct-check" 'success)
                    " "
                    (propertize "No items need attention" 'face 'success)
                    "\n"))
         (t
          (dolist (item attention)
            (let* ((days (plist-get item :days))
                   (stale workbench-jira-stale-days)
                   (face (cond ((workbench-jira-stale-p days) 'error) ((> days (/ stale 2)) 'warning) (t 'shadow)))
                   (icon (cond ((workbench-jira-stale-p days) (workbench-cc--icon 'nerd-icons-mdicon "nf-md-fire" 'error))
                               ((> days (/ stale 2)) (workbench-cc--icon 'nerd-icons-mdicon "nf-md-alert" 'warning))
                               (t (workbench-cc--icon 'nerd-icons-mdicon "nf-md-eye" 'shadow)))))
              (insert "  "
                      icon
                      " "
                      (propertize (plist-get item :key) 'face `(:inherit ,face :weight bold)
                                  'workbench-cc-ticket-key (plist-get item :key)
                                  'mouse-face 'highlight)
                      "  "
                      (workbench-cc--icon 'nerd-icons-octicon "nf-oct-person" face)
                      " "
                      (propertize (or (plist-get item :assignee) "") 'face 'default)
                      "  "
                      (workbench-cc--icon 'nerd-icons-octicon "nf-oct-clock" face)
                      " "
                      (propertize (format "%.0f days" days) 'face face)
                      "  "
                      (propertize (or (plist-get item :reason) "") 'face 'shadow)
                      "\n")))))
        (insert "\n")

        ;; ── Separator ──
        (workbench-cc--tl-separator)

        (workbench-cc--insert-infra infra)
        (workbench-cc--insert-footer)
        (workbench-cc--restore-ticket selected)))
    buf))

(provide 'workbench-command-centre-team)
;;; workflows/command-centre-team.el ends here