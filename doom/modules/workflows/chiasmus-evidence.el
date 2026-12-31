;;; chiasmus-evidence.el --- Directed calls and evidence projections -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'seq)
(require 'subr-x)

;; A snapshot owns the identity of its items. Locations are immutable plists.
;; Keep the links in separate eq tables, so cycles never make a location
;; recursive and two functions with the same name remain distinct.
(cl-defstruct workbench-graph folders files paths children nodes skipped ambiguous languages
              facts incoming outgoing groups filter totals unfiltered)

(defun workbench-graph-folder (file)
  "Return the relative folder containing FILE. Root files share ./."
  (or (file-name-directory file) "./"))

(defun workbench-graph--check (valid)
  (unless valid (user-error "Invalid Chiasmus map. Check the Workbench installation")))

(defun workbench-graph--index (items id)
  (workbench-graph--check (and (natnump id) (< id (length items))))
  (aref items id))

(defun workbench-graph--earlier (a b)
  (if (equal (plist-get a :file) (plist-get b :file))
      (< (or (plist-get a :line) 0) (or (plist-get b :line) 0))
    (string< (plist-get a :file) (plist-get b :file))))

(cl-defstruct workbench-graph-fact from to static sites observed)

(defun workbench-graph--fact (facts nodes a b)
  "Return the one fact for ordered node IDs A and B in this snapshot."
  (let ((key (cons a b)))
    (or (gethash key facts)
        (puthash key (make-workbench-graph-fact :from (workbench-graph--index nodes a)
                                                :to (workbench-graph--index nodes b)) facts))))

(defun workbench-graph-read-facts (nodes data)
  "Decode saved evidence only. The reader cannot claim a call ran."
  (let ((edges (plist-get data :edges)) (possible (plist-get data :possible))
        (facts (make-hash-table :test 'equal)))
    (workbench-graph--check (and (vectorp edges) (or (null possible) (vectorp possible))))
    (seq-doseq (edge edges)
      (workbench-graph--check (and (vectorp edge) (= (length edge) 2)))
      (setf (workbench-graph-fact-static
             (workbench-graph--fact facts nodes (aref edge 0) (aref edge 1))) t))
    (seq-doseq (edge possible)
      (workbench-graph--check (and (vectorp edge) (= (length edge) 4)))
      (pcase-let* ((`[,a ,b ,line ,via] edge)
                   (fact (workbench-graph--fact facts nodes a b))
                   (caller (workbench-graph-fact-from fact)))
        (workbench-graph--check
         (and (stringp via) (string-match-p (rx string-start (** 1 40 (any "a-z0-9-")) string-end) via)
              (natnump line) (<= (plist-get caller :line) line (plist-get caller :end))))
        (push (cons via line) (workbench-graph-fact-sites fact))))
    facts))

(defun workbench-graph-kind (fact)
  "Count a definition pair once, retaining its other evidence for inspection."
  (cond ((workbench-graph-fact-observed fact) 'observed)
        ((workbench-graph-fact-static fact) 'static)
        (t 'possible)))

(defun workbench-graph--stronger-link-p (a b)
  "Rank the heaviest link first, breaking ties in source order."
  (if (= (cdr a) (cdr b))
      (workbench-graph--earlier (car a) (car b))
    (> (cdr a) (cdr b))))

(defun workbench-graph--rank (table)
  (maphash (lambda (item pairs)
             (when (cdr pairs)
               (puthash item (sort pairs #'workbench-graph--stronger-link-p) table)))
           table)
  table)

(defun workbench-graph--group-facts (graph)
  "Group a fresh GRAPH's distinct facts by definition, file and folder."
  (let ((paths (workbench-graph-paths graph))
        (groups (make-hash-table :test 'eq)) totals)
    (cl-labels
        ((add (a b kind fact)
           (unless (eq a b)
             (let* ((row (or (gethash a groups) (puthash a (make-hash-table :test 'eq) groups)))
                    (kinds (gethash b row)))
               (push fact (alist-get kind kinds))
               (puthash b kinds row))))
         (project (_ fact)
           (let* ((kind (workbench-graph-kind fact))
                  (a (workbench-graph-fact-from fact)) (b (workbench-graph-fact-to fact))
                  (from (plist-get a :file)) (to (plist-get b :file)))
             (unless (eq a b)
               (cl-incf (alist-get kind totals 0))
               (add a b kind fact)
               (unless (equal from to)
                 (add (gethash from paths) (gethash to paths) kind fact)
                 (add (gethash (workbench-graph-folder from) paths)
                      (gethash (workbench-graph-folder to) paths) kind fact))))))
      (maphash #'project (workbench-graph-facts graph)))
    (setf (workbench-graph-totals graph) totals)
    groups))

(defun workbench-graph--build (graph filter)
  "Index links once per snapshot. A filter only projects the existing groups."
  (let* ((view (copy-workbench-graph graph))
         (incoming (make-hash-table :test 'eq)) (outgoing (make-hash-table :test 'eq))
         (groups (if filter (workbench-graph-groups graph)
                   (workbench-graph--group-facts view))))
    (maphash
     (lambda (a row)
       ;; Keep the inner loop free of per-definition callback allocation.
       (dolist (b (hash-table-keys row))
         (let ((kinds (gethash b row)) (n 0) ordered)
           (if filter
               (setq n (length (alist-get filter kinds)))
             ;; Only the fresh snapshot may reorder the example lists.
             (dolist (kind '(static possible observed))
               (when-let* ((facts (alist-get kind kinds)))
                 (cl-incf n (length facts))
                 (push (cons kind (nreverse facts)) ordered)))
             (puthash b ordered row))
           (when (> n 0)
             (push (cons b n) (gethash a outgoing))
             (push (cons a n) (gethash b incoming))))))
     groups)
    (setf (workbench-graph-incoming view) (workbench-graph--rank incoming)
          (workbench-graph-outgoing view) (workbench-graph--rank outgoing)
          (workbench-graph-groups view) groups
          (workbench-graph-filter view) filter
          (workbench-graph-unfiltered view) (and filter graph))
    view))

(defun workbench-graph-next-filter (page type)
  "Toggle TYPE or cycle through the evidence supported by PAGE."
  (let ((current (workbench-graph-filter (plist-get page :graph)))
        (order (if (plist-get page :data) '(nil possible static) '(nil possible observed static))))
    (if type (and (memq type order) (not (eq current type)) type)
      (cadr (memq current order)))))

(defun workbench-graph-project (graph filter)
  "Project FILTER from the complete GRAPH, retaining only one base snapshot."
  (let* ((snapshot (or (workbench-graph-unfiltered graph) graph))
         (base (if (workbench-graph-groups snapshot) snapshot
                 (workbench-graph--build snapshot nil))))
    (if filter (workbench-graph--build base filter) base)))

(defun workbench-graph-observed (graph pairs origin)
  "Add observed PAIRS from ORIGIN to a new view. Nil ORIGIN clears the run.
Require the actual identities of both endpoints from this exact graph."
  (let* ((nodes (workbench-graph-nodes graph))
         (facts (copy-hash-table (workbench-graph-facts graph)))
         (next (copy-workbench-graph graph)))
    (if origin
        (pcase-dolist (`(,a . ,b) pairs)
          (let* ((i (plist-get a :id)) (j (plist-get b :id))
                 (fact (copy-workbench-graph-fact (workbench-graph--fact facts nodes i j))))
            (workbench-graph--check (and (not (eq a b)) (eq a (workbench-graph-fact-from fact))
                                        (eq b (workbench-graph-fact-to fact))))
            (setf (workbench-graph-fact-observed fact) origin)
            (puthash (cons i j) fact facts)))
      (maphash (lambda (key fact)
                 (when (workbench-graph-fact-observed fact)
                   (if (or (workbench-graph-fact-static fact) (workbench-graph-fact-sites fact))
                       (let ((copy (copy-workbench-graph-fact fact)))
                         (setf (workbench-graph-fact-observed copy) nil)
                         (puthash key copy facts))
                     (remhash key facts)))) facts))
    (setf (workbench-graph-facts next) facts)
    ;; Never retain the previous unfiltered view after adding or clearing a run.
    (workbench-graph--build next nil)))

(defun workbench-graph-between (graph a b)
  "Return groups of facts for A → B, most informative first."
  (when-let* ((row (gethash a (workbench-graph-groups graph)))
              (groups (gethash b row)))
    (if-let* ((kind (workbench-graph-filter graph)))
        (when-let* ((group (assq kind groups))) (list group))
      groups)))

(defun workbench-graph-peer-side (page item)
  "Return the side of ITEM on PAGE, isolating the inspected link when present."
  (if-let* ((link (plist-get page :relation)))
      (and (eq item (cadr link)) (car link))
    (cond ((assq item (plist-get page :left)) :left)
          ((assq item (plist-get page :right)) :right))))

(defun workbench-graph-peer-groups (page side peer)
  (let ((graph (plist-get page :graph)) (target (plist-get page :target)))
    (if (eq side :left) (workbench-graph-between graph peer target)
      (workbench-graph-between graph target peer))))

(defun workbench-graph-relations (page)
  "List (SIDE PEER COUNT KIND) for each direction and evidence kind."
  (cl-loop for side in '(:left :right) append
           (cl-loop for (peer . _) in (plist-get page side) append
                    (cl-loop for (kind . facts) in (workbench-graph-peer-groups page side peer)
                             collect (list side peer (length facts) kind)))))

(defun workbench-graph-inspect (page relation &optional index)
  "Isolate one directed RELATION and its INDEXth supporting example."
  (let* ((groups (and relation (workbench-graph-peer-groups page (car relation) (cadr relation))))
         (kind (or (nth 3 relation) (caar groups)))
         (facts (alist-get kind groups))
         (n (and facts (mod (or index 0) (length facts))))
         (fact (and n (nth n facts)))
         (updated (copy-sequence page)))
    (when (and relation (not fact)) (user-error "Link unavailable. Refresh with r"))
    (setf (plist-get updated :relation) (and fact (list (car relation) (cadr relation) (length facts) kind))
          (plist-get updated :fact) fact (plist-get updated :fact-index) n
          (plist-get updated :example) (and fact (cons (workbench-graph-fact-from fact)
                                                       (workbench-graph-fact-to fact))))
    updated))

(provide 'workbench-chiasmus-evidence)
;;; chiasmus-evidence.el ends here
