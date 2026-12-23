;;; workflows/project-dashboard-paint.el --- Project Canvas summary -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'subr-x)
(declare-function workbench-panel-insert "dashboard-canvas")
(declare-function workbench-panel-hit "dashboard-canvas")
(declare-function workbench-canvas-label-at "../tools/canvas-ui")
(declare-function workbench-canvas-box "../tools/canvas-ui")
(declare-function magit-status "ext:magit-status")

(defun workbench--dashboard-sync (git)
  "Describe GIT's local tracking refs without implying a recent fetch."
  (let ((ahead (plist-get git :ahead)) (behind (plist-get git :behind))
        (upstream (plist-get git :upstream)))
    (cond ((not upstream) "No upstream configured")
          ((not (plist-get git :compared)) "Tracking comparison unavailable")
          ((and (zerop ahead) (zerop behind)) (concat "Even with " upstream))
          (t (format "%d behind    %d ahead    %s" behind ahead upstream)))))

(defun workbench--dashboard-paint-git (brush git x y w)
  "Draw the actionable GIT card on BRUSH at X, Y within W."
  (let* ((left (+ x 15)) (content (- w 30))
         (state (plist-get git :state))
         (unknown (or (null git) (eq state 'unknown))))
    (workbench-canvas-box brush x y w 110 :panel 9)
    (workbench-canvas-label-at brush 0 "Working tree" left (+ y 18) (- content 65) :muted)
    (when git
      (workbench-canvas-label-at brush 0 "Git  [g]" left (+ y 18) content :accent 'right)
      (workbench-panel-hit x y w 110 (lambda () (call-interactively #'magit-status))))
    (if unknown
        (workbench-canvas-label-at brush 3 (if git "Git status unavailable" "No Git checkout")
                                   left (+ y 55) content (if git :warn :muted))
      (workbench-canvas-label-at brush 3 (plist-get git :branch) left (+ y 42) content :fg)
      (workbench-canvas-label-at
       brush 1 (if (eq state 'clean) "Clean"
                 (format "%d modified    %d untracked"
                         (plist-get git :modified) (plist-get git :untracked)))
       left (+ y 66) content (if (eq state 'clean) :good :warn))
      (workbench-canvas-label-at brush 0 (workbench--dashboard-sync git) left (+ y 90) content
                                 (if (> (plist-get git :behind) 0) :warn :muted)))))

(defun workbench--dashboard-paint-types (brush types size x y w)
  "Show file extension shares from TYPES and tracked SIZE at X, Y within W."
  (let* ((total (apply #'+ (mapcar #'cdr types)))
         (left (+ x 15)) (content (- w 30)) (col (/ content 3))
         (offset 0))
    (workbench-canvas-box brush x y w 110 :panel 9)
    (workbench-canvas-label-at brush 0 "By extension" left (+ y 18) 95 :muted)
    (when size
      (workbench-canvas-label-at
       brush 0 (concat (format "%d tracked" (plist-get size :files))
                       (when (> (or (plist-get size :lines) 0) 0)
                         (format "    %d lines" (plist-get size :lines))))
       (+ left 98) (+ y 18) (- content 98) :fg 'right))
    (if (zerop total)
        (workbench-canvas-label-at brush 1 "No extension data" left (+ y 55) content :muted)
      (cl-loop for (ext . count) in types for i from 0
               for colour in '(:accent :good :warn :muted :bad :line)
               for old = offset
               for x1 = (round (* content old) total)
               for x2 = (round (* content (cl-incf offset count)) total)
               for local = (+ left (* col (% i 3)))
               for middle = (+ y 64 (* 23 (/ i 3)))
               do
               (when (> x2 x1)
                 (workbench-canvas-box brush (+ left x1) (+ y 36) (- x2 x1) 7 colour))
               (workbench-canvas-box brush local (- middle 3) 7 7 colour 2)
               (workbench-canvas-label-at
                brush 0 (format "%s %d%%" (if (equal ext "Other") ext (concat "." ext))
                                (round (* 100 count) total))
                (+ local 12) middle (- col 15) :fg)))))

(defun workbench--dashboard-paint (brush width data top)
  "Use BRUSH to draw DATA, placing cards at TOP in logical WIDTH."
  (let* ((overview (plist-get data :overview))
         (types (plist-get data :languages))
         (size (plist-get overview :size))
         (show-types (or types size))
         (side (and show-types (>= width 650)))
         (left (if side (/ (- width 14) 2) (- width 4))))
    (workbench-canvas-label-at brush 2 (plist-get overview :name) 5 22 (- width 138) :fg)
    (when-let* ((time (plist-get data :collected-at)))
      (workbench-canvas-label-at brush 0 (format-time-string "Local scan  %H:%M" time)
                                 (- width 135) 22 130 :muted 'right))
    (workbench-canvas-label-at brush 0 (plist-get overview :path) 5 47 (- width 10) :muted)
    (when-let* ((desc (plist-get overview :description)))
      (workbench-canvas-label-at brush 1 desc 5 70 (- width 10) :fg))
    (workbench--dashboard-paint-git brush (plist-get data :git) 2 top left)
    (when show-types
      (workbench--dashboard-paint-types brush types size
                                        (if side (+ left 12) 2)
                                        (if side top (+ top 119))
                                        (if side (- width left 14) left)))))

(defun workbench--dashboard-panel (data)
  "Insert an optional summary with the native text equivalent of DATA."
  (let* ((overview (plist-get data :overview))
         (top (if (plist-get overview :description) 93 69))
         (git (plist-get data :git))
         (types (or (plist-get data :languages) (plist-get overview :size))))
    (workbench-panel-insert
     (lambda (width) (+ top 126 (if (and types (< width 650)) 119 0)))
     (lambda (brush width) (workbench--dashboard-paint brush width data top))
     (string-join (delq nil (list (plist-get overview :name) (plist-get overview :path)
                                  (plist-get overview :description) (plist-get git :branch)
                                  (and git (symbol-name (plist-get git :state)))))
                  "  "))))

(provide 'workbench-project-dashboard-paint)
;;; project-dashboard-paint.el ends here
