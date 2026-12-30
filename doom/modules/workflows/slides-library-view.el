;;; workflows/slides-library-view.el --- Native file rows and Canvas header -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'workbench-slides-library-tree
         (expand-file-name "slides-library-tree" (file-name-directory (macroexp-file-name))))
(require 'workbench-slides-thumbnails
         (expand-file-name "slides-thumbnails" (file-name-directory (macroexp-file-name))))
(require 'workbench-dashboard-canvas
         (expand-file-name "dashboard-canvas" (file-name-directory (macroexp-file-name))))
;; The library header uses paths even before any slide has been drawn.
(require 'workbench-canvas-path
         (expand-file-name "../tools/canvas-path" (file-name-directory (macroexp-file-name))))
(defvar workbench/profile)
(defvar-local workbench-slide-library--limited nil)
(defvar-local workbench-slide-library--status nil
  "The symbol `scanning' during a foreground scan, a visible warning, or nil.")
(defvar-local workbench-slide-library--help nil)
(defconst workbench-slide-library--page-size 200)

(defvar nerd-icons-font-family)
(defvar workbench-slide-library--icons nil)
(declare-function find-font "ext:font.c" (font-spec &optional frame) t)
(defvar-local workbench-slide-library--page-starts nil)
(defvar-local workbench-slide-library--width nil)
(defvar-local workbench-slide-library--offset 0)
(defvar-local workbench-slide-library--total 0 "Number of navigable rows, including folders and pages.")

