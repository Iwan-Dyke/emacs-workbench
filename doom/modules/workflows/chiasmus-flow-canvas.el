;;; chiasmus-flow-canvas.el --- A pinned, expandable call tree -*- lexical-binding: t; -*-

(require 'workbench-chiasmus-map
         (expand-file-name "chiasmus-map" (file-name-directory (macroexp-file-name))))

(defun workbench-flow--header (page width)
  (let* ((start (plist-get (plist-get page :root) :item))
         (x (- width 527)) (status (plist-get page :status)))
    (workbench-map--box 0 0 width 84 :panel)
    (workbench-map--logo 28 25)
    (workbench-map--label 80 30 "Call flow" 8 :ink 165)
    (workbench-map--label 81 58 (plist-get page :project) 11 :low 163)
    (workbench-map--box 249 19 1 46 :rule)
    (workbench-map--button 270 42 90 "^   Start" 'start t)
    (workbench-map--location 379 29 (plist-get start :name) 4 :ink (- x 397))
    (workbench-map--location 379 57 (or status (workbench-graph-at start t)) 1
                             (if status :warn :low) (- x 397))
    (unless (plist-get page :reading)
      (workbench-map--button x 42 141 "f   Find path" 'path t)
      (workbench-map--button (+ x 161) 42 38 "−" .8)
      (workbench-map--centre (+ x 239) 42
                             (format "%d%%" (round (* 100 (aref (plist-get page :camera) 2)))) 6 :body)
      (workbench-map--button (+ x 279) 42 38 "+" 1.25)
      (workbench-map--button (+ x 326) 42 77 "0   Fit" 'fit))
    (workbench-map--button (+ x 420) 42 87 "x   Cards" 'flow)
    (workbench-map--rule 0 83 width)))

(defun workbench-flow--footer (page width height)
  (let ((top (- height 58)) (y (- height 29)) (x 19)
        (reading (plist-get page :reading)) (action (workbench-flow-action page)))
    (workbench-map--box 0 top width 58 :panel)
    (workbench-map--rule 0 top width)
    (dolist (item (if reading
                      '(("j/k" "Scroll") ("h/l" "Pan") ("PgUp/Dn" "Page") ("BS" "Back")
                        ("RET" "Open source") ("q" "Hide"))
                    `(("hjkl" "Move") ("RET" ,(capitalize (symbol-name action))) ("BS" "Back")
                      ,@(unless (eq action 'code) '(("p" "Code")))
                      ("s" "Source") ("HJKL" "Pan") ,@(when (>= width 1390) '(("i" "Impact")))
                      ("?" "Keys") ("q" "Hide"))))
      (setq x (apply #'workbench-map--hint x y item)))
    (unless reading
      (when (cdr (plist-get page :route))
        (workbench-map--button (- width 320) y 146
                               (if (plist-get page :solo) "a   Branches" "a   Path only") 'links t))
      (workbench-map--button (- width 164) y 144
                             (concat "e   " (workbench-graph-filter-label (plist-get page :graph)))
                             'evidence))))

(defun workbench-flow--name (x y item font colour width)
  "Keep the distinguishing tail of a long qualified name on screen."
  (let ((label (workbench-flow-name item (- width 2) (lambda (s) (workbench-map--width font s)))))
    (workbench-map--label x y label font colour width)))

(defun workbench-flow--draw-card (page card x y w h)
  "Draw one occurrence. Reduce detail before labels can overlap."
  (let* ((item (plist-get card :item)) (root (eq card (plist-get page :root)))
         (on (eq card (plist-get page :column))) (path (memq card (plist-get page :route)))
         (colour (cond (on :active) (root :green) (path :wire) (t :edge)))
         (cy (+ y (/ h 2))) (ink (cond (on :active) (root :green) (t :ink)))
         (count (workbench-flow-count page card)) (loop (plist-get card :cycle))
         (open (workbench-flow-children page card))
         (kind (workbench-graph-step-kind page item card))
         (solo (plist-get page :solo)))
    (when on (workbench-map--box (- x 4) (- y 4) (+ w 8) (+ h 8) :ring 12))
    (workbench-map--box x y w h (cond (on :on) (root :mintbox) (t :card))
                        (min 9 (/ h 5)) colour (if on 2 1))
    (workbench-map--card-hit page item card x y w h)
    (cond
     ((and (>= w 177) (>= h 63))
      (let* ((label (cond (solo (format "%02d" (1+ (cl-position card (plist-get page :route)))))
                          (loop "Loop") ((zerop count) nil) (t (format "%s %d" (if open "−" "+") count))))
             (cw (and label (+ 16 (workbench-map--width 0 label))))
             (top (- cy (if solo 31 22)))
             (font (if (> w 248) 10 2))
             (lines (and solo (workbench-flow-split-name
                               (plist-get item :name) (- w 30)
                               (lambda (s) (workbench-map--width font s))))))
        (if root
            (progn
              (workbench-map--dot (+ x 19) top 4 :green)
              (workbench-map--label (+ x 31) top "START" 0 :green))
          (workbench-map--stroke-span (+ x 14) top 24 0 (if path :active :low) kind)
          (workbench-map--label (+ x 46) top (capitalize (symbol-name kind)) 0 :low 90))
        (when label
          (let ((l (- (+ x w) cw 9)))
            (workbench-map--box l (- top 11) cw 22 (if loop :violetbox :blue) 5 :edge)
            (workbench-map--label l top label 0 (if loop :purple :active) cw 'centre)
            (unless solo
              (workbench-map--hit (- l 4) (- top 14) (+ cw 8) 28 (list :card item card 'toggle)))))
        (if lines
            (progn
              (workbench-map--label (+ x 14) (- cy 10) (car lines) font ink (- w 28))
              (workbench-map--label (+ x 14) (+ cy 10) (cdr lines) font ink (- w 28)))
          (workbench-flow--name (+ x 14) (+ cy 1) item font ink (- w 28)))
        (workbench-map--location (+ x 14) (+ cy (if solo 32 23)) (workbench-graph-at item) 11 :low (- w 28))))
     ((and (> w 76) (> h 21))
      (workbench-flow--name (+ x 9) cy item 9 ink (- w 18)))
     ((or root path on)
      (workbench-map--box (+ x 2) (- cy 1) (max 1 (- w 4)) 2 ink)))))

(defun workbench-flow--wrap (x y u v gap kind)
  "Continue a left-to-right path through the gutter between two rows."
  (let ((right (+ x gap)) (left (- u gap)) (mid (/ (+ y v) 2)))
    (workbench-map--stroke-span x y gap 0 :active kind)
    (workbench-map--stroke-span right y 0 (- mid y) :active kind)
    (workbench-map--stroke-span left mid (- right left) 0 :active kind)
    (workbench-map--stroke-span left mid 0 (- v mid) :active kind)
    (workbench-map--stroke-span left v gap 0 :active kind)
    (workbench-map--triangle (- u 9) v :active)))

(defun workbench-flow--draw-tree (page)
  (pcase-let* ((`(,_ ,y0 ,width ,height) (plist-get page :area))
               (`[,cx ,cy ,z] (plist-get page :camera))
               (boxes (workbench-graph-layout-boxes (plist-get page :layout)))
               (dx (- (/ width 2.0) (* cx z))) (dy (- (+ y0 (/ height 2.0)) (* cy z)))
               (end (+ y0 height)) (path (plist-get page :route)))
    (workbench-map--box 0 y0 width height :graph)
    (cl-loop for x from (mod dx 32) below width by 32 do
             (cl-loop for y from (+ y0 (mod (- dy y0) 32)) below end by 32 do
                      (workbench-map--box x y 1.5 1.5 :grid)))
    (cl-labels ((edge (card)
                  (when-let* ((parent (plist-get card :parent)))
                    (let* ((left (eq (plist-get card :side) :left))
                           (a (gethash (if left card parent) boxes)) (b (gethash (if left parent card) boxes))
                           (x (+ dx (* z (+ (car a) (nth 2 a))))) (u (+ dx (* z (car b))))
                           (y (+ dy (* z (+ (cadr a) (/ (nth 3 a) 2)))))
                           (v (+ dy (* z (+ (cadr b) (/ (nth 3 b) 2)))))
                           (kind (workbench-graph-kind (plist-get card :fact)))
                           (colour (if (memq card path) :active :wire)))
                      (when (and (>= (max y v) y0) (<= (min y v) end))
                        (cond
                         ((< u x) (workbench-flow--wrap x y u v (* z 23) kind))
                         ((and (< x width) (> u 0))
                          (if (and (>= z .55) (<= y0 y end) (<= y0 v end))
                              (workbench-map--wire x y u v colour kind)
                            (workbench-map--pipe a b dx dy z colour kind width end)))))))))
      (dolist (card (plist-get page :items)) (unless (memq card path) (edge card)))
      (mapc #'edge path))
    (maphash
     (lambda (card box)
       (pcase-let* ((`(,left ,top ,bw ,bh) box)
                    (x (+ dx (* z left))) (y (+ dy (* z top))) (w (* z bw)) (h (* z bh)))
         (when (and (< x width) (> (+ x w) 0) (< y end) (> (+ y h) y0))
           (workbench-flow--draw-card page card x y w h))))
     boxes)))

(defun workbench-flow--draw-path (page width y)
  "Keep a path in view independently of pan and zoom."
  (let* ((path (plist-get page :route)) (n (length path))
         (files (delete-dups (mapcar (lambda (c) (plist-get (plist-get c :item) :file)) path)))
         (limit (max 1 (floor (- width 198) 172)))
         (index (cl-position (plist-get page :column) path))
         (offset (max 0 (min (- n limit) (- index (/ limit 2)))))
         (shown (seq-take (nthcdr offset path) limit))
         (pitch (min 264 (/ (- width 190) (length shown)))))
    (workbench-map--rule 0 (- y 32) width)
    (workbench-map--label 25 (- y 9) "CALL PATH" 0 :dim)
    (workbench-map--label 25 (+ y 12)
                          (if (> n limit) (format "%d–%d of %d" (1+ offset) (+ offset limit) n)
                            (format "%d file%s" (length files) (if (= 1 (length files)) "" "s"))) 11 :low)
    (if (= 1 n)
        (workbench-map--label 165 y
                              (or (plist-get page :observe-hint)
                                  (if (zerop (workbench-flow-count page (car path)))
                                      "No connections resolved in this view."
                                    "Move left to callers or right to callees. Use f to reveal a path across files."))
                              1 :body (- width 180))
      (when (> offset 0) (workbench-map--label 131 y "…" 2 :dim))
      (when (< (+ offset limit) n) (workbench-map--label (- width 46) y "…" 2 :dim))
      (cl-loop for card in shown for x from 162 by pitch
               for item = (plist-get card :item) for on = (eq card (plist-get page :column))
               for root = (eq card (plist-get page :root)) for w = (- pitch 30) do
               (when (> x 162) (workbench-map--icon 'chev (- x 15) y :dim .83))
               (workbench-map--box x (- y 17) w 34 (if on :on :panel) 7
                                   (cond (on :active) (root :green) (t :rule)))
               (workbench-flow--name (+ x 10) y item 9
                                     (cond (root :green) (on :active) (t :body)) (- w 20))
               (workbench-map--card-hit page item card x (- y 17) w 34)))))

(defun workbench-graph-paint-flow (page fit previous)
  "Render an expandable call path using the map camera and saved code reader."
  (let* ((width (floor (car fit) (nth 2 fit))) (height (floor (cadr fit) (nth 2 fit)))
         (reading (plist-get page :reading))
         (top (- height 369)) (edge (- width 307)) mini
         (view (unless reading (workbench-graph-viewport page (list 0 84 width (- top 84)))))
         (result
          (workbench-map--paint
           (append view page) fit previous
           (lambda (data)
             (if reading
                 (workbench-map--preview data 19 100 (- width 38) (- height 176))
               (workbench-flow--draw-tree data)
               (workbench-map--hit 0 0 width 84 nil)
               (workbench-map--hit 0 top width (- height top) nil)
               (workbench-map--box 0 top width (- height top) :bg)
               (workbench-flow--draw-path data width (+ top 32))
               (workbench-map--preview data 19 (+ top 64) (- edge 35) 228)
               (workbench-map--box edge (+ top 64) 288 228 :panel 10 :edge)
               (workbench-map--label (+ edge 17) (+ top 93) "Overview" 2 :ink)
               (workbench-map--label (+ edge 125) (+ top 93)
                                     (format "%d cards" (length (plist-get data :items))) 1 :low 144 'right)
               (setq mini (workbench-map--mini (cons :target (cons (plist-get data :column) data))
                                                (+ edge 19) (+ top 128) 250 141)))
             (workbench-flow--header data width)
             (workbench-flow--footer data width height)))))
    (append view (list :mini mini) result)))

(provide 'workbench-chiasmus-flow-canvas)
;;; chiasmus-flow-canvas.el ends here
