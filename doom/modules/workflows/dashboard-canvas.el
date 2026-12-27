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

(defun workbench-panel-columns (&optional window)
  "Return usable text columns in WINDOW, including native text scaling."
  (if (and (bound-and-true-p text-scale-mode) (display-graphic-p (window-frame window)))
      ;; A bare string-pixel-width ignores the buffer's face remapping.
      (max 1 (floor (window-body-width window t) (max 1 (window-font-width window))))
    (window-body-width window)))

(defun workbench-panel--geometry ()
  "Fit every visible copy, falling back to text for mixed terminals."
  (when-let* ((workbench-dashboard-canvas)
              (windows (get-buffer-window-list (current-buffer) nil 'visible))
              ((seq-every-p (lambda (w) (workbench-canvas-available-p (window-frame w))) windows))
              (target (workbench-view-window (current-buffer)))
              (frame (window-frame target))
              (zoom (workbench-panel--zoom frame))
              (scale (/ zoom 100.0))
              (available (- (window-body-width target t) 6))
              (width (min 1480 (floor available scale)))
              ((and (>= width 330)
                    (seq-every-p (lambda (w) (>= (window-body-height w t) (* scale 370))) windows))))
    (list width zoom (workbench-canvas-common-scale windows)
          custom-enabled-themes (face-background 'default frame) (face-foreground 'default frame))))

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

(defun workbench-panel-insert (height paint alternate)
  "Insert a Canvas overview or return nil to request a native rendering.
HEIGHT maps design width to logical height.  PAINT receives the brush
and design width.  ALTERNATE remains readable in the underlying buffer."
  (setq workbench-panel--layout (workbench-panel--geometry)
        workbench-panel--hits nil)
  (if (not workbench-panel--layout)
      (setq workbench-panel--image nil)
    (condition-case nil
        (pcase-let* ((`(,w ,zoom ,k . ,_) workbench-panel--layout)
                     (unit (/ zoom 100.0))
                     (width (round (* w unit)))
                     (h (round (* (funcall height w) unit))))
          (setq workbench-panel--image (workbench-canvas-image workbench-panel--image width h k))
          (funcall paint (workbench-panel--brush t) w)
          (workbench-canvas-insert workbench-panel--image alternate
                                   'keymap workbench-panel--map 'pointer 'arrow
                                   'cursor-intangible t)
          (insert "\n")
          t)
      (error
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
  (not (equal workbench-panel--layout (workbench-panel--geometry))))

(provide 'workbench-dashboard-canvas)
;;; dashboard-canvas.el ends here
