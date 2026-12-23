;;; workflows/dashboard-canvas.el --- Native buffers with Canvas summaries -*- lexical-binding: t; -*-

;; The image is a short, replaceable overview. Buttons, text search and
;; vtable stay native. Paint and input both use logical, unscaled coordinates.
(require 'cl-lib)
(require 'seq)
(unless (featurep 'workbench-canvas-ui) (load! "../tools/canvas-ui"))
(declare-function canvas-refresh "ext:image.c" (image &optional immediate) t)
(declare-function workbench-canvas-available-p "../tools/canvas-ui")
(declare-function workbench-canvas-pixel-scale "../tools/canvas-ui")
(declare-function workbench-canvas-fonts "../tools/canvas-ui")
(declare-function workbench-canvas-palette "../tools/canvas-ui")
(declare-function workbench-canvas-make-brush "../tools/canvas-ui" (&rest args) t)
(declare-function workbench-canvas-make-surface "../tools/canvas-draw")
(declare-function workbench-view-resize "../tools/display")
(declare-function workbench-view-window "../tools/display")
(declare-function text-scale-set "face-remap")
(declare-function text-scale-increase "face-remap")
(declare-function text-scale-decrease "face-remap")
(defvar text-scale-mode-amount)
(defvar text-scale-mode-step)

(defcustom workbench-dashboard-canvas t
  "Use Emacs 32 Canvas summaries in Repos and project buffers when they fit."
  :group 'workbench :type 'boolean)

(defvar-local workbench-panel--image nil)
(defvar-local workbench-panel--layout nil)
(defvar-local workbench-panel--hits nil)
(defvar-local workbench-panel--redraw nil)
(defvar-local workbench-panel--needs-redraw nil)

(defun workbench-panel-scale-reset ()
  "Return this dashboard to the frame's normal text size."
  (interactive)
  (text-scale-set 0))

(defconst workbench-panel-keys
  '(("+" text-scale-increase) ("-" text-scale-decrease)
    ("0" workbench-panel-scale-reset) ("C-c v" workbench-panel-toggle))
  "Shortcuts shared by the project and repository dashboards.")

(defun workbench-panel--zoom (frame)
  "Follow FRAME's type size and the buffer's native text scaling."
  (let* ((step (if (bound-and-true-p text-scale-mode) text-scale-mode-amount 0))
         (height (* (frame-char-height frame)
                    (expt (or (bound-and-true-p text-scale-mode-step) 1.2) step))))
    (cond ((< height 16) 85) ((< height 20) 100) ((< height 23) 115)
          ((< height 27) 130) ((< height 31) 150) ((< height 36) 175) (t 200))))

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
    (list width zoom (workbench-canvas-pixel-scale frame)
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
                     (h (round (* (funcall height w) unit)))
                     (dw (* width k)) (dh (* h k))
                     (prev (cdr workbench-panel--image))
                     (palette (workbench-canvas-palette)))
          (unless (and (eq (plist-get prev :data-width) dw)
                       (eq (plist-get prev :data-height) dh)
                       (eq (plist-get prev :width) width))
            (setq workbench-panel--image
                  (create-image (make-vector (* dw dh) 0) 'canvas t
                                :id (make-symbol "dashboard") :scale 1
                                :data-width dw :data-height dh :width width :height h
                                :transform-smoothing nil)))
          (funcall paint
                   (workbench-canvas-make-brush
                    :surface (workbench-canvas-make-surface
                              dw dh (plist-get palette :bg)
                              (plist-get (cdr workbench-panel--image) :data))
                    :fonts (workbench-canvas-fonts k zoom) :colours palette :scale (* unit k))
                   w)
          (canvas-refresh workbench-panel--image t)
          (insert (propertize alternate 'display workbench-panel--image
                              'keymap workbench-panel--map 'pointer 'arrow
                              'cursor-intangible t 'rear-nonsticky t) "\n")
          t)
      (error
       (setq workbench-panel--image nil workbench-panel--hits nil)
       (message "Workbench: Canvas unavailable, using text")
       nil))))

(defun workbench-panel-toggle ()
  "Switch between text and automatic fit in this dashboard only."
  (interactive)
  (setq-local workbench-dashboard-canvas (not workbench-dashboard-canvas))
  (when workbench-panel--redraw (funcall workbench-panel--redraw)))

(defun workbench-panel--changed (_window)
  "Return non-nil if the cached presentation has gone out of date."
  (not (equal workbench-panel--layout (workbench-panel--geometry))))

(defun workbench-panel--resize (&rest _)
  "Coalesce appearance, size and visibility changes without running collectors."
  (let (seen)
    (walk-windows
     (lambda (window)
       (with-current-buffer (window-buffer window)
         (when (and workbench-panel--redraw (not (memq (current-buffer) seen)))
           (push (current-buffer) seen)
           (workbench-view-resize (buffer-name) major-mode 0.12
                                  workbench-panel--needs-redraw workbench-panel--redraw))))
     'no-minibuf 'visible)))

(defun workbench-panel-watch (fn &optional check)
  "Use FN for presentation-only changes, optionally gated by CHECK."
  (setq-local workbench-panel--redraw fn
              workbench-panel--needs-redraw (or check #'workbench-panel--changed))
  (add-hook 'text-scale-mode-hook fn nil t))

(dolist (hook '(window-size-change-functions window-buffer-change-functions
                after-delete-frame-functions doom-load-theme-hook enable-theme-functions))
  (add-hook hook #'workbench-panel--resize))

(provide 'workbench-dashboard-canvas)
;;; dashboard-canvas.el ends here
