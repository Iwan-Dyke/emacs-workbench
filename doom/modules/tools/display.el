;;; tools/display.el -*- lexical-binding: t; -*-

;; Shared window handling and rendering for Workbench views.

(require 'cl-lib)

(declare-function hl-line-highlight "hl-line")
(declare-function evil-define-key* "ext:evil-core")
(declare-function evil-set-initial-state "ext:evil-core")
(defvar hl-line-overlay)

(defun workbench-view-choose-private (prompt candidates &optional ordered)
  "Return the value of a labelled entry in CANDIDATES without saving history.
With ORDERED preserve the supplied order and number only ambiguous lists."
  (unless candidates (user-error "No matches"))
  (let* ((history-add-new-input nil)
         (completion-extra-properties
          (if ordered '(:display-sort-function identity :cycle-sort-function identity)
            completion-extra-properties))
         (choices (if (and ordered (= (length candidates)
                                      (length (delete-dups (mapcar #'car candidates)))))
                      candidates
                    (cl-loop for (label . value) in candidates for n from 1
                             collect (cons (format "%s   · %d" label n) value)))))
    (cdr (assoc (completing-read prompt choices nil t nil t (when ordered "")) choices))))

(defun workbench-view-numbered-actions (label command count)
  "List COUNT digit shortcuts for COMMAND without copying item names.
LABEL describes the kind of item. The real digit selects it at dispatch."
  (cl-loop for digit from 1 to (min 9 count)
           collect (list (number-to-string digit) command (format "%s %d" label digit))))

(defun workbench-view-bind-keys (map bindings &optional mode)
  "Install BINDINGS in MAP and its Evil normal state, in the same order.
Each entry is (KEY COMMAND). KEY can be a `kbd' string, a vector or a
list of alternatives. Optionally start MODE in normal state. Return MAP."
  (let (pairs)
    (pcase-dolist (`(,keys ,command) bindings)
      (dolist (key (ensure-list keys))
        (let ((event (if (stringp key) (kbd key) key)))
          (define-key map event command)
          (push event pairs)
          (push command pairs))))
    (with-eval-after-load 'evil
      (when mode (evil-set-initial-state mode 'normal))
      (when pairs (apply #'evil-define-key* 'normal map (reverse pairs)))))
  map)

(defun workbench-view-text-only-p (&optional theme)
  "Whether THEME asks for text even on graphical displays.
By default consult the enabled themes, independent of startup preferences."
  (and (memq 'workbench-matrix-terminal (if theme (list theme) custom-enabled-themes)) t))

(defun workbench-view-graphics-p (&optional frame)
  "Whether a Workbench view may use graphics on FRAME.
Frame ownership, geometry and explicit file exports are independent of this."
  (and (not (workbench-view-text-only-p)) (display-graphic-p frame)))

(defun workbench-view-font-width (window)
  "Measure a column in WINDOW without moving point during a background redraw.
Emacs temporarily selects WINDOW to measure its remapped font. That
can replace the insertion point with the nonselected pane's window point."
  (save-excursion (max 1 (window-font-width window))))

(defun workbench-view-font-zoom (frame &optional text-scale)
  "Choose a supported UI percentage for FRAME and optional buffer TEXT-SCALE.
The native row height already accounts for desktop and monitor font sizing.
The number of backing pixels per display pixel is a separate decision."
  (let ((height (* (frame-char-height frame) (or text-scale 1))))
    (cond ((< height 16) 85) ((< height 20) 100) ((< height 23) 115)
          ((< height 27) 130) ((< height 31) 150) ((< height 36) 175) (t 200))))

(defun workbench-view-check-graphics ()
  "Explain how to restore graphics before changing a local view preference."
  (when (workbench-view-text-only-p)
    (user-error "Text only. Choose a graphical theme with SPC e t")))

;; Doom uses an actual PBM image to size these two segments, even when
;; modeline icons are off. Keep the rest of the user's modeline in place.
(with-eval-after-load 'doom-modeline-segments
  (dolist (segment '(doom-modeline-segment--bar doom-modeline-segment--hud))
    (when (fboundp segment)
      (advice-add segment :before-while #'workbench-view-graphics-p))))

(defun workbench-call-with-window-recovery (function &rest args)
  "Call FUNCTION with ARGS and keep its layout only when it finishes.
Restore the current frame on errors and quits, then propagate the signal."
  (let ((original (current-window-configuration))
        finished)
    (unwind-protect
        (prog1 (apply function args) (setq finished t))
      (unless finished
        (set-window-configuration original)))))

(defvar-local workbench--view-mode nil
  "Dashboard mode that owns a view while its initial content is loading.")

(defun workbench-view-buffer (name mode)
  "Claim an empty buffer for MODE or reuse a matching dashboard named NAME.
Never erase files, running processes or other buffers that happen to
share a Workbench name."
  (with-current-buffer (get-buffer-create name)
    (unless (and (not buffer-file-name) (not (get-buffer-process (current-buffer)))
                 (or (derived-mode-p mode)
                     (eq mode workbench--view-mode)
                     (and (eq major-mode 'fundamental-mode)
                          (zerop (buffer-size)) (not (buffer-modified-p)))))
      (user-error "Buffer %s is in use. Rename it before opening the dashboard" name))
    (setq workbench--view-mode mode)
    (current-buffer)))

(defun workbench-view-window (buffer)
  "Return the narrowest visible window displaying BUFFER.
A single rendered buffer can be on screen in multiple client frames.
Fall back to the selected window while preparing a hidden view."
  (let (smallest)
    (dolist (window (get-buffer-window-list buffer nil 'visible))
      (when (or (not smallest)
                (< (window-body-width window t) (window-body-width smallest t)))
        (setq smallest window)))
    (or smallest (selected-window))))

(defun workbench-view-release (name mode)
  "Release a generated view NAME owned by MODE, keeping files and user buffers."
  (when-let* ((buffer (get-buffer name)))
    (with-current-buffer buffer
      (when (and (or (derived-mode-p mode) (eq mode workbench--view-mode))
                 (not buffer-file-name) (not (get-buffer-process buffer))
                 (or buffer-read-only (not (buffer-modified-p))))
        (kill-buffer buffer)))))

(defvar-local workbench-view--resize-timer nil
  "Pending resize of this view, shared by all windows showing it.")

(defun workbench-view--cancel-resize ()
  "Release the current view's pending resize."
  (when (timerp workbench-view--resize-timer)
    (cancel-timer workbench-view--resize-timer)
    (setq workbench-view--resize-timer nil)))

(defun workbench-view--finish-resize (name buffer timer check redraw)
  "Redraw BUFFER if it still owns NAME and TIMER and CHECK warrants REDRAW.
The original window may have closed or switched buffers in the meantime."
  (when (and (buffer-live-p buffer)
             (eq timer (buffer-local-value 'workbench-view--resize-timer buffer)))
    (with-current-buffer buffer
      (setq workbench-view--resize-timer nil)
      (when-let* (((eq buffer (get-buffer name)))
                  (window (get-buffer-window buffer 'visible))
                  ((funcall check window)))
        (with-selected-window window (funcall redraw))))))

(defun workbench-view-resize (name mode delay check redraw)
  "Debounce REDRAW of the visible view NAME in MODE by DELAY seconds.
Call CHECK with a live window before scheduling and again before drawing.
The event can come from a different frame, including a deleted frame."
  (when-let* ((window (get-buffer-window name 'visible))
              (buffer (window-buffer window)))
    (with-current-buffer buffer
      (when (and (or (derived-mode-p mode) (eq workbench--view-mode mode))
                 (funcall check window))
        (workbench-view--cancel-resize)
        (add-hook 'kill-buffer-hook #'workbench-view--cancel-resize nil t)
        (add-hook 'change-major-mode-hook #'workbench-view--cancel-resize nil t)
        (let (timer)
          (setq timer (run-at-time delay nil
                                   (lambda ()
                                     (workbench-view--finish-resize name buffer timer check redraw)))
                workbench-view--resize-timer timer))))))

(defface workbench-dashboard-title
  '((t :weight bold :height 1.3))
  "Title of a text dashboard."
  :group 'workbench)

(defface workbench-dashboard-line
  '((t :inherit hl-line))
  "Face Lin remaps on a dashboard, independent of Solaire's hl-line."
  :group 'workbench)

(defface workbench-selected-row
  '((t :inherit highlight :extend t))
  "Active dashboard row in the current Workbench theme."
  :group 'workbench)

(defun workbench-view-empty-range ()
  "Suppress line highlighting with valid bounds even on Emacs 31+.
The global redisplay hook passes both bounds straight to the overlay API."
  (cons (point-min) (point-min)))

(defconst workbench-view--row-pointer
  (propertize " " 'display '(left-fringe right-triangle font-lock-keyword-face))
  "Window-local selection cue that takes no space from the table.")

(defun workbench-view-highlight-rows (identify)
  "Highlight only actionable rows, where IDENTIFY returns a non-nil key."
  ;; Repos or Slides can be the first list in a fresh daemon. Initialise
  ;; the defaults before making them local, or Lin's first mode hook can
  ;; leave the next buffer (e.g. Dired) without a default hl-line-face.
  (require 'hl-line)
  ;; Solaire's remap takes precedence over Lin for the normal hl-line face.
  ;; Give Lin its own face here, and respect a non-default user choice.
  (setq-local hl-line-face 'workbench-dashboard-line
              hl-line-sticky-flag nil
              hl-line-range-function
              (lambda ()
                (let ((row (funcall identify)))
                  ;; Share the window-specific highlight. A fringe bitmap
                  ;; leaves table columns, slide previews and text intact.
                  (when (overlayp hl-line-overlay)
                    (let ((old (overlay-get hl-line-overlay 'before-string))
                          (new (and row (workbench-view-graphics-p)
                                    (> (or (car (window-fringes)) 0) 0)
                                    workbench-view--row-pointer)))
                      (when (and (not (eq old new))
                                 (or (null old) (eq old workbench-view--row-pointer)))
                        (overlay-put hl-line-overlay 'before-string new))))
                  (if row
                      (cons (line-beginning-position) (line-beginning-position 2))
                    (workbench-view-empty-range)))))
  (when (memq (bound-and-true-p lin-face) '(nil lin-blue))
    (setq-local lin-face 'workbench-selected-row)))

(defun workbench-view-save-selections (identify)
  "Call IDENTIFY at buffer point and at each independent window point.
Save logical row identities, since replacing the buffer resets markers.
The selected window already shares buffer point."
  (cons (funcall identify)
        (mapcar (lambda (window)
                  (cons window (save-excursion
                                 (goto-char (window-point window))
                                 (funcall identify))))
                (delq (selected-window) (get-buffer-window-list nil nil t)))))

(defun workbench-view-restore-selections (selections move)
  "Restore SELECTIONS after a redraw by calling MOVE with each identity.
MOVE positions point, including when an identity has disappeared.  Leave
the user's window selection untouched during background updates."
  (funcall move (car selections))
  (save-excursion
    (dolist (entry (cdr selections))
      (let ((window (car entry)))
        (when (and (window-live-p window) (eq (window-buffer window) (current-buffer)))
          (funcall move (cdr entry))
          (set-window-point window (point))))))
  ;; Replacing text collapses Lin's highlight.  A timer or process callback
  ;; does not run post-command-hook to put it back on the selected row.
  (when (and (eq (current-buffer) (window-buffer)) (bound-and-true-p hl-line-mode))
    (hl-line-highlight)))

(defun workbench-view-save-starts (identify)
  "Save the logical content at the top of each window using IDENTIFY."
  (mapcar (lambda (window)
            (cons window (save-excursion
                           (goto-char (window-start window))
                           (funcall identify))))
          (get-buffer-window-list nil nil t)))

(defun workbench-view-restore-starts (starts move)
  "Restore window STARTS with MOVE without changing point or focus.
Let redisplay adjust when a user explicitly sorts or hides the selection."
  (save-excursion
    (dolist (entry starts)
      (let ((window (car entry)))
        (when (and (window-live-p window) (eq (window-buffer window) (current-buffer)))
          (funcall move (cdr entry))
          (set-window-start window (point) t))))))

(defun workbench-icon (fn name &optional face)
  "Call nerd-icons FN with NAME and FACE, or return an empty string.
FACE is applied via `propertize' after the icon is generated."
  (if (and (fboundp fn) (workbench-view-graphics-p))
      (let ((icon (funcall fn name)))
        (if face (propertize icon 'face face) icon))
    ""))

(defun workbench-insert-groups (groups &optional width)
  "Wrap non-nil GROUPS as units in WIDTH columns, defaulting to the window.
Each group includes its own label and optional icon or shortcut."
  (let ((available (or width (- (window-body-width) 2)))
        (used 0))
    (dolist (group groups)
      (when group
        ;; Icon fonts can consume more space than their character width.
        (let ((size (+ 2 (if (display-graphic-p)
                             (ceiling (string-pixel-width group) (frame-char-width))
                           (string-width group)))))
          (when (and (> used 0) (> (+ used size) available))
            (insert "\n")
            (setq used 0))
          (insert "  " group)
          (setq used (+ used size)))))
    (insert "\n")))

(provide 'workbench-display)
;;; tools/display.el ends here
