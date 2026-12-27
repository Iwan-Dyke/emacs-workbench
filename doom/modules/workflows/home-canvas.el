;;; workflows/home-canvas.el --- Responsive rendering of destination data -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'seq)
(unless (featurep 'workbench-dashboard-canvas) (load! "dashboard-canvas"))
(unless (featurep 'workbench-canvas-path) (load! "../tools/canvas-path"))
(unless (featurep 'workbench-home-art) (load! "home-art"))
(declare-function workbench-home-banner "home-art")
(declare-function workbench-home-focus-art "home-art")
(declare-function workbench-canvas-brush-fonts "../tools/canvas-ui" (brush) t)
(declare-function workbench-canvas-measure "../tools/canvas-ui")
(declare-function workbench-panel-design "dashboard-design")
(declare-function workbench-panel-emblem "dashboard-design")
(declare-function workbench-panel-frame "dashboard-design")
(declare-function workbench-canvas-arc "../tools/canvas-path")
(declare-function workbench-canvas-box "../tools/canvas-ui")
(declare-function workbench-canvas-label-at "../tools/canvas-ui")
(declare-function workbench-canvas-face "../tools/canvas-ui")
(declare-function workbench-canvas-colour "../tools/canvas-ui")
(declare-function workbench-canvas-brush-colours "../tools/canvas-ui" (brush) t)
(declare-function workbench-canvas-make-brush "../tools/canvas-ui" (&rest args) t)
(declare-function workbench-canvas-brush-surface "../tools/canvas-ui" (brush) t)
(declare-function workbench-canvas-brush-scale "../tools/canvas-ui" (brush) t)
(declare-function workbench-canvas-disc "../tools/canvas-path")
(declare-function workbench-canvas-segment "../tools/canvas-path")
(declare-function workbench-canvas-mix "../tools/canvas-draw")
(declare-function workbench-panel-hit "dashboard-canvas")
(declare-function workbench-panel-insert "dashboard-canvas")
(declare-function workbench-panel-repaint "dashboard-canvas")
(defvar workbench-panel--layout)

(defun workbench-home-grid (width height count projects index)
  "Place COUNT tiles and PROJECTS shortcuts in WIDTH by HEIGHT.
Keep the row containing INDEX on screen, even if a large font or a small
frame requires another page. All measurements are logical Canvas pixels."
  (let* ((pad (max (if (< width 620) 14 32) (/ (- width 1240) 2)))
         (gap (if (> width 950) 16 10))
         (area (- width (* 2 pad)))
         (columns (cond ((>= area 836) 3) ((>= area 554) 2) (t 1)))
         (tall (>= height 748))
         (header (cond (tall 136) ((< height 500) 84) (t 108)))
         (foot (if tall 69 46))
         (shelf (cond ((> projects 0) (if tall 122 90)) ((< height 550) 0) (t 62)))
         (room (- height header foot shelf))
         (rows (max 1 (min (ceiling count columns) (floor (+ room gap) (+ 92 gap)))))
         (card (min 160 (- (floor (+ room gap) rows) gap)))
         (size (* rows columns))
         (start (* size (/ (min (max 0 (1- count)) index) size)))
         (end (min count (+ start size)))
         (bottom (+ header (* rows (+ card gap)) (- gap))))
    (list :width width :height (+ bottom shelf foot) :pad pad :area area :count count
          :top header :columns columns :gap gap :card card
          :tile-width (/ (- area (* gap (1- columns))) columns)
          :rows rows :start start :end end :size size :bottom bottom :shelf shelf)))

(defun workbench-home--ink (brush icon focus)
  (let* ((palette (workbench-canvas-brush-colours brush))
         (accent (plist-get palette :accent))
         (colour (if (workbench-panel-design brush)
                     (if focus accent (plist-get palette :instrument))
                   (pcase icon
                     ((or 'branch 'calendar) (plist-get palette :good))
                     ((or 'assistant 'graph)
                      (workbench-canvas-colour 'font-lock-constant-face :foreground accent))
                     ((or 'slides 'folder)
                      (workbench-canvas-colour 'font-lock-string-face :foreground accent))
                     (_ accent)))))
    (workbench-canvas-mix colour (plist-get palette :fg) 0.12)))

(defun workbench-home--icon (brush icon x y focus)
  "Draw a 36px tile glyph, avoiding any dependency on installed icon fonts."
  (let* ((design (workbench-panel-design brush))
         (ink (workbench-home--ink brush icon focus))
         (base (workbench-canvas-mix (plist-get (workbench-canvas-brush-colours brush) :bg) ink 0.17)))
    (workbench-canvas-box brush x y 36 36 base
                          (pcase design ('fleet 2) ('scanner 6) ('orrery 18) (_ 10)))
    (when (eq design 'orrery)
      (workbench-canvas-arc brush (+ x 18) (+ y 18) 21 1.2 28 295 ink)
      (workbench-canvas-disc brush (+ x 34) (+ y 5) 2.3 :accent))
    (cl-flet ((line (x1 y1 x2 y2)
                (workbench-canvas-segment brush (+ x x1) (+ y y1) (+ x x2) (+ y y2) 2 ink))
              (dot (cx cy r) (workbench-canvas-disc brush (+ x cx) (+ y cy) r ink))
              (box (left top w h)
                (workbench-canvas-box brush (+ x left) (+ y top) w h base 3 ink 2)))
      (pcase icon
        ('delivery
         (box 7 8 22 20)
         (line 14 10 14 26) (line 21 10 21 26)
         (line 10 13 11 13) (line 17 18 18 18) (line 24 22 25 22))
        ('branch
         (line 12 10 12 26) (line 12 21 24 15) (line 24 15 24 10)
         (dot 12 10 3) (dot 24 10 3) (dot 12 26 3))
        ('assistant
         (line 9 12 15 18) (line 15 18 9 24) (line 18 24 27 24)
         (line 24 8 24 16) (line 20 12 28 12))
        ('folder
         (box 7 11 22 16) (line 9 10 15 10) (line 15 10 18 13)
         (line 9 16 27 16))
        ('graph
         (line 18 10 10 24) (line 10 24 26 24) (line 26 24 18 10)
         (dot 18 10 4) (dot 10 24 4) (dot 26 24 4))
        ('globe
         (dot 18 18 11) (workbench-canvas-disc brush (+ x 18) (+ y 18) 9 base)
         (workbench-canvas-box brush (+ x 13) (+ y 8) 10 20 base 5 ink 1)
         (line 8 18 28 18))
        ('slides
         (box 7 8 22 15) (line 18 23 18 28) (line 13 28 23 28)
         (line 13 18 13 16) (line 18 18 18 12) (line 23 18 23 14))
        ('calendar
         (box 8 10 20 18) (line 9 16 27 16)
         (line 13 7 13 12) (line 23 7 23 12) (dot 14 21 2) (dot 20 21 2))
        ('note
         (box 9 7 18 22) (line 14 13 22 13) (line 14 18 22 18) (line 14 23 18 23))
        ('resume
         (box 10 7 16 17) (line 11 23 11 28) (line 25 23 25 28)
         (line 11 28 18 23) (line 18 23 25 28) (line 14 13 22 13))
        (_ (workbench-canvas-label-at brush 3 (upcase (substring (format "%s" icon) 0 1))
                                      x (+ y 18) 36 ink 'centre))))))

(defun workbench-home--draw-tile (brush layout index item selected &optional visit)
  "Draw ITEM at INDEX. A full paint supplies VISIT to register the hit once."
  (let* ((id (plist-get item :id)) (focus (equal id selected))
         (i (- index (plist-get layout :start)))
         (cols (plist-get layout :columns)) (gap (plist-get layout :gap))
         (w (plist-get layout :tile-width)) (h (plist-get layout :card))
         (x (+ (plist-get layout :pad) (* (% i cols) (+ w gap))))
         (y (+ (plist-get layout :top) (* (/ i cols) (+ h gap))))
         (state (plist-get item :state)) (key (plist-get item :key))
         (design (workbench-panel-design brush))
         (large (>= h 128)) (inset (if large 19 14))
         (top (+ y inset)) (left (+ x inset)) (right (- (+ x w) inset))
         (text (if large left (+ left 48)))
         (label (pcase state
                  ('failed "Retry") ('opening "Opening") ('active "In use")
                  ('inactive "Resume") ('closed "Closed")))
         (detail (plist-get item :status))
         (colour (pcase state ('failed :warn) ((or 'inactive 'active) :good) (_ :muted))))
    ;; Clear antialiased edges too, even when display scale is fractional.
    (unless visit
      (workbench-canvas-box brush (- x 2) (- y 2) (+ w 4) (+ h 4) :bg))
    (workbench-panel-frame brush x y w h focus 15 t)
    (when (and focus design large
               (< (workbench-canvas-measure (nth 2 (workbench-canvas-brush-fonts brush))
                                            (plist-get item :label))
                  (* (workbench-canvas-brush-scale brush) (- right left 122))))
      (let ((r (min 34 (/ (- h 88) 2))))
        (workbench-home-focus-art brush (- right 51) (+ y 49 r) r)))
    (workbench-home--icon brush (plist-get item :icon) left top focus)
    (when key
      (workbench-canvas-box brush (- right 26) top 26 24 (if focus :accent :card)
                            (pcase design ('fleet 0) ('scanner 3) ('orrery 12) (_ 6))
                            (and design (not focus) :line))
      (workbench-canvas-label-at brush 3 key (- right 26) (+ top 12) 26
                                 (if focus :bg :fg) 'centre))
    (workbench-canvas-label-at brush (if (or large (> w 300)) 2 3) (plist-get item :label)
                               text (if large (- (+ y h) 51) (+ top 13))
                               (- right text (if large 0 32)) :fg)
    (workbench-canvas-label-at brush 1 (plist-get item :description)
                               text (if large (- (+ y h) 25) (+ top 36))
                               (- right text) :muted)
    (when (or label detail)
      (let ((message (string-join (delq nil (list label detail)) "   ·   ")))
        (if large
            (workbench-canvas-label-at brush 0 message (+ left 49) (+ top 12)
                                       (- w (* 2 inset) 86) colour 'right)
          (workbench-canvas-label-at brush 0 message text (- (+ y h) 17)
                                     (- right text) colour))))
    (when visit (workbench-panel-hit x y w h (lambda () (funcall visit id))))))

(defun workbench-home-canvas-move (layout tiles old new)
  "Repaint just the two tiles on a move from OLD to NEW on the same page.
Return nil for page changes, project shortcuts or an invalidated image."
  (when (and (<= (plist-get layout :start) (min old new))
             (< (max old new) (plist-get layout :end)))
    (let ((selected (plist-get (nth new tiles) :id)))
      (workbench-panel-repaint
       (lambda (brush)
         (dolist (index (list old new))
           (workbench-home--draw-tile brush layout index (nth index tiles) selected)))))))

(defun workbench-home--pager (brush right y start end count offset select)
  "Draw a range and controls to reach the adjacent groups without a keyboard."
  (workbench-canvas-label-at brush 0 (format "%d–%d of %d" (1+ start) end count)
                             (- right 155) y 83 :muted 'right)
  (dolist (forward '(nil t))
    (let* ((left (- right (if forward 28 61)))
           (index (if forward end (1- start)))
           (valid (and (>= index 0) (< index count)))
           (sign (if forward 1 -1))
           (ink (if valid :accent :line)))
      (workbench-canvas-box brush left (- y 13) 28 26 :panel 7 :line)
      (dolist (dy '(-5 5))
        (workbench-canvas-segment brush (+ left 14 (* sign 3)) y
                                  (+ left 14 (* sign -2)) (+ y dy) 2 ink))
      (when valid
        (workbench-panel-hit left (- y 13) 28 26 (lambda () (funcall select (+ offset index))))))))

(defun workbench-home--draw-header (brush layout profile summary find select)
  (let* ((x (plist-get layout :pad)) (w (plist-get layout :area))
         (count (plist-get layout :count)) (start (plist-get layout :start))
         (through (plist-get layout :end)) (paged (< (- through start) count))
         (top (plist-get layout :top)) (compact (< w 570))
         (y (cond ((>= top 128) 48) ((<= top 90) 26) (t 38)))
         (end (+ x w)) (field (if compact 63 222)) (fx (- end field))
         (design (workbench-panel-design brush))
         (stack (and design (> top 90)))
         (size (cond ((not stack) 31) ((>= top 128) 58) (t 46)))
         (mark (workbench-panel-emblem brush x y size))
         (title (+ x (if design (+ mark (if stack 17 11)) 43))))
    (unless design
      (dotimes (i 4)
        (workbench-canvas-box brush (+ x (* (% i 2) 16)) (+ (- y 14) (* (/ i 2) 16))
                              13 13 (nth i '(:accent :good :accent :muted)) 4)))
    (let* ((scale (workbench-canvas-brush-scale brush))
           (heading (workbench-canvas-make-brush
                     :surface (workbench-canvas-brush-surface brush)
                     :colours (workbench-canvas-brush-colours brush)
                     :scale scale :fonts (list (workbench-canvas-face (* 30 scale) t)))))
      (workbench-canvas-label-at heading 0 "Home" title (if stack (- y 10) y) 98 :fg))
    (if stack
        (let* ((name (plist-get (workbench-canvas-brush-colours brush) :title))
               (caption (if name (concat name "   /   " (upcase profile)) (upcase profile)))
               (measured (/ (workbench-canvas-measure (car (workbench-canvas-brush-fonts brush))
                                                      caption)
                            (workbench-canvas-brush-scale brush)))
               (begin (+ title (max 197 (+ measured 18)))))
          (workbench-canvas-label-at brush 0 (if (< (- fx title 8) measured) (upcase profile) caption)
                                     title (+ y 17) (- fx title 8) :accent)
          (workbench-home-banner brush begin y (- fx begin 22) (if (>= top 128) 78 58)))
      (workbench-canvas-label-at brush 1 (capitalize profile) (+ title 102) (+ y 3)
                                 (- fx title 111) :muted))
    (workbench-canvas-box brush fx (- y 18) field 36 :panel
                          (pcase design ('fleet 1) ('scanner 5) ('orrery 18) (_ 10)) :line)
    (unless compact
      (workbench-canvas-disc brush (+ fx 20) (- y 1) 6 :muted)
      (workbench-canvas-disc brush (+ fx 20) (- y 1) 4 :panel)
      (workbench-canvas-segment brush (+ fx 24) (+ y 3) (+ fx 28) (+ y 7) 2 :muted)
      (workbench-canvas-label-at brush 1 "Find an action" (+ fx 38) y 117 :fg))
    (workbench-canvas-label-at brush 0 "SPC ?" (- end 62) y 62 :accent 'centre)
    (workbench-panel-hit fx (- y 18) field 36 find)
    (workbench-canvas-label-at brush 3 "Workspaces" x (- top 24) 112 :fg)
    (unless (and paged (< w 495))
      (workbench-canvas-label-at brush 0 summary (+ x 106) (- top 23)
                                 (- w 106 (if paged 170 0)) :muted 'right))
    (when paged
      (workbench-home--pager brush end (- top 23) start through count 0 select))))

(defun workbench-home--draw-projects (brush layout projects selected visit select)
  (let* ((x (plist-get layout :pad)) (y (plist-get layout :bottom))
         (shelf (plist-get layout :shelf)) (w (plist-get layout :area))
         (n (length projects)) (gap (plist-get layout :gap))
         (cols (plist-get layout :columns)))
    (cond
     ((> n 0)
      (let* ((row-y (+ y (- shelf 51)))
             (width (/ (- w (* (1- cols) gap)) cols))
             (index (or (cl-position selected projects :key (lambda (item) (plist-get item :id))
                                     :test #'equal) 0))
             (start (max 0 (min (- n cols) (- index (1- cols))))))
        (workbench-canvas-label-at brush 3 (if (< w 360) "Projects" "Pinned and recent")
                                   x (- row-y 21) w :fg)
        (when (> n cols)
          (workbench-home--pager brush (+ x w) (- row-y 21) start (+ start cols) n
                                 (plist-get layout :count) select))
        (cl-loop for item in (seq-take (nthcdr start projects) cols)
                 for left from 0 by (+ gap width)
                 for id = (plist-get item :id) for focus = (equal selected id)
                 for px = (+ left x) do
                 (workbench-panel-frame brush px row-y width 46 focus 10 t)
                 (workbench-canvas-label-at brush 3 (plist-get item :key) (+ px 14) (+ row-y 23) 20 :accent)
                 (workbench-canvas-label-at brush 1 (plist-get item :label) (+ px 36) (+ row-y 23)
                                            (- width 110) :fg)
                 (workbench-canvas-label-at brush 0 (plist-get item :status) (+ px width -70)
                                            (+ row-y 23) 56 :muted 'right)
                 (let ((target id))
                   (workbench-panel-hit px row-y width 46 (lambda () (funcall visit target)))))))
     ((> shelf 0)
      (workbench-canvas-label-at brush 0 "Recent projects will appear here as you open them."
                                 x (+ y 36) w :muted)))))

(defun workbench-home--paint (brush layout model visit find select)
  (let* ((tiles (plist-get model :tiles)) (selected (plist-get model :selection))
         (pad (plist-get layout :pad)) (w (plist-get layout :area))
         (bottom (- (plist-get layout :height) 18)))
    (workbench-home--draw-header brush layout (plist-get model :profile)
                                 (plist-get model :summary) find select)
    (cl-loop for i from (plist-get layout :start) below (plist-get layout :end)
             for item in (nthcdr (plist-get layout :start) tiles)
             do (workbench-home--draw-tile brush layout i item selected visit))
    (workbench-home--draw-projects brush layout (plist-get model :projects) selected visit select)
    (workbench-canvas-box brush pad (- bottom 23) w 1 :line)
    (workbench-canvas-label-at brush 0
                               (if (< w 485) "Enter  Open      Tab  Move      x  Close      q  Back"
                                 "Enter  Open      h j k l  Move      Tab  Next      x  Close      q  Back")
                               pad bottom w :muted)
    (when (> w 600)
      (workbench-canvas-label-at brush 0 "SPC w h   Home" (+ pad w -155) bottom 155 :accent 'right))))

(defun workbench-home-canvas-insert (model visit find select)
  "Render MODEL with VISIT, FIND and SELECT callbacks. Return its layout."
  (let ((tiles (plist-get model :tiles)) layout)
    (when (workbench-panel-insert
           (lambda (width)
             (let ((height (floor (- (window-body-height nil t) (frame-char-height) 6)
                                  (/ (nth 1 workbench-panel--layout) 100.0))))
               (setq layout (workbench-home-grid width height (length tiles)
                                                 (length (plist-get model :projects))
                                                 (plist-get model :index)))
               (plist-get layout :height)))
           (lambda (brush _width) (workbench-home--paint brush layout model visit find select))
           (mapconcat (lambda (item) (plist-get item :label))
                      (append tiles (plist-get model :projects)) " · "))
      ;; Centre without allocating empty pixels on a large display. Leave
      ;; room for the final newline and keep hit tests local to the image.
      (let* ((unit (/ (nth 1 workbench-panel--layout) 100.0))
             (x (/ (- (window-body-width nil t) (round (* unit (plist-get layout :width)))) 2))
             (y (/ (- (window-body-height nil t) (frame-char-height) 6
                      (round (* unit (plist-get layout :height)))) 2)))
        (when (> x 4)
          (put-text-property (point-min) (1- (point)) 'line-prefix
                             (propertize " " 'display `(space :width (,x)))))
        (when (> y (frame-char-height))
          (goto-char (point-min))
          (insert (propertize " " 'display `(space :height (,y))) "\n")))
      layout)))

(provide 'workbench-home-canvas)
;;; home-canvas.el ends here
