;;; workflows/command-centre-canvas-paint.el -*- lexical-binding: t; -*-

;; Painting only.  All rectangles and input targets come from the layout in
;; command-centre-canvas-model.el.  Positions are backing pixels.  UNIT scales
;; lengths from the base design, including the user's preferred card size.

(require 'cl-lib)
(require 'seq)

(declare-function workbench-cc-canvas--wip-state "command-centre-canvas-model")
(declare-function workbench-cc-canvas--stale-p "command-centre-canvas-model")
(declare-function workbench-cc-canvas--threshold "command-centre-canvas-model")
(declare-function workbench-canvas-font "../tools/canvas-draw")
(declare-function workbench-canvas-fill-rect "../tools/canvas-draw")
(declare-function workbench-canvas-round-rect "../tools/canvas-draw")
(declare-function workbench-canvas-draw-text "../tools/canvas-draw")
(declare-function workbench-canvas-text-width "../tools/canvas-draw")
(declare-function workbench-canvas-truncate "../tools/canvas-draw")
(declare-function workbench-canvas-wrap "../tools/canvas-draw")
(declare-function workbench-canvas-mix "../tools/canvas-draw")

(defconst workbench-cc-canvas--colours
  '(:background #xFF0C131E :column #xFF121D2B :card #xFF1C293B :line #xFF29384C
    :text #xFFF0F5FC :secondary #xFFC4D1E2 :dim #xFF9BAFC6 :key #xFF97C7FF
    :select #xFF73B6FF :focused #xFF1D3857 :stale #xFF4B2D39
    :ok #xFF54D6AF :over #xFFFFC368 :max #xFFFF939D :unknown #xFF9BAFC6)
  "Fallback board palette for a frame whose theme gives no usable colours.")

(defvar workbench-cc-canvas--palette nil
  "Cached (KEY . PALETTE) derived from the active theme. KEY detects a change.")

(defun workbench-cc-canvas--face-colour (face attribute)
  "Return FACE's ATTRIBUTE as an opaque ARGB colour, or nil when unresolved."
  (let* ((name (face-attribute face attribute nil 'default))
         (rgb (and (stringp name) (color-values name))))
    (when rgb
      (logior #xff000000 (ash (ash (car rgb) -8) 16) (ash (ash (cadr rgb) -8) 8)
              (ash (nth 2 rgb) -8)))))

(defun workbench-cc-canvas--theme-palette ()
  "Derive the opaque board palette from the active theme's faces.
Fall back to the fixed palette for any colour the theme leaves unresolved."
  (let* ((fixed workbench-cc-canvas--colours)
         (bg (workbench-cc-canvas--face-colour 'default :background))
         (fg (workbench-cc-canvas--face-colour 'default :foreground)))
    (if (not (and bg fg))
        fixed
      (let* ((mix #'workbench-canvas-mix)
             (accent (or (workbench-cc-canvas--face-colour 'font-lock-keyword-face :foreground)
                         (plist-get fixed :select)))
             (good (or (workbench-cc-canvas--face-colour 'success :foreground) (plist-get fixed :ok)))
             (warn (or (workbench-cc-canvas--face-colour 'warning :foreground) (plist-get fixed :over)))
             (bad (or (workbench-cc-canvas--face-colour 'error :foreground) (plist-get fixed :max)))
             (dim (funcall mix bg fg 0.62)))
        (list :background bg :column (funcall mix bg fg 0.045) :card (funcall mix bg fg 0.10)
              :line (funcall mix bg fg 0.20) :text fg :secondary (funcall mix bg fg 0.85)
              :dim dim :key (funcall mix accent fg 0.15) :select accent
              :focused (funcall mix bg accent 0.22) :stale (funcall mix bg bad 0.22)
              :ok good :over warn :max bad :unknown dim)))))

(defun workbench-cc-canvas--colour (name)
  "Return board palette colour NAME for the active theme."
  (let ((key (list custom-enabled-themes (face-attribute 'default :background nil 'default)
                   (face-attribute 'default :foreground nil 'default))))
    (unless (equal key (car workbench-cc-canvas--palette))
      (setq workbench-cc-canvas--palette (cons key (workbench-cc-canvas--theme-palette))))
    (plist-get (cdr workbench-cc-canvas--palette) name)))

(defun workbench-cc-canvas--state-colour (state)
  "Return the colour of WIP STATE."
  (workbench-cc-canvas--colour (pcase state ('ok :ok) ('over :over) ('max :max) (_ :unknown))))

(defconst workbench-cc-canvas--font-sizes
  '((75  ui-10 ui-11 ui-15 ui-12)
    (85  ui-11 ui-12 ui-18 ui-14)
    (100 ui-12 ui-14 ui-20 ui-15)
    (115 ui-14 ui-16 ui-24 ui-18)
    (130 ui-15 ui-18 ui-28 ui-20)
    (150 ui-18 ui-21 ui-30 ui-22)
    (175 ui-21 ui-24 ui-36 ui-28)
    (200 ui-24 ui-28 ui-40 ui-30))
  "Native bitmap sizes for each zoom step, from small text to headings.")

(defun workbench-cc-canvas--fonts (k &optional zoom)
  "Return small, body, title and subheading faces for density K and ZOOM.
Use native glyphs where available.  Larger double-resolution settings
can use an integer multiple of the corresponding logical font."
  (let* ((zoom (or zoom 100))
         (native (assq (* zoom k) workbench-cc-canvas--font-sizes))
         (unit (/ (* zoom k) 100.0)))
    (if (and (fboundp 'zlib-available-p) (zlib-available-p))
        (mapcar (lambda (name) (cons (workbench-canvas-font name) (if native 1 k)))
                (cdr (or native (assq zoom workbench-cc-canvas--font-sizes))))
      (let* ((scale (max 1 (round unit)))
             (small (cons (workbench-canvas-font '6x12) scale))
             (body (if (< unit (* 0.9 scale)) small
                     (cons (workbench-canvas-font '8x16) scale))))
        (list small body body body)))))

(defun workbench-cc-canvas--measure (face text)
  "Measure TEXT with FACE."
  (workbench-canvas-text-width (car face) text (cdr face)))

(defun workbench-cc-canvas--label (surface face text x middle width colour &optional align)
  "Draw one line of TEXT in FACE and COLOUR within X and WIDTH on SURFACE.
MIDDLE is its vertical centre.  ALIGN is left (default), centre or right."
  (when (and text (> width 0))
    (let* ((font (car face)) (scale (cdr face))
           (label (workbench-canvas-truncate font text width scale))
           (extra (- width (workbench-cc-canvas--measure face label)))
           (left (+ x (pcase align ('right extra) ('centre (/ extra 2)) (_ 0))))
           (top (- middle (/ (* (plist-get font :height) scale) 2))))
      (workbench-canvas-draw-text surface font label left top colour scale))))

(defun workbench-cc-canvas--age-label (days)
  "Format DAYS since update without implying that an unknown date is current."
  (cond ((null days) "Unknown") ((< days 1) "Today") (t (format "%dd" (floor days)))))

(defun workbench-cc-canvas--paint-gauge (surface face x y width unit label count limit)
  "Paint LABEL and COUNT against LIMIT in a bounded WIDTH at X, Y."
  (let* ((state (workbench-cc-canvas--wip-state count limit))
         (colour (workbench-cc-canvas--state-colour state))
         (value (format "%s / %s" (or count "?") (or limit "?")))
         (space (min width (workbench-cc-canvas--measure face value)))
         (bar (round (* 4 unit)))
         (radius (round (* 2 unit)))
         (track-y (+ y (round (* 15 unit)))))
    (workbench-cc-canvas--label surface face label x y (- width space bar)
                                (workbench-cc-canvas--colour :secondary))
    (workbench-cc-canvas--label surface face value x y width colour 'right)
    (workbench-canvas-round-rect surface x track-y width bar radius
                                 (workbench-cc-canvas--colour :line))
    (when (and count (> count 0) limit)
      (workbench-canvas-round-rect surface x track-y
                                   (min width (max bar (/ (* width count) (max 1 limit))))
                                   bar radius colour))))

(defun workbench-cc-canvas--board-icon (surface x y unit)
  "Draw a small three-lane board at X, Y."
  (let ((size (round (* 38 unit)))
        (top (+ y (round (* 9 unit)))))
    (workbench-canvas-round-rect surface x y size size (round (* 10 unit)) (workbench-cc-canvas--colour :focused))
    (cl-loop for height in '(20 12 16) for left in '(9 17 25)
             do (workbench-canvas-round-rect
                 surface (+ x (round (* left unit))) top (round (* 4 unit)) (round (* height unit))
                 (round (* 2 unit))
                 (workbench-cc-canvas--colour (if (= left 17) :ok :select))))))

(defun workbench-cc-canvas--subtitle (info range warning face width)
  "Fit INFO into WIDTH, prioritising WARNING, the visible RANGE and update time."
  (let* ((project (plist-get info :project))
         (team (plist-get info :team))
         (time (plist-get info :time))
         (short (and time (if (string-match "[0-9][0-9]:[0-9][0-9]\\'" time)
                              (match-string 0 time) time)))
         (prefix (and (or project team) "Jira board"))
         (updated (and time (concat "Updated " time)))
         (quick (and short (concat "Updated " short)))
         (options (if warning
                      (list (list warning range updated) (list warning quick) (list warning))
                    (list (list prefix (and team project) range updated)
                          (list prefix range quick) (list range quick) (list range short)))))
    (cl-loop for parts in options
             for text = (string-join (delq nil parts) "   •   ")
             when (<= (workbench-cc-canvas--measure face text) width) return text
             finally return text)))

(defun workbench-cc-canvas--paint-top (surface layout model fonts)
  "Draw the team identity, update time and capacity from MODEL in LAYOUT."
  (pcase-let* ((`(,small ,body ,title ,heading) fonts)
               (unit (plist-get layout :unit))
               (width (plist-get layout :width))
               (height (nth 3 (plist-get layout :top)))
               (info (plist-get model :title))
               (team (plist-get info :team)) (project (plist-get info :project))
               (caption (or team project "Jira board"))
               (wip (plist-get model :wip))
               (gauges (append (when (plist-get wip :team-limit)
                                 `(("Team" ,(plist-get wip :team) ,(plist-get wip :team-limit))))
                               `(("Board" ,(plist-get wip :board) ,(plist-get wip :board-limit)))))
               (n (length (plist-get model :stale-keys)))
               (warning (plist-get model :warning))
               (stale (plist-get model :stale-label))
               (caution (workbench-cc-canvas--colour :over))
               (alert (if (> n 0) (workbench-cc-canvas--colour :max)
                        (workbench-cc-canvas--colour :dim)))
               (main (workbench-cc-canvas--colour :text))
               (muted (workbench-cc-canvas--colour :dim))
               (start (plist-get layout :start))
               (lanes (length (plist-get layout :columns)))
               (total (length (plist-get model :columns)))
               (range (when (< lanes total)
                        (if (= lanes 1) (format "Lane %d / %d" (1+ start) total)
                          (format "Lanes %d–%d / %d" (1+ start) (+ start lanes) total)))))
    (if (or (< width (round (* 760 unit))) (< height (round (* 60 unit))))
        (let* ((ym (/ height 4))
               (x (round (* 12 unit)))
               (space (- width (* 2 x)))
               (suffix (if (> space (* 300 unit)) " WIP" ""))
               (text (mapconcat (pcase-lambda (`(,label ,value ,limit))
                                  (format "%s%s %s/%s" label suffix (or value "?") (or limit "?")))
                                gauges "   "))
               (caption-width (- space (if range (round (* 94 unit)) 0)))
               (stale-w (workbench-cc-canvas--measure small stale)))
          (workbench-cc-canvas--label surface heading (or warning caption) x ym
                                      caption-width (if warning caution main))
          (when range
            (workbench-cc-canvas--label surface small range x ym space muted 'right))
          (workbench-cc-canvas--label surface small text x (* 3 ym)
                                      (- space stale-w (round (* 8 unit))) muted)
          (workbench-cc-canvas--label surface small stale x (* 3 ym) space alert 'right))
      (let* ((right (- width (round (* 18 unit))))
             (stale-w (round (* 100 unit)))
             (stale-x (- right stale-w))
             (divider (- right (round (* 114 unit))))
             (stride (round (* 154 unit)))
             (start-x (- divider (* (length gauges) stride)))
             (x (round (* 70 unit)))
             (available (- start-x x (round (* 20 unit))))
             (subtitle (workbench-cc-canvas--subtitle info range warning small available)))
        (workbench-cc-canvas--board-icon surface (round (* 18 unit)) (round (* 18 unit)) unit)
        (workbench-cc-canvas--label surface title caption x (round (* 25 unit)) available main)
        (workbench-cc-canvas--label surface small subtitle x (round (* 50 unit)) available
                                    (if warning caution muted))
        (cl-loop for (label count limit) in gauges for i from 0
                 do (workbench-cc-canvas--paint-gauge
                     surface small (+ start-x (* i stride)) (round (* 27 unit))
                     (round (* 126 unit)) unit (concat label " WIP") count limit))
        (workbench-canvas-fill-rect surface divider (round (* 20 unit)) (round unit) (round (* 34 unit))
                                    (workbench-cc-canvas--colour :line))
        (workbench-cc-canvas--label surface body stale stale-x (round (* 26 unit)) stale-w alert 'centre)
        (workbench-cc-canvas--label surface small
                                    (concat "Over " (workbench-cc-canvas--threshold model))
                                    stale-x (round (* 47 unit)) stale-w muted 'centre)))))

(defun workbench-cc-canvas--initials (name)
  "Return up to two initials for NAME or a dash for an unassigned issue."
  (let ((words (and name (split-string name))))
    (if words
        (upcase (concat (substring (car words) 0 1)
                        (when (cdr words) (substring (car (last words)) 0 1))))
      "–")))

(defun workbench-cc-canvas--paint-owner (surface face x y width unit owner background)
  "Draw OWNER and a small monogram on BACKGROUND within WIDTH at X, Y."
  (let* ((colours [#xFF92CCFF #xFF88E0CF #xFFF1B4CC #xFFC5BAFF #xFFF4CBA3])
         ;; Pastels suit a dark theme. Pull them towards the text colour so they
         ;; stay readable when the theme is light.
         (ink (if owner (workbench-canvas-mix
                         (aref colours (mod (sxhash-equal owner) (length colours)))
                         (workbench-cc-canvas--colour :text) 0.3)
                (workbench-cc-canvas--colour :dim)))
         (diameter (round (* 24 unit)))
         (indent (round (* 32 unit))))
    (workbench-canvas-round-rect surface x (- y (round (* 12 unit))) diameter diameter (round (* 12 unit))
                                 (workbench-canvas-mix background ink 0.15))
    (workbench-cc-canvas--label surface face (workbench-cc-canvas--initials owner)
                                x y diameter ink 'centre)
    (workbench-cc-canvas--label surface face (or owner "Unassigned") (+ x indent) y
                                (- width indent)
                                (workbench-cc-canvas--colour (if owner :secondary :dim)))))

(defun workbench-cc-canvas--paint-card (surface card fonts unit stale-days selected)
  "Paint CARD, emphasising SELECTED and tickets older than STALE-DAYS."
  (pcase-let* ((`(,small ,body . ,_) fonts)
               (`(,x ,y ,w ,h) (plist-get card :rect))
               (ticket (plist-get card :ticket))
               (key (plist-get card :key))
               (focus (equal key selected))
               (background (workbench-cc-canvas--colour (if focus :focused :card)))
               (stale (workbench-cc-canvas--stale-p ticket (plist-get card :queue) stale-days))
               (age (workbench-cc-canvas--age-label (plist-get ticket :days)))
               (badge (if stale (concat "Stale · " age) age))
               (pad (round (* (if (< w (* 190 unit)) 9 12) unit)))
               (left (+ x pad))
               (width (- w (* 2 pad)))
               (badge-w (min (/ width 2) (+ (workbench-cc-canvas--measure small badge)
                                             (if stale (round (* 14 unit)) 0))))
               (badge-x (- (+ left width) badge-w))
               (top (+ y (round (* 18 unit))))
               (short (< h (round (* 92 unit))))
               (lines (workbench-canvas-wrap (car body) (plist-get ticket :summary)
                                             width (if short 1 2) (cdr body))))
    (workbench-canvas-round-rect surface x y w h (round (* 8 unit)) background
                                 (workbench-cc-canvas--colour (if focus :select :line))
                                 (round (* (if focus 2 1) unit))
                                 (workbench-cc-canvas--colour :column))
    (workbench-cc-canvas--label surface small key left top (- width badge-w (round (* 8 unit)))
                                (workbench-cc-canvas--colour :key))
    (when stale
      (workbench-canvas-round-rect surface badge-x (- top (round (* 10 unit))) badge-w (round (* 20 unit))
                                   (round (* 6 unit)) (workbench-cc-canvas--colour :stale)))
    (workbench-cc-canvas--label surface small badge badge-x top badge-w
                                (workbench-cc-canvas--colour (if stale :max :dim))
                                (if stale 'centre 'right))
    (cl-loop for line in lines for i from 0
             do (workbench-cc-canvas--label
                 surface body line left (+ y (round (* (+ 39 (* i 18)) unit))) width
                 (workbench-cc-canvas--colour :text)))
    (when (>= h (round (* 72 unit)))
      (workbench-cc-canvas--paint-owner surface small left (- (+ y h) (round (* 20 unit)))
                                        width unit (plist-get ticket :assignee) background))))

(defun workbench-cc-canvas--marker (surface queue x y unit)
  "Draw a small progress marker for QUEUE at X, Y."
  (let* ((ink (pcase queue
                (:backlog #xFF97A9C0) (:next #xFF91B9FA) (:wip #xFF61C4FF)
                (:review #xFFB9A2FF) (:done #xFF55D6B2)))
         (base (workbench-cc-canvas--colour :column))
         (radius (round (* 7 unit)))
         (stroke (round (* 2 unit)))
         (centre (+ x radius)))
    (workbench-canvas-round-rect surface x (- y radius) (* 2 radius) (* 2 radius)
                                 radius (if (eq queue :done) ink base) ink stroke)
    (pcase queue
      ((or :next :wip :review)
       ;; Leave a gap between the dot and ring even at the smallest zoom.
       (let* ((inner (min (round (* 4 unit)) (- radius stroke 1)))
              (r (if (eq queue :next) (max 1 (/ inner 2)) inner)))
         (workbench-canvas-round-rect surface (- centre r) (- y r) (* 2 r) (* 2 r) r ink)
         (when (eq queue :wip)
           (workbench-canvas-fill-rect surface centre (- y r) r (* 2 r) base))))
      (:done
       (cl-loop for dy in '(0 1 2 1 0 -1 -2 -3) for dx from 3
                do (workbench-canvas-fill-rect
                    surface (+ x (round (* dx unit))) (+ y (round (* dy unit)))
                    stroke stroke base))))))

(defun workbench-cc-canvas--paint-header (surface lane column fonts unit)
  "Draw the status name and count of COLUMN in LANE."
  (pcase-let* ((`(,x ,y ,w ,h) (plist-get lane :header))
               (small (car fonts))
               (cy (+ y (/ h 2)))
               (value (format "%s%s" (or (plist-get column :count) "?")
                              (if (plist-get column :limited) "+" "")))
               (pad (round (* 12 unit)))
               (width (max (* 2 pad) (+ (workbench-cc-canvas--measure small value) pad)))
               (left (- (+ x w) width pad))
               (half (round (* 10 unit))))
    (workbench-cc-canvas--marker surface (plist-get column :queue) (+ x (round (* 14 unit))) cy unit)
    (workbench-cc-canvas--label surface (nth 3 fonts) (plist-get column :name)
                                (+ x (round (* 36 unit))) cy (- left x (round (* 42 unit)))
                                (workbench-cc-canvas--colour :text))
    (workbench-canvas-round-rect surface left (- cy half) width (* 2 half) (round (* 7 unit))
                                 (workbench-cc-canvas--colour :line))
    (workbench-cc-canvas--label surface small value left cy width
                                (workbench-cc-canvas--colour :secondary) 'centre)))

(defun workbench-cc-canvas--paint-empty (surface lane column fonts unit)
  "Distinguish an empty COLUMN from a failed query in LANE."
  (pcase-let* ((`(,x ,y ,w ,h) (plist-get lane :header))
               (reason (plist-get column :error))
               (cy (+ y h (round (* 25 unit))))
               (width (- w (round (* 24 unit))))
               (left (+ x (round (* 12 unit))))
               (muted (workbench-cc-canvas--colour :dim)))
    (workbench-cc-canvas--label
     surface (cadr fonts) (if reason "Couldn’t load tickets" "No tickets")
     left cy width (if reason (workbench-cc-canvas--colour :max) muted) 'centre)
    (when reason
      (workbench-cc-canvas--label surface (car fonts) reason left (+ cy (round (* 21 unit)))
                                  width muted 'centre)
      (workbench-cc-canvas--label surface (car fonts) "R to retry" left (+ cy (round (* 43 unit)))
                                  width (workbench-cc-canvas--colour :key) 'centre))))

(defun workbench-cc-canvas--paint-range (surface lane column face unit)
  "Show the visible range of COLUMN and page controls in LANE."
  (pcase-let* ((`(,x ,y ,w ,h) (plist-get lane :more))
               (offset (plist-get lane :offset))
               (end (+ offset (length (plist-get lane :cards))))
               (total (plist-get column :count))
               (cy (+ y (/ h 2) (round (* 2 unit)))))
    (workbench-cc-canvas--label surface face (format "%d–%d of %d" (1+ offset) end total)
                                x cy w (workbench-cc-canvas--colour :secondary) 'centre)
    (dolist (back '(t nil))
      (let ((left (if back (+ x (round (* 10 unit))) (- (+ x w) (round (* 18 unit)))))
            (enabled (if back (> offset 0) (< end total))))
        (when enabled
          (cl-loop for i from 0 for dy in '(-2 -1 0 1 2 1 0 -1 -2)
                   do (workbench-canvas-fill-rect
                       surface (+ left (round (* i unit))) (+ cy (round (* dy unit (if back -1 1))))
                       (round (* 2 unit)) (round (* 2 unit)) (workbench-cc-canvas--colour :key))))))))

(defun workbench-cc-canvas--paint-notice (surface layout fonts notice)
  "Display one setup or recovery NOTICE for a board-wide failure."
  (pcase-let* ((`(,heading ,reason ,action) notice)
               (unit (plist-get layout :unit))
               (w (plist-get layout :width))
               (h (plist-get layout :height))
               (width (min (round (* 540 unit)) (- w (round (* 24 unit)))))
               (x (/ (- w width) 2))
               (small (car fonts))
               (title (if (> width (round (* 300 unit))) (nth 2 fonts) (nth 3 fonts)))
               (body (if (> width (round (* 300 unit))) (nth 1 fonts) small))
               (lines (workbench-canvas-wrap (car body) reason width 3 (cdr body)))
               (next (workbench-canvas-wrap (car small) action width 3 (cdr small)))
               (space (round (* unit (+ 60 (* 20 (+ (length lines) (length next)))))))
               (icon (>= h (+ space (round (* 56 unit)))))
               (cy (+ (/ (- h space) 2) (round (* unit (if icon 44 16))))))
    (when icon
      (workbench-cc-canvas--board-icon surface (- (/ w 2) (round (* 19 unit)))
                                       (- cy (round (* 65 unit))) unit))
    (workbench-cc-canvas--label surface title heading x cy width
                                (workbench-cc-canvas--colour :text) 'centre)
    (cl-incf cy (round (* 33 unit)))
    (dolist (line lines)
      (workbench-cc-canvas--label surface body line x cy width
                                  (workbench-cc-canvas--colour :secondary) 'centre)
      (cl-incf cy (round (* 20 unit))))
    (cl-incf cy (round (* 10 unit)))
    (dolist (line next)
      (workbench-cc-canvas--label surface small line x cy width
                                  (workbench-cc-canvas--colour :key) 'centre)
      (cl-incf cy (round (* 20 unit))))))

(defun workbench-cc-canvas--paint (surface model layout selected &optional previous)
  "Draw MODEL on SURFACE from LAYOUT with SELECTED highlighted.
Supply PREVIOUS only for a selection change on the same surface and model.
Repaint a scrolling lane, or just the two cards whose focus changed."
  (let* ((unit (plist-get layout :unit))
         (fonts (workbench-cc-canvas--fonts (plist-get layout :k) (plist-get layout :zoom)))
         (same (and previous (equal unit (plist-get previous :unit))
                    (equal (plist-get layout :start) (plist-get previous :start))))
         (before (plist-get previous :selected)))
    (unless same
      (fillarray (workbench-canvas-surface-vec surface) (workbench-cc-canvas--colour :background))
      (cond
       ((plist-get layout :tiny)
        (workbench-cc-canvas--label surface (car fonts) "Enlarge pane to see board"
                                      0 (/ (plist-get layout :height) 2)
                                      (plist-get layout :width) (workbench-cc-canvas--colour :dim)
                                      'centre))
       ((plist-get model :notice)
        (workbench-cc-canvas--paint-notice surface layout fonts (plist-get model :notice)))
       (t (workbench-cc-canvas--paint-top surface layout model fonts))))
    (cl-loop
     for lane in (unless (plist-get model :notice) (plist-get layout :columns)) for i from 0
     for column = (nth (plist-get lane :index) (plist-get model :columns))
     for old = (and same (nth i (plist-get previous :columns)))
     for changed = (not (equal (plist-get lane :offset) (plist-get old :offset)))
     do
     (when changed
       (pcase-let ((`(,x ,y ,w ,h) (plist-get lane :rect)))
         (workbench-canvas-round-rect surface x y w h (round (* 11 unit))
                                      (workbench-cc-canvas--colour :column) nil nil
                                      (workbench-cc-canvas--colour :background)))
       (workbench-cc-canvas--paint-header surface lane column fonts unit)
       (unless (plist-get lane :cards)
         (workbench-cc-canvas--paint-empty surface lane column fonts unit))
       (when (plist-get lane :more)
         (workbench-cc-canvas--paint-range surface lane column (car fonts) unit)))
     (dolist (card (plist-get lane :cards))
       (when (or changed (equal (plist-get card :key) before)
                 (equal (plist-get card :key) selected))
         (workbench-cc-canvas--paint-card
          surface card fonts unit (plist-get model :stale-days) selected))))))

(provide 'workbench-command-centre-canvas-paint)
;;; workflows/command-centre-canvas-paint.el ends here
