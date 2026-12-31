;;; workflows/chiasmus-data.el --- Project datasets and column routes -*- lexical-binding: t; -*-

;; One snapshot contains two graphs with the same saved file identities.
;; All links point from input to output, including across Python/SQL boundaries.
(require 'workbench-chiasmus-model
         (expand-file-name "chiasmus-model" (file-name-directory (macroexp-file-name))))

(defun workbench-data--decode (data key source)
  "Check the same locations, hashes and edge indices as the code map."
  (workbench-graph-decode
   (append (list :kind "explore" :languages ["python" "sql"])
           (plist-get data key) data)
   source))

(defun workbench-data--scope (graph items title parent)
  "Keep links inside ITEMS while preserving the real paths in GRAPH."
  (let ((visible (make-hash-table :test 'eq)) totals)
    (dolist (item items) (puthash item t visible))
    (dolist (node items)
      (dolist (link (gethash node (workbench-graph-outgoing graph)))
        (when (gethash (car link) visible)
          (cl-incf (alist-get (caar (workbench-graph-between graph node (car link))) totals 0)))))
    (list :level 'file :graph graph :items items :visible visible :local-totals totals
          :data title :parent parent :partial (plist-get parent :partial)
          :fields (plist-get parent :fields))))

(defun workbench-data-select (page item)
  "Select ITEM without changing the visible slice or its camera."
  (let ((graph (plist-get page :graph)) (visible (plist-get page :visible))
        (result (workbench-graph-inspect page nil)))
    (unless (gethash item visible) (user-error "Outside this route. Press m for all datasets"))
    (cl-flet ((peers (table)
                (seq-filter (lambda (link) (gethash (car link) visible)) (gethash item table))))
      (setf (plist-get result :focus) (workbench-graph-focus graph item)
            (plist-get result :target) item (plist-get result :choice) item
            (plist-get result :index) (cl-position item (plist-get page :items))
            (plist-get result :left) (peers (workbench-graph-incoming graph))
            (plist-get result :right) (peers (workbench-graph-outgoing graph))
            (plist-get result :downstream)
            (1- (hash-table-count (workbench-graph-reachable item (workbench-graph-outgoing graph))))))
    result))

(defun workbench-data-root (page)
  (while (plist-get page :parent) (setq page (plist-get page :parent)))
  page)

(defun workbench-data-filter (page kind)
  "Filter the edges in this view without moving cards or changing its parent."
  (let ((next (copy-sequence page)))
    (setf (plist-get next :graph) (workbench-graph-project (plist-get page :graph) kind))
    (workbench-data-select next (plist-get page :target))))

(defun workbench-data-impact (page)
  "Show downstream reachability only. Never treat it as observed execution."
  (if (plist-get page :impact-map) (plist-get page :parent)
    (let* ((graph (plist-get page :graph)) (target (plist-get page :target))
           (seen (workbench-graph-reachable target (workbench-graph-outgoing graph)))
           (nodes (cl-loop for node across (workbench-graph-nodes graph)
                           when (gethash node seen) collect node))
           (label (format "Impact  ·  %s" (plist-get target :name))))
      (plist-put (workbench-data-select (workbench-data--scope graph nodes label page) target)
                 :impact-map t))))

(defun workbench-data-fields (page)
  "Offer only columns recorded against the selected dataset's exact ID."
  (let ((id (plist-get (plist-get page :target) :id)))
    (cl-loop for item across (workbench-graph-nodes (plist-get page :fields))
             when (eql (plist-get item :owner) id)
             collect (cons (plist-get item :name) item))))

(defun workbench-data-column (page item)
  "Follow the value of ITEM upstream and downstream, excluding unrelated branches."
  (let* ((graph (plist-get page :fields))
         (before (workbench-graph-reachable item (workbench-graph-incoming graph)))
         (after (workbench-graph-reachable item (workbench-graph-outgoing graph)))
         (nodes (cl-loop for n across (workbench-graph-nodes graph)
                         when (or (gethash n before) (gethash n after)) collect n))
         (label (format "Column  ·  %s" (plist-get item :name))))
    (workbench-data-select (workbench-data--scope graph nodes label page) item)))

(defun workbench-data-locate (page anchor)
  "Prefer the definition over an external read at the same source position."
  (let* ((path (plist-get anchor :file)) (line (plist-get anchor :line))
         (items (seq-filter (lambda (n) (and (equal path (plist-get n :file))
                                            (not (member (plist-get n :data-kind)
                                                         '("Input" "Unresolved")))))
                            (plist-get page :items))))
    (or (and line (seq-find (lambda (n) (<= (plist-get n :line) line (plist-get n :end))) items))
        (car items))))

(defun workbench-data--match (items old)
  "Do not confuse different writers with a common table name."
  (when old
    (let ((matches (seq-filter (lambda (x) (and (equal (plist-get x :name) (plist-get old :name))
                                               (equal (plist-get x :file) (plist-get old :file))))
                               items)))
      (when (= (length matches) 1) (elt matches 0)))))

(defun workbench-data-read (text anchor old)
  "Decode a mixed-language TEXT result. Keep OLD's dataset if still present."
  (let* ((data (json-parse-string text :object-type 'plist :array-type 'array))
         (source (plist-get anchor :file))
         (kinds (plist-get data :kinds)) (owners (plist-get data :owners)))
    (workbench-graph--check
     (and (equal (plist-get data :kind) "lineage") (vectorp kinds) (> (length kinds) 0)
          (natnump (plist-get data :partial)) (vectorp owners) (vectorp (plist-get data :hashes))))
    (let* ((graph (workbench-data--decode data :datasets source))
           (fields (workbench-data--decode data :columns source))
           (nodes (workbench-graph-nodes graph)) (columns (workbench-graph-nodes fields)))
      (workbench-graph--check (and (= (length nodes) (length kinds)) (= (length columns) (length owners))))
      ;; The graph has already indexed these plists by identity. Keep the
      ;; original cons cells when attaching the validated adapter metadata.
      (dotimes (i (length nodes))
        (workbench-graph--check (member (aref kinds i) '("Python" "SQL" "DLT Python" "DLT SQL" "Input" "Unresolved")))
        (nconc (aref nodes i) (list :data-kind (aref kinds i))))
      (dotimes (i (length columns))
        (let ((owner (workbench-graph--index nodes (aref owners i))))
          (workbench-graph--check (equal (plist-get owner :file) (plist-get (aref columns i) :file)))
          (nconc (aref columns i) (list :data-kind (plist-get owner :data-kind)
                                      :owner (aref owners i)))))
      (let* ((page (workbench-data--scope graph (append nodes nil) "Datasets" nil))
             (last (plist-get (workbench-data-root old) :target))
             (focus (or (workbench-data--match nodes last)
                        (workbench-data-locate page anchor) (aref nodes 0))))
        (setf (plist-get page :fields) fields (plist-get page :partial) (plist-get data :partial))
        (workbench-data-select page focus)))))

(defun workbench-data-summary (page)
  "Expose uncertainty alongside the graph, even when some inputs parsed."
  (let* ((graph (plist-get page :graph))
         (partial (plist-get page :partial)) (skipped (workbench-graph-skipped graph))
         (ambiguous (workbench-graph-ambiguous graph)))
    (if (> (+ partial skipped ambiguous) 0)
        (format "%d partial  ·  %d skipped  ·  %d ambiguous" partial skipped ambiguous)
      (format "%d %s  ·  %d files  ·  saved source"
              (length (plist-get page :items))
              (if (plist-get (plist-get page :target) :owner) "columns" "datasets")
              (length (workbench-graph-files graph))))))

(provide 'workbench-chiasmus-data)
;;; chiasmus-data.el ends here
