;;; workflows/slides-library-tree.el --- Local folder and slide outline -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'subr-x)

;; The catalogue exists before a scan, viewer or window. The library owns
;; the filters and roots. Its paired preview publishes the visible outline.
(defvar-local workbench-slide-library--roots nil)
(defvar-local workbench-slide-library--query "")
(defvar-local workbench-slide-library--folder nil)
(defvar-local workbench-slide-library--flat nil "Show all files even without a search.")
(defvar-local workbench-slide-library--unmarked nil
  "Include ordinary Org, Markdown and PDF names until toggled off or closed.")
(defvar-local workbench-slide-library--sort 'modified)
(defvar-local workbench-slide-library--scan-root nil
  "One configured root selected for a temporary rescan, or nil for all.")

(defvar-local workbench-slide-library--deck nil "Path of the one unfolded presentation.")
(defvar-local workbench-slide-library--pages nil "Visible pages borrowed from the current viewer.")
(defvar-local workbench-slide-library--playing nil "Zero-based page marked in the outline.")
(defvar-local workbench-slide-library--notice nil "Pending or failed preview status.")

(defvar-local workbench-slide-library--rows nil)
(defvar-local workbench-slide-library--matches 0)
(defvar-local workbench-slide-library--children nil "Directory to ordered rows.  Nil names the top level.")
(defvar-local workbench-slide-library--expanded nil "Set of open directory paths, including trailing slash.")

(defun workbench-slide-library--order (rows)
  "Sort ROWS on arrival or sort change, never on each search keystroke."
  (sort rows :key
        (lambda (row)
          (let ((path (plist-get row :path)))
            (list (pcase workbench-slide-library--sort
                    ('modified (- (plist-get row :modified)))
                    ('name (downcase (file-name-nondirectory path)))
                    ('folder (downcase (file-name-directory path))))
                  path)))))

(defun workbench-slide-library--set-rows (rows &optional order)
  "Apply ORDER, sort ROWS and invalidate the folder index together."
  (when order (setq workbench-slide-library--sort order))
  (unless workbench-slide-library--expanded
    (setq workbench-slide-library--expanded (make-hash-table :test 'equal)))
  (setq workbench-slide-library--rows (workbench-slide-library--order rows)
        workbench-slide-library--children nil))

(defun workbench-slide-library--reset-catalogue (roots)
  "Discard the old folder tree when changing ROOTS, retaining the text query."
  (unless (member workbench-slide-library--scan-root roots)
    (setq workbench-slide-library--scan-root nil))
  (setq workbench-slide-library--roots roots
        workbench-slide-library--folder nil
        workbench-slide-library--expanded nil)
  (workbench-slide-library--set-rows nil))

(cl-defun workbench-slide-library--set-filters
    (&key (query workbench-slide-library--query) (folder workbench-slide-library--folder)
          (root workbench-slide-library--scan-root) (flat workbench-slide-library--flat)
          (unmarked workbench-slide-library--unmarked))
  "Change the specified filters.  Return non-nil if a rescan is needed."
  (let ((root-changed (not (equal root workbench-slide-library--scan-root)))
        (names-changed (not (eq unmarked workbench-slide-library--unmarked))))
    (setq workbench-slide-library--query query workbench-slide-library--flat flat
          workbench-slide-library--unmarked unmarked
          workbench-slide-library--folder (unless root-changed folder)
          workbench-slide-library--scan-root root)
    (or root-changed names-changed)))

(defun workbench-slide-library--set-outline (deck &optional pages page notice)
  "Replace DECK and all derived outline state, including a pending NOTICE."
  (setq workbench-slide-library--deck deck workbench-slide-library--pages pages
        workbench-slide-library--playing (and pages page) workbench-slide-library--notice notice))

(defun workbench-slide-library--tree-p ()
  "Search and folder filters temporarily expose direct file matches."
  (and (not workbench-slide-library--flat) (not workbench-slide-library--folder)
       (string-empty-p workbench-slide-library--query)))

(defun workbench-slide-library--key (row)
  "Use full paths and page numbers, even when titles repeat."
  (let ((path (plist-get row :path)))
    (if-let* ((page (plist-get row :page))) (cons path page) path)))

(defun workbench-slide-library--index-directory (dir rows children folders)
  "Add one directory's ROWS to CHILDREN and count them in all parent FOLDERS."
  (let* ((root (file-name-as-directory (plist-get (car rows) :root)))
         (depth (+ (if (cdr workbench-slide-library--roots) 1 0)
                   (cl-count ?/ dir :start (length root))))
         (parent (and (> depth 0) dir))
         (count (length rows)) files)
    ;; The directory bucket is in reverse catalogue order. Build its ordered
    ;; file tail once, after any subfolders already added by their own decks.
    (dolist (row rows)
      (push (cons :depth (cons depth row)) files))
    (puthash parent (nconc (gethash parent children) files) children)
    (while (> depth 0)
      (let ((current dir))
        (cl-decf depth)
        (setq dir (and (> depth 0) (file-name-directory (directory-file-name current))))
        (if-let* ((item (gethash current folders)))
            (cl-incf (plist-get item :count) count)
          (let ((item (list :kind 'folder :path current :depth depth :count count)))
            (puthash current item folders)
            (push item (gethash dir children))))))))

(defun workbench-slide-library--build-tree ()
  "Group already sorted metadata once per scan or sort.  Never stat a file.
A single collection starts at its contents.  Keep distinct collection
roots visible when browsing multiple folders."
  (let ((by-directory (make-hash-table :test 'equal))
        (children (make-hash-table :test 'equal))
        (folders (make-hash-table :test 'equal)))
    ;; Walk the parents of a directory once, however many decks it contains.
    (dolist (row workbench-slide-library--rows)
      (push row (gethash (file-name-directory (plist-get row :path)) by-directory)))
    (maphash (lambda (dir rows)
               (workbench-slide-library--index-directory dir rows children folders))
             by-directory)
    (maphash
     (lambda (dir rows)
       ;; Only the folder prefix needs sorting. Leave every file tail alone.
       (let (folders)
         (while (eq (plist-get (car rows) :kind) 'folder) (push (pop rows) folders))
         (when folders
           (puthash dir (nconc (sort folders :key (lambda (row) (downcase (plist-get row :path))))
                               rows)
                    children))))
     children)
    (setq workbench-slide-library--children children)))

(defun workbench-slide-library--ancestors (path)
  "Return represented parent directories of PATH, nearest first."
  (let ((dir (file-name-directory (directory-file-name path))) parents)
    (while (and dir (gethash dir workbench-slide-library--children))
      (push dir parents)
      (setq dir (unless (equal dir "/") (file-name-directory (directory-file-name dir)))))
    (nreverse parents)))

(defun workbench-slide-library--reveal (key)
  "Reveal the parents of KEY when returning from a filtered list."
  (when (and key (workbench-slide-library--tree-p))
    (unless workbench-slide-library--children (workbench-slide-library--build-tree))
    (dolist (dir (workbench-slide-library--ancestors (if (consp key) (car key) key)))
      (puthash dir t workbench-slide-library--expanded))))

(defun workbench-slide-library--branches ()
  "Walk only open branches, without recursing on the directory depth."
  (unless workbench-slide-library--children (workbench-slide-library--build-tree))
  (let ((todo (gethash nil workbench-slide-library--children)) rows)
    (while todo
      (let ((row (pop todo)))
        (push row rows)
        (when (and (eq (plist-get row :kind) 'folder)
                   (gethash (plist-get row :path) workbench-slide-library--expanded))
          (setq todo (append (gethash (plist-get row :path) workbench-slide-library--children)
                             todo)))))
    (nreverse rows)))

(defun workbench-slide-library--visible ()
  "Match each plain word anywhere in the full path, across all pages."
  (let ((case-fold-search t)
        (rows workbench-slide-library--rows))
    (when workbench-slide-library--folder
      (setq rows (cl-loop for row in rows
                          when (string-prefix-p workbench-slide-library--folder
                                                (plist-get row :path)) collect row)))
    (dolist (term (split-string workbench-slide-library--query nil t) rows)
      (let ((literal (regexp-quote term)))
        (setq rows (cl-loop for row in rows
                            when (string-match-p literal (plist-get row :path)) collect row))))))

(defun workbench-slide-library--folders ()
  "Return the represented folders and their ancestors up to each root."
  (unless workbench-slide-library--children (workbench-slide-library--build-tree))
  (let ((paths (delq nil (hash-table-keys workbench-slide-library--children))))
    ;; A single root is implicit in the tree. Use the scanner's resolved path.
    (when (and workbench-slide-library--rows (not (cdr workbench-slide-library--roots)))
      (push (file-name-as-directory (plist-get (car workbench-slide-library--rows) :root)) paths))
    (sort paths #'string<)))

(defun workbench-slide-library--items ()
  "Return all visible nodes.  Only one page of these will be formatted."
  (let* ((tree (workbench-slide-library--tree-p))
         (files (if tree (workbench-slide-library--branches) (workbench-slide-library--visible)))
         (index (and workbench-slide-library--pages
                     (cl-position workbench-slide-library--deck files
                                  :test #'equal :key (lambda (row) (plist-get row :path))))))
    (setq workbench-slide-library--matches (length (if tree workbench-slide-library--rows files)))
    (if (not index) files
      (let ((deck (nth index files)))
        (append (take (1+ index) files)
                (cl-loop for page across workbench-slide-library--pages for i from 0
                         collect (list :kind 'slide :path workbench-slide-library--deck
                                       :root (plist-get deck :root) :page i
                                       :depth (1+ (or (plist-get deck :depth) 0))
                                       :title (plist-get page :title) :notice (plist-get page :notice)))
                (nthcdr (1+ index) files))))))

(provide 'workbench-slides-library-tree)
;;; slides-library-tree.el ends here
