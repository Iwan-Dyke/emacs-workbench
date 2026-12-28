;;; chiasmus-flow.el --- Expand directed paths in a single saved graph -*- lexical-binding: t; -*-

(require 'workbench-chiasmus-model
         (expand-file-name "chiasmus-model" (file-name-directory (macroexp-file-name))))

;; A card is one occurrence of a definition along a path. Two different
;; branches may call the same function. Only an ancestor is a cycle.
;; Parent pointers point inwards. Keep children in a separate eq table so
;; a hit region can identify a card without retaining its whole subtree.
(defun workbench-flow--links (graph item side)
  (if (eq side :left) (workbench-graph-callers graph item)
    (gethash item (workbench-graph-outgoing graph))))

(defun workbench-flow--chain (card)
  (let (path)
    (while card
      (push card path)
      (setq card (plist-get card :parent)))
    path))

(defun workbench-flow--grow (graph branches card)
  "Open CARD once in the private BRANCHES copy, never walking past a loop."
  (unless (or (plist-get card :cycle) (gethash card branches))
    (let ((node (plist-get card :item)) (side (plist-get card :side))
          (ancestors (workbench-flow--chain card)) children)
      (dolist (direction (if side (list side) '(:left :right)))
        (dolist (edge (workbench-flow--links graph node direction))
          (let* ((next (car edge)) (left (eq direction :left))
                 (fact (cadar (if left (workbench-graph-between graph next node)
                                (workbench-graph-between graph node next)))))
            (push (list :item next :parent card :side direction :fact fact
                        :depth (+ (plist-get card :depth) (if left -1 1))
                        :cycle (cl-find next ancestors :key (lambda (c) (plist-get c :item))))
                  children))))
      (when children (puthash card (nreverse children) branches)))))

(defun workbench-flow-children (page card)
  (gethash card (plist-get page :branches)))

(defun workbench-flow-count (page card)
  "How many calls can be unfolded here in the current projection?"
  (let ((item (plist-get card :item)) (side (plist-get card :side))
        (graph (plist-get page :graph)))
    (cond ((plist-get card :cycle) 0)
          ((not side) (+ (length (workbench-graph-callers graph item))
                         (length (gethash item (workbench-graph-outgoing graph)))))
          (t (length (workbench-flow--links graph item side))))))

(defun workbench-flow-select (page card)
  "Highlight CARD and keep the route on the opposite side of the start."
  (let* ((next (copy-sequence page)) (item (plist-get card :item))
         (side (plist-get card :side)) (root (plist-get page :root))
         (left (if (eq side :left) card (plist-get page :from)))
         (right (if (eq side :right) card (plist-get page :to))))
    (unless (memq left (plist-get page :items)) (setq left root))
    (unless (memq right (plist-get page :items)) (setq right root))
    (setf (plist-get next :choice) item (plist-get next :target) item
          (plist-get next :index) (cl-position card (plist-get page :items))
          (plist-get next :focus) (workbench-graph-focus (plist-get page :graph) item)
          (plist-get next :column) card
          (plist-get next :from) left (plist-get next :to) right
          (plist-get next :route) (nconc (nreverse (workbench-flow--chain left))
                                        (cdr (workbench-flow--chain right))))
    next))

(defun workbench-flow--build (page branches card)
  "Index only opened branches, iteratively even for very deep call paths."
  (let ((next (copy-sequence page)) (stack (list (plist-get page :root))) items)
    (while stack
      (let ((step (pop stack)))
        (push step items)
        (setq stack (append (gethash step branches) stack))))
    (setf (plist-get next :items) (nreverse items) (plist-get next :branches) branches)
    (workbench-flow-select next card)))

(defun workbench-flow-toggle (page)
  "Fold or unfold the selected occurrence, or follow its cycle reference."
  (let* ((card (plist-get page :column)) (cycle (plist-get card :cycle))
         (branches (copy-hash-table (plist-get page :branches))))
    (if cycle (workbench-flow-select page cycle)
      (if (gethash card branches)
          (let ((stack (list card)))
            (while stack
              (let ((current (pop stack)))
                (setq stack (append (gethash current branches) stack))
                (remhash current branches))))
        (workbench-flow--grow (plist-get page :graph) branches card))
      (workbench-flow--build page branches card))))

(defun workbench-flow-start (page)
  "Pin PAGE's focus and unfold the selected neighbour, if any."
  (let* ((graph (plist-get page :graph)) (item (plist-get page :target))
         (root (list :item item :depth 0)) (branches (make-hash-table :test 'eq)))
    (unless (plist-get item :line) (user-error "Choose a function first"))
    (workbench-flow--grow graph branches root)
    (let ((card (seq-find (lambda (c) (and (eq (plist-get c :item) (plist-get page :choice))
                                           (eq (plist-get c :side) (plist-get page :column))))
                          (gethash root branches))))
      (when card (workbench-flow--grow graph branches card))
      (workbench-flow--build (list :graph graph :level 'flow :root root :return page)
                             branches (or card root)))))

(defun workbench-flow-move (page direction)
  "Move horizontally along calls or vertically within a depth column."
  (let* ((card (plist-get page :column)) (depth (plist-get card :depth))
         (side (pcase direction ('left :left) ('right :right))) next)
    (cond
     ((and side (/= depth 0) (not (eq side (plist-get card :side))))
      (setq next (plist-get card :parent)))
     (side (setq next (cl-find side (workbench-flow-children page card)
                               :key (lambda (c) (plist-get c :side)))))
     (t
      (let ((items (plist-get page :items)) prior)
        (while (and items (not next))
          (let ((row (pop items)))
            (when (= depth (plist-get row :depth))
              (when (and (eq direction 'up) (eq row card))
                (setq next prior items nil))
              (when (and (eq direction 'down) (eq prior card)) (setq next row))
              (setq prior row)))))))
    (if next (workbench-flow-select page next) page)))

(defun workbench-flow-paths (page)
  "Offer one shortest path per direction and reachable definition.
A single breadth-first search per side shares the tails of its paths.
Never change direction at a common caller or a shared dependency."
  (let ((graph (plist-get page :graph)) (start (plist-get (plist-get page :root) :item)) choices)
    (dolist (side '(:left :right))
      (let ((seen (make-hash-table :test 'eq)) (front (list (list start))) (hops 0))
        (puthash start t seen)
        (while front
          (let (next)
            (cl-incf hops)
            (dolist (path front)
              (dolist (link (workbench-flow--links graph (car path) side))
                (let ((item (car link)))
                  (unless (gethash item seen)
                    (puthash item t seen)
                    (push (cons item path) next)
                    (push (cons (format "%s  ·  %s   %s %d" (plist-get item :name)
                                        (workbench-graph-at item t)
                                        (if (eq side :left) "Upstream" "Downstream") hops)
                                (cons side (car next))) choices)))))
            (setq front (nreverse next))))))
    (nreverse choices)))

(defun workbench-flow-reveal (page path)
  "Expose PATH in one update, keeping all other branches in PAGE intact."
  (let ((side (car path)) (steps (reverse (cdr path))) (card (plist-get page :root))
        (branches (copy-hash-table (plist-get page :branches))))
    (unless (eq (pop steps) (plist-get card :item)) (user-error "Start changed"))
    (dolist (item steps)
      (workbench-flow--grow (plist-get page :graph) branches card)
      (setq card (or (seq-find (lambda (c) (and (eq (plist-get c :item) item)
                                                (eq (plist-get c :side) side)))
                               (gethash card branches))
                     (user-error "Path unavailable in this view"))))
    (workbench-flow--build page branches card)))

(defun workbench-flow--locate (graph item)
  "Resolve ITEM in GRAPH only by file and unambiguous definition identity."
  (let ((id (plist-get item :id)) (nodes (workbench-graph-nodes graph)))
    (if (and id (< id (length nodes)) (eq item (aref nodes id))) item
      (let* ((file (and item (workbench-graph-find graph (plist-get item :file))))
             (named (seq-filter (lambda (n) (and (equal (plist-get n :name) (plist-get item :name))
                                                  (eq (plist-get n :kind) (plist-get item :kind))))
                                (workbench-graph-members graph file))))
        (if (cdr named)
            (cl-find (plist-get item :line) named :key (lambda (n) (plist-get n :line)))
          (car named))))))

(defun workbench-flow-rebind (page graph)
  "Replay connected branches of PAGE in GRAPH, or nil if the start vanished.
Filtering is temporary.  Keep the full tree only for its own snapshot."
  (let* ((saved (plist-get page :unfiltered))
         (base (or (workbench-graph-unfiltered graph) graph))
         (prior (or saved page))
         (same (eq base (plist-get prior :graph)))
         (old (plist-get prior :root))
         (item (workbench-flow--locate graph (plist-get old :item))))
    (cond
     ((and same (eq base graph)) prior)
     (item
      (let* ((entry (plist-get prior :return))
             (origin (workbench-graph-page
                      (list :graph graph) (workbench-graph-focus graph item)
                      (plist-get entry :level) nil (workbench-flow--locate graph (plist-get entry :choice))
                      nil (plist-get entry :column)))
             (root (list :item item :depth 0))
             (branches (make-hash-table :test 'eq))
             (matches (make-hash-table :test 'eq)))
        (puthash old root matches)
        (dolist (step (plist-get prior :items))
          (when-let* ((card (gethash step matches))
                      ((or (workbench-flow-children prior step)
                           (and (eq step old) (zerop (workbench-flow-count prior step))))))
            (workbench-flow--grow graph branches card)
            (dolist (child (workbench-flow-children prior step))
              (let* ((node (workbench-flow--locate graph (plist-get child :item)))
                     (peer (seq-find (lambda (c) (and (eq node (plist-get c :item))
                                                      (eq (plist-get child :side) (plist-get c :side))))
                                     (gethash card branches))))
                (when peer (puthash child peer matches))))))
        (workbench-flow--build (list :graph graph :level 'flow :root root :return origin
                                     :from (gethash (plist-get prior :from) matches)
                                     :to (gethash (plist-get prior :to) matches)
                                     :unfiltered (and same prior))
                               branches (gethash (plist-get prior :column) matches root)))))))

(provide 'workbench-chiasmus-flow)
;;; chiasmus-flow.el ends here
