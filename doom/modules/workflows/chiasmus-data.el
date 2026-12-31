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

(defun workbench-data--scope (graph items &optional parent anchor impact)
  "Keep ANCHOR fixed when the selection moves inside this route."
  (let ((visible (workbench-graph-item-set items)))
    (list :level 'file :graph graph :items items :visible visible
          :local-totals (workbench-graph-local-totals graph items visible)
          :data (if anchor (format "%s  ·  %s" (if impact "Impact" "Column") (plist-get anchor :name))
                  "Datasets")
          :anchor anchor :impact-map impact :parent parent :partial (plist-get parent :partial)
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
            (1- (hash-table-count (workbench-graph-reachable item (workbench-graph-outgoing graph) visible)))))
    result))

(defun workbench-data-root (page)
  (while (plist-get page :parent) (setq page (plist-get page :parent)))
  page)

(defun workbench-data--route (parent graph anchor impact &optional old)
  "Project GRAPH from ANCHOR. Impact stays inside the parent route.
Keep OLD's camera and selection when the same cards are still present."
  (let* ((before (unless impact (workbench-graph-reachable anchor (workbench-graph-incoming graph))))
         (after (workbench-graph-reachable anchor (workbench-graph-outgoing graph)
                                           (and impact (plist-get parent :visible))))
         (items (cl-loop for node across (workbench-graph-nodes graph)
                         when (or (gethash node after) (and before (gethash node before))) collect node))
         (scope (if (equal items (plist-get old :items))
                    (plist-put (copy-sequence old) :graph graph)
                  (workbench-data--scope graph items parent anchor impact)))
         (target (plist-get old :target)))
    (workbench-data-select scope (if (gethash target (plist-get scope :visible)) target anchor))))

(defun workbench-data-filter (page kind)
  "Recompute routes for KIND and leave the return page untouched."
  (let ((graph (workbench-graph-project (plist-get page :graph) kind)))
    (if-let* ((anchor (plist-get page :anchor)))
        (workbench-data--route (plist-get page :parent) graph anchor (plist-get page :impact-map) page)
      (workbench-data-select (plist-put (copy-sequence page) :graph graph) (plist-get page :target)))))

(defun workbench-data-impact (page)
  "Show downstream reachability only. Never treat it as observed execution."
  (if (plist-get page :impact-map) (plist-get page :parent)
    (workbench-data--route page (plist-get page :graph) (plist-get page :target) t)))

(defun workbench-data-navigate (page destination)
  "Resolve structural jumps against PAGE's own history."
  (pcase destination
    ('impact (workbench-data-impact page))
    ('back (or (plist-get page :parent) page))
    (_ (workbench-data-root page))))

(defun workbench-data-fields (page)
  "Offer only columns recorded against the selected dataset's exact ID."
  (let ((id (plist-get (plist-get page :target) :id)))
    (cl-loop for item across (workbench-graph-nodes (plist-get page :fields))
             when (eql (plist-get item :owner) id)
             collect (cons (plist-get item :name) item))))

(defun workbench-data-column (page item)
  "Follow the value of ITEM upstream and downstream, excluding unrelated branches."
  (workbench-data--route page (plist-get page :fields) item nil))

(defun workbench-data-locate (page anchor)
  "Prefer the definition over an external read at the same source position."
  (let* ((path (plist-get anchor :file)) (line (plist-get anchor :line))
         (items (seq-filter (lambda (n) (and (equal path (plist-get n :file))
                                            (not (member (plist-get n :data-kind)
                                                         '("Input" "Unresolved")))))
                            (plist-get page :items))))
    (or (and line (seq-find (lambda (n) (<= (plist-get n :line) line (plist-get n :end))) items))
        (car items))))

(defun workbench-data-here (page location)
  "Return to the dataset defined at the editor LOCATION from any route."
  (let ((root (workbench-data-root page)))
    (workbench-data-select root (or (workbench-data-locate root location)
                                    (user-error "Open from a dataset definition or use f to find one")))))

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
        (let ((owner (workbench-graph--index nodes (aref owners i))) (column (aref columns i)))
          (workbench-graph--check
           (and (string-prefix-p (concat (plist-get owner :name) ".") (plist-get column :name))
                (cl-every (lambda (key) (equal (plist-get owner key) (plist-get column key)))
                          '(:file :line :end))))
          (nconc column (list :data-kind (plist-get owner :data-kind) :owner (aref owners i)))))
      (let* ((page (workbench-data--scope graph (append nodes nil)))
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
