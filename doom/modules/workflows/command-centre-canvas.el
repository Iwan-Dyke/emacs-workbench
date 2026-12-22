;;; workflows/command-centre-canvas.el -*- lexical-binding: t; -*-

;; Jira kanban board for the work profile's command centre (ADR 0072).
;; A canvas strip (Emacs 32 `canvas' image type) shows the board shape at a
;; glance: column bands, ticket counts, a WIP gauge and per-ticket age cells.
;; Canvas has no text drawing, so the readable ticket rows are normal text
;; below the strip.  Layout and pixels are pure functions of the board data.

(require 'cl-lib)
(require 'seq)

(declare-function workbench-view-window "../tools/display")
(declare-function workbench-view-buffer "../tools/display")
(declare-function workbench-view-save-selections "../tools/display")
(declare-function workbench-view-restore-selections "../tools/display")
(declare-function workbench-cc--prepare-text "command-centre-text")
(declare-function workbench-cc--ticket-button "command-centre-text")
(declare-function workbench-cc--selected-ticket "command-centre-text")
(declare-function workbench-cc--restore-ticket "command-centre-text")
(declare-function workbench-cc--render-fetch-error "command-centre-text")
(declare-function workbench-cc--insert-infra "command-centre-text")
(declare-function workbench-cc--insert-footer "command-centre-text")
(declare-function workbench-cc--greeting "command-centre")
(declare-function workbench-jira-days-since-update "../tools/jira")
(declare-function workbench-jira-error-p "../tools/jira")
(declare-function workbench-jira-error-reason "../tools/jira")
(declare-function canvas-refresh nil)

(defvar workbench-cc--buffer-name)
(defvar workbench-cc--last-viewport)
(defvar workbench-jira-stale-days)
(defvar workbench-jira-team-name)
(defvar workbench-jira-team-wip-limit)
(defvar workbench-jira-status-backlog)
(defvar workbench-jira-status-next)
(defvar workbench-jira-status-wip)
(defvar workbench-jira-status-review)
(defvar workbench-jira-status-done)

;;; ── Availability ───────────────────────────────────────────────────────────

(defun workbench-cc-canvas-available-p ()
  "Return non-nil when this Emacs can show a canvas image on this frame."
  (and (display-graphic-p) (image-type-available-p 'canvas) (fboundp 'canvas-refresh)))

;;; ── Board model (pure) ─────────────────────────────────────────────────────

(defconst workbench-cc-canvas--queues '(:backlog :next :wip :review :done)
  "Board columns, left to right.")

(defconst workbench-cc-canvas--max-cells 20
  "Most age cells drawn per column; the text rows list every ticket.")

(defun workbench-cc-canvas--column-name (queue)
  "Return the configured Jira status name for QUEUE."
  (pcase queue
    (:backlog workbench-jira-status-backlog) (:next workbench-jira-status-next)
    (:wip workbench-jira-status-wip) (:review workbench-jira-status-review)
    (:done workbench-jira-status-done)))

(defun workbench-cc-canvas--model (data &optional stale-days wip-limit)
  "Build the board model from DATA for STALE-DAYS and WIP-LIMIT.
Return (:columns COLUMNS :wip-count N :wip-limit L :stale-days S).  Each column
is (:queue Q :tickets T :count N :error REASON), where a failed fetch gives a
nil :count.  Tickets gain :days, the days since their last update."
  (let ((stale (or stale-days 14)) (limit (or wip-limit 2)) columns)
    (dolist (queue workbench-cc-canvas--queues)
      (let ((raw (plist-get data queue)))
        (push (if (and (consp raw) (eq (car raw) :error))
                  (list :queue queue :tickets nil :count nil :error (cadr raw))
                (let ((tickets
                       (mapcar (lambda (ticket)
                                 (append ticket
                                         (list :days (workbench-jira-days-since-update
                                                      (plist-get ticket :updated)))))
                               raw)))
                  (list :queue queue :tickets tickets :count (length tickets))))
              columns)))
    (setq columns (nreverse columns))
    (list :columns columns :stale-days stale :wip-limit limit
          :wip-count (plist-get (seq-find (lambda (c) (eq (plist-get c :queue) :wip)) columns)
                                :count))))

(defun workbench-cc-canvas--wip-state (count limit)
  "Classify COUNT work in progress against LIMIT, the absolute team maximum.
Below LIMIT is `ok', at LIMIT is `over' (allowed, but above the target of one
item) and above LIMIT is `max'."
  (cond ((null count) 'unknown)
        ((> count limit) 'max)
        ((= count limit) 'over)
        (t 'ok)))

(defun workbench-cc-canvas--age-colour (days stale-days queue)
  "Return the ARGB colour of an age cell for DAYS in QUEUE.
Active queues run green to red, reaching red at STALE-DAYS.  Backlog and Done
tickets use fixed muted colours because their age is not a warning."
  (cond ((eq queue :done) #xFF2F6F5E)
        ((eq queue :backlog) #xFF5A6270)
        ((null days) #xFF7A7A7A)
        (t (let ((ratio (/ days (float (max 1 stale-days)))))
             (cond ((> ratio 1.0) #xFFD9534F)
                   ((> ratio 0.5) #xFFE8A33D)
                   ((> ratio 0.25) #xFFC9C94A)
                   (t #xFF4CAF50))))))

;;; ── Pixels (pure) ──────────────────────────────────────────────────────────

(defconst workbench-cc-canvas--column-width 150 "Pixel width of one board column.")
(defconst workbench-cc-canvas--cell 12 "Pixel size of an age cell.")
(defconst workbench-cc-canvas--gap 2 "Pixel gap between age cells.")
(defconst workbench-cc-canvas--per-row 10 "Age cells per row within a column.")
(defconst workbench-cc-canvas--band-colours
  '(#xFF5A6270 #xFF3D7EAA #xFF8A5FBF #xFFB5835A #xFF2F6F5E)
  "Header band colour of each column.")

(defun workbench-cc-canvas--size ()
  "Return (WIDTH . HEIGHT) in pixels of the board strip."
  (let ((rows (ceiling workbench-cc-canvas--max-cells workbench-cc-canvas--per-row))
        (step (+ workbench-cc-canvas--cell workbench-cc-canvas--gap)))
    (cons (* (length workbench-cc-canvas--queues) workbench-cc-canvas--column-width)
          ;; band, count bar, age cells, WIP gauge, with 6px padding between
          (+ 16 6 12 6 (* rows step) 6 12 6))))

(defun workbench-cc-canvas--fill (pixels width x y w h colour)
  "Fill the W by H rectangle at X, Y of PIXELS (row width WIDTH) with COLOUR."
  (let ((height (/ (length pixels) width)))
    (dotimes (dy h)
      (let ((row (+ y dy)))
        (when (< -1 row height)
          (dotimes (dx w)
            (let ((col (+ x dx)))
              (when (< -1 col width)
                (aset pixels (+ (* row width) col) colour)))))))))

(defun workbench-cc-canvas--draw (pixels model)
  "Draw MODEL into the pixel vector PIXELS, which is sized by `--size'.
Return PIXELS."
  (let* ((width (car (workbench-cc-canvas--size)))
         (colw workbench-cc-canvas--column-width)
         (cell workbench-cc-canvas--cell)
         (step (+ cell workbench-cc-canvas--gap))
         (stale (plist-get model :stale-days))
         (bar-y 22) (cells-y 40)
         (gauge-y (- (cdr (workbench-cc-canvas--size)) 18))
         (max-count (max 1 (apply #'max 1 (delq nil (mapcar (lambda (c) (plist-get c :count))
                                                            (plist-get model :columns)))))))
    (fillarray pixels #xFF1E2127)
    (cl-loop
     for column in (plist-get model :columns)
     for band in workbench-cc-canvas--band-colours
     for index from 0
     for x0 = (* index colw)
     for queue = (plist-get column :queue)
     for count = (plist-get column :count)
     do
     (workbench-cc-canvas--fill pixels width (+ x0 2) 0 (- colw 4) 16 band)
     ;; Count bar, scaled to the fullest column; a failed fetch shows a red stub.
     (if count
         (workbench-cc-canvas--fill pixels width (+ x0 4) bar-y
                                    (round (* (- colw 8) (/ (float count) max-count)))
                                    12 band)
       (workbench-cc-canvas--fill pixels width (+ x0 4) bar-y 6 12 #xFFD9534F))
     (cl-loop for ticket in (seq-take (plist-get column :tickets)
                                      workbench-cc-canvas--max-cells)
              for n from 0
              do (workbench-cc-canvas--fill
                  pixels width
                  (+ x0 4 (* step (% n workbench-cc-canvas--per-row)))
                  (+ cells-y (* step (/ n workbench-cc-canvas--per-row)))
                  cell cell
                  (workbench-cc-canvas--age-colour (plist-get ticket :days) stale queue))))
    ;; WIP gauge: one block per ticket in progress, a white tick at the limit.
    (let* ((count (plist-get model :wip-count))
           (limit (plist-get model :wip-limit))
           (state (workbench-cc-canvas--wip-state count limit))
           (slots (max 8 (+ limit 4) (or count 0)))
           (slot-w (/ (- width 8) slots))
           (colour (pcase state ('max #xFFD9534F) ('over #xFFE8A33D)
                     ('ok #xFF4CAF50) (_ #xFF7A7A7A))))
      (dotimes (i slots)
        (workbench-cc-canvas--fill pixels width (+ 4 (* i slot-w)) gauge-y
                                   (- slot-w 2) 12
                                   (if (< i (or count 0)) colour #xFF2C313A)))
      (workbench-cc-canvas--fill pixels width (+ 3 (* limit slot-w)) (- gauge-y 3)
                                 2 18 #xFFFFFFFF))
    pixels))

(defun workbench-cc-canvas-pixels (data &optional stale-days wip-limit)
  "Return a fresh pixel vector for the board in DATA."
  (let* ((size (workbench-cc-canvas--size))
         (pixels (make-vector (* (car size) (cdr size)) 0)))
    (workbench-cc-canvas--draw
     pixels (workbench-cc-canvas--model data stale-days wip-limit))))

;;; ── Image ──────────────────────────────────────────────────────────────────

(defvar workbench-cc-canvas--image nil
  "The canvas spec shown in the board buffer, reused between refreshes.
Do not print it: the spec holds the whole pixel vector.")

(defun workbench-cc-canvas--image (pixels)
  "Return the canvas image holding PIXELS, updating the existing one in place."
  (let ((size (workbench-cc-canvas--size)))
    (if (and workbench-cc-canvas--image
             (eq (plist-get (cdr workbench-cc-canvas--image) :data-width) (car size))
             (eq (plist-get (cdr workbench-cc-canvas--image) :data-height) (cdr size)))
        (let ((data (plist-get (cdr workbench-cc-canvas--image) :data)))
          (dotimes (i (length pixels)) (aset data i (aref pixels i)))
          (canvas-refresh workbench-cc-canvas--image t))
      (setq workbench-cc-canvas--image
            (create-image pixels 'canvas t :id 'workbench-cc-canvas
                          :data-width (car size) :data-height (cdr size))))
    workbench-cc-canvas--image))

;;; ── Text rows ──────────────────────────────────────────────────────────────

(defun workbench-cc-canvas--age-label (days)
  "Format DAYS since update."
  (cond ((null days) "?") ((< days 1) "today") (t (format "%dd" (floor days)))))

(defun workbench-cc-canvas--insert-column (column stale width)
  "Insert the heading and ticket rows of COLUMN, flagging age over STALE days."
  (let* ((queue (plist-get column :queue))
         (count (plist-get column :count))
         (shown (if (memq queue '(:backlog :done)) 5 nil))
         (tickets (plist-get column :tickets)))
    (insert "  " (propertize (format "%s (%s)" (workbench-cc-canvas--column-name queue)
                                    (or count "?"))
                            'face '(:weight bold :height 1.1))
            "\n")
    (cond
     ((plist-get column :error)
      (workbench-cc--render-fetch-error (plist-get column :error)))
     ((null tickets) (insert (propertize "    No tickets\n" 'face 'shadow)))
     (t
      (dolist (ticket (if shown (seq-take tickets shown) tickets))
        (let* ((start (point))
               (key (plist-get ticket :key))
               (days (plist-get ticket :days))
               (old (and days (> days stale)))
               (assignee (let ((a (plist-get ticket :assignee)))
                           (if (member a '(nil "")) "Unassigned" a)))
               (summary (truncate-string-to-width
                         (or (plist-get ticket :summary) "")
                         (max 10 (- width 36)) nil nil "…")))
          (insert "    " (propertize (format "%-9s" key) 'face 'font-lock-keyword-face)
                  " " summary
                  "  " (propertize (format "%s · %s" assignee
                                           (workbench-cc-canvas--age-label days))
                                   'face (if old 'error 'shadow))
                  (if old (propertize "  two-week rule" 'face 'error) "")
                  "\n")
          (workbench-cc--ticket-button start key queue)))
      (when (and shown (> (length tickets) shown))
        (insert (propertize (format "    … %d more\n" (- (length tickets) shown))
                            'face 'shadow)))))
    (insert "\n")))

(defun workbench-cc-canvas--insert-header (model data)
  "Insert the greeting, WIP summary and the canvas strip for MODEL and DATA."
  (let* ((count (plist-get model :wip-count))
         (limit (plist-get model :wip-limit))
         (state (workbench-cc-canvas--wip-state count limit)))
    (insert "\n  " (propertize (workbench-cc--greeting) 'face '(:weight bold :height 1.3))
            "  " (propertize (or (bound-and-true-p workbench-jira-team-name) "") 'face 'shadow)
            "\n  " (propertize (or (plist-get data :time) "") 'face 'shadow)
            "\n  WIP "
            (propertize (format "%s/%d" (or count "?") limit)
                        'face (pcase state ('max 'error) ('over 'warning)
                                ('ok 'success) (_ 'shadow)))
            (pcase state ('max "  over the absolute maximum") ('over "  over the team limit") (_ ""))
            "\n\n")))

(defun workbench-cc--render-jira-canvas (data)
  "Display the Jira board for DATA: a canvas strip above text ticket rows."
  (let* ((buffer (workbench-view-buffer workbench-cc--buffer-name 'workbench-cc-mode))
         (available (window-body-width (workbench-view-window buffer)))
         (width (min 140 available))
         (stale workbench-jira-stale-days)
         (model (workbench-cc-canvas--model data stale workbench-jira-team-wip-limit)))
    (with-current-buffer buffer
      (let ((inhibit-read-only t)
            (selected (workbench-view-save-selections #'workbench-cc--selected-ticket)))
        (erase-buffer)
        (workbench-cc--prepare-text 0)
        (setq workbench-cc--last-viewport available)
        (workbench-cc-canvas--insert-header model data)
        (insert "  " (propertize " " 'display (workbench-cc-canvas--image
                                               (workbench-cc-canvas--draw
                                                (make-vector (* (car (workbench-cc-canvas--size))
                                                                (cdr (workbench-cc-canvas--size)))
                                                             0)
                                                model)))
                "\n\n")
        (dolist (column (plist-get model :columns))
          (workbench-cc-canvas--insert-column column stale width))
        (workbench-cc--insert-infra (plist-get data :infra) (- width 3))
        (workbench-cc--insert-footer (- width 3))
        (workbench-view-restore-selections selected #'workbench-cc--restore-ticket)))
    buffer))

(provide 'workbench-command-centre-canvas)
;;; workflows/command-centre-canvas.el ends here
