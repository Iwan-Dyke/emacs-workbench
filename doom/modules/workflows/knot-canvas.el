;;; knot-canvas.el --- One native ARGB canvas per graph buffer -*- lexical-binding: t; -*-

(require 'workbench-knot-types
         (expand-file-name "knot-types" (file-name-directory (macroexp-file-name))))
(declare-function workbench-knot--project-edges "knot-geometry")
(declare-function workbench-knot--project-nodes "knot-geometry")

(require 'workbench-canvas-ui
         (expand-file-name "../tools/canvas-ui" (file-name-directory (macroexp-file-name))))

(declare-function workbench-knot--get "knot-data")
(declare-function workbench-knot--node "knot-data")
(declare-function workbench-knot--relation "knot-data")
(declare-function workbench-knot--visible "knot-geometry")
(declare-function workbench-knot--verb "knot-labels")

(defvar-local workbench-knot--image nil)
(defvar-local workbench-knot--canvas-failed nil)
(defvar-local workbench-knot--hit-labels nil)
(defvar-local workbench-knot--scope-size nil)
(defvar-local workbench-knot--hit-lines nil)
(defvar-local workbench-knot--hit-points nil)
(defvar-local workbench-knot--moving-scene nil)

(defun workbench-knot--canvas-p ()
  (and (not workbench-knot--canvas-failed) (workbench-canvas-available-p)))

