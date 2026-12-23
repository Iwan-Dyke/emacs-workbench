;;; workflows/delivery-canvas.el --- Canvas workflow overview -*- lexical-binding: t; -*-

;; All layout and pointer geometry is in logical window pixels. Paint in
;; backing pixels only at the last step. Never rely on implicit image scaling.
(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(defvar workbench-cc-canvas--zoom-levels)
(defvar workbench-cc-canvas--image)
(defvar workbench-delivery--model)
(defvar workbench-delivery--canvas)
(defvar workbench-delivery--plan-error)
(defvar workbench-delivery--selected)
(defvar workbench-delivery--expanded)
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

(defun workbench-delivery--rows-layout (viewport model selected preferred expanded)
  "Stack the workflows in MODEL as full-width cards inside logical VIEWPORT.
Each card holds its people and their open Stories, so cards differ in height.
Choose the largest zoom up to PREFERRED that fits every card, keeping SELECTED
in view. Page by whole cards only when even the smallest zoom cannot show them
all. EXPANDED lifts the line limit of the selected card's tree. Return nil when
not even one card fits, so the caller shows the native tree."
  (pcase-let* ((`(,width ,height ,k ,columns) viewport)
               (rows (plist-get model :rows)) (n (length rows))
               (levels (reverse workbench-cc-canvas--zoom-levels))
               (limit (or preferred 115))
               (gap-u 10) (top-u 138) (pad-u 18)
               (heights (lambda (u)
                          (mapcar (lambda (r)
                                    (workbench-delivery--row-height
                                     r (/ (- width (* 2 pad-u u)) u)
                                     (and expanded (equal (plist-get r :id) selected))))
                                  rows)))
               (need (lambda (u hs) (+ top-u pad-u (apply #'+ hs) (* gap-u (max 0 (1- (length hs)))))))
               (fits (lambda (z all)
                       (let* ((u (/ z 100.0)) (hs (funcall heights u)))
                         (and (<= z limit) (>= width (* 700 u))
                              (>= height (* u (if rows (funcall need u (if all hs (list (car hs))))
                                                 (+ top-u pad-u 340))))))))
               (zoom (or (cl-loop for z in levels when (funcall fits z t) return z)
                         (cl-loop for z in levels when (funcall fits z nil) return z))))
    (when zoom
      (let* ((unit (/ zoom 100.0))
             (pad (round (* pad-u unit))) (gap (round (* gap-u unit)))
             (top (round (* unit top-u)))
             (hs (mapcar (lambda (h) (round (* unit h))) (funcall heights unit)))
             (room (- height top pad))
             (pos (or (cl-position selected rows :key (lambda (r) (plist-get r :id)) :test #'equal) 0))
             (first 0))
        ;; Scroll by whole cards until the selected card is on screen.
        (while (and (< first pos)
                    (> (+ (apply #'+ (seq-subseq hs first (1+ pos))) (* gap (- pos first))) room))
          (cl-incf first))
        (let* ((y top) (cw (- width (* 2 pad))) cards)
          (cl-loop for r in (nthcdr first rows) for h in (nthcdr first hs)
                   while (or (null cards) (<= (+ y h) (+ top room)))
                   do (push (cons r (list pad y cw h)) cards)
                      (setq y (+ y h gap)))
          (setq cards (nreverse cards))
          (let* ((hits (mapcar (lambda (card) (cons (plist-get (car card) :id) (cdr card))) cards))
                 (bottom y) (area (- height bottom pad)))
            (when (>= area (* 66 unit))
              (push (cons #'workbench-delivery-signals (list pad bottom cw area)) hits))
            (list :mode 'rows :width width :height height :k k :columns columns :zoom zoom
                  :unit unit :pad pad :gap gap :top top :bottom bottom :area area
                  :first first :position pos :cards cards :hits hits :expanded nil)))))))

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

(load! "delivery-paint")

(defun workbench-delivery--paint (layout data &optional old)
  "Paint LAYOUT in the Canvas pixel vector DATA.
When OLD is a previous selection on the same page, only two cards and
the open branch change. Full redraws always start with a clean surface."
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
              (workbench-delivery--paint-row
               brush (car card) selected (mapcar (lambda (number) (/ number unit)) (cdr card))
               workbench-delivery--expanded)
            (workbench-delivery--paint-card
             brush (car card) selected (mapcar (lambda (number) (/ number unit)) (cdr card)))))))
    (cond ((null cards) (workbench-delivery--paint-empty brush w))
          ((< area 66))
          ((plist-get layout :expanded)
           (workbench-delivery--paint-branch brush (workbench-delivery--row) bottom w area))
          ((not old) (workbench-delivery--paint-signals brush model bottom w area)))))

(defun workbench-delivery--repaint-focus (old)
  "Refresh only the changed cards on the current page. Return nil if it changed."
  (let ((layout workbench-delivery--canvas))
    (when (and workbench-cc-canvas--image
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
    (setq workbench-delivery--canvas layout)
    (insert (propertize " " 'display image 'pointer 'arrow) "\n")
    (let* ((width (- (plist-get layout :columns) 3))
           (zoom-controls (workbench-cc-canvas--zoom-controls zoom (- width 28)))
           (room (- width (length zoom-controls))))
      (insert "  " zoom-controls)
      (dolist (item (if (eq (plist-get layout :mode) 'workflow)
                        '(("j/k" . "move") ("RET" . "ticket") ("F" . "link Feature") ("n" . "next")
                          ("S" . "start") ("p" . "people") ("f" . "stories") ("?" . "help")
                          ("q" . "back") ("R" . "refresh"))
                      `(("j/k" . "move") ("RET" . "open workflow") ("i" . "ticket") ("?" . "help")
                        ("Tab" . ,(if (plist-get layout :expanded) "collapse" "expand")) ("p" . "people")
                        ("n" . "next") ("e" . "layout") ("w" . "workflow") ("b" . "board")
                        ("u" . "backlog") ("R" . "refresh") ("f" . "stories") ("/" . "find"))))
        (let ((entry (concat (propertize (car item) 'face 'font-lock-keyword-face)
                             " " (cdr item) "   ")))
          (when (<= (length entry) room)
            (insert entry)
            (cl-decf room (length entry))))))
    (goto-char (point-min))))

(provide 'workbench-delivery-canvas)
;;; delivery-canvas.el ends here
