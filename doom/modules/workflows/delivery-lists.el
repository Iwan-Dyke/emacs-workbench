;;; delivery-lists.el --- Evidence lists, queue, signals and history -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(defvar workbench-cc--data)
(defvar workbench-delivery-story-types)
(defvar workbench-delivery--model)
(defvar workbench-delivery--page)
(defvar workbench-delivery--queues)
(defvar workbench-jira-stale-days)
(declare-function workbench-delivery--ink "delivery-text-core")
(declare-function workbench-delivery--line "delivery-text-core")
(declare-function workbench-delivery--muted "delivery-text-core")
(declare-function workbench-delivery--section "delivery-text-core")
(declare-function workbench-delivery--start-text "delivery-text-core")
(declare-function workbench-delivery--ticket-age "delivery-text-core")

(declare-function workbench-jira-queue-status "../tools/jira")
(declare-function workbench-delivery--row "delivery-selection")
(declare-function workbench-delivery--age-label "delivery-facts")
(declare-function workbench-delivery--stale-p "delivery-facts")
(declare-function workbench-delivery--readiness "delivery-model")
(declare-function workbench-delivery--note "delivery-facts")
(declare-function workbench-delivery--known-p "delivery-facts")
(declare-function workbench-delivery--distinct "delivery-facts")
(declare-function workbench-delivery--progress "delivery-stories")
(declare-function workbench-delivery--last-comment "delivery-model")
(declare-function workbench-delivery--task-total "delivery-tasks")
(declare-function workbench-delivery--rows "delivery-data")

(defvar workbench-delivery--text-width)

