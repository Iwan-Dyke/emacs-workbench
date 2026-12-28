;;; workflows/command-centre-canvas-model.el -*- lexical-binding: t; -*-

;; The model holds every returned ticket.  The layout is a window over it.
;; Neither painting nor mouse input should independently calculate geometry.

(require 'cl-lib)
(require 'seq)

(declare-function workbench-jira-days-since-update "../tools/jira")
(declare-function workbench-jira-queue-status "../tools/jira")
(declare-function workbench-jira-error-p "../tools/jira")

(defvar workbench-jira-project)
(defvar workbench-jira-team-id)
(defvar workbench-jira-team-name)
(defvar workbench-jira-team-members)
(defvar workbench-jira-team-wip-limit)
(defvar workbench-jira-wip-limit)

;;; ── Board model (pure) ─────────────────────────────────────────────────────

(defconst workbench-cc-canvas--queues '(:backlog :next :wip :review :done)
  "Board columns, left to right.")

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
         (tickets (unless (workbench-jira-error-p raw) raw))
         (known (and (plist-member data :wip) (listp raw)
                     (not (workbench-jira-error-p raw))))
         ;; In the delivery board the Jira team filter defines the reference
         ;; queue. A display name never determines membership or allocation.
         (members (unless (plist-get data :queues) workbench-jira-team-members))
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

(defun workbench-cc-canvas--threshold (model)
  "Describe the active-ticket age threshold for MODEL."
  (let ((days (plist-get model :stale-days)))
    (format "%d %s" days (if (= days 1) "day" "days"))))

(defun workbench-cc-canvas--stale-p (ticket queue stale-days)
  "Return non-nil if active TICKET in QUEUE was idle longer than STALE-DAYS."
  (let ((days (plist-get ticket :days)))
    (and days (memq queue '(:next :wip :review)) (> days stale-days))))

(defun workbench-cc-canvas--ticket (ticket)
  "Return a display copy of TICKET with age, a single-line summary and owner."
  (let ((owner (string-trim (or (plist-get ticket :assignee) "")))
        (words (split-string (or (plist-get ticket :summary) ""))))
    (list :key (plist-get ticket :key)
          :summary (if words (string-join words " ") "No summary")
          :assignee (unless (member owner '("" "Unassigned")) owner)
          :updated (plist-get ticket :updated)
          :days (workbench-jira-days-since-update (plist-get ticket :updated)))))

(defun workbench-cc-canvas--column (data queue)
  "Build one QUEUE from DATA.  An unavailable column has no count."
  (let* ((raw (plist-get data queue))
         (error (cond ((workbench-jira-error-p raw) (cadr raw))
                      ((not (plist-member data queue)) "Not loaded")))
         (tickets (unless error (mapcar #'workbench-cc-canvas--ticket raw))))
    (list :queue queue :name (or (and (eq queue :next) (plist-get data :next-label))
                                  (workbench-jira-queue-status queue))
          :limited (and (memq queue (plist-get data :limited)) t)
          :error error :tickets tickets :count (unless error (length tickets)))))

(defun workbench-cc-canvas--notice (errors)
  "Return a single actionable message when ERRORS cover the entire board."
  (when (= (length errors) (length workbench-cc-canvas--queues))
    (let ((reason (plist-get (car errors) :error)))
      (cond
       ((string-prefix-p "Jira project" reason)
        '("Connect your Jira project"
          "Set workbench-jira-project in doom/profiles/local.el."
          "Reload the work profile to see your tickets."))
       ((equal reason "jira not found")
        '("Jira CLI not found"
          "Make sure Emacs can find jira on your PATH."
          "Press R to try again."))
       (t (list "Jira board unavailable" reason
                "Check your Jira connection, then press R to retry."))))))

(defun workbench-cc-canvas--unique-queues (data)
  "Keep the last observation of each key in DATA, without changing the cache.
Jira can move an issue between the sequential status queries.  A duplicate
key would make Tab circle back to its first occurrence indefinitely."
  (let ((seen (make-hash-table :test 'equal))
        (result (copy-sequence data)))
    (dolist (queue (reverse workbench-cc-canvas--queues))
      (when-let* ((tickets (plist-get data queue))
                  ((not (workbench-jira-error-p tickets))))
        (setf (plist-get result queue)
              (seq-filter (lambda (ticket)
                            (let ((key (plist-get ticket :key)))
                              (unless (gethash key seen) (puthash key t seen))))
                          tickets))))
    result))

(defun workbench-cc-canvas--model (data &optional stale-days)
  "Prepare board DATA, including the oldest active tickets over STALE-DAYS."
  (let* ((workbench-cc-canvas--queues (or (plist-get data :queues) workbench-cc-canvas--queues))
         (data (workbench-cc-canvas--unique-queues data))
         (days (or stale-days 14))
         (columns (mapcar (lambda (queue) (workbench-cc-canvas--column data queue))
                          workbench-cc-canvas--queues))
         (errors (seq-filter (lambda (col) (plist-get col :error)) columns))
         (partial (seq-some (lambda (col) (memq (plist-get col :queue) '(:next :wip :review)))
                            errors))
         (stale (cl-loop for column in columns
                         for queue = (plist-get column :queue)
                         append (cl-loop for ticket in (plist-get column :tickets)
                                         when (workbench-cc-canvas--stale-p ticket queue days)
                                         collect ticket))))
    (list :columns columns :stale-days days :embedded (and (plist-get data :queues) t)
          :notice (workbench-cc-canvas--notice errors)
          :warning (cond ((plist-get data :refresh-failed) "Refresh failed · R to retry")
                         (errors (format "%d %s unavailable" (length errors)
                                         (if (cdr errors) "queues" "queue"))))
          :stale-label (cond ((not partial) (format "%d stale" (length stale)))
                             (stale (format "%d+ stale" (length stale)))
                             (t "? stale"))
          :stale-keys (mapcar (lambda (ticket) (plist-get ticket :key))
                              (sort stale (lambda (a b) (> (plist-get a :days)
                                                           (plist-get b :days)))))
          :wip (workbench-cc-canvas--wip-summary data)
          :title (list :project workbench-jira-project
                       :team (and workbench-jira-team-id workbench-jira-team-name)
                       :time (plist-get data :time)))))

(defun workbench-cc-canvas--keys (model)
  "Return the ticket keys of MODEL in column order, top to bottom."
  (mapcan (lambda (column)
            (mapcar (lambda (ticket) (plist-get ticket :key))
                    (plist-get column :tickets)))
          (plist-get model :columns)))

(defun workbench-cc-canvas--position (model key)
  "Return (COLUMN-INDEX . ROW) of KEY in MODEL, or nil."
  (cl-loop for column in (plist-get model :columns)
           for c from 0
           for row = (seq-position (plist-get column :tickets) key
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
      (let* ((tickets (plist-get (nth (car pos) columns) :tickets))
             (row (max 0 (min (1- (length tickets))
                              (+ (cdr pos) (if (eq direction 'down) 1 -1))))))
        (plist-get (nth row tickets) :key)))
     (t
      (let ((step (if (eq direction 'right) 1 -1)) (c (car pos)) found)
        (while (and (not found) (< -1 (+ c step) (length columns)))
          (setq c (+ c step))
          (let ((tickets (plist-get (nth c columns) :tickets)))
            (when tickets
              (setq found (plist-get (nth (min (cdr pos) (1- (length tickets))) tickets)
                                     :key)))))
        (or found selected))))))

;;; ── Layout (pure) ──────────────────────────────────────────────────────────

(defconst workbench-cc-canvas--zoom-levels '(75 85 100 115 130 150 175 200)
  "Supported board sizes, as percentages of the normal layout.")

(defconst workbench-cc-canvas--lane-width 200
  "Minimum space per lane at normal zoom, including its share of the gaps.")

(defun workbench-cc-canvas--step-zoom (current step)
  "Clamp STEP to the presets around CURRENT. Zero requests automatic fit."
  (let* ((levels workbench-cc-canvas--zoom-levels)
         (index (seq-position levels current)))
    (unless index (user-error "No canvas board here"))
    (unless (zerop step)
      (nth (max 0 (min (1- (length levels)) (+ index step))) levels))))

(defun workbench-cc-canvas--nearest-zoom (target)
  "Return the preset closest to TARGET percent, bounded by the endpoints."
  (cl-loop for (z next) on workbench-cc-canvas--zoom-levels
           when (or (null next) (<= target (/ (+ z next) 2.0)))
           return z))

(defun workbench-cc-canvas--fits-card-p (width height unit)
  "Can WIDTH and HEIGHT hold a single lane and a card at scale UNIT?"
  (and (>= width (* 190 unit)) (>= height (* 198 unit))))

(defun workbench-cc-canvas--fit (width height &optional preferred lanes type-zoom)
  "Choose a zoom for logical WIDTH and HEIGHT, respecting PREFERRED and LANES.
Auto fit shows all the lanes at up to TYPE-ZOOM when possible.  In a narrow
split, page through a readable subset.  Temporarily cap larger presets
so resizing cannot hide the selected card."
  (let* ((levels (reverse workbench-cc-canvas--zoom-levels))
         ;; Express the available width in percentages of one normal lane.
         (budget (/ (* 100 width) workbench-cc-canvas--lane-width))
         (fit (/ budget (or lanes (length workbench-cc-canvas--queues))))
         (target (cond ((memq preferred levels) preferred)
                       ((>= fit (car workbench-cc-canvas--zoom-levels))
                        (min fit (max 100 (or type-zoom 100))))
                       ;; If some lanes are hidden, shrink one step if it reveals another.
                       ((> (/ budget 85) (/ budget 100)) 85)
                       (t 100))))
    (or (cl-loop for z in levels
                 when (and (<= z target) (workbench-cc-canvas--fits-card-p width height (/ z 100.0)))
                 return z)
        (car workbench-cc-canvas--zoom-levels))))

(defun workbench-cc-canvas--offset (count slots index previous)
  "Keep INDEX in the visible SLOTS of COUNT items, starting from PREVIOUS."
  (let ((start (min (max 0 (- count slots)) (or previous 0))))
    (cond ((not index) start)
          ((< index start) index)
          ((>= index (+ start slots)) (1+ (- index slots)))
          (t start))))

(defun workbench-cc-canvas--grid (columns room unit)
  "Fit one row grid across COLUMNS with ROOM device pixels at scale UNIT.
Reserve the same space in every lane when any lane needs page controls."
  (let* ((gap (round (* 8 unit)))
         (stride (+ (round (* 96 unit)) gap))
         (fit (max 1 (/ (+ room gap) stride)))
         (overflow (seq-some (lambda (col) (> (length (plist-get col :tickets)) fit))
                             columns))
         (footer (if overflow (round (* 26 unit)) 0))
         (slots (max 1 (/ (+ (- room footer) gap) stride)))
         (height (min (round (* 108 unit)) (- (/ (+ (- room footer) gap) slots) gap))))
    (list :gap gap :slots slots :height height :footer footer)))

(defun workbench-cc-canvas--lane (column index rect grid head pad row previous-offset)
  "Place COLUMN at INDEX inside RECT with shared GRID, HEAD and PAD.
Keep ROW in view and retain the scroll PREVIOUS-OFFSET while it fits."
  (pcase-let* ((`(,x ,y ,w ,h) rect)
               (tickets (plist-get column :tickets))
               (total (length tickets))
               (gap (plist-get grid :gap))
               (slots (plist-get grid :slots))
               (height (plist-get grid :height))
               (footer (plist-get grid :footer))
               (offset (workbench-cc-canvas--offset total slots row previous-offset))
               (shown (seq-take (nthcdr offset tickets) slots))
               (cw (- w (* 2 pad))))
    (list :queue (plist-get column :queue) :index index
          :rect rect :header (list x y w head)
          :cards (cl-loop for ticket in shown for j from 0
                          collect (list :key (plist-get ticket :key) :ticket ticket
                                        :queue (plist-get column :queue)
                                        :rect (list (+ x pad) (+ y head (* j (+ height gap)))
                                                    cw height)))
          :offset offset :slots slots :hidden (- total (length shown))
          :more (when (> total slots)
                  (list (+ x pad) (- (+ y h) pad footer) cw footer)))))

(defun workbench-cc-canvas--layout (model width height k &optional selected previous page zoom type-zoom)
  "Lay MODEL out on a WIDTH by HEIGHT canvas at device scale K.
ZOOM overrides the automatic TYPE-ZOOM. It changes grid and type without
changing image dimensions or the conversion from mouse to image coordinates.
Prefer all lanes.  On splits slide a readable subset into view.
Rectangles are (X Y WIDTH HEIGHT).  Keep SELECTED visible, retaining
the scroll positions from PREVIOUS unless PAGE overrides a lane offset."
  (let* ((zoom (workbench-cc-canvas--fit (/ width k) (/ height k) zoom
                                          (length (plist-get model :columns)) type-zoom))
         (unit (/ (* k zoom) 100.0))
         (columns (plist-get model :columns))
         (count (length columns))
         (pos (workbench-cc-canvas--position model selected))
         (slots (min count (max 1 (/ width (round (* workbench-cc-canvas--lane-width unit))))))
         (start (workbench-cc-canvas--offset
                 count slots (car pos)
                 (or (plist-get previous :start)
                     (max 0 (- (or (car pos) 0) (/ slots 2))))))
         (narrow (< width (* 1080 unit)))
         (margin (round (* (if narrow 8 12) unit)))
         (gap (round (* (if narrow 8 10) unit)))
         (pad (round (* (if narrow 6 8) unit)))
         (compact (< height (* 330 unit)))
         (top (round (* (cond (compact 48) ((< width (* 760 unit)) 60) (t 74)) unit)))
         (head (round (* (if compact 32 42) unit)))
         (grid (workbench-cc-canvas--grid columns (- height top head margin pad) unit))
         (usable (- width (* 2 margin) (* gap (1- slots))))
         (tiny (not (workbench-cc-canvas--fits-card-p width height unit))))
    (list :width width :height height :k k :zoom zoom :unit unit :selected selected :start start
          :top (list 0 0 width top) :tiny tiny
          :columns
          (unless tiny
            (cl-loop for column in (nthcdr start columns) for i below slots
                     for index = (+ start i)
                     for left = (/ (* i usable) slots)
                     for right = (/ (* (1+ i) usable) slots)
                     for rect = (list (+ margin left (* i gap)) top (- right left)
                                      (- height top margin))
                     for old = (seq-find (lambda (c) (= (plist-get c :index) index))
                                         (plist-get previous :columns))
                     collect (workbench-cc-canvas--lane
                              column index rect grid head pad
                              (and pos (= index (car pos)) (cdr pos))
                              (if (eq index (car page)) (cdr page)
                                (plist-get old :offset))))))))

(defun workbench-cc-canvas--inside-p (rect x y)
  "Return non-nil if the pixel X, Y lies inside RECT."
  (when rect
    (pcase-let ((`(,cx ,cy ,cw ,ch) rect))
      (and (<= cx x) (< x (+ cx cw)) (<= cy y) (< y (+ cy ch))))))

(defun workbench-cc-canvas--card-at (layout x y)
  "Return the key of the card of LAYOUT covering canvas pixel X, Y, or nil."
  (cl-loop for column in (plist-get layout :columns)
           thereis (cl-loop for card in (plist-get column :cards)
                            when (workbench-cc-canvas--inside-p (plist-get card :rect) x y)
                            return (plist-get card :key))))

(provide 'workbench-command-centre-canvas-model)
;;; workflows/command-centre-canvas-model.el ends here
