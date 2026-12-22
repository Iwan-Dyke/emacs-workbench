;;; workflows/command-centre-canvas.el -*- lexical-binding: t; -*-

;; Jira kanban board for the work profile's command centre (ADR 0073).  The
;; whole board is one Emacs 32 `canvas' image that fills the window: a top bar
;; with the WIP gauges, five columns and one card per ticket.  Canvas has no
;; text drawing, so letters are painted pixel by pixel with the vendored
;; Spleen fonts (tools/canvas-draw.el).  The model and the layout are pure
;; functions of the board data, so batch tests cover them without a display.
;; Layout and painting use device pixels: with pixel scale K, one logical
;; pixel is K canvas pixels and the image is displayed at its logical size.

(require 'cl-lib)
(require 'seq)

(declare-function workbench-view-window "../tools/display")
(declare-function workbench-view-buffer "../tools/display")
(declare-function workbench-cc--prepare-text "command-centre-text")
(declare-function workbench-cc--open-ticket "command-centre-text")
(declare-function workbench-cc--insert-infra "command-centre-text")
(declare-function workbench-cc--greeting "command-centre")
(declare-function workbench-jira-days-since-update "../tools/jira")
(declare-function workbench-canvas-font "../tools/canvas-draw")
(declare-function workbench-canvas-make-surface "../tools/canvas-draw")
(declare-function workbench-canvas-mix "../tools/canvas-draw")
(declare-function workbench-canvas-fill-rect "../tools/canvas-draw")
(declare-function workbench-canvas-round-rect "../tools/canvas-draw")
(declare-function workbench-canvas-draw-text "../tools/canvas-draw")
(declare-function workbench-canvas-text-width "../tools/canvas-draw")
(declare-function workbench-canvas-truncate "../tools/canvas-draw")
(declare-function workbench-canvas-wrap "../tools/canvas-draw")
(declare-function canvas-refresh nil)

(defvar workbench-cc--buffer-name)
(defvar workbench-cc--last-viewport)
(defvar workbench-jira-stale-days)
(defvar workbench-jira-team-id)
(defvar workbench-jira-team-name)
(defvar workbench-jira-team-members)
(defvar workbench-jira-team-wip-limit)
(defvar workbench-jira-wip-limit)
(defvar workbench-jira-status-backlog)
(defvar workbench-jira-status-next)
(defvar workbench-jira-status-wip)
(defvar workbench-jira-status-review)
(defvar workbench-jira-status-done)

(defcustom workbench-cc-canvas-pixel-scale nil
  "Canvas pixels per logical pixel of the Jira board.
Nil follows the display: 2 on a Retina screen, so text is drawn at device
resolution.  Set 1 if repainting feels slow: the board is then drawn at
logical size and the display scales it up."
  :type '(choice (const :tag "Follow the display" nil) integer)
  :group 'workbench)

;;; ── Availability ───────────────────────────────────────────────────────────

(defun workbench-cc-canvas-available-p ()
  "Return non-nil when this Emacs can show a canvas image on this frame."
  (and (display-graphic-p) (image-type-available-p 'canvas) (fboundp 'canvas-refresh)))

(defun workbench-cc-canvas--pixel-scale ()
  "Return the canvas pixels per logical pixel."
  (max 1 (or workbench-cc-canvas-pixel-scale
             (and (fboundp 'frame-scale-factor) (round (frame-scale-factor)))
             1)))

;;; ── Board model (pure) ─────────────────────────────────────────────────────

(defconst workbench-cc-canvas--queues '(:backlog :next :wip :review :done)
  "Board columns, left to right.")

(defconst workbench-cc-canvas--short-queues '(:backlog :done)
  "Columns that show only a few cards and then a \"+N more\" footer.")

(defconst workbench-cc-canvas--short-limit 5
  "Cards shown in a short column.")

(defun workbench-cc-canvas--column-name (queue)
  "Return the configured Jira status name for QUEUE."
  (pcase queue
    (:backlog workbench-jira-status-backlog) (:next workbench-jira-status-next)
    (:wip workbench-jira-status-wip) (:review workbench-jira-status-review)
    (:done workbench-jira-status-done)))

(defun workbench-cc-canvas--error-p (raw)
  "Return non-nil when RAW is a failed fetch of the form (:error REASON)."
  (and (consp raw) (eq (car raw) :error)))

(defun workbench-cc-canvas--wip-state (count limit)
  "Classify COUNT work in progress against LIMIT.
Below LIMIT is `ok', at LIMIT is `over' (amber) and above LIMIT is `max' (red).
A nil COUNT or LIMIT is `unknown'."
  (cond ((or (null count) (null limit)) 'unknown)
        ((> count limit) 'max)
        ((= count limit) 'over)
        (t 'ok)))

(defun workbench-cc-canvas--wip-summary (data)
  "Return the WIP figures for board DATA.
The plist has :team and :team-limit for the team's In Progress tickets, and
:board and :board-limit for every In Progress ticket on the project board.
Without `workbench-jira-team-id' the whole board is the only figure.  With
`workbench-jira-team-members' only tickets of those people count for the team."
  (let* ((raw (plist-get data :wip))
         (tickets (unless (workbench-cc-canvas--error-p raw) raw))
         (known (and (listp raw) (not (workbench-cc-canvas--error-p raw))))
         (members workbench-jira-team-members)
         (mine (if members
                   (seq-filter (lambda (ticket) (member (plist-get ticket :assignee) members))
                               tickets)
                 tickets)))
    (list :team (and workbench-jira-team-id known (length mine))
          :team-limit (and workbench-jira-team-id workbench-jira-team-wip-limit)
          :board (if workbench-jira-team-id
                     (plist-get data :board-wip-count)
                   (and known (length tickets)))
          :board-limit workbench-jira-wip-limit)))

(defun workbench-cc-canvas--model (data &optional stale-days)
  "Build the board model from DATA, flagging tickets idle over STALE-DAYS.
Return (:columns COLUMNS :stale-days S :wip WIP :title TITLE).  Each column is
(:queue Q :name N :tickets T :count N :error REASON); a failed fetch gives a
nil :count.  Tickets gain :days, the days since their last update."
  (let ((columns
         (mapcar
          (lambda (queue)
            (let ((raw (plist-get data queue)) (name (workbench-cc-canvas--column-name queue)))
              (if (workbench-cc-canvas--error-p raw)
                  (list :queue queue :name name :tickets nil :count nil :error (cadr raw))
                (let ((tickets
                       (mapcar (lambda (ticket)
                                 (append ticket
                                         (list :days (workbench-jira-days-since-update
                                                      (plist-get ticket :updated)))))
                               raw)))
                  (list :queue queue :name name :tickets tickets :count (length tickets))))))
          workbench-cc-canvas--queues)))
    (list :columns columns
          :stale-days (or stale-days 14)
          :wip (workbench-cc-canvas--wip-summary data)
          :title (list :greeting (workbench-cc--greeting)
                       :team (bound-and-true-p workbench-jira-team-name)
                       :time (plist-get data :time)))))

(defun workbench-cc-canvas--shown-tickets (column)
  "Return the tickets of COLUMN that the board can reach, capped for short columns."
  (let ((tickets (plist-get column :tickets)))
    (if (memq (plist-get column :queue) workbench-cc-canvas--short-queues)
        (seq-take tickets workbench-cc-canvas--short-limit)
      tickets)))

(defun workbench-cc-canvas--keys (model)
  "Return the ticket keys of MODEL in column order, top to bottom."
  (mapcan (lambda (column)
            (mapcar (lambda (ticket) (plist-get ticket :key))
                    (workbench-cc-canvas--shown-tickets column)))
          (plist-get model :columns)))

(defun workbench-cc-canvas--position (model key)
  "Return (COLUMN-INDEX . ROW) of KEY in MODEL, or nil."
  (cl-loop for column in (plist-get model :columns)
           for c from 0
           for row = (seq-position (workbench-cc-canvas--shown-tickets column) key
                                   (lambda (ticket k) (equal (plist-get ticket :key) k)))
           when row return (cons c row)))

(defun workbench-cc-canvas--move (model selected direction)
  "Return the key reached from SELECTED in MODEL by DIRECTION.
DIRECTION is `next' or `prev' (every card in order, wrapping), or `left',
`right', `up' or `down'.  Sideways moves keep the row, or the last card of a
shorter column, and skip empty columns.  Without a valid SELECTED, return the
first card."
  (let* ((keys (workbench-cc-canvas--keys model))
         (pos (and selected (workbench-cc-canvas--position model selected)))
         (columns (plist-get model :columns)))
    (cond
     ((null keys) nil)
     ((null pos) (car keys))
     ((memq direction '(next prev))
      (let ((n (length keys)) (i (seq-position keys selected)))
        (nth (mod (+ i (if (eq direction 'next) 1 -1)) n) keys)))
     ((memq direction '(up down))
      (let* ((tickets (workbench-cc-canvas--shown-tickets (nth (car pos) columns)))
             (row (max 0 (min (1- (length tickets))
                              (+ (cdr pos) (if (eq direction 'down) 1 -1))))))
        (plist-get (nth row tickets) :key)))
     (t
      (let ((step (if (eq direction 'right) 1 -1)) (c (car pos)) found)
        (while (and (not found) (< -1 (+ c step) (length columns)))
          (setq c (+ c step))
          (let ((tickets (workbench-cc-canvas--shown-tickets (nth c columns))))
            (when tickets
              (setq found (plist-get (nth (min (cdr pos) (1- (length tickets))) tickets)
                                     :key)))))
        (or found selected))))))

;;; ── Colours ────────────────────────────────────────────────────────────────

(defconst workbench-cc-canvas--colours
  '(:background #xFF14171C :column #xFF1D2128 :card #xFF2A2F38 :text #xFFE8EAF0
    :dim #xFF9AA3B2 :key #xFF7FB2FF :select #xFFFFD866 :slot #xFF2C313A
    :ok #xFF4CAF50 :over #xFFE8A33D :max #xFFD9534F :unknown #xFF7A7A7A)
  "Fixed palette of the board.  The canvas does not follow Emacs themes.")

(defconst workbench-cc-canvas--band-colours
  '(#xFF8A94A6 #xFF5DA9E9 #xFFB58BE8 #xFFE0A070 #xFF5FBF9F)
  "Header colour of each column.")

(defun workbench-cc-canvas--colour (name)
  "Return palette colour NAME."
  (plist-get workbench-cc-canvas--colours name))

(defun workbench-cc-canvas--state-colour (state)
  "Return the colour of WIP STATE: green, amber, red or grey when unknown."
  (workbench-cc-canvas--colour (pcase state ('ok :ok) ('over :over) ('max :max) (_ :unknown))))

(defun workbench-cc-canvas--age-colour (days stale-days queue)
  "Return the ARGB accent of a card idle for DAYS in QUEUE.
Active queues run green to red, reaching red past STALE-DAYS.  Backlog and Done
tickets use fixed muted colours because their age is not a warning."
  (cond ((eq queue :done) #xFF2F6F5E)
        ((eq queue :backlog) #xFF5A6270)
        ((null days) #xFF7A7A7A)
        (t (let ((ratio (/ days (float (max 1 stale-days)))))
             (cond ((> ratio 1.0) #xFFD9534F)
                   ((> ratio 0.5) #xFFE8A33D)
                   ((> ratio 0.25) #xFFC9C94A)
                   (t #xFF4CAF50))))))

(defun workbench-cc-canvas--stale-p (ticket queue stale-days)
  "Return non-nil when TICKET in QUEUE broke the two-week rule over STALE-DAYS."
  (let ((days (plist-get ticket :days)))
    (and days (not (memq queue '(:backlog :done))) (> days stale-days))))

;;; ── Layout (pure) ──────────────────────────────────────────────────────────

(defun workbench-cc-canvas--layout (model width height k &optional selected)
  "Lay MODEL out on a WIDTH by HEIGHT canvas at pixel scale K.
SELECTED is the key of the highlighted card; a tall column scrolls to keep it
in view.  Return (:width W :height H :k K :top RECT :columns COLUMNS) where
every rectangle is (X Y WIDTH HEIGHT) and each column is
(:queue Q :rect R :header R :cards CARDS :hidden N :more RECT).  A card is
(:key KEY :queue Q :ticket TICKET :rect R)."
  (let* ((margin (* 8 k)) (gap (* 6 k)) (pad (* 4 k))
         (top (* 52 k)) (head (* 26 k))
         (card-h (* 70 k)) (card-gap (* 6 k)) (more-h (* 16 k))
         (columns (plist-get model :columns))
         (count (length columns))
         (col-w (/ (- width (* 2 margin) (* (1- count) gap)) count))
         (col-y top)
         (cards-y (+ top head pad))
         (avail (- height cards-y margin))
         (fit (max 1 (/ (+ avail card-gap) (+ card-h card-gap)))))
    (list
     :width width :height height :k k
     :top (list 0 0 width top)
     :columns
     (cl-loop
      for column in columns
      for index from 0
      for x = (+ margin (* index (+ col-w gap)))
      for tickets = (workbench-cc-canvas--shown-tickets column)
      for total = (length (plist-get column :tickets))
      for slots = (if (> (length tickets) fit)
                      (max 1 (/ (+ (- avail more-h) card-gap) (+ card-h card-gap)))
                    fit)
      for visible = (min slots (length tickets))
      for row = (and selected (seq-position tickets selected
                                            (lambda (ticket key) (equal (plist-get ticket :key) key))))
      for offset = (if (and row (>= row visible)) (- row (1- visible)) 0)
      for shown = (seq-take (nthcdr offset tickets) visible)
      collect
      (list :queue (plist-get column :queue)
            :rect (list x col-y col-w (- height col-y margin))
            :header (list x col-y col-w head)
            :cards (cl-loop for ticket in shown
                            for j from 0
                            collect (list :key (plist-get ticket :key)
                                          :queue (plist-get column :queue)
                                          :ticket ticket
                                          :rect (list (+ x pad) (+ cards-y (* j (+ card-h card-gap)))
                                                      (- col-w (* 2 pad)) card-h)))
            :hidden (- total visible)
            :more (list (+ x pad) (+ cards-y (* visible (+ card-h card-gap)))
                        (- col-w (* 2 pad)) more-h))))))

(defun workbench-cc-canvas--card-at (layout x y)
  "Return the key of the card of LAYOUT covering canvas pixel X, Y, or nil."
  (catch 'found
    (dolist (column (plist-get layout :columns))
      (dolist (card (plist-get column :cards))
        (pcase-let ((`(,cx ,cy ,cw ,ch) (plist-get card :rect)))
          (when (and (<= cx x) (< x (+ cx cw)) (<= cy y) (< y (+ cy ch)))
            (throw 'found (plist-get card :key))))))))

;;; ── Painting ───────────────────────────────────────────────────────────────

(defun workbench-cc-canvas--fonts (k)
  "Return (TITLE-FONT TITLE-SCALE SMALL-FONT SMALL-SCALE) for pixel scale K.
Titles are 8x16 at K, so they span 16 logical pixels.  Small text is 6x12
at scale 1, and the 12x24 bitmap on a doubled canvas: 12 logical pixels."
  (if (= k 1)
      (list (workbench-canvas-font '8x16) 1 (workbench-canvas-font '6x12) 1)
    (list (workbench-canvas-font '8x16) k (workbench-canvas-font '12x24) (max 1 (/ k 2)))))

(defun workbench-cc-canvas--age-label (days)
  "Format DAYS since update."
  (cond ((null days) "?") ((< days 1) "today") (t (format "%dd" (floor days)))))

(defun workbench-cc-canvas--paint-gauge (surface fonts x y k label count limit)
  "Draw a WIP gauge for COUNT of LIMIT headed LABEL at X, Y.  Return the end x."
  (pcase-let* ((`(,_ ,_ ,small ,sscale) fonts)
               (state (workbench-cc-canvas--wip-state count limit))
               (colour (workbench-cc-canvas--state-colour state))
               (slots (min 14 (max 1 (or limit 1) (or count 0))))
               (x (workbench-canvas-draw-text surface small label x y
                                              (workbench-cc-canvas--colour :dim) sscale)))
    (setq x (+ x (* 6 k)))
    (dotimes (i slots)
      (workbench-canvas-round-rect
       surface (+ x (* i 10 k)) (+ y (* 2 k)) (* 8 k) (* 8 k) k
       (if (and count (< i count)) colour (workbench-cc-canvas--colour :slot))))
    (setq x (+ x (* slots 10 k) (* 4 k)))
    (workbench-canvas-draw-text surface small
                                (format "%s/%s" (or count "?") (or limit "?"))
                                x y colour sscale)))

(defun workbench-cc-canvas--paint-top (surface layout model fonts)
  "Paint the greeting and WIP gauges of MODEL."
  (pcase-let* ((k (plist-get layout :k))
               (`(,title ,tscale ,small ,sscale) fonts)
               (head (plist-get model :title))
               (wip (plist-get model :wip))
               (x (* 8 k))
               (width (plist-get layout :width)))
    (setq x (workbench-canvas-draw-text surface title (or (plist-get head :greeting) "")
                                        x (* 6 k) (workbench-cc-canvas--colour :text) tscale))
    (when-let* ((team (plist-get head :team)))
      (workbench-canvas-draw-text surface small (concat "  " team) x (* 10 k)
                                  (workbench-cc-canvas--colour :dim) sscale))
    (when-let* ((time (plist-get head :time)))
      (workbench-canvas-draw-text
       surface small time
       (- width (* 8 k) (workbench-canvas-text-width small time sscale)) (* 10 k)
       (workbench-cc-canvas--colour :dim) sscale))
    (let ((gx (* 8 k)) (gy (* 32 k)))
      (when (plist-get wip :team-limit)
        (setq gx (+ (* 16 k) (workbench-cc-canvas--paint-gauge
                               surface fonts gx gy k "TEAM IN PROGRESS"
                               (plist-get wip :team) (plist-get wip :team-limit)))))
      (workbench-cc-canvas--paint-gauge
       surface fonts gx gy k
       (if (plist-get wip :team-limit) "BOARD IN PROGRESS" "IN PROGRESS")
       (plist-get wip :board) (plist-get wip :board-limit)))))

(defun workbench-cc-canvas--paint-card (surface card fonts k stale selected)
  "Paint CARD, flagging the two-week rule over STALE days; SELECTED outlines it."
  (pcase-let* ((`(,title ,tscale ,small ,sscale) fonts)
               (`(,x ,y ,w ,h) (plist-get card :rect))
               (ticket (plist-get card :ticket))
               (queue (plist-get card :queue))
               (old (workbench-cc-canvas--stale-p ticket queue stale))
               (accent (workbench-cc-canvas--age-colour (plist-get ticket :days) stale queue))
               (back (workbench-canvas-mix (workbench-cc-canvas--colour :card) accent
                                           (if old 0.22 0.08)))
               (ix (+ x (* 10 k)))
               (iw (- w (* 16 k)))
               (clip (list x y (+ x w) (+ y h)))
               (line (* 13 k)))
    (let ((inset (if selected (* 2 k) 0)))
      (when selected
        (workbench-canvas-round-rect surface x y w h (* 4 k) (workbench-cc-canvas--colour :select)))
      (workbench-canvas-round-rect surface (+ x inset) (+ y inset) (- w (* 2 inset))
                                   (- h (* 2 inset)) (* 3 k) accent)
      (workbench-canvas-round-rect surface (+ x inset (* 4 k)) (+ y inset)
                                   (- w (* 2 inset) (* 4 k)) (- h (* 2 inset)) (* 2 k) back))
    (workbench-canvas-draw-text surface title (or (plist-get ticket :key) "") ix (+ y (* 4 k))
                                (workbench-cc-canvas--colour :key) tscale clip)
    (when old
      (let* ((badge "2w") (bw (+ (workbench-canvas-text-width small badge sscale) (* 8 k))))
        (workbench-canvas-round-rect surface (- (+ x w) bw (* 6 k)) (+ y (* 5 k)) bw (* 14 k)
                                     (* 3 k) (workbench-cc-canvas--colour :max))
        (workbench-canvas-draw-text surface small badge (- (+ x w) bw (* 2 k)) (+ y (* 6 k))
                                    #xFFFFFFFF sscale clip)))
    (cl-loop for text in (workbench-canvas-wrap small (or (plist-get ticket :summary) "")
                                                iw 2 sscale)
             for j from 0
             do (workbench-canvas-draw-text surface small text ix (+ y (* 23 k) (* j line))
                                            (workbench-cc-canvas--colour :text) sscale clip))
    (let* ((assignee (let ((a (plist-get ticket :assignee)))
                       (if (member a '(nil "")) "Unassigned" a)))
           (meta (workbench-canvas-truncate
                  small (format "%s · %s" assignee
                                (workbench-cc-canvas--age-label (plist-get ticket :days)))
                  iw sscale)))
      (workbench-canvas-draw-text surface small meta ix (+ y (* 54 k))
                                  (if old (workbench-cc-canvas--colour :max)
                                    (workbench-cc-canvas--colour :dim))
                                  sscale clip))))

(defun workbench-cc-canvas--paint-column (surface column model-column fonts k wip stale selected)
  "Paint COLUMN of the layout, with its MODEL-COLUMN data and the WIP summary."
  (pcase-let* ((`(,title ,tscale ,small ,sscale) fonts)
               (`(,x ,y ,w ,h) (plist-get column :rect))
               (queue (plist-get column :queue))
               (index (seq-position workbench-cc-canvas--queues queue))
               (count (plist-get model-column :count)))
    (workbench-canvas-round-rect surface x y w h (* 6 k) (workbench-cc-canvas--colour :column))
    (let* ((name (workbench-canvas-truncate title (upcase (plist-get model-column :name))
                                            (- w (* 56 k)) tscale))
           (end (workbench-canvas-draw-text surface title name (+ x (* 8 k)) (+ y (* 5 k))
                                            (nth index workbench-cc-canvas--band-colours)
                                            tscale)))
      (workbench-canvas-draw-text surface small (format " %s" (or count "?")) end (+ y (* 8 k))
                                  (workbench-cc-canvas--colour :dim) sscale))
    (when (eq queue :wip)
      (let* ((state (let ((team (plist-get wip :team)))
                      (if (plist-get wip :team-limit)
                          (workbench-cc-canvas--wip-state team (plist-get wip :team-limit))
                        (workbench-cc-canvas--wip-state (plist-get wip :board)
                                                        (plist-get wip :board-limit)))))
             (colour (workbench-cc-canvas--state-colour state)))
        (workbench-canvas-round-rect surface (- (+ x w) (* 20 k)) (+ y (* 8 k)) (* 10 k) (* 10 k)
                                     (* 5 k) colour)))
    (cond
     ((plist-get model-column :error)
      (workbench-canvas-draw-text
       surface small (workbench-canvas-truncate small (format "Error: %s" (plist-get model-column :error))
                                                (- w (* 16 k)) sscale)
       (+ x (* 8 k)) (+ y (* 34 k)) (workbench-cc-canvas--colour :max) sscale))
     ((and (null (plist-get column :cards)) (zerop (or count 0)))
      (workbench-canvas-draw-text surface small "No tickets" (+ x (* 8 k)) (+ y (* 34 k))
                                  (workbench-cc-canvas--colour :dim) sscale)))
    (dolist (card (plist-get column :cards))
      (workbench-cc-canvas--paint-card surface card fonts k stale
                                       (equal (plist-get card :key) selected)))
    (when (> (plist-get column :hidden) 0)
      (pcase-let ((`(,mx ,my ,_ ,_) (plist-get column :more)))
        (workbench-canvas-draw-text surface small (format "+%d more" (plist-get column :hidden))
                                    (+ mx (* 4 k)) (+ my (* 2 k))
                                    (workbench-cc-canvas--colour :dim) sscale)))))

(defun workbench-cc-canvas--paint (surface model layout selected)
  "Paint MODEL laid out as LAYOUT into SURFACE, outlining the card SELECTED."
  (let* ((k (plist-get layout :k))
         (fonts (workbench-cc-canvas--fonts k))
         (stale (plist-get model :stale-days))
         (wip (plist-get model :wip)))
    (workbench-canvas-fill-rect surface 0 0 (plist-get layout :width) (plist-get layout :height)
                                (workbench-cc-canvas--colour :background))
    (workbench-cc-canvas--paint-top surface layout model fonts)
    (cl-loop for column in (plist-get layout :columns)
             for model-column in (plist-get model :columns)
             do (workbench-cc-canvas--paint-column surface column model-column fonts k wip stale
                                                   selected))
    surface))

;;; ── Image ──────────────────────────────────────────────────────────────────

(defvar workbench-cc-canvas--image nil
  "The canvas spec shown in the board buffer, reused between repaints.
Do not print it: the spec holds the whole pixel vector.")

(defun workbench-cc-canvas--image (width height k)
  "Return a canvas image of WIDTH by HEIGHT pixels displayed at 1/K that size.
Reuse the existing spec when the size matches, so a repaint only mutates its
:data vector.  Canvas honours `:width' and `:height' like any image, so a
canvas drawn at device resolution still occupies WIDTH/K logical pixels."
  (let ((spec workbench-cc-canvas--image))
    (if (and spec
             (eq (plist-get (cdr spec) :data-width) width)
             (eq (plist-get (cdr spec) :data-height) height)
             (eql (plist-get (cdr spec) :width) (/ width k)))
        spec
      (setq workbench-cc-canvas--image
            (create-image (make-vector (* width height) 0) 'canvas t
                          :id 'workbench-cc-canvas
                          :data-width width :data-height height
                          :width (/ width k) :height (/ height k)
                          :transform-smoothing nil)))))

(defun workbench-cc-canvas--refresh (image)
  "Show the changed pixels of canvas IMAGE."
  (canvas-refresh image t))

(defvar-local workbench-cc-canvas--state nil
  "Board state of the buffer: (:model M :layout L :selected KEY :image I).")

(defun workbench-cc-canvas--viewport (window)
  "Return the (WIDTH HEIGHT) in logical pixels of the board image for WINDOW.
Leave room under the image for the infrastructure line and key hints."
  (list (max 320 (- (window-body-width window t) 4))
        (max 200 (- (window-body-height window t) (* 4 (frame-char-height (window-frame window)))))))

(defun workbench-cc-canvas--paint-state ()
  "Repaint the board from `workbench-cc-canvas--state' and refresh its image."
  (let* ((state workbench-cc-canvas--state)
         (image (plist-get state :image))
         (data (plist-get (cdr image) :data))
         (width (plist-get (cdr image) :data-width))
         (height (plist-get (cdr image) :data-height))
         (k (/ width (plist-get (cdr image) :width)))
         (model (plist-get state :model))
         (selected (plist-get state :selected))
         (layout (workbench-cc-canvas--layout model width height k selected)))
    (workbench-cc-canvas--paint
     (workbench-canvas-make-surface width height nil data) model layout selected)
    (setq workbench-cc-canvas--state (plist-put state :layout layout))
    (workbench-cc-canvas--refresh image)))

;;; ── Rendering ──────────────────────────────────────────────────────────────

(defun workbench-cc--render-jira-canvas (data)
  "Display the Jira board for DATA as one canvas image filling the window."
  (let* ((buffer (workbench-view-buffer workbench-cc--buffer-name 'workbench-cc-mode))
         (window (workbench-view-window buffer))
         (k (workbench-cc-canvas--pixel-scale))
         (viewport (workbench-cc-canvas--viewport window))
         (model (workbench-cc-canvas--model data workbench-jira-stale-days))
         (previous (buffer-local-value 'workbench-cc-canvas--state buffer))
         (keys (workbench-cc-canvas--keys model))
         (selected (let ((old (plist-get previous :selected)))
                     (if (member old keys) old (car keys))))
         (image (workbench-cc-canvas--image (* k (car viewport)) (* k (cadr viewport)) k)))
    (with-current-buffer buffer
      (let ((inhibit-read-only t))
        (erase-buffer)
        (workbench-cc--prepare-text 0)
        (setq workbench-cc--last-viewport viewport
              workbench-cc-canvas--state (list :model model :selected selected :image image))
        (workbench-cc-canvas--paint-state)
        (insert (propertize " " 'display image 'pointer 'arrow) "\n")
        (workbench-cc--insert-infra (plist-get data :infra) (max 20 (- (window-body-width window) 3)))
        (insert "  " (propertize "[Tab/arrows/hjkl]" 'face 'font-lock-keyword-face) " move  "
                (propertize "[RET/click]" 'face 'font-lock-keyword-face) " open  "
                (propertize "[r]" 'face 'font-lock-keyword-face) " redraw  "
                (propertize "[R]" 'face 'font-lock-keyword-face) " refresh  "
                (propertize "[q]" 'face 'font-lock-keyword-face) " quit\n")
        (goto-char (point-min))))
    buffer))

;;; ── Commands ───────────────────────────────────────────────────────────────

(defun workbench-cc-canvas-active-p ()
  "Return non-nil when this buffer shows the canvas board.
The state can outlive the board when the buffer falls back to a text view,
so also check that the board image is still in the buffer."
  (when-let* ((image (plist-get workbench-cc-canvas--state :image)))
    (and (text-property-any (point-min) (point-max) 'display image) t)))

(defun workbench-cc-canvas-select (key)
  "Highlight the card KEY and repaint."
  (when (and key (not (equal key (plist-get workbench-cc-canvas--state :selected))))
    (setq workbench-cc-canvas--state (plist-put workbench-cc-canvas--state :selected key))
    (workbench-cc-canvas--paint-state)))

(defun workbench-cc-canvas-move (direction)
  "Move the highlight in DIRECTION.
DIRECTION is `next', `prev', `left', `right', `up' or `down'."
  (unless workbench-cc-canvas--state (user-error "No canvas board here"))
  (let ((state workbench-cc-canvas--state))
    (workbench-cc-canvas-select
     (workbench-cc-canvas--move (plist-get state :model) (plist-get state :selected) direction))))

(defun workbench-cc-canvas-next () "Highlight the next card." (interactive) (workbench-cc-canvas-move 'next))
(defun workbench-cc-canvas-prev () "Highlight the previous card." (interactive) (workbench-cc-canvas-move 'prev))

(defun workbench-cc-canvas-left ()
  "Move the board highlight left; elsewhere run `evil-backward-char'."
  (interactive)
  (if (workbench-cc-canvas-active-p)
      (workbench-cc-canvas-move 'left)
    (call-interactively 'evil-backward-char)))

(defun workbench-cc-canvas-right ()
  "Move the board highlight right; elsewhere run `evil-forward-char'."
  (interactive)
  (if (workbench-cc-canvas-active-p)
      (workbench-cc-canvas-move 'right)
    (call-interactively 'evil-forward-char)))

(defun workbench-cc-canvas-up ()
  "Move the board highlight up; elsewhere run `evil-previous-line'."
  (interactive)
  (if (workbench-cc-canvas-active-p)
      (workbench-cc-canvas-move 'up)
    (call-interactively 'evil-previous-line)))

(defun workbench-cc-canvas-down ()
  "Move the board highlight down; elsewhere run `evil-next-line'."
  (interactive)
  (if (workbench-cc-canvas-active-p)
      (workbench-cc-canvas-move 'down)
    (call-interactively 'evil-next-line)))

(defun workbench-cc-canvas-open-selected ()
  "Open the highlighted ticket in Jira."
  (interactive)
  (if-let* ((key (plist-get workbench-cc-canvas--state :selected)))
      (workbench-cc--open-ticket key)
    (user-error "No ticket selected")))

(defun workbench-cc-canvas-click (event)
  "Highlight and open the card under the mouse click EVENT."
  (interactive "e")
  (let* ((posn (event-start event))
         (xy (and workbench-cc-canvas--state (posn-object-x-y posn)))
         (layout (plist-get workbench-cc-canvas--state :layout))
         (k (plist-get layout :k))
         (key (and xy (integerp (car xy))
                   (workbench-cc-canvas--card-at layout (* k (car xy)) (* k (cdr xy))))))
    (if key
        (progn (workbench-cc-canvas-select key)
               (workbench-cc--open-ticket key))
      (mouse-set-point event))))

(provide 'workbench-command-centre-canvas)
;;; workflows/command-centre-canvas.el ends here
