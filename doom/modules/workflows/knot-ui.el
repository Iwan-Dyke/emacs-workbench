;;; knot-ui.el --- KNOT layout, refresh and commands -*- lexical-binding: t; -*-

(require 'workbench-display
         (expand-file-name "../tools/display" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-types
         (expand-file-name "knot-types" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-labels
         (expand-file-name "knot-labels" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-widgets
         (expand-file-name "knot-widgets" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-panels
         (expand-file-name "knot-panels" (file-name-directory (macroexp-file-name))))

(require 'subr-x)
(require 'text-property-search)
(defvar evil-normal-state-cursor)

(declare-function workbench-knot--canvas "knot-canvas")
(declare-function workbench-knot--canvas-p "knot-canvas")
(declare-function workbench-knot--context-text "knot-context")
(declare-function workbench-knot--context-version "knot-context")
(declare-function workbench-knot--active-p "knot-data")
(declare-function workbench-knot--get "knot-data")
(declare-function workbench-knot--node "knot-data")
(declare-function workbench-knot--pins "knot-data")
(declare-function workbench-knot--relation "knot-data")
(declare-function workbench-knot--camera "knot-geometry")
(declare-function workbench-knot--fit "knot-geometry")
(declare-function workbench-knot--history "knot-graph")
(declare-function workbench-knot--layer-p "knot-geometry")
(declare-function workbench-knot--other "knot-geometry")
(declare-function workbench-knot--remember "knot-graph")
(declare-function workbench-knot--select "knot-graph")
(declare-function workbench-knot--visible "knot-geometry")
(declare-function workbench-knot--catalogue-text "knot-library")
(declare-function workbench-knot--folders-for "knot-library")
(declare-function workbench-knot--shelf-text "knot-library")
(declare-function workbench-knot--graph-footer "knot-mouse")
(declare-function workbench-knot--graph-tools "knot-mouse")
(declare-function workbench-knot--animate "knot-physics")
(declare-function workbench-knot--freeze "knot-physics")
(declare-function workbench-knot--cancel-question "knot-questions")
(declare-function workbench-knot--presets-text "knot-questions")
(declare-function workbench-knot--questions-text "knot-questions")
(declare-function workbench-knot--sync-questions "knot-questions")
(declare-function workbench-knot--read "knot-reader")
(declare-function workbench-knot--sync-readers "knot-reader")
(declare-function workbench-knot--desk-for "knot-tabs")
(declare-function workbench-knot--header-button "knot-tabs")
(declare-function workbench-knot--page-p "knot-tabs")
(declare-function workbench-knot--save-place "knot-tabs")
(declare-function workbench-knot--tabs "knot-tabs")
(declare-function workbench-knot-page-mode "knot-tabs")

(defvar workbench-knot--canvas-failed)
(defvar workbench-knot--current)
(defvar workbench-knot--directory)
(defvar workbench-knot--drag-window)
(defvar workbench-knot--hover-text)
(defvar workbench-knot--image)
(defvar workbench-knot--moving-scene)
(defvar workbench-knot--owner)
(defvar workbench-knot--scope-size)

(defvar-local workbench-knot--role nil)
(defvar-local workbench-knot--frame nil)
(defvar-local workbench-knot--size nil)
(defvar-local workbench-knot--resize nil)
(defvar-local workbench-knot--panel-key nil)
(declare-function workbench-repos-cached-status "repos-cache")

(define-derived-mode workbench-knot-graph-mode special-mode "KNOT"
  (setq-local cursor-type nil truncate-lines t))
(define-derived-mode workbench-knot-panel-mode special-mode "KNOT Panel"
  (setq-local truncate-lines t))

(defun workbench-knot--status (s)
  (let ((last (and s (workbench-knot--last s))))
    (cond ((not (workbench-knot--active-p s)) "Closed")
          ((workbench-knot--stale s)
           (propertize (format "STALE  %s  ·  %s" (or last "never refreshed")
                               (workbench-knot--stale s)) 'face 'error))
          ((workbench-knot--reader s) "Checking…")
          (last (propertize (concat "Local  " last) 'face 'shadow))
          (t "Loading…"))))

(defun workbench-knot--tracking (s)
  "Read only the matching checkout in this daemon's existing Repos cache."
  (when-let* ((root (nth 1 (workbench-knot--config s)))
              ((fboundp 'workbench-repos-cached-status))
              (repo (workbench-repos-cached-status root)))
    (cond ((or (plist-get repo :stale-reason)
               (eq 'unknown (plist-get repo :state)))
           (propertize "    Repos cache stale" 'face 'warning))
          ((and (plist-get repo :upstream) (not (plist-get repo :compared)))
           "    Upstream comparison unavailable")
          ((plist-get repo :upstream)
           (format "    Cached upstream  %s ahead  %s behind"
                   (plist-get repo :ahead) (plist-get repo :behind))))))

(dolist (name '("knot-tabs" "knot-library" "knot-context" "knot-questions" "knot-mouse"))
  (load (expand-file-name name workbench-knot--directory) nil t))

(defun workbench-knot--header ()
  (let ((s workbench-knot--owner))
    (pcase workbench-knot--role
      ((or 'presets 'shelf)
       (if (>= (frame-width) 94)
           (list "   " (if (eq workbench-knot--role 'shelf) "Collections" "Questions")
                 (workbench-knot--right-gap 11) (workbench-knot--header-button "‹ Hide" 'sidebar))
         (list "  " (workbench-knot--header-button "‹ Back" 'sidebar)
               "   " (workbench-knot--status s))))
      ('context (list "   Note details" (workbench-knot--right-gap 11)
                      (workbench-knot--header-button "‹ Hide" 'reading)))
      ('library (list "   " (if (workbench-knot--filter s)
                                  (workbench-knot--one-line (workbench-knot--filter s) 16)
                                "All knowledge")
                      (workbench-knot--right-gap 11) (workbench-knot--header-button "‹ Hide" '(graph pane ?b))))
      ('inspector (list "  " (workbench-knot--header-button "Close inspector" '(graph pane ?i))))
      (_ (workbench-knot--tabs)))))

(defun workbench-knot--summary ()
  (let ((s workbench-knot--owner))
    (cond
     ((workbench-knot--stale s) (workbench-knot--status s))
     ((and (eq workbench-knot--role 'graph) workbench-knot--hover-text)
      (propertize workbench-knot--hover-text 'face 'font-lock-function-name-face))
     (t
      (pcase workbench-knot--role
        ('context "Open a link to explore")
        ('library "Select a record    /  Find")
        ('inspector "p  Pin    q  Graph")
        ((or 'shelf 'presets) "Browse")
        ('catalogue "Click a title to open    /  Search    n  New note")
        ('questions "Click a row for evidence    Acceptance records a review decision")
        (_ (format "%s records    %s    %s%s"
                   (let* ((nodes (workbench-knot--get s "nodes"))
                          (total (if nodes (hash-table-count nodes) 0)))
                     (if (and workbench-knot--image workbench-knot--scope-size
                              (< workbench-knot--scope-size total))
                         (format "%d of %d" workbench-knot--scope-size total)
                       total))
                   (if workbench-knot--image "●  Entity    ▣  Note" "Text")
                   "→  Claim    ┄  Navigation"
                   (cond ((workbench-knot--simulation s) "    Moving")
                         ((workbench-knot--paused s) "    Paused") (t "")))))))))

(defun workbench-knot--find-view (s role frame)
  "Find S's existing ROLE buffer on FRAME, ignoring repurposed buffers."
  (seq-find (lambda (b)
              (and (buffer-live-p b)
                   (eq s (buffer-local-value 'workbench-knot--owner b))
                   (eq role (buffer-local-value 'workbench-knot--role b))
                   (eq frame (buffer-local-value 'workbench-knot--frame b))))
            (workbench-knot--views s)))

(defun workbench-knot--view-window (s role &optional frame)
  "Look up a visible ROLE in S without creating its buffer."
  (let ((frame (or frame (selected-frame))))
    (when-let* ((buffer (workbench-knot--find-view s role frame)))
      (get-buffer-window buffer frame))))

(defun workbench-knot--sidebar-visible-p (s)
  "Whether this page's companion pane is actually visible on its frame."
  (when-let* ((role (pcase workbench-knot--role ('catalogue 'shelf) ('questions 'presets))))
    (and (workbench-knot--view-window s role workbench-knot--frame) t)))

(defun workbench-knot--view (s role)
  (or (workbench-knot--find-view s role (selected-frame))
      (let ((b (generate-new-buffer (format "*KNOT %s*" role))))
        (with-current-buffer b
          (pcase role
            ('graph (workbench-knot-graph-mode))
            ((or 'shelf 'catalogue 'questions 'presets 'context) (workbench-knot-page-mode))
            (_ (workbench-knot-panel-mode)))
          (when (fboundp 'display-line-numbers-mode) (display-line-numbers-mode -1))
          (when (bound-and-true-p hl-line-mode) (hl-line-mode -1))
          (setq-local global-hl-line-mode nil)
          (setq-local mode-line-format
                      '("  " mode-name "    " (:eval (workbench-knot--summary))))
          (setq-local workbench-knot--owner s workbench-knot--frame (selected-frame)
                      workbench-knot--role role
                      header-line-format '(:eval (workbench-knot--header))
                      default-directory workbench-knot--directory)
          (when (memq role '(inspector library)) (setq-local line-spacing 0.16))
          (unless (eq role 'graph)
            (visual-line-mode 1)
            (setq-local wrap-prefix "  "))
          (add-hook 'kill-buffer-hook
                    (lambda () (when workbench-knot--resize (cancel-timer workbench-knot--resize)))
                    nil t))
        (push b (workbench-knot--views s))
        b)))

(defun workbench-knot--turn-page (s group first)
  ;; A mouse button may make its buffer current while focus stays on the
  ;; Canvas. Only repaint the window that actually owns this list.
  (when-let* ((window (get-buffer-window (current-buffer))))
    (with-selected-window window
      (workbench-knot--remember-list-page s group first)
      (workbench-knot--render s window)
      (when-let* ((pos (text-property-any 1 (point-max) 'workbench-knot-list group)))
        (goto-char pos)
        (recenter 2)))))

(defun workbench-knot--measure (s window)
  (let ((width (max 1 (- (window-body-width window t) 5)))
        (height (max 1 (- (window-body-height window t)
                          (* 4 (frame-char-height (window-frame window))) 6))))
    ;; A popup can shrink the image between mouse-down and release. Keep
    ;; the top-left world coordinate stable until the pointer lets go.
    (when (eq window workbench-knot--drag-window)
      (let ((zoom (workbench-knot--zoom s)))
        (unless (= width (workbench-knot--width s))
          (cl-incf (workbench-knot--x s) (/ (- (/ width 2) (/ (workbench-knot--width s) 2)) zoom)))
        (unless (= height (workbench-knot--height s))
          (cl-incf (workbench-knot--y s) (/ (- (/ height 2) (/ (workbench-knot--height s) 2)) zoom)))))
    (setf (workbench-knot--width s) width (workbench-knot--height s) height)))

(defun workbench-knot--graph-text (s window)
  (workbench-knot--measure s window)
  (cond
   ((not (workbench-knot--model s)) (insert "\n   Reading verified Library…    r  Retry"))
   ((not (workbench-knot--selected s)) (insert "\n   Empty Library    n  New note"))
   (t
    (setq workbench-knot--hover-text nil)
    (workbench-knot--graph-tools s)
    (unless (and (workbench-knot--canvas-p)
                 (condition-case nil (progn (workbench-knot--canvas s) t)
                   (error (setq workbench-knot--canvas-failed t) nil)))
      (kill-local-variable 'evil-normal-state-cursor)
      (kill-local-variable 'track-mouse)
      (setq cursor-type t workbench-knot--image nil workbench-knot--moving-scene nil)
      (visual-line-mode 1)
      (workbench-knot--connections s)
      (workbench-knot--heading "ON MAP")
      (dolist (id (workbench-knot--list-page s 'map (workbench-knot--visible s) 48))
        (workbench-knot--row (workbench-knot--title s id) id (equal (workbench-knot--selected s) id))))
    (workbench-knot--graph-footer s))))

(defun workbench-knot--draw-panel (s window)
  "Insert the current panel contents into WINDOW's buffer."
  (erase-buffer)
  (let ((desk (workbench-knot--desk-for s)))
    (pcase workbench-knot--role
      ('shelf (workbench-knot--shelf-text s desk))
      ('context (workbench-knot--context-text s desk))
      ('catalogue (workbench-knot--catalogue-text s desk (workbench-knot--sidebar-visible-p s)))
      ('questions (workbench-knot--questions-text s desk (workbench-knot--sidebar-visible-p s)))
      ('presets (workbench-knot--presets-text s desk))
      ('graph (workbench-knot--graph-text s window))
      ('library (workbench-knot--library-text s (workbench-knot--folders-for s)))
      ('inspector (workbench-knot--inspector-text s)))))

(defun workbench-knot--panel-size (window)
  "Measure WINDOW and its text cells, including font-only display changes."
  (let ((frame (window-frame window)))
    (list (window-body-width window t) (window-body-height window t)
          (frame-char-width frame) (frame-char-height frame))))

(defun workbench-knot--render (s window)
  "Render WINDOW for S, publishing its size and cache key only after success."
  (with-selected-window window
    (let ((inhibit-read-only t) (key (get-text-property (line-beginning-position) 'workbench-knot-key))
          (pos (point)) (start (window-start)))
      (condition-case err
          (atomic-change-group
            (workbench-knot--draw-panel s window)
            (setq workbench-knot--size (workbench-knot--panel-size window)
                  workbench-knot--panel-key (workbench-knot--panel-version s)))
        ((error quit)
         ;; A partial paint must not replace the last complete text or
         ;; count as a cache hit on retry, even at the same size.
         (setq workbench-knot--panel-key nil workbench-knot--size nil)
         (goto-char pos)
         (set-window-start window start t)
         (signal (car err) (cdr err))))
      (goto-char (point-min))
      (let ((match (and key (text-property-search-forward 'workbench-knot-key key #'equal))))
        (cond (match (goto-char (prop-match-beginning match)))
              ((or (workbench-knot--page-p) (eq workbench-knot--role 'library))
               (goto-char (min pos (point-max))))
              (t (goto-char (point-min)))))
      (set-window-start window (if (or (workbench-knot--page-p) (eq workbench-knot--role 'library))
                                   (min (point) start) 1) t)
      (set-buffer-modified-p nil))))

(defun workbench-knot--panel-version (s)
  "Track just the records the panel displays. Never retain an obsolete snapshot."
  (let* ((model (workbench-knot--model s)) (selected (workbench-knot--selected s))
         (node (workbench-knot--node s)) (edge (workbench-knot--relation s)))
    (when model
      (pcase workbench-knot--role
        ('context (workbench-knot--context-version s))
        ((or 'shelf 'catalogue)
         (let ((desk (workbench-knot--desk-for s workbench-knot--frame)))
           (list (gethash "library_stamp" model) (workbench-knot--desk-facet desk)
                 (workbench-knot--desk-search desk) (workbench-knot--desk-sort desk)
                 (workbench-knot--desk-page desk) (workbench-knot--desk-sidebar desk)
                 (workbench-knot--sidebar-visible-p s)
                 (when (eq workbench-knot--role 'shelf)
                   (list (workbench-knot--desk-visits desk) (workbench-knot--desk-expanded desk)))
                 workbench-knot--size)))
        ((or 'questions 'presets)
         (let ((desk (workbench-knot--desk-for s workbench-knot--frame)))
           (list (gethash "library_stamp" model) selected (workbench-knot--desk-stamp desk)
                 (workbench-knot--desk-query desk) (workbench-knot--desk-picker desk)
                 (workbench-knot--desk-needle desk) (workbench-knot--desk-offset desk)
                 (workbench-knot--desk-sidebar desk) (workbench-knot--desk-problem desk)
                 (workbench-knot--sidebar-visible-p s)
                 (workbench-knot--desk-disclosures desk)
                 (when-let* ((answer (workbench-knot--desk-answer desk)))
                   (cons t (mapcar (lambda (row)
                                     (gethash "stamp" (workbench-knot--relation s (gethash "id" row))))
                                   (gethash "rows" answer)))) workbench-knot--size)))
        ('library (list selected (workbench-knot--filter s) (gethash "library_stamp" model)))
        ('inspector
         (list selected (and node (gethash "stamp" node)) (workbench-knot--edge s)
               (mapcar (lambda (id)
                         (let ((item (workbench-knot--relation s id)))
                           (cons (gethash "stamp" item)
                                 (workbench-knot--title s (workbench-knot--other item selected)))))
                       (cond (edge (list (workbench-knot--edge s)))
                             (node (workbench-knot--list-page
                                    s 'edges (gethash "edges" node) workbench-knot--connection-limit t))))
               (mapcar (lambda (pin)
                         (gethash "stamp" (workbench-knot--get s "sources" (gethash "revision" pin))))
                       (workbench-knot--pins s))))))))

(defun workbench-knot--same-map-p (s old)
  "Skip repainting a focused map after unrelated changes elsewhere."
  (and old (not workbench-knot--moving-scene) (not (workbench-knot--overview s))
       (cl-every
        (lambda (id)
          (let ((node (workbench-knot--node s id)))
            (and (eq node (gethash id (gethash "nodes" old)))
                 (cl-every (lambda (key) (eq (workbench-knot--relation s key)
                                             (gethash key (gethash "edges" old))))
                           (gethash "edges" node)))))
        (workbench-knot--visible s))))

(defun workbench-knot--invalidate-views (s)
  "Expire hidden panels in S too, then repaint its visible views."
  (dolist (view (workbench-knot--views s))
    (when (buffer-live-p view)
      (with-current-buffer view (setq workbench-knot--panel-key nil))))
  (workbench-knot--redraw s))

(defun workbench-knot--redraw (s &optional old)
  (dolist (b (workbench-knot--views s))
    (when (buffer-live-p b)
      (dolist (w (get-buffer-window-list b nil t))
        (when (eq (window-frame w) (buffer-local-value 'workbench-knot--frame b))
          (with-current-buffer b
            (let ((key (workbench-knot--panel-version s)))
              (unless (if (eq workbench-knot--role 'graph)
                          (workbench-knot--same-map-p s old)
                        (and key (equal workbench-knot--panel-key key)
                             (equal workbench-knot--size (workbench-knot--panel-size w))))
                (workbench-knot--render s w))))))))
  (force-mode-line-update t))

(defun workbench-knot--update-views (s old camera arrivals)
  "Refresh the session views after a validated snapshot replaces OLD."
  (condition-case nil
      (progn
        (workbench-knot--sync-readers s)
        (workbench-knot--sync-questions s)
        (workbench-knot--redraw s (and (not (workbench-knot--stale s))
                                       (equal camera (workbench-knot--camera s)) old))
        (when (or (not old) arrivals) (workbench-knot--animate s nil arrivals)))
    (error (signal 'workbench-knot-view-error nil))))

(defun workbench-knot--layout (s &optional focus keep-camera)
  "Rebuild only on explicit layout changes. Narrow frames show one pane at a time."
  (workbench-knot--save-place s)
  (let ((desk (workbench-knot--desk-for s)))
    (workbench-knot--cancel-question desk)
    (setf (workbench-knot--desk-tab desk) 'graph (workbench-knot--desk-graph-seen desk) t
          (workbench-knot--desk-trail desk) nil (workbench-knot--desk-reading desk) nil))
  (workbench-knot--freeze s)
  (delete-other-windows)
  (let* ((previous (workbench-knot--width s)) (main (selected-window)) (wide (>= (window-total-width main) 106))
         (library (and wide (workbench-knot--library s)
                       (or (not (workbench-knot--inspector s)) (>= (window-total-width main) 145))))
         (inspector (and wide (workbench-knot--inspector s))))
    (switch-to-buffer (workbench-knot--view s 'graph))
    (when library
      (set-window-buffer (split-window main  (- (min 34 (/ (window-total-width main) 4))) 'left)
                         (workbench-knot--view s 'library)))
    (when inspector
      (set-window-buffer (split-window main (- (min 46 (/ (window-total-width main) 3))) 'right)
                         (workbench-knot--view s 'inspector)))
    (workbench-knot--measure s main)
    (when (and (not keep-camera) (workbench-knot--model s) (/= previous (workbench-knot--width s)))
      (workbench-knot--fit s))
    (when focus
      (let* ((buffer (workbench-knot--view s focus)) (window (get-buffer-window buffer)))
        (if window (select-window window) (switch-to-buffer buffer))))
    (workbench-knot--redraw s)))

(defun workbench-knot-search ()
  (interactive)
  (let* ((s workbench-knot--current)
         (id (workbench-view-choose-private
              "Find in KNOT  "
              (mapcar (lambda (id)
                        (let* ((node (workbench-knot--node s id)) (title (gethash "title" node)))
                          (cons (string-join (append (list title (gethash "type" node))
                                                     (remove title (gethash "aliases" node))) "  ·  ") id)))
                      (workbench-knot--get s "order")))))
    (workbench-knot--select s id t t)
    (workbench-knot--layout s)))

(defun workbench-knot--inspect-edge (s key)
  (workbench-knot--remember s)
  (unless (member key (gethash "edges" (workbench-knot--node s)))
    (setf (workbench-knot--selected s) (gethash "from" (workbench-knot--relation s key))))
  (unless (workbench-knot--layer-p s (workbench-knot--relation s key))
    (setf (workbench-knot--layer s) nil))
  (setf (workbench-knot--edge s) key (workbench-knot--inspector s) t)
  (workbench-knot--layout s 'inspector))

(defun workbench-knot-edges ()
  (interactive)
  (let* ((s workbench-knot--current) (node (workbench-knot--node s)))
    (unless node (user-error "No selected record"))
    (workbench-knot--inspect-edge
     s (workbench-view-choose-private
        "Relationship  "
        (mapcar (lambda (key) (cons (workbench-knot--label s (workbench-knot--relation s key)) key))
                (gethash "edges" node))))))

(defun workbench-knot-pin ()
  (interactive)
  (let* ((s workbench-knot--current) (pins (workbench-knot--pins s))
         (edge (workbench-knot--relation s)))
    (workbench-knot--read
     s nil (cond ((cdr pins)
                  (workbench-view-choose-private
                   "Passage  " (mapcar (lambda (p) (cons (gethash "quote" p) p)) pins)))
                 (pins (car pins))
                 ;; A navigation link names a revision but makes no quotation.
                 ((and edge (gethash "revision" edge)) edge)
                 (t (user-error "No pinned source on this selection"))))))

(defun workbench-knot-open ()
  (interactive)
  (let* ((s workbench-knot--current) (key (get-text-property (line-beginning-position) 'workbench-knot-key))
         (edge (workbench-knot--relation s)))
    (pcase key
      ((guard (and (get-text-property (point) 'workbench-knot-list) (button-at (point))))
       (push-button))
      (`(theme . ,theme) (setf (workbench-knot--filter s) theme) (workbench-knot--redraw s))
      (`(edge . ,id) (workbench-knot--inspect-edge s id))
      ((pred stringp) (workbench-knot--select s key t)
       (if (gethash "revision" (workbench-knot--node s)) (workbench-knot--read s key)
         (workbench-knot--layout s)))
      (_ (cond ((not (workbench-knot--node s)) (user-error "Select a record"))
               ((and edge (workbench-knot--other edge (workbench-knot--selected s)))
                (workbench-knot--select s (workbench-knot--other edge (workbench-knot--selected s)) t)
                (workbench-knot--layout s))
               (edge (workbench-knot-pin))
               ((gethash "revision" (workbench-knot--node s))
                (workbench-knot--read s (workbench-knot--selected s)))
               (t (setf (workbench-knot--inspector s) t) (workbench-knot--layout s 'inspector)))))))

(defun workbench-knot-pane ()
  (interactive)
  (let ((s workbench-knot--current))
    (pcase last-command-event
      (?b (setf (workbench-knot--library s) (not (and (or (eq workbench-knot--role 'library) (>= (frame-width) 106))
                                                       (workbench-knot--library s)
                                                       (workbench-knot--view-window s 'library))))
          (workbench-knot--layout s (and (workbench-knot--library s) 'library)))
      (?i (setf (workbench-knot--inspector s) (not (and (workbench-knot--inspector s)
                                                         (workbench-knot--view-window s 'inspector))))
          (workbench-knot--layout s (and (workbench-knot--inspector s) 'inspector)))
      (?t (setf (workbench-knot--filter s)
                (workbench-view-choose-private
                 "Library theme  " (cons '("All themes")
                                          (mapcar (lambda (v) (cons v v)) (workbench-knot--get s "themes"))))
                (workbench-knot--library s) t)
          (workbench-knot--layout s 'library))
      (?q (workbench-knot--layout s))
      (?\[ (workbench-knot--history s nil))
      (?\] (workbench-knot--history s t))
      (_ (other-window (if (eq last-command-event 'backtab) -1 1))))))

(defun workbench-knot-help ()
  (interactive)
  (message "hjkl move · Shift pan · arrows nudge · m motion · +/- zoom · 0 fit · c centre · x/z depth · f focus · o overview · a links · [ ] history · b/i panes · Tab cycle · q map · n new · D drafts · r refresh"))

(defvar workbench-knot-reader-mode-map)
(defvar workbench-knot-page-mode-map)

(dolist (map (list workbench-knot-graph-mode-map workbench-knot-panel-mode-map
                   workbench-knot-page-mode-map workbench-knot-reader-mode-map))
  (workbench-view-bind-keys map '((("C-c 1" "C-c 2" "C-c 3") workbench-knot-tab))))

;; Leave editing keys and the initial state of the note reader alone.
(pcase-dolist (`(,mode . ,map) `((workbench-knot-graph-mode . ,workbench-knot-graph-mode-map)
                                (workbench-knot-panel-mode . ,workbench-knot-panel-mode-map)
                                (workbench-knot-page-mode . ,workbench-knot-page-mode-map)))
  (workbench-view-bind-keys
   map '(("r" workbench-knot-refresh) ("n" workbench-knot-new) ("D" workbench-knot-drafts))
   mode))

(workbench-view-bind-keys
 workbench-knot-page-mode-map
 '((("TAB" "<tab>") forward-button)
   ("<backtab>" backward-button)
   (("RET" "<return>") push-button)
   ("?" workbench/find-action)
   ("/" workbench-knot--page-search)
   ("b" workbench-knot--page-sidebar)))

(dolist (map (list workbench-knot-panel-mode-map workbench-knot-graph-mode-map))
  (workbench-view-bind-keys
   map
   '((("TAB" "<tab>" "<backtab>" "b" "i" "q" "t" "[" "]") workbench-knot-pane)
     ("/" workbench-knot-search)
     ("e" workbench-knot-edges)
     ("p" workbench-knot-pin)
     (("RET" "<return>") workbench-knot-open)
     ("?" workbench-knot-help))))

(workbench-view-bind-keys
 workbench-knot-graph-mode-map
 '((("<left>" "<right>" "<up>" "<down>") workbench-knot-nudge)
   ("m" workbench-knot-physics)
   (("h" "j" "k" "l" "H" "J" "K" "L" "+" "=" "-" "0" "c" "x" "z" "o" "f")
    workbench-knot-motion)
   ("a" workbench-knot-layer)
   ("<mouse-movement>" workbench-knot-map-hover)
   (("<down-mouse-1>" "<double-down-mouse-1>") workbench-knot-map-down)
   (("<wheel-up>" "<wheel-down>" "<mouse-4>" "<mouse-5>" "<pinch>") workbench-knot-map-wheel)))

;; Doom loads private Lisp from source. Compiling only the per-record loops
;; keeps collection work out of the event loop on multi-thousand-note reads.
(dolist (fn '(workbench-knot--get workbench-knot--node workbench-knot--relation workbench-knot--point
              workbench-knot--layer-p workbench-knot--neighbours workbench-knot--other
              workbench-knot-snapshot-get workbench-knot-snapshot-assemble
              workbench-knot--index workbench-knot--visible
              workbench-knot--title workbench-knot--screen workbench-knot--folders-for
              workbench-knot--head-text workbench-knot--search-meta workbench-knot--catalogue-ids))
  (unless (byte-code-function-p (symbol-function fn)) (byte-compile fn)))

(provide 'workbench-knot-ui)
