;;; workflows/delivery-text.el --- Native detail, people and tree views -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(defvar workbench-cc--data)
(defvar workbench-delivery--plan)
(defvar workbench-delivery-story-types)
(defvar workbench-delivery--model)
(defvar workbench-delivery--plan-error)
(defvar workbench-delivery--page)
(defvar workbench-delivery--selected)
(defvar workbench-delivery--target)
(defvar workbench-delivery--ticket)
(defvar workbench-delivery--allocation)
(defvar workbench-delivery--directory)
(defvar workbench-delivery--people-request)
(defvar workbench-delivery--people-page-size)
(defvar workbench-delivery--expanded)
(defvar workbench-delivery--positions)
(defvar workbench-delivery--new-page)
(defvar workbench-delivery--detail-error)
(defvar workbench-delivery--pending)
(defvar workbench-delivery--queues)
(defvar workbench-jira-stale-days)

(declare-function workbench-cc--prepare-text "command-centre-text")
(declare-function workbench-cc-canvas--column-name "command-centre-canvas-model")
(declare-function workbench-delivery--source-text "delivery-ticket")
(declare-function workbench-delivery--metadata "delivery-ticket")
(declare-function workbench-delivery--comments-text "delivery-ticket")
(declare-function workbench-delivery--related-text "delivery-ticket")
(declare-function workbench-delivery--date "delivery-ticket")
(declare-function workbench-delivery--row "delivery-session")
(declare-function workbench-delivery--open-p "delivery-session")
(declare-function workbench-delivery--person "delivery-plan")
(declare-function workbench-delivery--by-id "delivery-plan")
(declare-function workbench-delivery--display-name "delivery-plan")
(declare-function workbench-delivery--person-name "delivery-actions")
(declare-function workbench-delivery--name-only "delivery-people")
(declare-function workbench-delivery--selection "delivery")
(declare-function workbench-delivery--select "delivery")
(declare-function workbench-delivery--age-label "delivery-model")
(declare-function workbench-delivery--stale-p "delivery-model")
(declare-function workbench-delivery--comment-summary "delivery-model")
(declare-function workbench-delivery--value "delivery-model")
(declare-function workbench-delivery--outcome "delivery-model")
(declare-function workbench-delivery--count-label "delivery-model")
(declare-function workbench-delivery--people-label "delivery-model")
(declare-function workbench-delivery--issue "delivery-model")
(declare-function workbench-delivery--row-label "delivery-model")
(declare-function workbench-delivery--row-wip "delivery-model")
(declare-function workbench-delivery--readiness "delivery-model")
(declare-function workbench-delivery--note "delivery-model")
(declare-function workbench-delivery--marker "delivery-model")
(declare-function workbench-delivery--known-p "delivery-model")
(declare-function workbench-delivery--distinct "delivery-model")
(declare-function workbench-delivery--progress "delivery-stories")
(declare-function workbench-delivery--pace-tone "delivery-pace")
(declare-function workbench-delivery--pace-label "delivery-pace")
(declare-function workbench-delivery--last-comment "delivery-model")
(declare-function workbench-delivery--story-total "delivery-model")
(declare-function workbench-delivery--headline "delivery-model")
(declare-function workbench-delivery--task-total "delivery-tasks")
(declare-function workbench-delivery--task-alert "delivery-tasks")
(declare-function workbench-delivery--task-summary "delivery-tasks")
(declare-function workbench-delivery--violation-count "delivery-model")
(declare-function workbench-delivery--wip-label "delivery-model")
(declare-function workbench-delivery--assigned-summary "delivery-model")
(declare-function workbench-delivery--delivery-summary "delivery-model")
(declare-function workbench-delivery--person-context "delivery-model")
(declare-function workbench-delivery--ticket-stage "delivery-report")
(declare-function workbench-delivery--type-alert "delivery-report")
(declare-function workbench-delivery--empty-report "delivery-report")
(declare-function workbench-delivery--visible-tickets "delivery-report")
(declare-function workbench-delivery--week-hint "delivery-report")
(declare-function workbench-delivery--rows "delivery-data")
(declare-function workbench-delivery--time "delivery-evidence")

