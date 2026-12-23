;;; workflows/command-centre-data.el -*- lexical-binding: t; -*-

;; Data collection for the command centre: git/repo status, infra checks,
;; team data collection. Jira data comes from modules/tools/jira.el (ADR 0064).

(require 'seq)
(require 'cl-lib)

(declare-function workbench-jira--comment-age "../tools/jira")
(declare-function workbench-jira--fetch-done "../tools/jira")
(declare-function workbench-jira--fetch-next "../tools/jira")
(declare-function workbench-jira--fetch-team-by-status "../tools/jira")
(declare-function workbench-jira--fetch-board-by-status "../tools/jira")
(declare-function workbench-jira--fetch-tickets "../tools/jira")
(declare-function workbench-jira--team-ticket-last-comment "../tools/jira")
(declare-function workbench-jira--ticket-details "../tools/jira")
(declare-function workbench-jira-stale-p "../tools/jira")
(declare-function workbench-jira-days-since-update "../tools/jira")
(declare-function workbench-jira-error-p "../tools/jira")

(defvar workbench-jira-code-root)
(defvar workbench-jira-git-author)
(defvar workbench-jira-spark-url)
(defvar workbench-jira-stale-days)
(defvar workbench-jira-status-backlog)
(defvar workbench-jira-status-done)
(defvar workbench-jira-status-review)
(defvar workbench-jira-team-id)
(defvar workbench-jira-status-next)
(defvar workbench-jira-status-wip)

(declare-function workbench-repos--checkout-p "repos-data")
(declare-function workbench-repos--repo-status "repos-data")

;;; ── Jira (delegated to shared module) ──────────────────────────────────────

(defun workbench-cc--jira-tickets ()
  "Fetch In Progress tickets via shared Jira module."
  (workbench-jira--fetch-tickets))

(defun workbench-cc--ticket-details (key)
  "Get extra details for KEY via shared Jira module."
  (workbench-jira--ticket-details key))

;;; ── Git / Repos ────────────────────────────────────────────────────────────

(defun workbench-cc--recent-repos ()
  "Get repos you committed to recently, ordered by last commit date."
  (let* ((dirs (condition-case nil
                   (directory-files (expand-file-name workbench-jira-code-root) t "^[^.]" t)
                 (file-error nil)))
         (git-dirs (seq-filter #'workbench-repos--checkout-p dirs))
         (with-commit (seq-filter #'identity
                        (mapcar (lambda (d)
                                  (when-let* ((date (workbench-shell
                                                     d "git" "log" "-1"
                                                    (concat "--author=" workbench-jira-git-author) "--format=%ct")))
                                    (cons d (string-to-number date))))
                                git-dirs)))
         (sorted (sort with-commit (lambda (a b) (> (cdr a) (cdr b))))))
    (seq-take (mapcar #'car sorted) 5)))

(cl-defun workbench-cc--recent-commits (&optional (dirs (workbench-cc--recent-repos)))
  "Get the last five commits across DIRS from the past three days."
  (let ((all nil))
    (dolist (dir dirs)
      (when-let* ((lines (workbench-shell-lines
                          dir "git" "log" "-5"
                         (concat "--author=" workbench-jira-git-author) "--since=3 days ago"
                         "--format=%ct|%ar|%s")))
        (dolist (line lines)
          ;; Split on only the first two pipes — the message may contain pipes
          (when (string-match "\\([^|]+\\)|\\([^|]+\\)|\\(.*\\)" line)
            (push (list :epoch (string-to-number (match-string 1 line))
                        :repo (file-name-nondirectory dir)
                        :time (match-string 2 line)
                        :msg (match-string 3 line))
                  all)))))
    (seq-take (sort all (lambda (a b)
                          (> (plist-get a :epoch) (plist-get b :epoch))))
              5)))

;;; ── Infrastructure ─────────────────────────────────────────────────────────

(defun workbench-cc--probe (program &rest args)
  "Return a command result, or nil when PROGRAM is unavailable."
  (when (executable-find program)
    (apply #'workbench-shell-or-error nil program args)))

(defun workbench-cc--probe-state (result)
  "Map a probe RESULT to t (up), nil (failed), or `unavailable'."
  (if result (eq (car result) :ok) 'unavailable))

(defun workbench-cc--infra-status ()
  "Check service exit status independently of output and tool availability."
  (let* ((colima (workbench-cc--probe "colima" "status"))
         (docker (workbench-cc--probe "docker" "ps" "--format" "{{.Names}}"))
         (spark (and (stringp workbench-jira-spark-url)
                     (not (string-empty-p workbench-jira-spark-url))
                     (workbench-cc--probe "curl" "--silent" "--fail" "--output" "/dev/null"
                                          "--max-time" "1" "--" workbench-jira-spark-url))))
    (list :colima (workbench-cc--probe-state colima)
          :docker (workbench-cc--probe-state docker)
          :containers (when (eq (car docker) :ok) (split-string (cadr docker) "\n" t))
          :spark (workbench-cc--probe-state spark))))

;;; ── Jira Done / Next (delegated) ────────────────────────────────────────────

(defun workbench-cc--jira-done ()
  "Fetch recently Done tickets via shared Jira module."
  (workbench-jira--fetch-done))

(defun workbench-cc--jira-next ()
  "Fetch Next queue tickets via shared Jira module."
  (workbench-jira--fetch-next))

;;; ── Collect All (IC view) ──────────────────────────────────────────────────

(defun workbench-cc--collect-all ()
  "Collect all dashboard data. Returns plist.
Jira fields may contain (:error REASON) instead of a list when fetch fails."
  (let* ((tickets-raw (workbench-cc--jira-tickets))
         (tickets (if (workbench-jira-error-p tickets-raw)
                      tickets-raw
                    (mapcar (lambda (tkt)
                              (let* ((key (plist-get tkt :key))
                                     (details (workbench-cc--ticket-details key))
                                     (date (plist-get details :date))
                                     (days (workbench-jira--comment-age date)))
                                (append tkt
                                        (list :logged-today (eq days 0)
                                              :comment-unavailable
                                              (or (null details)
                                                  (and (or date (plist-get details :comment))
                                                       (null days)))
                                              :days-stale days
                                              :parent (plist-get details :parent)
                                              :comment (plist-get details :comment)))))
                            tickets-raw)))
         (dirs (workbench-cc--recent-repos)))
    (list :tickets tickets
          :done (workbench-cc--jira-done)
          :next (workbench-cc--jira-next)
          :repos (mapcar #'workbench-repos--repo-status dirs)
          :commits (workbench-cc--recent-commits dirs)
          :infra (workbench-cc--infra-status)
          :time (format-time-string "%A %d %B, %H:%M"))))

;;; ── Team Lead Data Collection ───────────────────────────────────────────────

(defun workbench-cc--team-tickets-by-status (status)
  "Fetch team tickets in STATUS via shared Jira module."
  (workbench-jira--fetch-team-by-status status))

(defun workbench-cc--team-ticket-last-comment (key)
  "Get last comment snippet and author for KEY."
  (workbench-jira--team-ticket-last-comment key))

(defun workbench-cc--team-attention-items (tickets)
  "Rank active TICKETS by time since update, including those without owners."
  (let ((items nil)
        (stale workbench-jira-stale-days))
    (dolist (ticket tickets)
      (let* ((days (workbench-jira-days-since-update (plist-get ticket :updated)))
             (assignee (plist-get ticket :assignee))
             (reason
              (cond
               ((workbench-jira-stale-p days)
                (if (= stale 14) "two-week rule"
                  (format "over %d days without update" stale)))
               ((and days (> days (/ stale 2)))
                (format "no update %d+ days" (/ stale 2)))
               ((member assignee '(nil "" "Unassigned")) "Needs an owner")
               ((and days (> days 3)) "may need check-in"))))
        (when reason
          (push (list :key (plist-get ticket :key) :assignee assignee
                      :days days :reason reason)
                items))))
    (sort (nreverse items)
          (lambda (a b)
            (> (or (plist-get a :days) 0)
               (or (plist-get b :days) 0))))))

(defun workbench-cc--collect-team-lead ()
  "Collect all data for the team lead command centre view.
Ticket fields may contain (:error REASON) instead of a list when fetch fails.
Also fetches personal In Progress tickets (via :tickets) so the shared Jira
cache can be populated for org agenda sync."
  (let* ((wip-raw (workbench-cc--team-tickets-by-status workbench-jira-status-wip))
         (wip (if (workbench-jira-error-p wip-raw)
                  wip-raw
                (mapcar (lambda (tkt)
                          (let* ((key (plist-get tkt :key))
                                 (comment (workbench-cc--team-ticket-last-comment key)))
                            (append tkt
                                    (list :comment-author (plist-get comment :author)
                                          :comment-snippet (plist-get comment :snippet)))))
                        wip-raw)))
         (next (workbench-cc--team-tickets-by-status workbench-jira-status-next))
         (done-raw (workbench-cc--team-tickets-by-status workbench-jira-status-done))
         (done (if (workbench-jira-error-p done-raw) done-raw (seq-take done-raw 5)))
         (attention (if (workbench-jira-error-p wip)
                        nil
                      (workbench-cc--team-attention-items wip)))
         ;; Also fetch personal tickets for the shared Jira cache (org agenda)
         (personal-tickets (workbench-cc--jira-tickets)))
    (list :wip wip
          :next next
          :done done
          :tickets personal-tickets
          :attention attention
          :infra (workbench-cc--infra-status)
          :time (format-time-string "%A %d %B, %H:%M"))))

(defun workbench-cc--canvas-tickets (status)
  "Fetch the tickets in STATUS for one board column.
Use the team's tickets, or the whole project board when no team is set."
  (if workbench-jira-team-id
      (workbench-cc--team-tickets-by-status status)
    (workbench-jira--fetch-board-by-status status)))

(defun workbench-cc--collect-jira-canvas (&optional next-reader skip-review)
  "Collect every board column for the Jira canvas view.
Use NEXT-READER when the delivery view needs Jira's ranked queue.
Omit the extra status request when SKIP-REVIEW is non-nil.
Unlike the team lead collection this skips per-ticket comment lookups.  With a
team set, one more query counts every In Progress ticket on the project board
(`:board-wip-count'), so the view can compare it with the board limit."
  (let ((board (and workbench-jira-team-id
                    (workbench-jira--fetch-board-by-status workbench-jira-status-wip))))
    (list :backlog (workbench-cc--canvas-tickets workbench-jira-status-backlog)
          :next (if next-reader (funcall next-reader)
                  (workbench-cc--canvas-tickets workbench-jira-status-next))
          :wip (workbench-cc--canvas-tickets workbench-jira-status-wip)
          :review (unless skip-review (workbench-cc--canvas-tickets workbench-jira-status-review))
          :done (workbench-cc--canvas-tickets workbench-jira-status-done)
          :board-wip-count (and workbench-jira-team-id
                                (not (workbench-jira-error-p board)) (length board))
          :tickets (workbench-cc--jira-tickets)
          :infra (workbench-cc--infra-status)
          :time (format-time-string "%A %d %B, %H:%M"))))

(provide 'workbench-command-centre-data)
;;; workflows/command-centre-data.el ends here
