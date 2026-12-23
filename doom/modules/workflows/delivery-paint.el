;;; workflows/delivery-paint.el --- Theme-aware workflow cards -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'subr-x)
(require 'seq)
(defvar workbench-delivery--plan-error)
(declare-function workbench-cc-canvas--measure "command-centre-canvas-paint")
(declare-function workbench-cc-canvas--label "command-centre-canvas-paint")
(declare-function workbench-canvas-mix "../tools/canvas-draw")
(declare-function workbench-canvas-round-rect "../tools/canvas-draw")
(declare-function workbench-canvas-wrap "../tools/canvas-draw")
(declare-function workbench-delivery--count-label "delivery-model")
(declare-function workbench-delivery--people-label "delivery-model")
(declare-function workbench-delivery--stale-p "delivery-model")
(declare-function workbench-delivery--age-label "delivery-model")
(declare-function workbench-delivery--row-label "delivery-model")
(declare-function workbench-delivery--row-wip "delivery-model")
(declare-function workbench-delivery--readiness "delivery-model")
(declare-function workbench-delivery--marker "delivery-model")
(declare-function workbench-delivery--branch "delivery-model")
(declare-function workbench-delivery--comment-summary "delivery-model")
(declare-function workbench-delivery--outcome "delivery-model")
(declare-function workbench-delivery--delivery-day "delivery-text")
(declare-function workbench-delivery--next-label "delivery-text")
(declare-function workbench-delivery--value "delivery-model")
(declare-function workbench-delivery--progress "delivery-stories")

(defun workbench-delivery--colour (face attribute fallback)
  "Read an opaque ARGB colour from FACE's ATTRIBUTE or use FALLBACK."
  (let* ((name (face-attribute face attribute nil 'default))
         (rgb (and (stringp name) (color-values name))))
    (if rgb (logior #xff000000 (ash (ash (car rgb) -8) 16)
                    (ash (ash (cadr rgb) -8) 8) (ash (nth 2 rgb) -8))
      fallback)))

(defun workbench-delivery--palette ()
  "Derive layers from the active theme, retaining a readable text contrast."
  (let* ((bg (workbench-delivery--colour 'default :background #xff101218))
         (fg (workbench-delivery--colour 'default :foreground #xffe2e7ed))
         (accent (workbench-delivery--colour 'font-lock-keyword-face :foreground #xff69a8eb))
         (good (workbench-delivery--colour 'success :foreground #xff74ccac))
         (warn (workbench-delivery--colour 'warning :foreground #xffffbc61))
         (bad (workbench-delivery--colour 'error :foreground #xffff939d))
         (mix #'workbench-canvas-mix))
    (list :bg bg :fg fg :muted (funcall mix bg fg 0.72)
          :panel (funcall mix bg fg 0.048) :card (funcall mix bg fg 0.074)
          :line (funcall mix bg fg 0.18) :focus (funcall mix bg accent 0.118)
          :accent (funcall mix accent fg 0.26)
          :good (funcall mix good fg 0.2) :warn (funcall mix warn fg 0.14)
          :bad (funcall mix bad fg 0.16))))

(cl-defstruct (workbench-delivery--brush (:constructor workbench-delivery--make-brush))
  surface fonts colours scale)

(defun workbench-delivery--box (brush x y w h fill &optional radius stroke thickness)
  "Draw a design-space box with BRUSH at X Y of size W H.
FILL, RADIUS, STROKE and THICKNESS are shared by every card."
  (let ((s (workbench-delivery--brush-scale brush))
        (colours (workbench-delivery--brush-colours brush)))
    (workbench-canvas-round-rect
     (workbench-delivery--brush-surface brush)
     (round (* s x)) (round (* s y)) (round (* s w)) (round (* s h))
     (round (* s (or radius 0))) (if (integerp fill) fill (plist-get colours fill))
     (and stroke (if (integerp stroke) stroke (plist-get colours stroke)))
     (max 1 (round (* s (or thickness 1))))
     (plist-get colours :bg))))

(defun workbench-delivery--label-at (brush face text x y w colour &optional align)
  "Draw a FACE label with BRUSH, centring TEXT at X Y in W using COLOUR and ALIGN."
  (let ((s (workbench-delivery--brush-scale brush)))
    (workbench-cc-canvas--label
     (workbench-delivery--brush-surface brush)
     (nth face (workbench-delivery--brush-fonts brush))
     (when text (replace-regexp-in-string "[\t\n\r]+" " " text))
     (round (* s x)) (round (* s y)) (round (* s w))
     (if (integerp colour) colour (plist-get (workbench-delivery--brush-colours brush) colour))
     align)))

(defun workbench-delivery--paint-header (brush layout model width)
  "Draw MODEL header and summary on BRUSH with WIDTH and LAYOUT."
  (let* ((n (length (plist-get model :rows)))
         (narrow (< width 690))
         (tiny (< width 515))
         (pad 18) (w (- width (* 2 pad)))
         (partial (or workbench-delivery--plan-error (plist-get model :partial)))
         (last (if workbench-delivery--plan-error "Plan unavailable" (plist-get model :freshness)))
         (label #'workbench-delivery--label-at)
         (uncertain (or workbench-delivery--plan-error (plist-get model :uncertain)))
         (wip (plist-get model :wip))
         (limit (or (plist-get model :team-limit) (plist-get model :capacity)))
         (counts
          (list (list "Active workflows" "Active" (if uncertain "—"
                                                   (format "%d / %d" (plist-get model :active) n)))
                (list "Workflow WIP" "WIP" (if uncertain "—" (format "%s / %s" wip limit))
                      (and (> wip limit) :warn))
                (list "Outside workflows" "Outside" (workbench-delivery--count-label model :wip))
                (list "Due next 7 days" "Due 7d" (workbench-delivery--count-label model :due))
                (list "Done past 7 days" "Done 7d" (workbench-delivery--count-label model :recent) :good)))
         (slot (/ w (float (length counts)))))
    ;; A small motif showing three lines of work meeting at the top.
    (workbench-delivery--box brush pad 16 36 36 :focus 10)
    (dotimes (i 3)
      (workbench-delivery--box brush (+ pad 8 (* 8 i)) 25 4 (nth i '(18 12 16))
                                (nth i '(:accent :good :accent)) 2))
    (funcall label brush (if narrow 3 2)
             (if (and narrow (> n 1))
                 (format "%d of %d    %s" (1+ (plist-get layout :position)) n (plist-get model :name))
               (plist-get model :name))
             (+ pad 48) 24
             (- w (if narrow 48 350)) :fg)
    (funcall label brush 0
             (if narrow last
               (concat "Team delivery     /     Workflows"
                       (if (< (length (plist-get layout :cards)) n)
                           (format "    %d–%d of %d" (1+ (plist-get layout :first))
                                   (+ (plist-get layout :first) (length (plist-get layout :cards))) n)
                         "")))
             (+ pad 48) 46 (- w 48) (if (and narrow partial) :warn :muted))
    (unless narrow
      (funcall label brush 1 last (- width 323) 25 305 (if partial :warn :muted) 'right)
      (funcall label brush 0
               (cond ((> (or (plist-get model :feature-exceptions) 0) 0)
                      (format "%d Feature exception%s     ·     see workflows"
                              (plist-get model :feature-exceptions)
                              (if (= 1 (plist-get model :feature-exceptions)) "" "s")))
                     (partial "R   Retry refresh")
                     ((plist-get model :decisions)
                      (format "Decision notes   %d     ·     t   Details"
                              (length (plist-get model :decisions))))
                     (t (format "%d available     ·     p   People" (length (plist-get model :free)))))
               (- width 300) 47 282
               (if (> (or (plist-get model :feature-exceptions) 0) 0) :warn :muted) 'right))
    (workbench-delivery--box brush pad 65 w 59 :panel 11)
    (cl-loop for (long short value tone) in counts for i from 0
             for left = (+ pad (* i slot)) do
             (when (> i 0) (workbench-delivery--box brush left 78 1 33 :line))
             (funcall label brush (if tiny 3 2) (format "%s" (or value "—"))
                      left 84 slot (or (and (or (null value) (equal value "—")) :warn) tone :fg) 'centre)
             (funcall label brush 0 (if narrow short long) left 109 slot :muted 'centre))))

(defun workbench-delivery--paint-feature (brush feature x y width)
  "Draw separate Story counts for FEATURE at X Y with BRUSH in WIDTH."
  (let* ((total (plist-get feature :total))
         (complete (plist-get feature :complete))
         (done (length (plist-get feature :done)))
         (doing (length (plist-get feature :doing)))
         (label #'workbench-delivery--label-at))
    (funcall label brush 1
             (cond ((plist-get feature :multiple)
                    (format "Features  %s" (string-join (plist-get feature :keys) ", ")))
                   (feature (format "Feature  %s   ·   %s" (plist-get feature :key)
                                    (or (plist-get feature :summary) "Feature unavailable")))
                   (t "F    Link a Feature"))
             x (+ y 83) width (cond ((plist-get feature :multiple) :warn) (feature :fg) (t :accent)))
    (workbench-delivery--box brush x (+ y 101) width 4 :line 2)
    (when (and complete (> total 0))
      (let ((filled (* width (/ (float done) total))))
        (when (> done 0) (workbench-delivery--box brush x (+ y 101) filled 4 :good 2))
        (when (> doing 0)
          (workbench-delivery--box brush (+ x filled) (+ y 101)
                                    (* width (/ (float doing) total)) 4 :accent 2))))
    (funcall label brush 0
             (if (plist-get feature :multiple)
                 (format "Exception: %d Features in this workflow" (length (plist-get feature :keys)))
               (workbench-delivery--progress feature))
             x (+ y 119) width
             (if (or (plist-get feature :multiple) (and feature (not complete))) :warn :muted))))

(defun workbench-delivery--paint-card (brush row selected rect)
  "Paint one workflow ROW on BRUSH inside RECT, highlighting SELECTED."
  (pcase-let* ((`(,left ,top ,w ,h) rect)
               (x (+ left 17)) (width (- w 34))
               (flow (plist-get row :flow)) (feature (plist-get row :feature))
               (state (plist-get row :state))
               (issue (plist-get row :focus))
               (marker (workbench-delivery--marker issue))
               (reserve (+ 8 (/ (workbench-cc-canvas--measure
                                 (car (workbench-delivery--brush-fonts brush)) marker)
                                (workbench-delivery--brush-scale brush))))
               (wip (or (plist-get row :wip-display) (plist-get row :wip))) (limit (plist-get flow :limit))
               (choice (plist-get row :next))
               (next (plist-get row :candidates))
               (first (or choice (car next)))
               (second (seq-find (lambda (i) (not (equal (plist-get i :key)
                                                          (plist-get first :key)))) next))
               (known (plist-get row :queue-known))
               (stage (pcase state ('active :accent) ('unknown :warn) ('done :good) (_ :muted)))
               (value (cond ((plist-get row :conflict) "Story planned elsewhere. Check the Feature link.")
                            ((plist-get row :mismatch) "Check the Feature link on current work")
                            ((plist-get flow :exception)
                             (concat "WIP exception   " (plist-get flow :exception)))
                            ((> wip limit) "In progress above the workflow limit")
                            (issue (workbench-delivery--value issue))
                            (t (or (plist-get flow :intent) "w    Set the workflow purpose"))))
               (body (nth 1 (workbench-delivery--brush-fonts brush)))
               (lines (workbench-canvas-wrap (car body) (string-join (split-string value) " ")
                                             (round (* width (workbench-delivery--brush-scale brush)))
                                             2 (cdr body))))
    (cl-labels ((label (font text y colour &optional right room)
                  (workbench-delivery--label-at brush font text x (+ top y)
                                                (or room width) colour (and right 'right))))
      (workbench-delivery--box brush left top w h (if selected :focus :card) 14
                                (if selected :accent :line) (if selected 2 1))
      (label 2 (plist-get flow :name) 26 :fg nil (- width 80))
      (label 1 (concat "WIP  " (workbench-delivery--row-wip row))
             26 (cond ((or (eq state 'unknown) (> wip limit)) :warn)
                      ((eq state 'done) :good) (t :muted)) t)
      (label 1 (workbench-delivery--people-label row) 51 :muted)
      (workbench-delivery--paint-feature brush feature x top width)
      (workbench-delivery--box brush x (+ top 137) width 1 :line)
      (label 0 "YESTERDAY" 156 :muted)
      (when-let* (((plist-get row :yesterday-known))
                  (resolved (car (plist-get row :yesterday))))
        (label 0 (concat "Resolved   " (plist-get resolved :key)) 156 :good t))
      (label 1 (workbench-delivery--delivery-day row) 177 :fg)
      (label 0 (upcase (concat (workbench-delivery--row-label row)
                                (when issue (concat "    " (plist-get issue :key)))))
             210 stage nil (- width reserve))
      (label 0 marker 210 :warn t)
      (label 2 (workbench-delivery--outcome row) 235 :fg)
      (cl-loop for line in lines for y from 262 by 18 do
               (label 1 line y (if (or (> wip limit) (plist-get row :mismatch)
                                        (plist-get row :conflict)) :warn :muted)))
      (when issue
        (label 0 (format "Updated %s   ·   %s"
                         (workbench-delivery--age-label (plist-get issue :updated))
                         (workbench-delivery--comment-summary issue))
               306 (if (or (workbench-delivery--stale-p issue)
                           (memq (plist-get issue :comment-state) '(nil unavailable partial)))
                       :warn :muted)))
      (workbench-delivery--box brush x (+ top 325) width 1 :line)
      (label 0 (format "NEXT   ·   %s" (if known (length next) "—")) 345 :accent)
      (if-let* ((previous (plist-get row :previous-choice)))
          (label 0 (concat "Check choice   " previous) 345 :warn t)
        (when (and known first)
          (label 0 (concat (if choice "Chosen" "By rank")
                           "   ·   " (workbench-delivery--readiness first))
                 345 (if (plist-get first :prepared) :good :muted) t)))
      (label 1 (concat (when (and known first)
                         (concat (plist-get first :key) (if (plist-get first :over-day) "  >24h   " "   ")))
                       (workbench-delivery--next-label row)) 369 (if known :fg :warn))
      (when (and known second)
        (label 1 (format "%s%s   %s" (plist-get second :key)
                         (if (plist-get second :over-day) "  >24h" "") (plist-get second :summary))
               391 :muted)))))

(defun workbench-delivery--paint-row (brush row selected rect &optional full)
  "Paint workflow ROW as one full-width strip on BRUSH inside RECT.
The columns read left to right: workflow and people, current work,
yesterday, then Next. The people and their Stories form a tree below them.
SELECTED draws the focus outline. FULL lifts the tree's line limit."
  (pcase-let* ((`(,left ,top ,w ,h) rect)
               (x (+ left 17)) (cw (- w 34))
               (wa (round (* cw 0.29))) (wb (round (* cw 0.33))) (wc (round (* cw 0.14)))
               (wd (- cw wa wb wc 54))
               (xb (+ x wa 18)) (xc (+ xb wb 18)) (xd (+ xc wc 18))
               (flow (plist-get row :flow)) (state (plist-get row :state))
               (issue (plist-get row :focus)) (marker (workbench-delivery--marker issue))
               (scale (workbench-delivery--brush-scale brush))
               (reserve (+ 8 (/ (workbench-cc-canvas--measure
                                 (car (workbench-delivery--brush-fonts brush)) marker) scale)))
               (wip (or (plist-get row :wip-display) (plist-get row :wip))) (limit (plist-get flow :limit))
               (choice (plist-get row :next)) (next (plist-get row :candidates))
               (first (or choice (car next)))
               (second (seq-find (lambda (i) (not (equal (plist-get i :key) (plist-get first :key))))
                                 next))
               (known (plist-get row :queue-known))
               (stage (pcase state ('active :accent) ('unknown :warn) ('done :good) (_ :muted)))
               (warn (or (> wip limit) (plist-get row :mismatch) (plist-get row :conflict)))
               (value (cond ((plist-get row :conflict) "Story planned elsewhere. Check the Feature link.")
                            ((plist-get row :mismatch) "Check the Feature link on current work")
                            ((plist-get flow :exception)
                             (concat "WIP exception   " (plist-get flow :exception)))
                            ((> wip limit) "In progress above the workflow limit")
                            (issue (workbench-delivery--value issue))
                            (t (or (plist-get flow :intent) "w    Set the workflow purpose"))))
               (body (nth 1 (workbench-delivery--brush-fonts brush)))
               (lines (workbench-canvas-wrap (car body) (string-join (split-string value) " ")
                                             (round (* wb scale)) 2 (cdr body))))
    (cl-labels ((label (font text lx y colour &optional right room)
                  (workbench-delivery--label-at brush font text lx (+ top y) room colour
                                                (and right 'right))))
      (workbench-delivery--box brush left top w h (if selected :focus :card) 14
                                (if selected :accent :line) (if selected 2 1))
      (dolist (edge (list xb xc xd))
        (workbench-delivery--box brush (- edge 9) (+ top 14) 1 104 :line))
      ;; Workflow, people and Feature.
      (label 2 (plist-get flow :name) x 16 :fg nil (max 60 (- wa 170)))
      (label 1 (workbench-delivery--wip-label row) x 18
             (cond ((or (eq state 'unknown) (> wip limit)) :warn) ((eq state 'done) :good) (t :muted))
             t wa)
      (label 1 (workbench-delivery--people-label row) x 44 :muted nil wa)
      (workbench-delivery--paint-feature brush (plist-get row :feature) x (- top 13) wa)
      ;; Current work.
      (label 0 (upcase (concat (workbench-delivery--row-label row)
                                (when issue (concat "    " (plist-get issue :key)))))
             xb 16 stage nil (- wb reserve))
      (label 0 marker xb 16 :warn t wb)
      (label 2 (workbench-delivery--outcome row) xb 34 :fg nil wb)
      (cl-loop for line in lines for y from 62 by 18 do
               (label 1 line xb y (if warn :warn :muted) nil wb))
      (when issue
        (label 0 (format "Updated %s   ·   %s" (workbench-delivery--age-label (plist-get issue :updated))
                         (workbench-delivery--comment-summary issue))
               xb 104 (if (or (workbench-delivery--stale-p issue)
                              (memq (plist-get issue :comment-state) '(nil unavailable partial)))
                          :warn :muted)
               nil wb))
      ;; Yesterday.
      (label 0 "YESTERDAY" xc 16 :muted nil wc)
      (when-let* (((plist-get row :yesterday-known)) (resolved (car (plist-get row :yesterday))))
        (label 0 (concat "Resolved   " (plist-get resolved :key)) xc 34 :good nil wc))
      (label 1 (workbench-delivery--delivery-day row) xc 56 :fg nil wc)
      (when-let* ((summary (workbench-delivery--delivery-summary row)))
        (let ((tone (pcase (cdr summary) ('good :good) ('warn :warn) (_ :muted))))
          ;; The column is narrow. Put each clause on its own line.
          (cl-loop for part in (split-string (car summary) "  ·  ") for y from 84 by 16
                   do (label 0 part xc y tone nil wc))))
      ;; Next.
      (label 0 (format "NEXT   ·   %s" (if known (length next) "—")) xd 16 :accent nil wd)
      (if-let* ((previous (plist-get row :previous-choice)))
          (label 0 "Check choice" xd 16 :warn t wd)
        (when (and known first)
          (label 0 (if choice "Chosen" "By rank") xd 16 :muted t wd)))
      (label 1 (concat (when (and known first)
                         (concat (plist-get first :key) (if (plist-get first :over-day) "  >24h   " "   ")))
                       (workbench-delivery--next-label row))
             xd 40 (if known :fg :warn) nil wd)
      (when (and known second)
        (label 1 (format "%s%s   %s" (plist-get second :key)
                         (if (plist-get second :over-day) "  >24h" "") (plist-get second :summary))
               xd 62 :muted nil wd))
      (when (and known first)
        (label 0 (workbench-delivery--readiness first) xd 88
               (if (plist-get first :prepared) :good :muted) nil wd))
      ;; The people in this workflow, each with their open Stories, inside the card.
      (workbench-delivery--paint-tree brush row x (+ top 122) cw (- h 122) full))))

(defun workbench-delivery--tree-entries (row)
  "List the people of ROW and each one's open Stories as flat tree entries."
  (cl-loop for person in (plist-get row :assigned)
           collect (list :person person)
           append (mapcar (lambda (story) (list :story story)) (plist-get person :stories))))

(defun workbench-delivery--tree-shape (row width full)
  "Return (LINES COLUMNS MORE) for the tree of ROW across WIDTH design units.
A collapsed card shows up to six lines. FULL shows up to thirty."
  (let* ((n (length (workbench-delivery--tree-entries row)))
         (columns (if (>= width 1000) 2 1))
         (cap (if full 30 6))
         (lines (min cap (ceiling n columns))))
    (list lines columns (max 0 (- n (* lines columns))))))

(defun workbench-delivery--row-height (row width full)
  "Return the design height of the card for ROW across WIDTH design units."
  (pcase-let ((`(,lines ,_ ,more) (workbench-delivery--tree-shape row width full)))
    (if (zerop lines) 124
      (+ 138 (* lines 22) (if (> more 0) 18 0)))))

(defun workbench-delivery--paint-tree (brush row x y w h full)
  "Draw the people of ROW with their open Stories at X Y in W by H on BRUSH.
FULL lifts the line limit. Work outside the Feature carries its own tag."
  (let ((entries (workbench-delivery--tree-entries row)))
    (when entries
      (pcase-let* ((`(,lines ,columns ,more) (workbench-delivery--tree-shape row (+ w 34) full))
                   (slot (/ (- w (* 24 (1- columns))) columns))
                   (label #'workbench-delivery--label-at))
        (workbench-delivery--box brush x y w 1 :line)
        (cl-loop for entry in entries for i from 0
                 for col = (/ i lines) for line = (% i lines)
                 while (< col columns) do
                 (let ((ex (+ x (* col (+ slot 24)))) (ey (+ y 12 (* line 22))))
                   (pcase entry
                     (`(:person ,p)
                      (let ((delivery (workbench-delivery--person-delivery-text p)))
                        (funcall label brush 0
                                 (concat (upcase (plist-get p :name))
                                         (cond ((not (plist-get p :known)) "    unavailable")
                                               ((not (plist-get p :linked)) "    link a Jira account")
                                               ((null (plist-get p :stories)) "    no active work")
                                               (t ""))
                                         (when delivery (concat "    ·    " (car delivery))))
                                 ex (+ ey 2) slot
                                 (cond ((eq (cdr delivery) 'warn) :warn)
                                       ((eq (cdr delivery) 'good) :good)
                                       ((and (plist-get p :known) (plist-get p :linked)) :accent)
                                       (t :muted)))))
                     (`(:story ,s)
                      (funcall label brush 1
                               (format "%s    %s    %s%s" (plist-get s :key)
                                       (or (plist-get s :status) "?") (or (plist-get s :summary) "")
                                       (if (plist-get s :note) (concat "    ·    " (plist-get s :note)) ""))
                               (+ ex 14) ey (- slot 14)
                               (cond ((plist-get s :note) :warn)
                                     ((equal (plist-get s :status) workbench-jira-status-wip) :fg)
                                     (t :muted)))))))
        (when (> more 0)
          (funcall label brush 0 (format "+%d more    ·    Tab   Show all" more)
                   x (+ y 12 (* lines 22)) w :warn 'right))))))

(defun workbench-delivery--paint-signals (brush model y w h)
  "Use the remaining W and H below Y for direct team evidence on BRUSH from MODEL."
  (let* ((n (if (> w 910) 3 (if (> w 610) 2 1)))
         (slot (/ (- w 36 (* (1- n) 14)) n))
         (sources '((:outside :outside-count "Outside workflows")
                    (:due :due-count "Due in the next 7 days")
                    (:recent :recent-count "Done in the past 7 days")))
         (label #'workbench-delivery--label-at))
    (cl-loop for (key count title) in (seq-take sources n)
             for x from 18 by (+ slot 14)
             for items = (plist-get model key)
             for known = (numberp (plist-get model count)) do
             (workbench-delivery--box brush x y slot h :panel 11)
             (funcall label brush 3 title (+ x 17) (+ y 22) (- slot 34) :fg)
             (funcall label brush 0 (cond ((not known) "Unavailable") ((eq key :outside) "t   Details") (t ""))
                      (+ x 17) (+ y 22) (- slot 34) (if known :muted :warn) 'right)
             (when known
               (if items
                   (cl-loop for item in items for dy from 49 by 24
                            while (<= dy (- h 10)) do
                            (funcall label brush 1
                                     (format "%s    %s" (plist-get item :key) (plist-get item :summary))
                                     (+ x 17) (+ y dy) (- slot 34) :muted))
                 (funcall label brush 1 "None recorded" (+ x 17) (+ y 49) (- slot 34) :muted))))))

(defun workbench-delivery--paint-branch (brush row y w h)
  "Open a Story branch for ROW across W by H at Y on BRUSH."
  (let* ((feature (plist-get row :feature))
         (name (plist-get (plist-get row :flow) :name))
         (label #'workbench-delivery--label-at)
         (wide (>= w 720)))
    (workbench-delivery--box brush 18 y (- w 36) h :panel 11)
    (funcall label brush 3 (format "%s    /    %s" name (or (plist-get feature :summary)
                                                              "Current work"))
             35 (+ y 22) (- w 200) :fg)
    (funcall label brush 0 "f   All Stories" 35 (+ y 22) (- w 70) :accent 'right)
    (let ((dy 51))
      (dolist (group (workbench-delivery--branch row))
        (dolist (story (cdr group))
          (when (< dy (- h 7))
            (funcall label brush 0 (concat "  •    " (car group)) 35 (+ y dy) 107
                     (pcase (car group) ("Done" :good) ("Next" :fg) (_ :accent)))
            (funcall label brush 1 (concat (plist-get story :key)
                                           (when (and (not wide) (plist-get story :over-day)) "  >24h")
                                           "     " (plist-get story :summary))
                     150 (+ y dy) (- w (if wide 336 188)) :fg)
            (when wide
              (funcall label brush 0 (concat (when (plist-get story :over-day) ">24h old    ·    ")
                                             (or (plist-get story :status) "Unknown"))
                       35 (+ y dy) (- w 70) (if (plist-get story :over-day) :warn :muted) 'right))
            (cl-incf dy 24))))
      (when (= dy 51)
        (funcall label brush 1 (workbench-delivery--progress feature) 35 (+ y dy) (- w 70) :muted)))))

(defun workbench-delivery--paint-ticket-card (brush card selected rect)
  "Paint one ticket CARD on BRUSH inside design-unit RECT, outlining SELECTED."
  (pcase-let* ((`(,left ,top ,w ,h) rect)
               (x (+ left 14)) (width (- w 28))
               (status (plist-get card :status))
               (active (equal status workbench-jira-status-wip))
               (body (nth 1 (workbench-delivery--brush-fonts brush)))
               (lines (workbench-canvas-wrap (car body)
                                             (string-join (split-string (or (plist-get card :summary) "")) " ")
                                             (round (* width (workbench-delivery--brush-scale brush)))
                                             2 (cdr body))))
    (cl-labels ((label (font text y colour &optional right)
                  (workbench-delivery--label-at brush font text x (+ top y) width colour
                                                (and right 'right))))
      (workbench-delivery--box brush left top w h (if selected :focus :card) 12
                                (if selected :accent :line) (if selected 2 1))
      (label 0 (upcase (format "%s   ·   %s" (plist-get card :key) (or status "Status unknown")))
             14 (if active :accent :muted))
      (when (plist-get card :type) (label 0 (plist-get card :type) 14 :muted t))
      (cl-loop for line in lines for y from 36 by 19 do (label 1 line y :fg))
      (label 0 (concat (or (plist-get card :owner) "Unassigned")
                       (when (plist-get card :updated)
                         (format "   ·   Updated %s"
                                 (workbench-delivery--age-label (plist-get card :updated)))))
             (- h 24) :muted)
      (when-let* ((note (plist-get card :note))) (label 0 note (- h 24) :warn t)))))

(defun workbench-delivery--paint-feature-card (brush object entry selected multiple rect)
  "Paint Feature OBJECT as a card on BRUSH inside design-unit RECT.
ENTRY is (KEY . SOURCE). MULTIPLE marks one of several Features as an exception.
SELECTED draws the focus outline, as for a Story card."
  (pcase-let* ((`(,left ,top ,w ,h) rect)
               (x (+ left 16)) (width (- w 32))
               (source (cdr entry))
               (total (or (plist-get object :total) 0))
               (done (length (plist-get object :done)))
               (doing (length (plist-get object :doing)))
               (tone (if multiple :warn :accent)))
    (cl-labels ((label (font text y colour &optional right)
                  (workbench-delivery--label-at brush font text x (+ top y) width colour
                                                (and right 'right))))
      (workbench-delivery--box brush left top w h (if selected :focus :panel) 12
                                (cond (selected :accent) (multiple :warn) (t :line))
                                (if selected 2 1))
      (label 0 (upcase (concat "Feature   ·   " (plist-get object :key)
                               (when multiple "   ·   exception")))
             12 tone)
      (when (stringp source) (label 0 (format "held by %s" source) 12 :muted t))
      (label 2 (or (plist-get object :summary) "Feature unavailable") 28 :fg)
      (workbench-delivery--box brush x (+ top 56) width 4 :line 2)
      (when (and (plist-get object :complete) (> total 0))
        (when (> done 0) (workbench-delivery--box brush x (+ top 56) (* width (/ (float done) total)) 4 :good 2))
        (when (> doing 0)
          (workbench-delivery--box brush (+ x (* width (/ (float done) total))) (+ top 56)
                                    (* width (/ (float doing) total)) 4 :accent 2)))
      ;; A Feature whose Stories were not read, such as another project's, shows its status.
      (label 0 (cond ((plist-get object :foreign)
                      (format "%s   ·   other project, Stories not read" (or (plist-get object :status) "Status unknown")))
                     ((and (not (plist-get object :complete)) (plist-get object :status))
                      (format "%s   ·   Stories not read" (plist-get object :status)))
                     (t (workbench-delivery--progress object)))
             66 (if (or (plist-get object :complete) (plist-get object :status)) :muted :warn)))))

(defun workbench-delivery--paint-workflow (layout data)
  "Paint the workflow page of LAYOUT into the pixel vector DATA."
  (let* ((k (plist-get layout :k)) (zoom (plist-get layout :zoom))
         (width (plist-get layout :width)) (height (plist-get layout :height))
         (unit (plist-get layout :unit))
         (colours (workbench-delivery--palette))
         (surface (workbench-canvas-make-surface (* width k) (* height k) (plist-get colours :bg) data))
         (brush (workbench-delivery--make-brush :surface surface :colours colours
                                                 :fonts (workbench-cc-canvas--fonts k zoom)
                                                 :scale (* k unit)))
         (row (workbench-delivery--row)) (flow (plist-get row :flow))
         (feature (plist-get row :feature)) (wd (/ width unit)) (pad 18)
         (label #'workbench-delivery--label-at)
         (target (plist-get layout :target)))
    ;; Header: the workflow, its people and its capacity.
    (workbench-delivery--box brush pad 16 36 36 :focus 10)
    (dotimes (i 3)
      (workbench-delivery--box brush (+ pad 8 (* 8 i)) 25 4 (nth i '(18 12 16))
                                (nth i '(:accent :good :accent)) 2))
    (funcall label brush 2 (plist-get flow :name) (+ pad 48) 18 (- wd 400) :fg)
    (funcall label brush 0 (concat "Team delivery     /     Workflow     ·     "
                                   (workbench-delivery--people-label row))
             (+ pad 48) 50 (- wd 380) :muted)
    (funcall label brush 1 (workbench-delivery--wip-label row) (- wd 330) 22 312
             (if (> (or (plist-get row :wip-display) (plist-get row :wip)) (plist-get flow :limit)) :warn :muted) 'right)
    ;; The Features this workflow's people hold or that were linked by hand.
    (if (plist-get layout :feature-cards)
        (let ((multiple (cdr (plist-get layout :feature-cards))))
          (cl-loop for (object . rect) in (plist-get layout :feature-cards)
                   for entry in (plist-get row :features)
                   do (workbench-delivery--paint-feature-card
                       brush object entry (equal (plist-get object :key) target)
                       (or multiple (plist-get feature :multiple)) rect)))
      (workbench-delivery--box brush pad 100 (- wd (* 2 pad)) 86 :panel 12)
      (funcall label brush 2 "No Feature linked" (+ pad 18) 114 (- wd (* 2 pad) 36) :fg)
      (funcall label brush 1 "Nobody here holds a Feature. F  links one by hand."
               (+ pad 18) 146 (- wd (* 2 pad) 36) :muted))
    (when (> (or (plist-get layout :more-features) 0) 0)
      (funcall label brush 0 (format "+%d more Feature%s     ·     f   Stories"
                                     (plist-get layout :more-features)
                                     (if (= 1 (plist-get layout :more-features)) "" "s"))
               pad 92 (- wd (* 2 pad)) :warn 'right))
    ;; Ticket cards by section.
    (dolist (section (plist-get layout :sections))
      (funcall label brush 0
               (format "%s   ·   %d%s" (plist-get section :title) (plist-get section :total)
                       (if (> (plist-get section :total) (plist-get section :shown))
                           (format "     +%d more     f   Stories" (- (plist-get section :total)
                                                                    (plist-get section :shown)))
                         ""))
               pad (plist-get section :y) (- wd (* 2 pad)) :accent)
      (when (plist-get section :empty)
        (funcall label brush 1 "No active work for the people in this workflow"
                 pad (+ (plist-get section :y) 26) (- wd (* 2 pad)) :muted)))
    (dolist (card (plist-get layout :cards))
      (workbench-delivery--paint-ticket-card
       brush (car card) (equal (plist-get (car card) :key) target) (cdr card)))))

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

(defun workbench-delivery--hero-ops (issue feature width fonts scale colours)
  "Lay out the graphic header for ISSUE across WIDTH design units.
FEATURE is the Feature record for a Feature's Stories, or nil. FONTS and SCALE
size the text. Return (HEIGHT . OPS), each op a function of one brush."
  (let* ((pad 18) (inner (- width (* 2 pad))) (ops nil)
         (mix #'workbench-canvas-mix)
         (bg (plist-get colours :panel)) (fg (plist-get colours :fg))
         (measure (lambda (font text)
                    (/ (float (workbench-cc-canvas--measure (nth font fonts) text)) scale)))
         (status (plist-get issue :status))
         (tone (workbench-delivery--status-colour status colours))
         (y 30))
    (cl-labels
        ((op (fn) (push fn ops))
         (pill (x cy text fill ink font)
           (let ((w (+ 22 (funcall measure font text))))
             (op (lambda (b)
                   (workbench-delivery--box b x (- cy 12) w 24 fill 12)
                   (workbench-delivery--label-at b font text (+ x 11) cy w ink)))
             w)))
      ;; Row A: type, key and status.
      (let* ((ay y)                     ; the steps run later, so keep this row's own centre
             (type (upcase (or (plist-get issue :type) "Issue")))
             (w (pill pad ay type (funcall mix bg (plist-get colours :accent) 0.22) (plist-get colours :accent) 0))
             (key (plist-get issue :key))
             (status-text (upcase (or status "Status unknown")))
             (sw (+ 26 (funcall measure 0 status-text))))
        (op (lambda (b) (workbench-delivery--label-at b 1 key (+ pad w 12) ay 200 :muted)))
        (op (lambda (b)
              (workbench-delivery--box b (- width pad sw) (- ay 13) sw 26 (funcall mix bg tone 0.28) 13)
              (workbench-delivery--label-at b 0 status-text (- width pad sw) ay sw (funcall mix tone fg 0.12)
                                            'centre))))
      ;; Row B: the title, up to two lines.
      (let* ((title (string-join (split-string (or (plist-get issue :summary) (plist-get issue :key) "")) " "))
             (lines (workbench-canvas-wrap (car (nth 2 fonts)) title (round (* inner scale)) 2 (cdr (nth 2 fonts)))))
        (setq y (+ y 38))
        (dolist (line lines)
          (let ((cy y) (text line))
            (op (lambda (b) (workbench-delivery--label-at b 2 text pad cy inner :fg))))
          (cl-incf y 30))
        (setq y (+ y 10)))
      ;; Row C: owner, priority and dates as chips that wrap.
      (let* ((owner (plist-get issue :assignee)) (x pad) (row-y y)
             (chips nil))
        (push (list :avatar owner) chips)
        (when (plist-get issue :priority) (push (list :priority (plist-get issue :priority)) chips))
        (when (plist-get issue :created)
          (push (list :text (concat "Created " (workbench-delivery--age-label (plist-get issue :created)))
                      :muted) chips))
        (when (plist-get issue :updated)
          (push (list :text (concat "Updated " (workbench-delivery--age-label (plist-get issue :updated)))
                      (if (workbench-delivery--stale-p issue) :warn :muted)) chips))
        (when-let* ((due (plist-get issue :due)))
          (push (list :text (concat "Due " (substring due 0 (min 10 (length due)))) :warn) chips))
        (when-let* ((resolved (plist-get issue :resolved)))
          (push (list :text (concat "Resolved " (workbench-delivery--age-label resolved)) :good) chips))
        (dolist (chip (nreverse chips))
          (let* ((label (pcase (car chip)
                          (:avatar (or (nth 1 chip) "Unassigned"))
                          (:priority (nth 1 chip))
                          (_ (nth 1 chip))))
                 (lead (pcase (car chip) (:avatar 30) (:priority 16) (_ 0)))
                 (w (+ 20 lead (funcall measure 1 label))))
            (when (> (+ x w) (+ pad inner)) (setq x pad row-y (+ row-y 38)))
            (let ((cx x) (cy (+ row-y 17)) (kind (car chip)) (text label) (c (nth 2 chip)) (who owner))
              (op (lambda (b)
                    (workbench-delivery--box b cx (- cy 15) w 30 :card 15)
                    (pcase kind
                      (:avatar
                       (let* ((hue (aref [#xFF92CCFF #xFF88E0CF #xFFF1B4CC #xFFC5BAFF #xFFF4CBA3]
                                         (mod (sxhash-equal (or who "")) 5)))
                              (ink (funcall mix hue fg 0.3)))
                         (workbench-delivery--box b (+ cx 3) (- cy 12) 24 24 (funcall mix bg ink 0.25) 12)
                         (workbench-delivery--label-at b 0 (workbench-cc-canvas--initials who)
                                                       (+ cx 3) cy 24 (if who ink :muted) 'centre)
                         (workbench-delivery--label-at b 1 text (+ cx 36) cy (- w 40) :fg)))
                      (:priority
                       (workbench-delivery--box b (+ cx 12) (- cy 4) 8 8
                                                (workbench-delivery--priority-colour text colours) 4)
                       (workbench-delivery--label-at b 1 text (+ cx 28) cy (- w 30) :fg))
                      (_ (workbench-delivery--label-at b 1 text (+ cx 10) cy (- w 12) c))))))
            (cl-incf x (+ w 10))))
        (setq y (+ row-y 42)))
      ;; Row D: a Feature's Stories as one segmented bar.
      (when (and feature (plist-get feature :complete) (> (or (plist-get feature :total) 0) 0))
        (let* ((total (plist-get feature :total)) (done (length (plist-get feature :done)))
               (doing (length (plist-get feature :doing)))
               (discarded (length (plist-get feature :discarded)))
               (left (max 0 (- total done doing discarded)))
               (noun (if (plist-get feature :children) "children" "Stories"))
               (by y))
          (op (lambda (b)
                (workbench-delivery--box b pad by inner 12 :line 6)
                (let ((x pad))
                  (dolist (seg (list (cons done :good) (cons doing :accent)))
                    (when (> (car seg) 0)
                      (let ((w (* inner (/ (float (car seg)) total))))
                        (workbench-delivery--box b x by w 12 (cdr seg) 6)
                        (cl-incf x w)))))))
          (op (lambda (b)
                (workbench-delivery--label-at
                 b 1 (string-join
                      (delq nil (list (format "%d %s" total noun)
                                      (and (> done 0) (format "%d done" done))
                                      (and (> doing 0) (format "%d in progress" doing))
                                      (and (> left 0) (format "%d to do" left))
                                      (and (> discarded 0) (format "%d discarded" discarded))))
                      "     ")
                 pad (+ by 30) inner :muted)))
          (setq y (+ y 48))))
      (cons (+ y 12) (nreverse ops)))))

(defun workbench-delivery--hero-image (issue feature window)
  "Return (IMAGE . HEIGHT) for the graphic header of ISSUE in WINDOW, or nil.
FEATURE is the Feature record when ISSUE is a Feature with Stories."
  (when (and window (workbench-cc-canvas-available-p))
    (let* ((k (workbench-cc-canvas--pixel-scale (window-frame window)))
           (width (max 320 (min 1100 (- (window-body-width window t) 40))))
           (colours (workbench-delivery--palette))
           (fonts (workbench-cc-canvas--fonts k 100))
           (laid (workbench-delivery--hero-ops issue feature width fonts k colours))
           (height (car laid)) (ops (cdr laid))
           (image (create-image (make-vector (* width k height k) 0) 'canvas t
                                :id 'workbench-delivery-hero :scale 1
                                :data-width (* width k) :data-height (* height k)
                                :width width :height height :transform-smoothing nil))
           (surface (workbench-canvas-make-surface (* width k) (* height k)
                                                   (plist-get colours :bg)
                                                   (plist-get (cdr image) :data)))
           (brush (workbench-delivery--make-brush :surface surface :colours colours
                                                   :fonts fonts :scale k)))
      (workbench-delivery--box brush 0 0 width height :panel 14)
      (dolist (op ops) (funcall op brush))
      (canvas-refresh image t)
      (cons image height))))

(defun workbench-delivery--paint-empty (brush width)
  "Orient a first-time user on BRUSH in WIDTH without inventing team data."
  (let ((problem workbench-delivery--plan-error))
    (workbench-delivery--box brush 18 140 (- width 36) 340 :panel 12)
    (workbench-delivery--label-at
     brush 2 (if problem "Local plan unavailable" "Organise your workflows")
     42 187 (- width 84) (if problem :warn :fg))
    (cl-loop for text in (if problem
                             '("M-x workbench-delivery-reload" "M-x workbench-delivery-recover")
                           '("W    Create a workflow" "F     Link a Jira Feature"
                             "p     Add people and choose a lead" "n     Choose the next Story"
                             "b     Browse the Jira board"))
             for y from 235 by 40 do (workbench-delivery--label-at brush 3 text 42 y (- width 84) :muted))))

(provide 'workbench-delivery-paint)
;;; delivery-paint.el ends here
