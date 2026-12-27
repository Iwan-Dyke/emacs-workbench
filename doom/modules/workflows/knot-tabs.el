;;; knot-tabs.el --- Native navigation inside one KNOT perspective -*- lexical-binding: t; -*-

(require 'workbench-knot-types
         (expand-file-name "knot-types" (file-name-directory (macroexp-file-name))))

(require 'button)

(declare-function workbench-view-graphics-p "../tools/display")
(declare-function workbench-canvas-mix "../tools/canvas-draw")
(declare-function workbench-knot--colour "knot-canvas")
(declare-function workbench-knot--toggle-reading "knot-context")
(declare-function workbench-knot--active-p "knot-data")
(declare-function workbench-knot--relation "knot-data")
(declare-function workbench-knot-refresh "knot-data")
(declare-function workbench-knot--layer-p "knot-geometry")
(declare-function workbench-knot--select "knot-graph")
(declare-function workbench-knot--browse "knot-library")
(declare-function workbench-knot--graph-action "knot-mouse")
(declare-function workbench-knot--animate "knot-physics")
(declare-function workbench-knot--freeze "knot-physics")
(declare-function workbench-knot--ask "knot-questions")
(declare-function workbench-knot--cancel-question "knot-questions")
(declare-function workbench-knot--disclose "knot-questions")
(declare-function workbench-knot--ensure-question "knot-questions")
(declare-function workbench-knot--read "knot-reader")
(declare-function workbench-knot-drafts "knot-reader")
(declare-function workbench-knot-new "knot-reader")
(declare-function workbench-knot-reconcile "knot-reader")
(declare-function workbench-knot-return "knot-reader")
(declare-function workbench-knot-save "knot-reader")
(declare-function workbench-knot--bind "knot-ui")
(declare-function workbench-knot--layout "knot-ui")
(declare-function workbench-knot--panel-version "knot-ui")
(declare-function workbench-knot--redraw "knot-ui")
(declare-function workbench-knot--render "knot-ui")
(declare-function workbench-knot--status "knot-ui")
(declare-function workbench-knot--tracking "knot-ui")
(declare-function workbench-knot--view "knot-ui")

(defvar workbench-knot--owner)
(defvar workbench-knot--panel-key)
(defvar workbench-knot--role)
(defvar workbench-knot-graph-mode-map)
(defvar workbench-knot-panel-mode-map)
(defvar workbench-knot-reader-mode-map)
(defvar workbench-knot-start-tab)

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

(defun workbench-knot--accent ()
  (or (face-foreground 'font-lock-function-name-face nil t)
      (face-foreground 'default nil t)))

(defun workbench-knot--tone (face amount)
  "Mix a theme colour into the editor background in graphical buffers."
  (format "#%06x" (logand #xffffff
                          (workbench-canvas-mix (workbench-knot--colour 'default t)
                                                (workbench-knot--colour face) amount))))

(defun workbench-knot--chip-face (active &optional header)
  (if (workbench-view-graphics-p)
      (let* ((bg (cond (active (workbench-knot--tone 'font-lock-function-name-face 0.14))
                       (header (face-background 'header-line nil t))
                       (t (workbench-knot--tone 'default 0.08))))
             (colour (if active (workbench-knot--accent) (face-foreground 'default nil t))))
        (list :foreground colour :background bg :weight (if active 'bold 'normal)
              :box (list :color bg :line-width (if header '(8 . 8) '(6 . 4)))))
    (if active 'highlight 'bold)))

(defvar workbench-knot--header-map
  (let ((map (make-sparse-keymap)))
    (dolist (event '([header-line down-mouse-1] [header-line double-down-mouse-1]))
      (define-key map event #'ignore))
    (dolist (event '([header-line mouse-1] [header-line double-mouse-1]))
      (define-key map event #'workbench-knot--header-click))
    map))

(defun workbench-knot--header-button (label action &optional active)
  (propertize (concat " " label " ")
              'face (workbench-knot--chip-face active t) 'mouse-face 'mode-line-highlight
              'pointer 'hand 'help-echo label 'workbench-knot-action action
              'local-map workbench-knot--header-map))

(defun workbench-knot--header-click (event)
  (interactive "e")
  (let* ((pos (event-start event)) (pair (posn-string pos)))
    (when (and pair (window-live-p (posn-window pos)))
      (select-window (posn-window pos))
      (when-let* ((action (get-text-property (cdr pair) 'workbench-knot-action (car pair))))
        (workbench-knot--act action)))))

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

(defvar workbench-knot--button-map
  (let ((map (make-sparse-keymap)))
    (set-keymap-parent map button-map)
    ;; Two different panes can place successive targets at the same pixels.
    ;; Even when Emacs reports a double click, follow the current target.
    (dolist (event '([double-down-mouse-1] [triple-down-mouse-1]))
      (define-key map event #'ignore))
    (dolist (event '([double-mouse-1] [triple-mouse-1]))
      (define-key map event #'push-button))
    map))

(defun workbench-knot--link (label action &optional face hint)
  "Use real text buttons. The payload is data, never a Lisp form to evaluate."
  (insert-text-button
   label 'face (or face 'font-lock-function-name-face) 'keymap workbench-knot--button-map
   'workbench-knot-action action 'help-echo (or hint label) 'follow-link t
   'action (lambda (button)
             (workbench-knot--act (button-get button 'workbench-knot-action)))))

(defun workbench-knot--row-button (start action hint)
  "Turn the styled text after START into one continuous mouse and TAB target."
  (add-face-text-property start (point) 'default t)
  (make-text-button start (point) 'workbench-knot-action action 'keymap workbench-knot--button-map
                    'mouse-face 'highlight 'pointer 'hand 'follow-link t 'help-echo hint
                    'action (lambda (button)
                              (workbench-knot--act (button-get button 'workbench-knot-action)))))

(defun workbench-knot--rule ()
  "Keep rows separate without imposing a colour scheme or fixed pixel width."
  (when (workbench-view-graphics-p)
    (insert "   " (propertize " " 'display '(space :align-to (- right 3))
                                'face (list :strike-through (workbench-knot--tone 'default .14)))))
  (insert "\n"))

(defun workbench-knot--chip (label action &optional active hint)
  (workbench-knot--link (concat " " label " ") action (workbench-knot--chip-face active) hint))

(defun workbench-knot--one-line (text width &optional keep-end)
  "Fit TEXT on one line. KEEP-END distinguishes long titles with a shared prefix."
  (let* ((flat (replace-regexp-in-string "[ \t\n\r]+" " " text))
         (room (max 3 width))
         (size (and keep-end (string-width flat))))
    (if (and keep-end (>= room 8) (> size room))
        (let* ((tail (min 14 (max 3 (/ room 3))))
               (start (if (and (string-match " [^ ]+\\'" flat)
                               (<= (string-width (match-string 0 flat)) tail))
                          (- size (string-width (match-string 0 flat)))
                        (- size tail)))
               (end (truncate-string-to-width flat size start)))
          (concat (string-trim-right
                   (truncate-string-to-width flat (- room (string-width end) (string-width "…"))))
                  "…" end))
      (truncate-string-to-width flat room nil nil "…"))))

(defun workbench-knot--right-gap (width)
  (propertize " " 'display (list 'space :align-to (list '- 'right width))))

(defun workbench-knot--page-title (label &optional count)
  (insert "\n   " (propertize label 'face
                              (if (workbench-view-graphics-p)
                                  '(:inherit variable-pitch :height 1.58 :weight bold)
                                'workbench-dashboard-title)))
  (when count (insert "    " (propertize count 'face 'shadow)))
  (insert "\n\n"))

(defun workbench-knot--side-link (label action active &optional indent)
  (let* ((left (+ 2 (or indent 0)))
         (width (max 10 (- (window-body-width) left 4)))
         (title (workbench-knot--one-line label width t)))
    (insert (make-string left ?\s))
    (workbench-knot--link
     (concat (if active "› " "  ") title (make-string (max 0 (- width (string-width title))) ?\s))
     action (if active (workbench-knot--chip-face t) 'default) label)
    (insert "\n")))

(defun workbench-knot--pager (offset total length topic)
  (when (> total length)
    (insert "\n   ")
    (when (> offset 0) (workbench-knot--chip "‹ Previous" (append topic '(-1))))
    (insert (format "    %d–%d of %d    " (1+ offset) (min total (+ offset length)) total))
    (when (< (+ offset length) total) (workbench-knot--chip "Next ›" (append topic '(1))))
    (insert "\n")))

(defun workbench-knot--page-layout (s desk &optional sidebar)
  (workbench-knot--save-place s)
  (setf (workbench-knot--desk-trail desk) nil (workbench-knot--desk-reading desk) nil)
  (delete-other-windows)
  (let* ((main (selected-window)) (wide (>= (window-total-width main) 94))
         (browse (eq 'library (workbench-knot--desk-tab desk)))
         (role (if browse 'catalogue 'questions)) (side (if browse 'shelf 'presets)))
    (switch-to-buffer (workbench-knot--view s (if (and sidebar (not wide)) side role)))
    (when (and wide (workbench-knot--desk-sidebar desk))
      (set-window-buffer (split-window main (- (min (if browse 38 34) (/ (window-total-width main) 3))) 'left)
                         (workbench-knot--view s side)))
    (dolist (window (window-list nil 'no-minibuffer))
      (workbench-knot--restore-place window))
    (unless browse (workbench-knot--ensure-question s desk))
    (workbench-knot--redraw s)))

(defun workbench-knot--arrange (s &optional tab sidebar)
  "Switch the current frame's view without resetting the map, editor or query."
  (let* ((desk (workbench-knot--desk-for s))
         (target (or tab (workbench-knot--desk-tab desk))))
    (workbench-knot--freeze s)
    (unless (eq target 'questions) (workbench-knot--cancel-question desk))
    (setf (workbench-knot--desk-tab desk) target)
    (if (eq target 'graph)
        (let ((seen (workbench-knot--desk-graph-seen desk)))
          (workbench-knot--layout s nil seen)
          (unless seen (workbench-knot--animate s)))
      (workbench-knot--page-layout s desk sidebar))))

(defun workbench-knot--repage (s &optional top)
  "Update just visible Library and Questions panes in this frame."
  (dolist (win (window-list nil 'no-minibuffer))
    (with-selected-window win
      (when (and (eq s workbench-knot--owner) (workbench-knot--page-p))
        (when (and top (memq workbench-knot--role '(catalogue questions)))
          (goto-char 1) (set-window-start win 1))
        (workbench-knot--render s win)
        (setq workbench-knot--panel-key (workbench-knot--panel-version s))))))

(defun workbench-knot--show (s id &optional edge)
  (workbench-knot--select s id t t)
  (when (and edge (not (workbench-knot--layer-p s (workbench-knot--relation s edge))))
    (setf (workbench-knot--layer s) nil))
  (setf (workbench-knot--edge s) edge
        (workbench-knot--inspector s) (and edge t))
  (workbench-knot--layout s (when edge 'inspector)))

(defvar workbench-knot--finish-filter nil)

(defun workbench-knot--act (action)
  (when (and workbench-knot--finish-filter (active-minibuffer-window))
    (funcall workbench-knot--finish-filter action))
  (let ((s workbench-knot--owner))
    (unless (workbench-knot--active-p s) (user-error "Reopen KNOT for this profile"))
    (let ((desk (workbench-knot--desk-for s)))
      (pcase action
        (`(tab ,key) (workbench-knot--arrange s key))
        ('return (workbench-knot-return))
        ('reading (workbench-knot--toggle-reading s))
        (`(connections ,id)
         (workbench-knot--select s id t t)
         (setf (workbench-knot--inspector s) t)
         (workbench-knot--layout s 'inspector))
        ('refresh (workbench-knot-refresh))
        ('new (workbench-knot-new))
        ('drafts (workbench-knot-drafts))
        ('save (workbench-knot-save))
        ('reconcile (workbench-knot-reconcile))
        ('sidebar
         (let* ((narrow (< (frame-width) 94))
                (expanded (seq-some
                           (lambda (window)
                             (memq (buffer-local-value 'workbench-knot--role (window-buffer window))
                                   '(shelf presets)))
                           (window-list nil 'no-minibuffer))))
           (setf (workbench-knot--desk-sidebar desk)
                 (or narrow (not expanded)))
           (workbench-knot--arrange s nil (and narrow (not (memq workbench-knot--role '(shelf presets)))))))
        (`(read ,id) (workbench-knot--read s id))
        (`(pin ,pin) (workbench-knot--read s nil pin))
        (`(show ,id) (workbench-knot--show s id))
        (`(claim ,key)
         (workbench-knot--show s (gethash "from" (workbench-knot--relation s key)) key))
        (`(disclose ,key) (workbench-knot--disclose s desk key))
        (`(ask . ,args) (workbench-knot--ask s desk args))
        (`(browse . ,args) (workbench-knot--browse s desk args))
        (`(graph . ,args) (workbench-knot--graph-action s args))))))

(defun workbench-knot-tab ()
  (interactive)
  (workbench-knot--act (list 'tab (pcase last-command-event
                                    (?1 'library) (?2 'graph) (?3 'questions)))))

(defun workbench-knot--page-search ()
  (interactive)
  (workbench-knot--act
   (if (memq workbench-knot--role '(catalogue shelf)) '(browse search) '(ask search))))

(defun workbench-knot--page-keys ()
  (when (fboundp 'evil-set-initial-state)
    (evil-set-initial-state 'workbench-knot-page-mode 'normal))
  (dolist (map (list workbench-knot-graph-mode-map workbench-knot-panel-mode-map
                     workbench-knot-page-mode-map workbench-knot-reader-mode-map))
    (workbench-knot--bind map '("C-c 1" "C-c 2" "C-c 3") #'workbench-knot-tab))
  (let ((map workbench-knot-page-mode-map))
    (workbench-knot--bind map '("TAB" "<tab>") #'forward-button)
    (workbench-knot--bind map '("<backtab>") #'backward-button)
    (workbench-knot--bind map '("RET" "<return>") #'push-button)
    (workbench-knot--bind map '("/") #'workbench-knot--page-search)
    (workbench-knot--bind map '("n") #'workbench-knot-new)
    (workbench-knot--bind map '("r") #'workbench-knot-refresh)
    (workbench-knot--bind map '("D") #'workbench-knot-drafts)
    (workbench-knot--bind map '("b") (lambda () (interactive) (workbench-knot--act 'sidebar)))))
