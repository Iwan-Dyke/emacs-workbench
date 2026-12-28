;;; chiasmus-model.el --- Static code graph and its projections -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'json)
(require 'seq)
(require 'subr-x)

;; A snapshot owns the identity of its items. Locations are immutable plists.
;; Keep the links in separate eq tables, so cycles never make a location
;; recursive and two functions with the same name remain distinct.
(cl-defstruct workbench-graph folders files paths children incoming outgoing skipped ambiguous languages)

(defun workbench-graph-folder (file)
  "Return the relative folder containing FILE. Root files share ./."
  (or (file-name-directory file) "./"))

(defun workbench-graph--check (valid)
  (unless valid (user-error "Invalid Chiasmus map. Check the Workbench installation")))

(defun workbench-graph--index (items id)
  (workbench-graph--check (and (natnump id) (< id (length items))))
  (aref items id))

(defun workbench-graph--add (table from to)
  (let ((links (or (gethash from table)
                   (puthash from (make-hash-table :test 'eq) table))))
    (puthash to (1+ (gethash to links 0)) links)))

(defun workbench-graph--earlier (a b)
  (if (equal (plist-get a :file) (plist-get b :file))
      (< (or (plist-get a :line) 0) (or (plist-get b :line) 0))
    (string< (plist-get a :file) (plist-get b :file))))

(defun workbench-graph--rank (table)
  "Order neighbours by distinct link count, then source location."
  (maphash
   (lambda (item links)
     (let (pairs)
       (maphash (lambda (to count) (push (cons to count) pairs)) links)
       (puthash item
                (sort pairs (lambda (a b)
                              (if (= (cdr a) (cdr b))
                                  (workbench-graph--earlier (car a) (car b))
                                (> (cdr a) (cdr b)))))
                table)))
   table))

(defun workbench-graph-read (text &optional source)
  "Decode a complete versioned TEXT snapshot. Require SOURCE when supplied."
  (let* ((data (json-parse-string text :object-type 'plist :array-type 'array))
         (files (plist-get data :scope))
         (nodes (plist-get data :nodes))
         (edges (plist-get data :edges))
         (paths (make-hash-table :test 'equal))
         (children (make-hash-table :test 'eq))
         (incoming (make-hash-table :test 'eq))
         (outgoing (make-hash-table :test 'eq))
         folders)
    (workbench-graph--check
     (and (eq (plist-get data :version) 1) (equal (plist-get data :kind) "explore")
          (natnump (plist-get data :skipped)) (natnump (plist-get data :ambiguous))
          (vectorp files) (<= 1 (length files) 400) (vectorp nodes) (vectorp edges)
          (vectorp (plist-get data :languages))
          (seq-every-p (lambda (s) (and (stringp s) (string-match-p "\\`[a-zA-Z0-9+-]+\\'" s)))
                       (plist-get data :languages))))
    (seq-doseq (path files)
      (workbench-graph--check
       (and (stringp path) (not (string-empty-p path)) (not (file-name-absolute-p path))
            (not (string-match-p (rx (or cntrl (seq (or string-start "/") ".")
                                         "//" (seq "/" string-end))) path))
            (not (gethash path paths))))
      (let* ((dir (workbench-graph-folder path))
             (folder (or (gethash dir paths)
                         (let ((item (list :kind 'folder :file dir :name dir)))
                           (push item folders)
                           (puthash dir item paths))))
             (file (list :kind 'file :file path :name (file-name-nondirectory path))))
        (puthash path file paths)
        (push file (gethash folder children))))
    (when source (workbench-graph--check (gethash source paths)))
    (dotimes (i (length nodes))
      (let ((row (aref nodes i)))
        (workbench-graph--check (and (vectorp row) (= (length row) 5)))
        (let* ((path (workbench-graph--index files (aref row 0)))
               (line (aref row 1)) (name (aref row 2)) (end (aref row 4))
               (kind (pcase (aref row 3)
                       ("test" 'test) ("key" 'key) ("hook" 'hook)
                       ("entry" 'entry) ("definition" 'definition)))
               (item (list :kind kind :file path :line line :name name :end end)))
          (workbench-graph--check
           (and kind (stringp name) (not (string-empty-p name)) (not (string-match-p "[[:cntrl:]]" name))
                (natnump line) (<= 1 line 2000001) (natnump end) (or (= end 0) (>= end line))))
          (aset nodes i item)
          (push item (gethash (gethash path paths) children)))))
    (maphash (lambda (key items)
               (puthash key (sort items #'workbench-graph--earlier) children))
             children)
    (cl-labels ((link (from to)
                  (unless (eq from to)
                    (workbench-graph--add outgoing from to)
                    (workbench-graph--add incoming to from))))
      (seq-doseq (edge edges)
        (workbench-graph--check (and (vectorp edge) (= (length edge) 2)))
        (let* ((a (workbench-graph--index nodes (aref edge 0)))
               (b (workbench-graph--index nodes (aref edge 1)))
               (from (plist-get a :file)) (to (plist-get b :file)))
          (link a b)
          (unless (equal from to)
            (link (gethash from paths) (gethash to paths))
            (link (gethash (workbench-graph-folder from) paths)
                  (gethash (workbench-graph-folder to) paths))))))
    (workbench-graph--rank incoming)
    (workbench-graph--rank outgoing)
    (setq folders (sort folders #'workbench-graph--earlier))
    (make-workbench-graph :folders folders
                          :files (cl-loop for folder in folders append (gethash folder children))
                          :paths paths :children children :incoming incoming :outgoing outgoing
                          :languages (plist-get data :languages)
                          :skipped (plist-get data :skipped) :ambiguous (plist-get data :ambiguous))))

(defun workbench-graph-members (graph item)
  (gethash item (workbench-graph-children graph)))

(defun workbench-graph-find (graph path)
  (gethash path (workbench-graph-paths graph)))

(defun workbench-graph-label (item)
  "Return ITEM's local name. Keep its full path as the identity."
  (let ((name (plist-get item :name)))
    (cond ((not (eq (plist-get item :kind) 'folder)) name)
          ((equal name "./") "Root")
          (t (file-name-nondirectory (directory-file-name name))))))

(defun workbench-graph-language-label (graph)
  (let ((languages (workbench-graph-languages graph)))
    (if (= 1 (length languages))
        (pcase (aref languages 0)
          ("elisp" "Emacs Lisp") ("javascript" "JavaScript") ("typescript" "TypeScript")
          (name (capitalize name)))
      (format "%d languages" (length languages)))))

(defun workbench-graph--start-folder (graph)
  "Start a project overview where the most cross-folder links arrive."
  (let ((highest -1) selected)
    (dolist (folder (workbench-graph-folders graph) selected)
      (let ((count (cl-loop for link in (gethash folder (workbench-graph-incoming graph))
                            sum (cdr link))))
        (when (> count highest)
          (setq highest count selected folder))))))

(defun workbench-graph-focus (graph item)
  "Return a (FOLDER FILE DEFINITION) trail through ITEM, or the first items."
  (let* ((kind (plist-get item :kind))
         (folder (cond ((null item) (workbench-graph--start-folder graph))
                       ((eq kind 'folder) item)
                       (t (workbench-graph-find graph (workbench-graph-folder (plist-get item :file))))))
         (file (if (or (null item) (eq kind 'folder)) (car (workbench-graph-members graph folder))
                 (workbench-graph-find graph (plist-get item :file))))
         (node (if (memq kind '(nil folder file)) (car (workbench-graph-members graph file)) item)))
    (list folder file node)))

(defun workbench-graph-locate (graph path name line)
  "Resolve a definition from PATH, NAME and LINE, falling back to its file.
Prefer its saved span when available. Never guess across files."
  (let* ((file (workbench-graph-find graph path))
         (items (workbench-graph-members graph file))
         (named (and name (seq-filter (lambda (n) (equal name (plist-get n :name))) items))))
    (or (and line
             (seq-find (lambda (n) (and (equal name (plist-get n :name))
                                        (= line (plist-get n :line)))) named))
        (and (= (length named) 1) (car named))
        (and line (seq-find (lambda (n)
                              (or (= line (plist-get n :line))
                                  (<= (plist-get n :line) line (plist-get n :end))))
                            items))
        file)))

(defun workbench-graph--definitions (graph item)
  (pcase (plist-get item :kind)
    ('folder (cl-loop for file in (workbench-graph-members graph item)
                      append (workbench-graph-members graph file)))
    ('file (workbench-graph-members graph item))
    (_ (list item))))

(defun workbench-graph-relations (page)
  "Return each directed relationship as (SIDE PEER COUNT), including both ways."
  (cl-loop for side in '(:left :right) append
           (cl-loop for (peer . count) in (plist-get page side) collect (list side peer count))))

(defun workbench-graph-example (graph from to)
  "Return one actual definition pair explaining FROM -> TO, in source order.
Keep the identity of registrations and duplicate names. Never infer an edge
from two paths or search outside the loaded snapshot."
  (let ((folder (eq (plist-get to :kind) 'folder))
        (path (plist-get to :file)))
    (cl-loop for caller in (workbench-graph--definitions graph from)
             thereis (cl-loop for (callee . _) in (gethash caller (workbench-graph-outgoing graph))
                              for dest = (plist-get callee :file)
                              when (equal path (if folder (workbench-graph-folder dest) dest))
                              return (cons caller callee)))))

(defun workbench-graph-inspect (page relation)
  "Explain RELATION on PAGE without changing the map's selected item."
  (let* ((a (plist-get page :target)) (b (cadr relation))
         (left (eq (car relation) :left))
         (pair (and relation (workbench-graph-example
                              (plist-get page :graph) (if left b a) (if left a b)))))
    (when (and relation (not pair)) (user-error "Link unavailable. Refresh with r"))
    (let ((updated (copy-sequence page)))
      (setf (plist-get updated :relation) relation
            (plist-get updated :example) pair)
      updated)))

(defun workbench-graph-impact (graph item)
  "Walk incoming links once. Separate callers, registrations and candidate tests.
For a folder or file, start at every definition and exclude internal links."
  (let ((queue (copy-sequence (workbench-graph--definitions graph item)))
        (seen (make-hash-table :test 'eq))
        (incoming (workbench-graph-incoming graph))
        direct indirect tests events entry)
    (dolist (node queue) (puthash node 'root seen))
    (while queue
      (let (next)
        (dolist (node queue)
          (dolist (link (gethash node incoming))
            (let ((caller (car link)))
              (unless (gethash caller seen)
                (puthash caller t seen)
                (push caller next)
                (pcase (plist-get caller :kind)
                  ('test (push caller tests))
                  ((or 'hook 'key) (push caller events))
                  (_ (when (and (not entry) (eq (plist-get caller :kind) 'entry))
                       (setq entry caller))
                     (if (eq (gethash node seen) 'root)
                         (push caller direct)
                       (push caller indirect))))))))
        (setq queue (nreverse next))))
    (list :direct (nreverse direct) :indirect (nreverse indirect)
          :tests (nreverse tests) :events (nreverse events) :entry entry)))

(defconst workbench-graph-levels '(repo folder file function))

(defconst workbench-graph-sections
  '((:tests . "Candidate tests") (:direct . "Direct callers")
    (:indirect . "Indirect callers") (:events . "Hooks and keys")))

(defun workbench-graph-page (page focus level previous step &optional section)
  "Project PAGE's graph onto LEVEL with a new FOCUS trail.
PREVIOUS identifies the scope of an impact query. STEP picks a neighbour
or a result in SECTION. A fresh snapshot starts with just a :graph."
  (let* ((graph (plist-get page :graph))
         (base (if (eq level 'impact) previous level))
         (target (pcase base ('repo (car focus)) ('folder (cadr focus)) (_ (nth 2 focus))))
         (incoming (gethash target (workbench-graph-incoming graph)))
         (left (if (memq level '(file function))
                   (seq-remove (lambda (link) (eq 'test (plist-get (car link) :kind))) incoming)
                 incoming))
         (right (gethash target (workbench-graph-outgoing graph)))
         ;; Do not walk the transitive closure while browsing the map.
         (impact (and target
                      (or (and (eq target (plist-get page :target)) (plist-get page :impact))
                          (and (memq level '(file function impact))
                               (workbench-graph-impact graph target)))))
         (group (when (eq level 'impact)
                  (let ((key (or section (plist-get page :section))))
                    (if (plist-get impact key) key :tests))))
         (items (pcase level
                  ('repo (workbench-graph-folders graph))
                  ('folder (workbench-graph-files graph))
                  ('file (workbench-graph-members graph (cadr focus)))
                  ('function (delete-dups (append (mapcar #'car left) (list target)
                                                  (mapcar #'car right))))
                  ('impact (plist-get impact group))))
         (choice (or (and (memq level '(function impact)) (memq step items) step)
                     (and (memq target items) target) (car items))))
    (list :graph graph :focus focus :level level :target target :items items :choice choice
          :section group :section-title (alist-get group workbench-graph-sections)
          :index (or (cl-position choice items) 0) :impact impact
          :left left :right right)))

(defun workbench-graph-rows (page limit)
  "Show up to LIMIT rows centred on PAGE's selection."
  (let* ((items (plist-get page :items))
         (start (max 0 (min (- (length items) limit) (- (plist-get page :index) (/ limit 2))))))
    (seq-take (nthcdr start items) limit)))

(defun workbench-graph-at (item &optional full)
  "Format the saved location of ITEM with a FULL path when requested."
  (let ((path (plist-get item :file)))
    (if-let* ((line (plist-get item :line)))
        (format "%s:%d" (if full path (file-name-nondirectory path)) line)
      path)))

(defun workbench-graph-summary (graph item)
  (let ((n (length (workbench-graph-members graph item))))
    (pcase (plist-get item :kind)
      ('folder (format "%d file%s" n (if (= 1 n) "" "s")))
      ('file (format "%d definition%s" n (if (= 1 n) "" "s")))
      (_ (workbench-graph-at item)))))

(provide 'workbench-chiasmus-model)
;;; chiasmus-model.el ends here
