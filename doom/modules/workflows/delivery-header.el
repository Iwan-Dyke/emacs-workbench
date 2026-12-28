;;; delivery-header.el --- Ticket header and Feature progress -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'subr-x)
(require 'workbench-canvas-ui
         (expand-file-name "../tools/canvas-ui" (file-name-directory (macroexp-file-name))))
(require 'workbench-delivery-facts
         (expand-file-name "delivery-facts" (file-name-directory (macroexp-file-name))))
(defvar workbench-jira-status-wip)
(declare-function workbench-cc-canvas-available-p "command-centre-surface")
(declare-function workbench-cc-canvas--pixel-scale "command-centre-surface")
(declare-function workbench-cc-canvas--initials "command-centre-canvas-paint")
(declare-function workbench-cc-canvas--avatar-ink "command-centre-canvas-paint")

(defun workbench-delivery--paint-progress (brush feature x y width height)
  "Draw the same Done and In Progress proportions on cards and tickets."
  (let ((total (plist-get feature :total)) (radius (/ height 2)))
    (workbench-canvas-box brush x y width height :line radius)
    (when (and (plist-get feature :complete) (> (or total 0) 0))
      (pcase-dolist (`(,group ,tone) '((:done :good) (:doing :accent)))
        (let ((w (* width (/ (float (length (plist-get feature group))) total))))
          (when (> w 0)
            (workbench-canvas-box brush x y w height tone radius)
            (cl-incf x w)))))))

(defun workbench-delivery--status-colour (status colours)
  "Return the palette colour in COLOURS that STATUS should wear."
  (plist-get colours
             (cond ((null status) :muted)
                   ((string-match-p "\\`\\(?:Done\\|Closed\\|Resolved\\)\\'" status) :good)
                   ((string-match-p "Block" status) :bad)
                   ((or (equal status workbench-jira-status-wip) (string-match-p "Progress\\|Review" status))
                    :accent)
                   (t :muted))))

(defun workbench-delivery--priority-colour (priority colours)
  "Return the colour in COLOURS for PRIORITY, loudest for blockers."
  (plist-get colours
             (cond ((null priority) :muted)
                   ((string-match-p "Highest\\|Critical\\|Blocker" priority) :bad)
                   ((string-match-p "High\\|Major" priority) :warn)
                   (t :muted))))

(defun workbench-delivery--hero-chips (issue)
  "Build the ordered metadata labels for ISSUE, omitting missing dates."
  (let ((owner (plist-get issue :assignee)))
    (cons (list :avatar (or owner "Unassigned") nil)
          (cl-loop for (field title tone) in '((:priority nil nil) (:created "Created " :muted)
                                               (:updated "Updated " :muted) (:due "Due " :warn)
                                               (:resolved "Resolved " :good))
                   for value = (plist-get issue field)
                   when value collect
                   (pcase field
                     (:priority (list :priority value nil))
                     (:due (list :text (concat title (substring value 0 (min 10 (length value)))) tone))
                     (_ (list :text (concat title (workbench-delivery--age-label value))
                              (if (and (eq field :updated) (workbench-delivery--stale-p issue))
                                  :warn tone))))))))

(defun workbench-delivery--hero-layout (issue feature width fonts scale)
  "Measure ISSUE in logical pixels before allocating the image.
Each chip records its final position so the painter needs no mutable cursor."
  (let* ((inner (- width 36)) (font (nth 2 fonts))
         (title (or (plist-get issue :summary) (plist-get issue :key) ""))
         (lines (workbench-canvas-wrap (car font) (string-join (split-string title) " ")
                                       (round (* inner scale)) 2 (cdr font)))
         (x 18) (y (+ 78 (* 30 (length lines))))
         (bar (and (plist-get feature :complete) (> (or (plist-get feature :total) 0) 0)))
         chips)
    (pcase-dolist (`(,kind ,text ,tone) (workbench-delivery--hero-chips issue))
      (let* ((lead (pcase kind (:avatar 30) (:priority 16) (_ 0)))
             (w (+ 20 lead (/ (float (workbench-canvas-measure (nth 1 fonts) text)) scale))))
        (when (> (+ x w) (- width 18)) (setq x 18 y (+ y 38)))
        (push (list x (+ y 17) w kind text tone) chips)
        (cl-incf x (+ w 10))))
    (list :height (+ y 54 (if bar 48 0)) :width width :title lines
          :chips (nreverse chips) :bar (and bar (+ y 42)))))

(defun workbench-delivery--paint-chip (brush chip owner)
  "Paint one measured CHIP, including an avatar or priority dot where present."
  (pcase-let* ((`(,x ,y ,w ,kind ,text ,tone) chip)
               (colours (workbench-canvas-brush-colours brush)))
    (workbench-canvas-box brush x (- y 15) w 30 :card 15)
    (pcase kind
      (:avatar
       (let* ((ink (workbench-cc-canvas--avatar-ink owner (plist-get colours :fg)))
              (fill (workbench-canvas-mix (plist-get colours :panel) ink 0.25)))
         (workbench-canvas-box brush (+ x 3) (- y 12) 24 24 fill 12)
         (workbench-canvas-label-at brush 0 (workbench-cc-canvas--initials owner)
                                    (+ x 3) y 24 (if owner ink :muted) 'centre)
         (workbench-canvas-label-at brush 1 text (+ x 36) y (- w 40) :fg)))
      (:priority
       (workbench-canvas-box brush (+ x 12) (- y 4) 8 8 (workbench-delivery--priority-colour text colours) 4)
       (workbench-canvas-label-at brush 1 text (+ x 28) y (- w 30) :fg))
      (_ (workbench-canvas-label-at brush 1 text (+ x 10) y (- w 12) tone)))))

(defun workbench-delivery--progress-label (feature)
  "Describe every child group, including discarded work."
  (let* ((total (plist-get feature :total)) (done (length (plist-get feature :done)))
         (doing (length (plist-get feature :doing))) (discarded (length (plist-get feature :discarded)))
         (left (max 0 (- total done doing discarded))))
    (string-join
     (delq nil (list (format "%d %s" total (if (plist-get feature :children) "children" "Stories"))
                     (and (> done 0) (format "%d done" done))
                     (and (> doing 0) (format "%d in progress" doing))
                     (and (> left 0) (format "%d to do" left))
                     (and (> discarded 0) (format "%d discarded" discarded))))
     "     ")))

(defun workbench-delivery--paint-hero (brush issue feature layout)
  "Paint ISSUE and optional FEATURE progress using the measured LAYOUT."
  (let* ((width (plist-get layout :width)) (inner (- width 36))
         (colours (workbench-canvas-brush-colours brush))
         (bg (plist-get colours :panel)) (accent (plist-get colours :accent))
         (type (upcase (or (plist-get issue :type) "Issue")))
         (status (plist-get issue :status)) (label (upcase (or status "Status unknown")))
         (tone (workbench-delivery--status-colour status colours))
         (font (car (workbench-canvas-brush-fonts brush)))
         (scale (float (workbench-canvas-brush-scale brush)))
         (w (+ 22 (/ (workbench-canvas-measure font type) scale)))
         (sw (+ 26 (/ (workbench-canvas-measure font label) scale)))
         (right (- width 18 sw)))
    (workbench-canvas-box brush 0 0 width (plist-get layout :height) :panel 14)
    (workbench-canvas-box brush 18 18 w 24 (workbench-canvas-mix bg accent 0.22) 12)
    (workbench-canvas-label-at brush 0 type 29 30 w accent)
    (workbench-canvas-label-at brush 1 (plist-get issue :key) (+ w 30) 30 200 :muted)
    (workbench-canvas-box brush right 17 sw 26 (workbench-canvas-mix bg tone 0.28) 13)
    (workbench-canvas-label-at brush 0 label right 30 sw
                               (workbench-canvas-mix tone (plist-get colours :fg) 0.12) 'centre)
    (cl-loop for line in (plist-get layout :title) for y from 68 by 30
             do (workbench-canvas-label-at brush 2 line 18 y inner :fg))
    (dolist (chip (plist-get layout :chips)) (workbench-delivery--paint-chip brush chip (plist-get issue :assignee)))
    (when-let* ((y (plist-get layout :bar)))
      (workbench-delivery--paint-progress brush feature 18 y inner 12)
      (workbench-canvas-label-at brush 1 (workbench-delivery--progress-label feature)
                                 18 (+ y 30) inner :muted))))

(defun workbench-delivery--hero-image (issue feature window)
  "Return a private Canvas image and logical height for ISSUE in WINDOW."
  (when (and window (workbench-cc-canvas-available-p))
    (let* ((k (workbench-cc-canvas--pixel-scale (window-frame window)))
           (width (max 320 (min 1100 (- (window-body-width window t) 40))))
           (colours (workbench-canvas-palette)) (fonts (workbench-canvas-fonts k 100))
           (layout (workbench-delivery--hero-layout issue feature width fonts k))
           (height (plist-get layout :height))
           (image (workbench-canvas-image nil width height k))
           (surface (workbench-canvas-image-surface image (plist-get colours :bg)))
           (brush (workbench-canvas-make-brush :surface surface :colours colours :fonts fonts :scale k)))
      (workbench-delivery--paint-hero brush issue feature layout)
      (workbench-canvas-refresh image)
      (cons image height))))

(provide 'workbench-delivery-header)
;;; delivery-header.el ends here
