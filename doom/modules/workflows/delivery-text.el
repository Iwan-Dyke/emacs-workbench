;;; workflows/delivery-text.el --- Native overview, details and page dispatch -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'workbench-delivery-facts
         (expand-file-name "delivery-facts" (file-name-directory (macroexp-file-name))))
(require 'workbench-delivery-labels
         (expand-file-name "delivery-labels" (file-name-directory (macroexp-file-name))))
(require 'workbench-delivery-selection
         (expand-file-name "delivery-selection" (file-name-directory (macroexp-file-name))))
(require 'workbench-delivery-text-core
         (expand-file-name "delivery-text-core" (file-name-directory (macroexp-file-name))))
(require 'workbench-delivery-people-view
         (expand-file-name "delivery-people-view" (file-name-directory (macroexp-file-name))))
(require 'workbench-delivery-lists
         (expand-file-name "delivery-lists" (file-name-directory (macroexp-file-name))))
(require 'workbench-delivery-ticket
         (expand-file-name "delivery-ticket" (file-name-directory (macroexp-file-name))))
(defvar workbench-cc--data)
(defvar workbench-delivery--model)
(defvar workbench-delivery--plan-error)
(declare-function workbench-view-text-only-p "../tools/display")
(declare-function workbench-cc--prepare-text "command-centre-surface")
(declare-function workbench-delivery--progress "delivery-stories")
(declare-function workbench-delivery--task-alert "delivery-tasks")
(declare-function workbench-delivery--task-summary "delivery-tasks")

(defvar-local workbench-delivery--highlight nil)
(defvar-local workbench-delivery--caret nil)
(defun workbench-delivery--clear-highlight ()
  "Remove row overlays before changing pages or switching to Canvas."
  (dolist (overlay (list workbench-delivery--highlight workbench-delivery--caret))
    (when (overlayp overlay) (delete-overlay overlay))))

