;;; chiasmus-file.el --- Directed flow through definitions in a file -*- lexical-binding: t; -*-

(require 'workbench-chiasmus-layout
         (expand-file-name "chiasmus-layout" (file-name-directory (macroexp-file-name))))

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

(defun workbench-graph--file-role (node depths out in)
  "Classify NODE by resolved local calls, independently of its declared kind."
  (let ((calls (gethash node out)) (parents (gethash node in)))
    (cond ((not parents) (if calls 'start 'single))
          ((not calls) 'end)
          ;; Neighbours with the same depth belong to the same component.
          ((seq-some (lambda (child) (= (gethash node depths) (gethash child depths))) calls) 'loop)
          (t 'step))))

(defun workbench-graph-role-label (role)
  (pcase role ('start "Start") ('end "End") ('loop "Loop") ('single "Unlinked") (_ "Step")))

(defun workbench-graph--order-column (items incoming boxes)
  "Keep branches close to their callers. Break ties in source order."
  (if (not (cdr items)) items
    (let ((placed (make-hash-table :test 'eq)))
      (dolist (item items)
        (let ((sum 0) (n 0))
          (dolist (caller (gethash item incoming))
            (when-let* ((box (gethash caller boxes)))
              (cl-incf n)
              (cl-incf sum (cadr box))))
          (puthash item (/ (float sum) (max 1 n)) placed)))
      (sort items :key (lambda (item) (gethash item placed)) :lessp #'<))))

(defun workbench-graph-definition-layout (graph items)
  "Place every definition of one file once, including disconnected ones.
Use the unfiltered snapshot so changing evidence keeps the same geography."
  (let* ((base (or (workbench-graph-unfiltered graph) graph))
         (links (workbench-graph-outgoing base))
         (boxes (make-hash-table :test 'eq)) (out (make-hash-table :test 'eq))
         (in (make-hash-table :test 'eq)) (layers (make-hash-table :test 'eql))
         (roles (make-hash-table :test 'eq))
         (rows 0) (columns 0) (starts 0) (ends 0) isolated pitch)
    (dolist (from items)
      (dolist (link (workbench-graph-local-links from (gethash from links)))
        (push (car link) (gethash from out))
        (push from (gethash (car link) in))))
    (let* ((depths (workbench-graph--definition-depths items out in))
           (last (cl-loop for node in items maximize (gethash node depths))))
      (dolist (node (reverse items))
        (let* ((role (workbench-graph--file-role node depths out in))
               ;; Align the ends of short and long branches on the right.
               (depth (if (eq role 'end) last (gethash node depths))))
          (puthash node role roles)
          (when (eq role 'start) (cl-incf starts))
          (when (eq role 'end) (cl-incf ends))
          (if (eq role 'single) (push node isolated)
            (push node (gethash depth layers))
            (setq columns (max columns (1+ depth)))))))
    (maphash (lambda (_ items) (setq rows (max rows (length items)))) layers)
    (setq columns (max columns 1 (min 5 (ceiling (sqrt (length isolated))))))
    ;; A long stack of endpoints otherwise forces every column's names
    ;; down to a few letters on Fit. Short files keep their two-line cards.
    (setq pitch (if (> (+ rows (ceiling (length isolated) columns)) 6) 74 132))
    (cl-labels ((place (item col row)
                  (let ((margin (if (= pitch 74) 15 28)))
                    (puthash item (list (+ 39 (* 304 col)) (+ margin (* pitch row))
                                        226 (- pitch (* 2 margin))) boxes))))
      (dotimes (col columns)
        (let ((nodes (workbench-graph--order-column (gethash col layers) in boxes)))
          (cl-loop for item in nodes for row from (/ (- rows (length nodes)) 2)
                   do (place item col row))))
      (cl-loop for item in isolated for i from 0
               do (place item (% i columns) (+ rows (/ i columns)))))
    (make-workbench-graph-layout
     :boxes boxes :roles roles :width (* 304 columns)
     :height (* pitch (max 1 (+ rows (ceiling (length isolated) columns))))
     :summary (cond ((= (length isolated) (length items)) "No mapped local links")
                    ((zerop (+ starts ends)) "Loops · no start or end")
                    (t (format "%d start%s  →  %d end%s" starts (if (= starts 1) "" "s")
                               ends (if (= ends 1) "" "s")))))))

(defun workbench-graph--reachable (start links boxes)
  "Walk LINKS in just one direction without leaving the displayed file."
  (let ((seen (make-hash-table :test 'eq)) (todo (list start)))
    (puthash start t seen)
    (while todo
      (dolist (link (gethash (pop todo) links))
        (let ((next (car link)))
          (when (and (gethash next boxes) (not (gethash next seen)))
            (puthash next t seen)
            (push next todo)))))
    seen))

(defun workbench-graph-file-chain (graph target layout)
  "Return the two directed halves of routes through TARGET within LAYOUT."
  (let ((boxes (workbench-graph-layout-boxes layout)))
    (cons (workbench-graph--reachable target (workbench-graph-incoming graph) boxes)
          (workbench-graph--reachable target (workbench-graph-outgoing graph) boxes))))

(defun workbench-graph-file-endpoints (page layout role)
  "Find the starts or ends connected to the selection, in source order.
Membership follows the visible edges. Filtering never creates a new end."
  (let* ((graph (plist-get page :graph))
         (links (if (eq role 'start) (workbench-graph-incoming graph) (workbench-graph-outgoing graph)))
         (seen (workbench-graph--reachable (plist-get page :target) links (workbench-graph-layout-boxes layout)))
         (roles (workbench-graph-layout-roles layout)))
    (seq-filter (lambda (item) (and (gethash item seen) (eq role (gethash item roles))))
                (plist-get page :items))))

(defun workbench-graph-on-chain-p (chain item &optional peer)
  "Does ITEM or the entire directed ITEM to PEER link belong to CHAIN?
An upstream caller's shortcut to a downstream leaf bypasses the selection."
  (or (and (gethash item (car chain)) (or (not peer) (gethash peer (car chain))))
      (and (gethash item (cdr chain)) (or (not peer) (gethash peer (cdr chain))))))

(provide 'workbench-chiasmus-file)
;;; chiasmus-file.el ends here
