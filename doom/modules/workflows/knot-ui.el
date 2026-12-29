;;; knot-ui.el --- KNOT view buffers, headers and redisplay -*- lexical-binding: t; -*-

(require 'workbench-display
         (expand-file-name "../tools/display" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-types
         (expand-file-name "knot-types" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-library
         (expand-file-name "knot-library" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-question-view
         (expand-file-name "knot-question-view" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-canvas
         (expand-file-name "knot-canvas" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-geometry
         (expand-file-name "knot-geometry" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-labels
         (expand-file-name "knot-labels" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-widgets
         (expand-file-name "knot-widgets" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-panels
         (expand-file-name "knot-panels" (file-name-directory (macroexp-file-name))))
(require 'workbench-repos-cache
         (expand-file-name "repos-cache" (file-name-directory (macroexp-file-name))))

(require 'subr-x)
(require 'text-property-search)

(declare-function workbench-knot--active-p "knot-data")
(declare-function workbench-knot--get "knot-data")
(declare-function workbench-knot--node "knot-data")
(declare-function workbench-knot--pins "knot-data")
(declare-function workbench-knot--relation "knot-data")
(defvar workbench-knot--directory)
(defvar workbench-knot--owner)
(defvar workbench-knot-start-tab)

(defvar evil-normal-state-cursor)

(defvar workbench-knot--drag-window nil
  "Dynamically bound while dragging a node or the background.")

(defvar-local workbench-knot--hover-text nil)

(defvar-local workbench-knot--role nil)
(defvar-local workbench-knot--frame nil)
(defvar-local workbench-knot--size nil)
(defvar-local workbench-knot--resize nil)
(defvar-local workbench-knot--panel-key nil)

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

(defun workbench-knot--desk-for (s &optional frame)
  (let ((key (or frame (selected-frame))))
    (or (gethash key (workbench-knot--desks s))
        (puthash key (make-workbench-knot--desk
                      :tab (if (memq workbench-knot-start-tab '(questions graph))
                               workbench-knot-start-tab 'library))
                 (workbench-knot--desks s)))))

(define-derived-mode workbench-knot-page-mode special-mode "KNOT"
  "Browse the Library and build questions in native Emacs text."
  (setq-local cursor-type 'hbar evil-normal-state-cursor '((hbar . 2))
              cursor-in-non-selected-windows nil line-spacing 0.26))

(defun workbench-knot--page-p ()
  (memq workbench-knot--role '(catalogue shelf questions presets context)))

(defvar-local workbench-knot--place nil)

(defun workbench-knot--save-place (s)
  "Remember each visible page before a tab, inspector or reader replaces it."
  (dolist (window (window-list nil 'no-minibuffer))
    (with-current-buffer (window-buffer window)
      (when (and (workbench-knot--page-p) (eq workbench-knot--owner s))
        (setq workbench-knot--place (cons (window-point window) (window-start window)))))))

(defun workbench-knot--restore-place (window)
  (with-current-buffer (window-buffer window)
    (when workbench-knot--place
      (set-window-point window (min (car workbench-knot--place) (point-max)))
      (set-window-start window (min (cdr workbench-knot--place) (point-max)) t)
      (setq workbench-knot--place nil))))

(defvar workbench-knot--header-map (make-sparse-keymap))

(defun workbench-knot--header-button (label action &optional active)
  (propertize (concat " " label " ")
              'face (workbench-knot--chip-face active t) 'mouse-face 'mode-line-highlight
              'pointer 'hand 'help-echo label 'workbench-knot-action action
              'local-map workbench-knot--header-map))

(defun workbench-knot--tabs (&optional reading)
  (let* ((s workbench-knot--owner) (desk (workbench-knot--desk-for s))
         (tab (workbench-knot--desk-tab desk))
         (room (window-body-width)) (compact (< room 70)))
    (list "  "
          (when reading (workbench-knot--header-button "‹ Back" 'return))
          (when (and (not reading) (not compact))
            (propertize "KNOT    " 'face 'bold))
          (mapcar (lambda (key)
                    (list (workbench-knot--header-button (capitalize (symbol-name key))
                                                         (list 'tab key) (eq key tab)) " "))
                  '(library graph questions))
          (when (or (workbench-knot--stale s) (not (or reading compact)))
            (list (if (or (workbench-knot--stale s) (workbench-knot--tracking s))
                      "  " (workbench-knot--right-gap 35))
                  (workbench-knot--status s)))
          (unless reading
            (list "  " (workbench-knot--header-button (if compact "↻" "Refresh") 'refresh)
                  (workbench-knot--tracking s))))))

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
      (workbench-canvas-release)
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

(defun workbench-knot--context-version (s)
  (let* ((desk (workbench-knot--desk-for s workbench-knot--frame))
         (id (workbench-knot--desk-reading desk))
         (node (and id (workbench-knot--node s id))))
    (list id (and node (gethash "stamp" node)) (workbench-knot--get s "library_stamp")
          (workbench-knot--get s "question_stamp") workbench-knot--size)))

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

(defun workbench-knot--repage (s &optional top)
  "Update just visible Library and Questions panes in this frame."
  (dolist (win (window-list nil 'no-minibuffer))
    (with-selected-window win
      (when (and (eq s workbench-knot--owner) (workbench-knot--page-p))
        (when (and top (memq workbench-knot--role '(catalogue questions)))
          (goto-char 1) (set-window-start win 1))
        (workbench-knot--render s win)))))

(provide 'workbench-knot-ui)
;;; knot-ui.el ends here
