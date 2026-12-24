;;; tools/canvas-type.el --- Resolution-independent Canvas text -*- lexical-binding: t; -*-

;; Keep the fast BDF path for UI controls. Large titles, body text and code
;; can instead request glyphs rasterized at the exact backing size.
(require 'cl-lib)
(unless (featurep 'workbench-canvas-path) (load! "canvas-path"))
(declare-function workbench-canvas-path-runs "canvas-path")
(declare-function workbench-canvas-face "canvas-ui")
(declare-function workbench-canvas-font "canvas-draw")
(defvar workbench-canvas-font-directory)

(defconst workbench-canvas--outline-files
  '((regular . "../open-sans/regular.json.gz") (bold . "../open-sans/bold.json.gz")
    (mono . "../mono/regular.json.gz")))
(defvar workbench-canvas--outlines nil "Immutable, lazily loaded font outlines by face.")
(defvar workbench-canvas--sizes nil "The last twelve raster sizes, most recently used first.")

(defun workbench-canvas--outlines (style)
  "Get trusted glyph data for STYLE. Decks cannot supply fonts or paths."
  (or (alist-get style workbench-canvas--outlines)
      (let ((file (expand-file-name (alist-get style workbench-canvas--outline-files)
                                    workbench-canvas-font-directory)))
        (with-temp-buffer
          (set-buffer-multibyte nil)
          (insert-file-contents-literally file)
          (zlib-decompress-region (point-min) (point-max))
          (goto-char (point-min))
          (setf (alist-get style workbench-canvas--outlines)
                (json-parse-buffer :array-type 'array))))))

(defun workbench-canvas--rasterize-glyph (font glyph)
  "Compute GLYPH's coverage runs once for this size of FONT."
  (aset glyph 1 (workbench-canvas-path-runs (aref glyph 2) (plist-get font :unit)
                                           (plist-get font :height))))

(defun workbench-canvas--outline-size (pixels style)
  "Expose the metrics of STYLE at PIXELS without drawing its glyphs."
  (let* ((data (workbench-canvas--outlines style))
         (unit (/ (float pixels) (aref data 0)))
         (rows (aref data 2))
         (glyphs (make-hash-table :test 'eql :size (length rows))))
    (mapc (lambda (row)
            (puthash (aref row 0) (vector (round (* unit (aref row 1))) nil (aref row 2))
                     glyphs)) rows)
    (cons (list :glyphs glyphs :unit unit :height (ceiling (* unit (aref data 1)))
                :depth 4 :rasterize #'workbench-canvas--rasterize-glyph) 1)))

(defun workbench-canvas-outline-face (pixels &optional style)
  "Return a brush face of PIXELS per em in STYLE (regular, bold or mono).
Fallback to packaged bitmap faces on builds without zlib or JSON.
The bounded cache is independent of deck contents and image size."
  (let* ((size (min 512 (max 1 (round pixels))))
         (style (or style 'regular))
         (key (cons size style))
         (entry (assoc key workbench-canvas--sizes)))
    (unless (assq style workbench-canvas--outline-files)
      (error "Unknown Canvas face %s" style))
    (if (and (fboundp 'json-parse-buffer) (fboundp 'zlib-available-p) (zlib-available-p))
        (progn
          (if entry
              (setq workbench-canvas--sizes (delq entry workbench-canvas--sizes))
            (setq entry (cons key (workbench-canvas--outline-size size style))))
          (push entry workbench-canvas--sizes)
          (when-let* ((last (nthcdr 11 workbench-canvas--sizes))) (setcdr last nil))
          (cdr entry))
      (if (eq style 'mono)
          (cons (workbench-canvas-font '8x16) (max 1 (round size 16)))
        (workbench-canvas-face size (eq style 'bold))))))

(provide 'workbench-canvas-type)
;;; canvas-type.el ends here
