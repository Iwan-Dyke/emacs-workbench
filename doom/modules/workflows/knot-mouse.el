;;; knot-mouse.el --- Pointer interaction for the native KNOT map -*- lexical-binding: t; -*-

(require 'workbench-knot-types
         (expand-file-name "knot-types" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-graph
         (expand-file-name "knot-graph" (file-name-directory (macroexp-file-name))))

(declare-function workbench-knot--active-p "knot-data")
(declare-function workbench-knot--node "knot-data")
(declare-function workbench-knot--relation "knot-data")
(defvar workbench-knot--owner)

(autoload 'mwheel-scroll "mwheel" nil t)

(defvar-local workbench-knot--pinch-start nil)
(defvar-local workbench-knot--last-zoom-paint 0.0)

(defun workbench-knot--routes ()
  "Return hit targets from the last frame actually displayed."
  (if-let* ((scene workbench-knot--moving-scene)
            (screen (workbench-knot--scene-screen scene)))
      (cl-loop for path across (workbench-knot--scene-paths scene)
               for a = (aref path 0) for b = (aref path 1)
               for from = (cons (aref screen a) (aref screen (1+ a)))
               for to = (cons (aref screen b) (aref screen (1+ b)))
               when (and (< -100 (car from) (+ 100 (workbench-knot--width workbench-knot--owner)))
                         (< -100 (car to) (+ 100 (workbench-knot--width workbench-knot--owner)))
                         (< -56 (cdr from) (+ 56 (workbench-knot--height workbench-knot--owner)))
                         (< -56 (cdr to) (+ 56 (workbench-knot--height workbench-knot--owner))))
               collect (list (aref path 5) from from to))
    workbench-knot--hit-lines))

(defun workbench-knot--hover-name (s hit)
  (cond ((stringp hit)
         (when-let* ((node (workbench-knot--node s hit)))
           (string-join
            (delq nil (list (gethash "title" node)
                            (if (gethash "revision" node) "Note" "Entity")
                            (or (gethash "kind" node) (car (gethash "types" node)))
                            (format "%d connections" (length (gethash "edges" node))))) "   ·   ")))
        ((eq 'edge (car-safe hit))
         (when-let* ((edge (workbench-knot--relation s (cdr hit))))
           (workbench-knot--label s edge)))))

(defun workbench-knot-map-hover (event)
  "Use the graph's existing mode line for pointer information. Never repaint it."
  (interactive "e")
  (let* ((pos (event-start event)) (window (posn-window pos)))
    (when (and (window-live-p window) (eq (selected-window) window)
               (eq workbench-knot--role 'graph))
      (let* ((s workbench-knot--owner)
             (label (and (workbench-knot--active-p s) (posn-image pos)
                         (not (or workbench-knot--moving-scene (workbench-knot--simulation s)))
                         (workbench-knot--hover-name s (workbench-knot--hit s (posn-object-x-y pos))))))
        (unless (equal label workbench-knot--hover-text)
          (setq workbench-knot--hover-text label)
          (force-mode-line-update))))))

(defun workbench-knot--line-distance (point a b)
  "Squared distance from POINT to the finite segment AB, including zero lengths."
  (let* ((dx (- (car b) (car a))) (dy (- (cdr b) (cdr a)))
         (x (- (car point) (car a))) (y (- (cdr point) (cdr a)))
         (d (max 1.0 (+ (* dx dx) (* dy dy))))
         (u (max 0.0 (min 1.0 (/ (+ (* x dx) (* y dy)) d)))))
    (+ (expt (- x (* dx u)) 2) (expt (- y (* dy u)) 2))))

(defun workbench-knot--nearest (points selected small x y)
  "Use the screen coordinates that were actually painted."
  (let ((limit (if small 65 197)) (best 401) hit)
    (dolist (item points hit)
      (let* ((p (cdr item)) (dx (- x (car p))) (dy (- y (cdr p))))
        (when (and (<= -20 dx 20) (<= -20 dy 20))
          (let ((d (+ (* dx dx) (* dy dy))))
            (when (and (< d best) (or (< d limit) (equal (car item) selected)))
              (setq hit (car item) best d))))))))

(defun workbench-knot--nearest-route (lines point)
  (let ((x (car point)) (y (cdr point)) (best 37) hit)
    (dolist (line lines hit)
      (let ((a (nth 1 line)) (mid (nth 2 line)) (b (nth 3 line)))
        (when (and (<= (- (min (car a) (car mid) (car b)) 6) x (+ (max (car a) (car mid) (car b)) 6))
                   (<= (- (min (cdr a) (cdr mid) (cdr b)) 6) y (+ (max (cdr a) (cdr mid) (cdr b)) 6)))
          (let ((d (min (workbench-knot--line-distance point a mid)
                        (workbench-knot--line-distance point mid b))))
            (when (< d best) (setq hit (cons 'edge (car line)) best d))))))))

(defun workbench-knot--hit (s point)
  "Prefer visible text and markers over nearby relationship strokes."
  (or (cl-loop for (key . box) in workbench-knot--hit-labels
               when (and (<= (aref box 0) (car point) (aref box 2))
                         (<= (aref box 1) (cdr point) (aref box 3)))
               return key)
      (let* ((scene workbench-knot--moving-scene)
             (points (cond
                      (scene
                       (let ((pixels (workbench-knot--scene-screen scene)))
                         (cl-loop for id across (workbench-knot--scene-ids scene)
                                  for i from 0 by 2
                                  collect (cons id (cons (aref pixels i) (aref pixels (1+ i)))))))
                      (workbench-knot--image workbench-knot--hit-points)
                      (t (mapcar (lambda (id) (cons id (workbench-knot--screen s id)))
                                 (workbench-knot--visible s))))))
        (workbench-knot--nearest points (workbench-knot--selected s)
                                 (if scene (workbench-knot--scene-small scene)
                                   (< (workbench-knot--zoom s) .49))
                                 (car point) (cdr point)))
      (workbench-knot--nearest-route (workbench-knot--routes) point)))

(defun workbench-knot--point-at (s hit double)
  (cond
   ((stringp hit)
    (workbench-knot--select s hit)
    (when double
      (if (gethash "revision" (workbench-knot--node s hit))
          (workbench-knot--read s hit)
        (workbench-knot--select s hit t)
        (setf (workbench-knot--inspector s) t)
        (workbench-knot--layout s 'inspector))))
   ((eq (car-safe hit) 'edge)
    (workbench-knot--inspect-edge s (cdr hit)))
   (t (workbench-knot--redraw s))))

(defun workbench-knot--drag-scene (s window)
  "Reuse the moving display list, or build one lazily at the first drag.
No external solver is required for this fast path."
  (or workbench-knot--moving-scene
      (let* ((ids (workbench-knot--visible s))
             (selected (workbench-knot--selected s)))
        ;; Display-only geometry is independent of the Node solver budget.
        (when (>= (length ids) 65)
          (ignore-errors
            (workbench-knot--scene s (cons selected (remove selected ids)) window t))))))

(defun workbench-knot--drag (s hit event)
  "Track mouse movement in image coordinates. Mutate only disposable geometry."
  (let* ((start (posn-x-y (event-start event))) (window (selected-window))
         (zoom (workbench-knot--zoom s)) (model (workbench-knot--model s))
         (p (and (stringp hit) (workbench-knot--point s hit)))
         (x (if p (car p) (workbench-knot--x s))) (y (if p (cdr p) (workbench-knot--y s)))
         (cx (/ (workbench-knot--width s) 2)) (cy (/ (workbench-knot--height s) 2))
         (next nil) (workbench-knot--drag-window nil) (last 0) scene)
    (track-mouse
      (while (progn
               (setq next (read-event))
               (when (and (eq model (workbench-knot--model s))
                          (memq (event-basic-type next) '(mouse-movement mouse-1))
                          (eq window (posn-window (event-end next))))
                 (let* ((at (posn-x-y (event-end next)))
                        (dx (- (car at) (car start))) (dy (- (cdr at) (cdr start))))
                   (when (or workbench-knot--drag-window (> (+ (abs dx) (abs dy)) 4))
                     (unless workbench-knot--drag-window
                       (setq workbench-knot--drag-window window
                             scene (workbench-knot--drag-scene s window)))
                     (if p
                         (setf (car p) (+ x (/ dx zoom)) (cdr p) (+ y (/ dy zoom)))
                       ;; The origin stays put if a popup reduces the canvas.
                       (setf (workbench-knot--x s) (+ x (/ (- (/ (workbench-knot--width s) 2) cx dx) zoom))
                             (workbench-knot--y s) (+ y (/ (- (/ (workbench-knot--height s) 2) cy dy) zoom))))
                     (when (> (- (float-time) last) (if scene 0.016 0.025))
                       (setq last (float-time))
                       (if (and scene (eq workbench-knot--image (workbench-knot--scene-image scene)))
                           (workbench-knot--live-apply s scene nil)
                         (workbench-knot--render s window))
                       (redisplay)))))
               (mouse-movement-p next))))
    (cond ((not (eq (event-basic-type next) 'mouse-1))
           (workbench-knot--redraw s)
           (push next unread-command-events))
          ((not (eq model (workbench-knot--model s))) (workbench-knot--redraw s))
          (workbench-knot--drag-window
           (if (not p) (workbench-knot--redraw s)
             (workbench-knot--select s hit)
             ;; The grabbed record is now the pin. Use the explicit gesture
             ;; policy, which never auto-fits or changes a paused map.
             (let ((count (length (workbench-knot--visible s))))
               (when (or (<= 2 count 64) (and (<= 65 count 4096) (workbench-knot--live-config s)))
                 (workbench-knot--animate s t)))))
          (t (workbench-knot--point-at s hit (memq 'double (event-modifiers event)))))))

(defun workbench-knot-map-down (event)
  (interactive "e")
  (let* ((pos (event-start event)) (window (posn-window pos)))
    (when (window-live-p window)
      (select-window window)
      (when (and workbench-knot--image (posn-image pos)
                 (workbench-knot--active-p workbench-knot--owner))
        (let* ((s workbench-knot--owner)
               (hit (workbench-knot--hit s (posn-object-x-y pos))))
          (workbench-knot--freeze s)
          (workbench-knot--drag s hit event))))))

(defun workbench-knot--zoom-preview (s)
  "Reuse one geometry pass per wheel burst. Render the final view once at rest."
  (let* ((window (selected-window)) (image workbench-knot--image)
         (model (workbench-knot--model s)) (buffer (current-buffer))
         (scene (and image (workbench-knot--drag-scene s window))))
    (if (not (and scene (eq image (workbench-knot--scene-image scene))))
        (workbench-knot--redraw s)
      (when (or (not workbench-knot--moving-scene)
                (> (- (float-time) workbench-knot--last-zoom-paint) 0.016))
        (setq workbench-knot--last-zoom-paint (float-time))
        (workbench-knot--live-apply s scene nil))
      (setf (workbench-knot--wheel s)
            (run-at-time
             0.10 nil
             (lambda ()
               (setf (workbench-knot--wheel s) nil)
               (when (and (workbench-knot--active-p s) (eq model (workbench-knot--model s))
                          (window-live-p window) (eq buffer (window-buffer window))
                          (eq image (buffer-local-value 'workbench-knot--image buffer)))
                 (workbench-knot--redraw s))))))))

(defun workbench-knot--zoom-at (s xy scale &optional gesture)
  (let* ((before (workbench-knot--zoom s)) (after (min 5.0 (max 0.001 scale)))
         (delta (- (/ 1.0 before) (/ 1.0 after))))
    (workbench-knot--freeze s)
    (cl-incf (workbench-knot--x s) (* delta (- (car xy) (/ (workbench-knot--width s) 2))))
    (cl-incf (workbench-knot--y s) (* delta (- (cdr xy) (/ (workbench-knot--height s) 2))))
    (setf (workbench-knot--zoom s) after)
    (if gesture (workbench-knot--zoom-preview s) (workbench-knot--redraw s))))

(defun workbench-knot-map-wheel (event)
  (interactive "e")
  (let* ((pos (event-start event)) (window (posn-window pos)))
    (when (window-live-p window)
      (with-selected-window window
        (if (and workbench-knot--image (posn-image pos))
            (let ((z (workbench-knot--zoom workbench-knot--owner)))
              (workbench-knot--zoom-at
               workbench-knot--owner (posn-object-x-y pos)
               (pcase (event-basic-type event)
                 ('pinch
                  (when (or (not workbench-knot--pinch-start)
                            (and (zerop (nth 2 event)) (zerop (nth 3 event)) (zerop (nth 5 event))))
                    (setq workbench-knot--pinch-start z))
                  (* workbench-knot--pinch-start (nth 4 event)))
                 ((or 'mouse-4 'wheel-up) (* z 1.16))
                 (_ (/ z 1.16))) t))
          (unless (eq (event-basic-type event) 'pinch) (mwheel-scroll event)))))))

(provide 'workbench-knot-mouse)
;;; knot-mouse.el ends here
