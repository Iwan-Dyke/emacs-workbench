;;; workflows/slides-library-tree.el --- Local folder and slide outline -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'subr-x)
(defvar workbench-slide-library--rows)
(defvar workbench-slide-library--matches)
(defvar workbench-slide-library--roots)
(defvar workbench-slide-library--folder)
(defvar workbench-slide-library--query)
(declare-function workbench-slide-library--visible "slides-library")
(declare-function workbench-slide-library--at-point "slides-library-view")
(declare-function workbench-slide-library--render "slides-library-view")
(declare-function workbench-slide-thumbnails--reset "slides-thumbnails")

(defvar-local workbench-slide-library--children nil "Directory to ordered rows.  Nil names the top level.")
(defvar-local workbench-slide-library--expanded nil "Set of open directory paths, including trailing slash.")
(defvar-local workbench-slide-library--flat nil "Show all files even without a search.")
(defvar-local workbench-slide-library--deck nil "Path of the one unfolded presentation.")
(defvar-local workbench-slide-library--pages nil "Visible pages borrowed from the current viewer.")
(defvar-local workbench-slide-library--playing nil "Zero-based page marked in the outline.")
(defvar-local workbench-slide-library--notice nil "Pending or failed preview status.")
(defvar-local workbench-slide-library--total 0 "Number of navigable rows, including folders and pages.")

(defun workbench-slide-library--forget-outline ()
  (workbench-slide-thumbnails--reset)
  (setq workbench-slide-library--deck nil workbench-slide-library--pages nil
        workbench-slide-library--playing nil workbench-slide-library--notice nil))

(defun workbench-slide-library--tree-p ()
  "Search and folder filters temporarily expose direct file matches."
  (and (not workbench-slide-library--flat) (not workbench-slide-library--folder)
       (string-empty-p workbench-slide-library--query)))

(defun workbench-slide-library--key (row)
  "Use full paths and page numbers, even when titles repeat."
  (let ((path (plist-get row :path)))
    (if-let* ((page (plist-get row :page))) (cons path page) path)))

(defun workbench-slide-library--selection ()
  (workbench-slide-library--key (workbench-slide-library--at-point)))

(defun workbench-slide-library--build-tree ()
  "Group already sorted metadata once per scan or sort.  Never stat a file.
A single collection starts at its contents.  Keep distinct collection
roots visible when browsing multiple folders."
  (let ((children (make-hash-table :test 'equal))
        (folders (make-hash-table :test 'equal))
        (multiple (cdr workbench-slide-library--roots)))
    (dolist (row workbench-slide-library--rows)
      (let* ((root (file-name-as-directory (plist-get row :root)))
             (dir (file-name-directory (plist-get row :path)))
             (depth (+ (if multiple 1 0) (cl-count ?/ dir :start (length root)))))
        (push (append (list :depth depth) row) (gethash (and (> depth 0) dir) children))
        (while (> depth 0)
          (let ((current dir))
            (cl-decf depth)
            (setq dir (and (> depth 0) (file-name-directory (directory-file-name current))))
            (unless (gethash current folders)
              (let ((item (list :kind 'folder :path current :depth depth :count 0)))
                (puthash current item folders)
                (push item (gethash dir children))))
            (cl-incf (plist-get (gethash current folders) :count))))))
    (maphash
     (lambda (dir rows)
       ;; Folders come first, alphabetically.  Preserve the chosen file order.
       (let (folders files)
         (dolist (row rows)
           (if (eq 'folder (plist-get row :kind)) (push row folders) (push row files)))
         (puthash dir (nconc (sort folders :key (lambda (row) (downcase (plist-get row :path))))
                             files)
                  children)))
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
                                       :title (plist-get page :title)))
                (nthcdr (1+ index) files))))))

(defun workbench-slide-library--fold-folder (path)
  "Toggle PATH without losing the state of nested branches."
  (if (gethash path workbench-slide-library--expanded)
      (remhash path workbench-slide-library--expanded)
    (puthash path t workbench-slide-library--expanded))
  (workbench-slide-library--render path))

(defun workbench-slide-library-toggle-list ()
  "Switch between the folder tree and all files, revealing the selected file."
  (interactive)
  (let ((key (workbench-slide-library--selection)))
    (setq workbench-slide-library--flat (workbench-slide-library--tree-p)
          workbench-slide-library--query "" workbench-slide-library--folder nil)
    (workbench-slide-library--reveal key)
    (workbench-slide-library--render key)))

(provide 'workbench-slides-library-tree)
;;; slides-library-tree.el ends here
