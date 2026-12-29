;;; tools/canvas-ui.el --- Shared Canvas views and drawing helpers -*- lexical-binding: t; -*-

;; Logical geometry is independent of the backing vector's density.
(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'workbench-display
         (expand-file-name "display" (file-name-directory (macroexp-file-name))))
(require 'workbench-canvas-draw
         (expand-file-name "canvas-draw" (file-name-directory (macroexp-file-name))))
(declare-function canvas-refresh "ext:image.c" (image &optional immediate) t)
(declare-function image-flush "ext:image.c" (spec &optional frame) t)
(defvar solaire-mode-real-buffer-fn)

(defun workbench-canvas-available-p (&optional frame)
  "Return non-nil when this Emacs can show a canvas image on FRAME."
  (and (workbench-view-graphics-p frame) (image-type-available-p 'canvas)
       (fboundp 'canvas-refresh)))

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

(defun workbench-canvas-common-scale (windows &optional preferred)
  "Return a backing density usable by every frame displaying one image.
WINDOWS share a buffer. A preference cannot override a backend limitation."
  (cl-loop for window in windows
           minimize (workbench-canvas-pixel-scale (window-frame window) preferred)))

(defun workbench-canvas-grid (width columns gap)
  "Divide WIDTH into COLUMNS separated by GAP in logical pixels.
Return (OFFSET . WIDTH) pairs for both paint and hit testing.  Rounding
edges rather than cell sizes keeps both ends flush at fractional zoom."
  (let ((space (- width (* gap (1- columns)))))
    (cl-loop for i below columns
             for start = (/ (* i space) columns)
             for end = (/ (* (1+ i) space) columns)
             collect (cons (+ start (* i gap)) (- end start)))))

(defun workbench-canvas-image (previous width height &optional density smoothing)
  "Reuse PREVIOUS or create a private Canvas of WIDTH by HEIGHT logical pixels.
DENSITY is the number of backing pixels per logical pixel, default 1.
SMOOTHING enables interpolation for continuous graphics at higher density.
Keep the returned spec as the display property.  Copying it with
`insert-image' would detach it from subsequent `canvas-refresh' calls."
  (let* ((spec (cdr previous))
         (dw (* width (or density 1)))
         (dh (* height (or density 1))))
    (if (and (eq (plist-get spec :type) 'canvas)
             (eq (plist-get spec :scale) 1)
             (eq (plist-get spec :transform-smoothing) smoothing)
             (eq (plist-get spec :width) width) (eq (plist-get spec :height) height)
             (eq (plist-get spec :data-width) dw) (eq (plist-get spec :data-height) dh))
        previous
      (create-image (make-vector (* dw dh) 0) 'canvas t
                    :id (make-symbol "workbench") :scale 1
                    :data-width dw :data-height dh :width width :height height
                    :transform-smoothing smoothing))))

(defun workbench-canvas-image-surface (image &optional background)
  "Wrap the backing pixels of IMAGE, optionally clearing them to BACKGROUND."
  (let ((spec (cdr image)))
    (workbench-canvas-make-surface (plist-get spec :data-width) (plist-get spec :data-height)
                                   background (plist-get spec :data))))

(defun workbench-canvas-refresh (image)
  "Publish changes to the original Canvas IMAGE without replacing its spec."
  (canvas-refresh image t))

(defvar-local workbench-canvas--displayed nil
  "The private Canvas spec published by this view, never shared across buffers.")

(defun workbench-canvas-release ()
  "Evict just this view's pixels from the image caches of its display frames."
  (when-let* ((image workbench-canvas--displayed))
    (setq workbench-canvas--displayed nil)
    ;; Erasing the text or killing the buffer leaves its spec (including
    ;; the entire backing vector) rooted in Emacs until cache eviction.
    (when (and (fboundp 'image-flush) (eq (plist-get (cdr image) :type) 'canvas))
      (image-flush image t))))

(defun workbench-canvas-insert (image alternate &rest properties)
  "Publish this buffer's single private IMAGE over ALTERNATE with PROPERTIES.
Use the original spec as the display property so repaints update in place."
  (workbench-canvas-refresh image)
  (unless (eq image workbench-canvas--displayed)
    (workbench-canvas-release)
    (setq workbench-canvas--displayed image)
    (add-hook 'kill-buffer-hook #'workbench-canvas-release nil t)
    (add-hook 'change-major-mode-hook #'workbench-canvas-release nil t))
  (insert (apply #'propertize alternate 'display image 'rear-nonsticky t properties)))

(defvar-local workbench-canvas--redraw nil)
(defvar-local workbench-canvas--needs-redraw nil)
(defvar-local workbench-canvas--text-only nil)

(defun workbench-canvas--changed (window)
  "Notice a change of presentation even if both layouts have nil geometry.
Hidden dashboards also come through this check when shown again."
  (or (not (eq workbench-canvas--text-only (workbench-view-text-only-p)))
      (funcall workbench-canvas--needs-redraw window)))

(defun workbench-canvas--resize (&rest _)
  "Coalesce appearance, size and visibility changes without running collectors."
  (let (seen)
    (walk-windows
     (lambda (window)
       (with-current-buffer (window-buffer window)
         (when (and workbench-canvas--redraw (not (memq (current-buffer) seen)))
           (push (current-buffer) seen)
           (workbench-view-resize (buffer-name) major-mode 0.12
                                  #'workbench-canvas--changed #'workbench-canvas-redraw))))
     'no-minibuf 'visible)))

(defun workbench-canvas-watch (fn check)
  "Call FN in this buffer after a resize, visibility or theme change.
CHECK receives a live window and returns non-nil if a repaint is needed.
Text scale changes call FN immediately."
  (when workbench-canvas--redraw (workbench-view--cancel-resize))
  ;; Canvas paints the theme's default background. Ask Doom's Solaire
  ;; to use it for the surrounding native rows and gutters as well.
  (setq-local solaire-mode-real-buffer-fn #'always
              workbench-canvas--redraw fn
              workbench-canvas--needs-redraw check
              workbench-canvas--text-only (workbench-view-text-only-p))
  (add-hook 'text-scale-mode-hook #'workbench-canvas-redraw nil t))

(defun workbench-canvas-redraw ()
  "Run the current view's repaint callback, if registered."
  (when workbench-canvas--redraw
    (setq workbench-canvas--text-only (workbench-view-text-only-p))
    (when workbench-canvas--text-only (workbench-canvas-release))
    (funcall workbench-canvas--redraw)))

(dolist (hook '(window-size-change-functions window-buffer-change-functions
                workbench-frame-font-change-functions
                after-delete-frame-functions doom-load-theme-hook enable-theme-functions
                disable-theme-functions))
  (add-hook hook #'workbench-canvas--resize))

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

(defun workbench-canvas-face (pixels &optional strong)
  "Return a bitmap face for a requested type size in backing PIXELS.
Use regular type for prose and the heavier bitmaps for STRONG labels.
Prefer native glyphs, using integer multiples for large titles."
  (if (and (fboundp 'zlib-available-p) (zlib-available-p))
      (let* ((sizes (if strong '(40 36 30 24 22 20 15 12 10) '(28 21 18 16 14 11)))
             ;; Keep a native 28px face near 30px instead of doubling 14px.
             (scale (max 1 (ceiling (* pixels 0.90) (car sizes))))
             (size (or (seq-find (lambda (n) (<= (* n scale) pixels)) sizes)
                       (car (last sizes)))))
        (cons (workbench-canvas-font (intern (format "ui-%d" size))) scale))
    (cons (workbench-canvas-font '8x16) (max 1 (round pixels 16)))))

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

(defface workbench-canvas-panel '((t ()))
  "Border and fill of a Canvas panel." :group 'workbench)
(defface workbench-canvas-focus '((t ()))
  "Outline and fill of a selected panel." :group 'workbench)
(defface workbench-canvas-detail '((t ()))
  "Secondary ink and raised surface of a Canvas control." :group 'workbench)

(defun workbench-canvas-palette ()
  "Derive layers from the active theme, retaining a readable text contrast."
  (let* ((theme (seq-find (lambda (name) (get name 'workbench-canvas-design))
                          custom-enabled-themes))
         (bg (workbench-canvas-colour 'default :background #xff101218))
         (fg (workbench-canvas-colour 'default :foreground #xffe2e7ed))
         (accent (workbench-canvas-colour 'font-lock-keyword-face :foreground #xff69a8eb))
         (good (workbench-canvas-colour 'success :foreground #xff74ccac))
         (warn (workbench-canvas-colour 'warning :foreground #xffffbc61))
         (bad (workbench-canvas-colour 'error :foreground #xffff939d))
         (mix #'workbench-canvas-mix))
    (append
     (list :bg bg :fg fg :muted (funcall mix bg fg 0.72)
           :good (funcall mix good fg 0.2) :warn (funcall mix warn fg 0.14)
           :bad (funcall mix bad fg 0.16))
     ;; A theme can supply panel faces without a banner or emblem.
     (if (or theme (face-background 'workbench-canvas-panel))
         (list :design (get theme 'workbench-canvas-design)
               :title (get theme 'workbench-canvas-title)
               :panel (workbench-canvas-colour 'workbench-canvas-panel :background bg)
               :line (workbench-canvas-colour 'workbench-canvas-panel :foreground fg)
               :focus (workbench-canvas-colour 'workbench-canvas-focus :background bg)
               :accent (workbench-canvas-colour 'workbench-canvas-focus :foreground accent)
               :active (workbench-canvas-colour 'font-lock-function-name-face :foreground fg)
               :card (workbench-canvas-colour 'workbench-canvas-detail :background bg)
               :instrument (workbench-canvas-colour 'workbench-canvas-detail :foreground accent))
       (let ((ink (funcall mix accent fg 0.26)))
         (list :panel (funcall mix bg fg 0.048) :card (funcall mix bg fg 0.074)
               :line (funcall mix bg fg 0.18) :focus (funcall mix bg accent 0.118)
               :active ink :accent ink))))))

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
