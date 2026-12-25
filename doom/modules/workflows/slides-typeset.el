;;; workflows/slides-typeset.el --- Shared presentation text layout -*- lexical-binding: t; -*-

;; Charts and ordinary pages share the same rules for missing glyphs and
;; long words.  Both can decline a layout and defer to the text viewer.
(require 'cl-lib)
(require 'seq)
(declare-function workbench-canvas-brush-fonts "../tools/canvas-ui" (brush) t)
(declare-function workbench-canvas-brush-scale "../tools/canvas-ui" (brush) t)
(declare-function workbench-canvas-measure "../tools/canvas-ui")
(declare-function workbench-canvas-label-at "../tools/canvas-ui")
(declare-function workbench-canvas-wrap "../tools/canvas-draw")

(defun workbench-slides--lines (brush style text width)
  "Wrap TEXT in STYLE at WIDTH or request native text for a missing glyph."
  (let* ((face (nth style (workbench-canvas-brush-fonts brush)))
         (font (car face))
         (glyphs (plist-get font :glyphs))
         (width (floor (* width (workbench-canvas-brush-scale brush)))))
    (unless (cl-every (lambda (ch) (or (memq ch '(?\t ?\n)) (gethash ch glyphs))) text)
      (throw 'text nil))
    ;; Move a whole word to the following line or try smaller type. A
    ;; word broken at an arbitrary letter is particularly hard to read.
    (when (seq-some (lambda (word) (> (workbench-canvas-measure face word) width))
                    (split-string text "[ \t\n]+" t))
      (throw 'text nil))
    (workbench-canvas-wrap font text width (1+ (length text)) (cdr face))))

(defun workbench-slides--balance (brush style text width)
  "Tighten a short paragraph until lines have similar visual weight."
  (let* ((lines (workbench-slides--lines brush style text width))
         (count (length lines)))
    (when (<= 2 count 5)
      (cl-loop for percent downfrom 96 to 64 by 4
               for candidate = (catch 'text
                                 (workbench-slides--lines brush style text (* width percent 0.01)))
               while (= (length candidate) count)
               do (setq lines candidate)))
    lines))

(defun workbench-slides--label (brush style text x y width colour &optional align)
  (let ((lines (workbench-slides--lines brush style text width)))
    (when (cdr lines) (throw 'text nil))
    (workbench-canvas-label-at brush style (car lines) x y width colour align)))

(provide 'workbench-slides-typeset)
;;; slides-typeset.el ends here
