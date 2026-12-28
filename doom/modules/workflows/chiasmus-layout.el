;;; chiasmus-layout.el --- Stable code map geometry, in logical pixels -*- lexical-binding: t; -*-

(require 'workbench-chiasmus-model
         (expand-file-name "chiasmus-model" (file-name-directory (macroexp-file-name))))
(require 'workbench-chiasmus-flow
         (expand-file-name "chiasmus-flow" (file-name-directory (macroexp-file-name))))

;; A layout belongs to one immutable snapshot. A camera is cheap to replace.
;; Boxes are (left top width height) in map coordinates. A group surrounds
;; the files in one folder. No overlapping nodes, even for cycles or isolates.
(cl-defstruct workbench-graph-layout width height boxes groups context)

(defun workbench-graph-neighbour (layout items origin direction)
  "Find the nearest card in DIRECTION from ORIGIN, even outside the camera.
Prefer staying in the same lane.  Break ties in the stable order of ITEMS,
so zoom, panning and switching to the terminal never change the next step."
  (let* ((boxes (workbench-graph-layout-boxes layout))
         (horizontal (memq direction '(left right)))
         (sign (if (memq direction '(left up)) -1 1))
         (from (gethash origin boxes))
         best score)
    ;; Within a level all cards have the same size.  Use their full layout
    ;; coordinates, before screen clipping and terminal-cell rounding.
    (when from
      (dolist (item items)
        (when-let* ((box (gethash item boxes)))
          (let* ((dx (- (car box) (car from))) (dy (- (cadr box) (cadr from)))
                 (along (* sign (if horizontal dx dy)))
                 (across (if horizontal dy dx))
                 (cost (+ (* along along) (* 4 across across))))
            (when (and (> along 0) (or (not score) (< cost score)))
              (setq best item score cost))))))
    best))

(defun workbench-graph-node-name (item width &optional measure)
  "Fit ITEM to WIDTH in terminal cells or using a pixel MEASURE function.
Use the most specific folder components that fit. Keep both ends of long
file names, so siblings like library-tree and library-view stay distinct."
  (let* ((measure (or measure #'string-width))
         (name (if (and (eq (plist-get item :kind) 'folder)
                        (not (equal (plist-get item :file) "./")))
                   (directory-file-name (plist-get item :file))
                 (workbench-graph-label item))))
    (while (and (> (funcall measure name) width) (string-match "/" name))
      (setq name (substring name (match-end 0))))
    (workbench-graph-fit-label name width measure)))

(defun workbench-graph--flow-order (graph folder)
  "Put callers towards the left, libraries towards the right.
This is a placement hint, never a claim that there are no back edges."
  (let ((in (length (gethash folder (workbench-graph-incoming graph))))
        (out (length (gethash folder (workbench-graph-outgoing graph)))))
    (/ (float (- in out)) (max 1 (+ in out)))))

(defun workbench-graph-folder-layout (graph)
  "Arrange all folders, including those with no cross-folder links."
  (let ((boxes (make-hash-table :test 'eq)) connected isolated)
    (dolist (folder (workbench-graph-folders graph))
      (if (or (gethash folder (workbench-graph-incoming graph))
              (gethash folder (workbench-graph-outgoing graph)))
          (push folder connected)
        (push folder isolated)))
    (setq connected (sort (nreverse connected) :key
                          (lambda (folder) (workbench-graph--flow-order graph folder))))
    (let* ((n (length connected))
           (columns (max 1 (ceiling (sqrt (* .86 (max n (length isolated)))))))
           (rows (ceiling n columns))
           (height (* rows 157))
           (width (* columns 304)))
      (dotimes (col columns)
        (let ((size (+ (/ n columns) (if (< col (% n columns)) 1 0))))
          (dotimes (row size)
            (puthash (pop connected)
                     ;; Align even short columns so long wires stay in the gutters.
                     (list (+ 39 (* col 304)) (+ 38 (* row 157)) 226 81)
                     boxes))))
      (cl-loop for folder in (reverse isolated) for i from 0
               do (puthash folder (list (+ 39 (* (% i columns) 304))
                                        (+ height 22 (* 114 (/ i columns))) 226 81) boxes))
      (make-workbench-graph-layout :boxes boxes :width width
                                   :height (+ height (* 114 (ceiling (length isolated) columns)))))))

(defun workbench-graph--region (graph folder)
  "Return a folder's space in file cells, including a title row."
  (let* ((n (length (workbench-graph-members graph folder)))
         (cols (ceiling (sqrt (* .49 n)))))
    (list folder cols (1+ (ceiling n cols)))))

(defun workbench-graph--place (heights width height)
  "Pack a rectangle at the lowest available skyline position in HEIGHTS."
  (let (left top)
    (dotimes (x (1+ (- (length heights) width)))
      (let ((y (cl-loop for i from x below (+ x width) maximize (aref heights i))))
        (when (or (null top) (< y top)) (setq top y left x))))
    (dotimes (offset width) (aset heights (+ left offset) (+ top height)))
    (cons left top)))

(defun workbench-graph-file-layout (graph)
  "Keep every file on one plane, in compact, labelled folder regions.
Placing big groups first lets small folders fill the remaining gaps."
  (let* ((boxes (make-hash-table :test 'eq))
         (regions (sort (mapcar (lambda (f) (workbench-graph--region graph f))
                                (workbench-graph-folders graph))
                        :key (lambda (r) (- (* (cadr r) (caddr r))))))
         (area (cl-loop for (_ w h) in regions sum (* w h)))
         (columns (max (ceiling (sqrt (* .55 area))) (apply #'max (mapcar #'cadr regions))))
         (heights (make-vector columns 0))
         groups)
    (pcase-dolist (`(,folder ,cols ,rows) regions)
      (let* ((position (workbench-graph--place heights cols rows))
             (left (* 260 (car position))) (top (* 78 (cdr position))))
        (push (list folder (+ left 9) (+ top 9) (- (* 260 cols) 18) (- (* 78 rows) 18)) groups)
        (cl-loop for file in (workbench-graph-members graph folder) for i from 0
                 do (puthash file (list (+ left 28 (* 260 (% i cols)))
                                        (+ top 78 (* 78 (/ i cols))) 204 44) boxes))))
    (make-workbench-graph-layout :width (* 260 (min columns (cl-count-if #'cl-plusp heights)))
                                 :height (* 78 (seq-max heights)) :boxes boxes
                                 :groups (nreverse groups))))

(defun workbench-graph--finish-order (items out)
  "Return reverse DFS finish order, without recursing on the Lisp stack."
  (let ((seen (make-hash-table :test 'eq)) order)
    (dolist (start items order)
      (unless (gethash start seen)
        (let ((stack (list (cons start (gethash start out)))))
          (puthash start t seen)
          (while stack
            (let ((child (pop (cdar stack))))
              (if (not child)
                  (push (car (pop stack)) order)
                (unless (gethash child seen)
                  (puthash child t seen)
                  (push (cons child (gethash child out)) stack))))))))))

(defun workbench-graph--definition-depths (items out in)
  "Layer callers before callees, placing mutually recursive peers together.
The second pass of Kosaraju's algorithm visits components in dependency
order. Each component goes one column beyond its deepest incoming caller."
  (let ((depths (make-hash-table :test 'eq)))
    (dolist (start (workbench-graph--finish-order items out) depths)
      (unless (gethash start depths)
        (let ((stack (list start)) (depth 0) members)
          (puthash start 'pending depths)
          (while stack
            (let ((node (pop stack)))
              (push node members)
              (dolist (parent (gethash node in))
                (let ((rank (gethash parent depths)))
                  (cond ((numberp rank) (setq depth (max depth (1+ rank))))
                        ((not rank)
                         (puthash parent 'pending depths)
                         (push parent stack)))))))
          (dolist (item members) (puthash item depth depths)))))))

(defun workbench-graph-definition-layout (graph items)
  "Place every definition of one file once, including disconnected ones.
Use the unfiltered snapshot so changing evidence keeps the same geography."
  (let* ((base (or (workbench-graph-unfiltered graph) graph))
         (links (workbench-graph-outgoing base))
         (boxes (make-hash-table :test 'eq)) (out (make-hash-table :test 'eq))
         (in (make-hash-table :test 'eq)) (layers (make-hash-table :test 'eql))
         (rows 0) (columns 0) isolated)
    (dolist (from items)
      (dolist (link (workbench-graph-local-links from (gethash from links)))
        (push (car link) (gethash from out))
        (push from (gethash (car link) in))))
    (let ((depths (workbench-graph--definition-depths items out in)))
      (dolist (node (reverse items))
        (if (or (gethash node out) (gethash node in))
            (let ((depth (gethash node depths)))
              (push node (gethash depth layers))
              (setq columns (max columns (1+ depth))))
          (push node isolated))))
    (maphash (lambda (_ items) (setq rows (max rows (length items)))) layers)
    (setq columns (max columns 1 (min 5 (ceiling (sqrt (length isolated))))))
    (cl-labels ((place (item col row)
                  (puthash item (list (+ 39 (* 304 col)) (+ 28 (* 132 row)) 226 76) boxes)))
      (maphash
       (lambda (col nodes)
         (cl-loop for item in nodes for row from (/ (- rows (length nodes)) 2)
                  do (place item col row)))
       layers)
      (cl-loop for item in isolated for i from 0
               do (place item (% i columns) (+ rows (/ i columns)))))
    (make-workbench-graph-layout :boxes boxes :width (* 304 columns)
                                 :height (* 132 (max 1 (+ rows (ceiling (length isolated) columns)))))))

(defun workbench-graph-path-layout (page)
  "Place a path in reading order so that one wide fan-out cannot shrink it."
  (let* ((path (plist-get page :route)) (columns (workbench-flow-columns page))
         (boxes (make-hash-table :test 'eq)))
    (cl-loop for card in path for i from 0
             do (puthash card (list (+ 39 (* 304 (% i columns)))
                                    (+ 17 (* 144 (/ i columns))) 226 110) boxes))
    (make-workbench-graph-layout :boxes boxes :width (* 304 columns)
                                 :height (* 144 (ceiling (length path) columns)))))

(defun workbench-graph-flow-layout (page)
  "Lay out the two open call trees of PAGE around the same starting card.
Each leaf gets one row.  Centre parents between their outer children.
Lay out the two sides independently so a large fan-out on one side
does not stretch an unrelated path on the other."
  (let* ((boxes (make-hash-table :test 'eq)) (rows (make-hash-table :test 'eq))
         (root (plist-get page :root)) (cards (cdr (plist-get page :items)))
         (centres nil) (counts nil) (west 0) (east 0) (top 0) (bottom 0))
    (cl-labels ((mid (kids)
                  (/ (+ (gethash (car kids) rows) (gethash (car (last kids)) rows)) 2.0)))
      (dolist (card cards)
        (unless (workbench-flow-children page card)
          (let ((side (plist-get card :side)))
            (puthash card (alist-get side counts 0) rows)
            (cl-incf (alist-get side counts 0)))))
      (dolist (card (reverse cards))
        (when-let* ((kids (workbench-flow-children page card)))
          (puthash card (mid kids) rows)))
      (dolist (side '(:left :right))
        (when-let* ((kids (seq-filter (lambda (c) (eq side (plist-get c :side)))
                                     (workbench-flow-children page root))))
          (let ((centre (mid kids)))
            (push (cons side centre) centres)
            (setq top (max top centre) bottom (max bottom (- (alist-get side counts) 1 centre)))))))
    (dolist (card cards)
      (setq west (min west (plist-get card :depth)) east (max east (plist-get card :depth))))
    (dolist (card (plist-get page :items))
      (let ((row (- (gethash card rows 0) (alist-get (plist-get card :side) centres 0))))
        (puthash card (list (+ 39 (* 304 (- (plist-get card :depth) west)))
                            (+ 14 (* 106 (+ top row))) 226 78) boxes)))
    (make-workbench-graph-layout :boxes boxes :width (* 304 (1+ (- east west)))
                                 :height (* 106 (+ top bottom 1)))))

(defun workbench-graph-centre (layout node &optional zoom)
  "Make a camera centred on NODE. The third coordinate is magnification."
  (pcase-let ((`(,x ,y ,w ,h) (gethash node (workbench-graph-layout-boxes layout))))
    (vector (+ x (/ w 2.0)) (+ y (/ h 2.0)) (or zoom 1.0))))

(defun workbench-graph-frame-node (layout node width height zoom)
  "Reveal NODE with the most useful surrounding space at the map edges."
  (let ((camera (workbench-graph-centre layout node zoom)))
    (cl-loop for i from 0 for extent in (list (workbench-graph-layout-width layout)
                                              (workbench-graph-layout-height layout))
             for size in (list width height)
             for radius = (/ (min extent (/ size zoom)) 2.0)
             do (aset camera i (max radius (min (aref camera i) (- extent radius)))))
    camera))

(defun workbench-graph-frame-link (layout from to width height camera)
  "Fit FROM and TO together without moving an already visible pair."
  (pcase-let* ((boxes (workbench-graph-layout-boxes layout))
               (`(,x ,y ,w ,h) (gethash from boxes))
               (`(,u ,v . ,_) (gethash to boxes))
               (`[,cx ,cy ,z] camera)
               (mx (/ (+ x u w) 2.0)) (my (/ (+ y v h) 2.0))
               (dx (+ (abs (- x u)) w)) (dy (+ (abs (- y v)) h)))
    (if (and (<= (* z (+ dx (* 2 (abs (- cx mx))))) width)
             (<= (* z (+ dy (* 2 (abs (- cy my))))) height))
        camera
      (vector mx my (min z (/ (float width) (+ dx 78)) (/ (float height) (+ dy 76)))))))

(defun workbench-graph-route (a b &optional kind)
  "Route A to B through the gaps between columns and rows.
Use parallel lanes for evidence KIND and separate ports for each direction."
  (pcase-let* ((`(,x ,y ,w ,h) a) (`(,u ,v ,_ ,_) b)
               (pitch (if (= w 226) 304 260))
               (right (if (= x u) (< y v) (< x u)))
               (dir (if right 1 -1))
               (shift (pcase kind ('possible -4) ('observed 4) (_ 0)))
               (port (+ shift (* dir (if (= w 226) 9 6))))
               (start (if right (+ x w) x))
               (end (if (= x u) start (if right u (+ u w))))
               (sy (+ y (/ h 2.0) port)) (ey (+ v (/ h 2.0) port))
               (gap (/ (- pitch w) 2.0))
               (lane (+ start (* dir gap) (if right -5 5) shift)))
    (append (list (cons start sy))
            (if (<= (abs (- u x)) pitch)
                (list (cons lane sy) (cons lane ey))
              (let ((lane2 (+ (- end (* dir gap) (if right 5 -5)) shift))
                    (row (+ (if (> v y) (+ y h 1) y) (* (if (> v y) 1 -1)
                                                        (if (= w 226) 31 15))
                            (* dir 4) shift)))
                (list (cons lane sy) (cons lane row) (cons lane2 row) (cons lane2 ey))))
            (list (cons end ey)))))

(defun workbench-graph-camera (layout width height camera)
  "Fit LAYOUT when CAMERA is nil. Bound a manual view to the map."
  (let* ((w (workbench-graph-layout-width layout)) (h (workbench-graph-layout-height layout))
         (fit (min 1.0 (/ (float width) w) (/ (float height) h))))
    (if (not camera) (vector (/ w 2.0) (/ h 2.0) fit)
      (vector (min w (max 0 (aref camera 0)))
              (min h (max 0 (aref camera 1)))
              (max (min fit .25) (min 2.75 (aref camera 2)))))))

(defun workbench-graph--union (ranges)
  "Merge overlapping ranges on one grid line. Leave disjoint paths separate."
  (let (spans)
    (dolist (range (sort ranges :key #'car))
      (if (and spans (<= (car range) (cdar spans)))
          (setcdr (car spans) (max (cdr range) (cdar spans)))
        (push (cons (car range) (cdr range)) spans)))
    (nreverse spans)))

(defun workbench-graph-context (layout outgoing &optional graph kind)
  "Cache the union of background strokes and arrowheads in map coordinates.
Keep one union per KIND. A new projection of GRAPH replaces OUTGOING,
invalidating just the strokes while retaining the layout and camera."
  (unless (eq outgoing (car (workbench-graph-layout-context layout)))
    (setf (workbench-graph-layout-context layout) (list outgoing)))
  (or (alist-get kind (cdr (workbench-graph-layout-context layout)))
      (let ((boxes (workbench-graph-layout-boxes layout))
            (lines (make-hash-table :test 'equal))
            (tips (make-hash-table :test 'equal)) strokes)
        (maphash
         (lambda (item a)
           (pcase-dolist (`(,peer . ,_) (gethash item outgoing))
             (when (and (gethash peer boxes)
                        (or (not graph) (alist-get kind (workbench-graph-between graph item peer))))
               (let ((points (workbench-graph-route a (gethash peer boxes) kind)))
                 (cl-loop for ((x . y) (u . v) . tail) on points while u do
                          (if (= y v)
                              (push (cons (min x u) (max x u)) (gethash (cons 'row y) lines))
                            (push (cons (min y v) (max y v)) (gethash (cons 'column x) lines)))
                          (unless tail (puthash (list u v (if (< x u) -1 1)) t tips)))))))
         boxes)
        (maphash
         (lambda (axis ranges)
           (pcase-dolist (`(,lo . ,hi) (workbench-graph--union ranges))
             (push (if (eq (car axis) 'row) (list lo (cdr axis) (- hi lo) 0)
                     (list (cdr axis) lo 0 (- hi lo))) strokes)))
         lines)
        (setf (alist-get kind (cdr (workbench-graph-layout-context layout)))
              (cons strokes (hash-table-keys tips))))))

(defun workbench-graph-pan (camera dx dy)
  "Shift the camera by DX,DY display pixels, independently of zoom."
  (let ((z (aref camera 2)))
    (vector (+ (aref camera 0) (/ dx z)) (+ (aref camera 1) (/ dy z)) z)))

(defun workbench-graph-zoom (layout camera width height factor x y)
  "Zoom about pointer X,Y inside the map, accounting for both zoom limits."
  (let* ((next (copy-sequence camera))
         (old (aref camera 2)))
    (aset next 2 (* old factor))
    (setq next (workbench-graph-camera layout width height next))
    (let ((delta (- (/ 1.0 old) (/ 1.0 (aref next 2)))))
      (cl-incf (aref next 0) (* delta (- x (/ width 2.0))))
      (cl-incf (aref next 1) (* delta (- y (/ height 2.0))))
      (workbench-graph-camera layout width height next))))

(provide 'workbench-chiasmus-layout)
;;; chiasmus-layout.el ends here
