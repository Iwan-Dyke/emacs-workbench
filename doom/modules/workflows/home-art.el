;;; workflows/home-art.el --- Optional Home illustrations -*- lexical-binding: t; -*-

;; Static drawings, never status indicators. Each Home buffer keeps at
;; most one header and one selection mark at the current pixel density.
(require 'cl-lib)
(require 'workbench-dashboard-design
         (expand-file-name "dashboard-design" (file-name-directory (macroexp-file-name))))
(require 'workbench-canvas-path
         (expand-file-name "../tools/canvas-path" (file-name-directory (macroexp-file-name))))

(defvar-local workbench-home--banner-tile nil)
(defvar-local workbench-home--focus-tile nil)

(defun workbench-home--illustrate (brush x y w h scale fill cached paint)
  "Centre a W × H illustration on BRUSH at X, Y with local SCALE and FILL.
Run PAINT on a fresh brush only when CACHED no longer fits. Return the tile
and its key for reuse at any position."
  (let* ((colours (workbench-canvas-brush-colours brush))
         (density (workbench-canvas-brush-scale brush))
         (key (list w h scale colours))
         (width (round (* w scale))) (height (round (* h scale))))
    (unless (equal key (car cached))
      (let ((tile (workbench-canvas-make-surface width height (plist-get colours fill))))
        (funcall paint (workbench-canvas-make-brush
                        :surface tile :scale scale :colours colours))
        (setq cached (cons key tile))))
    (workbench-canvas-blit (workbench-canvas-brush-surface brush) (cdr cached)
                           (round (- (* x density) (* width 0.5)))
                           (round (- (* y density) (* height 0.5))))
    cached))

(defun workbench-home-focus-art (brush x y r)
  "Engrave the open space on a tall selected tile around X, Y at radius R."
  ;; Include the fleet crosshair and the outermost dial in the bitmap.
  (let ((dx (+ r 13)) (dy (+ r 3)))
    (setq workbench-home--focus-tile
          (workbench-home--illustrate
           brush x y (* dx 2) (* dy 2) (workbench-canvas-brush-scale brush)
           :focus workbench-home--focus-tile
           (lambda (tile) (workbench-home--mark tile dx dy r))))))

(defun workbench-home--mark (brush x y r)
  "Draw the selection mark on BRUSH at X, Y with radius R."
  (let ((ink (workbench-panel-tint brush :focus :instrument 0.49))
        (dim (workbench-panel-tint brush :focus :instrument 0.21)))
    (pcase (workbench-panel-design brush)
      ('scanner
       ;; Broken ridges, scan line and four framing marks.
       (let* ((cy (- y (* r 0.12))) (weight (* r 0.046)))
         (dotimes (i 6)
           (let ((d (* r (+ 0.13 (* i 0.13)))))
             (if (= (mod i 3) 1)
                 (let ((a (if (= i 1) 235 304)))
                   (workbench-canvas-arc brush x cy d weight 180 a ink)
                   (workbench-canvas-arc brush x cy d weight (+ a 21) 360 ink))
               (workbench-canvas-arc brush x cy d weight 180 360 ink))
             (dolist (side '(-1 1))
               (let* ((a (+ x (* side d))) (inside (- a (* side weight)))
                      (len (* r (- 0.97 (* 0.09 i))))
                      (end (+ cy len)) (bend (* len (if (= side -1) -0.31 0.24))))
                 (workbench-canvas-path brush ink
                   (list (vector a cy) (vector a (+ cy (* len 0.6)) (+ a bend) end)
                         (vector (+ inside bend) end)
                         (vector inside (+ cy (* len 0.6)) inside cy)))))))
         (workbench-canvas-segment brush x cy (- x (* r 0.074)) (+ y (* r 0.65)) weight ink)
         (workbench-canvas-box brush (- x r 5) (+ y 4) (+ r r 10) 1
                               (workbench-panel-tint brush :focus :accent 0.74))
         (dolist (a (list (- x r 3) (+ x r -4)))
           (dolist (b (list (- y r) (+ y r -7)))
             (workbench-canvas-box brush a (if (> b y) (+ b 6) b) 7 1 dim)
             (workbench-canvas-box brush (if (> a x) (+ a 6) a) b 1 7 ink)))))
      ('fleet
       (workbench-canvas-arc brush x y r 1 0 360 ink)
       (dotimes (i 9)
         (let* ((dy (* r 0.19 (- i 4))) (w (sqrt (- (* r r) (* dy dy)))))
           (workbench-canvas-box brush (- x w) (+ y dy) (* 2 w) 1 dim)))
       (workbench-canvas-box brush (- x r 12) y (+ (* r 2) 24) 1 ink)
       (workbench-canvas-box brush (+ x (* r 0.4)) (- y (* r 0.87)) 1 (* r 1.74) dim)
       (let ((cx (- x (* r 0.32))) (cy (- y (* r 0.4))))
         (workbench-canvas-disc brush cx cy (* r 0.28) :focus)
         (workbench-canvas-arc brush cx cy (* r 0.27) 1.5 0 360 ink)
         (workbench-canvas-disc brush cx cy 2 ink)))
      ('orrery
       (let ((amber (workbench-panel-tint brush :focus :accent 0.78)))
         (workbench-canvas-arc brush x y r 1 0 360 ink)
         (workbench-canvas-arc brush x y (* r 0.84) 2 -32 208 dim)
         (workbench-canvas-arc brush x y (* r 0.84) 2 218 311 amber)
         (dolist (p '((-0.44 -0.14 0.27) (0.21 0.08 0.47) (-0.23 0.45 0.16)))
           (pcase-let* ((`(,dx ,dy ,size) p) (cx (+ x (* r dx))) (cy (+ y (* r dy))))
             (workbench-canvas-arc brush cx cy (* r size) 1.2 0 360 ink)
             (workbench-canvas-disc brush cx cy 1.8 amber)))
         (workbench-canvas-disc brush x (+ y r) 2.5 amber))))))

(defun workbench-home--batcomputer (brush)
  "Draw a five-monitor console in cool light, with a recessed control deck."
  (let ((edge (workbench-panel-tint brush :bg :instrument 0.64))
        (glass (workbench-panel-tint brush :bg :instrument 0.095))
        (light (workbench-panel-tint brush :bg :accent 0.87)))
    ;; Hinge the screens in towards the centre, with the keyboard in front.
    (dolist (side '(-1 1))
      (cl-flet ((at (dx) (+ 300 (* side dx))))
        (dolist (screen '((85 190 14 5 54 62) (196 272 21 12 53 59)))
          (pcase-let ((`(,a ,b ,top ,rise ,bottom ,drop) screen))
            (workbench-canvas-path brush edge
              (list (vector (at a) top) (vector (at b) rise)
                    (vector (at b) drop) (vector (at a) bottom)))
            (workbench-canvas-path brush glass
              (list (vector (at (+ a 2)) (+ top 2)) (vector (at (- b 2)) (+ rise 2))
                    (vector (at (- b 2)) (- drop 2)) (vector (at (+ a 2)) (- bottom 2))))))
        (workbench-canvas-box brush (at 82) 22 1 22 light)
        (workbench-canvas-box brush (min (at 195) (at 191)) 25 4 18 :line)
        (workbench-canvas-box brush (min (at 275) (at 86)) 64 189 2 :line)
        (workbench-canvas-box brush (min (at 203) (at 102)) 67 101 1 edge)
        (dotimes (j 3) (workbench-canvas-box brush (at (+ 201 (* j 7))) 61 4 1 light))))
    ;; Outer monitors. Spectral bars on the left, paired traces on the right.
    (dotimes (i 14)
      (let ((h (+ 4 (* 18 (abs (* (cos (* i 0.62)) (sin (* i 0.38))))))))
        (workbench-canvas-box brush (+ 38 (* 4 i)) (- 47 h) 2 h (if (> h 14) light edge))))
    (workbench-canvas-box brush 37 50 32 1 edge)
    (dotimes (i 29)
      (let ((h (* (sin (* i 0.34)) 10)) (x (+ 509 (* 1.9 i))))
        (workbench-canvas-box brush x (- 36 (abs h)) 1 (* 2 (abs h)) :line)
        (workbench-canvas-disc brush x (+ 36 h) 1 light)
        (workbench-canvas-disc brush x (- 36 h) 1 edge)))
    ;; Left sweep. Right side carries a fixed waveform and a tuning scale.
    (workbench-canvas-arc brush 146 34 21 1 0 360 edge)
    (workbench-canvas-arc brush 146 34 15 1 0 360 :line)
    (workbench-canvas-box brush 117 34 58 1 :line)
    (workbench-canvas-box brush 146 14 1 40 :line)
    (workbench-canvas-path brush :focus [[146 34] [145 14] [154 15] [162 22]])
    (workbench-canvas-segment brush 146 34 162 22 1.5 :accent)
    (dolist (p '((139 25) (154 40) (136 45)))
      (workbench-canvas-disc brush (car p) (cadr p) 1.6 light))
    (dotimes (i 6)
      (workbench-canvas-box brush 178 (+ 18 (* i 5)) (if (= i 2) 7 4) 2 edge))
    (dotimes (i 37)
      (let* ((freq (* (sin (* i 0.78)) (sin (* i 0.33))))
             (amp (+ 1.5 (* (abs freq) 14))))
        (workbench-canvas-box brush (+ 396 (* i 2.3)) (- 33 amp) 1 (* 2 amp)
                              (if (> amp 7) light edge))))
    (workbench-canvas-box brush 422 52 60 1 :line)
    (workbench-canvas-box brush 455 51 10 2 light)
    ;; Centre display, horizontal graticule, sight and illuminated insignia.
    (workbench-canvas-path brush edge
      [[218 10] [227 1] [373 1] [382 10] [382 53] [373 62] [227 62] [218 53]])
    (workbench-canvas-path brush :panel
      [[220 11] [228 3] [372 3] [380 11] [380 52] [372 60] [228 60] [220 52]])
    (dotimes (i 9) (workbench-canvas-box brush 225 (+ 7 (* 6 i)) 150 1 glass))
    (dotimes (i 4)
      (let ((angle (+ 9 (* i 90))))
        (workbench-canvas-arc brush 300 32 27 1 angle (+ angle 72) edge)))
    (workbench-canvas-arc brush 300 32 22 1 0 360 :line)
    (workbench-canvas-box brush 274 2 52 2 light)
    (workbench-panel-wing brush 300 32 46 :focus)
    (workbench-panel-wing brush 300 32 43 :accent)
    (dolist (x '(227 360))
      (workbench-canvas-box brush x 31 13 1 light)
      (workbench-canvas-box brush (+ x 6) 26 1 11 light))
    (workbench-canvas-path brush :line [[211 64] [389 64] [403 74] [197 74]])
    (dotimes (i 22)
      (dolist (y '(66 70))
        (workbench-canvas-box brush (+ 213 (* i 8)) y 6 2
                              (if (and (= y 66) (= (mod i 7) 0)) light :panel))))))

(defun workbench-home--fleet (brush)
  "Draw a scarlet side elevation with plotting marks and escorts on BRUSH."
  (let ((wire (workbench-panel-tint brush :bg :accent 0.69))
        (grid (workbench-panel-tint brush :bg :accent 0.22)))
    (cl-flet ((line (a b c d &optional ink)
                (workbench-canvas-segment brush a b c d 1 (or ink wire))))
      (dotimes (i 43)
        (let ((x (+ 90 (* i 10))) (major (zerop (mod i 6))))
          (workbench-canvas-box brush x 69 1 (if major 4 2) (if major wire :line))
          (when major (workbench-canvas-box brush x 7 1 60 grid))))
      (dolist (y '(20 33 46 59))
        (workbench-canvas-box brush 78 y 445 1 grid))
      ;; Keel, layered superstructure, conning tower and deflector domes.
      (workbench-canvas-path brush :focus
        [[113 49] [257 38] [265 34] [305 31] [311 26] [354 24] [356 18]
         [339 16] [336 10] [390 10] [387 16] [373 18] [375 24] [403 27]
         [410 32] [435 34] [461 42] [467 54] [430 61] [348 61] [342 64]
         [308 64] [302 61] [250 60]])
      (dolist (edge '((113 49 462 42) (113 49 250 60) (250 60 430 61)
                      (430 61 467 54) (467 54 461 42) (461 42 435 34)
                      (435 34 408 32) (408 32 403 27) (403 27 375 24)
                      (375 24 311 26) (311 26 305 31) (305 31 265 34)
                      (265 34 257 38) (257 38 113 49) (279 36 409 32)
                      (356 24 360 16) (369 16 373 24) (268 45 350 35)
                      (366 35 421 42) (267 54 310 61) (401 54 377 60)))
        (apply #'line edge))
      (workbench-canvas-box brush 337 10 53 6 :line 1 :accent)
      (dolist (x '(346 381))
        (workbench-canvas-arc brush x 8 3.5 1.4 0 360 :accent))
      (line 113 49 467 49 :accent)
      (line 153 52 463 52)
      (dotimes (i 29)
        (workbench-canvas-box brush (+ 229 (* i 8)) 46 (if (= 0 (mod i 3)) 6 2) 1 :accent))
      (dolist (y '(43 48 53))
        (workbench-canvas-box brush 466 y 9 3 wire)
        (workbench-canvas-box brush 477 y 2 3 :accent))
      ;; Escort silhouettes bracket the projection.
      (dolist (ship '((37 27 12) (61 46 8) (540 45 10) (571 27 14)))
        (pcase-let ((`(,x ,y ,r) ship))
          (workbench-canvas-disc brush x y (* r 0.43) wire)
          (workbench-canvas-disc brush x y (* r 0.23) :bg)
          (dolist (dir '(-1 1))
            (let ((wing (+ x (* dir r 0.83))))
              (line (+ x (* dir r 0.36)) y wing y :accent)
              (workbench-canvas-box brush wing (- y r) 2 (* 2 r) wire)
              (workbench-canvas-box brush (- wing dir) (- y (* r 0.7)) 1 (* r 1.4) :accent))))))))

(defun workbench-home--orrery (brush)
  "Draw linked amber and cyan time instruments on BRUSH."
  (let ((brass (workbench-panel-tint brush :bg :accent 0.61))
        (aqua (workbench-panel-tint brush :bg :instrument 0.55)))
    (dolist (side '(-1 1))
      (cl-flet ((at (dx) (+ 300 (* side dx))))
        (workbench-canvas-box brush (min (at 35) (at 296)) 38 261 1 :line)
        (workbench-canvas-box brush (min (at 26) (at 129)) 25 103 1 brass)
        (workbench-canvas-box brush (min (at 28) (at 193)) 54 165 1 aqua)
        (dotimes (i 48)
          (let* ((wave (* (sin (* i 0.41)) (sin (* i 0.12))))
                 (h (+ 1 (* 12 (abs wave)))))
            (workbench-canvas-box brush (at (+ 148 (* i 3))) (- 38 h) 1 (* 2 h)
                                  (if (> h 9) brass :line))))
        (dolist (ring '((52 31 17) (95 43 20) (132 27 10) (197 54 6)))
          (pcase-let* ((`(,offset ,y ,r) ring) (x (at offset))
                       (start (* side (+ 35 offset))))
            (workbench-canvas-disc brush x y r :bg)
            (workbench-canvas-arc brush x y r 1 0 360 aqua)
            (workbench-canvas-arc brush x y (- r 3) 1.6 start (+ start 256) :accent)
            (workbench-canvas-arc brush (at (- offset (* r 0.22))) (+ y (* side 2))
                                  (* 0.42 r) 1 0 360 brass)
            (workbench-canvas-disc brush (at (+ offset (* r 0.7))) y 2 :instrument)))
        (workbench-canvas-disc brush (at 151) 54 2 :accent)))
    (workbench-canvas-disc brush 300 38 37 :bg)
    (workbench-canvas-arc brush 300 38 37 1 0 360 brass)
    (dotimes (i 36)
      (let ((a (* i 10)))
        (workbench-canvas-arc brush 300 38 35 (if (zerop (mod i 3)) 5 2)
                              a (+ a 2) :instrument)))
    (dolist (arc '((28 2 7 113) (28 3 123 284) (28 1 290 358)
                   (23 1 0 360) (17 1 82 398) (11 2 0 360)))
      (apply #'workbench-canvas-arc brush 300 38 (append arc '(:accent))))
    (workbench-canvas-arc brush 297 35 13 1 0 360 :instrument)
    (workbench-canvas-disc brush 300 38 4 :accent)
    (workbench-canvas-disc brush 316 22 3 :instrument)
    (workbench-canvas-disc brush 280 48 4 :accent)))

(defun workbench-home-banner (brush x y width height)
  "Fit an optional banner between X and X + WIDTH, centred at Y on BRUSH.
HEIGHT is in logical pixels. Omit the art if it would crowd the controls."
  (let* ((colours (workbench-canvas-brush-colours brush))
         (paint (pcase (plist-get colours :design)
                  ('scanner #'workbench-home--batcomputer)
                  ('fleet #'workbench-home--fleet)
                  ('orrery #'workbench-home--orrery)))
         (density (workbench-canvas-brush-scale brush))
         (fit (min 1.0 (/ width 600.0) (/ height 76.0))))
    (when (and paint (>= fit 0.5))
      (setq workbench-home--banner-tile
            (workbench-home--illustrate
             brush (+ x (* 0.5 width)) y 600 76 (* fit density)
             :bg workbench-home--banner-tile paint)))))

(provide 'workbench-home-art)
;;; home-art.el ends here
