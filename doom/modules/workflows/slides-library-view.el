;;; workflows/slides-library-view.el --- Native file rows and Canvas header -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(defvar workbench/profile)
(defvar workbench-slide-library--rows)
(defvar workbench-slide-library--roots)
(defvar workbench-slide-library--query)
(defvar workbench-slide-library--folder)
(defvar workbench-slide-library--scan)
(defvar workbench-slide-library--sort)
(defvar workbench-slide-library--status)
(defvar workbench-slide-library--width)
(defvar workbench-slide-library--help)
(defvar workbench-slide-library--matches)
(defvar workbench-slide-library--offset)
(defvar workbench-slide-library--page-size)
(declare-function workbench-slide-library--visible "slides-library")
(declare-function workbench-slide-library--check-buffer "slides-library")
(declare-function workbench-slide-library-add "slides-library")
(declare-function workbench-slide-library-search "slides-library")
(declare-function workbench-slide-library-filter "slides-library")
(declare-function workbench-panel-style-selection "dashboard-canvas")
(declare-function workbench-panel-insert "dashboard-canvas")
(declare-function workbench-panel-columns "dashboard-canvas")
(declare-function workbench-panel-hit "dashboard-canvas")
(declare-function workbench-canvas-box "../tools/canvas-ui")
(declare-function workbench-canvas-label-at "../tools/canvas-ui")
(declare-function workbench-canvas-path "../tools/canvas-path")
(declare-function workbench-canvas-disc "../tools/canvas-path")

(defun workbench-slide-library--columns ()
  (max 12 (min 148 (- (workbench-panel-columns (workbench-view-window (current-buffer))) 3))))

