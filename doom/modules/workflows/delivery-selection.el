;;; delivery-selection.el --- Buffer-local navigation and report disclosure -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'workbench-delivery-plan
         (expand-file-name "delivery-plan" (file-name-directory (macroexp-file-name))))

(defvar-local workbench-delivery--model nil
  "Displayed workflow rows and evidence. Only the session publishes this model.")

(defvar-local workbench-delivery--page 'overview)
(defvar-local workbench-delivery--selected nil "Selected workflow ID.")
(defvar-local workbench-delivery--target nil "Selected person, choice or ticket key.")
(defvar-local workbench-delivery--ticket nil "Ticket displayed in detail.")
(defvar-local workbench-delivery--history nil)
(defvar-local workbench-delivery--allocation nil)
(defvar-local workbench-delivery--pending nil)
(defvar-local workbench-delivery--detail-error nil)
(defvar-local workbench-delivery--new-page nil)
(defvar-local workbench-delivery--expanded nil "Show the selected workflow's people and assigned work.")
(defvar-local workbench-delivery--open-flows nil
  "Workflow IDs kept open in the report. Never written to the planning file.")
(defvar-local workbench-delivery--week-flows nil
  "Workflows showing the rest of their seven-day completion history.")
(defvar-local workbench-delivery--ticket-offsets nil
  "First visible ticket index per open workflow in this view.")
(defvar-local workbench-delivery--layout-mode 'auto)
(defvar-local workbench-delivery--canvas nil)
(defvar-local workbench-delivery--zoom nil)

(defun workbench-delivery--row ()
  "Return the currently selected workflow row, or nil."
  (workbench-delivery--by-id (plist-get workbench-delivery--model :rows)
                             workbench-delivery--selected))

(declare-function workbench-delivery--keys "delivery-facts")
(defvar workbench-cc-canvas--state)

(defun workbench-delivery--current-flow ()
  "Return the selected flow or point to the workflow creation command."
  (or (plist-get (workbench-delivery--row) :flow)
      (user-error "Press W to create a workflow first")))

(defun workbench-delivery--read (prompt &optional initial)
  "Read one private planning line using PROMPT and optional INITIAL."
  (let ((history-length 0))
    (string-trim (read-string prompt initial t))))

(defun workbench-delivery--choose (prompt entries)
  "Select one of ENTRIES by its unique label with PROMPT. Return its ID."
  (unless entries (user-error "There are no options here"))
  (let* ((history-length 0)
         (completion-extra-properties '(:category workbench-delivery
                                         :display-sort-function identity))
         (answer (completing-read prompt entries nil t nil t)))
    (cdr (or (assoc answer entries) (user-error "Select an entry")))))

(defun workbench-delivery--owner (key &optional parent)
  "Find the workflow for KEY. Never use a Jira assignee or queue rank.
Explicit plans take priority over a changed PARENT. A detail read can
supply a parent even when the family list was incomplete."
  (when key
    (let ((rows (plist-get workbench-delivery--model :rows)))
      (or (cl-loop for row in rows for flow = (plist-get row :flow)
                   when (or (member key (plist-get flow :items))
                            (equal key (plist-get flow :next))
                            (member key (workbench-delivery--keys (plist-get row :tasks)))
                            (member key (plist-get row :feature-keys)))
                   return (plist-get row :id))
          (cl-loop for row in rows
                   when (seq-some (lambda (ticket)
                                    (and (equal (plist-get ticket :key) key)
                                         (not (plist-get ticket :also-assigned))))
                                  (plist-get row :tickets))
                   return (plist-get row :id))
          (cl-loop for row in rows for feature = (plist-get row :feature)
                   when (or (and parent (member parent (plist-get row :feature-keys)))
                            (seq-some (lambda (group)
                                        (seq-some (lambda (story) (equal key (plist-get story :key)))
                                                  (plist-get feature group)))
                                      '(:doing :left :done :unknown)))
                   return (plist-get row :id))))))

(defun workbench-delivery--key ()
  "Return the key in focus, independently of the Jira assignee."
  (pcase workbench-delivery--page
    ((or 'detail 'source) workbench-delivery--ticket)
    ('board (or (plist-get workbench-cc-canvas--state :selected) workbench-delivery--target))
    ((or 'queue 'ready 'stories 'signals 'tasks 'backlog 'yesterday)
     (or (cdr-safe workbench-delivery--target) workbench-delivery--target))
    ('overview (let ((row (workbench-delivery--row)))
                 (or (cdr-safe workbench-delivery--target)
                     (car (plist-get row :feature-keys))
                     (plist-get (plist-get row :focus) :key))))))

(defun workbench-delivery--open-p (row)
  "Return non-nil if ROW is pinned open or contains the current ticket."
  (let ((id (plist-get row :id)))
    (or (member id workbench-delivery--open-flows)
        (and (consp workbench-delivery--target) (equal id (car workbench-delivery--target))))))

(defun workbench-delivery--visible-tickets (row)
  "The single ordered list for ROW's keyboard, mouse, Canvas and text views."
  (if-let* ((report (plist-get row :report)))
      (if (member (plist-get row :id) workbench-delivery--week-flows)
          (append (plist-get report :current) (plist-get report :earlier))
        (plist-get report :current))
    (plist-get row :tickets)))

(defun workbench-delivery--report-targets ()
  "List the folded headers and the visible branches in report order."
  (cl-loop for row in (plist-get workbench-delivery--model :rows)
           for id = (plist-get row :id)
           collect id
           when (workbench-delivery--open-p row)
           append (mapcar (lambda (story) (cons id (plist-get story :key)))
                          (workbench-delivery--visible-tickets row))))

(defun workbench-delivery--week-hint (row)
  "Explain ROW's folded completions and missing resolution dates."
  (let* ((report (plist-get row :report))
         (n (length (plist-get report :earlier)))
         (missing (or (plist-get report :undated) 0)))
    (when (or (> n 0) (> missing 0))
      (string-join
       (delq nil (list (when (> n 0)
                         (if (member (plist-get row :id) workbench-delivery--week-flows)
                             "H  Fold past week" (format "H  +%d done in 7d" n)))
                       (when (> missing 0) (format "%d older or undated" missing))))
       "  ·  "))))

(defun workbench-delivery--empty-report (row)
  "Explain a ticket-free branch of ROW without giving a false all-clear."
  (cond ((or (eq (plist-get row :state) 'unknown) (not (plist-get row :queue-known))
             (and (plist-member row :tasks-known) (not (plist-get row :tasks-known))))
         "Ticket data incomplete   ·   R to refresh")
        ((workbench-delivery--week-hint row))
        ((plist-get row :feature) "No tickets to show   ·   n for Next   ·   u for Backlog")
        (t "No tickets linked   ·   F to link a Feature   ·   a to add work")))

(defun workbench-delivery--branch (row)
  "Group the same inline tickets for ROW's optional compact preview."
  (seq-group-by
   (lambda (ticket)
     (cond ((plist-get ticket :local) "Local start")
           ((eq (plist-get ticket :state) 'active) "In progress")
           ((eq (plist-get ticket :state) 'next)
            (if (plist-get row :queue-known) "Next" "Check Next"))
           ((eq (plist-get ticket :state) 'done) "Done")
           (t (or (plist-get ticket :status) "Unknown"))))
   (workbench-delivery--visible-tickets row)))

(defun workbench-delivery--selection ()
  "Return the current selectable row or workflow ID."
  (if (eq workbench-delivery--page 'overview)
      (if (consp workbench-delivery--target) workbench-delivery--target
        workbench-delivery--selected)
    workbench-delivery--target))

(defun workbench-delivery--forget-branch (id)
  "Drop pinned, week and scroll state together when ID folds."
  (setq workbench-delivery--open-flows (remove id workbench-delivery--open-flows)
        workbench-delivery--week-flows (remove id workbench-delivery--week-flows)
        workbench-delivery--ticket-offsets (assoc-delete-all id workbench-delivery--ticket-offsets)))

(defun workbench-delivery--fold-all ()
  "Return to workflow level, preserving the selected workflow."
  (setq workbench-delivery--target nil workbench-delivery--expanded nil
        workbench-delivery--week-flows nil workbench-delivery--open-flows nil
        workbench-delivery--ticket-offsets nil))

(defun workbench-delivery--select (id)
  "Choose ID by stable identity so it survives a redraw."
  (when (and (workbench-delivery--inside-p)
             (not (equal workbench-delivery--selected (car-safe id)))
             (not (member workbench-delivery--selected workbench-delivery--open-flows)))
    (workbench-delivery--forget-branch workbench-delivery--selected))
  (if (eq workbench-delivery--page 'overview)
      (setq workbench-delivery--selected (if (consp id) (car id) id)
            workbench-delivery--target (and (consp id) id))
    (setq workbench-delivery--target id)))

(defun workbench-delivery--inside-p ()
  "Whether the overview is currently navigating one workflow's tickets."
  (and (eq workbench-delivery--page 'overview) (consp workbench-delivery--target)))

(defun workbench-delivery--children ()
  "Return stable (WORKFLOW . KEY) selections for this ticket level."
  (mapcar (lambda (ticket) (cons workbench-delivery--selected (plist-get ticket :key)))
          (workbench-delivery--visible-tickets (workbench-delivery--row))))

(defun workbench-delivery--reconcile-selection ()
  "Reconcile disclosure and selection against the refreshed model."
  (let* ((rows (plist-get workbench-delivery--model :rows))
         (live (mapcar (lambda (r) (plist-get r :id)) rows)))
    (setq workbench-delivery--open-flows (seq-intersection workbench-delivery--open-flows live #'equal)
          workbench-delivery--week-flows
          (cl-loop for row in rows for id = (plist-get row :id)
                   when (and (member id workbench-delivery--week-flows)
                             (plist-get (plist-get row :report) :earlier))
                   collect id)
          workbench-delivery--ticket-offsets
          (seq-filter (lambda (pair) (member (car pair) live)) workbench-delivery--ticket-offsets)))
  (unless (workbench-delivery--row)
    (setq workbench-delivery--selected
          (plist-get (car (plist-get workbench-delivery--model :rows)) :id)))
  ;; A ticket that moved to Backlog or another workflow during refresh
  ;; must not redirect the next keystroke to an unrelated ticket.
  (when (and (workbench-delivery--inside-p)
             (not (member workbench-delivery--target (workbench-delivery--children))))
    (workbench-delivery--select workbench-delivery--selected)))

(defun workbench-delivery--remember-canvas (layout)
  "Keep each open workflow's scroll position when LAYOUT changes."
  (setq workbench-delivery--canvas layout)
  (pcase-dolist (`(,id . ,table) (plist-get layout :tables))
    (setf (alist-get id workbench-delivery--ticket-offsets nil nil #'equal) (plist-get table :first))))

(defun workbench-delivery--enter-branch ()
  "Focus the first real ticket. Pin an empty branch on its heading."
  (unless (workbench-delivery--row) (user-error "Press W to create a workflow first"))
  (if-let* ((first (car (workbench-delivery--children))))
      (workbench-delivery--select first)
    (cl-pushnew workbench-delivery--selected workbench-delivery--open-flows :test #'equal)))

(defun workbench-delivery--toggle-branch (id)
  "Select ID and toggle its branch, resetting its scroll position."
  (when-let* ((row (workbench-delivery--by-id (plist-get workbench-delivery--model :rows) id)))
    (let ((open (workbench-delivery--open-p row)))
      (workbench-delivery--select id)
      (workbench-delivery--forget-branch id)
      (unless open (push id workbench-delivery--open-flows)))))

(defun workbench-delivery--toggle-earlier ()
  "Return non-nil if there is completed work to show or hide."
  (let* ((row (workbench-delivery--row)) (id (plist-get row :id))
         (earlier (plist-get (plist-get row :report) :earlier)))
    (cond
     ((member id workbench-delivery--week-flows)
      (setq workbench-delivery--week-flows (remove id workbench-delivery--week-flows))
      (when (member (cdr-safe workbench-delivery--target) (workbench-delivery--keys earlier))
        (workbench-delivery--select id)
        (cl-pushnew id workbench-delivery--open-flows :test #'equal))
      t)
     (earlier
      (push id workbench-delivery--week-flows)
      (workbench-delivery--select (cons id (plist-get (car earlier) :key)))
      t))))

(defun workbench-delivery--toggle-report ()
  "Pin every workflow, or reset the report if already fully open."
  (let ((ids (cl-loop for row in (plist-get workbench-delivery--model :rows)
                      collect (plist-get row :id))))
    (if (seq-difference ids workbench-delivery--open-flows #'equal)
        (setq workbench-delivery--open-flows ids)
      (workbench-delivery--fold-all))))

(provide 'workbench-delivery-selection)
;;; delivery-selection.el ends here
