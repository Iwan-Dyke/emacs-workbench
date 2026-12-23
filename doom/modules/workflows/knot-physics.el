;;; knot-physics.el --- Bounded spring layout for a live neighbourhood -*- lexical-binding: t; -*-

(defvar workbench-knot-motion-enabled t
  "Animate small Canvas neighbourhoods on entry and expansion.
Set nil for reduced motion. No timer is needed for a settled graph.")

(defun workbench-knot--relax (positions links velocities fixed)
  "One damped spring step in graph coordinates. Return maximum displacement.
POSITIONS and VELOCITIES are vectors of mutable pairs. LINKS is an adjacency
matrix. Indices 0..FIXED are pinned. Leave more space for horizontal labels."
  (let ((n (length positions)) (peak 0.0))
    (dotimes (i n)
      (let* ((p (aref positions i)) (v (aref velocities i)))
        (when (> i fixed)
          (dotimes (j i)
            (let* ((q (aref positions j)) (u (aref velocities j))
                   (dx (/ (- (car p) (car q)) 1.55))
                   (dy (- (cdr p) (cdr q)))
                   (r (max 3.0 (sqrt (+ (* dx dx) (* dy dy)))))
                   (force (- (+ (/ 92000.0 (* r r)) (* 0.11 (max 0 (- 158 r))))
                             (if (aref (aref links i) j) (* 0.042 (- r 151)) 0)))
                   (fx (/ (* 1.55 force dx) r)) (fy (/ (* force dy) r)))
              (cl-incf (car v) fx) (cl-incf (cdr v) fy)
              (cl-decf (car u) fx) (cl-decf (cdr u) fy))))))
    (dotimes (i n)
      (when (> i fixed)
        (let ((p (aref positions i)) (v (aref velocities i)) (anchor (aref positions 0)))
          (setcar v (max -10.0 (min 10.0 (* 0.74 (- (car v) (* 0.017 (- (car p) (car anchor))))))))
          (setcdr v (max -8.0 (min 8.0 (* 0.74 (- (cdr v) (* 0.017 (- (cdr p) (cdr anchor))))))))
          (cl-incf (car p) (car v)) (cl-incf (cdr p) (cdr v))
          (setq peak (max peak (abs (car v)) (abs (cdr v)))))))
    peak))

;; Like the Canvas line loop, this runs many times during interactive movement.
(unless (byte-code-function-p (symbol-function 'workbench-knot--relax))
  (byte-compile 'workbench-knot--relax))

(load (expand-file-name "knot-live" workbench-knot--directory) nil t)

(defun workbench-knot--freeze (s)
  (when-let* ((job (workbench-knot--simulation s)))
    (setf (workbench-knot--simulation s) nil)
    (force-mode-line-update t)
    (if (timerp job) (cancel-timer job)
      (dolist (key '(tick deadline))
        (when-let* ((timer (process-get job key))) (cancel-timer timer)))
      (set-process-filter job t)
      (set-process-sentinel job #'ignore)
      (when (process-live-p job) (delete-process job)))))

(defun workbench-knot--animate (s &optional explicit arrivals)
  "Schedule one frame at a time. Only visible graphical buffers are repainted."
  (workbench-knot--freeze s)
  (when (and workbench-knot-motion-enabled (not (workbench-knot--paused s))
             (workbench-knot--selected s))
    (let* ((selected (workbench-knot--selected s))
           (visible (remove selected (workbench-knot--visible s)))
           (ids (cons selected (if arrivals
                                   (append (seq-difference visible arrivals #'equal) arrivals)
                                 visible)))
           (n (length ids)) (remaining 55)
           (fixed (if arrivals (- n (length arrivals) 1) 0))
           (window (or (and (memq (window-buffer) (workbench-knot--views s))
                            (buffer-local-value 'workbench-knot--image (window-buffer))
                            (selected-window))
                       (seq-some (lambda (b)
                                   (and (buffer-live-p b) (buffer-local-value 'workbench-knot--image b)
                                        (get-buffer-window b t))) (workbench-knot--views s)))))
      (cond
       ((and window (<= 65 n 4096) (not arrivals)
             (assoc workbench/profile workbench-knot-live-profiles))
        (if-let* ((config (workbench-knot--live-config s)))
            (workbench-knot--live-start s ids window config explicit)
          (when explicit (message "Check Node and KNOT solver paths for this profile"))))
       ((or (not window) (> n 64) (< n 2))
        (when explicit
          (message "%s" (cond ((> n 4096) "Focus on a group with at most 4096 nodes")
                              ((> n 64) "Configure workbench-knot-live-profiles for maps over 64 nodes")
                              (t "Motion needs a visible Canvas with at least two nodes")))))
       (t
        (let ((positions (vconcat (mapcar (lambda (id) (workbench-knot--point s id)) ids)))
              (velocities (vconcat (mapcar (lambda (_) (cons 0.0 0.0)) ids)))
              (links (vconcat (mapcar (lambda (id)
                                        (let ((others (workbench-knot--neighbours s id)))
                                          (vconcat (mapcar (lambda (k) (member k others)) ids))))
                                      ids))))
          (when explicit (setcar (aref velocities 1) 14.0))
          (cl-labels
              ((tick ()
                 (setf (workbench-knot--simulation s) nil)
                 (when (and (workbench-knot--active-p s) (window-live-p window)
                            (eq (buffer-local-value 'workbench-knot--owner (window-buffer window)) s)
                            (eq (buffer-local-value 'workbench-knot--role (window-buffer window)) 'graph)
                            (buffer-local-value 'workbench-knot--image (window-buffer window))
                            (equal selected (workbench-knot--selected s)))
                   (let ((speed (workbench-knot--relax positions links velocities fixed)))
                     (with-selected-window window
                       (let ((image workbench-knot--image))
                         (setf (workbench-knot--width s) (plist-get (cdr image) :data-width)
                               (workbench-knot--height s) (plist-get (cdr image) :data-height))
                         (workbench-knot--paint
                          s (workbench-canvas-make-surface
                             (workbench-knot--width s) (workbench-knot--height s) nil
                             (plist-get (cdr image) :data)))
                         (canvas-refresh image t)))
                     (if (and (> (cl-decf remaining) 0) (> speed 0.16))
                         (setf (workbench-knot--simulation s) (run-at-time 0.035 nil #'tick))
                       (unless (or explicit arrivals) (workbench-knot--fit s))
                       (workbench-knot--redraw s))))))
            (setf (workbench-knot--simulation s) (run-at-time 0.04 nil #'tick))
            (force-mode-line-update t))))))))

(defun workbench-knot-physics ()
  (interactive)
  (let ((s workbench-knot--current))
    (if (workbench-knot--simulation s)
        (let ((large (processp (workbench-knot--simulation s))))
          (workbench-knot--freeze s)
          (setf (workbench-knot--paused s) t)
          (when large (workbench-knot--redraw s))
          (message "Motion paused"))
      (setf (workbench-knot--paused s) nil)
      (if workbench-knot-motion-enabled (workbench-knot--animate s t)
        (message "Motion disabled by workbench-knot-motion-enabled")))))

(defun workbench-knot-nudge ()
  "Move the selection on the map. Only disposable coordinates are changed."
  (interactive)
  (let* ((s workbench-knot--owner)
         (pos (and s (workbench-knot--point s (workbench-knot--selected s)))))
    (unless (and pos workbench-knot--image) (user-error "Select a Canvas node first"))
    (workbench-knot--freeze s)
    (let ((step (/ 36.0 (workbench-knot--zoom s))))
      (pcase last-command-event
        ('left (cl-decf (car pos) step)) ('right (cl-incf (car pos) step))
        ('up (cl-decf (cdr pos) step)) ('down (cl-incf (cdr pos) step))))
    (workbench-knot--redraw s)
    (workbench-knot--animate s t)))
