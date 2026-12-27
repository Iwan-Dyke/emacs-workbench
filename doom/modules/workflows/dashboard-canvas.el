;;; workflows/dashboard-canvas.el --- Native buffers with Canvas summaries -*- lexical-binding: t; -*-

;; The image is a short, replaceable overview. Buttons, text search and
;; vtable stay native. Paint and input both use logical, unscaled coordinates.
(require 'cl-lib)
(require 'seq)
(unless (featurep 'workbench-canvas-ui) (load! "../tools/canvas-ui"))
(unless (featurep 'workbench-dashboard-design) (load! "dashboard-design"))
(declare-function workbench-canvas-insert "../tools/canvas-ui")
(declare-function workbench-canvas-available-p "../tools/canvas-ui")
(declare-function workbench-canvas-common-scale "../tools/canvas-ui")
(declare-function workbench-canvas-fonts "../tools/canvas-ui")
(declare-function workbench-canvas-palette "../tools/canvas-ui")
(declare-function workbench-canvas-mix "../tools/canvas-draw")
(declare-function face-remap-add-relative "face-remap")
(declare-function face-remap-remove-relative "face-remap")
(declare-function workbench-canvas-make-brush "../tools/canvas-ui" (&rest args) t)
(declare-function workbench-canvas-image "../tools/canvas-ui")
(declare-function workbench-canvas-image-surface "../tools/canvas-ui")
(declare-function workbench-canvas-refresh "../tools/canvas-ui")
(declare-function workbench-canvas-redraw "../tools/canvas-ui")
(declare-function workbench-view-window "../tools/display")
(declare-function workbench-view-font-zoom "../tools/display")
(declare-function workbench-view-check-graphics "../tools/display")
(declare-function text-scale-set "face-remap")
(declare-function text-scale-increase "face-remap")
(declare-function text-scale-decrease "face-remap")
(defvar text-scale-mode-amount)
(defvar text-scale-mode-step)

(defcustom workbench-dashboard-canvas t
  "Use Emacs 32 Canvas for dashboard headers when the window fits."
  :group 'workbench :type 'boolean)

(defvar-local workbench-panel--image nil)
(defvar-local workbench-panel--layout nil)
(defvar-local workbench-panel--hits nil)
(defvar-local workbench-panel--column-limit nil)
(defvar-local workbench-panel--margins nil
  "Applied (WINDOW ORIGINAL INSTALLED EXTRA) entries for this buffer.")

(defvar-local workbench-panel--selection-remap nil)

(defun workbench-panel-style-selection (graphic)
  "Keep the selected row distinct from warnings in the GRAPHIC view."
  (when workbench-panel--selection-remap
    (face-remap-remove-relative workbench-panel--selection-remap)
    (setq workbench-panel--selection-remap nil))
  (when graphic
    (let* ((palette (workbench-canvas-palette))
           (colour (workbench-canvas-mix (plist-get palette :bg) (plist-get palette :accent) 0.24)))
      (setq workbench-panel--selection-remap
            (face-remap-add-relative
             'workbench-selected-row
             :background (format "#%06x" (logand colour #xffffff))
             :foreground (format "#%06x" (logand (plist-get palette :fg) #xffffff))
             :extend t)))))

(defun workbench-panel-scale-reset ()
  "Return this dashboard to the frame's normal text size."
  (interactive)
  (text-scale-set 0))

(defconst workbench-panel-keys
  '(("+" text-scale-increase) ("-" text-scale-decrease)
    ("0" workbench-panel-scale-reset) ("C-c v" workbench-panel-toggle))
  "Shortcuts shared by Workbench dashboards.")

(defun workbench-panel--zoom (frame)
  "Follow FRAME's type size and the buffer's native text scaling."
  (workbench-view-font-zoom
   frame (and (bound-and-true-p text-scale-mode)
              (expt (or (bound-and-true-p text-scale-mode-step) 1.2) text-scale-mode-amount))))

(defun workbench-panel--columns (window)
  "Return usable text columns in WINDOW, including native text scaling."
  (if (and (bound-and-true-p text-scale-mode) (display-graphic-p (window-frame window)))
      ;; A bare string-pixel-width ignores the buffer's face remapping.
      (max 1 (floor (window-body-width window t) (max 1 (window-font-width window))))
    (window-body-width window)))

(defun workbench-panel-columns (&optional window text-limit)
  "Fit native rows to WINDOW or all visible copies of a graphical panel.
TEXT-LIMIT preserves the view's existing line length in text mode."
  (if-let* ((workbench-panel--margins)
            (windows (get-buffer-window-list (current-buffer) nil 'visible)))
      (cl-loop for w in windows minimize (workbench-panel--columns w))
    (let ((columns (workbench-panel--columns window)))
      (if text-limit (min columns text-limit) columns))))

(defun workbench-panel-heading (title columns &optional indent)
  "Insert TITLE and a muted rule up to COLUMNS, with INDENT spaces.
Keep the rule out of search, selection and the underlying text."
  (let* ((pad (or indent 2))
         (rule (- columns pad (string-width title) 2)))
    (insert (make-string pad ?\s) (propertize title 'face 'font-lock-keyword-face))
    (when (> rule 2)
      (insert "  " (propertize " " 'face 'shadow 'display (make-string rule ?─))))
    (insert "\n")))

;; Emacs saves window margins across temporary splits and workspace changes.
;; Keep their ownership in the same in-memory configuration, never on disk.
(add-to-list 'window-persistent-parameters '(workbench-panel-gutters . t))

(defun workbench-panel--gutters (w)
  "Return W's applied (BUFFER ORIGINAL INSTALLED EXTRA) if still owned."
  (let ((saved (window-parameter w 'workbench-panel-gutters)))
    (and (eq (car-safe saved) (window-buffer w))
         (equal (nth 2 saved) (window-margins w))
         saved)))

(defun workbench-panel--fit (windows limit)
  "Plan one centred body for WINDOWS, with a maximum of about LIMIT columns.
Margins use frame columns even when the text has been scaled.  Measure
before our own margins so repeated resize checks cannot shrink the view."
  (let (target width panes margins)
    (dolist (w windows)
      (let* ((unit (frame-char-width (window-frame w)))
             (font (if (bound-and-true-p text-scale-mode) (max 1 (window-font-width w)) unit))
             (saved (workbench-panel--gutters w))
             (original (if saved (nth 1 saved) (window-margins w)))
             (pixels (+ (window-body-width w t) (if saved (* 2 unit (nth 3 saved)) 0)))
             (columns (/ pixels font))
             (gutter (cond ((> columns 90) 2) ((> columns 60) 1) (t 0)))
             (extra (max gutter (/ (- pixels (* limit font)) (* 2 unit))))
             (body (- pixels (* 2 unit extra))))
        (push (list w original unit pixels) panes)
        (when (or (null width) (< body width))
          (setq target w width body))))
    ;; A shared buffer has a single image. Centre it independently in each
    ;; frame, rounding down the margin so the image can never wrap.
    (pcase-dolist (`(,w ,original ,unit ,pixels) panes)
      (let* ((extra (/ (- pixels width) (* 2 unit)))
             (installed (if (zerop extra) original
                          (cons (+ extra (or (car original) 0))
                                (+ extra (or (cdr original) 0))))))
        (push (list w original installed extra) margins)))
    (list target width margins)))

(defvar workbench-panel--flexible (cons 0 0)
  "Distinct by identity so we never unset another mode's min-margins.")

(defun workbench-panel--release (w &optional inherited)
  "Return W's own or INHERITED margins without undoing a user's change."
  (let ((saved (or inherited (workbench-panel--gutters w))))
    (when (window-parameter w 'workbench-panel-gutters)
      (set-window-parameter w 'workbench-panel-gutters nil))
    (when (eq (window-parameter w 'min-margins) workbench-panel--flexible)
      (set-window-parameter w 'min-margins nil))
    (when-let* ((original (nth 1 saved)))
      (set-window-margins w (car original) (cdr original)))))

(defun workbench-panel--release-copy (frame)
  "Release gutters inherited by a new or repurposed pane on FRAME.
Emacs copies margins and min-margins on split, but does not copy our
window parameter. Clear them before measuring either half of a split."
  (dolist (w (window-list frame 'nomini))
    (cond
     ((window-parameter w 'workbench-panel-gutters)
      (if (and (workbench-panel--gutters w) (> (window-body-width w t) 0))
          ;; Restoring a configuration restores our gutters, but Emacs
          ;; doesn't persist its own min-margins parameter by default.
          (unless (window-parameter w 'min-margins)
            (set-window-parameter w 'min-margins workbench-panel--flexible))
        (workbench-panel--release w)))
     ((eq (window-parameter w 'min-margins) workbench-panel--flexible)
      (workbench-panel--release
       w (cl-find (window-margins w)
                  (buffer-local-value 'workbench-panel--margins (window-buffer w))
                  :key #'caddr :test #'equal))))))

(add-hook 'window-size-change-functions #'workbench-panel--release-copy -10)

(defun workbench-panel--set-margins (&optional plan)
  "Apply PLAN, or give back only the margins this buffer still owns."
  (when (or plan workbench-panel--margins workbench-panel--column-limit)
    (dolist (w (get-buffer-window-list (current-buffer) nil t))
      (unless (assq w plan) (workbench-panel--release w))))
  (pcase-dolist (`(,w ,original ,wanted ,extra) plan)
    ;; Decorative space must never become a minimum window width.
    (if (zerop extra)
        (workbench-panel--release w)
      (unless (window-parameter w 'min-margins)
        (set-window-parameter w 'min-margins workbench-panel--flexible))
      (set-window-parameter w 'workbench-panel-gutters
                            (list (current-buffer) original wanted extra))
      (unless (equal (window-margins w) wanted)
        (set-window-margins w (car wanted) (cdr wanted)))))
  (setq workbench-panel--margins plan)
  (when plan
    (add-hook 'change-major-mode-hook #'workbench-panel--set-margins nil t)
    (add-hook 'kill-buffer-hook #'workbench-panel--set-margins nil t)))

(defun workbench-panel--geometry ()
  "Fit every visible copy, falling back to text for mixed terminals.
Mixed dashboards use the same measure for Canvas and native rows.  Home
centres its own page, so it keeps its independent logical width."
  (when-let* ((workbench-dashboard-canvas)
              (windows (get-buffer-window-list (current-buffer) nil 'visible))
              ((seq-every-p (lambda (w) (workbench-canvas-available-p (window-frame w))) windows))
              (target (workbench-view-window (current-buffer))))
    (let* ((fit (and workbench-panel--column-limit
                     (workbench-panel--fit windows workbench-panel--column-limit)))
           (frame (window-frame (or (car fit) target)))
           (zoom (workbench-panel--zoom frame))
           (scale (/ zoom 100.0))
           (width (if fit (floor (- (nth 1 fit) 2) scale)
                    (min 1480 (floor (- (window-body-width target t) 6) scale)))))
      (when (and (>= width 330)
                 (seq-every-p (lambda (w) (>= (window-body-height w t) (* scale 370))) windows))
        (list width zoom (workbench-canvas-common-scale windows)
              custom-enabled-themes (face-background 'default frame) (face-foreground 'default frame)
              (nth 2 fit))))))

(defun workbench-panel-hit (x y width height command)
  "Register a logical rectangle running COMMAND in the clicked window."
  (push (list x y (+ x width) (+ y height) command) workbench-panel--hits))

(defun workbench-panel--target (x y)
  "Return the action at image-local X, Y in logical display pixels."
  (let ((unit (/ (nth 1 workbench-panel--layout) 100.0)))
    (cl-loop for (left top right bottom action) in workbench-panel--hits
             when (and (<= (* unit left) x) (< x (* unit right))
                       (<= (* unit top) y) (< y (* unit bottom)))
             return action)))

(defun workbench-panel-click (event)
  "Activate an image target without capturing mouse clicks on native rows."
  (interactive "e")
  (let* ((pos (event-start event)) (window (posn-window pos)))
    (when (window-live-p window)
      (select-window window)
      (when-let* ((workbench-panel--layout)
                  (xy (posn-object-x-y pos))
                  (action (workbench-panel--target (car xy) (cdr xy))))
        (funcall action)))))

(defvar workbench-panel--map
  (let ((map (make-sparse-keymap)))
    (define-key map [down-mouse-1] #'ignore)
    (define-key map [mouse-1] #'workbench-panel-click)
    map))

(defun workbench-panel--brush (&optional clear)
  "Wrap the current panel's pixels. CLEAR starts a full repaint."
  (let ((zoom (nth 1 workbench-panel--layout))
        (k (nth 2 workbench-panel--layout))
        (palette (workbench-canvas-palette)))
    (workbench-canvas-make-brush
     :surface (workbench-canvas-image-surface workbench-panel--image
                                              (and clear (plist-get palette :bg)))
     :fonts (workbench-canvas-fonts k zoom) :colours palette :scale (* (/ zoom 100.0) k))))

(defun workbench-panel-repaint (paint)
  "Run PAINT on an unchanged panel, preserving its text and click targets.
Return nil if a full render is needed instead."
  (when (and workbench-panel--image workbench-panel--layout)
    (condition-case nil
        (progn
          (funcall paint (workbench-panel--brush))
          (workbench-canvas-refresh workbench-panel--image)
          t)
      (error nil))))

(defun workbench-panel-insert (height paint alternate &optional layout)
  "Insert a Canvas overview or return nil to request a native rendering.
HEIGHT maps design width to logical height.  PAINT receives the brush
and design width.  ALTERNATE remains readable in the underlying buffer.
LAYOUT is table, project or list for a panel above native rows.  Measure
those rows after insertion so the header and body share the same edges."
  (setq workbench-panel--column-limit (pcase layout ('table 216) ('project 176) ('list 148))
        workbench-panel--layout (workbench-panel--geometry)
        workbench-panel--hits nil)
  (if (not workbench-panel--layout)
      (progn (workbench-panel--set-margins) (setq workbench-panel--image nil))
    (condition-case nil
        (pcase-let* ((`(,w ,zoom ,k . ,_) workbench-panel--layout)
                     (unit (/ zoom 100.0))
                     (width (round (* w unit)))
                     (h (round (* (funcall height w) unit))))
          (setq workbench-panel--image (workbench-canvas-image workbench-panel--image width h k))
          (funcall paint (workbench-panel--brush t) w)
          (workbench-panel--set-margins (nth 6 workbench-panel--layout))
          (workbench-canvas-insert workbench-panel--image alternate
                                   'keymap workbench-panel--map 'pointer 'arrow
                                   'cursor-intangible t)
          (insert "\n")
          t)
      (error
       (workbench-panel--set-margins)
       (setq workbench-panel--image nil workbench-panel--hits nil)
       (message "Workbench: Canvas unavailable, using text")
       nil))))

(defun workbench-panel-toggle ()
  "Switch between text and automatic fit in this dashboard only."
  (interactive)
  (workbench-view-check-graphics)
  (setq-local workbench-dashboard-canvas (not workbench-dashboard-canvas))
  (workbench-canvas-redraw))

(defun workbench-panel--changed (_window)
  "Return non-nil if the cached presentation has gone out of date."
  (or (not (equal workbench-panel--layout (workbench-panel--geometry)))
      ;; Showing a buffer again can reset margins without changing its size.
      (seq-some (lambda (entry)
                  (not (equal (window-margins (car entry)) (nth 2 entry))))
                workbench-panel--margins)))

(provide 'workbench-dashboard-canvas)
;;; dashboard-canvas.el ends here
