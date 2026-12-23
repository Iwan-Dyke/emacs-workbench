;;; workflows/delivery-ticket.el --- Read the original ticket in Emacs -*- lexical-binding: t; -*-

(require 'subr-x)
(defvar workbench/profile)
(defvar workbench-cc--data)
(defvar workbench-cc--buffer-name)
(defvar workbench-delivery--page)
(defvar workbench-delivery--pending)
(defvar workbench-delivery--detail-error)
(defvar workbench-delivery--text-width)
(defvar workbench-delivery--ticket)
(declare-function workbench-cc--owner-p "command-centre")
(declare-function workbench-delivery--fetch-ticket "delivery-session")
(declare-function workbench-delivery--cancel-detail "delivery-session")
(declare-function workbench-delivery--issue "delivery-model")
(declare-function workbench-delivery--age-label "delivery-model")
(declare-function workbench-delivery--time "delivery-evidence")
(declare-function workbench-delivery--over-day-p "delivery-stories")
(declare-function workbench-delivery--stale-p "delivery-model")
(declare-function workbench-delivery--comment-summary "delivery-model")
(declare-function workbench-delivery--section "delivery-text")
(declare-function workbench-delivery--ink "delivery-text")
(declare-function workbench-delivery--muted "delivery-text")
(declare-function workbench-delivery--field "delivery-text")
(declare-function workbench-delivery--start-text "delivery-text")

(defun workbench-delivery--date (date)
  "Show DATE in local time with its independent elapsed age."
  (if-let* ((stamp (workbench-delivery--time date)))
      (format "%s  (%s)" (format-time-string "%d %b %Y, %H:%M" (seconds-to-time stamp))
              (workbench-delivery--age-label date))
    "Unknown"))

(defun workbench-delivery--metadata (issue failed)
  "Insert the Jira fields common to evidence and the original ISSUE.
FAILED distinguishes an unsuccessful read from an explicitly empty field."
  (let ((status (plist-get issue :status))
        (history (plist-get issue :status-since)))
    (when (or failed workbench-delivery--pending (plist-get issue :unavailable))
      (insert (workbench-delivery--ink
               (cond (failed "Detail unavailable. Showing the last verified fields. R retries.\n")
                     (workbench-delivery--pending (if (plist-get issue :full) "Updating ticket…\n"
                                                       "Reading the original issue…\n"))
                     (t "Issue fields unavailable. R retries.\n"))
               (if workbench-delivery--pending 'shadow 'warning))))
    (insert (workbench-delivery--ink (or status "Status unknown") 'font-lock-keyword-face)
            (workbench-delivery--muted "     Priority  ") (or (plist-get issue :priority) "Unknown")
            (workbench-delivery--muted (if (< workbench-delivery--text-width 94)
                                            "\nJira assignee   " "     Jira assignee  "))
            (or (plist-get issue :assignee)
                (if (plist-get issue :assignee-known) "Unassigned" "Unknown"))
            (workbench-delivery--muted "     Due  ")
            (or (plist-get issue :due) (if (plist-get issue :full) "Not recorded" "Unknown")) "\n")
    (workbench-delivery--field "Created" (workbench-delivery--date (plist-get issue :created)))
    (workbench-delivery--field "Last update" (workbench-delivery--date (plist-get issue :updated))
                               (and (workbench-delivery--stale-p issue) 'warning))
    (workbench-delivery--field "In this status" (if history (workbench-delivery--date history)
                                                  "History unavailable")
                               (and (eq (plist-get issue :state) 'active)
                                    (workbench-delivery--over-day-p history) 'warning))
    (when-let* ((resolved (plist-get issue :resolved)))
      (workbench-delivery--field "Resolved" (workbench-delivery--date resolved)))
    (workbench-delivery--field "Latest comment" (if failed "Comments unavailable"
                                                  (workbench-delivery--comment-summary issue)))))

(defun workbench-delivery--related-text (related)
  "Show Jira relationships in RELATED, keeping the original keys."
  (when related
    (workbench-delivery--section "Related work")
    (dolist (link related)
      (let ((start (point)) (key (plist-get link :key)))
        (workbench-delivery--field (plist-get link :relation)
                                   (string-trim (concat key "    " (plist-get link :summary))))
        (when (eq workbench-delivery--page 'source)
          (add-text-properties start (1- (point))
                               (list 'delivery-link key 'mouse-face 'highlight 'pointer 'hand
                                     'help-echo "Read this ticket in Emacs")))))
    (when (eq workbench-delivery--page 'source)
      (insert (workbench-delivery--muted "TAB next link    RET read in Emacs\n")))))

(defun workbench-delivery--comments-text (issue failed &optional full)
  "Show recent excerpts or the FULL chronological thread for ISSUE.
Keep the last recorded text visibly labelled if the read FAILED."
  (let* ((state (plist-get issue :comment-state))
         (comments (plist-get issue :comments))
         (count (length comments))
         (total (plist-get issue :comment-total)))
    (workbench-delivery--section
     (cond ((not full) "Recent comments")
           ((and (eq state 'verified) (not failed)) (format "Comments   ·   %d" count))
           (t "Comments"))
     'comments)
    (cond
     ((and workbench-delivery--pending (not (memq state '(empty verified))))
      (insert (workbench-delivery--muted "Reading comments…\n")))
     ((or failed (memq state '(nil unavailable)))
      (insert (workbench-delivery--ink
               (if comments "Comments unavailable    ·    Last recorded text\n"
                 "Comments unavailable\n") 'warning)))
     ((eq state 'empty) (insert (workbench-delivery--muted "No comments\n")))
     ((eq state 'partial)
      (insert (workbench-delivery--ink
               (format "Partial comments    ·    %s of %s%s\n" count (or total "unknown")
                       (if (plist-get issue :comment-error) "    ·    More unavailable" "")) 'warning))))
    (when (and full (plist-get issue :comment-offset))
      (if (derived-mode-p 'help-mode)
          (progn
            (insert-text-button
             "Load older comments" 'follow-link t
             'action (lambda (_) (workbench-delivery-read-board-ticket (plist-get issue :key) issue)))
            (insert "\n"))
        (insert (workbench-delivery--ink "M" 'font-lock-keyword-face)
                (workbench-delivery--muted "  Load older comments\n"))))
    (dolist (comment (if full comments (last comments 3)))
      (let ((body (plist-get comment :body)))
        (when full (insert "\n"))
        (insert (workbench-delivery--ink (or (plist-get comment :author) "Unknown author") 'bold)
                (workbench-delivery--muted
                 (concat "     " (workbench-delivery--date (plist-get comment :created)) "\n"))
                (if full body (truncate-string-to-width body 520 nil nil "…")) "\n")))))

(defun workbench-delivery--ticket-body (issue failed)
  "Render ISSUE with its actual description and thread. Label FAILED reads."
  (insert "\n")
  (workbench-delivery--metadata issue failed)
  (workbench-delivery--field "Reporter" (plist-get issue :reporter))
  (when-let* ((labels (plist-get issue :labels)))
    (workbench-delivery--field "Labels" (string-join labels "   ·   ")))
  (workbench-delivery--section "Description" 'description)
  (insert (or (plist-get issue :description)
              (cond ((and workbench-delivery--pending (not (plist-get issue :full)))
                     (workbench-delivery--muted "Reading description…"))
                    ((and (plist-get issue :description-known) (not failed)) "No description recorded")
                    (t "Description unavailable")))
          "\n")
  (let ((e (plist-get issue :evidence)))
    (when (plist-get e :sources)
      (workbench-delivery--section "Mapped Jira fields")
      (dolist (pair (plist-get e :sources))
        (workbench-delivery--field (cdr pair) (plist-get e (car pair))))))
  (workbench-delivery--comments-text issue failed t)
  (workbench-delivery--related-text (plist-get issue :related))
  (insert "\n"))

(defun workbench-delivery--source-text ()
  "Inspect original ticket fields and all returned comments in this buffer."
  (let* ((key workbench-delivery--ticket)
         (issue (workbench-delivery--issue workbench-cc--data key)))
    (workbench-delivery--start-text
     (concat key (when-let* ((type (plist-get issue :type))) (concat "   ·   " type)))
     (or (plist-get issue :summary) key)
     '("d" "description" "c" "comments" "v" "value" "R" "reload" "J" "open Jira"))
    (workbench-delivery--ticket-body issue (equal workbench-delivery--detail-error key))))

(defun workbench-delivery-read-board-ticket (key &optional more)
  "Read KEY from the standalone Canvas board, optionally extending MORE.
This older view does not own a delivery plan or its evidence cache."
  (unless (equal workbench/profile "work") (user-error "Jira details require the work profile"))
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
           (when (eq request workbench-delivery--pending)
             (let ((inhibit-read-only t)
                   (ok (equal key (plist-get issue :key)))
                   (saved (point)))
               (unless waiting (setq workbench-delivery--pending nil))
               (erase-buffer)
               (insert "\n" (workbench-delivery--ink key 'font-lock-keyword-face)
                       (workbench-delivery--muted "    ·    q back to board\n\n")
                       (workbench-delivery--ink (or (plist-get issue :summary) "Ticket unavailable")
                                                'workbench-delivery-title) "\n")
               (when ok (workbench-delivery--ticket-body issue nil))
               (goto-char (min saved (point-max)))
               (set-buffer-modified-p nil)
               ok)))))
     more)))

(provide 'workbench-delivery-ticket)
;;; delivery-ticket.el ends here
