;;; workflows/delivery-canvas.el --- Canvas workflow overview -*- lexical-binding: t; -*-

;; All layout and pointer geometry is in logical window pixels. Paint in
;; backing pixels only at the last step. Never rely on implicit image scaling.
(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(defvar workbench-cc-canvas--zoom-levels)
(defvar workbench-cc-canvas--image)
(defvar workbench-delivery--model)
(declare-function workbench-delivery--tree-shape "delivery-paint")
(defvar workbench-delivery--canvas)
(defvar workbench-delivery--plan-error)
(defvar workbench-delivery--selected)
(defvar workbench-delivery--target)
(defvar workbench-delivery--expanded)
(defvar workbench-delivery--open-flows)
(defvar workbench-delivery--story-offsets)
(defvar evil-normal-state-cursor)
(declare-function workbench-cc-canvas--fonts "command-centre-canvas-paint")
(declare-function workbench-cc-canvas--measure "command-centre-canvas-paint")
(declare-function workbench-cc-canvas--label "command-centre-canvas-paint")
(declare-function workbench-cc-canvas--image "command-centre-canvas")
(declare-function workbench-cc-canvas--refresh "command-centre-canvas")
(declare-function workbench-cc-canvas--zoom-controls "command-centre-canvas")
(declare-function workbench-cc--prepare-text "command-centre-text")
(declare-function workbench-canvas-make-surface "../tools/canvas-draw")
(declare-function workbench-canvas-round-rect "../tools/canvas-draw")
(declare-function workbench-canvas-fill-rect "../tools/canvas-draw")
(declare-function workbench-canvas-wrap "../tools/canvas-draw")
(declare-function workbench-canvas-mix "../tools/canvas-draw")
(declare-function workbench-delivery--row "delivery-session")
(declare-function workbench-delivery--value "delivery-model")
(declare-function workbench-delivery--stale-p "delivery-model")
(declare-function workbench-delivery--label "delivery-model")
(declare-function workbench-delivery--people-label "delivery-model")
(declare-function workbench-delivery--age-label "delivery-model")
(declare-function workbench-delivery--outcome "delivery-model")
(declare-function workbench-delivery--comment-summary "delivery-model")
(declare-function workbench-delivery--progress "delivery-stories")
(declare-function workbench-delivery--delivery-day "delivery-text")
(declare-function workbench-delivery--next-label "delivery-text")

(defun workbench-delivery--layout (viewport model selected preferred expanded &optional auto)
  "Lay out MODEL in logical VIEWPORT, keeping SELECTED in view.
PREFERRED is a zoom percentage. EXPANDED shows a branch under the cards.
AUTO keeps multiple workflows visible as a compact tree in a narrow split.
Return nil for a native tree when even one complete card cannot fit."
  (pcase-let* ((`(,width ,height ,k ,columns) viewport)
               (rows (plist-get model :rows))
               (target (max 1 (min 3 (length rows) (floor width (* 0.85 370)))))
               (levels (reverse workbench-cc-canvas--zoom-levels))
               (limit (or preferred 115))
               (zoom (cl-loop for z in levels
                              for unit = (/ z 100.0)
                              when (and (<= z limit) (>= height (* (if expanded 724 566) unit))
                                        (>= width (* 370 unit))
                                        (or preferred (<= z 85) (>= width (* target 370 unit))))
                              return z)))
    (when (and zoom (not (and auto (not preferred) (= target 1) (cdr rows))))
      (let* ((unit (/ zoom 100.0))
             (slots (min target (max 1 (floor width (* 370 unit)))))
             (pad (round (* 18 unit))) (gap (round (* 14 unit)))
             (cw (floor (- width (* 2 pad) (* gap (1- slots))) slots))
             (top (round (* unit 138)))
             (ch (round (* unit 415)))
             (bottom (+ top ch gap))
             (area (- height bottom pad))
             (pos (or (cl-position selected rows :key (lambda (r) (plist-get r :id))
                                   :test #'equal) 0))
             (first (max 0 (min (- (length rows) slots) (* slots (/ pos slots)))))
             (visible (seq-take (nthcdr first rows) slots))
             (cards (cl-loop for r in visible for n from 0
                             collect (cons r (list (+ pad (* n (+ cw gap))) top cw ch))))
             (hits (mapcar (lambda (card) (cons (plist-get (car card) :id) (cdr card))) cards)))
        (when (>= area (* 66 unit))
          (push (cons (if expanded #'workbench-delivery-stories #'workbench-delivery-signals)
                      (list pad bottom (- width (* 2 pad)) area)) hits))
        (list :width width :height height :k k :columns columns :zoom zoom
              :unit unit :pad pad :gap gap :top top :bottom bottom :area area
              :first first :position pos :cards cards :hits hits :expanded expanded)))))

(defconst workbench-delivery--heading-height 139)
(defconst workbench-delivery--table-height 34)
(defconst workbench-delivery--story-height 62)

(defun workbench-delivery--row-heading (row width people)
  "Measure the heading of ROW at WIDTH, including optional PEOPLE."
  (if (not people) workbench-delivery--heading-height
    (pcase-let ((`(,lines ,_ ,more) (workbench-delivery--tree-shape row width t)))
      (+ workbench-delivery--heading-height (* lines 22)
         (if (> more 0) 18 0) (if (> lines 0) 10 0)))))

