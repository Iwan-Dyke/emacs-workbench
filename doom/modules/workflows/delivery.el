;;; workflows/delivery.el --- Team delivery in Command Centre -*- lexical-binding: t; -*-

;; One owner and one snapshot. Switching views does not start another
;; dashboard, acquire a timer or fetch a second copy of the Jira queues.
(require 'cl-lib)
(require 'seq)
(unless (featurep 'workbench-workspace-navigation) (load! "../tools/workspace-navigation"))
(autoload 'mwheel-scroll "mwheel" nil t)
(declare-function workbench/feature-links "links-feature")
(declare-function workbench-workspace-leave-view "../tools/workspace-navigation")
(load! "delivery-plan")
(load! "delivery-store")
(load! "delivery-evidence")
(load! "delivery-api")
(load! "delivery-stories")
(load! "delivery-pace")
(load! "delivery-data")
(load! "delivery-facts")
(load! "delivery-ownership")
(load! "delivery-tasks")
(load! "delivery-model")
(load! "delivery-report")
(load! "delivery-selection")
(load! "delivery-session")
(load! "delivery-actions")
(load! "delivery-people")
(load! "delivery-text-core")
(load! "delivery-people-view")
(load! "delivery-lists")
(load! "delivery-text")
(load! "delivery-ticket")
(load! "delivery-canvas")
(defvar workbench-delivery--active)
(defvar workbench-delivery--allocation)
(defvar workbench-delivery--canvas)
(defvar workbench-delivery--detail-error)
(defvar workbench-delivery--directory)
(defvar workbench-delivery--expanded)
(defvar workbench-delivery--history)
(defvar workbench-delivery--layout-mode)
(defvar workbench-delivery--model)
(defvar workbench-delivery--new-page)
(defvar workbench-delivery--open-flows)
(defvar workbench-delivery--page)
(defvar workbench-delivery--plan)
(defvar workbench-delivery--resolutions)
(defvar workbench-delivery--selected)
(defvar workbench-delivery--target)
(defvar workbench-delivery--ticket)
(defvar workbench-delivery--ticket-offsets)
(defvar workbench-delivery--zoom)
(declare-function workbench-delivery--choose "delivery-actions")
(declare-function workbench-delivery--current-flow "delivery-actions")
(declare-function workbench-delivery--key "delivery-actions")
(declare-function workbench-delivery-add "delivery-actions")
(declare-function workbench-delivery-create "delivery-actions")
(declare-function workbench-delivery-feature "delivery-actions")
(declare-function workbench-delivery-find "delivery-actions")
(declare-function workbench-delivery-lead "delivery-actions")
(declare-function workbench-delivery-next "delivery-actions")
(declare-function workbench-delivery-open-jira "delivery-actions")
(declare-function workbench-delivery-organise "delivery-actions")
(declare-function workbench-delivery-start "delivery-actions")
(declare-function workbench-delivery--layout "delivery-canvas")
(declare-function workbench-delivery--render-canvas "delivery-canvas")
(declare-function workbench-delivery--repaint-focus "delivery-canvas")
(declare-function workbench-delivery--repaint-ticket "delivery-canvas")
(declare-function workbench-delivery--rows-layout "delivery-canvas")
(declare-function workbench-delivery--keys "delivery-facts")
(declare-function workbench-delivery--model "delivery-model")
(declare-function workbench-delivery--cancel-people "delivery-people")
(declare-function workbench-delivery--confirm-allocation "delivery-people")
(declare-function workbench-delivery--people-page "delivery-people")
(declare-function workbench-delivery-add-account "delivery-people")
(declare-function workbench-delivery-connect "delivery-people")
(declare-function workbench-delivery-forget "delivery-people")
(declare-function workbench-delivery-move "delivery-people")
(declare-function workbench-delivery-people "delivery-people")
(declare-function workbench-delivery-support "delivery-people")
(declare-function workbench-delivery--by-id "delivery-plan")
(declare-function workbench-delivery--cancel-detail "delivery-session")
(declare-function workbench-delivery--cancel-history "delivery-session")
(declare-function workbench-delivery--ensure-plan "delivery-session")
(declare-function workbench-delivery--open-p "delivery-selection")
(declare-function workbench-delivery--request-detail "delivery-session")
(declare-function workbench-delivery--row "delivery-selection")
(declare-function workbench-delivery-more-comments "delivery-session")
(declare-function workbench-delivery--clear-highlight "delivery-text")
(declare-function workbench-delivery--highlight "delivery-text")
(declare-function workbench-delivery--render-text "delivery-text")
(declare-function workbench-delivery--children "delivery-selection")
(declare-function workbench-delivery--inside-p "delivery-selection")
(declare-function workbench-delivery--select "delivery-selection")
(declare-function workbench-delivery--selection "delivery-selection")

(defvar workbench-cc--data)
(defvar workbench-cc--buffer-name)
(defvar workbench-cc--last-viewport)
(defvar workbench-cc-mode-map)
(defvar workbench-cc-canvas--state)
(defvar workbench-cc-canvas--image)
(defvar workbench-cc-canvas--zoom-levels)
(defvar workbench-cc-canvas--pinch-start)
(defvar workbench-delivery-mode-map)
(defvar workbench-delivery-board-map)
(defvar workbench-delivery-directory-map)
(defvar workbench-delivery--week-flows)
(declare-function workbench-delivery--visible-tickets "delivery-selection")
(defvar-local workbench-delivery--positions nil)

(defcustom workbench-delivery-initial-layout 'rows
  "Initial work presentation. Rows stack every workflow in one column.
Auto prefers a tree over a one-card pager. Cards and expanded keep Canvas
even at one card per page when it fits."
  :type '(choice (const rows) (const auto) (const cards) (const expanded) (const tree))
  :group 'workbench)
(defcustom workbench-delivery-initial-zoom nil
  "Preferred workflow card size. Nil fits the actual window."
  :type '(choice (const nil) (const 75) (const 85) (const 100) (const 115)
                 (const 130) (const 150) (const 175) (const 200)) :group 'workbench)
(declare-function workbench-view-window "../tools/display")
(declare-function workbench-view-buffer "../tools/display")
(declare-function workbench-cc--render-jira-canvas "command-centre-canvas")
(declare-function workbench-cc-canvas-available-p "command-centre-surface")
(declare-function workbench-cc-canvas--viewport "command-centre-canvas")
(declare-function workbench-cc-canvas-clear "command-centre-canvas")
(declare-function workbench-cc-canvas--inside-p "command-centre-canvas-model")
(declare-function workbench-cc-canvas--nearest-zoom "command-centre-canvas-model")
(declare-function workbench-cc-redraw "command-centre")
(declare-function workbench-cc-refresh "command-centre")

(defun workbench-delivery--viewport (window)
  "Return WINDOW dimensions and rendering medium for resize checks."
  (if (and (memq workbench-delivery--page '(overview board))
           (not (and (eq workbench-delivery--page 'overview)
                     (eq workbench-delivery--layout-mode 'tree)))
           (with-selected-frame (window-frame window) (workbench-cc-canvas-available-p)))
      (workbench-cc-canvas--viewport window)
    (list (window-body-width window) (window-body-height window) nil)))

(defun workbench-delivery--use-map (map)
  "Keep local normal-state bindings in step with MAP."
  (unless (eq (current-local-map) map)
    (use-local-map map)
    (when (fboundp 'evil-normalize-keymaps) (evil-normalize-keymaps))))

(defun workbench-delivery--follow-point ()
  "Keep the logical selection in sync with other native and Evil motions."
  (when (and workbench-delivery--active workbench-delivery--positions)
    (when-let* ((id (get-text-property (point) 'delivery-row))
                ((not (equal id (workbench-delivery--selection)))))
      (workbench-delivery--select id)
      (save-excursion (workbench-delivery--highlight)))))

(defun workbench-delivery--leave ()
  "Release delivery overrides before returning to a legacy dashboard."
  (when workbench-delivery--active
    (remove-hook 'post-command-hook #'workbench-delivery--follow-point t)
    (workbench-delivery--cancel-detail)
    (workbench-delivery--cancel-people)
    (workbench-delivery--cancel-history)
    (setq workbench-delivery--resolutions nil)
    (workbench-delivery--clear-highlight)
    (setq workbench-delivery--active nil workbench-delivery--canvas nil
          workbench-delivery--directory nil workbench-delivery--allocation nil
          workbench-delivery--history nil workbench-delivery--page 'overview
          workbench-delivery--open-flows nil workbench-delivery--week-flows nil
          workbench-delivery--ticket-offsets nil
          workbench-delivery--target nil workbench-delivery--ticket nil
          workbench-cc-canvas--image nil)
    (kill-local-variable 'evil-normal-state-cursor)
    (kill-local-variable 'cursor-in-non-selected-windows)
    (kill-local-variable 'line-spacing)
    (workbench-delivery--use-map workbench-cc-mode-map)))

(defun workbench-delivery-render ()
  "Refresh the visible page from local state and the shared Jira snapshot."
  (let* ((buf (workbench-view-buffer workbench-cc--buffer-name 'workbench-cc-mode))
         (window (workbench-view-window buf)))
    (with-current-buffer buf
      (workbench-delivery--ensure-plan)
      (unless workbench-delivery--active
        (add-hook 'post-command-hook #'workbench-delivery--follow-point nil t)
        (setq workbench-delivery--layout-mode workbench-delivery-initial-layout
              workbench-delivery--expanded (eq workbench-delivery-initial-layout 'expanded)
              workbench-delivery--zoom workbench-delivery-initial-zoom))
      (setq workbench-delivery--active t
            workbench-delivery--model (workbench-delivery--model
                                       workbench-delivery--plan
                                       (plist-put (copy-sequence workbench-cc--data)
                                                  :history workbench-delivery--resolutions)))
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
        (setq workbench-delivery--target nil))
      (let* ((inhibit-read-only t)
             (viewport (workbench-delivery--viewport window))
             (graphic (nth 2 viewport))
             (board (and graphic (eq workbench-delivery--page 'board)))
             (canvas (and graphic (eq workbench-delivery--page 'overview)
                          (if (or (eq workbench-delivery--layout-mode 'rows)
                                  workbench-delivery--open-flows (workbench-delivery--inside-p))
                              (workbench-delivery--rows-layout viewport workbench-delivery--model
                                                               workbench-delivery--selected
                                                               workbench-delivery--zoom
                                                               workbench-delivery--expanded
                                                               (cdr-safe workbench-delivery--target)
                                                               workbench-delivery--open-flows
                                                               workbench-delivery--ticket-offsets)
                            (workbench-delivery--layout viewport workbench-delivery--model
                                                        workbench-delivery--selected
                                                        workbench-delivery--zoom
                                                        workbench-delivery--expanded
                                                        (eq workbench-delivery--layout-mode 'auto))))))
        (workbench-delivery--clear-highlight)
        (unless board (workbench-cc-canvas-clear))
        (setq workbench-delivery--positions nil workbench-delivery--canvas nil)
        (cond
         (board
          (kill-local-variable 'line-spacing)
          (workbench-cc--render-jira-canvas workbench-cc--data workbench-delivery--target))
         (canvas
          (workbench-delivery--render-canvas canvas))
         (t
          (setq workbench-cc-canvas--image nil)
          (kill-local-variable 'evil-normal-state-cursor)
          (kill-local-variable 'cursor-in-non-selected-windows)
          (workbench-delivery--render-text window)))
        (setq workbench-cc--last-viewport viewport workbench-delivery--new-page nil)
        (workbench-delivery--use-map
         (cond (board workbench-delivery-board-map)
               ((eq workbench-delivery--page 'directory) workbench-delivery-directory-map)
               (t workbench-delivery-mode-map)))
        (set-buffer-modified-p nil)))
    buf))

(defun workbench-delivery--goto (page &optional target ticket workflow)
  "Show PAGE with TARGET and TICKET in WORKFLOW, keeping a local return path."
  (when (or (not (eq page workbench-delivery--page))
            (and (eq page 'source) (not (equal ticket workbench-delivery--ticket))))
    (when (eq workbench-delivery--page 'directory)
      (workbench-delivery--cancel-people))
    (when (and (eq workbench-delivery--page 'board) workbench-cc-canvas--state)
      (setq workbench-delivery--target (plist-get workbench-cc-canvas--state :selected)))
    (push (list workbench-delivery--page workbench-delivery--selected workbench-delivery--target
                workbench-delivery--ticket (point) (window-start))
          workbench-delivery--history))
  (unless (equal ticket workbench-delivery--ticket)
    (workbench-delivery--cancel-detail)
    (setq workbench-delivery--detail-error nil))
  (when workflow (setq workbench-delivery--selected workflow))
  (setq workbench-delivery--page page workbench-delivery--target target
        workbench-delivery--ticket ticket workbench-delivery--new-page t)
  (workbench-delivery--request-detail)
  (workbench-delivery-render))

(defun workbench-delivery-overview ()
  "Return to the selected workflow without a network request."
  (interactive)
  (workbench-delivery--goto 'overview)
  (setq workbench-delivery--history nil))

(defun workbench-delivery-back ()
  "Go back one page, or quit the dashboard at the root."
  (interactive)
  (if-let* ((entry (pop workbench-delivery--history)))
      (let ((history workbench-delivery--history))
        (setq workbench-delivery--selected (nth 1 entry))
        (workbench-delivery--goto (car entry) (nth 2 entry) (nth 3 entry))
        (setq workbench-delivery--history history)
        (when (and (not workbench-delivery--positions) (not workbench-delivery--canvas)
                   (not workbench-cc-canvas--state))
          (goto-char (min (point-max) (nth 4 entry)))
          (when (eq (current-buffer) (window-buffer))
            (set-window-start nil (min (point-max) (nth 5 entry)) t))))
    (cond ((workbench-delivery--inside-p) (workbench-delivery--up-level))
          ((and (eq workbench-delivery--page 'overview)
                (or workbench-delivery--open-flows workbench-delivery--expanded))
           (workbench-delivery--fold-dashboard))
          ((eq workbench-delivery--page 'overview) (workbench-workspace-leave-view 'pace))
          (t (workbench-delivery-overview)))))

(defun workbench-delivery--owner (key)
  "Find the local workflow for KEY without using its Jira assignee.
Explicit plans take priority over a changed parent. A position in the
general ready queue is never evidence of ownership."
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
                   when (seq-some (lambda (group)
                                    (seq-some (lambda (story) (equal key (plist-get story :key)))
                                              (plist-get feature group)))
                                  '(:doing :left :done :unknown))
                   return (plist-get row :id))))))

(defun workbench-delivery--open-detail (key)
  "Open evidence for KEY with its workflow, even from the team lists."
  (workbench-delivery--goto 'detail nil key (workbench-delivery--owner key)))

(defun workbench-delivery--up-level ()
  "Keep the workflow selected and return to the parent level."
  (workbench-delivery--select workbench-delivery--selected)
  (workbench-delivery-render))

(defun workbench-delivery-workflow ()
  "Enter the selected workflow's inline tickets. Never change pages."
  (interactive)
  (when (and (eq workbench-delivery--page 'overview) (not (workbench-delivery--inside-p)))
    (unless (workbench-delivery--row) (user-error "Press W to create a workflow first"))
    (if-let* ((first (car (workbench-delivery--children))))
        (workbench-delivery--select first)
      ;; Even a workflow with no tickets can expand. Keep the heading
      ;; selected so no synthetic ticket can receive an action.
      (cl-pushnew workbench-delivery--selected workbench-delivery--open-flows :test #'equal))
    (workbench-delivery-render)))

(defun workbench-delivery--move (step)
  "Move STEP rows or workflows. Ordinary detail pages use line motions.
The overview follows the report order, through each open workflow's
tickets, and stops at both ends."
  (let* ((overview (eq workbench-delivery--page 'overview))
         (options (if overview (workbench-delivery--report-targets)
                    (mapcar #'car workbench-delivery--positions)))
         (index (seq-position options (workbench-delivery--selection) #'equal)))
    (cond
     (options
      (let* ((n (length options)) (i (+ (or index 0) step))
             (id (nth (if overview (max 0 (min (1- n) i)) (mod i n)) options))
             (old workbench-delivery--selected)
             (before (workbench-delivery--selection)))
        (workbench-delivery--select id)
        (cond ((equal id before))
              ((and overview (not workbench-delivery--canvas))
               (if (and (not workbench-delivery--expanded) (assoc id workbench-delivery--positions)
                        (or (not (consp before)) (equal old (car-safe id))
                            (member old workbench-delivery--open-flows)))
                   (workbench-delivery--highlight)
                 (workbench-delivery-render)))
              ((workbench-delivery--inside-p)
               (unless (and (equal (car-safe before) (car id)) (workbench-delivery--repaint-ticket))
                 (workbench-delivery-render)))
              ((and workbench-delivery--canvas (not (consp before)))
               (unless (workbench-delivery--repaint-focus old) (workbench-delivery-render)))
              ((or workbench-delivery--canvas
                   (and overview workbench-delivery--expanded))
               (workbench-delivery-render))
              (t (workbench-delivery--highlight)))))
     ((not workbench-delivery--canvas) (vertical-motion step)))))

(defun workbench-delivery-down () "Move to the next item." (interactive) (workbench-delivery--move 1))
(defun workbench-delivery-up () "Move to the previous item." (interactive) (workbench-delivery--move -1))

(defun workbench-delivery--fold-dashboard ()
  "Fold the report in place, preserving the selected workflow."
  (setq workbench-delivery--target nil workbench-delivery--expanded nil
        workbench-delivery--week-flows nil
        workbench-delivery--open-flows nil workbench-delivery--ticket-offsets nil)
  (workbench-delivery-render))

(defun workbench-delivery--toggle-row (id)
  "Pin or fold the workflow with ID independently of the current view."
  (let* ((row (workbench-delivery--by-id (plist-get workbench-delivery--model :rows) id))
         (open (workbench-delivery--open-p row)))
    (workbench-delivery--select id)
    (setq workbench-delivery--ticket-offsets
          (assoc-delete-all id workbench-delivery--ticket-offsets))
    (if open
        (setq workbench-delivery--open-flows (remove id workbench-delivery--open-flows)
              workbench-delivery--week-flows (remove id workbench-delivery--week-flows))
      (when row (push id workbench-delivery--open-flows)))
    (workbench-delivery-render)))

(defun workbench-delivery-toggle-week ()
  "Reveal earlier completions in this workflow or fold them in place."
  (interactive)
  (when (eq workbench-delivery--page 'overview)
    (let* ((row (workbench-delivery--row))
           (id (plist-get row :id))
           (earlier (plist-get (plist-get row :report) :earlier)))
      (cond
       ((member id workbench-delivery--week-flows)
        (setq workbench-delivery--week-flows (remove id workbench-delivery--week-flows))
        (when (member (cdr-safe workbench-delivery--target) (workbench-delivery--keys earlier))
          (workbench-delivery--select id)
          (cl-pushnew id workbench-delivery--open-flows :test #'equal))
        (workbench-delivery-render))
       (earlier
        (push id workbench-delivery--week-flows)
        (workbench-delivery--select (cons id (plist-get (car earlier) :key)))
        (workbench-delivery-render))
       (t (message "No other verified completions in the past 7 days"))))))

(defun workbench-delivery-report ()
  "Expand every ticket group or fold the entire report. Else move up."
  (interactive)
  (if (not (eq workbench-delivery--page 'overview)) (workbench-delivery-up)
    (let ((ids (cl-loop for r in (plist-get workbench-delivery--model :rows)
                        collect (plist-get r :id))))
      (if (seq-difference ids workbench-delivery--open-flows #'equal)
          (progn
            (setq workbench-delivery--open-flows ids)
            (workbench-delivery-render))
        (workbench-delivery--fold-dashboard)))))

(defun workbench-delivery-assignments ()
  "Toggle the selected workflow's Jira assignment tree."
  (interactive)
  (if (eq workbench-delivery--page 'overview)
      (progn (setq workbench-delivery--expanded (not workbench-delivery--expanded))
             (workbench-delivery-render))
    (workbench-delivery-people)))

(defun workbench-delivery-expand ()
  "Expand tickets, cycle through related Jira keys or move through a list."
  (interactive)
  (pcase workbench-delivery--page
    ('overview (workbench-delivery--toggle-row workbench-delivery--selected))
    ('source
     (let ((start (if (get-text-property (point) 'delivery-link)
                      (next-single-property-change (point) 'delivery-link nil (point-max))
                    (point))))
       (goto-char (or (text-property-not-all start (point-max) 'delivery-link nil)
                      (text-property-not-all (point-min) (point-max) 'delivery-link nil)
                      (user-error "No linked issues returned")))))
    (_ (workbench-delivery-down))))

(defun workbench-delivery-tree (&optional auto)
  "Cycle rows, cards and tree. With prefix AUTO resume automatic layout."
  (interactive "P")
  (setq workbench-delivery--open-flows nil workbench-delivery--week-flows nil
        workbench-delivery--ticket-offsets nil
        workbench-delivery--expanded nil
        workbench-delivery--layout-mode
        (cond (auto 'auto)
              (t (pcase workbench-delivery--layout-mode ('rows 'cards) ('cards 'tree) (_ 'rows)))))
  (workbench-delivery-overview))

(defun workbench-delivery-left ()
  "Go up a level or fold a workflow."
  (interactive)
  (cond ((workbench-delivery--inside-p) (workbench-delivery--up-level))
        ((and (eq workbench-delivery--page 'overview)
              (member workbench-delivery--selected workbench-delivery--open-flows))
         (workbench-delivery-expand))
        ((and (eq workbench-delivery--page 'overview) workbench-delivery--expanded)
         (workbench-delivery-assignments))
        ((not (eq workbench-delivery--page 'overview)) (workbench-delivery-back))))

(defun workbench-delivery-right ()
  "Enter the inline ticket list or open the selected ticket's evidence."
  (interactive)
  (workbench-delivery-enter))

(defun workbench-delivery-enter ()
  "Inspect the selected ticket, confirm a local choice or open a member picker."
  (interactive)
  (pcase workbench-delivery--page
    ('overview
     (cond ((not (workbench-delivery--row)) (workbench-delivery-create))
           ((workbench-delivery--inside-p)
            (workbench-delivery--open-detail (cdr workbench-delivery--target)))
           (t (workbench-delivery-workflow))))
    ((or 'people 'directory) (workbench-delivery-move))
    ('allocate (workbench-delivery--confirm-allocation))
    ((or 'source 'detail 'board) (workbench-delivery-inspect))
    (_ (when-let* ((key (workbench-delivery--key)))
         (workbench-delivery--open-detail key)))))

(defun workbench-delivery--jump (field)
  "Jump to FIELD in the active ticket, selecting it first if necessary."
  (unless (or (eq workbench-delivery--page 'detail)
              (and (eq workbench-delivery--page 'source) (memq field '(description comments))))
    (if-let* ((key (workbench-delivery--key)))
        (workbench-delivery--open-detail key)
      (user-error "Select a ticket first")))
  (when-let* ((pos (text-property-any (point-min) (point-max) 'delivery-section field)))
    (goto-char pos)
    (when (eq (window-buffer) (current-buffer)) (recenter 2))))

(defun workbench-delivery-comments () "Inspect actual comments." (interactive)
  (workbench-delivery--jump 'comments))
(defun workbench-delivery-value () "Inspect recorded value." (interactive)
  (workbench-delivery--jump 'value))
(defun workbench-delivery-inspect ()
  "Read the selected Jira issue and comments in Emacs, without opening a URL."
  (interactive)
  (let* ((features (and (eq workbench-delivery--page 'overview) (not (workbench-delivery--inside-p))
                        (plist-get (workbench-delivery--row) :feature-objects)))
         (key (if (cdr features)
                  (workbench-delivery--choose
                   "Inspect Feature: "
                   (mapcar (lambda (f)
                             (cons (concat (plist-get f :key) "   " (plist-get f :summary))
                                   (plist-get f :key))) features))
                (or (get-text-property (point) 'delivery-link) (workbench-delivery--key)))))
    (unless key (user-error "Select a ticket first"))
    (workbench-delivery--goto 'source nil key (workbench-delivery--owner key))))

(defun workbench-delivery-source ()
  "Jump to the original description and mapped fields."
  (interactive)
  (unless (eq workbench-delivery--page 'source) (workbench-delivery-inspect))
  (workbench-delivery--jump 'description))

(defun workbench-delivery-refresh ()
  "Retry the current Jira read, or refresh the shared dashboard."
  (interactive)
  (pcase workbench-delivery--page
    ('directory (workbench-delivery--people-page 0))
    ('source (workbench-delivery--request-detail t) (workbench-delivery-render))
    (_ (workbench-cc-refresh))))

(defun workbench-delivery-previous-people ()
  "Browse the previous range of Jira accounts." (interactive)
  (workbench-delivery--people-page -1))
(defun workbench-delivery-next-people ()
  "Browse the next range of Jira accounts." (interactive)
  (workbench-delivery--people-page 1))
(defun workbench-delivery-stories () "Expand the linked Feature." (interactive)
  (workbench-delivery--current-flow) (workbench-delivery--goto 'stories))
(defun workbench-delivery-yesterday () "Inspect the previous day's resolutions." (interactive)
  (workbench-delivery--goto 'yesterday))
(defun workbench-delivery-tasks ()
  "Inspect open Jira Tasks across the selected workflow."
  (interactive)
  (workbench-delivery--current-flow)
  (workbench-delivery--goto 'tasks))

(defun workbench-delivery-signals () "Show commitments, outside WIP and completions." (interactive)
  (workbench-delivery--goto 'signals))
(defun workbench-delivery-ready () "Show the team's Next queue." (interactive)
  (workbench-delivery--goto 'ready))
(defun workbench-delivery-backlog () "Show the separate team backlog." (interactive)
  (workbench-delivery--goto 'backlog))
(defun workbench-delivery-board () "Switch to the conventional reference board." (interactive)
  (workbench-delivery--goto 'board))
(defun workbench-delivery-help () "Show a short keyboard reference." (interactive)
  (workbench-delivery--goto 'help))

(defun workbench-delivery--zoom (step)
  "Adjust Canvas size by STEP presets, or text size in a native page."
  (if workbench-delivery--canvas
      (let* ((levels workbench-cc-canvas--zoom-levels)
             (current (plist-get workbench-delivery--canvas :zoom))
             (index (seq-position levels current)))
        (setq workbench-delivery--zoom
              (unless (zerop step) (nth (max 0 (min (1- (length levels)) (+ index step))) levels)))
        (workbench-delivery-render)
        (let ((shown (plist-get workbench-delivery--canvas :zoom)))
          (when shown
            (message "Workflow cards  %d%%%s" shown
                     (cond ((null workbench-delivery--zoom) "  ·  Auto fit")
                           ((< shown workbench-delivery--zoom) "  ·  Window limit")
                           (t ""))))))
    (if (zerop step) (text-scale-set 0) (text-scale-increase step))))

(defun workbench-delivery-zoom-in () "Increase card or text size." (interactive)
  (workbench-delivery--zoom 1))
(defun workbench-delivery-zoom-out () "Decrease card or text size." (interactive)
  (workbench-delivery--zoom -1))
(defun workbench-delivery-fit () "Restore automatic sizing." (interactive)
  (workbench-delivery--zoom 0))

(defun workbench-delivery-pinch (event)
  "Handle trackpad EVENT at a bounded size."
  (interactive "e")
  (pcase-let* ((`(,_ ,pos ,dx ,dy ,ratio ,angle) event)
               (window (posn-window pos)))
    (when (window-live-p window)
      (with-selected-window window
        (when-let* ((current (plist-get workbench-delivery--canvas :zoom)))
          (when (or (null workbench-cc-canvas--pinch-start)
                    (and (zerop dx) (zerop dy) (zerop angle)))
            (setq workbench-cc-canvas--pinch-start current))
          (let ((zoom (workbench-cc-canvas--nearest-zoom (* ratio workbench-cc-canvas--pinch-start))))
            (unless (= current zoom)
              (setq workbench-delivery--zoom zoom)
              (workbench-delivery-render))))))))

(defun workbench-delivery--report-targets ()
  "List the folded headers and the visible branches in report order."
  (cl-loop for row in (plist-get workbench-delivery--model :rows)
           for id = (plist-get row :id)
           collect id
           when (workbench-delivery--open-p row)
           append (mapcar (lambda (story) (cons id (plist-get story :key)))
                          (workbench-delivery--visible-tickets row))))

(defun workbench-delivery--scroll-report (step)
  "Scroll STEP rows through the open report without wrapping at the ends."
  (let* ((targets (workbench-delivery--report-targets))
         (current (workbench-delivery--selection))
         (pos (or (cl-position current targets :test #'equal) 0))
         (next (nth (max 0 (min (1- (length targets)) (+ pos step))) targets)))
    (when (and next (not (equal current next)))
      (workbench-delivery--select next)
      (unless (and (consp next) (equal (car-safe current) (car next))
                   (workbench-delivery--repaint-ticket))
        (workbench-delivery-render)))))

(defun workbench-delivery--scroll-page (direction)
  "Move through one screen in DIRECTION in the report or the native buffer."
  (cond
   ((eq (plist-get workbench-delivery--canvas :mode) 'rows)
    (let ((n (cl-loop for (_ . table) in (plist-get workbench-delivery--canvas :tables)
                      sum (1+ (plist-get table :count)))))
      (workbench-delivery--scroll-report (* direction (max 1 (1- n))))))
   (workbench-delivery--canvas (workbench-delivery--move direction))
   ((> direction 0) (scroll-up-command))
   (t (scroll-down-command))))

(defun workbench-delivery-page-down ()
  "Scroll the report or native text down a page."
  (interactive)
  (workbench-delivery--scroll-page 1))

(defun workbench-delivery-page-up ()
  "Scroll the report or native text up a page."
  (interactive)
  (workbench-delivery--scroll-page -1))

(defun workbench-delivery-wheel (event)
  "Scroll the current Canvas level with EVENT. Keep native scrolling in text."
  (interactive "e")
  (let ((window (posn-window (event-start event))))
    (when (window-live-p window)
      (with-selected-window window
        (let ((step (if (memq (event-basic-type event) '(wheel-up mouse-4)) -1 1)))
          (cond ((not workbench-delivery--canvas) (mwheel-scroll event))
                ((eq (plist-get workbench-delivery--canvas :mode) 'rows)
                 (workbench-delivery--scroll-report step))
                (t (workbench-delivery--move step))))))))

(defun workbench-delivery-click (event)
  "Select a text row or activate a Canvas target at mouse EVENT."
  (interactive "e")
  (let* ((pos (event-start event))
         (point (posn-point pos))
         (window (posn-window pos)))
    (when (window-live-p window) (select-window window))
    (let* ((xy (posn-object-x-y pos))
           (zoom (and (integerp point) (get-text-property point 'workbench-cc-zoom-step)))
           (hit (and xy (seq-find (lambda (pair)
                                    (workbench-cc-canvas--inside-p (cdr pair) (car xy) (cdr xy)))
                                  (plist-get workbench-delivery--canvas :hits))))
           (id (and (integerp point) (get-text-property point 'delivery-row))))
      (cond (zoom (workbench-delivery--zoom zoom))
            ((and (integerp point) (get-text-property point 'delivery-link))
             (goto-char point)
             (workbench-delivery-inspect))
            ((eq (car-safe (car hit)) 'fold)
             (workbench-delivery--toggle-row (cdar hit)))
            ((eq (car-safe (car hit)) 'tasks)
             (workbench-delivery--goto 'tasks nil nil (cdar hit)))
            ((functionp (car hit)) (call-interactively (car hit)))
            ((car hit)
             (if (equal (car hit) (workbench-delivery--selection)) (workbench-delivery-enter)
               (workbench-delivery--select (car hit)) (workbench-delivery-render)))
            (id (workbench-delivery--select id) (workbench-delivery--highlight))
            (t (mouse-set-point event))))))

(defun workbench-delivery--bindings (bind)
  "Apply the same BIND table to local and Evil maps."
  (cl-flet ((keys (command &rest bindings)
              (dolist (key bindings) (funcall bind (if (stringp key) (kbd key) key) command))))
    (keys #'workbench-delivery-up "k" "<up>")
    (keys #'workbench-delivery-report "<backtab>" "<S-tab>")
    (keys #'workbench-delivery-assignments "P")
    (keys #'workbench-delivery-down "j" "<down>")
    (keys #'workbench-delivery-page-down "<next>")
    (keys #'workbench-delivery-page-up "<prior>")
    (keys #'workbench-delivery-left "h" "<left>")
    (keys #'workbench-delivery-right "l" "<right>")
    (keys #'workbench-delivery-expand "TAB" "<tab>")
    (keys #'workbench-delivery-toggle-week "H")
    (keys #'workbench-delivery-enter "RET" "<return>")
    (keys #'workbench-delivery-inspect "i" "I")
    (keys #'workbench/feature-links "C-c e")
    (keys #'workbench-delivery-tree "e")
    (keys #'workbench-delivery-back "q")
    (keys #'workbench-delivery-overview "o")
    (keys #'workbench-delivery-workflow "O")
    (keys #'workbench-delivery-board "b")
    (keys #'workbench-delivery-ready "N")
    (keys #'workbench-delivery-backlog "u")
    (keys #'workbench-delivery-stories "f" [remap evil-snipe-f])
    (keys #'workbench-delivery-yesterday "y")
    (keys #'workbench-delivery-signals "t" [remap evil-snipe-t])
    (keys #'workbench-delivery-tasks "T" [remap evil-snipe-T])
    (keys #'workbench-delivery-people "p")
    (keys #'workbench-delivery-move "m")
    (keys #'workbench-delivery-support "s" [remap evil-snipe-s])
    (keys #'workbench-delivery-lead "L")
    (keys #'workbench-delivery-next "n")
    (keys #'workbench-delivery-start "S" [remap evil-snipe-S])
    (keys #'workbench-delivery-add "a")
    (keys #'workbench-delivery-add-account "A")
    (keys #'workbench-delivery-forget "D")
    (keys #'workbench-delivery-organise "w")
    (keys #'workbench-delivery-create "W")
    (keys #'workbench-delivery-feature "F" [remap evil-snipe-F])
    (keys #'workbench-delivery-find "/" "C-s")
    (keys #'workbench-delivery-comments "c")
    (keys #'workbench-delivery-more-comments "M")
    (keys #'workbench-delivery-value "v")
    (keys #'workbench-delivery-source "d")
    (keys #'workbench-delivery-open-jira "J")
    (keys #'workbench-cc-redraw "r")
    (keys #'workbench-delivery-refresh "R")
    (keys #'workbench-delivery-zoom-out "-" "s--" "C--" "C-x C--")
    (keys #'workbench-delivery-zoom-in "+" "=" "s-+" "s-=" "C-+" "C-=" "C-x C-+" "C-x C-=")
    (keys #'workbench-delivery-fit "0" "s-0" "C-0" "C-x C-0")
    (keys #'workbench-delivery-pinch [pinch])
    (keys #'workbench-delivery-click [mouse-1])
    (keys #'workbench-delivery-wheel [wheel-up] [wheel-down] [mouse-4] [mouse-5])
    (keys #'workbench-delivery-help "?")))

(defvar workbench-delivery-mode-map
  (let ((map (make-sparse-keymap)))
    (workbench-delivery--bindings (lambda (k binding) (define-key map k binding)))
    map))

(defvar workbench-delivery-board-map
  (let ((map (make-sparse-keymap)))
    (set-keymap-parent map workbench-cc-mode-map)
    (define-key map (kbd "RET") #'workbench-delivery-inspect)
    (define-key map [return] #'workbench-delivery-inspect)
    (define-key map "J" #'workbench-delivery-open-jira)
    (dolist (k '("q" "o" "b")) (define-key map k #'workbench-delivery-overview))
    map))

(defvar workbench-delivery-directory-map
  (let ((map (make-sparse-keymap)))
    (set-keymap-parent map workbench-delivery-mode-map)
    (define-key map "C" #'workbench-delivery-connect)
    (define-key map "[" #'workbench-delivery-previous-people)
    (define-key map "]" #'workbench-delivery-next-people)
    map))

(after! evil
  (workbench-delivery--bindings
   (lambda (key binding) (evil-define-key 'normal workbench-delivery-mode-map key binding)))
  (evil-define-key 'normal workbench-delivery-board-map
    (kbd "RET") #'workbench-delivery-inspect [return] #'workbench-delivery-inspect
    "J" #'workbench-delivery-open-jira
    "o" #'workbench-delivery-overview "q" #'workbench-delivery-overview
    "b" #'workbench-delivery-overview)
  (evil-define-key 'normal workbench-delivery-directory-map
    "C" #'workbench-delivery-connect
    "[" #'workbench-delivery-previous-people "]" #'workbench-delivery-next-people))

(provide 'workbench-delivery)
;;; delivery.el ends here
