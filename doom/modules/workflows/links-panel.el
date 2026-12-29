;;; links-panel.el --- Responsive Canvas heading and native action rows -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'workbench-dashboard-canvas
         (expand-file-name "dashboard-canvas" (file-name-directory (macroexp-file-name))))
(require 'workbench-canvas-path
         (expand-file-name "../tools/canvas-path" (file-name-directory (macroexp-file-name))))

(defvar-local workbench-links--data nil)
(defvar-local workbench-links--positions nil)
(defvar-local workbench-links--columns nil)
(defvar-local workbench-links--overlay nil)

(defun workbench-links--highlight ()
  "Mark a whole logical item without replacing its semantic foregrounds."
  (when (and (derived-mode-p 'workbench-links-mode) (eq (window-buffer) (current-buffer)))
    (let* ((key (workbench-links--id))
           (pos (cdr (assoc key workbench-links--positions))))
      (unless (overlayp workbench-links--overlay)
        (setq workbench-links--overlay (make-overlay 1 1 nil t))
        (overlay-put workbench-links--overlay 'priority 32))
      (if (not pos) (delete-overlay workbench-links--overlay)
        (let* ((end (next-single-property-change pos 'workbench-row nil (point-max)))
               (face (if (workbench-view-graphics-p)
                         (list :background
                               (format "#%06x" (logand #xffffff (plist-get (workbench-canvas-palette) :focus)))
                               :extend t)
                       'highlight)))
          (overlay-put workbench-links--overlay 'face face)
          (move-overlay workbench-links--overlay pos (min (1+ end) (point-max))))))))

(defun workbench-links--badge (brush personal)
  (workbench-canvas-box brush 19 22 52 52 :focus 14)
  (if personal
      (progn
        (workbench-canvas-box brush 31 36 4 24 :good 2)
        (workbench-canvas-path brush :accent [[41 35] [61 48] [41 61]]))
    (workbench-canvas-segment brush 34 49 55 37 2 :accent)
    (workbench-canvas-segment brush 34 49 55 61 2 :accent)
    (workbench-canvas-disc brush 34 49 6 :accent)
    (workbench-canvas-disc brush 55 37 5 :good)
    (workbench-canvas-disc brush 55 61 5 :fg)))

(defun workbench-links--paint (brush width)
  "Paint a short heading. File names, actions and evidence remain searchable."
  (let* ((small (< width 880))
         (cell (if small (/ (- width 30) 3) 136))
         (x0 (if small 15 (- width (* 3 cell) 14)))
         (y0 (if small 115 51))
         (room (- (if small width x0) 102))
         (data workbench-links--data))
    (workbench-canvas-box brush 3 4 (- width 6) (if small 151 96) :panel 12)
    (workbench-links--badge brush (eq (plist-get data :kind) 'personal))
    (workbench-canvas-label-at brush 0 (plist-get data :eyebrow) 88 26 room :accent)
    (workbench-canvas-label-at brush 2 (plist-get data :title) 88 51 room :fg)
    (workbench-canvas-label-at brush 1 (plist-get data :caption) 88 77 room :muted)
    (cl-loop for (n label) in (plist-get data :stats)
             for x from x0 by cell for index from 0
             do (when (or (not small) (> index 0))
                  (workbench-canvas-box brush x (- y0 17) 1 42 :line))
             (workbench-canvas-label-at brush 2 (number-to-string n)
                                        x (- y0 7) cell :fg 'centre)
             (workbench-canvas-label-at brush 0 label x (+ y0 17) cell :muted 'centre))))

(defun workbench-links--fit (s width &optional face)
  (let* ((text (replace-regexp-in-string "[[:cntrl:]\u202a-\u202e\u2066-\u2069]" " "
                                         (substring-no-properties (or s ""))))
         (value (truncate-string-to-width text (max 1 width) nil nil "…")))
    (if face (propertize value 'face face) value)))

(defun workbench-links--title ()
  (let ((data workbench-links--data))
    (mapconcat #'identity
               (list (plist-get data :eyebrow) (plist-get data :title)
                     (plist-get data :caption)
                     (mapconcat (lambda (s) (format "%d %s" (car s) (cadr s)))
                                (plist-get data :stats) "   ·   ")) "   ")))

(defun workbench-links--heading ()
  (unless (workbench-panel-insert (lambda (w) (if (< w 880) 160 106))
                                  #'workbench-links--paint (workbench-links--title) t)
    (let ((data workbench-links--data) (columns (workbench-links--width)))
      (dolist (pair '((:eyebrow font-lock-keyword-face) (:title bold) (:caption shadow)))
        (insert "  " (workbench-links--fit (plist-get data (car pair)) columns (cadr pair)) "\n"))
      (insert "  " (workbench-links--fit
                    (mapconcat (lambda (s) (format "%d %s" (car s) (cadr s)))
                               (plist-get data :stats) "  ·  ") columns) "\n"))))

(defun workbench-links--two (left right width face1 face2)
  "Preserve important metadata at the right, stacking narrow lines."
  (let* ((hi (workbench-links--fit right (max 14 (/ width 2)) face2))
         (lo (workbench-links--fit left (- width (string-width hi) 2) face1)))
    (concat lo (make-string (max 1 (- width (string-width lo) (string-width hi))) ?\s) hi)))

(defun workbench-links--group (row)
  (cond ((plist-get row :possible) "Possible matches")
        ((eq 'project (plist-get row :kind)) (if (plist-get row :saved) "Saved steps" "Pinned projects"))
        (t "Saved links")))

(defun workbench-links--item (row columns n)
  (let* ((from (point))
         (id (plist-get row :id))
         (project (eq (plist-get row :kind) 'project))
         (label (pcase (plist-get row :kind)
                  ('source "Code") ('decision "Decision") ('test "Test") (_ (format "%02d" n))))
         (prefix (if project 7 13))
         (space (make-string prefix ?\s))
         (width (- columns prefix))
         (narrow (< width 74))
         (detail (plist-get row :detail)))
    (push (cons id from) workbench-links--positions)
    (insert "  " (propertize (format (if project "%-5s" "%-11s") label)
                             'face 'font-lock-keyword-face))
    (if (< width 40)
        (insert (workbench-links--fit (plist-get row :heading) width 'bold) "\n" space
                (workbench-links--fit (plist-get row :tag) width (plist-get row :tone)))
      (insert (workbench-links--two (plist-get row :heading) (plist-get row :tag)
                                     width 'bold (plist-get row :tone))))
    (insert "\n" space)
    (cond ((not (plist-get row :right))
           (insert (workbench-links--fit (plist-get row :left) width 'shadow)))
          (narrow
           (insert (workbench-links--fit (plist-get row :left) width 'font-lock-type-face)
                   "\n" space (workbench-links--fit (plist-get row :right) width 'shadow)))
          (t (insert (workbench-links--two (plist-get row :left) (plist-get row :right)
                                            width 'font-lock-type-face 'shadow))))
    (when detail (insert "\n" space (workbench-links--fit detail width 'shadow)))
    (add-text-properties from (point) (list 'workbench-row id 'mouse-face 'highlight
                                            'pointer 'hand 'rear-nonsticky t))
    (insert "\n\n")))

(defun workbench-links--id ()
  (or (get-text-property (point) 'workbench-row)
      (get-text-property (line-beginning-position) 'workbench-row)))

(defun workbench-links--goto (id)
  (goto-char (or (cdr (assoc id workbench-links--positions))
                 (cdar workbench-links--positions) (point-min))))

(defun workbench-links--width ()
  (max 18 (- (workbench-panel-columns (workbench-view-window (current-buffer)) 153) 5)))

(defun workbench-links--resize-p (window)
  (or (workbench-panel--changed window)
      (not (equal workbench-links--columns (workbench-links--width)))))

(defun workbench-links--render ()
  "Repaint a fixed model without scanning projects or reading documents."
  (let ((inhibit-read-only t) (data workbench-links--data)
        (selected (workbench-view-save-selections #'workbench-links--id))
        (starts (workbench-view-save-starts #'workbench-links--id))
        w group)
    (erase-buffer)
    (workbench-links--heading)
    (setq w (workbench-links--width)
          workbench-links--positions nil workbench-links--columns w)
    (when (plist-get data :warning)
      (insert "\n  " (workbench-links--fit (plist-get data :warning) w 'warning) "\n"))
    (when (plist-get data :focus)
      (insert "\n  " (workbench-links--fit (plist-get data :focus) w 'font-lock-type-face) "\n"))
    (cl-loop for row in (plist-get data :rows) for i from 1
             for name = (workbench-links--group row)
             do (unless (equal group name)
                  (unless group (insert "\n"))
                  (if workbench-panel--image
                      (workbench-panel-heading (upcase name) (+ w 3))
                    (insert "  " (workbench-links--fit (upcase name) w 'shadow) "\n"))
                  (insert "\n")
                  (setq group name))
             (workbench-links--item row w i))
    (insert "\n  " (workbench-links--fit (plist-get data :notice) w 'shadow) "\n")
    (setq workbench-links--positions (nreverse workbench-links--positions))
    (set-buffer-modified-p nil)
    (workbench-view-restore-selections selected #'workbench-links--goto)
    (workbench-links--highlight)
    (workbench-view-restore-starts
     starts (lambda (id) (if id (workbench-links--goto id) (goto-char (point-min)))))))
(provide 'workbench-links-panel)
;;; links-panel.el ends here