(defun workbench-knot--colour (face &optional background)
  (let* ((value (face-attribute face (if background :background :foreground) nil t))
         (rgb (or (and (stringp value) (color-values value)) '(32768 32768 32768))))
    (logior #xff000000 (ash (/ (nth 0 rgb) 257) 16)
            (ash (/ (nth 1 rgb) 257) 8) (/ (nth 2 rgb) 257))))

(defun workbench-knot--line (surface x y u v colour dotted)
  "Walk in row-major pixel coordinates. Skip the gaps in dashed links."
  (let* ((w (workbench-canvas-surface-width surface))
         (h (workbench-canvas-surface-height surface))
         (vec (workbench-canvas-surface-vec surface))
         (dx (- u x)) (dy (- v y)) (n (max 1 (abs dx) (abs dy)))
         (step 0))
    (if (and (or (/= dx 0) (/= dy 0))
             (<= 0 x) (< x w) (<= 0 y) (< y h) (<= 0 u) (< u w) (<= 0 v) (< v h))
        ;; A segment inside the canvas needs no per-pixel clipping. Its major
        ;; axis advances by 1 pixel or 1 scanline, with just the minor axis
        ;; interpolated. Keep the same rounding in all eight directions.
        (let* ((start (+ (* y w) x))
               (row (>= (abs dx) (abs dy)))
               (stride (if row (if (< dx 0) -1 1) (if (< dy 0) (- w) w)))
               (rise (if row dy dx))
               (scale (if row w 1)))
          (while (<= step n)
            (aset vec (+ start (* stride step) (* scale (/ (* step rise) n))) colour)
            (setq step (+ step (if (and dotted (= 4 (% step 10))) 6 1)))))
      (when (and (< (min x u) w) (>= (max x u) 0) (< (min y v) h) (>= (max y v) 0))
        (while (<= step n)
          (let ((a (+ x (/ (* step dx) n))) (b (+ y (/ (* step dy) n))))
            (when (and (<= 0 a) (< a w) (<= 0 b) (< b h))
              (aset vec (+ a (* b w)) colour)))
          (setq step (+ step (if (and dotted (= 4 (% step 10))) 6 1))))))))

;; Workbench loads source, so compile just the inner pixel loop (ADR 0073).
(unless (byte-code-function-p (symbol-function 'workbench-knot--line))
  (byte-compile 'workbench-knot--line))

(defun workbench-knot--arrow (surface a b bend colour dotted)
  "Route a directed edge via an offset midpoint. Return its label anchor."
  (let* ((x (car a)) (y (cdr a)) (u (car b)) (v (cdr b))
         (dx (- u x)) (dy (- v y)) (len (max 1.0 (sqrt (+ (* dx dx) (* dy dy)))))
         (mx (round (- (/ (+ x u) 2) (/ (* bend dy) len))))
         (my (round (+ (/ (+ y v) 2) (/ (* bend dx) len))))
         (angle (atan (- v my) (- u mx))))
    (workbench-knot--line surface x y mx my colour dotted)
    (workbench-knot--line surface mx my u v colour dotted)
    (when (> len 62)
      (let ((tx (- u (round (* 24 (cos angle))))) (ty (- v (round (* 24 (sin angle))))))
        (dolist (delta '(-0.52 0.52))
          (workbench-knot--line surface tx ty
                                (- tx (round (* 9 (cos (+ angle delta)))))
                                (- ty (round (* 9 (sin (+ angle delta))))) colour nil))))
    (cons mx my)))

(defvar-local workbench-knot--captions nil)

(defun workbench-knot--caption-tile (label fg bg badge border)
  "Rasterise a bounded set of labels once while their positions are changing."
  (unless workbench-knot--captions
    (setq workbench-knot--captions (make-hash-table :test 'equal)))
  (let ((key (list label fg bg badge border)))
    (or (gethash key workbench-knot--captions)
        (let* ((font (workbench-canvas-font (cond ((not (fboundp 'zlib-decompress-region)) '8x16)
                                                  (badge 'ui-12) (t 'ui-15))))
               (lines (workbench-canvas-wrap font (truncate-string-to-width label 125)
                                              (if badge 168 200) (if badge 1 2)))
               (height (plist-get font :height))
               (width (cl-loop for line in lines maximize (workbench-canvas-text-width font line)))
               (w (+ 16 (or width 0))) (h (+ 8 (* height (length lines))))
               (tile (workbench-canvas-make-surface w h)) (y 4))
          (workbench-canvas-round-rect tile 0 0 w h 5 bg border (when border 1) bg)
          (dolist (line lines)
            (let ((left (/ (- w (workbench-canvas-text-width font line)) 2)))
              (workbench-canvas-draw-text tile font line left y fg)
              (cl-incf y height)))
          (when (>= (hash-table-count workbench-knot--captions) 96)
            (clrhash workbench-knot--captions))
          (puthash key tile workbench-knot--captions)))))

(defun workbench-knot--caption (surface pos label fg bg occupied &optional badge hit border)
  "Choose a free label rectangle, clamping it at the sides of the viewport."
  (let* ((tile (workbench-knot--caption-tile label fg bg badge border))
         (w (workbench-canvas-surface-width tile)) (h (workbench-canvas-surface-height tile))
         (right (- (workbench-canvas-surface-width surface) w 3))
         (x (min right (max 3 (- (car pos) (/ w 2))))) (y (cdr pos))
         (candidates (if badge
                         (list (- y (/ h 2)) (- y h 4) (+ y 4))
                       (list (+ y 21) (- y h 21))))
         (top (and (> x 0)
                   (cl-loop for v in candidates
                            when (and (> v 0) (< (+ v h) (workbench-canvas-surface-height surface))
                                      (not (cl-loop for box in occupied
                                                    thereis (and (< x (aref box 2)) (> (+ x w) (aref box 0))
                                                                 (< v (aref box 3)) (> (+ v h) (aref box 1))
                                                                 (not (and (> (length box) 4)
                                                                           (equal hit (aref box 4))))))))
                            return v))))
    (when top
      (push (vector x top (+ x w) (+ top h)) occupied)
      (when hit (push (cons hit (car occupied)) workbench-knot--hit-labels))
      (workbench-canvas-blit surface tile x top))
    occupied))

(defun workbench-knot--dot (surface pos note active colour bg small)
  (let* ((x (car pos)) (y (cdr pos)) (r (cond (active 13) (small 3) (t 9)))
         (size (* 2 r)))
    (when active
      (workbench-canvas-round-rect surface (- x 19) (- y 19) 38 38 (if note 9 19)
                                   (workbench-canvas-mix bg colour 0.14) colour 1 bg))
    (workbench-canvas-fill-round-rect surface (- x r) (- y r) size size
                                      (if note 3 r) colour (unless active bg))
    (cond ((and note (> r 5))
           (dolist (off '(-4 0 4))
             (workbench-canvas-fill-rect surface (- x 5) (+ y off)
                                         (if (= off 4) 6 10) 1 bg)))
          (active (workbench-canvas-fill-round-rect surface (- x 5) (- y 5) 10 10 5 bg)))))

(defun workbench-knot--marker (width note active colour bg small)
  "Rasterise each marker style once. Store pixel offsets relative to its centre."
  (let* ((tile (workbench-canvas-make-surface 40 40))
         (pixels (workbench-canvas-surface-vec tile))
         stamp)
    (workbench-knot--dot tile '(20 . 20) note active colour bg small)
    (dotimes (i 1600)
      (unless (zerop (aref pixels i))
        (push (aref pixels i) stamp)
        (push (+ (- (% i 40) 20) (* width (- (/ i 40) 20))) stamp)))
    (cons (if active 20 (if small 3 9)) (vconcat stamp))))

(defsubst workbench-knot--stamp-at (marker pixels w h x y)
  "Draw a complete marker in bounds. Return nil for a clipped marker."
  (let ((r (car marker)))
    (when (and (<= r x (- w r)) (<= r y (- h r)))
      (let ((base (+ x (* w y))) (bytes (cdr marker)) (j 0))
        (while (< j (length bytes))
          (aset pixels (+ base (aref bytes j)) (aref bytes (1+ j)))
          (cl-incf j 2)))
      t)))

(defun workbench-knot--paint-edges (s surface projection dense small palette)
  "Draw relationships for PROJECTION. Return captions and occupied boxes."
  (pcase-let* ((`(,points ,dots ,occupied) projection)
               (`(,bg ,fg ,entity ,note ,accent) palette)
               (`(,pairs . ,paths) (workbench-knot--project-edges s dots points))
               (selected (workbench-knot--selected s))
               (selected-edge (workbench-knot--edge s))
               (nav (workbench-canvas-mix bg note 0.64))
               (typed (workbench-canvas-mix bg entity 0.87))
               (quiet (workbench-canvas-mix bg fg 0.30))
               (verbs 7) (captions nil))
    (dolist (entry paths)
      (let* ((key (cdr entry)) (edge (workbench-knot--relation s key))
             (a (gethash "from" edge)) (b (gethash "to" edge))
             (parallel (gethash (car entry) pairs))
             (bend (* (if (string< a b) 1 -1) (min 38 (/ 260.0 (length parallel)))
                      (- (cl-position key parallel :test #'equal) (/ (1- (length parallel)) 2.0))))
             (claim (equal (gethash "kind" edge) "claim"))
             (active (equal key selected-edge))
             (near (or (equal a selected) (equal b selected)))
             (colour (cond (active accent) ((and (not near) (not claim)) quiet)
                           (claim typed) (t nav)))
             (mid (workbench-knot--arrow surface (gethash a points) (gethash b points)
                                          bend colour (not claim))))
        (push (list key (gethash a points) mid (gethash b points)) workbench-knot--hit-lines)
        ;; Preserve a pointer target when a parallel claim has no room for
        ;; its caption. Only that claim's own label may cover the marker.
        (when (and claim (cdr parallel) (not small) (or near (not dense))
                   (<= (length parallel) 8))
          (let* ((x (car mid)) (y (cdr mid)) (hit (cons 'edge key))
                 (box (vector (- x 7) (- y 7) (+ x 7) (+ y 7) hit)))
            (workbench-canvas-round-rect surface (- x 4) (- y 4) 9 9 4 bg colour 2)
            (push box occupied)
            (push (cons hit box) workbench-knot--hit-labels)))
        (when active
          (let ((start (gethash a points)) (end (gethash b points)))
            (workbench-knot--line surface (1+ (car start)) (cdr start) (1+ (car mid)) (cdr mid)
                                  colour (not claim))
            (workbench-knot--line surface (1+ (car mid)) (cdr mid) (1+ (car end)) (cdr end)
                                  colour (not claim))))
        (when (or active (and near (> verbs 0) (not small) (or claim (< (length dots) 8))))
          (cl-decf verbs)
          (push (list mid (concat (workbench-knot--verb edge)
                                  (when (and claim (cdr parallel) (gethash "status" edge))
                                    (concat " · " (gethash "status" edge))))
                      active (cons 'edge key)) captions))))
    (cons captions occupied)))

(defun workbench-knot--paint (s surface)
  (setq workbench-knot--hit-labels nil workbench-knot--hit-lines nil workbench-knot--hit-points nil
        workbench-knot--moving-scene nil)
  (let* ((bg (workbench-knot--colour 'default t))
         (fg (workbench-knot--colour 'default))
         (entity (workbench-knot--colour 'font-lock-function-name-face))
         (note (workbench-knot--colour 'font-lock-string-face))
         (accent (workbench-knot--colour 'font-lock-constant-face))
         (dim (workbench-canvas-mix bg fg 0.72))
         (selected (workbench-knot--selected s))
         (selected-edge (workbench-knot--edge s))
         (ids (workbench-knot--visible s))
         (small (< (workbench-knot--zoom s) 0.49))
         (labels (if small 9 28))
         (dense (> (length ids) 64))
         (w (workbench-canvas-surface-width surface))
         (h (workbench-canvas-surface-height surface))
         (pixels (workbench-canvas-surface-vec surface))
         (projection (workbench-knot--project-nodes s ids dense small))
         (points (car projection))
         (dots (cadr projection))
         (palette (list bg fg entity note accent)))
    (setq workbench-knot--scope-size (length ids)
          workbench-knot--hit-points (mapcar (lambda (id) (cons id (gethash id points))) dots))
    (fillarray pixels bg)
    (pcase-let ((`(,captions . ,occupied)
                 (workbench-knot--paint-edges s surface projection dense small palette)))
      ;; The chosen edge has first choice of label position. Titles then have
      ;; priority over all other verbs. Suppressed text stays available via e.
      (when (nth 2 (car captions))
        (let ((choice (pop captions)))
          (setq occupied (workbench-knot--caption surface (car choice) (cadr choice)
                                                  bg accent occupied t (nth 3 choice)))))
      ;; Draw the selected marker last. On crowded maps give the first labels
      ;; to landmarks and hubs. Suppressed names are available under the pointer.
      (setq dots (delete selected dots))
      (let ((notes (and dense (workbench-knot--marker w t nil note bg small)))
            (entities (and dense (workbench-knot--marker w nil nil entity bg small))))
        (dolist (id (append dots (list selected)))
          (when-let* ((pos (gethash id points)))
            (let* ((node (workbench-knot--node s id)) (active (equal id selected))
                   (paper (equal (gethash "type" node) "note")))
              (unless (and dense (not active)
                           (workbench-knot--stamp-at (if paper notes entities) pixels w h
                                                     (car pos) (cdr pos)))
                (workbench-knot--dot surface pos paper active (cond (active accent) (paper note) (t entity))
                                    bg small))))))
      (let ((named (make-hash-table :test 'equal)))
        (dolist (id (cons selected (append (when dense (workbench-knot--get s "guides"))
                                           (unless (and dense small) dots))))
          (when (and (> labels 0) (not (gethash id named)))
            (when-let* ((pos (gethash id points)))
              (puthash id t named)
              (let* ((active (equal id selected)) (node (workbench-knot--node s id))
                     (tone (cond (active accent) ((gethash "revision" node) note) (t entity)))
                     (text (if (and selected-edge (not active)
                                    (not (member selected-edge (gethash "edges" node)))) dim fg)))
                (cl-decf labels)
                (setq occupied (workbench-knot--caption
                                surface pos (gethash "title" node) (if active accent text)
                                (workbench-canvas-mix bg tone (if active .13 .045))
                                occupied nil id (workbench-canvas-mix bg tone (if active .93 .27)))))))))
      (dolist (caption captions)
        (setq occupied (workbench-knot--caption surface (car caption) (cadr caption)
                                                fg (workbench-canvas-mix bg entity 0.14)
                                                occupied t (nth 3 caption)))))))

;; Keep redisplay hot loops fast even when loading the Workbench from source.
(dolist (fn '(workbench-knot--caption workbench-knot--dot
              workbench-knot--marker workbench-knot--arrow workbench-knot--paint-edges
              workbench-knot--paint))
  (unless (byte-code-function-p (symbol-function fn)) (byte-compile fn)))

(defun workbench-knot--canvas (s)
  "Reuse the image specification and refresh exactly once per repaint."
  (setq-local track-mouse t evil-normal-state-cursor '(nil) cursor-type nil
              cursor-in-non-selected-windows nil)
  (setq workbench-knot--image
        (workbench-canvas-image workbench-knot--image (workbench-knot--width s)
                                (workbench-knot--height s)))
  (workbench-knot--paint s (workbench-canvas-image-surface workbench-knot--image))
  (workbench-canvas-insert
   workbench-knot--image " " 'pointer 'crosshair
   'help-echo "Click to select · Double-click to open · Drag a node or the map · Wheel to zoom"))