(defun workbench-slide-library--paint (brush width summary)
  "Use the same responsive, theme-aware summary as the Repos workspace."
  (let* ((actions (cond ((and (null workbench-slide-library--roots) (> width 475))
                         '(("a  Add folder" . workbench-slide-library-add)))
                        ((> width 745) '(("/  Search" . workbench-slide-library-search)
                                         ("f  Folder" . workbench-slide-library-filter)
                                         ("a  Add folder" . workbench-slide-library-add)))
                        ((> width 475) '(("/  Search" . workbench-slide-library-search)))))
         (left (- width (* 127 (length actions)) 4)))
    ;; A stack of three slides.
    (workbench-canvas-box brush 5 27 47 35 :line 5)
    (workbench-canvas-box brush 10 22 47 35 :muted 5)
    (workbench-canvas-box brush 15 17 47 35 :accent 5)
    (workbench-canvas-path brush :bg [[21 45] [31 34] [37 39] [46 28] [55 45]])
    (workbench-canvas-disc brush 29 26 3 :bg)
    (workbench-canvas-label-at brush 2 "Slide library" 82 27 (- left 92) :fg)
    (workbench-canvas-label-at brush 1 summary 82 55 (- left 92) :muted)
    (cl-loop for (text . action) in actions for x from left by 127
             do (workbench-canvas-box brush x 20 117 40 :card 8 :line)
             (workbench-canvas-label-at brush 3 text (+ x 4) 40 109 :fg 'centre)
             (workbench-panel-hit x 20 117 40 action))
    (workbench-canvas-box brush 4 82 (- width 8) 1 :line)))

(defun workbench-slide-library--location (dir root)
  "Describe DIR relative to ROOT when there is a single collection."
  (cond ((or (not root) (cdr workbench-slide-library--roots)) (abbreviate-file-name dir))
        ((equal dir root) (file-name-nondirectory root))
        ((string-prefix-p (file-name-as-directory root) dir)
         (substring dir (length (file-name-as-directory root))))
        (t (abbreviate-file-name dir))))

(defun workbench-slide-library--summary (n)
  (let* ((total (length workbench-slide-library--rows))
         (roots (length workbench-slide-library--roots))
         (label (format "%s    %s %s    %d %s"
                        (capitalize workbench/profile)
                        (if (= n total) n (format "%d of %d" n total))
                        (if (= total 1) "deck" "decks") roots (if (= roots 1) "source" "sources"))))
    (unless (workbench-panel-insert
             (lambda (_) 89)
             (lambda (brush w) (workbench-slide-library--paint brush w label))
             (concat "Slide library   " label))
      (insert "  " (propertize "Slide library" 'face 'bold) "\n  " label "\n"))
    (when (or workbench-slide-library--folder (not (string-empty-p workbench-slide-library--query)))
      (insert "  " (propertize
                    (string-join
                     (delq nil (list (when workbench-slide-library--folder
                                       (concat "Folder  "
                                               (workbench-slide-library--location
                                                (directory-file-name workbench-slide-library--folder)
                                                (plist-get (car workbench-slide-library--rows) :root))))
                                     (unless (string-empty-p workbench-slide-library--query)
                                       (concat "Matching  " workbench-slide-library--query))))
                     "     ")
                    'face 'font-lock-keyword-face) "\n"))
    (cond (workbench-slide-library--scan (insert "  Scanning local folders…\n"))
          (workbench-slide-library--status
           (insert "  " (propertize workbench-slide-library--status 'face 'warning) "\n")))
    (when workbench-slide-library--help
      (insert "\n  " (propertize "Find a presentation" 'face 'bold) "\n")
      (workbench-insert-groups
       '("/  Match name and path" "f  Folder tree" "s  Sort" "c  Clear" "i  File details"
         "j/k  Move" "RET  Open" "o  Open file" "a  Add folder" "D  Forget folder"
         "r  Rescan" "[ / ]  Page" "C-c v  Toggle Canvas" "+/-/0  Zoom" "?  Hide help" "q  Return")
       workbench-slide-library--width))
    (when (> n workbench-slide-library--page-size)
      (insert (format "  %d–%d of %d     [ / ]  Page\n"
                      (1+ workbench-slide-library--offset)
                      (min n (+ workbench-slide-library--offset workbench-slide-library--page-size)) n)))))

(defun workbench-slide-library--cell (text width face &optional tail)
  "Fit a single TEXT cell to WIDTH, keeping the end of folder paths."
  (let* ((clean (replace-regexp-in-string "[[:cntrl:]]" " " text))
         (len (string-width clean))
         (shown (cond ((<= len width) clean)
                      (tail (concat "…" (truncate-string-to-width clean len (- len width -1))))
                      (t (truncate-string-to-width clean width nil nil "…")))))
    (concat (propertize shown 'face face) (make-string (max 0 (- width (string-width shown))) ?\s))))

(defun workbench-slide-library--line (row)
  "Build a single selectable row or headings for a nil ROW."
  (let* ((w workbench-slide-library--width)
         (path (plist-get row :path))
         (root (plist-get row :root))
         (type (>= w 48)) (date (>= w 65)) (size (>= w 99))
         (room (- w 2 (if type 7 0) (if date 13 0) (if size 10 0)))
         (folder (if (< room 25) 0 (floor (* room 0.45))))
         (title (- room folder))
         (name (if path (file-name-base path) "Presentation"))
         (location (when path (workbench-slide-library--location
                               (directory-file-name (file-name-directory path)) root)))
         (head (lambda (key) (if (eq workbench-slide-library--sort key)
                                 'font-lock-keyword-face 'shadow))))
    (concat
     "  "
     (when type
       (workbench-slide-library--cell (if path (upcase (file-name-extension path)) "Type")
                                      7 (if path 'font-lock-type-face 'shadow)))
     (workbench-slide-library--cell name (- title 1) (if path 'default (funcall head 'name))) " "
     (when (> folder 0)
       (concat (workbench-slide-library--cell (or location "Folder") (- folder 2)
                                              (if path 'font-lock-doc-face (funcall head 'folder)) t)
               "  "))
     (when date
       (workbench-slide-library--cell
        (if row (format-time-string "%Y-%m-%d" (plist-get row :modified)) "Modified")
        13 (if row 'shadow (funcall head 'modified))))
     (when size
       (workbench-slide-library--cell (if row (file-size-human-readable (plist-get row :size) 'si " " "B") "Size")
                                      9 'shadow)))))

(defun workbench-slide-library--at-point ()
  (get-text-property (line-beginning-position) 'slide-library-row))

(defun workbench-slide-library--path ()
  (plist-get (workbench-slide-library--at-point) :path))

(defun workbench-slide-library--empty ()
  (cond
   ((null workbench-slide-library--roots)
    (insert "\n  " (propertize "Where do you keep your slides?" 'face 'bold)
            "\n\n  a  Add a local folder to this profile.\n  o  Open a deck without adding its folder.\n"
            "\n  Search matches file names and folders, including subfolders.\n"))
   (workbench-slide-library--scan nil)
   (workbench-slide-library--rows (insert "\n  No matches. Press c to clear the search and folder.\n"))
   (workbench-slide-library--status (insert "\n  Check folder access and press r to retry.\n"))
   (t (insert "\n  No PowerPoints found. Use a to add a folder or r to rescan.\n"))))

(defun workbench-slide-library--render (&optional select)
  "Keep selection and scroll across redraws. SELECT a path or zero-based index.
Only format one page of matches, even when thousands of decks are indexed."
  (workbench-slide-library--check-buffer)
  (let* ((inhibit-read-only t)
         (before (workbench-view-save-selections #'workbench-slide-library--path))
         (starts (workbench-view-save-starts #'workbench-slide-library--path))
         (positions (make-hash-table :test 'equal))
         (rows (workbench-slide-library--visible))
         (count (length rows))
         (path (or select (car before)))
         (index (cond ((natnump select) select)
                      ((and path (> count workbench-slide-library--page-size))
                       (cl-position path rows :key (lambda (r) (plist-get r :path)) :test #'equal))))
         (size workbench-slide-library--page-size)
         first)
    (erase-buffer)
    (setq workbench-slide-library--width (workbench-slide-library--columns)
          workbench-slide-library--matches count
          workbench-slide-library--offset (* size (/ (or index 0) size)))
    (when select
      (setcar before (if (stringp select) select (plist-get (nth index rows) :path))))
    (workbench-slide-library--summary count)
    (workbench-panel-style-selection (display-graphic-p))
    (if (null rows)
        (workbench-slide-library--empty)
      (insert "\n" (workbench-slide-library--line nil) "\n\n")
      (setq first (point))
      (dolist (row (seq-take (nthcdr workbench-slide-library--offset rows) size))
        (puthash (plist-get row :path) (point) positions)
        (insert (propertize (workbench-slide-library--line row)
                            'slide-library-row row 'mouse-face 'highlight)
                "\n")))
    (workbench-view-restore-selections
     before (lambda (path) (goto-char (or (gethash path positions) first (point-min)))))
    (workbench-view-restore-starts
     starts (lambda (path) (goto-char (or (gethash path positions) (point-min)))))
    (set-buffer-modified-p nil)))

(provide 'workbench-slides-library-view)
;;; slides-library-view.el ends here