(defun workbench-delivery--row-size (row width people open room)
  "Determine how many whole Story rows to show for ROW in ROOM.
WIDTH and ROOM use design pixels. PEOPLE opens the assignment tree.
When OPEN keep the heading visible while scrolling the Stories."
  (let* ((heading (workbench-delivery--row-heading row width people))
         (total (length (plist-get row :story-cards)))
         (table (and open (> total 0)))
         (count (if table (min total (floor (- room heading workbench-delivery--table-height)
                                            workbench-delivery--story-height)) 0))
         (height (+ heading (if table workbench-delivery--table-height 0)
                    (* count workbench-delivery--story-height))))
    (when (and (or (not table) (> count 0)) (<= height room))
      (list :height height :heading heading :total total :count count))))

(defun workbench-delivery--story-table (row rect size key offset)
  "Lay out the vertical Story table in ROW's RECT with measured SIZE.
Follow KEY, retaining OFFSET when the focused row is still visible."
  (pcase-let* ((`(,x ,y ,w ,_) rect)
               (items (plist-get row :story-cards))
               (total (plist-get size :total)) (count (plist-get size :count))
               (index (and key (cl-position key items :test #'equal
                                            :key (lambda (i) (plist-get i :key)))))
               (first (if (= count 0) 0
                        (max 0 (- (1+ (or index 0)) count)
                             (min (- total count) (or offset 0) (or index total)))))
               (visible (seq-take (nthcdr first items) count))
               (top (+ y (plist-get size :heading) workbench-delivery--table-height)))
    (append size
            (list :first first :position index
                  :cards (cl-loop for issue in visible for dy from top by workbench-delivery--story-height
                                  collect (list issue (+ x 12) dy (- w 24)
                                                (- workbench-delivery--story-height 5)))))))

(defun workbench-delivery--fit-rows (choices)
  "Choose the largest readable scale showing the most workflow headings.
Opening a long report must not shrink text to fit all of its Stories.
Use the native text tree when a split would require automatic 75% zoom."
  (let ((best (car choices)) (visible 0))
    (pcase-dolist (`(,zoom ,unit ,_ ,gap ,_ ,_ ,room ,sizes) choices)
      (let ((n (min (length sizes) (floor (+ room gap)
                                           (+ (* unit workbench-delivery--heading-height) gap)))))
        (when (> n visible)
          (setq visible n best (assq zoom choices)))))
    best))

