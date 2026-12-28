;;; knot-widgets.el --- Text controls shared by KNOT pages -*- lexical-binding: t; -*-

(require 'button)
(require 'subr-x)
(require 'workbench-display
         (expand-file-name "../tools/display" (file-name-directory (macroexp-file-name))))

(declare-function workbench-canvas-mix "../tools/canvas-draw")
(declare-function workbench-knot--colour "knot-canvas")

(defun workbench-knot--accent ()
  (or (face-foreground 'font-lock-function-name-face nil t)
      (face-foreground 'default nil t)))

(defun workbench-knot--tone (face amount)
  "Mix a theme colour into the editor background in graphical buffers."
  (format "#%06x" (logand #xffffff
                          (workbench-canvas-mix (workbench-knot--colour 'default t)
                                                (workbench-knot--colour face) amount))))

(defun workbench-knot--chip-face (active &optional header)
  (if (workbench-view-graphics-p)
      (let* ((bg (cond (active (workbench-knot--tone 'font-lock-function-name-face 0.14))
                       (header (face-background 'header-line nil t))
                       (t (workbench-knot--tone 'default 0.08))))
             (colour (if active (workbench-knot--accent) (face-foreground 'default nil t))))
        (list :foreground colour :background bg :weight (if active 'bold 'normal)
              :box (list :color bg :line-width (if header '(8 . 8) '(6 . 4)))))
    (if active 'highlight 'bold)))

(defun workbench-knot--link (label action &optional face hint)
  "Insert a native button. Tab navigation handles the opaque ACTION payload."
  (insert-text-button label 'type 'workbench-knot-link 'workbench-knot-action action
                      'face (or face 'font-lock-function-name-face) 'help-echo (or hint label)))

(defun workbench-knot--row-button (start action hint)
  "Turn the styled text after START into one continuous mouse and TAB target."
  (add-face-text-property start (point) 'default t)
  (make-text-button start (point) 'type 'workbench-knot-link 'workbench-knot-action action
                    'mouse-face 'highlight 'pointer 'hand 'help-echo hint))

(defun workbench-knot--rule ()
  "Keep rows separate without imposing a colour scheme or fixed pixel width."
  (when (workbench-view-graphics-p)
    (insert "   " (propertize " " 'display '(space :align-to (- right 3))
                                'face (list :strike-through (workbench-knot--tone 'default .14)))))
  (insert "\n"))

(defun workbench-knot--chip (label action &optional active hint)
  (workbench-knot--link (concat " " label " ") action (workbench-knot--chip-face active) hint))

(defun workbench-knot--one-line (text width &optional keep-end)
  "Fit TEXT on one line. KEEP-END distinguishes long titles with a shared prefix."
  (let* ((flat (replace-regexp-in-string "[ \t\n\r]+" " " text))
         (room (max 3 width))
         (size (and keep-end (string-width flat))))
    (if (and keep-end (>= room 8) (> size room))
        (let* ((tail (min 14 (max 3 (/ room 3))))
               (start (if (and (string-match " [^ ]+\\'" flat)
                               (<= (string-width (match-string 0 flat)) tail))
                          (- size (string-width (match-string 0 flat)))
                        (- size tail)))
               (end (truncate-string-to-width flat size start)))
          (concat (string-trim-right
                   (truncate-string-to-width flat (- room (string-width end) (string-width "…"))))
                  "…" end))
      (truncate-string-to-width flat room nil nil "…"))))

(defun workbench-knot--right-gap (width)
  (propertize " " 'display (list 'space :align-to (list '- 'right width))))

(defun workbench-knot--page-title (label &optional count)
  (insert "\n   " (propertize label 'face
                              (if (workbench-view-graphics-p)
                                  '(:inherit variable-pitch :height 1.58 :weight bold)
                                'workbench-dashboard-title)))
  (when count (insert "    " (propertize count 'face 'shadow)))
  (insert "\n\n"))

(defun workbench-knot--side-link (label action active &optional indent)
  (let* ((left (+ 2 (or indent 0)))
         (width (max 10 (- (window-body-width) left 4)))
         (title (workbench-knot--one-line label width t)))
    (insert (make-string left ?\s))
    (workbench-knot--link
     (concat (if active "› " "  ") title (make-string (max 0 (- width (string-width title))) ?\s))
     action (if active (workbench-knot--chip-face t) 'default) label)
    (insert "\n")))

(defun workbench-knot--pager (offset total length topic)
  (when (> total length)
    (insert "\n   ")
    (when (> offset 0) (workbench-knot--chip "‹ Previous" (append topic '(-1))))
    (insert (format "    %d–%d of %d    " (1+ offset) (min total (+ offset length)) total))
    (when (< (+ offset length) total) (workbench-knot--chip "Next ›" (append topic '(1))))
    (insert "\n")))

(defun workbench-knot--heading (title)
  (insert "\n   " (propertize title 'face '(:inherit font-lock-function-name-face :height 0.9
                                          :weight bold)) "\n\n"))

(provide 'workbench-knot-widgets)
;;; knot-widgets.el ends here
