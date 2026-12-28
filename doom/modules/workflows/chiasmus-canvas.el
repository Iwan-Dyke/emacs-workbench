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

(defun workbench-map--centre (x y str face col &optional width)
  (let ((w (or width (+ (workbench-map--width face str) 2))))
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

(defun workbench-map--keycap (x y txt &optional colour)
  (let ((w (max 27 (+ 16 (workbench-map--width 0 txt)))))
    (workbench-map--box x (- y 14) w 28 :blue 5 :edge)
    (workbench-map--label x y txt 0 (or colour :active) w 'centre)
    (+ x w)))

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

(defun workbench-map--stage (height)
  (workbench-map--box 356 216 1137 height :graph 12 :rule)
  (cl-loop for y from 236 below (+ 206 height) by 23 do
           (cl-loop for x from 376 below 1482 by 23 do (workbench-map--box x y 2 2 :grid))))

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
         (bend (* span 0.47)) (mx (/ (+ x x2) 2)) (my (/ (+ y y2) 2)))
    (cl-labels
        ((curve (r ink)
           (workbench-canvas-path workbench-map--brush ink
             (vector (vector x (- y r))
                     (vector (+ x bend) (- y r) (- mx 5) (- my r))
                     (vector (- end bend) (- y2 r) end (- y2 r))
                     (vector end (+ y2 r))
                     (vector (- end bend) (+ y2 r) (- mx 5) (+ my r))
                     (vector (+ x bend) (+ y r) x (+ y r)))))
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
    (workbench-map--label (+ x 67) (+ y 14) subtitle 1 (if on :body :low) (- w 76))))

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
        (impact (plist-get page :impact)) (status (plist-get page :status)))
    (workbench-map--logo 31 25)
    (workbench-map--label 82 40 "Chiasmus" 8 :ink 145)
    (workbench-map--box 229 23 1 36 :edge)
    (workbench-map--icon 'repo 263 41 :low)
    (workbench-map--label 285 41 (plist-get page :project) 10 :ink 278)
    (workbench-map--label 573 41 (workbench-graph-language-label (plist-get page :graph)) 1 :dim 150)
    (workbench-map--label 731 41 (plist-get page :summary) 1 :low 537 'right)
    (workbench-map--box 1294 24 1 34 :edge)
    (workbench-map--hint 1322 41 '("Ctrl" "Shift" "G") "Hide")
    (workbench-map--hit 1300 10 230 65 'hide)
    (workbench-map--rule 0 81 1534 :edge)
    (workbench-map--box 0 82 315 735 :panel)
    (workbench-map--box 314 82 1 735 :rule)
    (workbench-map--label 28 121 "EXPLORE" 0 :dim)
    (workbench-map--keycap 226 121 "h")
    (workbench-map--keycap 259 121 "l")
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
    (workbench-map--rule 0 817 1534 :edge)
    (let ((x 28))
      (dolist (item (list '(("h" "l") "Level") '(("j" "k") "Select")
                          (list "RET" (if (memq level '(repo folder)) "Drill down" "Open source"))
                          (list "i" (if (eq level 'impact) "Back" "Impact"))
                          (when (eq level 'impact) '("Tab" "Section"))
                          '("/" "Find") '("g" "Refresh") '("v" "Text") '("q" "Return")))
        (when item (setq x (apply #'workbench-map--hint x 855 item))))
      (if status (workbench-map--label x 855 status 1 :warn (- 1503 x) 'right)
        (let ((filter (workbench-graph-filter-label (plist-get page :graph))))
          (workbench-map--hint 1244 855 "e" filter)
          (workbench-map--hit 1244 830 128 50 'evidence)
          (workbench-map--hint 1380 855 "o" "Observe")
          (workbench-map--hit 1380 830 124 50 'observe))))))

(defun workbench-map--heading (title detail extra)
  (workbench-map--label 356 132 title 5 :ink 820)
  (workbench-map--label 357 178 detail 3 :low 1136)
  (workbench-map--label 1194 135 extra 6 :active 301 'right))

(defun workbench-map--links (page side)
  "Show the strongest three links, always including the selected step."
  (let* ((left (eq side :left)) (graph (plist-get page :graph))
         (links (plist-get page side)) (choice (plist-get page :choice))
         (index (or (cl-position choice links :key #'car) 0))
         (start (max 0 (min (- (length links) 3) (1- index))))
         (shown (seq-take (nthcdr start links) 3))
         (x (if left 382 1160)) (w 305))
    (workbench-map--centre (+ x 152) 249
                           (format "%s   /   %s%d" (if left "CALLS THIS" "IT CALLS")
                                   (if (> (length links) 3)
                                       (format "%d–%d of " (1+ start) (+ start 3)) "")
                                   (length links)) 0 :dim)
    (unless links (workbench-map--centre (+ x 152) 409 "None in this view" 1 :dim))
    (cl-loop for (item . _) in shown for i from 0
             for dy = (* 96 (- i (/ (1- (length shown)) 2.0)))
             for y = (+ 409 dy) for mid = (+ 409 (* dy 0.26))
             for on = (eq choice item)
             for kind = (workbench-graph-step-kind page item side)
             for test = (eq (plist-get item :kind) 'test) do
             (if left
                 (workbench-map--wire (+ x w) y 762 mid
                                      (cond (on :active) (test :purple) (t :wire)) kind)
               (workbench-map--wire 1086 mid x y :green kind))
             (workbench-map--node x y w 74 (workbench-map--kind item) (workbench-map--short item)
                                  (format "%s · %s" (capitalize (symbol-name kind))
                                          (workbench-graph-summary graph item))
                                  (cond (on 'focus) (test 'test) ((not left) 'output)) 9)
             (workbench-map--hit x (- y 37) w 74 item))))

(defun workbench-map--flow (page)
  (let ((target (plist-get page :target)))
    (workbench-map--heading (plist-get target :name) "" (workbench-map--count page))
    (workbench-map--label 357 178 (workbench-graph-at target) 3 :low 625)
    (cl-loop for kind in '(static possible observed) for x from 1008 by 164
             for ink = (if (eq kind 'observed) :active :body) do
             (workbench-map--stroke-span x 178 31 0 ink kind)
             (workbench-map--label (+ x 42) 178 (capitalize (symbol-name kind)) 1 ink 112)
             (workbench-map--hit (- x 8) 157 155 43 (list :evidence kind)))
    (workbench-map--stage 348)
    (workbench-map--links page :left)
    (workbench-map--links page :right)
    (workbench-map--centre 924 249 "FOCUS" 0 :active)
    (workbench-map--node 762 409 324 94 (workbench-map--kind target) (workbench-map--short target)
                         (workbench-graph-at target)
                         (when (eq target (plist-get page :choice)) 'focus) 2)
    (workbench-map--hit 762 362 324 94 target)))

(defun workbench-map--preview (page x y w h)
  (let ((item (plist-get page :choice)) (lines (plist-get page :lines)))
    (workbench-map--box x y w h :panel 10 :edge)
    (workbench-map--icon 'file (+ x 25) (+ y 26) :active .85)
    (let* ((fact (workbench-graph-step-fact page item))
           (label (cond ((not fact) "Saved source")
                        ((eq (plist-get page :level) 'impact)
                         (concat "First hop · " (capitalize (symbol-name (workbench-graph-kind fact)))))
                        (t (workbench-graph-fact-label fact))))
           (size (+ 4 (workbench-map--width 1 label))))
      (workbench-map--label (+ x 47) (+ y 26) (if item (workbench-graph-at item t) "Candidate tests")
                            1 :body (- w size 90))
      (workbench-map--label (- (+ x w) size 23) (+ y 26) label 1 :dim size 'right))
    (workbench-map--rule (1+ x) (+ y 52) (- w 2))
    (if (not lines)
        (workbench-map--label (+ x 26) (+ y 97)
                              (if item "Source unavailable or changed. Press r to refresh."
                                "No test links found in this scope. Coverage is unknown.")
                              1 (if item :warn :dim) (- w 52))
      (workbench-map--hit x y w h 'open)
      (cl-loop for line in lines for i from (plist-get item :line)
               for cy from (+ y 80) by 27 while (< cy (- (+ y h) 12)) do
               (workbench-map--label (+ x 6) cy (number-to-string i) 7 :dim 58 'right)
               (workbench-map--label (+ x 82) cy line (if (> w 800) 6 7)
                                     (cond ((= cy (+ y 80)) :active)
                                           ((string-match-p "^[ \t]*\"" line) :green)
                                           (t :ink))
                                     (- w 102))))))

(defun workbench-map--list (page impact)
  "Draw the file index or test list, using a shared keyboard and mouse selection."
  (let ((w (if impact 405 508)) (row (if impact 71 38)))
    (workbench-map--box 356 216 w 570 :panel 12 :rule)
    (workbench-map--icon (if (eq (plist-get page :section) :tests) 'test 'fn) 384 248 :purple .9)
    (workbench-map--label 409 248 (or (plist-get page :section-title) "Definitions") 10 :ink)
    (workbench-map--label (+ 356 w -142) 248 (workbench-map--count page) 6 :low 116 'right)
    (workbench-map--rule 357 277 (- w 2))
    (unless (plist-get page :items)
      (workbench-map--label 385 320 "No matching locations" 1 :dim))
    (cl-loop for item in (workbench-graph-rows page (if impact 7 13))
             for cy from (if impact 315 302) by row for top = (- cy (/ row 2))
             for on = (eq item (plist-get page :choice)) do
             (when on
               (workbench-map--box 365 top (- w 18) (- row 2) :on 6)
               (workbench-map--box 365 (+ 2 top) 3 (- row 6) :active 2))
             (workbench-map--hit 365 top (- w 18) row item)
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
               (workbench-map--label 414 cy (workbench-map--short item) 6 (if on :active :body) 371)
               (workbench-map--label 791 cy (number-to-string (plist-get item :line))
                                     7 (if on :active :dim) 47 'right)))))

(defun workbench-map--group (page x y w title items limit colour &optional side)
  (workbench-map--label x y (format "%s   /   %d" title (length items)) 0 colour)
  (unless items (workbench-map--label x (+ y 45) "None resolved in this scope" 1 :dim))
  (cl-loop for item in (seq-take items limit) for mid from (+ y 44) by 43
           for kind = (workbench-graph-step-kind page item side) do
           (workbench-map--icon (workbench-map--kind item) (+ x 12) mid colour .87)
           (workbench-map--label (+ x 36) mid (workbench-map--short item) 6 :ink (- w 265))
           (workbench-map--label (+ x w -215) mid (format "%s · %s" (capitalize (symbol-name kind))
                                                           (workbench-graph-at item)) 7 :low 215)
           (workbench-map--hit x (- mid 20) w 41 item))
  (when (> (length items) limit)
    (workbench-map--label x (+ y 44 (* limit 43)) (format "+ %d more" (- (length items) limit)) 11 :dim)))

(defun workbench-map--file (page)
  (let ((file (cadr (plist-get page :focus))) (target (plist-get page :target))
        (lines (plist-get page :lines)))
    (workbench-map--heading (plist-get file :name) (plist-get file :file)
                            (workbench-graph-summary (plist-get page :graph) file))
    (workbench-map--list page nil)
    (workbench-map--box 888 216 605 570 :panel 12 :rule)
    (workbench-map--label 924 254 "SELECTED SYMBOL" 0 :active)
    (workbench-map--label 924 298 (or (plist-get target :name) "No definitions mapped") 10 :ink 544)
    (workbench-map--label 924 334 (or (cadr lines) (car lines)
                                      (if target "Source unavailable. Press r to refresh."
                                        "Press RET to open the saved file.")) 1 :low 540)
    (workbench-map--rule 924 377 532)
    (workbench-map--group page 924 411 540 "CALLS THIS" (mapcar #'car (plist-get page :left)) 3 :low :left)
    (workbench-map--rule 924 617 532)
    (workbench-map--group page 924 648 540 "IT CALLS" (mapcar #'car (plist-get page :right)) 2 :green :right)))

(defun workbench-map--impact (page)
  (let ((impact (plist-get page :impact)))
    (workbench-map--heading "Change impact" (plist-get (plist-get page :target) :name)
                            (format "%d indirect callers" (length (plist-get impact :indirect))))
    (workbench-map--list page t)
    (workbench-map--preview page 782 216 711 292)
    (workbench-map--box 782 531 711 255 :panel 12 :rule)
    (if (eq (plist-get page :section) :direct)
        (workbench-map--group page 810 565 655 "CANDIDATE TESTS" (plist-get impact :tests) 3 :low)
      (workbench-map--group page 810 565 655 "DIRECT CALLERS" (plist-get impact :direct) 3 :low))))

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
    (funcall painter page)
    (list :image image :hits workbench-map--hits :scale scale)))

(defun workbench-graph-paint (page fit previous)
  "Paint a definition, function or impact page."
  (workbench-map--paint
   page fit previous
   (lambda (page)
     (workbench-map--frame page)
     (pcase (plist-get page :level)
       ('file (workbench-map--file page))
       ('impact (workbench-map--impact page))
       ('function (workbench-map--flow page) (workbench-map--preview page 356 589 1137 196))))))

(provide 'workbench-chiasmus-canvas)
;;; chiasmus-canvas.el ends here
