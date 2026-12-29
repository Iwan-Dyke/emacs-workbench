;;; knot-geometry.el --- Graph traversal, camera and scene projection -*- lexical-binding: t; -*-

(require 'workbench-knot-types
         (expand-file-name "knot-types" (file-name-directory (macroexp-file-name))))

(require 'seq)
(require 'cl-lib)

(declare-function workbench-knot--get "knot-data")
(declare-function workbench-knot--node "knot-data")
(declare-function workbench-knot--relation "knot-data")

(defun workbench-knot--other (edge id)
  (if (equal id (gethash "from" edge)) (gethash "to" edge) (gethash "from" edge)))

(defun workbench-knot--layer-p (s edge)
  "A drawing filter, never part of traversal, layout, evidence or writes."
  (pcase (workbench-knot--layer s)
    ('claims (equal "claim" (gethash "kind" edge)))
    ('navigation (member (gethash "kind" edge) '("link" "association")))
    (_ t)))

(defun workbench-knot--neighbours (s id)
  (delete-dups
   (delq nil (mapcar (lambda (key) (workbench-knot--other (workbench-knot--relation s key) id))
                     (gethash "edges" (workbench-knot--node s id))))))

(defun workbench-knot--visible (s)
  "Breadth first, keeping every node accessible through search and the overview."
  (if (workbench-knot--overview s) (workbench-knot--get s "order")
    (when-let* ((start (workbench-knot--anchor s)))
      (let ((seen (make-hash-table :test 'equal)) (level (list start)) (result (list start)))
        (puthash start t seen)
        (dotimes (_ (workbench-knot--depth s))
          (let (next)
            (dolist (id level)
              (dolist (other (workbench-knot--neighbours s id))
                (unless (gethash other seen)
                  (puthash other t seen)
                  (push other next)
                  (push other result))))
            (setq level (nreverse next))))
        ;; A connection chosen at the boundary still needs both endpoints.
        (when-let* ((edge (workbench-knot--relation s))
                    (other (workbench-knot--other edge (workbench-knot--selected s))))
          (unless (gethash other seen) (push other result)))
        (nreverse result)))))

(defun workbench-knot--slot (i)
  "Place slot I on a stable elliptical ring. New arrivals never move old nodes."
  (if (zerop i) (cons 0 0)
    (let* ((ring (ceiling (/ (1- (sqrt (1+ i))) 2.0)))
           (offset (- i 1 (* 4 ring (1- ring))))
           (angle (* (/ float-pi (* 4 ring)) (+ offset (if (cl-evenp ring) 0.5 0)))))
      (cons (round (* 320 ring (cos angle))) (round (* 210 ring (sin angle)))))))

(defun workbench-knot--arrival (s id neighbours)
  "Seed a connected arrival near an existing node in an open patch of the map."
  (when-let* ((neighbour (seq-find (lambda (key) (workbench-knot--point s key))
                                  (workbench-knot--neighbours s id)))
              (p (workbench-knot--point s neighbour)))
    (let ((best -1) target)
      (dotimes (i 16)
        (let* ((angle (* i (/ float-pi 8)))
               (x (+ (car p) (* 198 (cos angle))))
               (y (+ (cdr p) (* 126 (sin angle))))
               (space 100000))
          (dolist (key neighbours)
            (when-let* ((q (workbench-knot--point s key)))
              (setq space (min space (+ (expt (- x (car q)) 2)
                                        (expt (* 1.55 (- y (cdr q))) 2))))))
          (unless (and (< (* (workbench-knot--zoom s) (abs (- x (workbench-knot--x s))))
                          (- (/ (workbench-knot--width s) 2) 84))
                       (< (* (workbench-knot--zoom s) (abs (- y (workbench-knot--y s))))
                          (- (/ (workbench-knot--height s) 2) 56)))
            (setq space (* space 0.1)))
          (when (> space best) (setq target (cons x y) best space))))
      target)))

(defun workbench-knot--reconcile-focus (s)
  "Keep the selection, anchor and edge valid in S's current snapshot."
  (let* ((order (workbench-knot--get s "order"))
         (start (or (and (workbench-knot--node s) (workbench-knot--selected s))
                    (let ((degree -1) best)
                      (dolist (id order best)
                        (let ((count (length (gethash "edges" (workbench-knot--node s id)))))
                          (when (> count degree) (setq degree count best id))))))))
    (setf (workbench-knot--selected s) start)
    (unless (and (workbench-knot--anchor s) (workbench-knot--node s (workbench-knot--anchor s)))
      (setf (workbench-knot--anchor s) start))
    (unless (and start (member (workbench-knot--edge s) (gethash "edges" (workbench-knot--node s))))
      (setf (workbench-knot--edge s) nil))
    start))

(defun workbench-knot--index (s)
  "Retain only live positions and return connected arrivals for animation."
  (let* ((start (workbench-knot--reconcile-focus s))
         (nodes (workbench-knot--get s "nodes"))
         (order (workbench-knot--get s "order"))
         (positions (workbench-knot--positions s))
         (visible (workbench-knot--visible s)))
    (maphash (lambda (id _point)
               (unless (gethash id nodes) (remhash id positions)))
             positions)
    (let* ((slot (hash-table-count positions))
           (first (zerop slot))
           (local (and (not first) (<= (length visible) 64)))
           occupied arrivals)
      ;; After a deletion, COUNT may be the slot of a surviving node.
      ;; Build the lookup only on a refresh that actually adds records.
      (when (and (not first) (< slot (hash-table-count nodes)))
        (setq occupied (make-hash-table :test 'equal :size slot))
        (maphash (lambda (_id point) (puthash point t occupied)) positions))
      (dolist (id (if (eq visible order) order (append visible order)))
        (unless (gethash id positions)
          (let ((point (and local (member id visible) (workbench-knot--arrival s id visible))))
            (if point
                (unless (equal id start) (push id arrivals))
              (setq point (workbench-knot--slot slot))
              (while (and occupied (gethash point occupied))
                (setq point (workbench-knot--slot (cl-incf slot))))
              (cl-incf slot))
            (puthash id point positions))))
      (when first (workbench-knot--fit s))
      arrivals)))

(defun workbench-knot--point (s id)
  (gethash id (workbench-knot--positions s)))

(defun workbench-knot--fit (s)
  (let (left right top bottom)
    (dolist (id (workbench-knot--visible s))
      (pcase-let ((`(,x . ,y) (workbench-knot--point s id)))
        (setq left (min (or left x) x) right (max (or right x) x)
              top (min (or top y) y) bottom (max (or bottom y) y))))
    (when left
      (setf (workbench-knot--x s) (/ (+ left right) 2)
            (workbench-knot--y s) (/ (+ top bottom) 2)
            (workbench-knot--zoom s)
            (min 1.6 (/ (float (max 80 (- (workbench-knot--width s) 194))) (max 1 (- right left)))
                 (/ (float (max 80 (- (workbench-knot--height s) 150))) (max 1 (- bottom top))))))))

(defun workbench-knot--centre (s)
  (when-let* ((p (workbench-knot--point s (workbench-knot--selected s))))
    (setf (workbench-knot--x s) (car p) (workbench-knot--y s) (cdr p))))

(defun workbench-knot--camera (s)
  (list (workbench-knot--selected s) (workbench-knot--edge s) (workbench-knot--anchor s)
        (workbench-knot--depth s) (workbench-knot--overview s) (workbench-knot--x s)
        (workbench-knot--y s) (workbench-knot--zoom s) (workbench-knot--inspector s)
        (workbench-knot--layer s)))

(defun workbench-knot--restore-camera (s camera)
  "Restore CAMERA without re-indexing the graph after every history step."
  (cl-destructuring-bind (selected edge anchor depth overview x y zoom inspector layer) camera
    (setf (workbench-knot--selected s) selected (workbench-knot--edge s) edge
          (workbench-knot--anchor s) anchor (workbench-knot--depth s) depth
          (workbench-knot--overview s) overview (workbench-knot--x s) x
          (workbench-knot--y s) y (workbench-knot--zoom s) zoom
          (workbench-knot--inspector s) inspector (workbench-knot--layer s) layer))
  (workbench-knot--reconcile-focus s))

(cl-defun workbench-knot--pan (s dx dy &optional (x (workbench-knot--x s))
                                (y (workbench-knot--y s)) (zoom (workbench-knot--zoom s)))
  "Pan S by DX and DY screen pixels relative to X, Y and ZOOM at gesture start."
  (setf (workbench-knot--x s) (+ x (/ dx zoom))
        (workbench-knot--y s) (+ y (/ dy zoom))))

(defun workbench-knot--resize-camera (s width height &optional dragging)
  "Update S for WIDTH and HEIGHT, holding the top left fixed while DRAGGING."
  (when dragging
    (workbench-knot--pan s (- (/ width 2) (/ (workbench-knot--width s) 2))
                           (- (/ height 2) (/ (workbench-knot--height s) 2))))
  (setf (workbench-knot--width s) width (workbench-knot--height s) height))

(defun workbench-knot--scale-camera (s scale &optional xy)
  "Zoom S to SCALE around pixel XY, defaulting to the viewport centre."
  (let ((after (min 5.0 (max 0.001 scale))))
    (when xy
      (let ((delta (- (/ 1.0 (workbench-knot--zoom s)) (/ 1.0 after))))
        (cl-incf (workbench-knot--x s) (* delta (- (car xy) (/ (workbench-knot--width s) 2))))
        (cl-incf (workbench-knot--y s) (* delta (- (cdr xy) (/ (workbench-knot--height s) 2))))))
    (setf (workbench-knot--zoom s) after)))

(defun workbench-knot--screen (s id &optional units)
  "Project ID with the same world units per pixel used by moving geometry."
  (let ((p (workbench-knot--point s id)) (scale (or units (/ 1.0 (workbench-knot--zoom s)))))
    (cons (+ (/ (workbench-knot--width s) 2) (round (- (car p) (workbench-knot--x s)) scale))
          (+ (/ (workbench-knot--height s) 2) (round (- (cdr p) (workbench-knot--y s)) scale)))))

(defun workbench-knot--project-nodes (s ids dense small)
  "Return projected points, marker order and reserved boxes for IDS in S.
In a DENSE graph reserve label space only for landmarks and the selected
node. SMALL selects the zoomed-out marker radius."
  (let ((points (make-hash-table :test 'equal))
        (important (make-hash-table :test 'equal))
        (selected (workbench-knot--selected s))
        (units (/ 1.0 (workbench-knot--zoom s)))
        dots occupied)
    (when dense
      (dolist (id (workbench-knot--get s "guides")) (puthash id t important)))
    (dolist (id ids)
      (let ((p (workbench-knot--screen s id units)))
        (when (and (< -100 (car p) (+ 100 (workbench-knot--width s)))
                   (< -56 (cdr p) (+ 56 (workbench-knot--height s))))
          (puthash id p points)
          (when (or (not dense) (equal selected id) (gethash id important))
            (let ((r (if (and small (not (equal id selected))) 4 16)))
              (push (vector (- (car p) r) (- (cdr p) r) (+ (car p) r) (+ (cdr p) r)) occupied)))
          (push id dots))))
    (list points dots occupied)))

(defun workbench-knot--project-edges (s dots points)
  "Group visible relationships in S by node pair and order them for drawing.
Use DOTS and POINTS from the same projection. Keep a bounded edge budget."
  (let ((selected (workbench-knot--selected s))
        (selected-edge (workbench-knot--edge s))
        (pairs (make-hash-table :test 'equal))
        (seen (make-hash-table :test 'equal))
        (budget 650) paths)
    ;; Draw selected relationships last, and reserve their budget first.
    (dolist (id (cons selected dots))
      (when (and (gethash id points) (> budget 0))
        (dolist (key (gethash "edges" (workbench-knot--node s id)))
          (when (and (or (> budget 0) (equal key selected-edge)) (not (gethash key seen)))
            (puthash key t seen)
            (let* ((edge (workbench-knot--relation s key))
                   (a (gethash "from" edge)) (b (gethash "to" edge)))
              (when (and (gethash a points) (gethash b points) (workbench-knot--layer-p s edge))
                (cl-decf budget)
                (let ((pair (if (string< a b) (cons a b) (cons b a))))
                  (push key (gethash pair pairs))
                  (push (cons pair key) paths))))))))
    (cons pairs (if selected-edge
                    (append (seq-remove (lambda (p) (equal selected-edge (cdr p))) paths)
                            (seq-filter (lambda (p) (equal selected-edge (cdr p))) paths))
                  paths))))

(provide 'workbench-knot-geometry)
;;; knot-geometry.el ends here
