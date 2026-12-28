;;; knot-commands.el --- Dispatch native buttons, header links and keys -*- lexical-binding: t; -*-

(require 'workbench-knot-types
         (expand-file-name "knot-types" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-ui
         (expand-file-name "knot-ui" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-tabs
         (expand-file-name "knot-tabs" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-graph
         (expand-file-name "knot-graph" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-reader
         (expand-file-name "knot-reader" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-mouse
         (expand-file-name "knot-mouse" (file-name-directory (macroexp-file-name))))

(require 'button)

(declare-function workbench-knot--active-p "knot-data")
(declare-function workbench-knot--relation "knot-data")
(declare-function workbench-knot-refresh "knot-data")
(declare-function workbench-knot-preview-slides "knot-slides")
(defvar workbench-knot--owner)

(autoload 'workbench-knot-preview-slides
  (expand-file-name "knot-slides" (file-name-directory load-file-name)) nil t)
(defvar workbench-slides-buffer-preview-function)

(defun workbench-knot--reader-preview ()
  "Route Slides to the active note only while reader mode is enabled."
  (setq-local workbench-slides-buffer-preview-function
              (and workbench-knot-reader-mode #'workbench-knot-preview-slides)))

(add-hook 'workbench-knot-reader-mode-hook #'workbench-knot--reader-preview)
(define-key workbench-knot-reader-mode-map (kbd "C-c C-g") #'workbench-knot-return)
(define-key workbench-knot-reader-mode-map (kbd "C-c C-p") #'workbench-knot-preview-slides)

(defun workbench-knot--act (action)
  (when (and workbench-knot--finish-filter (active-minibuffer-window))
    (funcall workbench-knot--finish-filter action))
  (let ((s workbench-knot--owner))
    (unless (workbench-knot--active-p s) (user-error "Reopen KNOT for this profile"))
    (let ((desk (workbench-knot--desk-for s)))
      ;; A click can start another search. Always unwind the previous prompt
      ;; and its timer before dispatching the next action.
      (while (equal action '(browse search))
        (setq action (workbench-knot--filter-library s desk)))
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

(defun workbench-knot--page-sidebar ()
  (interactive)
  (workbench-knot--act 'sidebar))

(defun workbench-knot--header-click (event)
  (interactive "e")
  (let* ((pos (event-start event)) (pair (posn-string pos)))
    (when (and pair (window-live-p (posn-window pos)))
      (select-window (posn-window pos))
      (when-let* ((action (get-text-property (cdr pair) 'workbench-knot-action (car pair))))
        (workbench-knot--act action)))))

(let ((map workbench-knot--header-map))
  (dolist (event '([header-line down-mouse-1] [header-line double-down-mouse-1]))
    (define-key map event #'ignore))
  (dolist (event '([header-line mouse-1] [header-line double-mouse-1]))
    (define-key map event #'workbench-knot--header-click)))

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

(define-button-type 'workbench-knot-link
  'keymap workbench-knot--button-map 'follow-link t
  'action (lambda (button)
            (workbench-knot--act (button-get button 'workbench-knot-action))))

(defun workbench-knot-help ()
  (interactive)
  (message "hjkl move · Shift pan · arrows nudge · m motion · +/- zoom · 0 fit · c centre · x/z depth · f focus · o overview · a links · [ ] history · b/i panes · Tab cycle · q map · n new · D drafts · r refresh"))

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

(provide 'workbench-knot-commands)
;;; knot-commands.el ends here
