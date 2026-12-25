;;; command-centre-surface.el --- Shared PACE and board display primitives -*- lexical-binding: t; -*-

(require 'cl-lib)
(unless (featurep 'workbench-canvas-ui) (load! "../tools/canvas-ui"))
(declare-function workbench-canvas-pixel-scale "../tools/canvas-ui")
(declare-function workbench-canvas-image "../tools/canvas-ui")
(declare-function canvas-refresh "ext:image.c" (image &optional immediate) t)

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

(defun workbench-cc-canvas--pixel-scale (&optional frame)
  "Return the board's backing scale for FRAME."
  (workbench-canvas-pixel-scale frame workbench-cc-canvas-pixel-scale))

(defvar-local workbench-cc-canvas--image nil
  "The canvas spec shown in the board buffer, reused between repaints.
Do not print it: the spec holds the whole pixel vector.")

(defun workbench-cc-canvas--image (width height k)
  "Return a canvas image of WIDTH by HEIGHT pixels displayed at 1/K that size.
Reuse the existing spec when the size matches."
  (setq workbench-cc-canvas--image
        (workbench-canvas-image workbench-cc-canvas--image (/ width k) (/ height k) k)))

(defun workbench-cc-canvas--refresh (image)
  "Show the changed pixels of canvas IMAGE."
  (canvas-refresh image t))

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
