;;; workflows/slides-thumbnails.el --- Visible slide previews in the tree -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'image)
(require 'seq)
(require 'subr-x)
(declare-function workbench-view-text-only-p "../tools/display")
(declare-function workbench-view-graphics-p "../tools/display")
(declare-function workbench-view-check-graphics "../tools/display")
(declare-function image-size "ext:image.c" (spec &optional pixels frame) t)
(declare-function image-flush "ext:image.c" (spec &optional frame) t)
(defvar workbench-slide-library--page-starts)
(defvar workbench-slide-library--width)
(declare-function workbench-slide-library--check-buffer "slides-library")
(declare-function workbench-slide-library--pair "slides-library-preview")
(declare-function workbench-slide-library--render "slides-library-view")
(declare-function workbench-async-run "../tools/async-eval")
(declare-function workbench-async-cancel "../tools/async-eval")

(defcustom workbench-slide-library-thumbnails t
  "Show small previews beside slide titles in graphical libraries."
  :type 'boolean :group 'workbench)

(defvar-local workbench-slide-thumbnails--source nil "Directory of the viewer's verified PDF.")
(defvar-local workbench-slide-thumbnails--size nil "Reserved columns, pixel width and height.")
(defvar-local workbench-slide-thumbnails--timer nil)
(defvar-local workbench-slide-thumbnails--job nil "Private output folder of the current batch.")
(defvar-local workbench-slide-thumbnails--cache nil "Recent page numbers and small PNGs.")
(defconst workbench-slide-thumbnails--limit 48)

(defun workbench-slide-thumbnails--flush (image)
  "Release the native image as well as the Lisp cache entry."
  (when (and (eq (car-safe image) 'image) (fboundp 'image-flush))
    (image-flush image t)))

(defun workbench-slide-thumbnails--stop ()
  (when workbench-slide-thumbnails--timer
    (cancel-timer workbench-slide-thumbnails--timer)
    (setq workbench-slide-thumbnails--timer nil))
  (when workbench-slide-thumbnails--job
    (workbench-async-cancel 'slides-thumbnails)
    (ignore-errors (delete-directory workbench-slide-thumbnails--job t))
    (setq workbench-slide-thumbnails--job nil)))

(defun workbench-slide-thumbnails--reset (&optional source)
  "Release the previous outline.  Only the viewer can supply SOURCE."
  (workbench-slide-thumbnails--stop)
  (dolist (entry workbench-slide-thumbnails--cache)
    (workbench-slide-thumbnails--flush (cdr entry)))
  (setq workbench-slide-thumbnails--cache nil workbench-slide-thumbnails--source source
        workbench-slide-thumbnails--size nil))

(defun workbench-slide-library-toggle-thumbnails ()
  "Switch this library between thumbnails and compact slide titles."
  (interactive)
  (workbench-view-check-graphics)
  (let ((library (if (derived-mode-p 'workbench-slides-mode)
                     (if-let* ((pair (workbench-slide-library--pair)))
                         (window-buffer (car pair))
                       (user-error "Expand a PowerPoint in the library first"))
                   (current-buffer))))
    (with-current-buffer library
      (workbench-slide-library--check-buffer)
      (setq-local workbench-slide-library-thumbnails (not workbench-slide-library-thumbnails))
      (workbench-slide-library--render))))

(defun workbench-slide-thumbnails--layout ()
  "Reserve a title and slide number even in the preview sidebar."
  (when-let* ((workbench-slide-library-thumbnails)
              (workbench-slide-thumbnails--source)
              ((>= workbench-slide-library--width 28))
              (windows (get-buffer-window-list (current-buffer) nil 'visible))
              ((cl-every (lambda (win) (workbench-view-graphics-p (window-frame win))) windows))
              ((image-type-available-p 'png)))
    (let* ((cols (max 8 (min 16 (/ workbench-slide-library--width 4))))
           (unit (cl-loop for win in windows minimize (window-font-width win)))
           (width (min 176 (* cols unit))))
      (list cols width (round (* 9 width) 16)))))

(defun workbench-slide-thumbnails--image (data)
  "Scale DATA to the current cell, centring portrait and 4:3 pages."
  (pcase-let* ((`(,_ ,w ,h) workbench-slide-thumbnails--size)
               (image (create-image data 'png t :scale 1 :max-width w :max-height h
                                    :transform-smoothing t :ascent 'center :margin '(0 . 3)))
               (size (image-size image t (window-frame (workbench-view-window (current-buffer)))))
               (x (/ (- w (car size)) 2)) (y (/ (- (+ h 6) (cdr size)) 2)))
    ;; Do not mutate a spec already held in Emacs's native image cache.
    (unless (and (zerop x) (zerop y))
      (image-flush image t)
      (setf (image-property image :margin) (cons (max 0 x) (+ 3 (max 0 y)))))
    (and (>= x 0) (>= y 0) image)))

(defun workbench-slide-thumbnails--display (page)
  "Reuse PAGE's PNG on resize.  Reserve its footprint while loading."
  (pcase-let ((`(,_ ,w ,h) workbench-slide-thumbnails--size))
    (if-let* ((entry (assq page workbench-slide-thumbnails--cache)))
        (let ((image (cdr entry)))
          (when (and (consp image) (/= w (image-property image :max-width)))
            (workbench-slide-thumbnails--flush image)
            (setcdr entry (ignore-errors (workbench-slide-thumbnails--image (image-property image :data)))))
          (or (cdr entry) " "))
      `(space :width (,w) :height (,(+ h 6)) :ascent 58))))

(defun workbench-slide-thumbnails--cell (page)
  "A single native display run on PAGE's normal, clickable text row."
  (propertize (make-string (car workbench-slide-thumbnails--size) ?\s)
              'slide-library-thumbnail t
              'display (workbench-slide-thumbnails--display page)))

(defun workbench-slide-thumbnails--put (index)
  "Update one thumbnail in place, without moving any cursor or window."
  (when-let* ((workbench-slide-thumbnails--size)
              (start (gethash index workbench-slide-library--page-starts))
              (pos (text-property-any start (save-excursion (goto-char start) (line-end-position))
                                      'slide-library-thumbnail t)))
    (with-silent-modifications
      (put-text-property pos (+ pos (car workbench-slide-thumbnails--size))
                         'display (workbench-slide-thumbnails--display index)))))

(defun workbench-slide-thumbnails--visible ()
  "Return only page indices in a visible library viewport."
  (let ((ranges (cl-loop for win in (get-buffer-window-list (current-buffer) nil 'visible)
                         collect (cons (window-start win) (window-end win t))))
        pages)
    (maphash (lambda (index pos)
               (when (seq-some (lambda (range) (and (<= (car range) pos) (< pos (cdr range)))) ranges)
                 (push index pages)))
             workbench-slide-library--page-starts)
    (seq-take (sort pages #'<) workbench-slide-thumbnails--limit)))

(defun workbench-slide-thumbnails--read (file)
  "Read one small Poppler result.  Never retain the full-size page raster."
  (when (and file (file-regular-p file) (not (file-symlink-p file))
             (< 0 (file-attribute-size (file-attributes file)) (* 512 1024)))
    (with-temp-buffer
      (set-buffer-multibyte nil)
      (insert-file-contents-literally file)
      (when (looking-at-p "\x89PNG\r\n\x1a\n") (buffer-string)))))

(defun workbench-slide-thumbnails--fallback ()
  "Keep full titles and navigation after a renderer failure.  Reopen to retry."
  (workbench-slide-thumbnails--reset)
  (workbench-slide-library--render))

(defun workbench-slide-thumbnails--receive (job pages status)
  "Install PAGES from JOB only if this batch still owns the outline."
  ;; A theme switch can beat the deferred resize by one process reply.
  (when (and (eq job workbench-slide-thumbnails--job) (workbench-view-text-only-p))
    (workbench-slide-thumbnails--stop))
  (when (eq job workbench-slide-thumbnails--job)
    (setq workbench-slide-thumbnails--job nil)
    (unwind-protect
        (let ((files (when (eq status 0)
                       (ignore-errors (directory-files job t "\\`page-[0-9]+\\.png\\'")))))
          (if (not files) (workbench-slide-thumbnails--fallback)
            (dolist (index pages)
              ;; Poppler pads page numbers to the number of digits in the deck.
              (let* ((pattern (format "-0*%d\\.png\\'" (1+ index)))
                     (file (seq-find (lambda (f) (string-match-p pattern f)) files))
                     (image (ignore-errors
                              (when-let* ((data (workbench-slide-thumbnails--read file)))
                                (workbench-slide-thumbnails--image data)))))
                ;; A nil result records a failed page.  Scrolling must not retry it.
                (push (cons index image) workbench-slide-thumbnails--cache)
                (workbench-slide-thumbnails--put index)))))
      (ignore-errors (delete-directory job t)))
    (workbench-slide-thumbnails--schedule)))

(defun workbench-slide-thumbnails--request (pages)
  "Render a short contiguous run of PAGES separately from the large preview."
  (let* ((owner (current-buffer))
         (default-directory (file-name-as-directory workbench-slide-thumbnails--source))
         (job (make-temp-file (expand-file-name "thumbs-" default-directory) t)))
    (setq workbench-slide-thumbnails--job job)
    (workbench-async-run
     'slides-thumbnails
     (list "pdftoppm" "-f" (number-to-string (1+ (car pages)))
           "-l" (number-to-string (1+ (car (last pages)))) "-scale-to" "320"
           "-png" "deck.pdf" (expand-file-name "page" job))
     (lambda (status _output)
       (when (buffer-live-p owner)
         (with-current-buffer owner
           (workbench-slide-thumbnails--receive job pages status))))
     :timeout 12 :limit 32768 :label "Slide thumbnails" :private t)))

(defun workbench-slide-thumbnails--reserve (count visible)
  "Free COUNT slots, evicting only the oldest pages outside VISIBLE."
  (let ((excess (- (+ count (length workbench-slide-thumbnails--cache))
                   workbench-slide-thumbnails--limit)))
    (when (> excess 0)
      (dolist (entry (reverse workbench-slide-thumbnails--cache))
        (when (and (> excess 0) (not (memq (car entry) visible)))
          (workbench-slide-thumbnails--flush (cdr entry))
          (setq workbench-slide-thumbnails--cache (delq entry workbench-slide-thumbnails--cache))
          (workbench-slide-thumbnails--put (car entry))
          (cl-decf excess))))))

(defun workbench-slide-thumbnails--update ()
  "Prioritise the latest viewport and avoid retrying failed pages on redisplay."
  (when (and workbench-slide-thumbnails--size (not workbench-slide-thumbnails--job)
             (not (workbench-view-text-only-p)))
    (let* ((visible (workbench-slide-thumbnails--visible))
           (missing (seq-remove (lambda (n) (assq n workbench-slide-thumbnails--cache)) visible))
           (pages (cl-loop for n in (seq-take missing 8) for expected from (or (car missing) 0)
                           while (= n expected) collect n)))
      (when pages
        (workbench-slide-thumbnails--reserve (length pages) visible)
        (condition-case nil
            (workbench-slide-thumbnails--request pages)
          (file-error (workbench-slide-thumbnails--fallback)))))))

(defun workbench-slide-thumbnails--schedule (&rest _)
  "Coalesce scroll and resize notifications.  Never run Poppler in redisplay."
  (cond
   ((not (and (not (workbench-view-text-only-p))
              workbench-slide-thumbnails--size workbench-slide-library--page-starts
              (> (hash-table-count workbench-slide-library--page-starts) 0)))
    (workbench-slide-thumbnails--stop))
   ((not (or workbench-slide-thumbnails--timer workbench-slide-thumbnails--job))
    (let ((owner (current-buffer)))
      (setq workbench-slide-thumbnails--timer
            (run-at-time 0.06 nil
                         (lambda ()
                           (when (buffer-live-p owner)
                             (with-current-buffer owner
                               (setq workbench-slide-thumbnails--timer nil)
                               (workbench-slide-thumbnails--update))))))))))

(provide 'workbench-slides-thumbnails)
;;; slides-thumbnails.el ends here
