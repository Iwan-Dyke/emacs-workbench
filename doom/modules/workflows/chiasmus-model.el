;;; chiasmus-model.el --- Saved code graph and its projections -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'json)
(require 'seq)
(require 'subr-x)

(require 'workbench-chiasmus-evidence
         (expand-file-name "chiasmus-evidence" (file-name-directory (macroexp-file-name))))

(defun workbench-graph-read (text &optional source)
  "Decode a complete versioned TEXT snapshot. Require SOURCE when supplied."
  (workbench-graph-decode (json-parse-string text :object-type 'plist :array-type 'array) source))

(defun workbench-graph-decode (data &optional source)
  "Validate DATA before building a graph. Require SOURCE when supplied."
  (let* ((files (plist-get data :scope))
         (nodes (plist-get data :nodes))
         (hashes (plist-get data :hashes)) (file-id 0)
         (paths (make-hash-table :test 'equal))
         (children (make-hash-table :test 'eq))
         folders)
    (workbench-graph--check
     (and (eq (plist-get data :version) 1) (equal (plist-get data :kind) "explore")
          (natnump (plist-get data :skipped)) (natnump (plist-get data :ambiguous))
          (vectorp files) (<= 1 (length files) 400) (vectorp nodes)
          (or (not hashes)
              (and (vectorp hashes) (= (length files) (length hashes))
                   (seq-every-p (lambda (h) (and (stringp h)
                                                 (string-match-p (rx string-start (= 64 xdigit) string-end) h)))
                                hashes)))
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
             (file (list :kind 'file :file path :name (file-name-nondirectory path)
                         :hash (and hashes (aref hashes file-id)))))
        (cl-incf file-id)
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
               (item (list :kind kind :file path :line line :name name :end end :id i)))
          (workbench-graph--check
           (and kind (stringp name) (not (string-empty-p name)) (not (string-match-p "[[:cntrl:]]" name))
                (natnump line) (<= 1 line 2000001) (natnump end) (or (= end 0) (>= end line))))
          (aset nodes i item)
          (push item (gethash (gethash path paths) children)))))
    (maphash (lambda (key items)
               (puthash key (sort items #'workbench-graph--earlier) children))
             children)
    (setq folders (sort folders #'workbench-graph--earlier))
    (workbench-graph-project
     (make-workbench-graph :folders folders
                           :files (cl-loop for folder in folders append (gethash folder children))
                           :paths paths :children children :nodes nodes
                           :facts (workbench-graph-read-facts nodes data)
                           :languages (plist-get data :languages)
                           :skipped (plist-get data :skipped) :ambiguous (plist-get data :ambiguous))
     nil)))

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
        ;; Items are sorted by start line. Prefer a nested function to its
        ;; enclosing function or class when both spans include the cursor.
        (and line (seq-find (lambda (n)
                              (or (= line (plist-get n :line))
                                  (<= (plist-get n :line) line (plist-get n :end))))
                            (reverse items)))
        file)))

(defun workbench-graph--definitions (graph item)
  (pcase (plist-get item :kind)
    ('folder (cl-loop for file in (workbench-graph-members graph item)
                      append (workbench-graph-members graph file)))
    ('file (workbench-graph-members graph item))
    (_ (list item))))

(defun workbench-graph-impact (graph item)
  "Walk incoming links once. Separate callers, registrations and candidate tests.
For a folder or file, start at every definition and exclude internal links."
  (let ((queue (copy-sequence (workbench-graph--definitions graph item)))
        (seen (make-hash-table :test 'eq))
        (incoming (workbench-graph-incoming graph))
        (steps (make-hash-table :test 'eq))
        direct indirect tests events entry)
    (dolist (node queue) (puthash node 'root seen))
    (while queue
      (let (next)
        (dolist (node queue)
          (dolist (link (gethash node incoming))
            (let ((caller (car link)))
              (unless (gethash caller seen)
                (puthash caller t seen)
                ;; For indirect impact this is the first hop towards the
                ;; selection. Separate observations do not prove a whole run.
                (puthash caller node steps)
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
    (list :steps steps :direct (nreverse direct) :indirect (nreverse indirect)
          :tests (nreverse tests) :events (nreverse events) :entry entry)))

(defconst workbench-graph-levels '(repo folder file function))

(defconst workbench-graph-sections
  '((:tests . "Candidate tests") (:direct . "Direct callers")
    (:indirect . "Indirect callers") (:events . "Hooks and keys")))

(defun workbench-graph-reachable (start links &optional members)
  "Walk LINKS in one direction, staying within MEMBERS when supplied."
  (let ((seen (make-hash-table :test 'eq)) (todo (list start)))
    (puthash start t seen)
    (while todo
      (dolist (link (gethash (pop todo) links))
        (let ((next (car link)))
          (when (and (or (not members) (gethash next members)) (not (gethash next seen)))
            (puthash next t seen)
            (push next todo)))))
    seen))

(defun workbench-graph-callers (graph target)
  "Callers shown for TARGET in the flow. Tests appear under impact."
  (seq-remove (lambda (link) (eq 'test (plist-get (car link) :kind)))
              (gethash target (workbench-graph-incoming graph))))

(defun workbench-graph-file-map-p (page)
  "A non-empty file opens on its local map. The list is an explicit alternative."
  (and (eq (plist-get page :level) 'file) (plist-get page :target)
       (not (plist-get page :listing))))

(defun workbench-graph-local-links (node links)
  "Keep only LINKS within NODE's exact saved path, using their original IDs."
  (let ((file (plist-get node :file)))
    (seq-filter (lambda (edge) (equal file (plist-get (car edge) :file))) links)))

(defun workbench-graph-item-set (items)
  "Index the exact snapshot identities of ITEMS, including duplicate names."
  (let ((members (make-hash-table :test 'eq)))
    (dolist (item items members) (puthash item t members))))

(defun workbench-graph-local-totals (graph items &optional members)
  "Count all pairs within ITEMS once, regardless of the current filter.
Reuse MEMBERS when the page has already indexed its items."
  (let* ((graph (or (workbench-graph-unfiltered graph) graph))
         (members (or members (workbench-graph-item-set items)))
         (out (workbench-graph-outgoing graph)) totals)
    (dolist (node items totals)
      (dolist (link (gethash node out))
        (when (gethash (car link) members)
          (cl-incf (alist-get (caar (workbench-graph-between graph node (car link))) totals 0)))))))

(defun workbench-graph-page (page focus level previous step &optional section column)
  "Project PAGE's graph onto LEVEL with a new FOCUS trail.
PREVIOUS overrides the saved scope of an impact query. STEP picks a neighbour
or a result in SECTION. COLUMN disambiguates a two-way connection.
A fresh snapshot starts with just a :graph."
  (let* ((graph (plist-get page :graph))
         (base (if (eq level 'impact)
                   (or previous (plist-get page :previous)
                       (if (eq (plist-get page :level) 'flow) 'function (plist-get page :level)))
                 level))
         (target (pcase base
                   ('repo (car focus)) ('folder (cadr focus))
                   (_ (or (nth 2 focus)
                          (when (memq level '(function impact))
                            (user-error "No definitions mapped in this file"))))))
         (listing (and (eq level 'file)
                       (equal (plist-get page :listing) (plist-get (cadr focus) :file))
                       (plist-get page :listing)))
         (local (and target (eq level 'file) (not listing)))
         ;; Tests inside the file have their own cards on the local map.
         (left (if (and (memq level '(file function)) (not local))
                   (workbench-graph-callers graph target)
                 (gethash target (workbench-graph-incoming graph))))
         (right (gethash target (workbench-graph-outgoing graph)))
         (callers (and local (workbench-graph-local-links target left)))
         (calls (and local (workbench-graph-local-links target right)))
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
          :previous (when (eq level 'impact) base)
          :column (when (and (eq level 'function) (not (eq choice target)))
                    (cond ((and (eq column :left) (assq choice left)) :left)
                          ((assq choice right) :right) (t :left)))
          :section group :section-title (alist-get group workbench-graph-sections)
          :index (or (cl-position choice items) 0) :impact impact
          :listing listing
          :left (if local callers left) :right (if local calls right)
          :outside (and local (cons (- (length left) (length callers))
                                    (- (length right) (length calls))))
          :local-totals (when local
                          (if (and (eq items (plist-get page :items))
                                   (workbench-graph-file-map-p page))
                              (plist-get page :local-totals)
                            (workbench-graph-local-totals graph items))))))

(defun workbench-graph-resolve (graph location)
  "Find LOCATION in GRAPH. Only an editor cursor may use a containing span.
A saved definition needs a matching file, kind and name. Use its line
to disambiguate duplicates, never to select a replacement definition."
  (when location
    (let ((path (plist-get location :file)) (kind (plist-get location :kind))
          (id (plist-get location :id)) (nodes (workbench-graph-nodes graph)))
      (cond
       ((null kind)
        (workbench-graph-locate graph path (plist-get location :name) (plist-get location :line)))
       ((memq kind '(file folder)) (workbench-graph-find graph path))
       ((and id (< id (length nodes)) (eq location (aref nodes id))) location)
       (t
        (let* ((file (workbench-graph-find graph path))
               (name (plist-get location :name))
               (line (plist-get location :line))
               (named (seq-filter (lambda (n) (and (equal (plist-get n :name) name)
                                                   (eq (plist-get n :kind) kind)))
                                  (workbench-graph-members graph file))))
          (when (cdr named)
            (setq named (seq-filter (lambda (n) (equal (plist-get n :line) line)) named)))
          (unless (cdr named) (car named))))))))

(defun workbench-graph-restore-page (graph old anchor)
  "Restore OLD's surviving selections or step back to the nearest parent."
  (let* ((trail (plist-get old :focus))
         (prior (plist-get old :level))
         (base (or (plist-get old :previous) prior))
         (same (workbench-graph-resolve graph (or (nth 2 trail) (cadr trail))))
         (survivor (or same (workbench-graph-resolve graph (cadr trail))
                       (workbench-graph-resolve graph (car trail))))
         (at-file (eq (plist-get survivor :kind) 'file))
         (picked (or survivor (workbench-graph-resolve graph anchor)))
         (level (cond ((or same (and at-file (eq base 'folder))
                           (and survivor (eq base 'repo))) prior)
                      (at-file 'folder)
                      (t 'repo)))
         (page (workbench-graph-page
                (list :graph graph :listing (plist-get old :listing))
                (workbench-graph-focus graph picked) level (plist-get old :previous)
                (workbench-graph-resolve graph (plist-get old :choice))
                (plist-get old :section) (plist-get old :column))))
    (if-let* ((link (plist-get old :relation))
              ((eq level prior))
              ((eq (workbench-graph-resolve graph (plist-get old :target))
                   (plist-get page :target)))
              (peer (workbench-graph-resolve graph (cadr link)))
              (row (assq peer (plist-get page (car link))))
              ((alist-get (nth 3 link) (workbench-graph-peer-groups page (car link) peer))))
        (workbench-graph-inspect page (list (car link) peer (cdr row) (nth 3 link)))
      page)))

(defun workbench-graph-function-step (page direction)
  "Return (ITEM COLUMN) in DIRECTION, without recentering the call graph."
  (let* ((side (plist-get page :column))
         (across (pcase direction ('left :left) ('right :right)))
         (links (plist-get page (or across side))))
    (cond
     (across
      (cond ((and side (not (eq side across))) (list (plist-get page :target) nil))
            ((and (not side) links) (list (caar links) across))))
     (side
      (let ((index (+ (cl-position (plist-get page :choice) links :key #'car)
                      (if (eq direction 'up) -1 1))))
        (when (and (>= index 0) (< index (length links)))
          (list (car (nth index links)) side)))))))

(defun workbench-graph-rows (page limit)
  "Show up to LIMIT rows centred on PAGE's selection."
  (let* ((items (plist-get page :items))
         (start (max 0 (min (- (length items) limit) (- (plist-get page :index) (/ limit 2))))))
    (seq-take (nthcdr start items) limit)))

(defun workbench-graph-step-fact (page item &optional side)
  "Evidence for ITEM's immediate connection, or first hop in impact."
  (let* ((graph (plist-get page :graph)) (target (plist-get page :target))
         (side (or side (and (eq item (plist-get page :choice)) (plist-get page :column))))
         (steps (plist-get (plist-get page :impact) :steps)))
    (if (eq (plist-get page :level) 'flow)
        (plist-get side :fact)
      (cadar
       (cond (side (workbench-graph-peer-groups page side item))
             ((and steps (eq (plist-get page :level) 'impact))
              (workbench-graph-between graph item (gethash item steps)))
             ((eq (plist-get page :level) 'function)
              (or (workbench-graph-between graph target item)
                  (workbench-graph-between graph item target))))))))

(defun workbench-graph-step-kind (page item &optional side)
  (when-let* ((fact (workbench-graph-step-fact page item side)))
    (workbench-graph-kind fact)))

(defun workbench-graph-filter-label (graph)
  (capitalize (symbol-name (or (workbench-graph-filter graph) 'all))))

(defun workbench-graph-fact-label (fact)
  "Describe the strongest evidence without inferring a specific executed site."
  (let ((site (car (last (workbench-graph-fact-sites fact))))
        (static (workbench-graph-fact-static fact))
        (origin (workbench-graph-fact-observed fact)))
    (cond
     (origin (concat "Observed · " (if (eq origin 'emacs) "Emacs" "local run")
                     (if static " + static" "") (if site " + possible" "")))
     (static (cond ((plist-get (workbench-graph-fact-from fact) :data-kind)
                    "Static · feeds")
                   ((memq (plist-get (workbench-graph-fact-from fact) :kind) '(hook key))
                    "Static · registration")
                   (site "Static + possible") (t "Static · direct call")))
     (t (format "Possible · %s L%d" (car site) (cdr site))))))

(defun workbench-graph-at (item &optional full)
  "Format the saved location of ITEM with a FULL path when requested."
  (let ((path (plist-get item :file)))
    (if-let* ((line (plist-get item :line)))
        (format "%s:%d" (if full path (file-name-nondirectory path)) line)
      path)))

(defun workbench-graph-locations (graph)
  "List full paths and labelled definitions in GRAPH, including empty files."
  (let (options)
    (dolist (dir (workbench-graph-folders graph))
      (push (cons (plist-get dir :file) dir) options)
      (dolist (file (workbench-graph-members graph dir))
        (push (cons (plist-get file :file) file) options)
        (dolist (node (workbench-graph-members graph file))
          (push (cons (concat (plist-get node :name) "  ·  " (workbench-graph-at node t)) node)
                options))))
    (nreverse options)))

(defun workbench-graph-fit-label (name width measure)
  "Fit NAME in WIDTH using MEASURE, preserving its end and line number."
  (if (<= (funcall measure name) width) name
    (let ((lo 0) (hi (length name)) (best ""))
      (while (<= lo hi)
        (let* ((n (/ (+ lo hi) 2))
               (label (concat (substring name 0 (/ n 2)) "…"
                              (substring name (- (length name) (ceiling n 2))))))
          (if (<= (funcall measure label) width)
              (setq best label lo (1+ n))
            (setq hi (1- n)))))
      best)))

(defun workbench-graph-code-label (page)
  "Describe the visible saved range, distinguishing unknown end lines."
  (let ((total (plist-get page :total)) (start (plist-get page :row))
        (visible (length (plist-get page :lines))))
    (when total
      (concat (when (plist-get page :excerpt) "Excerpt · ")
              (if (< visible total) (format "%d–%d of %d lines" (1+ start) (+ start visible) total)
                (format "%d line%s" total (if (= total 1) "" "s")))
              (when (> (plist-get page :col) 0) (format " · col %d" (1+ (plist-get page :col))))))))

(defun workbench-graph-summary (graph item)
  (let ((n (length (workbench-graph-members graph item))))
    (pcase (plist-get item :kind)
      ('folder (format "%d file%s" n (if (= 1 n) "" "s")))
      ('file (format "%d definition%s" n (if (= 1 n) "" "s")))
      (_ (workbench-graph-at item)))))

(provide 'workbench-chiasmus-model)
;;; chiasmus-model.el ends here
