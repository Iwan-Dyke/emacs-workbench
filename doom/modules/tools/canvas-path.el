;;; tools/canvas-path.el --- Antialiased paths for Canvas -*- lexical-binding: t; -*-

;; Paths and outline glyphs use the same coverage runs as the 4-bit BDF
;; reader. No supersampled full-frame buffer is needed. Only edges generate
;; events. A wide interior remains one run per row.
(require 'cl-lib)
(unless (featurep 'workbench-canvas-ui) (load! "canvas-ui"))
(declare-function workbench-canvas-brush-scale "canvas-ui" (brush) t)
(declare-function workbench-canvas-brush-colours "canvas-ui" (brush) t)
(declare-function workbench-canvas-brush-surface "canvas-ui" (brush) t)
(declare-function workbench-canvas-surface-height "canvas-draw" (surface) t)
(declare-function workbench-canvas-surface-width "canvas-draw" (surface) t)
(declare-function workbench-canvas-surface-vec "canvas-draw" (surface) t)
(declare-function workbench-canvas-mix "canvas-draw")
(declare-function workbench-canvas-fill-rect "canvas-draw")
(declare-function workbench-canvas--solid-span "canvas-draw")

(defun workbench-canvas--edge (rows offset x0 y0 x1 y1)
  "Add intersections with four sample lines per row, clipped to ROWS.
OFFSET is the first output row. Include the lower coordinate and exclude
the upper one so a shared vertex is counted once."
  (when (> y0 y1)
    (cl-rotatef y0 y1)
    (cl-rotatef x0 x1))
  (let* ((start (- (* 4 (- y0 offset)) 0.5))
         (end (- (* 4 (- y1 offset)) 0.5))
         (row (max 0 (ceiling start)))
         (limit (min (length rows) (ceiling end))))
    (when (< row limit)
      (let* ((step (/ (- x1 x0) (- end start)))
             (x (+ x0 (* (- row start) step))))
        (while (< row limit)
          (push x (aref rows row))
          (setq x (+ x step) row (1+ row)))))))

(defun workbench-canvas--contour (rows offset contour scale)
  "Scan one closed CONTOUR at SCALE into ROWS starting at OFFSET.
The first pair is a move. Two coordinates are a line and four are
a quadratic control point and endpoint. Coordinates are absolute."
  (let* ((first (elt contour 0))
         (x0 (* scale (aref first 0))) (y0 (* scale (aref first 1)))
         (x x0) (y y0))
    (mapc
     (lambda (point)
       (let* ((qx (* scale (aref point 0))) (qy (* scale (aref point 1)))
              (curve (= 4 (length point)))
              (xx (if curve (* scale (aref point 2)) qx))
              (yy (if curve (* scale (aref point 3)) qy)))
         (if (not curve)
             (workbench-canvas--edge rows offset x y xx yy)
           ;; A quadratic's midpoint error falls with the square of the
           ;; number of segments. Bound each coordinate to 1/8 pixel.
           (let* ((dx (+ x xx (* -2 qx))) (dy (+ y yy (* -2 qy)))
                  (n (max 1 (ceiling (sqrt (* 2 (max (abs dx) (abs dy)))))))
                  (px x) (py y))
             (dotimes (i n)
               (let* ((u (/ (1+ i) (float n)))
                      (nx (+ x (* u (+ (* 2 (- qx x)) (* u dx)))))
                      (ny (+ y (* u (+ (* 2 (- qy y)) (* u dy))))))
                 (workbench-canvas--edge rows offset px py nx ny)
                 (setq px nx py ny)))))
         (setq x xx y yy)))
     contour)
    (workbench-canvas--edge rows offset x y x0 y0)))

(defun workbench-canvas--coverage (rows offset)
  "Convert even-odd crossings in ROWS to [Y X LENGTH INK ...] runs.
Accumulate horizontal area analytically at each edge. OFFSET converts
the first sample back to surface coordinates."
  (let (runs)
    (dotimes (y (/ (length rows) 4))
      (let (events)
        (dotimes (i 4)
          (let ((sign 1))
            (dolist (x (sort (aref rows (+ (* 4 y) i)) #'<))
              (let* ((left (floor x)) (frac (- x left)))
                (push (cons left (* sign (- 1 frac))) events)
                (unless (zerop frac)
                  (push (cons (1+ left) (* sign frac)) events))
                (setq sign (- sign))))))
        (let ((coverage 0.0) left)
          (dolist (event (sort events #'car-less-than-car))
            (when (and left (> (car event) left))
              (let ((ink (round (* 3.75 coverage))))
                (when (> ink 0)
                  (push (+ offset y) runs)
                  (push left runs)
                  (push (- (car event) left) runs)
                  (push (min 15 ink) runs))))
            (setq left (car event) coverage (+ coverage (cdr event)))))))
    (vconcat (nreverse runs))))

(defun workbench-canvas-path-runs (contours scale height)
  "Rasterize closed CONTOURS at SCALE, clipped vertically to HEIGHT.
Use one coordinate pair for an endpoint and two for a quadratic."
  (let ((lo height) (hi 0))
    (mapc (lambda (contour)
            (mapc (lambda (pt)
                    (unless (memq (length pt) '(2 4)) (error "Invalid Canvas path point"))
                    (let ((y (* scale (aref pt 1))))
                      (setq lo (min lo y) hi (max hi y)))
                    (when (= 4 (length pt))
                      (let ((y (* scale (aref pt 3))))
                        (setq lo (min lo y) hi (max hi y)))))
                  contour))
          contours)
    (let* ((top (max 0 (floor lo))) (end (min height (ceiling hi)))
           (rows (make-vector (* 4 (max 0 (- end top))) nil)))
      (when (< top end)
        (mapc (lambda (contour)
                (when (> (length contour) 1)
                  (workbench-canvas--contour rows top contour scale)))
              contours))
      (workbench-canvas--coverage rows top))))

(defun workbench-canvas-path (brush fill &rest contours)
  "Paint CONTOURS in design coordinates with BRUSH and opaque FILL.
Each contour is implicitly closed. Overlapping contours cut out holes.
For example, a triangle is `[[10 10] [80 60] [10 60]]'."
  (let* ((surface (workbench-canvas-brush-surface brush))
         (ink (if (integerp fill) fill (plist-get (workbench-canvas-brush-colours brush) fill)))
         (sw (workbench-canvas-surface-width surface))
         (vec (workbench-canvas-surface-vec surface))
         (runs (workbench-canvas-path-runs contours (workbench-canvas-brush-scale brush)
                                           (workbench-canvas-surface-height surface)))
         (i 0))
    (while (< i (length runs))
      (let* ((base (* sw (aref runs i)))
             (x (aref runs (+ i 1))) (coverage (aref runs (+ i 3)))
             (from (+ base (max 0 x))) (end (+ base (min sw (+ x (aref runs (+ i 2)))))))
        (if (= coverage 15)
            (workbench-canvas--solid-span vec from end ink)
          (let ((ratio (/ coverage 15.0)))
            (while (< from end)
              (aset vec from (workbench-canvas-mix (aref vec from) ink ratio))
              (setq from (1+ from)))))
        (setq i (+ i 4))))))

(defun workbench-canvas-disc (brush x y radius fill)
  "Draw a disc with a smooth edge over existing pixels at X, Y."
  (let ((offset (* radius (tan (/ float-pi 8))))
        (points (list (vector (+ x radius) y))))
    (dotimes (i 8)
      (let* ((a (* (1+ i) (/ float-pi 4))) (sin-a (sin a)) (cos-a (cos a))
             (px (+ x (* radius cos-a))) (py (+ y (* radius sin-a))))
        (push (vector (+ px (* offset sin-a)) (- py (* offset cos-a)) px py) points)))
    (workbench-canvas-path brush fill (nreverse points))))

(defun workbench-canvas-arc (brush x y radius width from to fill)
  "Stroke a circular arc on BRUSH, centred at X, Y, inside RADIUS.
FROM and TO are clockwise degrees from the right, up to one turn. WIDTH
is in design pixels. A full ring leaves its interior untouched."
  (when (and (> radius 0) (> width 0) (> to from))
    (let* ((angle (min 360.0 (- to from)))
           (n (ceiling angle 30))
           (step (* (/ float-pi 180) (/ (float angle) n)))
           (start (* (/ float-pi 180) from))
           (factor (/ 1.0 (cos (* 0.5 step))))
           (inner (max 0 (- radius width)))
           (points (list (vector (+ x (* radius (cos start))) (+ y (* radius (sin start)))))))
      ;; Each quadratic meets the tangents at both ends. Walking the inner
      ;; curve backwards makes one continuous, flat-ended outline.
      (dolist (r (list radius inner))
        (when (= r inner)
          (let ((end (+ start (* n step))))
            (push (vector (+ x (* r (cos end))) (+ y (* r (sin end)))) points)))
        (when (> r 0)
          (dotimes (i n)
            (let* ((direction (if (= r inner) -1 1))
                   (end (+ start (* (if (= r inner) (- n i 1) (1+ i)) step)))
                   (mid (- end (* direction 0.5 step))))
              (push (vector (+ x (* r factor (cos mid))) (+ y (* r factor (sin mid)))
                            (+ x (* r (cos end))) (+ y (* r (sin end))))
                    points)))))
      (workbench-canvas-path brush fill (nreverse points)))))

(defun workbench-canvas-gradient (brush x y width height from to)
  "Paint a vertical opaque gradient FROM one ARGB colour TO another."
  (let* ((s (workbench-canvas-brush-scale brush))
         (surface (workbench-canvas-brush-surface brush))
         (left (round (* s x))) (top (round (* s y)))
         (w (- (round (* s (+ x width))) left))
         (h (- (round (* s (+ y height))) top)))
    (dotimes (i h)
      (workbench-canvas-fill-rect
       surface left (+ top i) w 1
       (workbench-canvas-mix from to (/ (float i) (max 1 (1- h))))))))

(defun workbench-canvas-segment (brush x1 y1 x2 y2 width fill)
  "Draw a flat-ended segment of WIDTH from X1,Y1 to X2,Y2 in FILL.
Place discs at the endpoints for round caps or round polyline joins."
  (let* ((dx (- x2 x1)) (dy (- y2 y1))
         (length (sqrt (+ (* dx dx) (* dy dy)))))
    (when (and (> length 0) (> width 0))
      (let* ((s (/ width (* 2 length))) (x (* s dy)) (y (* s dx)))
        (workbench-canvas-path brush fill
          (vector (vector (- x1 x) (+ y1 y)) (vector (+ x1 x) (- y1 y))
                  (vector (+ x2 x) (- y2 y)) (vector (- x2 x) (+ y2 y))))))))

;; Compile the loops in memory when Doom loads this module from source.
(defvar byte-compile-warnings)
(let ((byte-compile-warnings nil))
  (dolist (fn '(workbench-canvas--edge workbench-canvas--contour workbench-canvas--coverage
                workbench-canvas-path-runs workbench-canvas-path workbench-canvas-arc))
    (unless (compiled-function-p (symbol-function fn)) (byte-compile fn))))

(provide 'workbench-canvas-path)
;;; canvas-path.el ends here
