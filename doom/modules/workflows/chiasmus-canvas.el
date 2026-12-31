;;; chiasmus-canvas.el --- Draw a Chiasmus page using the shared Canvas -*- lexical-binding: t; -*-

(require 'workbench-chiasmus-model
         (expand-file-name "chiasmus-model" (file-name-directory (macroexp-file-name))))
(require 'workbench-canvas-type
         (expand-file-name "../tools/canvas-type" (file-name-directory (macroexp-file-name))))

;; Bound for one paint only. Every hit zone and primitive uses the same
;; design space. The controller owns the graph, selection and popup.
(defvar workbench-map--brush nil)
(defvar workbench-map--hits nil)

(defun workbench-map--palette ()
  (let* ((p (workbench-canvas-palette))
         (bg (plist-get p :bg)) (fg (plist-get p :fg))
         (accent (plist-get p :accent)) (good (plist-get p :good))
         (other (workbench-canvas-colour 'font-lock-constant-face :foreground fg)))
    (append
     (list :ink fg :body (workbench-canvas-mix bg fg .89) :low (workbench-canvas-mix bg fg .78)
           :dim (plist-get p :muted) :active accent :on (plist-get p :focus)
           :edge (plist-get p :line) :black bg :wire (workbench-canvas-mix bg accent .72)
           :grid (workbench-canvas-mix bg fg .09) :rule (workbench-canvas-mix bg fg .16)
           :blue (workbench-canvas-mix bg accent .13) :ring (workbench-canvas-mix bg accent .23)
           :graph (workbench-canvas-mix bg fg .021) :purple other :green good
           :violetbox (workbench-canvas-mix bg other .14) :mintbox (workbench-canvas-mix bg good .14))
     p)))

(defun workbench-map--hit (x y w h action)
  (push (list x y w h action) workbench-map--hits))

(defun workbench-map--width (face text)
  (ceiling (workbench-canvas-measure (nth face (workbench-canvas-brush-fonts workbench-map--brush))
                                     text)
           (workbench-canvas-brush-scale workbench-map--brush)))

(defun workbench-map--box (x y w h colour &optional radius border thickness)
  (workbench-canvas-box workbench-map--brush x y w h colour radius border thickness))

(defun workbench-map--label (x y text face colour &optional width align)
  (workbench-canvas-label-at workbench-map--brush face text x y (or width 1530) colour align))

(defun workbench-map--location (x y text font ink width)
  "Keep both ends of a file location, including the line number."
  (let ((label (workbench-graph-fit-label text (- width 2) (lambda (s) (workbench-map--width font s)))))
    (workbench-map--label x y label font ink width)))

(defun workbench-map--centre (x y str face col)
  (let ((w (+ (workbench-map--width face str) 2)))
    (workbench-map--label (- x (/ w 2)) y str face col w 'centre)))

(defun workbench-map--dot (x y r col) (workbench-canvas-disc workbench-map--brush x y r col))

(defun workbench-map--segment (x1 y1 x2 y2 w col) (workbench-canvas-segment workbench-map--brush x1 y1 x2 y2 w col))

(defun workbench-map--stroke (pts w col)
  (while (cdr pts)
    (workbench-map--segment (caar pts) (cadar pts) (caadr pts) (cadadr pts) w col)
    (when (cddr pts) (workbench-map--dot (caadr pts) (cadadr pts) (/ w 2.0) col))
    (setq pts (cdr pts))))

(defun workbench-map--triangle (x y c)
  (workbench-canvas-path workbench-map--brush c (vector (vector x (- y 6)) (vector (+ x 9) y) (vector x (+ y 6)))))

(defun workbench-map--ring (x y r c in)
  (workbench-map--dot x y r c) (workbench-map--dot x y (- r 2) in))

(defun workbench-map--icon (kind x y colour &optional scale)
  (let* ((s (or scale 1)) (stroke (* 1.8 s))
         (left (- x (* s 11))) (top (- y (* s 11))))
    (cl-labels ((xy (a b) (list (+ left (* s a)) (+ top (* s b))))
                (line (&rest pts) (workbench-map--stroke (mapcar (lambda (p) (xy (car p) (cadr p))) pts) stroke colour))
                (disc (a b r) (apply #'workbench-map--dot (append (xy a b) (list (* s r) colour)))))
      (pcase kind
        ('repo
         (line '(19 20) '(4 20) '(3 18) '(3 4) '(4 2) '(19 2) '(19 20))
         (line '(3 17) '(19 17)) (line '(7 2) '(7 17)))
        ('folder
         (line '(2 8) '(2 4) '(8 4) '(11 7) '(20 7) '(20 18) '(2 18) '(2 8) '(10 8)))
        ('file
         (line '(4 2) '(13 2) '(18 7) '(18 20) '(4 20) '(4 2))
         (line '(13 2) '(13 7) '(18 7)) (line '(7 11) '(15 11)) (line '(7 15) '(13 15)))
        ('branch (disc 5 4 2.6) (disc 17 5 2.6) (disc 5 18 2.6)
         (line '(5 4) '(5 18)) (line '(17 5) '(17 9) '(15 11) '(8 11) '(5 14)))
        ('test (line '(7 2) '(15 2)) (line '(9 2) '(9 9) '(3 18) '(4 20) '(18 20) '(19 18) '(13 9) '(13 2))
         (line '(6 14) '(16 14)))
        ('command (line '(2 4) '(20 4) '(20 18) '(2 18) '(2 4))
         (line '(6 8) '(9 11) '(6 14)) (line '(11 14) '(16 14)))
        ('impact (disc 4 11 2.8) (disc 18 4 2.8) (disc 18 18 2.8)
         (line '(4 11) '(9 11) '(13 4) '(18 4)) (line '(9 11) '(13 18) '(18 18)))
        ('fn (line '(16 3) '(13 2) '(11 3) '(10 5) '(8 17) '(6 20) '(3 19))
         (line '(4 9) '(14 9)) (line '(13 13) '(19 19)) (line '(13 19) '(19 13)))
        ('chev (line '(8 5) '(14 11) '(8 17)))))))

(defun workbench-map--keycap (x y txt)
  (let ((w (max 27 (+ 16 (workbench-map--width 0 txt)))))
    (workbench-map--box x (- y 14) w 28 :blue 5 :edge)
    (workbench-map--label x y txt 0 :active w 'centre)
    (+ x w)))

(defun workbench-map--button (x y width text action &optional on)
  (workbench-map--box x (- y 17) width 34 (if on :on :card) 7 (if on :active :edge))
  (workbench-map--label x y text 9 (if on :active :body) width 'centre)
  (workbench-map--hit x (- y 18) width 36 action))

(defun workbench-map--size-controls (page width)
  "Keep the popup's own sizing controls in the same corner on every page."
  (let ((x (- width 242)) (percent (plist-get page :ui-percent)))
    (workbench-map--box (- x 16) 21 1 42 :rule)
    (workbench-map--label x 30 "UI size" 9 :body 61)
    (workbench-map--label x 54 "z −/+" 7 :low 61)
    (workbench-map--button (+ x 64) 42 38 "−" '(:size -10))
    (workbench-map--button (+ x 109) 42 69 (if (or (null percent) (= percent 100)) "Auto"
                                              (format "%d%%" percent))
                           '(:size 0) (and percent (/= percent 100)))
    (workbench-map--button (+ x 185) 42 38 "+" '(:size 10))))

(defun workbench-map--hint (x y keys label)
  (let ((ks (if (listp keys) keys (list keys))))
    (dolist (k ks) (setq x (+ 4 (workbench-map--keycap x y k))))
    (workbench-map--label (+ x 6) y label 1 :body)
    (+ x 34 (workbench-map--width 1 label))))

(defun workbench-map--logo (x y)
  (let ((a (+ x 32)) (b (+ y 32)))
    (workbench-map--stroke (list (list x y) (list (+ x 7) y) (list (- a 7) b) (list a b)) 3.2 :wire)
    (workbench-map--stroke (list (list x b) (list (+ x 7) b) (list (- a 7) y) (list a y)) 3.6 :active)
    (workbench-map--ring x y 5 :wire :bg) (workbench-map--ring a b 5 :wire :bg)
    (workbench-map--dot x b 5 :active) (workbench-map--dot a y 5 :active)))

(defun workbench-map--rule (x y w &optional c) (workbench-map--box x y w 1 (or c :rule)))

(defun workbench-map--stage (width height)
  (workbench-map--box 356 194 width height :graph 12 :rule)
  (cl-loop for y from 212 below (+ 184 height) by 23 do
           (cl-loop for x from 376 below (+ 345 width) by 23 do (workbench-map--box x y 2 2 :grid))))

(defun workbench-map--stroke-span (x y w h colour kind &optional background)
  "Paint one clipped axis-aligned span with KIND's non-colour encoding."
  (let* ((wide (> w h)) (length (max w h))
         (radius (if background .575 1.25)))
    (cl-labels ((bar (offset size r ink)
                  (workbench-map--box (+ (- x r) (if wide offset 0)) (+ (- y r) (if wide 0 offset))
                                      (+ (* 2 r) (if wide size 0)) (+ (* 2 r) (if wide 0 size)) ink)))
      (pcase kind
        ('possible
         (cl-loop for pos from 0 below length by 13 do
                  (bar pos (min 5.5 (- length pos)) radius colour)))
        ('observed
         (bar 0 length (if background 1.6 2.65) colour)
         (bar 0 length (if background .45 .8) :bg))
        (_ (bar 0 length radius colour))))))

(defun workbench-map--wire (x y x2 y2 col &optional kind)
  (let* ((span (- x2 x 10)) (end (- x2 10))
         (bend (* span 0.47)) (mx (/ (+ x end) 2.0)) (my (/ (+ y y2) 2.0))
         ;; A vertical offset alone vanishes on steep branches. Shift the
         ;; two halves sideways by tan(angle / 2) times their radius so the
         ;; width measured across the tangent at the join stays constant.
         (dx (- span (* 2 bend))) (dy (- y2 y))
         (tilt (/ dy (max 1.0 (+ dx (sqrt (+ (* dx dx) (* dy dy))))))))
    (cl-labels
        ((curve (r ink)
           (let ((offset (* r tilt)) (a (+ x bend)) (b (- end bend)))
             (workbench-canvas-path workbench-map--brush ink
               (vector (vector x (- y r))
                       (vector (+ a offset) (- y r) (+ mx offset) (- my r))
                       (vector (+ b offset) (- y2 r) end (- y2 r))
                       (vector end (+ y2 r))
                       (vector (- b offset) (+ y2 r) (- mx offset) (+ my r))
                       (vector (- a offset) (+ y r) x (+ y r))))))
         (altitude (p) (+ y (* p p (- 3 (* 2 p)) (- y2 y)))))
      (pcase kind
        ('possible
         (dotimes (i 6)
           (let ((a (/ i 6.0)) (b (/ (+ i .6) 6.0)))
             (workbench-map--segment (+ x (* a span)) (altitude a)
                                     (+ x (* b span)) (altitude b) 2.6 col))))
        ('observed (setq col :active) (curve 3.2 col) (curve 1 :graph))
        (_ (curve 1.3 col))))
    (workbench-map--triangle end y2 col)))

(defun workbench-map--node (x y w h type title subtitle &optional variant font)
  (let* ((on (eq variant 'focus))
         (col (pcase variant ('focus :active) ('test :purple) ('output :green) (_ :body)))
         (back (pcase variant ('focus :active) ('test :violetbox) ('output :mintbox) (_ :blue))))
    (when on (workbench-map--box (- x 5) (- y (/ h 2) 5) (+ w 10) (+ h 10) :ring 14))
    (workbench-map--box x (- y (/ h 2)) w h (if on :on :card) 10 (if on :active :edge) (if on 2 1))
    (workbench-map--box (+ x 15) (- y 19) 38 38 back 8)
    (workbench-map--icon type (+ x 34) y (if on :black col))
    (workbench-map--label (+ x 67) (- y 12) title (or font 10) (if on :active :ink) (- w 76))
    (workbench-map--location (+ x 67) (+ y 14) subtitle 1 (if on :body :low) (- w 76))))

(defun workbench-map--kind (item)
  (pcase (plist-get item :kind)
    ((or 'folder 'file 'test) (plist-get item :kind))
    ((or 'entry 'key) 'command) ('hook 'branch) (_ 'fn)))

(defun workbench-map--short (item)
  "Prefer the distinctive tail of nested paths and qualified names."
  (let ((name (or (plist-get item :name) "No definition")))
    (pcase (plist-get item :kind)
      ((or 'folder 'file) (workbench-graph-label item))
      ('test (string-remove-prefix "test/" name))
      (_ (if (string-match "\\`[[:alnum:]_]+\\(?:--\\|/\\)\\(.+\\)" name)
             (match-string 1 name) name)))))

(defun workbench-map--count (page)
  (format "%d / %d" (if (plist-get page :choice) (1+ (plist-get page :index)) 0)
          (length (plist-get page :items))))

(defun workbench-map--frame (page)
  (let ((level (plist-get page :level)) (focus (plist-get page :focus))
        (width (plist-get page :width)) (footer (- (plist-get page :height) 37))
        (impact (plist-get page :impact)) (status (plist-get page :status))
        (hint (plist-get page :observe-hint)))
    (workbench-map--logo 31 25)
    (workbench-map--label 82 40 "Chiasmus" 8 :ink 145)
    (workbench-map--box 229 23 1 36 :edge)
    (workbench-map--icon 'repo 263 41 :low)
    (workbench-map--label 285 41 (plist-get page :project) 10 :ink 278)
    (workbench-map--label 573 41 (workbench-graph-language-label (plist-get page :graph)) 1 :dim 150)
    (workbench-map--label 731 (if (or hint status) 28 41) (plist-get page :summary) 1 :low (- width 1106) 'right)
    (when (or status hint)
      (workbench-map--label 731 55 (string-join (delq nil (list status hint)) "  ·  ")
                            11 (if status :warn :active) (- width 1106) 'right))
    (workbench-map--button (- width 354) 42 75 "q  Hide" 'hide)
    (workbench-map--size-controls page width)
    (workbench-map--rule 0 81 width :edge)
    (workbench-map--box 0 82 315 (- footer 120) :panel)
    (workbench-map--box 314 82 1 (- footer 120) :rule)
    (workbench-map--label 28 121 "EXPLORE" 0 :dim)
    (workbench-map--keycap 201 121 "BS")
    (workbench-map--keycap 246 121 "RET")
    (workbench-map--box 44 189 2 279 :edge)
    (cl-loop for key in workbench-graph-levels
             for icon in '(repo folder file fn)
             for title in '("Repository" "Folder" "File" "Function")
             for label in (cons (plist-get page :project) (mapcar #'workbench-map--short focus))
             for cy from 192 by 91 for on = (eq key level) do
             (when on (workbench-map--box 13 (- cy 39) 287 78 :on 9 :active 1))
             (workbench-map--box 25 (- cy 19) 40 38 (if on :active :card) 8 (if on :active :edge))
             (workbench-map--icon icon 45 cy (if on :black :low))
             (workbench-map--label 77 (- cy 14) title 0 (if on :active :dim))
             (workbench-map--label 77 (+ cy 12) label (if (eq key 'function) 11 2)
                                   (if on :ink :body) 212)
             (workbench-map--hit 13 (- cy 39) 287 78 key))
    (workbench-map--rule 27 535 259)
    (when (eq level 'impact) (workbench-map--box 13 553 287 78 :on 9 :active))
    (workbench-map--box 25 573 40 38 :violetbox 8)
    (workbench-map--icon 'impact 45 592 :purple)
    (workbench-map--label 77 579 "Change impact" 2 :ink)
    (let ((n (length (plist-get impact :direct))) (m (length (plist-get impact :tests))))
      (workbench-map--label 77 605 (format "%d caller%s · %d test%s"
                                           n (if (= n 1) "" "s") m (if (= m 1) "" "s"))
                            11 :low 208))
    (workbench-map--keycap 254 577 "i")
    (workbench-map--hit 13 553 287 78 'impact)
    (workbench-map--rule 27 677 259)
    (if-let* ((entry (or (and (eq (plist-get (plist-get page :target) :kind) 'entry) (plist-get page :target))
                           (plist-get impact :entry) (car (plist-get impact :events)))))
        (progn
          (workbench-map--label 28 708 (if (eq entry (plist-get page :target)) "ENTRY POINT" "POSSIBLE ENTRY") 0 :dim)
          (workbench-map--icon (workbench-map--kind entry) 39 748 :active)
          (workbench-map--label 62 748 (workbench-map--short entry) 2 :ink 230)
          (workbench-map--label 62 778 (workbench-graph-at entry) 7 :low 230)
          (workbench-map--hit 20 697 270 99 entry))
      (workbench-map--label 28 708 "ENTRY POINTS" 0 :dim)
      (workbench-map--label 28 748 "No entry point resolved" 1 :low 260))
    (workbench-map--rule 0 (- footer 38) width :edge)
    (let ((x 28))
      (dolist (item
               (if (plist-get page :reading)
                   '(("j/k" "Scroll") ("h/l" "Pan") ("PgUp/Dn" "Page") ("Backspace" "Back")
                     ("RET" "Open source") ("v" "Text") ("q" "Hide"))
                 (list '("hjkl" "Move")
                       (list "RET" (cond ((eq level 'impact) "Open")
                                         ((and (eq level 'function) (not (plist-get page :column))) "Code")
                                         (t "Enter")))
                       '("Backspace" "Back") '("p" "Expand") '("s" "Source")
                       (if (eq level 'impact) '("Tab" "Section") '("i" "Impact"))
                       '("/" "Find") '("v" "Text") '("q" "Hide"))))
        (setq x (apply #'workbench-map--hint x footer item)))
      (when (and (eq level 'file) (plist-get page :choice) (not (plist-get page :reading)))
        (workbench-map--button (- width 440) footer 129 "x   Flow" 'flow t)))
    (workbench-map--hint (- width 290) footer "e" (workbench-graph-filter-label (plist-get page :graph)))
    (workbench-map--hit (- width 290) (- footer 25) 128 50 'evidence)
    (workbench-map--hint (- width 154) footer "o" "Observe")
    (workbench-map--hit (- width 154) (- footer 25) 124 50 'observe)))

(defun workbench-map--heading (page title detail extra)
  (let ((width (plist-get page :width)) (list-p (plist-get page :listing)))
    (workbench-map--label 356 132 title 5 :ink (- width 714))
    (workbench-map--location 357 178 detail 3 :low (- width (if list-p 565 398)))
    (workbench-map--label (- width 342) 135 extra 6 :active 301 'right)
    (when list-p (workbench-map--button (- width 183) 180 142 "d   File flow" 'definitions t))))

(defun workbench-map--card-hit (page item side x y w h)
  "Keep the keyboard selection visible while outlining a temporary preview."
  (let ((hover (plist-get page :hover)))
    (when (and (eq item (cadr hover)) (eq side (nth 2 hover))
               (not (and (eq item (plist-get page :choice)) (eq side (plist-get page :column)))))
      (workbench-map--box (+ x 6) (+ y 7) 4 (- h 14) :green 2))
    (workbench-map--hit x y w h (list :card item side))))

(defun workbench-map--links (page side centre extra)
  "Show the strongest three links, always including the selected step."
  (let* ((left (eq side :left)) (graph (plist-get page :graph))
         (links (plist-get page side)) (choice (plist-get page :choice))
         (index (or (and (eq side (plist-get page :column)) (cl-position choice links :key #'car)) 0))
         (start (max 0 (min (- (length links) 3) (1- index))))
         (shown (seq-take (nthcdr start links) 3))
         (w (+ 305 extra)) (x (if left 382 (- (plist-get page :width) 69 w))))
    (when links (workbench-map--keycap (+ x 11) 219 (if left "h" "l")))
    (workbench-map--centre (+ x (/ w 2)) 219
                           (format "%s   /   %s%d" (if left "CALLS THIS" "IT CALLS")
                                   (if (> (length links) 3)
                                       (format "%d–%d of " (1+ start) (+ start 3)) "")
                                   (length links)) 0 :dim)
    (unless links (workbench-map--centre (+ x (/ w 2)) 361 "None in this view" 1 :dim))
    (cl-loop for (item . _) in shown for i from 0
             for dy = (* 81 (- i (/ (1- (length shown)) 2.0)))
             for y = (+ 361 dy) for mid = (+ 361 (* dy 0.26))
             for on = (and (eq choice item) (eq side (plist-get page :column)))
             for kind = (workbench-graph-step-kind page item side)
             for test = (eq (plist-get item :kind) 'test) do
             (if left
                 (workbench-map--wire (+ x w) y centre mid
                                      (cond (on :active) (test :purple) (t :wire)) kind)
               (workbench-map--wire (+ centre 324 extra) mid x y :green kind))
             (workbench-map--node x y w 68 (workbench-map--kind item) (workbench-map--short item)
                                  (format "%s · %s" (capitalize (symbol-name kind))
                                          (workbench-graph-summary graph item))
                                  (cond (on 'focus) (test 'test) ((not left) 'output)) 9)
             (workbench-map--card-hit page item side x (- y 34) w 68))))

(defun workbench-map--flow (page)
  (let* ((target (plist-get page :target)) (width (plist-get page :width))
         (extra (/ (- width 1534) 3)) (centre (+ 762 extra)))
    (workbench-map--label 356 120 (plist-get target :name) 5 :ink (- width (if (> width 1720) 960 768)))
    (when (> width 1720)
      (workbench-map--label (- width 579) 121 "Hover to preview" 1 :low 163 'right))
    (workbench-map--button (- width 390) 121 154 "d   File flow" 'definitions)
    (workbench-map--button (- width 220) 121 177 "x   Expand flow" 'flow t)
    (workbench-map--location 357 162 (workbench-graph-at target t) 1 :low (- width 909))
    (cl-loop for kind in '(static possible observed) for x from (- width 526) by 164
             for ink = (if (eq kind 'observed) :active :body) do
             (workbench-map--stroke-span x 162 31 0 ink kind)
             (workbench-map--label (+ x 42) 162 (capitalize (symbol-name kind)) 1 ink 112)
             (workbench-map--hit (- x 8) 141 155 43 (list :evidence kind)))
    (workbench-map--stage (- width 397) 298)
    (workbench-map--links page :left centre extra)
    (workbench-map--links page :right centre extra)
    (workbench-map--centre (+ centre 162 (/ extra 2)) 219 "FOCUS" 0 :active)
    (workbench-map--node centre 361 (+ 324 extra) 88 (workbench-map--kind target) (workbench-map--short target)
                         (workbench-graph-at target)
                         (when (eq target (plist-get page :choice)) 'focus) 2)
    (workbench-map--card-hit page target nil centre 317 (+ 324 extra) 88)))

(defun workbench-map--preview-box (fit level reading)
  "Share the actual code rectangle between the saved-source reader and painter."
  (let* ((w (floor (car fit) (nth 2 fit))) (h (floor (cadr fit) (nth 2 fit)))
         (extra (min 268 (/ (- w 1534) 3))))
    (cond ((and reading (memq level '(local flow))) (list 19 100 (- w 38) (- h 176)))
          (reading (list 356 111 (- w 397) (- h 217)))
          ((eq level 'local) (list 19 (- h 299) (- w 515) 228))
          ((eq level 'flow) (list 19 (- h 305) (- w 342) 228))
          ((eq level 'file) (list (+ 888 extra) 216 (- w 929 extra) (- h 672)))
          ((eq level 'impact) (list (+ 782 extra) 216 (- w 823 extra) (- h 600)))
          (t (list 356 508 (- w 397) (- h 614))))))

(defun workbench-map-preview-size (fit level reading)
  "Return the visible source rows and columns at the current interface scale."
  (pcase-let ((`(,_ ,_ ,w ,h) (workbench-map--preview-box fit level reading)))
    (cons (min 200 (1+ (floor (- h 98) (if (> w 800) 25 23))))
          (floor (- w 112) (if (> w 800) 10 9)))))

(defun workbench-map--preview (page x y w h)
  "Draw the saved code for the pointer or keyboard card."
  (let* ((item (plist-get page :preview)) (lines (plist-get page :lines))
         (wide (> w 800)) (reading (plist-get page :reading))
         (hover (and (plist-get page :hover)
                     (or (not (eq item (plist-get page :choice)))
                         (not (eq (plist-get page :column) (plist-get page :preview-side))))))
         (accent (if hover :green :active))
         (fact (and item (workbench-graph-step-fact page item (plist-get page :preview-side))))
         (label (string-join
                 (delq nil (list (cond ((and fact (eq (plist-get page :level) 'impact))
                                        (concat "First hop · " (capitalize (symbol-name (workbench-graph-kind fact)))))
                                       (fact (workbench-graph-fact-label fact))
                                       ((equal (plist-get item :data-kind) "Input") "Read reference")
                                       ((and hover (workbench-graph-file-map-p page)) "Preview")
                                       ((and wide (not (plist-get page :excerpt))) "Saved source"))
                                 (if (and fact (not wide))
                                     (when (plist-get page :excerpt) "Excerpt")
                                   (workbench-graph-code-label page)))) "   ·   "))
         (right (- (+ x w) 130))
         (size (min (if wide 402 226) (+ 4 (workbench-map--width 1 label))))
         (title (if item (plist-get item :name) "No selection"))
         (tw (min (if wide 314 261) (+ 4 (workbench-map--width 2 title))))
         (dir (+ x 65 tw)))
    (workbench-map--box x y w h :panel 10 :edge)
    (workbench-map--icon 'file (+ x 25) (+ y 29) accent .85)
    (workbench-map--label (+ x 47) (+ y 29) title 2 (if hover :green :ink) (min tw (- w size 194)))
    (when (and item wide)
      (workbench-map--location dir (+ y 29) (workbench-graph-at item t) 1 :low (- right size dir 18)))
    (workbench-map--label (- right size) (+ y 29) label 1 :low size 'right)
    (workbench-map--rule (1+ x) (+ y 58) (- w 2))
    (when (and item (not reading)) (workbench-map--hit x y w h 'preview))
    (when item
      (workbench-map--button (+ right 16) (+ y 29) 99 (if reading "p   Back" "p   Expand") 'preview t))
    (if (not lines)
        (workbench-map--label (+ x 26) (+ y 98)
                              (cond (item "Source unavailable or changed. Press r to refresh.")
                                    ((eq (plist-get page :level) 'file) "No definitions mapped. RET opens the saved file.")
                                    (t "No test links found in this scope. Coverage is unknown."))
                              1 (if item :warn :dim) (- w 52))
      (let* ((pitch (if wide 25 23)) (first (plist-get page :first))
             (room (max 1 (1+ (floor (- h 98) pitch))))
             (visible (min room (length lines))))
        (workbench-map--box (+ x 75) (+ y 59) 1 (- h 60) :rule)
        (cl-loop for s in lines for i from first repeat visible
                 for cy from (+ y 82) by pitch
                 for definition = (= i (plist-get item :line)) do
                 (when definition
                   (workbench-map--box (+ x 76) (- cy 12) (- w 78) 24 (if hover :mintbox :blue))
                   (workbench-map--box (+ x 74) (- cy 12) 3 24 accent 1))
                 (workbench-map--label (+ x 5) cy (number-to-string i) 7 (if definition accent :dim) 55 'right)
                 (workbench-map--label (+ x 91) cy s (if wide 6 7)
                                       (cond (definition accent)
                                             ((string-match-p "^[ ]*\\(?:;\\|//\\|# \\)" s) :low)
                                             ((string-match-p "^[ ]*\"" s) :green)
                                             (t :ink))
                                       (- w 108)))
        (when (and reading (> (plist-get page :total) visible))
          (let* ((track (- h 82)) (total (plist-get page :total))
                 (thumb (max 16 (/ (* track visible) total)))
                 (pos (/ (* (- track thumb) (plist-get page :row)) (- total visible))))
            (workbench-map--box (- (+ x w) 10) (+ y 70) 3 track :edge 2)
            (workbench-map--box (- (+ x w) 11) (+ y 70 pos) 5 thumb :active 2)))))))

(defun workbench-map--list (page impact)
  "Draw the file index or test list, using a shared keyboard and mouse selection."
  (let ((w (- (car (plist-get page :code-box)) (if impact 377 380)))
        (h (- (plist-get page :height) 322)) (row (if impact 71 38)))
    (workbench-map--box 356 216 w h :panel 12 :rule)
    (workbench-map--icon (if (eq (plist-get page :section) :tests) 'test 'fn) 384 248 :purple .9)
    (workbench-map--label 409 248 (or (plist-get page :section-title) "Definitions") 10 :ink)
    (workbench-map--label (+ 356 w -142) 248 (workbench-map--count page) 6 :low 116 'right)
    (workbench-map--rule 357 277 (- w 2))
    (unless (plist-get page :items)
      (workbench-map--label 385 320 "No matching locations" 1 :dim))
    (cl-loop for item in (workbench-graph-rows page (/ (- h 70) row))
             for cy from (if impact 315 302) by row for top = (- cy (/ row 2))
             for on = (eq item (plist-get page :choice)) do
             (when on
               (workbench-map--box 365 top (- w 18) (- row 2) :on 6)
               (workbench-map--box 365 (+ 2 top) 3 (- row 6) :active 2))
             (workbench-map--card-hit page item nil 365 top (- w 18) row)
             (if impact
                 (let* ((font (nth 9 (workbench-canvas-brush-fonts workbench-map--brush)))
                        (scale (workbench-canvas-brush-scale workbench-map--brush))
                        (name (if (eq (plist-get item :kind) 'test)
                                  (replace-regexp-in-string "[-_/]" " " (workbench-map--short item))
                                (plist-get item :name)))
                        (lines (workbench-canvas-wrap (car font) name (floor (* scale (- w 54)))
                                                     2 (cdr font)))
                        (offset (if (cdr lines) 20 12)))
                   (workbench-map--label 383 (- cy offset) (car lines) 9 (if on :active :body) (- w 54))
                   (when (cdr lines)
                     (workbench-map--label 383 cy (cadr lines) 9 (if on :active :body) (- w 54)))
                   (workbench-map--label 383 (+ cy offset)
                                         (format "%s · %s"
                                                 (capitalize (symbol-name (workbench-graph-step-kind page item)))
                                                 (workbench-graph-at item)) 7 :low (- w 54)))
               (workbench-map--icon (workbench-map--kind item) 390 cy (if on :active :dim) .82)
               (workbench-map--label 414 cy (workbench-map--short item) 6 (if on :active :body) (- w 137))
               (workbench-map--label (+ w 283) cy (number-to-string (plist-get item :line))
                                     7 (if on :active :dim) 47 'right)))))

(defun workbench-map--group (page x y w title items limit colour &optional side)
  (workbench-map--label x y (format "%s   /   %s%d" title
                                    (if (> (length items) limit) (format "%d of " limit) "")
                                    (length items)) 0 colour)
  (unless items (workbench-map--label x (+ y 45) "None resolved in this scope" 1 :dim))
  (cl-loop for item in (seq-take items limit) for mid from (+ y 44) by 43
           for kind = (workbench-graph-step-kind page item side) do
           (workbench-map--icon (workbench-map--kind item) (+ x 12) mid colour .87)
           (workbench-map--label (+ x 36) mid (workbench-map--short item) 6 :ink (- w 265))
           (workbench-map--location (+ x w -215) mid (format "%s · %s" (capitalize (symbol-name kind))
                                                              (workbench-graph-at item)) 7 :low 215)
           (workbench-map--hit x (- mid 20) w 41 item)))

(defun workbench-map--file (page)
  (let* ((file (cadr (plist-get page :focus))) (graph (plist-get page :graph))
         (box (plist-get page :code-box)) (x (+ 26 (car box))) (w (- (nth 2 box) 51))
         (y (- (plist-get page :height) 438))
         (item (plist-get page :preview)) (details (cons :target (cons item page))))
    (workbench-map--heading page (plist-get file :name) (plist-get file :file)
                            (workbench-graph-summary graph file))
    (workbench-map--list page nil)
    (workbench-map--box (car box) y (nth 2 box) 332 :panel 12 :rule)
    (workbench-map--group details x (+ y 26) w "CALLS THIS"
                          (mapcar #'car (workbench-graph-callers graph item)) 2 :low :left)
    (workbench-map--rule x (+ y 164) w)
    (workbench-map--group details x (+ y 191) w "IT CALLS"
                          (mapcar #'car (gethash item (workbench-graph-outgoing graph))) 2 :green :right)))

(defun workbench-map--impact (page)
  (let* ((impact (plist-get page :impact)) (box (plist-get page :code-box))
         (x (+ 28 (car box))) (w (- (nth 2 box) 56)) (y (- (plist-get page :height) 361)))
    (workbench-map--heading page "Change impact" (plist-get (plist-get page :target) :name)
                            (format "%d indirect callers" (length (plist-get impact :indirect))))
    (workbench-map--list page t)
    (workbench-map--box (car box) y (nth 2 box) 255 :panel 12 :rule)
    (if (eq (plist-get page :section) :direct)
        (workbench-map--group page x (+ y 34) w "CANDIDATE TESTS" (plist-get impact :tests) 3 :low)
      (workbench-map--group page x (+ y 34) w "DIRECT CALLERS" (plist-get impact :direct) 3 :low))))

(defun workbench-map--paint (page fit previous painter)
  "Return an image and its hit regions for PAGE, reusing PREVIOUS when it fits."
  (pcase-let* ((`(,width ,height ,scale ,density) fit)
               (pixels (* scale density))
               (palette (workbench-map--palette))
               (image (workbench-canvas-image previous width height density))
               (surface (workbench-canvas-image-surface image (plist-get palette :bg)))
               (fonts (mapcar (lambda (spec)
                                (workbench-canvas-outline-face (* pixels (car spec)) (cadr spec)))
                              '((14 bold) (16 regular) (17 bold) (19 regular) (22 bold)
                                (33 bold) (16 mono) (14 mono) (25 bold) (15 bold)
                                (18 bold) (15 regular))))
               (workbench-map--brush
                (workbench-canvas-make-brush :surface surface :scale pixels
                                             :colours palette :fonts fonts))
               (workbench-map--hits nil))
    (let ((level (if (workbench-graph-file-map-p page) 'local (plist-get page :level))))
      (funcall painter
               (append (list :width (floor width scale) :height (floor height scale)
                             :code-box (workbench-map--preview-box fit level (plist-get page :reading)))
                       page)))
    (list :image image :hits workbench-map--hits :scale scale :hover (plist-get page :hover))))

(defun workbench-graph-paint (page fit previous)
  "Paint a definition, function or impact page."
  (workbench-map--paint
   page fit previous
   (lambda (page)
     (workbench-map--frame page)
     (unless (plist-get page :reading)
       (pcase (plist-get page :level)
         ('file (workbench-map--file page))
         ('impact (workbench-map--impact page))
         ('function (workbench-map--flow page))))
     (apply #'workbench-map--preview page (plist-get page :code-box)))))

(provide 'workbench-chiasmus-canvas)
;;; chiasmus-canvas.el ends here
