;;; knot-live.el --- Optional large maps using KNOT's own solver -*- lexical-binding: t; -*-

(require 'workbench-knot-types
         (expand-file-name "knot-types" (file-name-directory (macroexp-file-name))))
(declare-function workbench-knot--motion-profile "knot-config")

(require 'cl-lib)
(require 'json)

(declare-function workbench-canvas-mix "../tools/canvas-draw")
(declare-function workbench-canvas-surface-height "../tools/canvas-draw" (surface) t)
(declare-function workbench-canvas-surface-vec "../tools/canvas-draw" (surface) t)
(declare-function workbench-canvas-surface-width "../tools/canvas-draw" (surface) t)
(declare-function workbench-canvas-image-surface "../tools/canvas-ui")
(declare-function workbench-knot--arrow "knot-canvas")
(declare-function workbench-knot--colour "knot-canvas")
(declare-function workbench-knot--line "knot-canvas")
(declare-function workbench-knot--marker "knot-canvas")
(declare-function workbench-knot--stamp-at "knot-canvas")
(declare-function workbench-knot--active-p "knot-data")
(declare-function workbench-knot--get "knot-data")
(declare-function workbench-knot--node "knot-data")
(declare-function workbench-knot--relation "knot-data")
(declare-function workbench-knot--fit "knot-geometry")
(declare-function workbench-knot--layer-p "knot-geometry")
(declare-function workbench-knot--point "knot-geometry")

(defvar workbench-knot--directory)
(defvar workbench-knot--hit-labels)
(defvar workbench-knot--hit-lines)
(defvar workbench-knot--image)
(defvar workbench-knot--moving-scene)
(defvar workbench-knot-motion-enabled)

(defun workbench-knot--live-config (&optional session)
  (let* ((entry (workbench-knot--motion-profile))
         (node (nth 1 entry))
         (dir (and session (workbench-knot--get session "engines")))
         (solver (or (nth 2 entry)
                     (and node (stringp dir) (file-name-absolute-p dir)
                          (not (file-remote-p dir))
                          (expand-file-name "library_forces.js" dir)))))
    (when (and (cl-every (lambda (file)
                           (and (stringp file) (file-name-absolute-p file)
                                (not (file-remote-p file)) (file-regular-p file)))
                         (list node solver))
               (file-executable-p node)
               (equal (file-name-nondirectory solver) "library_forces.js"))
      (list node solver))))

(defun workbench-knot--live-bounds (s ids)
  "Retain a stable solver scale over pauses, nudges, zoom and changes of selection.
Re-normalising every run to its last positions would repeatedly shrink a hub."
  (let* ((scope (if (workbench-knot--overview s) 'overview
                  (cons (workbench-knot--anchor s) (workbench-knot--depth s))))
         (key (cons scope (length ids)))
         (stages (workbench-knot--stages s))
         (saved (assoc key stages)))
    (unless saved
      (let* ((first (workbench-knot--point s (car ids)))
             (x (car first)) (y (cdr first)) (u x) (v y))
        (dolist (id (cdr ids))
          (let ((p (workbench-knot--point s id)))
            (setq x (min x (car p)) y (min y (cdr p))
                  u (max u (car p)) v (max v (cdr p)))))
        (setq saved (cons key (vector x y u v)))))
    ;; A bounded history holds only ephemeral camera geometry.
    (setf (workbench-knot--stages s) (cons saved (seq-take (delq saved stages) 15)))
    (cdr saved)))

(defun workbench-knot--gesture-paths (s index bg ink note typed accent)
  "Keep the last visible routes during a gesture. No solver input is needed."
  (let ((nav (workbench-canvas-mix bg note .64))
        (quiet (workbench-canvas-mix bg ink .30)) paths)
    ;; Hit targets are front to back. Paint in the opposite order.
    (dolist (line (seq-take workbench-knot--hit-lines 650))
      (when-let* ((key (car line)) (edge (workbench-knot--relation s key))
                  (a (gethash (gethash "from" edge) index))
                  (b (gethash (gethash "to" edge) index))
                  ((workbench-knot--layer-p s edge)))
        (let* ((claim (equal "claim" (gethash "kind" edge)))
               (chosen (equal key (workbench-knot--edge s)))
               (colour (cond (chosen accent) (claim typed)
                             ((or (zerop a) (zerop b)) nav) (t quiet))))
          (push (vector (* a 2) (* b 2) colour (not claim) (or claim chosen) key) paths))))
    (vconcat paths)))

(defun workbench-knot--scene (s ids window &optional gesture)
  "Keep positions by reference. GESTURE omits the solver topology and bounds."
  (with-selected-window window
    (let* ((image workbench-knot--image)
           (surface (workbench-canvas-image-surface image))
           (width (workbench-canvas-surface-width surface))
           (index (make-hash-table :test 'equal))
           (small (< (workbench-knot--zoom s) 0.49))
           (bg (workbench-knot--colour 'default t))
           (ink (workbench-knot--colour 'default))
           (entity-colour (workbench-knot--colour 'font-lock-function-name-face))
           (note-colour (workbench-knot--colour 'font-lock-string-face))
           (accent (workbench-knot--colour 'font-lock-constant-face))
           (entity (workbench-knot--marker width nil nil entity-colour bg small))
           (note (workbench-knot--marker width t nil note-colour bg small))
           (nav (workbench-canvas-mix bg ink 0.42))
           (dim (workbench-canvas-mix bg ink 0.26))
           (typed (workbench-canvas-mix bg entity-colour 0.78))
           (i 0) (n 0) links markers claims near other active)
      (dolist (id ids)
        (let ((paper (equal "note" (gethash "type" (workbench-knot--node s id)))))
          (push (cond ((zerop i) (workbench-knot--marker width paper t accent bg small))
                      (paper note)
                      (t entity))
                markers))
        (puthash id i index)
        (cl-incf i))
      (dolist (id (unless gesture ids))
        (dolist (key (gethash "edges" (workbench-knot--node s id)))
          (let* ((edge (workbench-knot--relation s key)) (a (gethash id index))
                 (b (gethash (gethash "to" edge) index)))
            ;; Visit each non-literal relationship once, including parallel claims.
            (when (and b (equal id (gethash "from" edge)))
              (when (> (cl-incf n) 40000) (error "Motion link budget"))
              (push a links)
              (push b links)
              (let* ((claim (equal "claim" (gethash "kind" edge)))
                     (chosen (equal key (workbench-knot--edge s)))
                     (incident (or (zerop a) (zerop b)))
                     (colour (cond (chosen accent) (claim typed) (incident nav) (t dim)))
                     (path (vector (* a 2) (* b 2) colour (not claim) (or claim chosen) key)))
                (when (workbench-knot--layer-p s edge)
                  (cond (chosen (push path active)) (claim (push path claims))
                        (incident (push path near)) (t (push path other)))))))))
      (make-workbench-knot--scene
       :ids (vconcat ids) :small small
       :points (vconcat (mapcar (lambda (id) (workbench-knot--point s id)) ids))
       :edges (vconcat (nreverse links)) :bounds (unless gesture (workbench-knot--live-bounds s ids))
       :image image :bg bg :surface surface
       :markers (vconcat (nreverse markers)) :screen (make-vector (* 2 i) 0)
       :paths (if gesture
                  (workbench-knot--gesture-paths s index bg ink note-colour typed accent)
                (vconcat (nreverse (seq-take (nconc active claims near other) 650))))))))

(defun workbench-knot--live-request (scene solver)
  (let* ((ps (workbench-knot--scene-points scene))
         (coords (make-vector (* 2 (length ps)) 0))
         (spec (cdr (workbench-knot--scene-image scene))))
    (dotimes (i (length ps))
      (aset coords (* i 2) (car (aref ps i)))
      (aset coords (1+ (* i 2)) (cdr (aref ps i))))
    (concat (json-serialize
             (list :version 1 :solver solver :points coords
                   :links (workbench-knot--scene-edges scene) :bounds (workbench-knot--scene-bounds scene)
                   :aspect (/ (float (plist-get spec :data-width)) (plist-get spec :data-height)))) "\n")))

(defun workbench-knot--live-valid-p (scene data number)
  "Reject malformed frames before touching any position, including the pin."
  (and (vectorp data) (<= 1 number 55)
       (= (length data) (1+ (* 2 (length (workbench-knot--scene-points scene)))))
       (eql (aref data 0) number) (memq (aref data 2) '(0 1))
       (natnump (aref data 1))
       (or (< number 55) (zerop (aref data 2)))
       (let ((i 0) (ok t))
         (while (and ok (< i (length data)))
           (let ((v (aref data i)))
             (setq ok (and (integerp v) (<= -10000000 v 10000000))))
           (cl-incf i))
         ok)))

(defun workbench-knot--live-apply (s scene data)
  "Paint one validated frame. Nil DATA repaints geometry during a pointer drag.
Full captions and routing return at rest."
  ;; Hit testing reads this frame's geometry on demand, without allocating a
  ;; second list of paths for every animation frame. IDs stay inside Emacs.
  (setq workbench-knot--moving-scene scene workbench-knot--hit-labels nil)
  (let* ((ps (workbench-knot--scene-points scene))
         (surface (workbench-knot--scene-surface scene))
         (screen (workbench-knot--scene-screen scene))
         (markers (workbench-knot--scene-markers scene))
         (paths (workbench-knot--scene-paths scene))
         (pixels (workbench-canvas-surface-vec surface))
         (w (workbench-canvas-surface-width surface))
         (h (workbench-canvas-surface-height surface))
         ;; ROUND's divisor avoids allocating a temporary float per axis
         ;; and node on every frame. Share this scale with the resting map.
         (units (/ 1.0 (workbench-knot--zoom s)))
         (cx (workbench-knot--x s)) (cy (workbench-knot--y s)))
    (fillarray pixels (workbench-knot--scene-bg scene))
    (dotimes (i (length ps))
      (let ((p (aref ps i)) (a (* 2 i)))
        (when (and data (not (zerop i)))
          (setcar p (aref data (1+ a)))
          (setcdr p (aref data (+ 2 a))))
        (aset screen a (+ (/ w 2) (round (- (car p) cx) units)))
        (aset screen (1+ a) (+ (/ h 2) (round (- (cdr p) cy) units)))))
    (dotimes (i (length paths))
      (let* ((path (aref paths i)) (a (aref path 0)) (b (aref path 1))
             (x (aref screen a)) (y (aref screen (1+ a)))
             (u (aref screen b)) (v (aref screen (1+ b))))
        (when (and (< -100 x (+ w 100)) (< -100 u (+ w 100))
                   (< -56 y (+ h 56)) (< -56 v (+ h 56)))
          (if (aref path 4)
              (workbench-knot--arrow surface (cons x y) (cons u v) 0 (aref path 2) (aref path 3))
            (workbench-knot--line surface x y u v (aref path 2) t)))))
    ;; Stamp the selected record last. Restore clipped markers on the final paint.
    (let ((i (length ps)))
      (while (> i 0)
        (cl-decf i)
        (workbench-knot--stamp-at (aref markers i) pixels w h
                                  (aref screen (* 2 i)) (aref screen (1+ (* 2 i))))))
    (canvas-refresh (workbench-knot--scene-image scene) t)))

(dolist (fn '(workbench-knot--live-valid-p workbench-knot--live-apply
              workbench-knot--live-bounds workbench-knot--live-request
              workbench-knot--gesture-paths workbench-knot--scene))
  (unless (byte-code-function-p (symbol-function fn))
    (byte-compile fn)))

(defun workbench-knot--live-start (s ids window config explicit finish)
  "Ask for one frame at a time. FINISH owns cancellation and final repaint.
A late child never draws over another view."
  (let* ((default-directory workbench-knot--directory)
         (process-environment '("LANG=C.UTF-8"))
         (script (expand-file-name "../../../tools/knot_motion.cjs" workbench-knot--directory))
         (buffer (window-buffer window)) (model (workbench-knot--model s))
         (selected (workbench-knot--selected s)) (number 0) chunks (received 0)
         (limit (* 24 (length ids)))
         (scene nil) proc)
    (cl-labels
        ((ours (p) (and p (eq p (workbench-knot--simulation s))))
         (current ()
           (and (workbench-knot--active-p s) (eq model (workbench-knot--model s))
                workbench-knot-motion-enabled (not (workbench-knot--paused s))
                (equal selected (workbench-knot--selected s))
                (window-live-p window) (eq buffer (window-buffer window))
                (eq s (buffer-local-value 'workbench-knot--owner buffer))
                (eq (workbench-knot--scene-image scene)
                    (buffer-local-value 'workbench-knot--image buffer))))
         (stop (p &optional failed)
           (when (ours p)
             (funcall finish s #'current failed)))
         (request (p)
           (when (ours p)
             (if (current)
                 (condition-case nil (process-send-string p "next\n")
                   (error (stop p t)))
               (stop p))))
         (receive (p text)
           (when (ours p)
             (condition-case nil
                 (cond
                  ((not (current)) (stop p))
                  ((> (cl-incf received (length text)) limit) (stop p t))
                  ((not (string-suffix-p "\n" text)) (push text chunks))
                  (t
                   ;; Most frames need no copy. Join fragmented replies only
                   ;; once, instead of copying each prefix on every read.
                   (let* ((started (float-time))
                          (line (if chunks (apply #'concat (nreverse (cons text chunks))) text))
                          (frame (json-parse-string line)))
                     (setq chunks nil received 0)
                     (unless (workbench-knot--live-valid-p scene frame (cl-incf number))
                       (error "Invalid KNOT geometry"))
                     (with-selected-window window (workbench-knot--live-apply s scene frame))
                     (when (ours p)
                       (if (zerop (aref frame 2))
                           (progn (unless explicit (workbench-knot--fit s)) (stop p))
                         (process-put p 'tick
                                      (run-at-time (max 0.001 (- 0.016 (- (float-time) started)))
                                                   nil #'request p)))))))
               (error (stop p t))))))
      (condition-case nil
          (progn
            (setq scene (workbench-knot--scene s ids window)
                  proc (make-process
                        :name "knot-motion" :noquery t :connection-type 'pipe
                        :coding 'utf-8-unix :command (list (car config) script)
                        :filter #'receive
                        :sentinel (lambda (p _)
                                    (when (memq (process-status p) '(exit failed signal))
                                      (stop p t)))))
            (setf (workbench-knot--simulation s) proc)
            (process-put proc 'deadline (run-at-time 16 nil #'stop proc t))
            (process-send-string proc (workbench-knot--live-request scene (cadr config)))
            (force-mode-line-update t))
        (error
         (when proc (stop proc))
         (message "KNOT motion unavailable. Check geometry limits and solver settings"))))))