(defun workbench-slide-library--check-buffer ()
  "Never replace an editor when a library command is invoked via M-x."
  (unless (derived-mode-p 'workbench-slide-library-mode)
    (user-error "Open the slide library with SPC w l first")))

(cl-defun workbench-slide-library--scan-status (status &optional (limited workbench-slide-library--limited))
  "Update the scan message and limit flag.  Return non-nil for a visible change."
  (unless (and (equal status workbench-slide-library--status) (eq limited workbench-slide-library--limited))
    (setq workbench-slide-library--status status workbench-slide-library--limited limited)
    t))

(defun workbench-slide-library--columns ()
  (max 12 (- (workbench-panel-columns (workbench-view-window (current-buffer)) 151) 3)))

(defun workbench-slide-library--run-key (key)
  "Follow the library's local KEY at click time, including local overrides."
  (workbench-slide-library--check-buffer)
  (let ((command (lookup-key (current-local-map) key)))
    (when (commandp command) (call-interactively command))))

(defun workbench-slide-library--paint (brush width summary)
  "Use the same responsive, theme-aware summary as the Repos workspace."
  (let* ((actions (and (> width 475)
                       (if (not workbench-slide-library--roots)
                           '(("a" . "Add folder"))
                         (append '(("/" . "Search"))
                                 (when (> width 900)
                                   (list (cons "t" (if (workbench-slide-library--tree-p)
                                                      "All files" "Tree"))))
                                 (when (> width 745) '(("f" . "Folder") ("a" . "Add folder")))))))
         (left (- width (* 127 (length actions)) 4)))
    ;; A stack of three slides.
    (workbench-canvas-box brush 5 27 47 35 :line 5)
    (workbench-canvas-box brush 10 22 47 35 :muted 5)
    (workbench-canvas-box brush 15 17 47 35 :accent 5)
    (workbench-canvas-path brush :bg [[21 45] [31 34] [37 39] [46 28] [55 45]])
    (workbench-canvas-disc brush 29 26 3 :bg)
    (workbench-canvas-label-at brush 2 "Slide library" 82 27 (- left 92) :fg)
    (workbench-canvas-label-at brush 1 summary 82 55 (- left 92) :muted)
    (cl-loop for (key . label) in actions for x from left by 127
             do (workbench-canvas-box brush x 20 117 40 :card 8 :line)
             (workbench-canvas-label-at brush 3 (concat key "  " label) (+ x 4) 40 109 :fg 'centre)
             (workbench-panel-hit x 20 117 40 (apply-partially #'workbench-slide-library--run-key key)))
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
                        (if workbench-slide-library--unmarked
                            (if (= total 1) "file" "files")
                          (if (= total 1) "deck" "decks"))
                        roots (if (= roots 1) "source" "sources"))))
    (unless (workbench-panel-insert
             (lambda (_) 89)
             (lambda (brush w) (workbench-slide-library--paint brush w label))
             (concat "Slide library   " label) t)
      (insert "  " (propertize "Slide library" 'face 'bold) "\n  " label "\n"))
    (setq workbench-slide-library--width (workbench-slide-library--columns))
    (workbench-slide-thumbnails--attach workbench-slide-library--width workbench-slide-library--page-starts)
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
    (when workbench-slide-library--unmarked
      (insert "  All files    u  Decks only\n"))
    (when workbench-slide-library--scan-root
      (insert "  c all sources   "
              (propertize (abbreviate-file-name workbench-slide-library--scan-root) 'face 'bold) "\n"))
    (when workbench-slide-library--limited
      (insert (propertize "  First 20,000 only   R scan one source   Newer files may be missing\n"
                          'face 'warning)))
    (cond ((eq workbench-slide-library--status 'scanning) (insert "  Scanning local folders…\n"))
          (workbench-slide-library--status
           (insert "  " (propertize workbench-slide-library--status 'face 'warning) "\n")))
    (when workbench-slide-library--help
      (insert "\n  " (propertize "Find a presentation" 'face 'bold) "\n")
      (insert "  PowerPoint, Org, Slidev and PDF\n"
              "  Plain decks can use these names\n  Talk.slides.org  ·  Talk.slidev.md\n\n")
      (workbench-insert-groups
       (append '("RET  Open" "TAB  Expand or fold" "h/l  Parent or child" "j/k  Move"
                 "t  Tree or list" "u  Include unmarked documents" "!  Simplified slide, i details")
               (when (workbench-view-graphics-p) '("g  Full PowerPoint or Slidev layout with approval"))
               (when (and workbench-slide-thumbnails--source (workbench-view-graphics-p))
                 '("T  Thumbnails"))
               '("/  Match name and path" "f  Filter folder" "c  Clear" "s  Sort files"
                 "i  Details" "o  Open file" "a  Add folder" "D  Forget folder"
                 "r  Rescan" "R  Scan one source" "[ / ]  Page")
               (if (workbench-view-text-only-p) '("SPC e t  Theme") '("C-c v  Toggle Canvas"))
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

(defun workbench-slide-library--format (file)
  (let ((ext (downcase (or (file-name-extension file) ""))))
    (pcase ext ((or "md" "markdown") "Slidev") ("org" "Org") (_ (upcase ext)))))

(defun workbench-slide-library--line (row)
  "Build a single selectable row or headings for a nil ROW."
  (let* ((w workbench-slide-library--width)
         (path (plist-get row :path))
         (root (plist-get row :root))
         (type (>= w 48)) (date (>= w 65)) (size (>= w 99))
         (room (- w 2 (if type 7 0) (if date 13 0) (if size 10 0)))
         (folder (if (< room 25) 0 (floor (* room 0.45))))
         (title (- room folder))
         (name (cond ((not path) "Presentation") (type (file-name-base path))
                     (t (file-name-nondirectory path))))
         (location (when path (workbench-slide-library--location
                               (directory-file-name (file-name-directory path)) root)))
         (head (lambda (key) (if (eq workbench-slide-library--sort key)
                                 'font-lock-keyword-face 'shadow))))
    (concat
     "  "
     (when type
       (workbench-slide-library--cell (if path (workbench-slide-library--format path) "Type")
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

(defun workbench-slide-library--symbol (folder open path)
  "Add a format-specific glyph only when this frame can display it."
  (when (and workbench-slide-library--icons (>= workbench-slide-library--width 30))
    (let* ((name (if folder (if open "nf-md-folder_open_outline" "nf-md-folder_outline")
                   (pcase (workbench-slide-library--format path)
                     ("Org" "nf-md-file_document_outline")
                     ("Slidev" "nf-md-presentation")
                     ("PDF" "nf-md-file_pdf_box")
                     (_ "nf-md-file_powerpoint_outline"))))
           (icon (workbench-icon 'nerd-icons-mdicon name)))
      (when (and (not (string-empty-p icon)) (char-displayable-p (aref icon 0)))
        ;; Keep the icon's font family when applying the theme colour.
        (let ((text (concat icon " ")))
          (add-face-text-property 0 (length icon)
                                  (if folder 'font-lock-keyword-face 'font-lock-constant-face)
                                  nil text)
          text)))))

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
                              (workbench-slide-library--symbol folder open path)))
                 (t ""))))
         (title (cond ((not row) (if (workbench-slide-library--tree-p) "Folders and decks" "Presentations"))
                      (folder (if root (abbreviate-file-name (directory-file-name path))
                                (file-name-nondirectory (directory-file-name path))))
                      (page (concat (when (plist-get row :notice) "! ") (plist-get row :title)))
                      ((not details) (file-name-nondirectory path))
                      (t (file-name-base path))))
         (extra (cond ((null row) "Contents")
                      (folder (let ((n (plist-get row :count))) (format "%d deck%s" n (if (= n 1) "" "s"))))
                      (page "")
                      ((and open workbench-slide-library--pages)
                       (let ((n (length workbench-slide-library--pages)))
                         (format "%d slide%s" n (if (= n 1) "" "s"))))
                      (t (workbench-slide-library--format path))))
         (file (and row (not kind))))
    (concat
     (make-string lead ?\s) prefix
     (workbench-slide-library--cell
      title (- body (string-width prefix))
      (cond ((null row) 'shadow) (folder 'bold) ((plist-get row :notice) 'warning)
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

(defun workbench-slide-library--selection ()
  "Return the selected path, or (PATH . PAGE) for a slide within a deck."
  (workbench-slide-library--key (workbench-slide-library--at-point)))

(defun workbench-slide-library--empty ()
  (cond
   ((null workbench-slide-library--roots)
    (insert "\n  " (propertize "Where do you keep your slides?" 'face 'bold)
            "\n\n  a  Add a local folder to this profile.\n  o  Open a deck without adding its folder.\n"
            "\n  Find PowerPoint, Org, Slidev and PDF decks in this folder and its subfolders.\n"))
   ((eq workbench-slide-library--status 'scanning) nil)
   ((and workbench-slide-library--status (not workbench-slide-library--rows))
    (insert "\n  Check folder access and press r to retry.\n"))
   (t (insert (if workbench-slide-library--rows
                  "\n  No matches. Press c to clear filters.\n"
                "\n  No presentations found. Use a to add a folder or r to rescan.\n"))
      (unless workbench-slide-library--unmarked
        (insert "  u  Include unmarked Org, Markdown and PDF files.\n")))))

(defun workbench-slide-library--render (&optional select)
  "Keep selection and scroll across redraws. SELECT a row key or zero-based index.
Only format one page of matches, even when thousands of decks are indexed."
  (workbench-slide-library--check-buffer)
  (let* ((inhibit-read-only t)
         ;; A terminal daemon can report private-use glyphs as displayable
         ;; even though a graphical client lacks the actual symbols font.
         (workbench-slide-library--icons
          (and (workbench-view-graphics-p) (bound-and-true-p nerd-icons-font-family)
               (find-font (font-spec :family nerd-icons-font-family)
                          (window-frame (workbench-view-window (current-buffer))))))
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

(defun workbench-slide-library-help ()
  (interactive)
  (workbench-slide-library--check-buffer)
  (setq workbench-slide-library--help (not workbench-slide-library--help))
  (workbench-slide-library--render))

(provide 'workbench-slides-library-view)
;;; slides-library-view.el ends here