(defun workbench-delivery--highlight ()
  "Keep the focus band, point and logical selection on the same record."
  (workbench-delivery--clear-highlight)
  (when-let* ((pos (cdr (assoc (workbench-delivery--selection) workbench-delivery--positions))))
    (goto-char pos)
    (let ((end (or (next-single-property-change pos 'delivery-row) (point-max))))
      (setq workbench-delivery--highlight (make-overlay pos end)
            workbench-delivery--caret (make-overlay pos (1+ pos)))
      (overlay-put workbench-delivery--highlight 'face 'workbench-delivery-focus)
      (overlay-put workbench-delivery--caret 'display
                   (workbench-delivery--ink "›" 'font-lock-keyword-face)))))

(defun workbench-delivery--task-line (row)
  "Expose the same concise Task warning in both text trees for ROW."
  (when-let* ((alert (workbench-delivery--task-alert row)))
    (let ((band (plist-get (plist-get (car (plist-get row :tasks)) :pace) :band)))
      (insert "     " (workbench-delivery--ink
                       (concat "T   " (if (< workbench-delivery--text-width 72)
                                           (workbench-delivery--task-summary row)
                                         alert))
                       (cond ((eq band 'violation) 'error)
                             ((or (not (plist-get row :tasks-known))
                                  (plist-get row :task-excess) (memq band '(unknown past-target))) 'warning)
                             (t 'shadow)))
              "\n"))))

(defun workbench-delivery--tree-tickets (row open)
  "Insert the same selectable tickets as Canvas when ROW is OPEN."
  (let ((items (and open (workbench-delivery--visible-tickets row)))
        (compact (< workbench-delivery--text-width 72)))
    (workbench-delivery--task-line row)
    (when-let* ((alert (workbench-delivery--type-alert row)))
      (insert "     " (workbench-delivery--ink alert 'error) "\n"))
    (when (and open (not items))
      (insert "     " (workbench-delivery--muted (workbench-delivery--empty-report row)) "\n"))
    (when-let* ((items) (hint (workbench-delivery--week-hint row)))
      (insert "     " (workbench-delivery--ink hint 'font-lock-keyword-face) "\n"))
    (dolist (ticket items)
      (let* ((key (plist-get ticket :key))
             (marker (workbench-delivery--marker ticket t))
             (violation (plist-get ticket :type-violation))
             (stale (workbench-delivery--stale-p ticket))
             (owner (plist-get ticket :assignee))
             (stage (workbench-delivery--ticket-stage ticket row))
             (summary (or (plist-get ticket :summary) "Summary unavailable"))
             (pace (workbench-delivery--ticket-age ticket))
             (state (plist-get ticket :state))
             (hint (cond (violation (workbench-delivery--ink "Type violation" 'error))
                         ((plist-get ticket :completed-label)
                          (workbench-delivery--ink (plist-get ticket :completed-label) 'success))
                         (pace (string-trim pace))
                         ((and (eq state 'next) (not (plist-get ticket :local)))
                          (workbench-delivery--ink (workbench-delivery--readiness ticket)
                                                   (if (plist-get ticket :prepared) 'success 'shadow)))))
             (comment (workbench-delivery--muted (workbench-delivery--last-comment ticket)))
             (update (workbench-delivery--ink
                      (concat (if stale "Stale · " "Updated ")
                              (workbench-delivery--age-label (plist-get ticket :updated)))
                      (if stale 'warning 'shadow)))
             (head (concat "  └  " (workbench-delivery--ink key 'font-lock-constant-face)
                           "  " (or (plist-get ticket :type) "Type unknown") "  " stage))
             (indent "\n        ")
             (note (when (plist-get ticket :also-assigned)
                     (workbench-delivery--muted "Also assigned"))))
        (cl-labels ((join (a b gap)
                      (if (not b) a
                        (concat a (if (> (+ 9 (string-width a) (string-width gap) (string-width b))
                                         workbench-delivery--text-width)
                                      indent gap) b))))
          (workbench-delivery--line
           (cons (plist-get row :id) key) (join head hint "   ")
           (if (or compact (string-empty-p marker) (not (eq state 'active))) ""
             (workbench-delivery--ink (concat "   " marker) 'warning))
           (if compact indent "    ") (if note (join note summary "  ·  ") summary)
           (cond ((not owner) "")
                 ((not compact) (workbench-delivery--muted (concat "    " owner)))
                 ((and (not note) (<= (+ 13 (string-width summary) (string-width owner))
                                      workbench-delivery--text-width))
                  (workbench-delivery--muted (concat "  ·  " owner)))
                 (t ""))
           indent (join comment update "  ·  ")))))))

(defun workbench-delivery--overview-keys ()
  "Describe the navigation level without relying on colour or indentation."
  (if (consp workbench-delivery--target)
      '("j/k" "move" "h/q" "back" "i" "ticket" "RET" "evidence" "SPC ?" "actions")
    '("j/k" "workflows" "Tab" "toggle" "S-Tab" "all" "l/RET" "tickets" "i" "Feature"
      "T" "Tasks" "SPC ?" "actions")))

(defun workbench-delivery--next-text (row)
  "Highlight an uncertain queue or displaced nomination in ROW."
  (workbench-delivery--ink (workbench-delivery--next-preview row)
                           (when (or (not (plist-get row :queue-known)) (plist-get row :previous-choice))
                             'warning)))

(defun workbench-delivery--tree-row (row)
  "Insert ROW and its expandable children."
  (let* ((id (plist-get row :id)) (flow (plist-get row :flow))
         (selected (equal workbench-delivery--selected id))
         (open (workbench-delivery--open-p row))
         (feature (plist-get row :feature))
         (focus (plist-get row :focus))
         (marker (workbench-delivery--marker focus t))
         (over (> (plist-get row :wip) (plist-get flow :limit))))
    (insert "\n")
    (workbench-delivery--line
     id (if open "▾  " "▸  ") (workbench-delivery--ink (plist-get flow :name) 'bold)
     (workbench-delivery--ink (format "     %s     " (workbench-delivery--wip-label row))
                              (if over 'warning 'shadow))
     (workbench-delivery--ink (workbench-delivery--row-label row)
                              (cond ((workbench-delivery--allocation-warning row) 'warning)
                                    ((eq (plist-get row :state) 'done) 'success)
                                    ((eq (plist-get row :state) 'unknown) 'warning)
                                    (t 'font-lock-keyword-face)))
     "     " (workbench-delivery--people-label row))
    (cond
     ((plist-get feature :multiple)
      (insert "     " (workbench-delivery--ink
                       (format "%d Features in this workflow  ·  exception   %s"
                               (length (plist-get feature :keys))
                               (string-join (plist-get feature :keys) ", "))
                       'warning) "\n"))
     (feature
      (insert "     " (workbench-delivery--ink (plist-get feature :key) 'font-lock-constant-face)
              "  " (or (plist-get feature :summary) "Feature unavailable")
              (or (workbench-delivery--ticket-age feature) "")
              "   " (workbench-delivery--muted (workbench-delivery--progress feature)) "\n")))
    (insert "     " (workbench-delivery--muted "Yesterday   ")
            (workbench-delivery--delivery-day row) "\n"
            "     " (workbench-delivery--muted (if (and focus (eq (plist-get row :state) 'done))
                                                   "Finished    " "Now         "))
            (workbench-delivery--ink (workbench-delivery--outcome row) 'bold)
            (or (workbench-delivery--ticket-age focus) "")
            (if (string-empty-p marker) "" (workbench-delivery--ink (concat "   " marker) 'warning))
            "\n")
    (when focus
      (insert "                 "
              (workbench-delivery--ink
               (format "%s   ·   Updated %s   ·   %s" (plist-get focus :key)
                       (workbench-delivery--age-label (plist-get focus :updated))
                       (workbench-delivery--comment-summary focus))
               (if (or (workbench-delivery--stale-p focus)
                       (memq (plist-get focus :comment-state) '(nil unavailable partial)))
                   'warning 'shadow)) "\n"))
    (insert "     " (workbench-delivery--muted "Next        ") (workbench-delivery--next-text row)
            (workbench-delivery--muted (format "    (%s queued)"
                                                (workbench-delivery--queue-count row))) "\n")
    (when-let* ((selected) (workbench-delivery--expanded)
                (summary (workbench-delivery--assigned-summary row)))
      (insert "     " (workbench-delivery--muted "Assigned    ") summary "\n"))
    (when-let* ((selected) (workbench-delivery--expanded)
                (summary (workbench-delivery--delivery-summary row)))
      (insert "     " (workbench-delivery--muted "Resolved    ") summary "\n"))
    (when-let* ((reason (plist-get flow :exception)))
      (insert (workbench-delivery--ink (concat "     WIP exception    " reason "\n") 'warning)))
    (insert "     " (workbench-delivery--ink (workbench-delivery--story-total row)
                                             (if (plist-get row :story-excess) 'warning 'shadow))
            "\n")
    (workbench-delivery--tree-tickets row open)
    (when (and selected workbench-delivery--expanded)
      (insert "     " (workbench-delivery--muted "Value       ") (workbench-delivery--value focus) "\n")
      (dolist (person (plist-get row :assigned))
        (insert "       " (workbench-delivery--ink (plist-get person :name) 'bold)
                (workbench-delivery--muted (concat "    " (workbench-delivery--person-context person)))
                "\n")
        (dolist (story (plist-get person :stories))
          (insert "         " (plist-get story :key) "   " (or (plist-get story :summary) "")
                  (if-let* ((note (plist-get story :note)))
                      (workbench-delivery--ink (concat "   " note) 'warning)
                    "") "\n"))))))

(defun workbench-delivery--compact-row (row)
  "Keep ROW and its selected branch readable in a narrow split."
  (let* ((flow (plist-get row :flow)) (feature (plist-get row :feature))
         (state (plist-get row :state)) (id (plist-get row :id))
         (open (workbench-delivery--open-p row))
         (today (plist-get row :focus))
         (room (max 6 (- workbench-delivery--text-width 6)))
         (over (or (eq state 'unknown) (> (plist-get row :wip) (plist-get flow :limit))))
         (marker (workbench-delivery--marker today t)))
    (cl-flet ((short (s) (truncate-string-to-width
                          (replace-regexp-in-string "[\t\n\r]+" " " s) room nil nil "…")))
      (workbench-delivery--line
       id (workbench-delivery--ink (short (format "%s %s    WIP %s" (if open "▾" "▸")
                                                  (plist-get flow :name) (workbench-delivery--row-wip row)))
                                   (if over 'warning 'bold)))
      (insert "     " (short (workbench-delivery--people-label row)) "\n")
      (if feature
          (insert "     " (workbench-delivery--ink
                           (short (concat (plist-get feature :key) "  "
                                          (or (plist-get feature :summary) "Feature unavailable")))
                           'font-lock-constant-face)
                  "\n     " (workbench-delivery--ink
                             (workbench-delivery--story-total row)
                             (if (or over (plist-get row :story-excess)) 'warning 'shadow))
                  (or (workbench-delivery--ticket-age feature) "") "\n")
        (insert "     " (short (workbench-delivery--outcome row))
                (or (workbench-delivery--ticket-age (plist-get row :focus)) "") "\n"))
      (when-let* ((warning (workbench-delivery--allocation-warning row)))
        (insert "     " (workbench-delivery--ink (short warning) 'warning) "\n"))
      (when (and feature today (not (eq (plist-get today :state) 'done)))
        (insert "     " (short (concat (plist-get today :key) "  " (plist-get today :summary)))
                "\n     " (or (workbench-delivery--ticket-age today) "")
                "   " (workbench-delivery--muted (workbench-delivery--last-comment today)) "\n"))
      (when (not (string-empty-p marker))
        (insert "     " (workbench-delivery--ink marker 'warning) "\n"))
      (when-let* ((reason (plist-get flow :exception)))
        (insert "     " (workbench-delivery--ink (concat "WIP exception   " reason) 'warning) "\n"))
      (when (and open feature)
        (insert "     " (short (concat "Stories   " (workbench-delivery--progress feature))) "\n"))
      (insert "     " (short (concat (workbench-delivery--muted "Yesterday  ")
                                       (workbench-delivery--delivery-day row))) "\n"
              "     " (short (concat (workbench-delivery--muted
                                         (format "Next %-3s   " (workbench-delivery--queue-count row)))
                                       (workbench-delivery--next-text row))) "\n")
      (when-let* ((workbench-delivery--expanded) ((equal workbench-delivery--selected id))
                  (summary (workbench-delivery--assigned-summary row)))
        (insert "     " (workbench-delivery--muted "Assigned   ") summary "\n"))
      (workbench-delivery--tree-tickets row open))))

(defun workbench-delivery--violation-text (model &optional tasks)
  "Highlight a verified nonzero count of Story or TASKS breaches in MODEL."
  (let ((count (workbench-delivery--violation-count model tasks)))
    (cond ((plist-get model (if tasks :task-violations :violations))
           (workbench-delivery--ink count 'error))
          ((equal count "—") (workbench-delivery--ink count 'warning))
          (t count))))

(defun workbench-delivery--compact-tree (model rows)
  "Insert a compact dashboard of MODEL with open report ROWS."
  (insert (workbench-delivery--ink (plist-get model :name) 'bold) "\n"
          (workbench-delivery--ink (plist-get model :freshness)
                                   (if (plist-get model :partial) 'warning 'shadow)) "\n")
  (if workbench-delivery--plan-error
      (insert (workbench-delivery--ink "Plan unavailable. M-x workbench-delivery-recover\n" 'warning))
    (insert (format "WIP %s/%s   %s outside   %s due in 7d\nStories >2d   %s     Tasks >1d   %s\n"
                    (if (plist-get model :uncertain) "?" (plist-get model :wip))
                    (plist-get model :team-limit) (workbench-delivery--count-label model :wip)
                    (workbench-delivery--count-label model :due)
                    (workbench-delivery--violation-text model)
                    (workbench-delivery--violation-text model t)))
    (workbench-delivery--keys-label (workbench-delivery--overview-keys))
    (if rows
        (dolist (row rows)
          (insert "\n")
          (workbench-delivery--compact-row row))
      (insert "\nW   Create a workflow\nF   Link a Feature\np   People\n"))))

(defun workbench-delivery--tree-text ()
  "Render the full native overview in a terminal or a narrow pane."
  (let* ((model workbench-delivery--model) (rows (plist-get model :rows)))
    (workbench-delivery--start-text
     "OVERVIEW" (plist-get model :name)
     (append (workbench-delivery--overview-keys)
             '("p" "people" "n" "next" "f" "feature" "b" "board")))
    (when (> (or (plist-get model :feature-exceptions) 0) 0)
      (insert "\n" (workbench-delivery--ink
                    (format "%d workflow%s with more than one Feature  ·  exception"
                            (plist-get model :feature-exceptions)
                            (if (= 1 (plist-get model :feature-exceptions)) "" "s"))
                    'warning)))
    (insert "\n" (format "%s/%d active    WIP %s/%s    %s outside    %s due next 7d    %s done past 7d\n"
                          (if (plist-get model :uncertain) "?" (plist-get model :active))
                          (length rows) (if (plist-get model :uncertain) "?" (plist-get model :wip))
                          (plist-get model :team-limit) (workbench-delivery--count-label model :wip)
                          (workbench-delivery--count-label model :due) (workbench-delivery--count-label model :recent)))
    (insert (format "Violations     %s Stories over 2d     %s Tasks open over 1d    ·    Weekdays only\n"
                    (workbench-delivery--violation-text model)
                    (workbench-delivery--violation-text model t)))
    (if rows (mapc #'workbench-delivery--tree-row rows)
      (unless workbench-delivery--plan-error
        (insert "\n   W   Create your first workflow\n   F   Link its Jira Feature\n"
                "   p   Add collaborators and choose a lead\n")))
    (insert "\n")
    (workbench-delivery--keys-label '("w" "workflows" "u" "backlog" "t" "team signals"
                                      "y" "yesterday" "R" "refresh" "e" "cards / tree"))))

(defun workbench-delivery--detail-text (row)
  "Insert the current ticket, evidence and source controls for ROW."
  (let* ((key workbench-delivery--ticket)
         (issue (workbench-delivery--issue workbench-cc--data key))
         (evidence (plist-get issue :evidence))
         (related (plist-get issue :related))
         (flow (plist-get row :flow))
         (context (or (not key)
                      (and row (equal (plist-get row :id)
                                      (workbench-delivery--owner key (plist-get issue :parent))))))
         (failed (and key (equal key workbench-delivery--detail-error))))
    (workbench-delivery--start-text
     (if context (upcase (or (plist-get flow :name) "WORKFLOW")) "ISSUE EVIDENCE")
     (or (plist-get evidence :outcome) (plist-get issue :summary)
         (unless key (or (plist-get flow :outcome) (plist-get flow :intent) "No current ticket")))
     '("i" "full ticket" "v" "value" "c" "comments" "d" "description" "J" "Jira" "f" "feature"))
    (when context
      (insert "\n" (workbench-delivery--ink (workbench-delivery--people-label row) 'bold)
              (workbench-delivery--muted
               (format "      ·      WIP %s" (workbench-delivery--row-wip row))) "\n")
      (when-let* ((feature (plist-get row :feature)))
        (let ((name (concat (plist-get feature :key) "   "
                            (or (plist-get feature :summary) "Unavailable")))
              (progress (workbench-delivery--progress feature)))
          (if (< workbench-delivery--text-width 94)
              (progn
                (workbench-delivery--field "Feature" name)
                (insert (workbench-delivery--muted progress) "\n"))
            (workbench-delivery--field "Feature" (concat name "     ·     " progress)))))
      (when (plist-get row :mismatch)
        (insert (workbench-delivery--ink "Current work belongs to a different Feature. Check F.\n"
                                         'warning)))
      (when (plist-get row :conflict)
        (workbench-delivery--field "Planned elsewhere" (string-join (plist-get row :conflict) ", ")
                                   'warning))
      (workbench-delivery--field "Purpose" (plist-get flow :intent))
      (workbench-delivery--field "WIP exception" (plist-get flow :exception) 'warning)
      (when (cdr (plist-get row :items))
        (workbench-delivery--field "All current keys"
                                   (mapconcat (lambda (i) (plist-get i :key))
                                              (plist-get row :items) "    ·    "))))
    (when key
      (insert "\n" (workbench-delivery--ink key 'font-lock-constant-face) "    "
              (workbench-delivery--ink (or (plist-get issue :summary) "Summary unavailable") 'bold)
              "\n")
      (workbench-delivery--metadata issue failed)
      (workbench-delivery--section "Value and outcome" 'value)
      (workbench-delivery--field "Value" (workbench-delivery--value issue))
      (dolist (item '((:customer . "For") (:outcome . "Outcome") (:acceptance . "Acceptance")
                      (:dependency . "Dependencies") (:decision . "Decision needed")
                      (:helper . "Who can help") (:action . "Next action")))
        (workbench-delivery--field (cdr item) (plist-get evidence (car item))))
      (workbench-delivery--comments-text issue failed)
      (workbench-delivery--related-text related))
    (when context
      (workbench-delivery--section "Workflow plan")
      (workbench-delivery--field "Yesterday" (workbench-delivery--delivery-day row))
      (workbench-delivery--field (if (plist-get row :next) "Agreed next" "First candidate")
                                 (workbench-delivery--next-text row))
      (workbench-delivery--keys-label '("n" "choose next" "S" "start agreed" "p" "people")))
    (insert "\n")))

(defun workbench-delivery--help-text ()
  "Show local Evil actions and mark the only external navigation command."
  (workbench-delivery--start-text "HELP" "Delivery keys" '("R" "refresh" "r" "redraw"))
  (dolist (section '(("Workflow" "j/k" "move" "l/RET" "enter tickets" "h/q" "go up" "i/I" "Feature or ticket"
                      "RET" "ticket evidence" "T" "open Tasks" "Tab" "toggle tickets" "S-Tab" "expand or fold all"
                      "H" "toggle earlier completions in 7 days" "P" "assignments" "e" "layout" "f" "Feature Stories" "y" "yesterday" "t" "team signals")
                     ("Evidence" "C-c e" "Feature code, decisions and tests" "/" "find" "v" "value" "c" "comments" "d" "description" "M" "older comments" "J" "open in Jira")
                     ("Plan" "W" "new workflow" "w" "manage" "F" "link Feature" "a" "link current"
                      "n" "Next, then n to choose" "S" "start agreed")
                     ("People" "p" "people" "a" "add name" "A" "browse Jira" "/" "search Jira names"
                      "m" "move" "s" "support" "L" "lead" "D" "forget" "j k" "choose workflow" "RET" "confirm")
                     ("Team views" "N" "ranked Next" "u" "backlog" "b" "board" "+ − 0" "zoom / fit")))
    (workbench-delivery--section (car section))
    (workbench-delivery--keys-label (cdr section)))
  (insert "\nFeature target 5 working days (3–7). Story target 1 day, violation only over 2.\nTime starts in Jira In Progress. Local planning leaves Jira unchanged.\n"))

(defun workbench-delivery--render-text (window)
  "Redraw a native page, retaining the selection and scroll in WINDOW."
  (let* ((row (workbench-delivery--row))
         (width (window-body-width window))
         (workbench-delivery--text-width width)
         (old-point (point)) (start (window-start window))
         (anchor (get-text-property old-point 'delivery-section))
         (new workbench-delivery--new-page))
    (erase-buffer)
    (setq-local header-line-format nil)
    (workbench-cc--prepare-text (max 0 (min 10 (/ (- width 60) 7))))
    (setq-local cursor-type 'bar
                line-spacing (unless (workbench-view-text-only-p) (if (< width 72) 0.09 0.22)))
    (when (< width 72) (setq-local wrap-prefix "  "))
    (pcase workbench-delivery--page
      ('overview
       (if (or (< width 72) (< (window-body-height window) 22))
           (workbench-delivery--compact-tree workbench-delivery--model
                                              (plist-get workbench-delivery--model :rows))
         (workbench-delivery--tree-text)))
      ('people (workbench-delivery--people-text))
      ('directory (workbench-delivery--directory-text))
      ('allocate (workbench-delivery--allocate-text))
      ('detail (workbench-delivery--detail-text row))
      ('source (workbench-delivery--source-text))
      ('help (workbench-delivery--help-text))
      (_ (workbench-delivery--lists-text row)))
    (setq workbench-delivery--positions (nreverse workbench-delivery--positions))
    (when (and workbench-delivery--positions
               (not (assoc (workbench-delivery--selection) workbench-delivery--positions)))
      ;; A Story can disappear during refresh. Keep its visible parent
      ;; selected rather than moving the next command to another workflow.
      (workbench-delivery--select
       (if (and (eq workbench-delivery--page 'overview)
                (assoc workbench-delivery--selected workbench-delivery--positions))
           workbench-delivery--selected (caar workbench-delivery--positions))))
    (goto-char (cond (new (point-min))
                     ((and anchor (text-property-any (point-min) (point-max) 'delivery-section anchor)))
                     (t (min old-point (point-max)))))
    (workbench-delivery--highlight)
    (when (eq (window-buffer window) (current-buffer))
      (set-window-start window (if new (point-min) (min start (point-max))) t))))

(provide 'workbench-delivery-text)
;;; delivery-text.el ends here
