;;; tools/canvas-ui.el --- Shared graphical dashboard primitives -*- lexical-binding: t; -*-

;; Logical geometry is independent of the backing vector's density.
(require 'cl-lib)
(require 'subr-x)
(unless (featurep 'workbench-canvas-draw) (load! "canvas-draw"))
(declare-function workbench-canvas-font "canvas-draw")
(declare-function workbench-canvas-round-rect "canvas-draw")
(declare-function workbench-canvas-draw-text "canvas-draw")
(declare-function workbench-canvas-text-width "canvas-draw")
(declare-function workbench-canvas-truncate "canvas-draw")
(declare-function workbench-canvas-mix "canvas-draw")

(defun workbench-canvas-available-p (&optional frame)
  "Return non-nil when this Emacs can show a canvas image on FRAME."
  (and (display-graphic-p frame) (image-type-available-p 'canvas) (fboundp 'canvas-refresh)))

(defun workbench-canvas-pixel-scale (&optional frame preferred)
  "Return the safe number of canvas pixels per logical pixel on FRAME.
On NS, `canvas-refresh' replaces the pixmap that held the transform.
Even `image-size' can report the requested size while the pixels overflow."
  (if (or (memq (window-system frame) '(ns mac))
          (not (and (fboundp 'image-transforms-p)
                    (memq 'scale (image-transforms-p frame)))))
      1
    (min 2 (max 1 (or preferred
                      (and (fboundp 'frame-scale-factor) (round (frame-scale-factor frame)))
                      1)))))

(defconst workbench-canvas-font-sizes
  '((75  ui-10 ui-11 ui-15 ui-12)
    (85  ui-11 ui-12 ui-18 ui-14)
    (100 ui-12 ui-14 ui-20 ui-15)
    (115 ui-14 ui-16 ui-24 ui-18)
    (130 ui-15 ui-18 ui-28 ui-20)
    (150 ui-18 ui-21 ui-30 ui-22)
    (175 ui-21 ui-24 ui-36 ui-28)
    (200 ui-24 ui-28 ui-40 ui-30))
  "Native bitmap sizes for each zoom step, from small text to headings.")

(defun workbench-canvas-fonts (k &optional zoom)
  "Return small, body, title and subheading faces for density K and ZOOM.
Use native glyphs where available.  Larger double-resolution settings
can use an integer multiple of the corresponding logical font."
  (let* ((zoom (or zoom 100))
         (native (assq (* zoom k) workbench-canvas-font-sizes))
         (unit (/ (* zoom k) 100.0)))
    (if (and (fboundp 'zlib-available-p) (zlib-available-p))
        (mapcar (lambda (name) (cons (workbench-canvas-font name) (if native 1 k)))
                (cdr (or native (assq zoom workbench-canvas-font-sizes))))
      (let* ((scale (max 1 (round unit)))
             (small (cons (workbench-canvas-font '6x12) scale))
             (body (if (< unit (* 0.9 scale)) small
                     (cons (workbench-canvas-font '8x16) scale))))
        (list small body body body)))))

(defun workbench-canvas-measure (face text)
  "Measure TEXT with FACE."
  (workbench-canvas-text-width (car face) text (cdr face)))

(defun workbench-canvas-text-line (surface face text x middle width colour &optional align)
  "Draw one line of TEXT in FACE and COLOUR within X and WIDTH on SURFACE.
MIDDLE is its vertical centre.  ALIGN is left (default), centre or right."
  (when (and text (> width 0))
    (let* ((font (car face)) (scale (cdr face))
           (label (workbench-canvas-truncate font text width scale))
           (extra (- width (workbench-canvas-measure face label)))
           (left (+ x (pcase align ('right extra) ('centre (/ extra 2)) (_ 0))))
           (top (- middle (/ (* (plist-get font :height) scale) 2))))
      (workbench-canvas-draw-text surface font label left top colour scale))))

(defun workbench-canvas-colour (face attribute fallback)
  "Read an opaque ARGB colour from FACE's ATTRIBUTE or use FALLBACK."
  (let* ((name (face-attribute face attribute nil 'default))
         (rgb (and (stringp name) (color-values name))))
    (if rgb (logior #xff000000 (ash (ash (car rgb) -8) 16)
                    (ash (ash (cadr rgb) -8) 8) (ash (nth 2 rgb) -8))
      fallback)))

(defun workbench-canvas-palette ()
  "Derive layers from the active theme, retaining a readable text contrast."
  (let* ((bg (workbench-canvas-colour 'default :background #xff101218))
         (fg (workbench-canvas-colour 'default :foreground #xffe2e7ed))
         (accent (workbench-canvas-colour 'font-lock-keyword-face :foreground #xff69a8eb))
         (good (workbench-canvas-colour 'success :foreground #xff74ccac))
         (warn (workbench-canvas-colour 'warning :foreground #xffffbc61))
         (bad (workbench-canvas-colour 'error :foreground #xffff939d))
         (mix #'workbench-canvas-mix))
    (list :bg bg :fg fg :muted (funcall mix bg fg 0.72)
          :panel (funcall mix bg fg 0.048) :card (funcall mix bg fg 0.074)
          :line (funcall mix bg fg 0.18) :focus (funcall mix bg accent 0.118)
          :accent (funcall mix accent fg 0.26)
          :good (funcall mix good fg 0.2) :warn (funcall mix warn fg 0.14)
          :bad (funcall mix bad fg 0.16))))

(cl-defstruct (workbench-canvas-brush (:constructor workbench-canvas-make-brush))
  surface fonts colours scale)

(defun workbench-canvas-box (brush x y w h fill &optional radius stroke thickness)
  "Draw a design-space box with BRUSH at X Y of size W H.
FILL, RADIUS, STROKE and THICKNESS are shared by every card."
  (let ((s (workbench-canvas-brush-scale brush))
        (colours (workbench-canvas-brush-colours brush)))
    (workbench-canvas-round-rect
     (workbench-canvas-brush-surface brush)
     (round (* s x)) (round (* s y)) (round (* s w)) (round (* s h))
     (round (* s (or radius 0))) (if (integerp fill) fill (plist-get colours fill))
     (and stroke (if (integerp stroke) stroke (plist-get colours stroke)))
     (max 1 (round (* s (or thickness 1))))
     (plist-get colours :bg))))

(defun workbench-canvas-label-at (brush face text x y w colour &optional align)
  "Draw a FACE label with BRUSH, centring TEXT at X Y in W using COLOUR and ALIGN."
  (let ((s (workbench-canvas-brush-scale brush)))
    (workbench-canvas-text-line
     (workbench-canvas-brush-surface brush)
     (nth face (workbench-canvas-brush-fonts brush))
     (when text (replace-regexp-in-string "[\t\n\r]+" " " text))
     (round (* s x)) (round (* s y)) (round (* s w))
     (if (integerp colour) colour (plist-get (workbench-canvas-brush-colours brush) colour))
     align)))

(provide 'workbench-canvas-ui)
;;; canvas-ui.el ends here
