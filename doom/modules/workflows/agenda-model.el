;;; agenda-model.el --- Pure Work Agenda rules and list projection -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'seq)
(require 'subr-x)

(defconst workbench-agenda-sections
  '(("open" . "Open") ("review" . "Review") ("done" . "Done") ("dismissed" . "Dismissed")))
(defconst workbench-agenda-priorities '("focus" "next" "later"))
(defconst workbench-agenda-kinds
  '(("commitment" . "Personal commitment") ("checkbox" . "Unchecked box")
    ("follow_up" . "Inferred follow-up") ("review" . "Needs your judgement")))

(defun workbench-agenda--time-key (stamp)
  "Compare a verified UTC STAMP without suffixes or insignificant zeros."
  (let ((bare (substring stamp 0 (if (string-suffix-p "Z" stamp) -1 -6))))
    (if (> (length bare) 19) (string-trim-right bare "\\.?0+") bare)))

(defun workbench-agenda-rows (items section)
  "Sort open ITEMS by the owner's priority, oldest imports first within it.
New decisions come first in history. The REVIEW section has no implied rank."
  (let ((history (member section '("done" "dismissed"))))
    (sort (seq-filter (lambda (row) (equal section (plist-get row :status))) items)
          :key (lambda (row)
                 (list (if (equal section "open")
                           (cl-position (plist-get row :priority) workbench-agenda-priorities
                                        :test #'equal)
                         0)
                       (workbench-agenda--time-key
                        (or (and history (plist-get row :changed)) (plist-get row :created)))
                       (plist-get row :id)))
          :reverse (and history t))))

(defun workbench-agenda-tabs (items)
  "Return counts only for a verified list of ITEMS."
  (mapcar (lambda (pair)
            (list (car pair) (cdr pair)
                  (cl-count (car pair) items :key (lambda (row) (plist-get row :status))
                            :test #'equal)))
          workbench-agenda-sections))

(defun workbench-agenda-position (rows id fallback)
  "Keep ID when it moves, or the nearest row to FALLBACK after a decision."
  (or (and id (cl-position id rows :key (lambda (row) (plist-get row :id)) :test #'equal))
      (max 0 (min fallback (1- (length rows))))))

(defun workbench-agenda-commands (status &optional notes)
  "Decisions for STATUS. Mark Complete as a prompt if KNOT supports NOTES."
  (pcase status
    ("open" `(("1" "Focus" focus) ("2" "Next" next) ("3" "Later" later)
              ("x" ,(if notes "Complete…" "Complete") complete) ("d" "Dismiss" dismiss)))
    ("review" '(("a" "Accept" accept) ("d" "Dismiss" dismiss)))
    ((or "done" "dismissed") '(("u" "Reopen" reopen)))))

(defun workbench-agenda-kind (row)
  (cdr (assoc (plist-get row :kind) workbench-agenda-kinds)))

(defun workbench-agenda-location (row)
  (concat (plist-get row :source)
          (if (plist-get row :page)
              (format "  ·  p. %d" (plist-get row :page))
            (format "  ·  line %d" (plist-get row :line)))
          (when-let* ((due (plist-get row :due)))
            (concat "  ·  Due " due))))

(defun workbench-agenda-note-p (text limit)
  "Return non-nil for a single plain line allowed by the KNOT checklist."
  (and (stringp text) (<= (length text) limit) (not (string-blank-p text))
       (not (string-match-p "[[:cntrl:]\u2028\u2029]" text))))

(defun workbench-agenda-push-summary (plan)
  "Describe the full scope of PLAN for both preview and confirmation."
  (let ((files (length (split-string (plist-get plan :changes) "\n" t)))
        (pending (length (split-string (plist-get plan :pending) "\n" t))))
    (format "%d file change%s  ·  %d pending commit%s"
            files (if (= files 1) "" "s") pending (if (= pending 1) "" "s"))))

(defun workbench-agenda-sync-status (state)
  "Describe the result using only known states, never raw Git diagnostics."
  (pcase state
    ('sync-pushed "Pushed KNOT changes")
    ('sync-pulled "Pulled KNOT · refreshed local tasks")
    ('sync-clean "No local changes or commits to push")
    ('sync-dirty "Pull paused · review local changes with P first")
    ('sync-changed "Changes since preview · P to review again")
    ('sync-setup "Sync needs a standalone KNOT dataset with a Git upstream")
    ('sync-unsupported "Update KNOT for Pull and Push")))

(defun workbench-agenda-confirmation (command &optional sync)
  "Acknowledge COMMAND only after KNOT has accepted the decision."
  (pcase command
    ("complete" (if sync "Completed locally · P to review push" "Completed · u in Done to reopen"))
    ("accept" "Accepted into Next")
    ("dismiss" "Dismissed · u in Dismissed to restore")
    ("reopen" "Restored")
    (_ (concat "Priority saved · " (capitalize command)))))

(defun workbench-agenda-date (row)
  "Show the import date or the owner's latest decision. Neither is a deadline."
  (let ((changed (plist-get row :changed)))
    (concat (pcase (plist-get row :status)
              ("done" "Completed ")
              ("dismissed" "Dismissed ")
              (_ (if changed "Updated " "Imported ")))
            (substring (or changed (plist-get row :created)) 0 10))))

(defun workbench-agenda-hint (section)
  (pcase section
    ("open" "1/2/3 priority     x complete     d dismiss")
    ("review" "a accept into Next     d dismiss")
    (_ "u reopen")))

(provide 'workbench-agenda-model)
;;; agenda-model.el ends here
