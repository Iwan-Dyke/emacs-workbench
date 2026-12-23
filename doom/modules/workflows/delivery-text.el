;;; workflows/delivery-text.el --- Native detail, people and tree views -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(defvar workbench-cc--data)
(defvar workbench-delivery--plan)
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
(declare-function workbench-delivery--branch "delivery-model")
(declare-function workbench-delivery--known-p "delivery-model")
(declare-function workbench-delivery--distinct "delivery-model")
(declare-function workbench-delivery--progress "delivery-stories")
(declare-function workbench-delivery--over-day-p "delivery-stories")
(declare-function workbench-delivery--rows "delivery-data")
(declare-function workbench-delivery--time "delivery-evidence")

(defface workbench-delivery-title
  '((t (:inherit default :weight bold :height 1.5)))
  "Native page title." :group 'workbench)
(defface workbench-delivery-heading
  '((t (:inherit font-lock-keyword-face :weight bold :height 1.05)))
  "Native section title." :group 'workbench)
(defface workbench-delivery-focus
  '((t (:inherit highlight :extend t)))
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
    (insert (workbench-delivery--ink "TEAM DELIVERY" 'font-lock-keyword-face)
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

(defun workbench-delivery--story-age (story)
  "Label open STORY creation age independently of update age."
  (when (plist-get story :over-day)
    (workbench-delivery--ink
     (format "   >24h  ·  created %s" (workbench-delivery--age-label (plist-get story :created)))
     'warning)))

(defun workbench-delivery--story-line (story &optional prefix suffix id)
  "Insert STORY, optional PREFIX and SUFFIX, using ID to disambiguate tree rows."
  (let ((key (plist-get story :key))
        (compact (< workbench-delivery--text-width 72)))
    (workbench-delivery--line
     (or id key) (or prefix "   ")
     (workbench-delivery--ink key 'font-lock-constant-face)
     (if compact (concat (when (plist-get story :over-day)
                           (workbench-delivery--ink "   >24h" 'warning))
                         suffix "\n     ") "    ")
     (or (plist-get story :summary) "Summary unavailable")
     (if compact "" (concat (workbench-delivery--story-age story) suffix)))))

(defun workbench-delivery--list (title items known &optional ranked)
  "Insert TITLE followed by ITEMS, distinguishing empty from not KNOWN.
RANKED queues show the recorded readiness check, not a confidence score."
  (workbench-delivery--section
   (format "%s    %s" title (if known (length items) "—")))
  (cond ((not known) (insert (workbench-delivery--ink "   Unavailable. Press R to retry.\n" 'warning)))
        ((null items) (insert (workbench-delivery--muted "   None recorded\n")))
        (t
         (cl-loop for item in items for i from 1 do
                  (workbench-delivery--story-line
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

(defun workbench-delivery--tree-row (row)
  "Insert ROW and its expandable children."
  (let* ((id (plist-get row :id)) (flow (plist-get row :flow))
         (selected (equal workbench-delivery--selected id))
         (open (and selected workbench-delivery--expanded))
         (feature (plist-get row :feature))
         (focus (plist-get row :focus))
         (marker (workbench-delivery--marker focus t))
         (over (> (or (plist-get row :wip-display) (plist-get row :wip)) (plist-get flow :limit))))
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
              "   " (workbench-delivery--muted (workbench-delivery--progress feature)) "\n")))
    (insert "     " (workbench-delivery--muted "Yesterday   ")
            (workbench-delivery--delivery-day row) "\n"
            "     " (workbench-delivery--muted (if (and focus (eq (plist-get row :state) 'done))
                                                   "Finished    " "Now         "))
            (workbench-delivery--ink (workbench-delivery--outcome row) 'bold)
            (or (workbench-delivery--story-age focus) "")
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
    (insert "     " (workbench-delivery--muted "Next        ") (workbench-delivery--next-label row)
            (workbench-delivery--muted (format "    (%s queued)"
                                                (if (plist-get row :queue-known)
                                                    (length (plist-get row :candidates)) "—"))) "\n")
    (when-let* ((summary (workbench-delivery--assigned-summary row)))
      (insert "     " (workbench-delivery--muted "Assigned    ") summary "\n"))
    (when-let* ((summary (workbench-delivery--delivery-summary row)))
      (insert "     " (workbench-delivery--muted "Delivered   ")
              (workbench-delivery--ink (car summary) (pcase (cdr summary) ('good 'success)
                                                       ('warn 'warning) (_ 'shadow)))
              "\n"))
    (when-let* ((reason (plist-get flow :exception)))
      (insert (workbench-delivery--ink (concat "     WIP exception    " reason "\n") 'warning)))
    (when-let* ((previous (plist-get row :previous-choice)))
      (insert (workbench-delivery--ink (concat "     Check previous choice    " previous "\n")
                                       'warning)))
    (when open
      (insert "     " (workbench-delivery--muted "Value       ") (workbench-delivery--value focus) "\n")
      (dolist (pair (workbench-delivery--branch row))
        (dolist (story (cdr pair))
          (workbench-delivery--story-line
           story (workbench-delivery--muted (format "       └  %-13s" (car pair))) nil
           (cons id (plist-get story :key)))))
      (dolist (person (plist-get row :assigned))
        (insert "       " (workbench-delivery--ink (plist-get person :name) 'bold)
                (when-let* ((delivery (workbench-delivery--person-delivery-text person)))
                  (workbench-delivery--ink (concat "    " (car delivery))
                                           (if (eq (cdr delivery) 'warn) 'warning 'success)))
                (workbench-delivery--muted
                 (cond ((not (plist-get person :known)) "    unavailable")
                       ((not (plist-get person :linked)) "    link a Jira account to list Stories")
                       ((null (plist-get person :stories)) "    no active work")
                       (t "")))
                "\n")
        (dolist (story (plist-get person :stories))
          (workbench-delivery--story-line
           story (workbench-delivery--muted (format "         └  %-13s" (or (plist-get story :status) "?")))
           (when-let* ((note (plist-get story :note))) (workbench-delivery--ink (concat "   " note) 'warning))
           (cons id (plist-get story :key))))))))

(defun workbench-delivery--compact-row (row)
  "Keep ROW and its selected Story branch legible in a small split."
  (let* ((flow (plist-get row :flow)) (item (plist-get row :focus))
         (feature (plist-get row :feature))
         (state (plist-get row :state))
         (id (plist-get row :id))
         (open (and workbench-delivery--expanded (equal id workbench-delivery--selected)))
         (room (max 6 (- workbench-delivery--text-width 5)))
         (count (workbench-delivery--row-wip row))
         (marker (workbench-delivery--marker item))
         (over (> (or (plist-get row :wip-display) (plist-get row :wip)) (plist-get flow :limit))))
    (cl-flet ((short (str) (truncate-string-to-width
                            (replace-regexp-in-string "[\t\n\r]+" " " str) room nil nil "…")))
      (let* ((suffix (cond ((eq state 'unknown) "Unavailable")
                           ((eq state 'done) "Ready")
                           ((not (string-empty-p marker)) marker)))
             (label (format "%s %s   %s" (if open "▾" "▸") (plist-get flow :name) count)))
        (workbench-delivery--line
         id (workbench-delivery--ink (short label) (if over 'warning 'bold))
         (if suffix
             (concat (if (> (+ (string-width label) 3 (string-width suffix)) room)
                         "\n    " "   ")
                     (workbench-delivery--ink suffix (if (eq state 'done) 'success 'warning)))
           "")))
      (when-let* ((reason (plist-get flow :exception)))
        (insert (workbench-delivery--ink (concat "    WIP exception   " reason "\n") 'warning)))
      (insert "    " (short (workbench-delivery--outcome row)) "\n"
              "    " (workbench-delivery--muted
                       (short (concat (when (and feature (not open))
                                        (concat (plist-get feature :key) "   "))
                                      (workbench-delivery--people-label row)))) "\n")
      (when open
        (when feature
          (insert "    " (workbench-delivery--ink
                          (short (concat (plist-get feature :key) "  "
                                         (or (plist-get feature :summary) "Feature unavailable")))
                          'font-lock-constant-face)
                  "\n    " (short (workbench-delivery--progress feature)) "\n"))
        (insert "    " (short (concat "Yesterday   " (workbench-delivery--delivery-day row))) "\n")
        (when (or (not (plist-get row :queue-known)) (null (plist-get row :candidates)))
          (insert "    " (short (workbench-delivery--next-label row)) "\n"))
        (dolist (group (workbench-delivery--branch row))
          (dolist (story (cdr group))
            (workbench-delivery--story-line
             story (workbench-delivery--muted (format "  └  %-13s" (car group))) nil
             (cons id (plist-get story :key)))))))))

(defun workbench-delivery--compact-tree (model rows)
  "Insert compact MODEL with ROWS and keep one open branch at a time."
  (insert (workbench-delivery--ink (plist-get model :name) 'bold) "\n"
          (workbench-delivery--ink (plist-get model :freshness)
                                   (if (plist-get model :partial) 'warning 'shadow)) "\n")
  (if workbench-delivery--plan-error
      (insert (workbench-delivery--ink "Plan unavailable. M-x workbench-delivery-recover\n" 'warning))
    (insert (format "WIP %s/%s   %s outside   %s due in 7d\n"
                    (if (plist-get model :uncertain) "?" (plist-get model :wip))
                    (plist-get model :team-limit) (workbench-delivery--count-label model :wip)
                    (workbench-delivery--count-label model :due)))
    (workbench-delivery--keys-label
     `("Tab" ,(if workbench-delivery--expanded "collapse" "expand")
       "RET" "detail" "i" "ticket" "?" "keys" "e" "cards"))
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
     `("Tab" ,(if workbench-delivery--expanded "collapse" "expand")
       "RET" "detail" "i" "ticket" "p" "people" "n" "next" "f" "feature" "b" "board"))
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
              (or (and (< workbench-delivery--text-width 72) (plist-get issue :over-day)
                       (workbench-delivery--ink "   >24h" 'warning))
                  (workbench-delivery--story-age issue) "") "\n")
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
                                 (workbench-delivery--next-label row))
      (workbench-delivery--keys-label '("n" "choose next" "S" "start agreed" "p" "people")))
    (insert "\n")))

(defun workbench-delivery--lists-text (row)
  "Render one of the keyboard-selectable lists for ROW."
  (let* ((model workbench-delivery--model)
         (flow (plist-get row :flow)) (feature (plist-get row :feature))
         (name (or (plist-get flow :name) "Team"))
         (common '("j k" "move" "RET" "evidence" "i" "ticket" "J" "Jira")))
    (pcase workbench-delivery--page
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
                    (format "      ·      %s in Backlog      ·      >24h means creation age"
                            (length (plist-get feature :backlog))))))
         (insert "\n")
         (when feature
           (when-let* ((local (seq-filter (lambda (i) (eq (plist-get i :state) 'next))
                                          (plist-get row :items))))
             (workbench-delivery--list "Started locally · Jira still To Do" local known))
           (workbench-delivery--list "In progress" (plist-get feature :doing) known)
           (workbench-delivery--list "Next for development" (plist-get row :candidates)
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
       (workbench-delivery--list "Outside workflows" (plist-get model :outside)
                                 (numberp (plist-get model :outside-count)))
       (workbench-delivery--list "Workflow Stories created over 24h ago" (plist-get model :over-day)
                                 (not (plist-get model :uncertain)))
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
  (dolist (section '(("Workflow" "h j k l" "move" "Tab" "expand" "e" "tree / cards"
                      "RET" "detail" "i" "ticket" "f" "Feature Stories" "y" "yesterday" "t" "team signals")
                     ("Evidence" "/" "find" "v" "value" "c" "comments" "d" "description" "M" "older comments" "J" "open in Jira")
                     ("Plan" "W" "new workflow" "w" "manage" "F" "link Feature" "a" "link current"
                      "n" "Next, then n to choose" "S" "start agreed")
                     ("People" "p" "people" "a" "add name" "A" "browse Jira" "/" "search Jira names"
                      "m" "move" "s" "support" "L" "lead" "D" "forget" "j k" "choose workflow" "RET" "confirm")
                     ("Team views" "N" "ranked Next" "u" "backlog" "b" "board" "+ − 0" "zoom / fit")))
    (workbench-delivery--section (car section))
    (workbench-delivery--keys-label (cdr section)))
  (insert "\nLocal planning leaves Jira unchanged. >24h marks creation age of open Stories.\n"))

(defun workbench-delivery--workflow-text (row)
  "Show workflow ROW: its Feature, then its active work, Next and Done."
  (if (not row)
      (progn (workbench-delivery--start-text "WORKFLOW" "No workflow" '("q" "back"))
             (insert "\n   Press W to create a workflow.\n"))
    (let* ((flow (plist-get row :flow)) (feature (plist-get row :feature))
           (groups (workbench-delivery--workflow-cards row)))
      (workbench-delivery--start-text
       "WORKFLOW" (plist-get flow :name)
       '("RET" "ticket" "F" "link Feature" "n" "next" "S" "start" "p" "people" "f" "stories"))
      (insert "\n" (workbench-delivery--muted (workbench-delivery--people-label row)) "\n"
              (workbench-delivery--wip-label row) "\n\n")
      (cond
       ((plist-get feature :multiple)
        (insert (workbench-delivery--ink
                 (format "%d Features in this workflow  ·  exception" (length (plist-get feature :keys)))
                 'warning) "\n")
        (cl-loop for object in (plist-get row :feature-objects)
                 for entry in (plist-get row :features) do
                 (insert "   " (workbench-delivery--ink (plist-get object :key) 'font-lock-constant-face)
                         "  " (or (plist-get object :summary) "Feature unavailable")
                         (if (stringp (cdr entry)) (format "  ·  held by %s" (cdr entry)) "") "\n")))
       (feature
        (insert (workbench-delivery--ink (plist-get feature :key) 'font-lock-constant-face) "  "
                (or (plist-get feature :summary) "Feature unavailable") "   "
                (workbench-delivery--muted (workbench-delivery--progress feature))
                (if (stringp (plist-get feature :source))
                    (workbench-delivery--muted (format "   ·   held by %s" (plist-get feature :source)))
                  "")
                "\n"))
       (t (insert (workbench-delivery--ink "No Feature linked" 'bold) "\n"
                  "   " (workbench-delivery--ink "F" 'font-lock-keyword-face)
                  "  Link one by hand. Nobody here holds a Feature.\n")))
      (workbench-delivery--list "Active" (plist-get groups :active) t)
      (workbench-delivery--list "Next" (plist-get groups :next) t)
      (when (plist-get groups :done) (workbench-delivery--list "Done" (plist-get groups :done) t)))))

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
      ('workflow (workbench-delivery--workflow-text row))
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