(defun workbench-delivery--ticket-line (ticket &optional prefix suffix id)
  "Insert TICKET, optional PREFIX and SUFFIX, using ID to disambiguate tree rows."
  (let ((key (plist-get ticket :key))
        (compact (< workbench-delivery--text-width 72)))
    (workbench-delivery--line
     (or id key) (or prefix "   ")
     (workbench-delivery--ink key 'font-lock-constant-face)
     (if compact (concat (workbench-delivery--ticket-age ticket)
                         suffix "\n     ") "    ")
     (or (plist-get ticket :summary) "Summary unavailable")
     (if compact "" (concat (workbench-delivery--ticket-age ticket) suffix)))))

(defun workbench-delivery--list (title items known &optional ranked)
  "Insert TITLE followed by ITEMS, distinguishing empty from not KNOWN.
RANKED queues show the recorded readiness check, not a confidence score."
  (workbench-delivery--section
   (format "%s    %s" title (if known (length items) "—")))
  (cond ((not known) (insert (workbench-delivery--ink "   Unavailable. Press R to retry.\n" 'warning)))
        ((null items) (insert (workbench-delivery--muted "   None recorded\n")))
        (t
         (cl-loop for item in items for i from 1 do
                  (workbench-delivery--ticket-line
                   item (and ranked (workbench-delivery--muted (format "   %02d    " i)))
                   (when ranked
                     (concat
                      (when (equal (plist-get item :key)
                                   (plist-get (plist-get (workbench-delivery--row) :next) :key))
                        (workbench-delivery--ink "   Chosen" 'font-lock-keyword-face))
                      "   " (workbench-delivery--ink (workbench-delivery--readiness item)
                                                      (if (plist-get item :prepared) 'success 'shadow))))
                   (and (memq workbench-delivery--page '(signals yesterday))
                        (cons title (plist-get item :key))))))))

(defun workbench-delivery--task-page (row)
  "List the exact open Tasks and active limit for ROW."
  (let ((tasks (plist-get row :tasks))
        (compact (< workbench-delivery--text-width 82)))
    (workbench-delivery--start-text
     (upcase (plist-get (plist-get row :flow) :name)) "Open Tasks"
     '("j/k" "move" "i" "ticket" "RET" "evidence" "q" "back"))
    (insert "\n" (workbench-delivery--ink (workbench-delivery--task-total row)
                                           (if (plist-get row :task-excess) 'warning 'bold))
            "   ·   One active Task per workflow\n"
            (workbench-delivery--muted
             "1h target   ·   Violation after 1 working day from creation   ·   Weekends excluded\n"))
    (unless (plist-get row :tasks-known)
      (insert (workbench-delivery--ink "Task list incomplete. Press R to retry.\n" 'warning)))
    (when (and (null tasks) (plist-get row :tasks-known))
      (insert "\nNo open Tasks.\n"))
    (dolist (issue tasks)
      (let ((key (plist-get issue :key))
            (stale (workbench-delivery--stale-p issue)))
        (insert "\n")
        (workbench-delivery--line
         key "  " (workbench-delivery--ink key 'font-lock-constant-face)
         "   " (or (plist-get issue :status) "Unknown") (workbench-delivery--ticket-age issue)
         (if compact "\n     " "     ") (workbench-delivery--ink
                                            (or (plist-get issue :summary) "Summary unavailable") 'bold)
         "\n     " (when-let* ((parent (plist-get issue :parent))) (concat "Parent " parent "   ·   "))
         (when-let* ((assignee (plist-get issue :assignee))) (concat assignee "   ·   "))
         (workbench-delivery--ink
          (concat (if stale "Stale · " "Updated ") (workbench-delivery--age-label (plist-get issue :updated)))
          (if stale 'warning 'shadow))
         (if compact "\n     " "   ·   ") (workbench-delivery--muted
                                            (workbench-delivery--last-comment issue)))))))

(defun workbench-delivery--stories-view (row name feature)
  (workbench-delivery--start-text
   (upcase name) (if feature (concat (plist-get feature :key) "   "
                                      (or (plist-get feature :summary) "Feature unavailable"))
                  "No Feature linked")
   '("RET" "evidence" "i" "ticket" "n" "next" "F" "link Feature" "u" "backlog"))
  (let ((known (plist-get feature :complete)))
    (insert "\n" (workbench-delivery--progress feature))
    (when known
      (insert (workbench-delivery--muted
               (format "      ·      %s in Backlog      ·      Time in working days"
                       (length (plist-get feature :backlog))))))
    (insert "\n")
    (when feature
      (when-let* ((local (seq-filter (lambda (i) (eq (plist-get i :state) 'next))
                                     (plist-get row :open-stories))))
        (workbench-delivery--list "Started locally · Jira still To Do" local known))
      (workbench-delivery--list "In progress"
                               (seq-filter (lambda (i) (eq (plist-get i :state) 'active))
                                           (plist-get row :open-stories)) known)
      (workbench-delivery--list
       "Next for development"
       (seq-filter (lambda (i) (member (plist-get i :type) workbench-delivery-story-types))
                   (plist-get row :candidates))
       (plist-get row :queue-known) t)
      (workbench-delivery--list "Done" (plist-get feature :done) known)
      (when (plist-get feature :unknown)
        (workbench-delivery--list "Unmapped status" (plist-get feature :unknown) known)))))

(defun workbench-delivery--yesterday-view (model common)
  (workbench-delivery--start-text "YESTERDAY" "Recorded yesterday" common)
  (insert "\n" (workbench-delivery--muted
                 "Resolutions and visible current-ticket events, grouped by the current plan.\n"))
  (dolist (r (plist-get model :rows))
    (workbench-delivery--list (concat (plist-get (plist-get r :flow) :name) "   ·   Resolved")
                              (plist-get r :yesterday) (plist-get r :yesterday-known))
    (cl-loop for (key . event) in (plist-get r :events)
             for body = (plist-get event :body)
             for who = (or (plist-get event :author) "Unknown author")
             for index from 0 do
             (insert "\n")
             (workbench-delivery--line
              (cons (list (plist-get r :id) (plist-get event :stamp) index) key)
              "   " (workbench-delivery--ink key 'font-lock-constant-face)
              (if body
                  (format "    %s commented\n      %s" who (truncate-string-to-width body 520 nil nil "…"))
                "    Updated in Jira")))))

(defun workbench-delivery--ready-view (row name model common)
  (let ((local (eq workbench-delivery--page 'queue)))
    (workbench-delivery--start-text
     (if local (upcase name) "TEAM QUEUE") "Next for development"
     (if local '("RET" "evidence" "i" "ticket" "n" "choose next" "S" "start agreed") common))
    (insert "\n" (workbench-delivery--muted
                   "Jira rank order. Prepared requires both value and acceptance criteria.\n"))
    (when-let* ((previous (and local (plist-get row :previous-choice))))
      (insert (workbench-delivery--ink
               (format "%s is outside this queue. Use n to replace it or w to clear the choice.\n"
                       previous) 'warning)))
    (workbench-delivery--list
     (if local "Workflow candidates" "Team candidates")
     (if local (plist-get row :candidates) (plist-get model :ready))
     (if local (plist-get row :queue-known) (plist-get model :ready-known)) t)))

(defun workbench-delivery--signals-view (model common)
  (workbench-delivery--start-text "TEAM" "Delivery signals" common)
  (dolist (group '((:decisions :decision "Recorded decision notes")
                   (:dependencies :dependency "Recorded dependencies")))
    (when-let* ((issues (plist-get model (car group))))
      (workbench-delivery--section (nth 2 group))
      (dolist (issue issues)
        (let ((key (plist-get issue :key)))
          (workbench-delivery--line
           (cons (car group) key)
           "   " (workbench-delivery--ink key 'font-lock-constant-face) "    "
           (workbench-delivery--note issue (cadr group)))))))
  (when-let* ((types (plist-get model :type-violations)))
    (workbench-delivery--section "Ticket type violations")
    (dolist (issue types)
      (workbench-delivery--ticket-line
       issue nil (workbench-delivery--ink (concat "   ·   " (plist-get issue :type)) 'error)
       (cons :type (plist-get issue :key)))))
  (workbench-delivery--list "Outside workflows" (plist-get model :outside)
                            (numberp (plist-get model :outside-count)))
  (workbench-delivery--list "Story violations · over 2 working days"
                            (plist-get model :violations)
                            (or (plist-get model :violations)
                                (not (or (plist-get model :unknown-starts)
                                         (plist-get model :uncertain)))))
  (when (plist-get model :task-uncertain)
    (insert (workbench-delivery--ink "\n   Task list incomplete. Press R to retry.\n" 'warning)))
  (workbench-delivery--list "Task violations · open over 1 working day"
                            (plist-get model :task-violations)
                            (or (plist-get model :task-violations)
                                (not (or (plist-get model :task-uncertain)
                                         (plist-get model :task-unknown)))))
  (dolist (r (plist-get model :task-exceptions))
    (workbench-delivery--list
     (concat (plist-get (plist-get r :flow) :name) "  ·  " (workbench-delivery--task-total r))
     (seq-filter (lambda (i) (or (eq (plist-get i :state) 'active)
                                 (member (plist-get i :key) (plist-get (plist-get r :flow) :items))))
                 (plist-get r :tasks)) t))
  (when (plist-get model :task-unknown)
    (workbench-delivery--list "Tasks without a verified creation time"
                              (plist-get model :task-unknown) t))
  (when (plist-get model :unknown-starts)
    (workbench-delivery--list "Stories without a verified start"
                              (plist-get model :unknown-starts) t))
  (when (plist-get model :over-range)
    (workbench-delivery--list "Features over 7 working days"
                              (plist-get model :over-range) t))
  (workbench-delivery--list (format "Current work without an update in %sd"
                                   workbench-jira-stale-days)
                            (plist-get model :stale) (not (plist-get model :uncertain)))
  (workbench-delivery--list "Due in the next 7 days" (plist-get model :due)
                            (numberp (plist-get model :due-count)))
  (workbench-delivery--list "Resolved in the past 7 days" (plist-get model :recent)
                            (numberp (plist-get model :recent-count))))

(defun workbench-delivery--board-view (common)
  (let ((board (eq workbench-delivery--page 'board)))
    (workbench-delivery--start-text "TEAM" (if board "Jira board" "Backlog")
                                    (if board '("j k" "move" "i / RET" "ticket" "J" "Jira") common))
    (dolist (q (if board workbench-delivery--queues '(:backlog)))
      (workbench-delivery--list (if (eq q :next) "Next for development"
                                  (workbench-jira-queue-status q))
                                (workbench-delivery--distinct
                                 (workbench-delivery--rows workbench-cc--data q))
                                (workbench-delivery--known-p workbench-cc--data q)))))

(defun workbench-delivery--lists-text (row)
  "Render one of the keyboard-selectable lists for ROW."
  (let* ((model workbench-delivery--model)
         (flow (plist-get row :flow)) (feature (plist-get row :feature))
         (name (or (plist-get flow :name) "Team"))
         (common '("j k" "move" "RET" "evidence" "i" "ticket" "J" "Jira")))
    (pcase workbench-delivery--page
      ('tasks (workbench-delivery--task-page row))
      ('stories (workbench-delivery--stories-view row name feature))
      ('yesterday (workbench-delivery--yesterday-view model common))
      ((or 'queue 'ready) (workbench-delivery--ready-view row name model common))
      ('signals (workbench-delivery--signals-view model common))
      ((or 'board 'backlog) (workbench-delivery--board-view common)))))

(provide 'workbench-delivery-lists)
;;; delivery-lists.el ends here