(defface workbench-delivery-title
  '((t (:inherit default :weight bold :height 1.5)))
  "Native page title." :group 'workbench)
(defface workbench-delivery-heading
  '((t (:inherit font-lock-keyword-face :weight bold :height 1.05)))
  "Native section title." :group 'workbench)
(defface workbench-delivery-focus
  '((t (:inherit hl-line :extend t)))
  "Focus band on keyboard-selectable rows." :group 'workbench)
(defvar-local workbench-delivery--highlight nil)
(defvar-local workbench-delivery--caret nil)
(defvar workbench-delivery--text-width 90)

(defun workbench-delivery--ink (value &optional face)
  "Return VALUE with theme FACE."
  (propertize (format "%s" (or value "Unknown")) 'face (or face 'default)))

(defun workbench-delivery--muted (value)
  "Format secondary VALUE."
  (workbench-delivery--ink value 'shadow))

(defun workbench-delivery--keys-label (items)
  "Keep each key and label in ITEMS together, even in a small split."
  (let ((space (if (< workbench-delivery--text-width 82) "  " "    "))
        (width (- workbench-delivery--text-width (length line-prefix) 1)))
    (cl-loop for (key label) on items by #'cddr do
             (let ((hint (concat (workbench-delivery--ink key 'font-lock-keyword-face)
                                 " " (workbench-delivery--muted label))))
               (unless (bolp)
                 (insert (if (> (+ (current-column) (string-width space) (string-width hint)) width)
                             "\n" space)))
               (insert hint)))
    (insert "\n")))

(defun workbench-delivery--section (title &optional tag)
  "Insert a reading landmark TITLE and optional jump TAG."
  (insert "\n" (propertize title 'face 'workbench-delivery-heading
                            'delivery-section tag) "\n"))

(defun workbench-delivery--start-text (label title bindings)
  "Begin a page with breadcrumb LABEL, TITLE and BINDINGS."
  (insert "\n")
  (if (< workbench-delivery--text-width 82)
      (insert (workbench-delivery--ink label 'font-lock-keyword-face)
              (if (> (+ (string-width label) 30) workbench-delivery--text-width) "\n" "   ·   "))
    (insert (workbench-delivery--ink "PACE" 'font-lock-keyword-face)
            (workbench-delivery--muted (concat "   /   " label "      ·      "))))
  (insert (workbench-delivery--ink (plist-get workbench-delivery--model :freshness)
                                   (if (plist-get workbench-delivery--model :partial)
                                       'warning 'shadow))
          "\n\n" (if (and (stringp title) (not (string-empty-p title)))
                     (concat (workbench-delivery--ink title 'workbench-delivery-title) "\n")
                   ""))
  (workbench-delivery--keys-label
   (append bindings (unless (member "q" bindings) '("q" "back"))
           (unless (eq workbench-delivery--page 'overview) '("o" "overview")) '("?" "keys")))
  (when workbench-delivery--plan-error
    (insert (workbench-delivery--ink
             "\nLocal plan unavailable. M-x workbench-delivery-reload or workbench-delivery-recover\n"
             'warning)))
  (when-let* ((limits (plist-get workbench-cc--data :limited))
              (visible (seq-intersection
                        limits (pcase workbench-delivery--page
                                 ('backlog '(:backlog)) ('board workbench-delivery--queues)
                                 ((or 'ready 'queue) '(:next)) ('yesterday '(:yesterday))
                                 (_ '(:wip :due :recent))))))
    (insert (workbench-delivery--ink
             (concat "First 100 returned    "
                     (mapconcat (lambda (q) (substring (symbol-name q) 1)) visible "  ·  ")
                     "    ·    + means a lower bound\n") 'warning)))
  (when-let* ((errors (plist-get workbench-cc--data :failures)))
    (insert (workbench-delivery--ink
             (concat "Unavailable or partial    "
                     (mapconcat (lambda (q) (substring (symbol-name q) 1)) errors "  ·  ")
                     "    R retry\n") 'warning))))

(defun workbench-delivery--field (label value &optional face)
  "Insert an evidence LABEL and its unmodified VALUE with optional FACE."
  (when value
    (let* ((small (< workbench-delivery--text-width 72))
           (room (if small 16 18))
           (stacked (or (> (+ 2 (string-width label)) room)
                        (and small (> (+ room (string-width value)) workbench-delivery--text-width)))))
      (insert (workbench-delivery--muted (if stacked (concat label "\n  ")
                                          (format (if small "%-16s" "%-18s") label)))
              (workbench-delivery--ink value face) "\n"))))

(defun workbench-delivery--line (id &rest pieces)
  "Insert a selectable row made of PIECES with stable ID."
  (let ((start (point)))
    (insert "   ")
    (apply #'insert pieces)
    (insert "\n")
    (push (cons id start) workbench-delivery--positions)
    (add-text-properties start (point)
                         (list 'delivery-row id 'mouse-face 'highlight 'pointer 'hand))))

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

(defun workbench-delivery--ticket-age (ticket)
  "Return a concise working-time label for TICKET."
  (when-let* ((pace (plist-get ticket :pace)))
    (workbench-delivery--ink
     (concat "   " (workbench-delivery--pace-label pace t))
     (pcase (workbench-delivery--pace-tone pace)
       (:bad 'error) (:warn 'warning) (:accent 'font-lock-keyword-face) (_ 'shadow)))))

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
                                  (plist-get row :task-excess) (eq band 'unknown)) 'warning)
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
      '("j/k" "move" "h/q" "back" "i" "ticket" "RET" "evidence")
    '("j/k" "workflows" "Tab" "toggle" "S-Tab" "all" "l/RET" "tickets" "i" "Feature" "T" "Tasks")))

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

(defun workbench-delivery--delivery-day (row)
  "Return the recorded previous-day result for ROW without inferring activity."
  (let ((items (plist-get row :yesterday)) (event (car (plist-get row :events))))
    (cond ((not (plist-get row :yesterday-known)) "Resolutions unavailable")
          (items (concat (or (plist-get (car items) :summary) (plist-get (car items) :key))
                         (when (cdr items) (format "  +%d" (1- (length items))))))
          (event
           (if-let* ((text (plist-get (cdr event) :body)))
               (format "%s commented    %s" (or (plist-get (cdr event) :author) "Unknown author") text)
             (format "%s updated in Jira" (car event))))
          (t "No resolution recorded"))))

(defun workbench-delivery--next-label (row)
  "Identify an agreed pull or the first Jira candidate from ROW."
  (let* ((choice (plist-get row :next))
         (items (plist-get row :candidates))
         (issue (or choice (car items))))
    (cond ((not (plist-get row :queue-known)) "Next unavailable")
          (issue (or (plist-get issue :summary) (plist-get issue :key)))
          (t "Nothing queued"))))

(defun workbench-delivery--next-preview (row)
  "Label a team-wide suggestion distinctly from a plan or Feature child."
  (let ((label (workbench-delivery--next-label row)))
    (if (and (plist-get row :queue-known) (plist-get row :candidates)
             (not (or (plist-get row :feature) (plist-get row :next))))
        (concat "Team queue · " label)
      label)))

(defun workbench-delivery--tree-row (row)
  "Insert ROW and its expandable children."
  (let* ((id (plist-get row :id)) (flow (plist-get row :flow))
         (selected (equal workbench-delivery--selected id))
         (open (workbench-delivery--open-p row))
         (feature (plist-get row :feature))
         (focus (workbench-delivery--headline row))
         (marker (workbench-delivery--marker focus t))
         (over (> (plist-get row :wip) (plist-get flow :limit))))
    (insert "\n")
    (workbench-delivery--line
     id (if open "▾  " "▸  ") (workbench-delivery--ink (plist-get flow :name) 'bold)
     (workbench-delivery--ink (format "     %s     " (workbench-delivery--wip-label row))
                              (if over 'warning 'shadow))
     (workbench-delivery--ink (workbench-delivery--row-label row)
                              (pcase (plist-get row :state) ('done 'success) ('unknown 'warning)
                                     (_ 'font-lock-keyword-face)))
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
    (insert "     " (workbench-delivery--muted "Next        ") (workbench-delivery--next-preview row)
            (workbench-delivery--muted (format "    (%s queued)"
                                                (if (plist-get row :queue-known)
                                                    (length (plist-get row :candidates)) "—"))) "\n")
    (when-let* ((selected) (workbench-delivery--expanded)
                (summary (workbench-delivery--assigned-summary row)))
      (insert "     " (workbench-delivery--muted "Assigned    ") summary "\n"))
    (when-let* ((selected) (workbench-delivery--expanded)
                (summary (workbench-delivery--delivery-summary row)))
      (insert "     " (workbench-delivery--muted "Resolved    ") summary "\n"))
    (when-let* ((reason (plist-get flow :exception)))
      (insert (workbench-delivery--ink (concat "     WIP exception    " reason "\n") 'warning)))
    (when-let* ((previous (plist-get row :previous-choice)))
      (insert (workbench-delivery--ink (concat "     Check previous choice    " previous "\n")
                                       'warning)))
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
         (today (workbench-delivery--headline row))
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
                                         (format "Next %-3s   " (if (plist-get row :queue-known)
                                                                    (length (plist-get row :candidates)) "—")))
                                       (workbench-delivery--next-preview row))) "\n")
      (when-let* ((workbench-delivery--expanded) ((equal workbench-delivery--selected id))
                  (summary (workbench-delivery--assigned-summary row)))
        (insert "     " (workbench-delivery--muted "Assigned   ") summary "\n"))
      (workbench-delivery--tree-tickets row open))))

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
                    (workbench-delivery--violation-count model)
                    (workbench-delivery--violation-count model t)))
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
                    (workbench-delivery--violation-count model)
                    (workbench-delivery--violation-count model t)))
    (if rows (mapc #'workbench-delivery--tree-row rows)
      (unless workbench-delivery--plan-error
        (insert "\n   W   Create your first workflow\n   F   Link its Jira Feature\n"
                "   p   Add collaborators and choose a lead\n")))
    (insert "\n")
    (workbench-delivery--keys-label '("w" "workflows" "u" "backlog" "t" "team signals"
                                      "y" "yesterday" "R" "refresh" "e" "cards / tree"))))

(defun workbench-delivery--home-name (id)
  "Resolve a stable workflow ID for local display."
  (plist-get (workbench-delivery--by-id (plist-get workbench-delivery--model :rows) id) :flow))

(defun workbench-delivery--people-text ()
  "Group people by home, including those without a current allocation."
  (let ((model workbench-delivery--model) (people (plist-get workbench-delivery--plan :people)))
    (workbench-delivery--start-text "PEOPLE" "Team allocation"
                                    '("m" "move" "s" "support" "L" "lead" "a" "add name" "A" "browse Jira" "D" "forget"))
    (insert "\n" (workbench-delivery--muted
                   (format (if (< workbench-delivery--text-width 72)
                               "%s people  ·  %s available  ·  Local plan\n"
                             "%s people     ·     %s available     ·     Local planning only\n")
                           (length people) (length (plist-get model :free)))))
    (unless people
      (insert "\nPress " (workbench-delivery--ink "A" 'bold) " to choose from Jira or "
              (workbench-delivery--ink "a" 'bold) " to type a name. No account ID needed.\n"))
    (dolist (row (append (plist-get model :rows) '(nil)))
      (let ((flow (plist-get row :flow)))
        (workbench-delivery--section
         (if flow (format (if (< workbench-delivery--text-width 72)
                              "%s  ·  %d home  %d supporting"
                            "%s    ·    %d home    %d supporting")
                          (plist-get flow :name) (length (plist-get row :members))
                          (length (plist-get row :support)))
           "No home workflow"))
        (let ((members (if flow (plist-get row :members)
                         (seq-remove (lambda (p) (plist-get p :home)) people))))
          (unless members (insert (workbench-delivery--muted "    Nobody allocated here\n")))
          (dolist (p members)
            (let ((id (plist-get p :id))
                  (support (workbench-delivery--home-name (plist-get p :support))))
              (workbench-delivery--line
               id "    " (workbench-delivery--ink (format "%-18s  " (workbench-delivery--person-name p))
                                                   'bold)
               (workbench-delivery--muted (cond ((equal id (plist-get flow :lead)) "Work lead")
                                                (flow "Collaborator") (support "Supporting")
                                                (t "Available")))
               (if support (workbench-delivery--ink
                            (concat (if (< workbench-delivery--text-width 72) "\n       → " "       →   ")
                                    "Supporting " (plist-get support :name))
                            'success) "")))))
        (when-let* ((helpers (plist-get row :support)))
          (insert (workbench-delivery--muted "    Joining temporarily    ")
                  (mapconcat #'workbench-delivery--person-name helpers ", ") "\n"))))))

(defun workbench-delivery--directory-text ()
  "Show one page of suggestions with clear provenance and stable IDs."
  (let* ((page workbench-delivery--directory)
         (people (plist-get page :people))
         (roster (plist-get workbench-delivery--plan :people))
         (query (plist-get page :query))
         (offset (or (plist-get page :offset) 0))
         (failure (plist-get page :error))
         (time (plist-get page :verified))
         (compact (< workbench-delivery--text-width 74)))
    (workbench-delivery--start-text
     "PEOPLE   /   JIRA" "Choose a person"
     '("/" "search" "j k" "select" "m / RET" "move" "s" "support" "a" "add name"))
    (insert "\n" (workbench-delivery--muted "Project suggestions only. Moves stay local.\n"))
    (when (workbench-delivery--name-only)
      (workbench-delivery--keys-label '("C" "link to an existing local name")))
    (unless (string-empty-p (or query ""))
      (workbench-delivery--field "Name search" query))
    (cond
     (workbench-delivery--people-request
      (insert (workbench-delivery--muted "Reading the project directory…\n")))
     (failure
      (insert (workbench-delivery--ink
               (pcase failure
                 ('configuration "Jira Cloud directory unavailable. Check the jira-cli configuration.")
                 ('credentials "Directory sign-in unavailable. Check Jira Cloud authentication.")
                 ('permission "Jira denied the project directory request.")
                 ('query "Jira needs a name. Press / to search.")
                 ('rate "Jira has limited requests. Retry later.")
                 (_ "Jira directory unavailable."))
               'warning)
              (workbench-delivery--muted "    R retry\n"))))
    (when (or time failure)
      (workbench-delivery--section
       (if time (format "%s   ·   %d   ·   %s"
                        (if failure "Last project results" "Assignable in Jira") (length people)
                        (format-time-string "%H:%M" (seconds-to-time time)))
         "From tickets opened here"))
      (unless people
        (insert (workbench-delivery--muted
                 (if time "No matches in this range. Try another range or / to search.\n"
                   "No matching assignees. Press a to add someone by name.\n"))))
      (dolist (person people)
        (let* ((id (plist-get person :id))
               (known (workbench-delivery--by-id roster id))
               (flow (workbench-delivery--home-name (plist-get known :home)))
               (label (workbench-delivery--display-name (list :people people) person)))
          (workbench-delivery--line
           id (workbench-delivery--ink (format (if compact "%-18s" "%-28s") label) 'bold)
           (if (and compact (> (string-width label) 24)) "\n   " "   ")
           (workbench-delivery--muted (cond (flow (plist-get flow :name))
                                            (known "In plan   ·   No home")
                                            (t "Add to plan"))))))
      (when time
        (insert "\n" (workbench-delivery--muted
                      (format "Jira range %d–%d before filtering\n"
                              (1+ offset) (+ offset workbench-delivery--people-page-size))))
        (workbench-delivery--keys-label '("[" "previous range" "]" "next range" "R" "refresh"))))))

(defun workbench-delivery--allocate-text ()
  "Show a keyboard allocation preview with the exact effect before Return."
  (let* ((action (plist-get workbench-delivery--allocation :action))
         (candidate (plist-get workbench-delivery--allocation :new))
         (person (or candidate (workbench-delivery--person workbench-delivery--plan
                                                           (plist-get workbench-delivery--allocation :id))))
         (support (eq action 'support))
         (home (workbench-delivery--home-name (plist-get person :home)))
         (compact (< workbench-delivery--text-width 84))
         (indent (if compact "\n   " "\n       "))
         (name (if candidate
                   (workbench-delivery--display-name
                    (list :people (plist-get workbench-delivery--directory :people)) person)
                 (workbench-delivery--person-name person))))
    (workbench-delivery--start-text
     (cond (support "PEOPLE    /    TEMPORARY SUPPORT")
           (candidate "PEOPLE    /    ADD TO WORKFLOW") (t "PEOPLE    /    CHANGE HOME"))
     (format (if support "Where can %s help?" "Where will %s work?") name)
     '("j k" "choose workflow" "RET" "confirm" "q" "cancel"))
    (insert "\n" (workbench-delivery--ink
                   (cond ((and support home) (format "%s stays in %s." name (plist-get home :name)))
                         (support "No home workflow will be assigned.")
                         (candidate "New to your local plan.")
                         (home (format "Current home    %s" (plist-get home :name)))
                         (t "No current home.")) 'bold)
            (workbench-delivery--muted
             (if compact "\nJira and WIP stay unchanged.\n"
               "     Jira assignees, statuses and WIP stay unchanged.\n")))
    (when (and home (not support) (equal (plist-get home :lead) (plist-get person :id)))
      (insert (workbench-delivery--ink "Moving out of this workflow also clears its lead.\n" 'warning)))
    (workbench-delivery--section (if support "Support a workflow" "Choose a home"))
    (dolist (row (plist-get workbench-delivery--model :rows))
      (let* ((flow (plist-get row :flow)) (id (plist-get row :id)))
        (unless (and support (equal id (plist-get person :home)))
          (insert "\n")
          (workbench-delivery--line
           id (if compact "" "    ")
           (workbench-delivery--ink (format "%-20s  " (plist-get flow :name)) 'bold)
           (workbench-delivery--ink (format "WIP %s" (workbench-delivery--row-wip row))
                                    'font-lock-constant-face)
           (if compact indent "      ") (workbench-delivery--outcome row)
           indent (workbench-delivery--muted (workbench-delivery--people-label row)))
          (unless compact (insert "\n")))))
    (when (plist-get person (if support :support :home))
      (when compact (insert "\n"))
      (workbench-delivery--line
       'clear (if compact "" "    ")
       (workbench-delivery--muted (if support "End temporary support" "Remove home allocation"))))
    (unless workbench-delivery--positions
      (insert (workbench-delivery--muted "No other workflow is available to support.\n")))
    (insert "\n" (workbench-delivery--muted "Local plan only. Press q to leave without saving.\n"))))

(defun workbench-delivery--detail-text (row)
  "Insert the current ticket, evidence and source controls for ROW."
  (let* ((key workbench-delivery--ticket)
         (issue (workbench-delivery--issue workbench-cc--data key))
         (evidence (plist-get issue :evidence))
         (related (plist-get issue :related))
         (flow (plist-get row :flow))
         (context (or (not key) (member key (plist-get row :feature-keys))
                      (equal key (plist-get flow :next))
                      (member key (plist-get flow :items))
                      (seq-some (lambda (ticket)
                                  (and (equal (plist-get ticket :key) key)
                                       (not (plist-get ticket :also-assigned))))
                                (plist-get row :tickets))
                      (and (plist-get issue :parent)
                           (member (plist-get issue :parent) (plist-get row :feature-keys)))))
         (failed (and key (equal key workbench-delivery--detail-error))))
    (workbench-delivery--start-text
     (if context (upcase (or (plist-get flow :name) "WORKFLOW")) "ISSUE EVIDENCE")
     (or (plist-get evidence :outcome) (plist-get issue :summary)
         (plist-get flow :outcome) (plist-get flow :intent) "No current ticket")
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
                                 (workbench-delivery--next-preview row))
      (workbench-delivery--keys-label '("n" "choose next" "S" "start agreed" "p" "people")))
    (insert "\n")))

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

(defun workbench-delivery--lists-text (row)
  "Render one of the keyboard-selectable lists for ROW."
  (let* ((model workbench-delivery--model)
         (flow (plist-get row :flow)) (feature (plist-get row :feature))
         (name (or (plist-get flow :name) "Team"))
         (common '("j k" "move" "RET" "evidence" "i" "ticket" "J" "Jira")))
    (pcase workbench-delivery--page
      ('tasks (workbench-delivery--task-page row))
      ('stories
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
      ('yesterday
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
      ((or 'queue 'ready)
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
      ('signals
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
      ((or 'board 'backlog)
       (let ((board (eq workbench-delivery--page 'board)))
         (workbench-delivery--start-text "TEAM" (if board "Jira board" "Backlog")
                                         (if board '("j k" "move" "i / RET" "ticket" "J" "Jira") common))
         (dolist (q (if board workbench-delivery--queues '(:backlog)))
           (workbench-delivery--list (if (eq q :next) "Next for development"
                                       (workbench-cc-canvas--column-name q))
                                     (workbench-delivery--distinct
                                      (workbench-delivery--rows workbench-cc--data q))
                                     (workbench-delivery--known-p workbench-cc--data q))))))))

(defun workbench-delivery--help-text ()
  "Show local Evil actions and mark the only external navigation command."
  (workbench-delivery--start-text "HELP" "Delivery keys" '("R" "refresh" "r" "redraw"))
  (dolist (section '(("Workflow" "j/k" "move" "l/RET" "enter tickets" "h/q" "go up" "i/I" "Feature or ticket"
                      "RET" "ticket evidence" "T" "open Tasks" "Tab" "toggle tickets" "S-Tab" "expand or fold all"
                      "H" "toggle earlier completions in 7 days" "P" "assignments" "e" "layout" "f" "Feature Stories" "y" "yesterday" "t" "team signals")
                     ("Evidence" "/" "find" "v" "value" "c" "comments" "d" "description" "M" "older comments" "J" "open in Jira")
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
    (setq-local cursor-type 'bar line-spacing (if (< width 72) 0.09 0.22))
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
