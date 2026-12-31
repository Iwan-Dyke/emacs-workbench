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

(defun workbench-flow--grow (graph branches card &optional ancestors)
  "Open CARD once in BRANCHES.  ANCESTORS indexes only the current path."
  (unless (or (plist-get card :cycle) (gethash card branches))
    (unless ancestors
      (setq ancestors (make-hash-table :test 'eq))
      (dolist (step (workbench-flow--chain card))
        (puthash (plist-get step :item) step ancestors)))
    (let ((node (plist-get card :item)) (side (plist-get card :side)) children)
      (dolist (direction (if side (list side) '(:left :right)))
        (dolist (edge (workbench-flow--links graph node direction))
          (let* ((next (car edge)) (left (eq direction :left))
                 (fact (cadar (if left (workbench-graph-between graph next node)
                                (workbench-graph-between graph node next)))))
            (push (list :item next :parent card :side direction :fact fact
                        :depth (+ (plist-get card :depth) (if left -1 1))
                        :cycle (gethash next ancestors))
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

(defun workbench-flow-badge (page card &optional compact)
  "Describe CARD's step, loop or branch count. COMPACT keeps terminal labels short."
  (cond ((plist-get page :solo)
         (format "%02d" (1+ (cl-position card (plist-get page :route)))))
        ((plist-get card :cycle) (if compact "loop" "Loop"))
        (t
         (let ((count (workbench-flow-count page card)))
           (when (> count 0)
             (format (if compact "%s%d" "%s %d")
                     (if (workbench-flow-children page card) (if compact "-" "−") "+") count))))))

(defun workbench-flow-action (page)
  "Return the action of Enter on the current flow card."
  (let ((card (plist-get page :column)))
    (cond ((plist-get page :solo) 'code)
          ((plist-get card :cycle) 'jump)
          ((workbench-flow-children page card) 'fold)
          ((> (workbench-flow-count page card) 0) 'open)
          (t 'code))))

(defun workbench-flow-name (item width measure)
  "Fit ITEM in WIDTH, dropping a long namespace before abbreviating a name."
  (let ((name (plist-get item :name)))
    ;; A dataset prefix distinguishes the same column at successive stages.
    (when (and (not (plist-get item :data-kind)) (> (funcall measure name) width)
               (string-match "\\`[[:alnum:]_]+[-./:]+\\(.+\\)" name))
      (setq name (concat "…" (match-string 1 name))))
    (when (and (not (plist-get item :data-kind)) (> (funcall measure name) width)
               (string-match "\\(?:--\\|[./:]\\)\\([^./:]+\\)\\'" name))
      (setq name (concat "…" (match-string 1 name))))
    (if (and (> (funcall measure name) width) (string-prefix-p "…" name))
        (workbench-graph-fit-label (substring name 1) width measure)
      (workbench-graph-fit-label name width measure))))

(defun workbench-flow-split-name (name width measure)
  "Keep NAME intact across two lines when a natural split fits WIDTH.
Prefer the most balanced split at a separator or a camel case boundary."
  (when (< width (funcall measure name) (1+ (* 2 width)))
    (let ((best width) lines)
      (cl-loop for i from 1 below (length name)
               when (or (memq (aref name (1- i)) '(?- ?/ ?. ?: ?_))
                        (and (<= ?a (aref name (1- i)) ?z) (<= ?A (aref name i) ?Z)))
               do (let* ((a (substring name 0 i)) (b (substring name i))
                         (w (max (funcall measure a) (funcall measure b))))
                    (when (<= w best)
                      (setq best w lines (cons a b)))))
      lines)))

(defun workbench-flow-select (page card &optional endpoint)
  "Highlight CARD, preserving both ends when inspecting the middle.
Choosing a new branch or an explicit ENDPOINT replaces only that side."
  (let* ((next (copy-sequence page)) (item (plist-get card :item))
         (side (plist-get card :side)) (root (plist-get page :root))
         (route (plist-get page :route))
         (left (plist-get page :from)) (right (plist-get page :to)))
    (unless (memq left (plist-get page :items)) (setq left root route nil))
    (unless (memq right (plist-get page :items)) (setq right root route nil))
    (when (or endpoint (not (memq card route)))
      (pcase side (:left (setq left card)) (:right (setq right card)))
      (setq route (nconc (nreverse (workbench-flow--chain left))
                         (cdr (workbench-flow--chain right)))))
    (setf (plist-get next :choice) item (plist-get next :target) item
          (plist-get next :index) (cl-position card (plist-get page :items))
          (plist-get next :focus) (workbench-graph-focus (plist-get page :graph) item)
          (plist-get next :column) card
          (plist-get next :from) left (plist-get next :to) right
          (plist-get next :route) route)
    next))

(defun workbench-flow--build (page branches card &optional endpoint)
  "Index only opened branches, iteratively even for very deep call paths."
  (let ((next (copy-sequence page)) (stack (list (plist-get page :root))) items)
    (while stack
      (let ((step (pop stack)))
        (push step items)
        (setq stack (append (gethash step branches) stack))))
    (setf (plist-get next :items) (nreverse items) (plist-get next :branches) branches)
    (workbench-flow-select next card endpoint)))

(defun workbench-flow-path-only (page)
  "Switch between all open cards and the current end-to-end route."
  (when (and (not (plist-get page :solo)) (not (cdr (plist-get page :route))))
    (user-error "Select a neighbour or press f to choose an endpoint first"))
  (plist-put (copy-sequence page) :solo (not (plist-get page :solo))))

(defun workbench-flow-visible (page)
  "Restrict presentation to the route without closing any branches."
  (if (not (plist-get page :solo)) page
    (let ((route (plist-get page :route)))
      (append (list :items route :index (cl-position (plist-get page :column) route)) page))))

(defun workbench-flow-columns (page)
  "Wrap a long, isolated route into balanced rows of readable cards."
  (let ((n (length (plist-get page :route))))
    (if (<= n 5) n (ceiling n (ceiling n 4)))))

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

(defun workbench-flow-move (page direction &optional graphical)
  "Follow calls horizontally.  Move vertically by column or by text row.
GRAPHICAL means the displayed items occupy multiple columns."
  (let* ((card (plist-get page :column)) (depth (plist-get card :depth))
         (route (plist-get page :route))
         (side (pcase direction ('left :left) ('right :right))) next)
    (cond
     ((or (plist-get page :solo) (not (or side graphical)))
      (let* ((rows (if (plist-get page :solo) route (plist-get page :items)))
             (stride (if (and graphical (not side)) (workbench-flow-columns page) 1))
             (index (+ (cl-position card rows) (if (memq direction '(left up)) (- stride) stride))))
        (when (>= index 0) (setq next (nth index rows)))))
     ((and side (/= depth 0) (not (eq side (plist-get card :side))))
      (setq next (plist-get card :parent)))
     (side
      (let ((kids (workbench-flow-children page card)))
        (setq next (or (seq-find (lambda (c) (and (eq side (plist-get c :side)) (memq c route))) kids)
                       (cl-find side kids :key (lambda (c) (plist-get c :side)))))))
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
        (ancestors (make-hash-table :test 'eq))
        (branches (copy-hash-table (plist-get page :branches))))
    (unless (eq (pop steps) (plist-get card :item)) (user-error "Start changed"))
    (dolist (item steps)
      ;; Reuse the prefix, including branches that were already open.
      (puthash (plist-get card :item) card ancestors)
      (workbench-flow--grow (plist-get page :graph) branches card ancestors)
      (setq card (or (seq-find (lambda (c) (and (eq (plist-get c :item) item)
                                                (eq (plist-get c :side) side)))
                               (gethash card branches))
                     (user-error "Path unavailable in this view"))))
    (workbench-flow--build page branches card t)))

(defun workbench-flow--locate (graph item)
  "Resolve ITEM in GRAPH only by file and unambiguous definition identity."
  (let ((id (plist-get item :id)) (nodes (workbench-graph-nodes graph)))
    (if (and id (< id (length nodes)) (eq item (aref nodes id))) item
      (let* ((file (and item (workbench-graph-find graph (plist-get item :file))))
             (named (seq-filter (lambda (n) (and (equal (plist-get n :name) (plist-get item :name))
                                                  (eq (plist-get n :kind) (plist-get item :kind))))
                                (workbench-graph-members graph file))))
        (when (cdr named)
          (setq named (seq-filter (lambda (n) (equal (plist-get n :line) (plist-get item :line)))
                                  named)))
        (unless (cdr named) (car named))))))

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
                      (list :graph graph :listing (plist-get entry :listing)) (workbench-graph-focus graph item)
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
        (let* ((from (gethash (plist-get prior :from) matches root))
               (to (gethash (plist-get prior :to) matches root))
               (rebuilt (workbench-flow--build (list :graph graph :level 'flow :root root :return origin
                                                     :from from :to to :outline (plist-get prior :outline)
                                                     :unfiltered (and same prior))
                                               branches root))
               (next (workbench-flow-select rebuilt (gethash (plist-get prior :column) matches root))))
          (if (and (plist-get prior :solo) (cdr (plist-get next :route)))
              (workbench-flow-path-only next) next)))))))

(provide 'workbench-chiasmus-flow)
;;; chiasmus-flow.el ends here
