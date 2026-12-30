;;; workflows/slides-typeset.el --- Shared presentation text layout -*- lexical-binding: t; -*-

;; Charts and ordinary pages share the same rules for missing glyphs and
;; long words.  Both can decline a layout and defer to the text viewer.
(require 'cl-lib)
(require 'seq)
(require 'workbench-canvas-ui
         (expand-file-name "../tools/canvas-ui" (file-name-directory (macroexp-file-name))))

(defconst workbench-slides--ink
  '(:bg #xff0b1729 :fg #xfffff6e6 :muted #xffb5c9de :line #xff2b405b
    :accent #xffff845c :blue #xff69d7cd :selection #xff163348))

(defun workbench-slides--palette (page)
  "Use PAGE's literal solid fill and contrast-aware ink in the local preview."
  (let ((value (plist-get page :background)))
    (if (not (and (stringp value) (string-match-p (rx bos "#" (= 6 xdigit) eos) value)))
        workbench-slides--ink
      (let* ((bg (logior #xff000000 (string-to-number (substring value 1) 16)))
             (luminance
              (cl-loop for shift in '(16 8 0) for weight in '(0.2126 0.7152 0.0722)
                       for c = (/ (logand (ash bg (- shift)) 255) 255.0)
                       sum (* weight (if (< c 0.04045) (/ c 12.92)
                                       (expt (/ (+ c 0.055) 1.055) 2.4)))))
             (dark (< luminance 0.179))
             (fg (if dark #xffffffff #xff000000))
             (accent (cond ((< luminance 0.08) #xffffc071)
                           ((> luminance 0.5) #xff165d69)
                           (t fg))))
        (list :bg bg :fg fg :accent accent :blue accent
              :muted (workbench-canvas-mix bg fg 0.85)
              :selection (workbench-canvas-mix bg fg 0.08)
              :line (workbench-canvas-mix bg fg 0.24))))))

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
