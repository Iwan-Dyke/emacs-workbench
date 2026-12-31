;;; agenda-canvas.el --- Responsive action list and evidence panel -*- lexical-binding: t; -*-

(require 'workbench-dashboard-canvas
         (expand-file-name "dashboard-canvas" (file-name-directory (macroexp-file-name))))
(require 'workbench-agenda-model
         (expand-file-name "agenda-model" (file-name-directory (macroexp-file-name))))

(defun workbench-agenda-height ()
  "Fit all visible frames, leaving room for the native line after the image."
  (cl-loop for w in (get-buffer-window-list (current-buffer) nil 'visible)
           minimize (- (window-body-height w t) (frame-char-height (window-frame w)) 6)))

(defun workbench-agenda-layout (width height count index &optional previous-start)
  "Fit a scrollable list and, when there is room, a notebook inspector.
Use logical pixels. Keep the selected row and a little context in view."
  (let* ((pad (if (< width 610) 6 14))
         (area (- width (* 2 pad)))
         (inspector (and (> count 0) (>= width 850) (>= height 600)
                         (min 540 (max 342 (floor (* area 0.37))))))
         (list-width (if inspector (- area inspector 18) area))
         (compact (< height 480))
         (top (if compact 134 166))
         (bottom (- height (cond (inspector 43) ((< area 480) 129) (t 86))))
         (row (cond (compact 55) ((> height 800) 79) (t 70)))
         (size (max 1 (floor (- bottom top) row)))
         (start (max 0 (min (- count size) index
                            (max (or previous-start 0) (1+ (- index size)))))))
    (list :width width :height height :pad pad :area area :top top :row row
          :list-width list-width :inspector inspector :bottom bottom
          :start start :end (min count (+ start size)) :size size)))

(defun workbench-agenda--hit (dispatch action x y width height)
  (when (and dispatch action)
    (workbench-panel-hit x y width height (lambda () (funcall dispatch action)))))

(defun workbench-agenda--button (brush x y w h title dispatch action &optional active)
  (workbench-canvas-box brush x y w h (if active :accent :card) 7 (unless active :line))
  (workbench-canvas-label-at brush 0 title (+ x 4) (+ y (/ h 2)) (- w 8)
                             (cond (active :bg) (action :fg) (t :muted)) 'centre)
  (workbench-agenda--hit dispatch action x y w h))

(defun workbench-agenda--wrap (brush face string width lines)
  (let* ((font (nth face (workbench-canvas-brush-fonts brush)))
         (px (floor (* width (workbench-canvas-brush-scale brush)))))
    (workbench-canvas-wrap (car font) string px lines (cdr font))))

(defun workbench-agenda--paragraph (brush face lines x y width step colour)
  "Paint bounded prose. The full source is available with i."
  (dolist (line lines)
    (workbench-canvas-label-at brush face line x y width colour)
    (cl-incf y step)))

(defun workbench-agenda--paint-top (brush layout model dispatch)
  (let* ((pad (plist-get layout :pad)) (w (plist-get layout :area))
         (right (+ pad w)) (narrow (< w 555))
         (compact (< (plist-get layout :top) 150))
         (y (if compact 54 69)) (h (if compact 43 57))
         (mark (if narrow 0 (workbench-panel-emblem brush pad 32 30 45)))
         (x (+ pad (if (zerop mark) 0 (+ mark 12))))
         (sync (plist-get model :sync))
         (small (< w (if sync 825 555)))
         (buttons (append
                   (when (and (>= w (if sync 955 760)) (plist-get model :searchable))
                     '(("/  Find" find 88)))
                   (unless (and sync (< w 460))
                     (if small '(("o  Org" org 64)) '(("o  Org & Jira" org 117))))
                   (if small '(("r" refresh 32)) '(("r  Refresh" refresh 102)))
                   (when sync
                     (if (< w 365) '(("p" pull 32) ("P" push 32))
                       '(("p  Pull" pull 68) ("P  Push…" push 87))))))
         (controls (cl-loop for button in buttons sum (+ 8 (nth 2 button)))))
    (workbench-canvas-label-at brush 2 "Work Agenda" x (if compact 14 21)
                               (- right x controls) :fg)
    (workbench-canvas-label-at brush 0 (plist-get model :message) x (if compact 36 45)
                               (- right x (if small 0 controls))
                               (if (plist-get model :warning) :warn :muted))
    (let ((left (+ 8 (- right controls))))
      (pcase-dolist (`(,title ,action ,width) buttons)
        (workbench-agenda--button brush left (if small 1 12) width (if small 24 34)
                                  title dispatch action)
        (cl-incf left (+ width 8))))
    (cl-loop for (section title count) in (plist-get model :tabs)
             for (offset . width) in (workbench-canvas-grid w 4 (if narrow 5 10))
             for left = (+ pad offset)
             for selected = (equal section (plist-get model :section))
             for ink = (cond (selected :accent)
                             ((and (equal section "review") (> count 0)) :warn)
                             ((equal section "done") :good)
                             (t :fg))
             for number = (if (plist-get model :verified) (number-to-string count) "–")
             do
             (workbench-panel-frame brush left y width h selected 9 t)
             (if (< width 126)
                 (progn
                   (workbench-canvas-label-at brush 0 title left (+ y (/ h 2) -9) width ink 'centre)
                   (workbench-canvas-label-at brush 3 number left (+ y (/ h 2) 9) width ink 'centre))
               (workbench-canvas-label-at brush 3 title (+ left 13) (+ y (/ h 2)) (- width 56)
                                          (if selected :accent :fg))
               (workbench-canvas-label-at brush 2 number (- (+ left width) 55) (+ y (/ h 2))
                                          41 ink 'right))
             (workbench-agenda--hit dispatch section left y width h))))

(defun workbench-agenda--check (brush x y state selected)
  (let ((colour (cond ((equal state "done") :good) ((equal state "review") :warn)
                      (selected :accent) (t :muted))))
    (workbench-canvas-box brush x (- y 9) 18 18 :card 5 colour 1.5)
    (pcase state
      ("done"
       (workbench-canvas-segment brush (+ x 4) y (+ x 8) (+ y 4) 2 colour)
       (workbench-canvas-segment brush (+ x 8) (+ y 4) (+ x 14) (- y 4) 2 colour))
      ("review" (workbench-canvas-label-at brush 0 "?" x y 18 colour 'centre))
      ("dismissed" (workbench-canvas-box brush (+ x 4) y 10 1 colour)))))

(defun workbench-agenda--paint-row (brush x y w h item selected dispatch writable)
  (let* ((status (plist-get item :status)) (open (equal status "open"))
         (priority (plist-get item :priority)) (id (plist-get item :id))
         (middle (+ y (/ h 2))) (left (+ x 48))
         (tag (if open 78 0)) (limit (- w 64 tag))
         (ink (pcase priority ("focus" :accent) ("later" :muted) (_ :fg))))
    (workbench-panel-frame brush x y w h selected 9 t)
    (workbench-agenda--check brush (+ x 15) middle status selected)
    (workbench-canvas-label-at brush 3 (plist-get item :title) left (- middle 10) limit :fg)
    (workbench-canvas-label-at
     brush 0 (if-let* ((note (plist-get item :completion_note)))
                 (concat (workbench-agenda-date item) "    ·    " note)
               (concat (workbench-agenda-location item)
                       (when (> limit 400) (concat "    ·    " (workbench-agenda-date item)))))
     left (+ middle 11) limit :muted)
    (when open
      (let ((tag-x (- (+ x w) 78)))
        (workbench-canvas-box brush tag-x (- middle 12) 63 24
                              (workbench-panel-tint brush :panel ink 0.10) 6)
        (workbench-canvas-label-at brush 0 (capitalize priority) tag-x middle 63 ink 'centre)))
    (workbench-agenda--hit dispatch (cons 'select id) x y w h)
    (when (and writable open)
      (workbench-agenda--hit dispatch (cons 'check id) (+ x 6) (- middle 16) 36 32))))

(defun workbench-agenda--controls (brush x y width model dispatch &optional single)
  "Put the same decisions beside a wide list or under a narrow one."
  (when-let* ((row (plist-get model :row))
              (commands (plist-get model :actions)))
    (let* ((priority (and (or (not single) (< width 480))
                          (equal (plist-get row :status) "open")))
           (groups (if priority (list (seq-take commands 3) (nthcdr 3 commands)) (list commands))))
      (when priority (cl-decf y 43))
      (dolist (group groups)
        (cl-loop for (key label action) in group
                 for (offset . w) in (workbench-canvas-grid width (length group) 6)
                 for title = (concat key "  " label)
                 for enabled = (plist-get model :writable)
                 do (workbench-agenda--button
                     brush (+ x offset) y w 34 title dispatch (and enabled action)
                     (and enabled
                          (or (eq action 'accept) (eq action 'reopen)
                              (and (equal (plist-get row :status) "open")
                                   (equal (symbol-name action) (plist-get row :priority)))))))
        (cl-incf y 43)))))

(defun workbench-agenda--inspector (brush x y w h model dispatch)
  (let* ((row (plist-get model :row))
         (left (+ x 20)) (area (- w 40))
         (status (plist-get row :status)) (review (equal status "review"))
         (fixed (if (equal status "open") 300 257))
         (budget (max 2 (floor (- h fixed) 19)))
         (quote-lines (workbench-agenda--wrap brush 1 (plist-get row :quote) (- area 28)
                                              (min 7 (- budget (min 2 (/ budget 2))))))
         (note (plist-get row :completion_note))
         (reason (workbench-agenda--wrap brush 1 (or note (plist-get row :why)) area
                                         (min 5 (- budget (length quote-lines)))))
         (quote-height (+ 22 (* 19 (length quote-lines))))
         (quote-y (+ y 117)) (end (+ quote-y quote-height))
         (bottom (+ y h)))
    (workbench-panel-frame brush x y w h nil 12 t)
    (workbench-canvas-label-at brush 0 (if review "IS THIS YOURS?" "SELECTED ACTION")
                               left (+ y 26) (- area 94) (if review :warn :accent))
    (workbench-agenda--button brush (- (+ left area) 89) (+ y 12) 89 28
                              "i  Details" dispatch 'details)
    (workbench-agenda--paragraph brush 2 (workbench-agenda--wrap brush 2 (plist-get row :title) area 2)
                                 left (+ y 61) area 24 :fg)
    (workbench-canvas-label-at brush 0 (format "Source   ·   %s"
                                               (workbench-agenda-location row))
                               left (+ y 103) area :muted)
    (workbench-canvas-box brush left quote-y area quote-height :card 7)
    (workbench-canvas-box brush left (+ quote-y 6) 3 (- quote-height 12) :accent 1)
    (workbench-agenda--paragraph brush 1 quote-lines
                                 (+ left 14) (+ quote-y 20) (- area 28) 19 :fg)
    (workbench-canvas-label-at brush 0 (if note "Completion note"
                                       (concat "Task   ·   " (workbench-agenda-kind row)))
                               left (+ end 23) area (cond (note :good) (review :warn) (t :accent)))
    (workbench-agenda--paragraph brush 1 reason left (+ end 47) area 19 :fg)
    (workbench-canvas-box brush left (- bottom (if (equal status "open") 116 73)) area 1 :line)
    (workbench-agenda--controls brush left (- bottom 54) area model dispatch)))

(defun workbench-agenda--paint-selection (brush layout model &optional dispatch)
  "Keep targets stationary when moving between short and long passages.
Without DISPATCH, reuse the existing click targets on the current page."
  (let* ((pad (plist-get layout :pad)) (top (plist-get layout :top))
         (inspector (plist-get layout :inspector))
         (height (plist-get layout :height)) (area (plist-get layout :area)))
    (if inspector
        (let* ((x (+ pad (plist-get layout :list-width) 18))
               (open (equal "open" (plist-get (plist-get model :row) :status)))
               ;; Align the decision panel with a row edge when there is room.
               (step (plist-get layout :row))
               (h (- (min (* step (floor 420 step)) (- (plist-get layout :bottom) top))
                     7 (if open 0 43))))
          (unless dispatch
            (workbench-canvas-box brush (- x 2) (- top 2) (+ inspector 4) (+ h 4) :bg))
          (workbench-agenda--inspector brush x top inspector h model dispatch))
      (workbench-agenda--controls brush pad (- height 82) area model dispatch t))))

(defun workbench-agenda-canvas-move (layout model previous)
  "Only repaint the changed selection on the same visible page."
  (let ((index (plist-get model :index)) (start (plist-get layout :start))
        (step (plist-get layout :row)) (pad (plist-get layout :pad))
        (w (plist-get layout :list-width)))
    (when (and (<= start index) (< index (plist-get layout :end)))
      (workbench-panel-repaint
       (lambda (brush)
         (dolist (i (list previous index))
           (let ((y (+ (plist-get layout :top) (* (- i start) step))))
             (workbench-canvas-box brush (- pad 2) (- y 2) (+ w 4) (- step 3) :bg)
             (workbench-agenda--paint-row brush pad y w (- step 7)
                                           (nth i (plist-get model :rows)) (= i index)
                                           nil (plist-get model :writable))))
         (workbench-agenda--paint-selection brush layout model))))))

(defun workbench-agenda--paint (brush layout model dispatch)
  (workbench-agenda--paint-top brush layout model dispatch)
  (let* ((pad (plist-get layout :pad)) (w (plist-get layout :list-width))
         (area (plist-get layout :area)) (top (plist-get layout :top))
         (right (+ pad w)) (row-height (plist-get layout :row))
         (start (plist-get layout :start)) (end (plist-get layout :end))
         (height (plist-get layout :height)) (rows (plist-get model :rows))
         (caption (pcase (plist-get model :section)
                    ("open" (format "PRIORITY ORDER    ·    %d in focus" (plist-get model :focus)))
                    ("review" "CHECK OWNERSHIP OR INTENT")
                    ("done" "COMPLETED ACTIONS")
                    (_ "DISMISSED ACTIONS"))))
    (if (null rows)
        (workbench-agenda--paragraph
         brush 3 (workbench-agenda--wrap brush 3 (plist-get model :empty) (- area 12) 3)
         (+ pad 6) (+ top 17) (- area 12) 25 :muted)
      (workbench-canvas-label-at brush 0 caption (+ pad 3) (- top 18) (- w 110) :muted)
      (workbench-canvas-label-at brush 0 (format "%d–%d of %d" (1+ start) end (length rows))
                                 (- right 106) (- top 18) 104 :muted 'right)
      (cl-loop for item in (nthcdr start rows) for i from start below end
               for y from top by row-height
               do (workbench-agenda--paint-row
                   brush pad y w (- row-height 7) item (= i (plist-get model :index))
                   dispatch (plist-get model :writable)))
      (workbench-agenda--paint-selection brush layout model dispatch))
    (workbench-canvas-box brush pad (- height 37) area 1 :line)
    (workbench-canvas-label-at
     brush 0 (cond ((< area 480) "j/k move   h/l lists   / find   i details   ? keys")
                   ((or (< area 760) (not rows) (not (plist-get model :writable)))
                    "j/k move    h/l lists    / find    i details    r refresh    q back    ? keys")
                   (t (concat "j/k move     h/l lists     i details     "
                              (workbench-agenda-hint (plist-get model :section))
                              "     q back     ? keys")))
     pad (- height 17) area :muted)))

(defun workbench-agenda-canvas (model dispatch)
  "Draw only visible rows. Return the viewport or nil for native text."
  (let (layout)
    (when (workbench-panel-insert
           (lambda (width)
             (let ((height (workbench-agenda-height))
                   (zoom (/ (nth 1 workbench-panel--layout) 100.0)))
               (setq layout (workbench-agenda-layout
                             width (floor height zoom)
                             (length (plist-get model :rows)) (plist-get model :index)
                             (plist-get model :start)))
               (plist-get layout :height)))
           (lambda (brush _width) (workbench-agenda--paint brush layout model dispatch))
           (concat "Work Agenda  " (capitalize (plist-get model :section))
                   "   " (plist-get model :message) "   C-c v for text") t)
      layout)))

(provide 'workbench-agenda-canvas)
;;; agenda-canvas.el ends here
