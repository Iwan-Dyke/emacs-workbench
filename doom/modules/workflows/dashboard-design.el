;;; workflows/dashboard-design.el --- Instrument details shared by graphical panels -*- lexical-binding: t; -*-

;; Operate on a brush alone. No workspace state, text, geometry decisions
;; about content, click targets or theme names belong in these drawings.
(require 'cl-lib)
(unless (featurep 'workbench-canvas-path) (load! "../tools/canvas-path"))
(declare-function workbench-canvas-brush-colours "../tools/canvas-ui" (brush) t)
(declare-function workbench-canvas-box "../tools/canvas-ui")
(declare-function workbench-canvas-arc "../tools/canvas-path")
(declare-function workbench-canvas-segment "../tools/canvas-path")
(declare-function workbench-canvas-disc "../tools/canvas-path")
(declare-function workbench-canvas-path "../tools/canvas-path")
(declare-function workbench-canvas-mix "../tools/canvas-draw")

(defun workbench-panel-design (brush)
  "Return the optional design carried by BRUSH."
  (plist-get (workbench-canvas-brush-colours brush) :design))

(defun workbench-panel-tint (brush from to amount)
  "Blend BRUSH roles FROM and TO by AMOUNT."
  (let ((p (workbench-canvas-brush-colours brush)))
    (workbench-canvas-mix (plist-get p from) (plist-get p to) amount)))

(defun workbench-panel-wing (brush x y r &optional ink)
  "Draw the wing mark centred at X, Y with half-span R on BRUSH in INK."
  (let ((unit (/ r 50.0)))
    (workbench-canvas-path
     brush (or ink :accent)
     (mapcar (lambda (p) (vector (+ x (* unit (car p))) (+ y (* unit (cadr p)))))
             '((-50 -18) (-23 -18) (-29 -13) (-11 -9) (-6 -9) (-4 -17)
               (-2 -13) (2 -13) (4 -17) (6 -9) (11 -9) (29 -13) (23 -18)
               (50 -18) (42 -10) (37 -1) (36 4) (25 2) (16 4) (8 9)
               (0 21) (-8 9) (-16 4) (-25 2) (-36 4) (-37 -1) (-42 -10))))))

(defun workbench-panel--cog (brush x y r)
  "Draw a six-spoke insignia at X, Y within radius R on BRUSH."
  (workbench-canvas-arc brush x y r (* r 0.067) 0 360 :accent)
  (workbench-canvas-arc brush x y (* r 0.855) (* r 0.105) 0 360 :accent)
  (dotimes (i 6)
    (let* ((degrees (* i 60)) (a (* degrees (/ float-pi 180)))
           (dx (* r (cos a))) (dy (* r (sin a))))
      (workbench-canvas-segment brush x y (+ x (* dx 0.82)) (+ y (* dy 0.82))
                                (* r 0.147) :accent)
      (workbench-canvas-arc brush x y (* r 0.78) (* r 0.16)
                            (- degrees 10) (+ degrees 10) :accent)
      (workbench-canvas-arc brush x y (* r 0.87) (* r 0.15)
                            (+ degrees 24) (+ degrees 36) :bg)
      (workbench-canvas-arc brush x y (* r 0.37) (* r 0.15)
                            (+ degrees 13) (+ degrees 47) :accent)))
  (workbench-canvas-disc brush x y (* r 0.28) :accent))

(defun workbench-panel--dial (brush x y r)
  "Draw a nested, asymmetric circular seal at X, Y of radius R on BRUSH."
  (workbench-canvas-arc brush x y r (* r 0.055) 0 360 :accent)
  (workbench-canvas-arc brush x y (* r 0.87) (* r 0.035) -58 272 :instrument)
  (dolist (p '((-0.29 -0.22 0.45) (0.39 -0.14 0.29) (0.14 0.4 0.35)))
    (pcase-let* ((`(,u ,v ,size) p) (cx (+ x (* u r))) (cy (+ y (* v r))))
      (workbench-canvas-arc brush cx cy (* size r) (* r 0.057) 0 360 :accent)
      (workbench-canvas-arc brush cx cy (* size r 0.65) (* r 0.04) 20 282 :instrument)
      (workbench-canvas-disc brush cx cy (* r 0.055) :accent)))
  (workbench-canvas-disc brush (+ x (* r 0.21)) (- y (* r 0.83)) (* r 0.09) :accent)
  (workbench-canvas-disc brush (- x (* r 0.57)) (+ y (* r 0.47)) (* r 0.09) :instrument))

(defun workbench-panel-emblem (brush left y size &optional max-width)
  "Paint a panel emblem at LEFT, centred on Y, and return the width used.
SIZE is the nominal diameter. MAX-WIDTH bounds a wider mark in a fixed slot.
An undecorated theme consumes no space."
  (let ((r (* size 0.5)))
    (pcase (workbench-panel-design brush)
      ('skyline (let ((span (min (or max-width (* 2 size)) (ceiling (* size 1.45)))))
                  (workbench-panel-wing brush (+ left (* span 0.5)) y (* span 0.5))
                  span))
      ('fleet (workbench-panel--cog brush (+ left r) y r) size)
      ('orrery (workbench-panel--dial brush (+ left r) y r) size)
      (_ 0))))

(defun workbench-panel-frame (brush x y w h focus radius &optional outline)
  "Paint the W by H panel at X, Y with BRUSH. FOCUS highlights selection.
RADIUS and OUTLINE preserve the ordinary panel style on other themes."
  (let* ((design (workbench-panel-design brush))
         (ink (cond (focus :accent) ((or outline design) :line)))
         (weight (if (and focus (or outline design)) 2 1))
         (right (+ x w)) (bottom (+ y h)))
    (workbench-canvas-box brush x y w h (if focus :focus :panel)
                          (pcase design ((or 'skyline 'fleet) 0) ('orrery (min 22 (/ h 3))) (_ radius))
                          ink weight)
    (pcase design
      ('skyline
       ;; Opposite clipped corners, like a folded metal plate.
       (let ((cut (min 16 (/ h 6))))
         (dolist (p (list (list right y -1) (list x bottom 1)))
           (pcase-let* ((`(,a ,b ,dir) p) (dx (* dir cut)) (edge (* dir 0.5 weight)))
             (workbench-canvas-path brush :bg
                                    (list (vector a b) (vector (+ a dx) b) (vector a (- b dx))))
             (workbench-canvas-segment brush (+ a dx) (- b edge) (+ a edge) (- b dx)
                                       weight ink)))))
      ('fleet
       ;; Hard alignment corners double as a focus cue without relying on hue.
       (let ((length (if focus 15 7)) (stroke (if focus 3 1))
             (tone (if focus :accent (workbench-panel-tint brush :line :accent 0.45))))
         (dolist (a (list x (- right length)))
           (dolist (b (list y (- bottom length)))
             (workbench-canvas-box brush a (if (= b y) y (- bottom stroke)) length stroke tone)
             (workbench-canvas-box brush (if (= a x) x (- right stroke)) b stroke length tone)))))
      ('orrery
       (when focus
         (workbench-canvas-box brush (+ x 24) (+ y 5) (min 45 (- w 48)) 1 :instrument))))))

(provide 'workbench-dashboard-design)
;;; dashboard-design.el ends here
