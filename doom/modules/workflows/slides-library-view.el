;;; workflows/slides-library-view.el --- Native file rows and Canvas header -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
;; The library header uses paths even before any slide has been drawn.
(unless (featurep 'workbench-canvas-path) (load! "../tools/canvas-path"))
(defvar workbench/profile)
(defvar workbench-slide-library--rows)
(defvar workbench-slide-library--roots)
(defvar workbench-slide-library--query)
(defvar workbench-slide-library--folder)
(defvar workbench-slide-library--scan)
(defvar workbench-slide-library--sort)
(defvar workbench-slide-library--status)
(defvar workbench-slide-library--limited)
(defvar workbench-slide-library--scan-root)
(defvar workbench-slide-library--width)
(defvar workbench-slide-library--help)
(defvar workbench-slide-library--matches)
(defvar workbench-slide-library--offset)
(defvar workbench-slide-library--page-size)
(defvar workbench-slide-library--expanded)
(defvar workbench-slide-library--deck)
(defvar workbench-slide-library--playing)
(defvar workbench-slide-library--pages)
(defvar workbench-slide-library--notice)
(defvar workbench-slide-library--total)
(defvar workbench-slide-thumbnails--size)
(declare-function workbench-view-graphics-p "../tools/display")
(declare-function workbench-view-text-only-p "../tools/display")
(declare-function workbench-slide-thumbnails--layout "slides-thumbnails")
(declare-function workbench-slide-thumbnails--cell "slides-thumbnails")
(declare-function workbench-slide-thumbnails--schedule "slides-thumbnails")
(declare-function workbench-slide-library--tree-p "slides-library-tree")
(declare-function workbench-slide-library--selection "slides-library-tree")
(declare-function workbench-slide-library--items "slides-library-tree")
(declare-function workbench-slide-library--key "slides-library-tree")
(declare-function workbench-slide-library--visible "slides-library")
(declare-function workbench-slide-library--check-buffer "slides-library")
(declare-function workbench-slide-library-add "slides-library")
(declare-function workbench-slide-library-search "slides-library")
(declare-function workbench-slide-library-filter "slides-library")
(declare-function workbench-panel-style-selection "dashboard-canvas")
(declare-function workbench-panel-insert "dashboard-canvas")
(declare-function workbench-panel-columns "dashboard-canvas")
(declare-function workbench-panel-hit "dashboard-canvas")
(declare-function workbench-icon "../tools/display")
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
                        ((> width 900) `(("/  Search" . workbench-slide-library-search)
                                         (,(if (workbench-slide-library--tree-p) "t  All files" "t  Tree")
                                          . workbench-slide-library-toggle-list)
                                         ("f  Folder" . workbench-slide-library-filter)
                                         ("a  Add folder" . workbench-slide-library-add)))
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
             (concat "Slide library   " label) 'list)
      (insert "  " (propertize "Slide library" 'face 'bold) "\n  " label "\n"))
    (setq workbench-slide-library--width (workbench-slide-library--columns)
          workbench-slide-thumbnails--size (workbench-slide-thumbnails--layout))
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
    (when workbench-slide-library--scan-root
      (insert "  c all sources   "
              (propertize (abbreviate-file-name workbench-slide-library--scan-root) 'face 'bold) "\n"))
    (when workbench-slide-library--limited
      (insert (propertize "  First 20,000 only   R scan one source   Newer files may be missing\n"
                          'face 'warning)))
    (cond (workbench-slide-library--scan (insert "  Scanning local folders…\n"))
          (workbench-slide-library--status
           (insert "  " (propertize workbench-slide-library--status 'face 'warning) "\n")))
    (when workbench-slide-library--help
      (insert "\n  " (propertize "Find a presentation" 'face 'bold) "\n")
      (workbench-insert-groups
       (append '("RET  Open" "TAB  Expand or fold" "h/l  Parent or child" "j/k  Move"
                 "t  Tree or all files")
               (when (workbench-view-graphics-p) '("T  Thumbnails"))
               '("/  Match name and path" "f  Filter folder" "c  Clear" "s  Sort files"
                 "i  Details" "o  Open file" "a  Add folder" "D  Forget folder"
                 "r  Rescan" "R  Scan one source" "[ / ]  Page")
               (if (workbench-view-text-only-p) '("SPC w t  Theme") '("C-c v  Toggle Canvas"))
               '("+/-/0  Zoom" "?  Hide help" "q  Return"))
       workbench-slide-library--width))
    (when workbench-slide-library--notice
      (insert "  " (propertize workbench-slide-library--notice 'face 'warning) "\n"))
    (when (> workbench-slide-library--total workbench-slide-library--page-size)
      (insert (format "  %d–%d of %d rows     [ / ]  Page\n"
                      (1+ workbench-slide-library--offset)
                      (min workbench-slide-library--total
                           (+ workbench-slide-library--offset workbench-slide-library--page-size))
                      workbench-slide-library--total)))))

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

(defun workbench-slide-library--arrow (open)
  "Keep the same two-column hit target on text terminals."
  (propertize
   (cond ((not (and (char-displayable-p ?▸) (char-displayable-p ?▾))) (if open "- " "+ "))
         (open "▾ ") (t "▸ "))
   'face 'font-lock-keyword-face 'slide-library-toggle t))

(defun workbench-slide-library--symbol (folder open)
  "Add a small folder or presentation glyph when the dashboard fonts exist."
  (when (and (workbench-view-graphics-p) (>= workbench-slide-library--width 30))
    (let ((icon (workbench-icon 'nerd-icons-mdicon
                                (cond ((not folder) "nf-md-file_powerpoint_outline")
                                      (open "nf-md-folder_open_outline")
                                      (t "nf-md-folder_outline"))
                                (if folder 'font-lock-keyword-face 'font-lock-constant-face))))
      (unless (string-empty-p icon) (concat icon " ")))))

(defvar-local workbench-slide-library--page-starts nil)
(defvar-local workbench-slide-library--current-line nil)
(defvar-local workbench-slide-library--current-arrow nil)

(defun workbench-slide-library--mark-playing ()
  "Move two overlays.  Leave point and all window starts alone."
  (dolist (mark (list workbench-slide-library--current-line workbench-slide-library--current-arrow))
    (when (overlayp mark) (delete-overlay mark)))
  (when-let* ((workbench-slide-library--page-starts)
              (pos (gethash workbench-slide-library--playing workbench-slide-library--page-starts)))
    (save-excursion
      (goto-char pos)
      (let ((start (next-single-property-change pos 'slide-library-number nil (line-end-position))))
        (setq workbench-slide-library--current-line (make-overlay pos (line-end-position))
              workbench-slide-library--current-arrow (make-overlay start (+ start 2)))
        (overlay-put workbench-slide-library--current-line 'face '(bold font-lock-keyword-face))
        (overlay-put workbench-slide-library--current-arrow 'display (if (char-displayable-p ?▶) "▶ " "> "))))))

(defun workbench-slide-library--slide-prefix (page)
  "Align images throughout the deck.  Keep two columns for the playing marker."
  (let* ((count (length workbench-slide-library--pages))
         (pattern (cond ((>= count 1000) "  %04d ") ((>= count 100) "  %03d ") (t "  %02d "))))
    (concat (propertize (format pattern (1+ page)) 'slide-library-number t 'face 'shadow)
            (when workbench-slide-thumbnails--size (workbench-slide-thumbnails--cell page)) " ")))

(defun workbench-slide-library--outline-line (row)
  "Show only names and counts in the narrow navigation pane."
  (let* ((width workbench-slide-library--width)
         (kind (plist-get row :kind))
         (path (plist-get row :path))
         (folder (eq kind 'folder))
         (page (plist-get row :page))
         (root (and folder (zerop (plist-get row :depth)) (cdr workbench-slide-library--roots)))
         (open (and path (not page) (if folder (gethash path workbench-slide-library--expanded)
                                     (equal path workbench-slide-library--deck))))
         (lead (if (< width 50) 1 2))
         (thumbnail (and page workbench-slide-thumbnails--size))
         (date (and (not page) (>= width 67))) (size (and (not page) (>= width 92)))
         (details (and (not page) (>= width 50)))
         ;; Slide rows have no trailing metadata and can use the spare icon
         ;; allowance.  Compress deep branches before truncating the title.
         (body (if thumbnail (- (+ width 2) lead)
                 (- width lead (if details 15 0) (if date 13 0) (if size 10 0))))
         (depth (or (plist-get row :depth) 0))
         (slide (and page (workbench-slide-library--slide-prefix page)))
         (indent (if thumbnail (max 2 (- body (string-width slide) 23)) (max 0 (- body 12))))
         (prefix
          (concat
           (make-string (min indent (* 2 depth)) ?\s)
           (cond (page slide)
                 (row (concat (workbench-slide-library--arrow open)
                              (workbench-slide-library--symbol folder open)))
                 (t ""))))
         (title (cond ((not row) (if (workbench-slide-library--tree-p) "Folders and decks" "Presentations"))
                      (folder (if root (abbreviate-file-name (directory-file-name path))
                                (file-name-nondirectory (directory-file-name path))))
                      (page (plist-get row :title))
                      (t (file-name-base path))))
         (extra (cond ((null row) "Contents")
                      (folder (let ((n (plist-get row :count))) (format "%d deck%s" n (if (= n 1) "" "s"))))
                      (page "")
                      ((and open workbench-slide-library--pages)
                       (let ((n (length workbench-slide-library--pages)))
                         (format "%d slide%s" n (if (= n 1) "" "s"))))
                      (t (upcase (file-name-extension path)))))
         (file (and row (not kind))))
    (concat
     (make-string lead ?\s) prefix
     (workbench-slide-library--cell
      title (- body (string-width prefix))
      (cond ((null row) 'shadow) (folder 'bold)
            (open 'font-lock-keyword-face) (t 'default)) root)
     (when details (workbench-slide-library--cell extra 15 (if (and file open) 'font-lock-keyword-face 'shadow)))
     (when date
       (workbench-slide-library--cell
        (cond (file (format-time-string "%Y-%m-%d" (plist-get row :modified))) (row "") (t "Modified"))
        13 (if (and (not row) (eq workbench-slide-library--sort 'modified)) 'font-lock-keyword-face 'shadow)))
     (when size
       (workbench-slide-library--cell
        (cond (file (file-size-human-readable (plist-get row :size) 'si " " "B")) (row "") (t "Size"))
        10 'shadow)))))

(defun workbench-slide-library--display-line (row)
  (if (or (workbench-slide-library--tree-p) (plist-get row :kind))
      (workbench-slide-library--outline-line row)
    (let ((line (workbench-slide-library--line row)))
      (if (not row) line
        (concat (workbench-slide-library--arrow
                 (equal workbench-slide-library--deck (plist-get row :path)))
                (substring line 2))))))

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
  "Keep selection and scroll across redraws. SELECT a row key or zero-based index.
Only format one page of matches, even when thousands of decks are indexed."
  (workbench-slide-library--check-buffer)
  (let* ((inhibit-read-only t)
         (before (workbench-view-save-selections #'workbench-slide-library--selection))
         (starts (workbench-view-save-starts #'workbench-slide-library--selection))
         (positions (make-hash-table :test 'equal))
         (rows (workbench-slide-library--items))
         (count (length rows))
         (path (or select (car before)))
         (index (cond ((natnump select) select)
                      ((and path (> count workbench-slide-library--page-size))
                       (cl-position path rows :key #'workbench-slide-library--key :test #'equal))))
         (size workbench-slide-library--page-size)
         first)
    (erase-buffer)
    (setq workbench-slide-library--page-starts (make-hash-table :test 'eql)
          workbench-slide-library--total count
          workbench-slide-library--offset (* size (/ (or index 0) size)))
    (when select
      (setcar before (if (natnump select) (workbench-slide-library--key (nth index rows)) select)))
    (workbench-slide-library--summary workbench-slide-library--matches)
    (workbench-panel-style-selection (workbench-view-graphics-p))
    (if (null rows)
        (workbench-slide-library--empty)
      (insert "\n" (workbench-slide-library--display-line nil) "\n\n")
      (setq first (point))
      (dolist (row (seq-take (nthcdr workbench-slide-library--offset rows) size))
        (puthash (workbench-slide-library--key row) (point) positions)
        (when-let* ((index (plist-get row :page)))
          (puthash index (point) workbench-slide-library--page-starts))
        (insert (propertize (workbench-slide-library--display-line row)
                            'slide-library-row row 'mouse-face 'highlight 'pointer 'hand
                            'help-echo (plist-get row :title))
                "\n")))
    (workbench-slide-library--mark-playing)
    (workbench-view-restore-selections
     before (lambda (path) (goto-char (or (gethash path positions) first (point-min)))))
    (workbench-view-restore-starts
     starts (lambda (path) (goto-char (or (gethash path positions) (point-min)))))
    (set-buffer-modified-p nil)
    (workbench-slide-thumbnails--schedule)))

(provide 'workbench-slides-library-view)
;;; slides-library-view.el ends here
