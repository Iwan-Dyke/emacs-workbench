;;; command-centre-surface.el --- Shared PACE and board display primitives -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'workbench-canvas-ui
         (expand-file-name "../tools/canvas-ui" (file-name-directory (macroexp-file-name))))
(defvar workbench-cc--buffer-name)

(defvar-local workbench-cc--last-viewport nil
  "Last dashboard viewport, or column count for a text team board.")

(defun workbench-cc--prepare-text (&optional margin)
  "Wrap text, including in narrow side-by-side windows, with optional MARGIN."
  (let ((indent (or margin 0)))
    (setq-local truncate-lines nil
                truncate-partial-width-windows nil
                word-wrap t
                line-prefix (and (> indent 0) (make-string indent ?\s))
                wrap-prefix (make-string (+ indent 6) ?\s))))

(defcustom workbench-cc-canvas-pixel-scale nil
  "Preferred backing resolution of the Jira board.
Nil follows the display.  Use 1 for faster redraws.  macOS and frames
without image scaling always use one pixel per logical pixel."
  :type '(choice (const :tag "Follow the display" nil) (const 1) (const 2))
  :group 'workbench)

(defcustom workbench-cc-canvas-zoom nil
  "Preferred Jira board size in percent, or nil for automatic fitting.
The zoom keys override this setting only in the current board buffer.
The setting controls card dimensions and type, never the canvas size."
  :type '(choice (const :tag "Fit the window" nil)
                 (const 75) (const 85) (const 100) (const 115)
                 (const 130) (const 150) (const 175) (const 200))
  :group 'workbench)

(defun workbench-cc-canvas--windows ()
  "Return every visible copy of the shared Command Centre buffer."
  (when-let* ((buffer (get-buffer workbench-cc--buffer-name)))
    (get-buffer-window-list buffer nil 'visible)))

(defun workbench-cc-canvas-available-p (&optional frame)
  "Test FRAME if supplied, otherwise require Canvas in every visible copy."
  (if-let* ((windows (and (not frame) (workbench-cc-canvas--windows))))
      (seq-every-p (lambda (w) (workbench-canvas-available-p (window-frame w))) windows)
    (workbench-canvas-available-p frame)))

(defun workbench-cc-canvas--pixel-scale (&optional frame)
  "Use a common backing scale for the board, falling back to FRAME."
  (if-let* ((windows (workbench-cc-canvas--windows)))
      (workbench-canvas-common-scale windows workbench-cc-canvas-pixel-scale)
    (workbench-canvas-pixel-scale frame workbench-cc-canvas-pixel-scale)))

(defvar-local workbench-cc-canvas--image nil
  "The canvas spec shown in the board buffer, reused between repaints.
Do not print it: the spec holds the whole pixel vector.")

(defun workbench-cc-canvas-release-image ()
  "Retire the board or PACE image before switching to native content."
  (workbench-canvas-release)
  (setq workbench-cc-canvas--image nil))

(defun workbench-cc-canvas--image (width height k)
  "Return a canvas image of WIDTH by HEIGHT pixels displayed at 1/K that size.
Reuse the existing spec when the size matches."
  (setq workbench-cc-canvas--image
        (workbench-canvas-image workbench-cc-canvas--image (/ width k) (/ height k) k)))

(defvar-local workbench-cc-canvas--pinch-start nil
  "Zoom percentage at the start of the current trackpad gesture.")

(declare-function workbench-cc-canvas--nearest-zoom "command-centre-canvas-model")

(defun workbench-cc-canvas--pinch (event current-zoom set-zoom)
  "Read CURRENT-ZOOM in the window under EVENT. Call SET-ZOOM at a midpoint."
  (pcase-let* ((`(,_ ,pos ,dx ,dy ,ratio ,angle) event)
               (window (posn-window pos)))
    (when (window-live-p window)
      (with-selected-window window
        (when-let* ((current (funcall current-zoom)))
          ;; The ratio is cumulative from the beginning of the gesture.
          (when (or (null workbench-cc-canvas--pinch-start)
                    (and (zerop dx) (zerop dy) (zerop angle)))
            (setq workbench-cc-canvas--pinch-start current))
          (let ((zoom (workbench-cc-canvas--nearest-zoom (* ratio workbench-cc-canvas--pinch-start))))
            (unless (= current zoom) (funcall set-zoom zoom))))))))

(defun workbench-cc-canvas--show-zoom (name shown preferred)
  "Report the zoom SHOWN for NAME, including any limit on PREFERRED."
  (when shown
    (message "%s  %d%%%s" name shown
             (cond ((null preferred) "  ·  Auto fit")
                   ((< shown preferred) "  ·  Window limit")
                   (t "")))))

(defun workbench-cc-canvas--zoom-controls (zoom available)
  "Fit clickable controls for ZOOM in AVAILABLE cells, leaving room for help."
  (cl-flet ((button (text step help &optional face)
              (propertize text 'face (or face 'font-lock-keyword-face)
                          'mouse-face 'highlight 'pointer 'hand 'help-echo help
                          'workbench-cc-zoom-step step)))
    (when (>= available 15)
      (let ((compact (< available 28))
            (fit "Fit the board to the window (0)"))
        (concat (button "[-]" -1 "Smaller cards (-)")
                (unless compact (button (format " %d%% " zoom) 0 fit))
                (button "[+]" 1 "Larger cards (+)")
                (if compact " " "  ")
                (button (if compact "0" "0 fit") 0 fit
                        (unless workbench-cc-canvas-zoom 'success))
                (if compact " " "   "))))))

(provide 'workbench-command-centre-surface)
;;; command-centre-surface.el ends here
