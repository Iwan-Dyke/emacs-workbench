;;; workflows/slides-preview.el --- Static slide composition -*- lexical-binding: t; -*-

;; Only the public, passive slide model reaches this painter. It has no
;; knowledge of files, render tools, library state or interaction.
(require 'workbench-slides-typeset
         (expand-file-name "slides-typeset" (file-name-directory (macroexp-file-name))))
(require 'workbench-canvas-type
         (expand-file-name "../tools/canvas-type" (file-name-directory (macroexp-file-name))))
(require 'workbench-canvas-path
         (expand-file-name "../tools/canvas-path" (file-name-directory (macroexp-file-name))))

(defun workbench-slides--draw-object (brush item height)
  "Place one visible ITEM. Decline the entire drawing if its text would clip."
  (pcase-let* ((`[,x ,y ,w ,h] (plist-get item :box))
               (fill (workbench-slides--rgb (plist-get item :fill)))
               (kind (plist-get item :kind))
               (text (plist-get item :text)))
    (when fill
      (if (equal kind "ellipse")
          (workbench-canvas-disc brush (+ x (/ w 2)) (+ y (/ h 2)) (/ w 2) fill)
        (workbench-canvas-box brush x y w h fill (if (equal kind "roundRect") (/ (min w h) 6) 0))))
    (when text
      (let* ((size (plist-get item :size))
             (scale (workbench-canvas-brush-scale brush))
             (face (workbench-canvas-outline-face (* scale size) (when (plist-get item :bold) 'bold)))
             (bg (or fill (plist-get (workbench-canvas-brush-colours brush) :bg)))
             (ink (workbench-slides--ink-on bg (workbench-slides--rgb (plist-get item :ink))))
             (align (pcase (plist-get item :align) ("ctr" 'centre) ("r" 'right)))
             (mid (pcase (plist-get item :anchor)
                    ("ctr" (+ y (/ h 2)))
                    ("b" (- (+ y h) 5 (* 0.58 size)))
                    (_ (+ y 5 (* 0.61 size))))))
        (when (or (<= w 20) (< (* size scale) 10)
                  (not (<= (/ size 2) mid (- height (/ size 2)))))
          (throw 'text nil))
        (setf (workbench-canvas-brush-fonts brush) (list face))
        (workbench-slides--label brush 0 text (+ x 10) mid (- w 20) ink align)))))

(defun workbench-slides--draw-objects (surface page)
  "Keep source positions when the entire PAGE fits the measured SURFACE."
  (when-let* ((items (plist-get page :drawing)))
    (let* ((palette (workbench-slides--palette page))
           (unit (/ (workbench-canvas-surface-width surface) 1280.0))
           (height (/ (workbench-canvas-surface-height surface) unit))
           (brush (workbench-canvas-make-brush :surface surface :colours palette :scale unit)))
      (fillarray (workbench-canvas-surface-vec surface) (plist-get palette :bg))
      (catch 'text
        (seq-do (lambda (item) (workbench-slides--draw-object brush item height)) items)
        t))))

(defun workbench-slides--office-reading (brush page compact)
  "Reflow a public PowerPoint outline when original positions are unavailable."
  (let* ((title (plist-get page :title)) (body (plist-get page :body))
         (cover (equal (plist-get page :layout) "cover"))
         (height (/ (workbench-canvas-surface-height (workbench-canvas-brush-surface brush))
                    (workbench-canvas-brush-scale brush)))
         (heading (if compact 63 76)) (leading (if compact 44 56))
         (align (when cover 'centre)))
    (when (> (+ (length title) (length body)) 1400) (throw 'text nil))
    (let* ((head (workbench-slides--balance brush 2 title 1120))
           (lines (cl-loop for paragraph in (split-string body "\n" t)
                           append (workbench-slides--lines brush 1 paragraph 1120)))
           (space (+ (* heading (length head)) (if lines (+ 46 (* leading (length lines))) 0)))
           (y (if (or cover (not lines)) (/ (- height space) 2) 76)))
      (when (> (+ y space) (- height 54)) (throw 'text nil))
      (dolist (line head)
        (workbench-canvas-label-at brush 2 line 80 (+ y (/ heading 2)) 1120 :fg align)
        (cl-incf y heading))
      (unless cover (workbench-canvas-box brush 80 (+ y 19) 1120 2 :line))
      (cl-incf y 46)
      (dolist (line lines)
        (workbench-canvas-label-at brush 1 line 80 (+ y (/ leading 2)) 1120 :muted align)
        (cl-incf y leading)))))

(provide 'workbench-slides-preview)
;;; slides-preview.el ends here