(defun workbench-delivery--rows-layout (viewport model selected preferred people
                                                &optional key opened offsets)
  "Lay out a folded dashboard or open report for MODEL in VIEWPORT.
Keep SELECTED and its Story KEY visible. Respect PREFERRED zoom, PEOPLE,
the OPENED workflow IDs and each table's scroll position in OFFSETS.
All targets share the geometry used for drawing."
  (pcase-let* ((`(,width ,height ,k ,columns) viewport)
               (rows (plist-get model :rows))
               (pos (or (cl-position selected rows :key (lambda (r) (plist-get r :id)) :test #'equal) 0))
               (levels (reverse workbench-cc-canvas--zoom-levels))
               (limit (or preferred (if (< width 1420) 100 115)))
               (measure
                (lambda (z)
                  (let* ((unit (/ z 100.0)) (pad (round (* 18 unit)))
                         (gap (round (* 13 unit))) (top (round (* 140 unit)))
                         (cw (- width (* 2 pad))) (room (- height top (round (* 12 unit)))))
                    (when (and (or (>= z 85) (eql preferred 75))
                               (<= z limit) (>= cw (* 663 unit)))
                      (let ((sizes
                             (cl-loop for row in rows for id = (plist-get row :id)
                                      for here = (equal selected id)
                                      collect (workbench-delivery--row-size
                                               row (/ cw unit) (and people here)
                                               (or (and here key) (member id opened)) (/ room unit)))))
                        (when (if rows (nth pos sizes) (>= room (* 340 unit)))
                          (list z unit pad gap top cw room sizes)))))))
               (choices (delq nil (mapcar measure levels)))
               (choice (if preferred (car choices) (workbench-delivery--fit-rows choices))))
    (when choice
      (pcase-let* ((`(,zoom ,unit ,pad ,gap ,top ,cw ,room ,sizes) choice)
                   (hs (mapcar (lambda (size) (if size (round (* unit (plist-get size :height)))
                                                (1+ room))) sizes))
                   (scale (lambda (rect) (mapcar (lambda (n) (round (* unit n))) rect)))
                   (first pos) (used (or (nth pos hs) 0))
                   (y top) (cards nil) (hits nil) (tables nil))
        (while (and (> first 0) (<= (+ used gap (nth (1- first) hs)) room))
          (cl-decf first)
          (cl-incf used (+ gap (nth first hs))))
        (cl-loop for row in (nthcdr first rows) for size in (nthcdr first sizes)
                 for h in (nthcdr first hs) for id = (plist-get row :id)
                 while (<= (+ y h) (+ top room))
                 do (let* ((rect (list pad y cw h))
                           (table (workbench-delivery--story-table
                                   row (mapcar (lambda (n) (/ n unit)) rect)
                                   size (and (equal id selected) key) (cdr (assoc id offsets)))))
                      (push (cons row rect) cards)
                      (push (cons id table) tables)
                      (push (cons id rect) hits)
                      (when (plist-get row :story-cards)
                        (push (list (cons 'fold id) pad y (round (* cw 0.32)) (round (* unit 102))) hits))
                      (push (list (cons 'tasks id) pad (+ y (round (* unit 103)))
                                  (round (* cw 0.32)) (round (* unit 33))) hits)
                      (dolist (item (plist-get table :cards))
                        (push (cons (cons id (plist-get (car item) :key)) (funcall scale (cdr item)))
                              hits)))
                    (cl-incf y (+ h gap)))
        (list :mode 'rows :width width :height height :k k :columns columns :zoom zoom
              :unit unit :pad pad :gap gap :top top :bottom y :area (- height y pad)
              :first first :position pos :cards (nreverse cards) :hits hits
              :tables tables :people people :child key :opened opened)))))

(defun workbench-delivery--workflow-layout (viewport row selected preferred)
  "Lay out the page for workflow ROW in logical VIEWPORT with SELECTED in view.
The Feature sits on top. Cards for active work, Next and Done follow in a
grid sized to the window. Return nil when the window is too small, so the
caller shows the native page."
  (pcase-let* ((`(,width ,height ,k ,columns) viewport))
    (when row
      (let* ((levels (reverse workbench-cc-canvas--zoom-levels))
             (limit (or preferred 115))
             (zoom (cl-loop for z in levels
                            for u = (/ z 100.0)
                            when (and (<= z limit) (>= width (* 520 u))
                                      (>= height (* u (+ 110 96 12 18 28 104))))
                            return z)))
        (when zoom
          (let* ((unit (/ zoom 100.0))
                 (wd (/ width unit)) (hd (/ height unit))
                 (pad 18) (gap 12) (card-h 104) (title-h 28)
                 (cols (max 1 (min 5 (floor (+ (- wd (* 2 pad)) gap) (+ 300 gap)))))
                 (card-w (/ (- wd (* 2 pad) (* gap (1- cols))) cols))
                 (groups (workbench-delivery--workflow-cards row))
                 (budget (- hd 110 96 gap pad))
                 (y (+ 110 96 gap))
                 ;; Each Feature is a card of its own, selectable like a Story.
                 (objects (seq-take (plist-get row :feature-objects) 3))
                 (fcount (length objects))
                 (fw (if (> fcount 0)
                         (/ (- wd (* 2 pad) (* gap (1- fcount))) fcount)
                       (- wd (* 2 pad))))
                 (feature-cards (cl-loop for object in objects for i from 0
                                         collect (cons object (list (+ pad (* i (+ fw gap))) 100 fw 86))))
                 sections cards order)
            (dolist (spec '((:active "ACTIVE") (:next "NEXT") (:done "DONE")))
              (let* ((items (plist-get groups (car spec)))
                     (rows-needed (ceiling (length items) cols))
                     (fit (floor (- budget title-h) (+ card-h gap)))
                     (rows (if (and (null items) (eq (car spec) :active)) 0
                             (min rows-needed (max 0 fit)))))
                (when (or items (eq (car spec) :active))
                  (when (>= budget (+ title-h (if (> rows 0) card-h 24)))
                    (let ((shown (seq-take items (* rows cols))))
                      (push (list :title (cadr spec) :y y :total (length items)
                                  :shown (length shown) :empty (null items))
                            sections)
                      (cl-loop for card in shown for i from 0
                               for x = (+ pad (* (% i cols) (+ card-w gap)))
                               for cy = (+ y title-h (* (/ i cols) (+ card-h gap)))
                               do (push (cons card (list x cy card-w card-h)) cards)
                                  (push (plist-get card :key) order))
                      (let ((used (+ title-h (if shown (* (ceiling (length shown) cols) (+ card-h gap)) 28))))
                        (cl-decf budget used) (cl-incf y used)))))))
            (setq cards (nreverse cards) order (nreverse order) sections (nreverse sections))
            (setq order (append (mapcar (lambda (f) (plist-get (car f) :key)) feature-cards) order))
            (let* ((target (if (member selected order) selected (car order)))
                   (scale (lambda (rect) (mapcar (lambda (n) (round (* n unit))) rect)))
                   (hits (append
                          (mapcar (lambda (c) (cons (plist-get (car c) :key) (funcall scale (cdr c))))
                                  (append feature-cards cards))
                          ;; With no Feature, the panel itself links one by hand.
                          (unless feature-cards
                            (list (cons #'workbench-delivery-feature
                                        (funcall scale (list pad 100 (- wd (* 2 pad)) 86))))))))
              (list :mode 'workflow :width width :height height :k k :columns columns :zoom zoom
                    :unit unit :pad pad :gap gap :cards cards :feature-cards feature-cards
                    :more-features (max 0 (- (length (plist-get row :feature-objects)) 3))
                    :sections sections :order order
                    :target target :hits hits :first 0 :position 0))))))))

(defun workbench-delivery--grid-step (layout key direction &optional from)
  "Return (KEY . RECT) for the card reached from KEY in DIRECTION on LAYOUT.
DIRECTION is `left', `right', `up' or `down'. FROM is the rectangle the
selection is on when KEY has several cards, as a Feature that is also
active work does. Sideways moves stay on the same row. Vertical moves go
to the nearest row and the card whose left edge is closest, so a wide
card leads to the first card below it. At an edge return the current
card. Without a known KEY return the first card."
  (let* ((cards (cl-loop for (id . rect) in (plist-get layout :hits)
                         when (stringp id) collect (cons id rect)))
         (here (or (and from (member (cons key from) cards) from)
                   (cdr (assoc key cards)))))
    (if (not here) (car cards)
      (pcase-let* ((`(,x ,y ,w ,_) here)
                   (centre (+ x (/ w 2.0)))
                   (sign (if (memq direction '(right down)) 1 -1))
                   (best nil) (score nil))
        (dolist (card cards)
          (pcase-let* ((`(,_ ,cx ,cy ,cw ,_) card)
                       (dx (- (+ cx (/ cw 2.0)) centre)) (dy (- cy y))
                       (s (cond ((equal (cdr card) here) nil)
                                ((memq direction '(left right))
                                 (and (= dy 0) (> (* sign dx) 0) (list (abs dx))))
                                (t (and (> (* sign dy) 0) (list (abs dy) (abs (- cx x))))))))
            (when (and s (or (not score) (workbench-delivery--closer-p s score)))
              (setq best card score s))))
        (or best (cons key here))))))

(defun workbench-delivery--closer-p (a b)
  "Compare distance lists A and B lexicographically, nearest first."
  (cond ((null a) nil) ((null b) t)
        ((< (car a) (car b)) t) ((> (car a) (car b)) nil)
        (t (workbench-delivery--closer-p (cdr a) (cdr b)))))

(load! "delivery-paint")

(defun workbench-delivery--paint (layout data &optional old previous)
  "Paint LAYOUT in the Canvas pixel vector DATA.
OLD limits drawing to the old and current workflow. PREVIOUS is the
prior layout for a Story move. Repaint only the two changed Story rows
if they are still in the same viewport."
  (let* ((k (plist-get layout :k)) (zoom (plist-get layout :zoom))
         (width (plist-get layout :width)) (height (plist-get layout :height))
         (unit (plist-get layout :unit))
         (colours (workbench-delivery--palette))
         (surface (workbench-canvas-make-surface (* width k) (* height k)
                                                (unless old (plist-get colours :bg)) data))
         (brush (workbench-delivery--make-brush :surface surface :colours colours
                                                 :fonts (workbench-cc-canvas--fonts k zoom)
                                                 :scale (* k unit)))
         (model workbench-delivery--model)
         (cards (plist-get layout :cards))
         (w (/ width unit)) (bottom (/ (plist-get layout :bottom) unit))
         (area (/ (plist-get layout :area) unit)))
    (unless old (workbench-delivery--paint-header brush layout model w))
    (dolist (card cards)
      (let* ((id (plist-get (car card) :id))
             (selected (equal id workbench-delivery--selected)))
        (when (or (not old) selected (equal id old))
          (if (eq (plist-get layout :mode) 'rows)
              (let ((table (cdr (assoc id (plist-get layout :tables)))))
                (unless (and previous
                             (workbench-delivery--paint-story-focus
                              brush (car card) table (cdr (assoc id (plist-get previous :tables)))))
                  (workbench-delivery--paint-row
                   brush (car card) selected (mapcar (lambda (number) (/ number unit)) (cdr card))
                   table (and selected (plist-get layout :people)))))
            (workbench-delivery--paint-card
             brush (car card) selected (mapcar (lambda (number) (/ number unit)) (cdr card)))))))
    (cond ((null cards) (workbench-delivery--paint-empty brush w))
          ((eq (plist-get layout :mode) 'rows))
          ((< area 66))
          ((plist-get layout :expanded)
           (workbench-delivery--paint-branch brush (workbench-delivery--row) bottom w area))
          ((not old) (workbench-delivery--paint-signals brush model bottom w area)))))

(defun workbench-delivery--remember-canvas (layout)
  "Keep each open workflow's scroll position when LAYOUT changes."
  (setq workbench-delivery--canvas layout)
  (pcase-dolist (`(,id . ,table) (plist-get layout :tables))
    (setf (alist-get id workbench-delivery--story-offsets nil nil #'equal) (plist-get table :first))))

(defun workbench-delivery--repaint-story ()
  "Update just the active Story table, its hit targets and focus outline.
Changing levels, pages or geometry still goes through the full renderer."
  (let* ((layout workbench-delivery--canvas)
         (viewport (mapcar (lambda (k) (plist-get layout k)) '(:width :height :k :columns)))
         (key (cdr-safe workbench-delivery--target)))
    (when (and key workbench-cc-canvas--image (plist-get layout :child))
      (let ((next (workbench-delivery--rows-layout
                   viewport workbench-delivery--model workbench-delivery--selected
                   (plist-get layout :zoom) (plist-get layout :people) key
                   workbench-delivery--open-flows workbench-delivery--story-offsets)))
        (when (and (equal (plist-get layout :cards) (plist-get next :cards))
                   (assoc workbench-delivery--target (plist-get next :hits)))
          (workbench-delivery--remember-canvas next)
          (workbench-delivery--paint next (plist-get (cdr workbench-cc-canvas--image) :data)
                                     workbench-delivery--selected layout)
          (workbench-cc-canvas--refresh workbench-cc-canvas--image)
          t)))))

(defun workbench-delivery--repaint-focus (old)
  "Refresh only the changed cards on the current page. Return nil if it changed."
  (let ((layout workbench-delivery--canvas))
    (when (and workbench-cc-canvas--image (not (plist-get layout :people))
               (not (plist-get layout :child))
               (>= (plist-get layout :width) (* 690 (plist-get layout :unit)))
               (assoc workbench-delivery--selected (plist-get layout :hits)))
      (workbench-delivery--paint layout (plist-get (cdr workbench-cc-canvas--image) :data) old)
      (workbench-cc-canvas--refresh workbench-cc-canvas--image)
      t)))

(defun workbench-delivery--render-canvas (layout)
  "Render the live overview or workflow page using a real Canvas and LAYOUT."
  (let* ((k (plist-get layout :k)) (zoom (plist-get layout :zoom))
         (image (workbench-cc-canvas--image (* (plist-get layout :width) k)
                                            (* (plist-get layout :height) k) k)))
    (if (eq (plist-get layout :mode) 'workflow)
        (workbench-delivery--paint-workflow layout (plist-get (cdr image) :data))
      (workbench-delivery--paint layout (plist-get (cdr image) :data)))
    (workbench-cc-canvas--refresh image)
    (erase-buffer)
    (workbench-cc--prepare-text 0)
    (setq-local truncate-lines t word-wrap nil line-spacing nil cursor-type nil
                cursor-in-non-selected-windows nil evil-normal-state-cursor '(nil))
    (workbench-delivery--remember-canvas layout)
    (insert (propertize " " 'display image 'pointer 'arrow) "\n")
    (let* ((width (- (plist-get layout :columns) 3))
           (zoom-controls (workbench-cc-canvas--zoom-controls zoom (- width 28)))
           (room (- width (length zoom-controls))))
      (insert "  " zoom-controls)
      (dolist (item (if (eq (plist-get layout :mode) 'workflow)
                        '(("j/k" . "move") ("RET" . "ticket") ("F" . "link Feature") ("n" . "next")
                          ("S" . "start") ("p" . "people") ("f" . "stories") ("T" . "Tasks") ("?" . "help")
                          ("q" . "back") ("R" . "refresh"))
                      (append
                       (if (plist-get layout :child)
                           '(("j/k" . "Stories") ("h/q" . "back") ("i" . "ticket") ("RET" . "evidence"))
                         '(("j/k" . "workflows") ("RET/l" . "Stories") ("i" . "Feature")))
                       '(("Tab" . "toggle") ("S-Tab" . "all") ("T" . "Tasks") ("?" . "help")
                         ("p" . "people") ("n" . "next") ("t" . "signals") ("P" . "assignments") ("O" . "workflow")
                         ("e" . "layout") ("w" . "manage") ("b" . "board")
                         ("u" . "backlog") ("R" . "refresh") ("f" . "stories") ("/" . "find")))))
        (let ((entry (concat (propertize (car item) 'face 'font-lock-keyword-face)
                             " " (cdr item) "   ")))
          (when (<= (length entry) room)
            (insert entry)
            (cl-decf room (length entry))))))
    (goto-char (point-min))))

(provide 'workbench-delivery-canvas)
;;; delivery-canvas.el ends here
