;;; chiasmus-text.el --- Keyboard-first code map for terminal frames -*- lexical-binding: t; -*-

(require 'workbench-chiasmus-viewport
         (expand-file-name "chiasmus-viewport" (file-name-directory (macroexp-file-name))))
(require 'workbench-chiasmus-flow
         (expand-file-name "chiasmus-flow" (file-name-directory (macroexp-file-name))))

;; Paint just the visible cells. Wide characters occupy several columns, but
;; are inserted once, and labels carry the original node for text selection.
(defun workbench-graph-text--put (grid x y label face &optional item)
  (when (and (<= 0 y) (< y (length grid)))
    (let* ((row (aref grid y)) (start (max 0 x)) (end (min (+ x (string-width label)) (length row))))
      (when (< start end)
        (aset row start (propertize (truncate-string-to-width label (- end x) (- start x) ?\s)
                                    'face face 'workbench-graph-item item))
        (cl-loop for i from (1+ start) below end do (aset row i ""))))))

(defun workbench-graph-text--mark (kind)
  (pcase kind ('observed "==") ('possible "..") ('static "--") (_ "")))

(defun workbench-graph-text--evidence (kind)
  (format "%s %-8s" (workbench-graph-text--mark kind) (capitalize (symbol-name kind))))

(defun workbench-graph-text--step (page item narrow)
  "Identify direction and evidence even in a monochrome terminal."
  (pcase (plist-get page :level)
    ('function
     (let ((in (workbench-graph-step-kind page item :left))
           (out (workbench-graph-step-kind page item :right)))
       (cond
        ((and in out)
         (if narrow (format "In %s Out %s " (workbench-graph-text--mark in) (workbench-graph-text--mark out))
           (format "In %s Out %s  " (workbench-graph-text--evidence in) (workbench-graph-text--evidence out))))
        ((or in out)
         (concat (if narrow (if in "<- " "-> ") (if in "Used by  " "Uses     "))
                 (workbench-graph-text--evidence (or in out)) "  "))
        (t (if narrow "Focus           " "Focus                 ")))))
    ('impact (concat (workbench-graph-text--evidence (workbench-graph-step-kind page item)) "  "))
    (_ "")))

(defun workbench-graph-text--line (grid x y u v face kind)
  "Draw a clipped orthogonal segment in GRID. KIND survives monochrome."
  (let* ((w (length (aref grid 0))) (h (length grid))
         (mark (propertize (pcase kind
                             ('observed (if (= y v) "=" "#"))
                             ('possible (if (= y v) "." ":"))
                             (_ (if (= y v) "-" "|")))
                           'face face)))
    (cl-loop for j from (max 0 (min y v)) to (min (1- h) (max y v))
             for row = (aref grid j) do
             (cl-loop for i from (max 0 (min x u)) to (min (1- w) (max x u))
                      for old = (aref row i)
                      do (aset row i (cond ((member old '(">" "<")) old)
                                           ((and old (member old (if (= y v) '("|" ":" "#") '("-" "." "="))))
                                            (propertize "+" 'face face))
                                           ((or (member old '("=" "#"))
                                                (and (eq kind 'static) (member old '("." ":")))) old)
                                           (t mark)))))))

(defun workbench-graph-text--draw (page width rows)
  "Render shared PAGE coordinates in the character grid allocated to its map."
  (pcase-let* ((layout (plist-get page :layout))
               (boxes (workbench-graph-layout-boxes layout))
               (target (plist-get page :target)) (link (plist-get page :relation))
               (`[,cx ,cy ,z] (plist-get page :camera))
               (pitch (/ (nth 3 (plist-get page :area)) rows))
               (grid (make-vector rows nil)))
    (dotimes (i rows) (aset grid i (make-vector width nil)))
    (cl-labels
        ((col (x) (floor (+ (/ width 2.0) (* (- x cx) (/ z 10)))))
         (row (y) (floor (+ (/ rows 2.0) (* (- y cy) (/ z pitch)))))
         (middle (box) (row (+ (cadr box) (/ (nth 3 box) 2.0))))
         (edge (a b side kind)
           (let* ((points (workbench-graph-route a b kind))
                  (face (cond ((eq kind 'observed) '(bold font-lock-keyword-face))
                              ((null side) 'shadow) ((eq side :left) 'font-lock-constant-face)
                              (t 'success)))
                  (x (col (caar points))) (y (middle a)))
             ;; Snap the two horizontal ports to the single-row labels.
             (cl-loop for p in (cdr points) for n downfrom (1- (length points))
                      for u = (col (car p))
                      for v = (cond ((= n (1- (length points))) y)
                                    ((<= n 2) (middle b)) (t (row (cdr p)))) do
                      (workbench-graph-text--line grid x y u v face kind)
                      (when (= n 1)
                        (workbench-graph-text--put grid (if (< x u) (1- u) u) v
                                                   (if (< x u) ">" "<") face))
                      (setq x u y v))))
         (node (item box)
           (let* ((x (col (car box))) (y (middle box))
                  (roles (workbench-graph-layout-roles layout))
                  (chain (plist-get page :chain))
                  (size (- (col (+ (car box) (nth 2 box))) x))
                  (on (eq item target))
                  (side (workbench-graph-peer-side page item))
                  (face (cond (on '(bold highlight)) ((eq side :left) 'font-lock-constant-face)
                              (side 'success)
                              ((and chain (not (workbench-graph-on-chain-p chain item))) 'shadow)
                              (t 'default))))
             (when (and (<= 0 y) (< y rows) (< x width) (> (+ x (max 1 size)) 0))
               (workbench-graph-text--put
                grid x y
                (if (< size 5) (if on "*" "o")
                  ;; Several parallel lanes can round to one cell. Keep the
                  ;; kinds on the neighbour itself, even with colours off.
                  (let* ((groups (and side (not link) (>= size 16)
                                      (workbench-graph-peer-groups page side item)))
                         (badge (if (cdr groups)
                                    (concat " " (mapconcat (lambda (g) (workbench-graph-text--mark (car g)))
                                                          groups "")) ""))
                         (prefix (if (and roles (not (plist-get page :data)) (>= size 15))
                                     (pcase (gethash item roles)
                                       ('start "Start ") ('end "End ") ('loop "Loop ") (_ "")) ""))
                         (room (- size 2 (length badge) (length prefix)))
                         (name (concat prefix (if roles (workbench-flow-name item room #'string-width)
                                                (workbench-graph-node-name item room)) badge))
                         (padding (- size 2 (string-width name))))
                    (format (if on "{%s%s%s}" "[%s%s%s]")
                            (make-string (/ padding 2) ?\s) name
                            (make-string (ceiling padding 2) ?\s)))) face item)))))
      (workbench-graph-each-edge page #'edge)
      (when (>= (* z 78) 22)
        (pcase-dolist (`(,folder ,x ,y ,w ,_) (workbench-graph-layout-groups layout))
          (workbench-graph-text--put
           grid (col x) (row (+ 25 y))
           (truncate-string-to-width (plist-get folder :file) (floor (* w z) 10) nil nil "~")
           'bold folder)))
      (maphash #'node boxes)
      (node target (gethash target boxes)))
    (seq-doseq (row grid)
      (insert (mapconcat (lambda (cell) (or cell " ")) row "") "\n"))))

(defun workbench-graph-text--peers (page side)
  (let ((peers (plist-get page side)))
    (format "%-7s %3d   %s" (if (eq side :left) "Used by" "Uses") (length peers)
            (if peers
                (mapconcat (lambda (pair)
                             (format "%s %s"
                                     (mapconcat (lambda (group)
                                                  (format "%s%d" (workbench-graph-text--mark (car group))
                                                          (length (cdr group))))
                                                (workbench-graph-peer-groups page side (car pair)) " ")
                                     (plist-get (car pair) :file)))
                           (seq-take peers 6) "   ")
              "None in this view"))))

(defun workbench-graph-text--legend (graph width &optional page)
  (let* ((totals (if page (plist-get page :local-totals) (workbench-graph-totals graph)))
         (label (workbench-graph-filter-label graph))
         (full (format "-- Static %d   .. Possible %d   == Observed %d   e Filter %s"
                       (alist-get 'static totals 0) (alist-get 'possible totals 0)
                       (alist-get 'observed totals 0) label)))
    (cond ((plist-get page :data)
           (format "-- Static %d  .. Possible %d  e %s%s"
                   (alist-get 'static totals 0) (alist-get 'possible totals 0) label
                   (if (> width 60) "   A -> B means A feeds B" "")))
          ((<= (length full) width) full)
          ((>= width 47) (concat "-- Static  .. Possible  == Observed  e " label))
          (t (concat "--Static ..Possible ==Observed e " label)))))

(defun workbench-graph-text--keys (page width)
  "Keep whole shortcuts on the screen in small terminals."
  (let ((link (plist-get page :relation)) (narrow (< width 62)))
    (dolist (row (list
                  (if link '("j/k Link" "RET Follow" "p Code" "Tab Back" "h/l Pair")
                    (list "hjkl Move" "RET Enter" "BS Back" "Tab Links"
                          (unless narrow "i Impact") (unless narrow "/ Find")))
                  '("HJKL Pan" "+/- Zoom" "0 Fit" "d File flow" "c Centre" "f Pick" "m Map" ". Cursor")
                  (list "? Keys" "q Hide" "o Observe" (when (or narrow link) "/ Find") (when (or narrow link) "i Impact")
                        "r Refresh" (plist-get page :scope-action) (when (plist-get page :can-switch) "v View")
                        "D Data flow")))
      (let ((used 0))
        (dolist (hint row)
          (when (and hint (<= (+ used (string-width hint)) width))
            (unless (zerop used) (insert "  "))
            (let ((split (if (string-prefix-p "[ ]" hint) 3 (string-search " " hint))))
              (insert (propertize (substring hint 0 split) 'face 'help-key-binding)
                      (substring hint split)))
            (cl-incf used (+ 2 (string-width hint)))))
        (insert "\n")))))

(defun workbench-graph-text-map (page window)
  "Insert the map, selection and keyboard controls. Return its viewport."
  (let* ((w (max 1 (1- (window-body-width window))))
         (h (max 1 (- (window-body-height window) 11)))
         (view (workbench-graph-viewport page (list 0 0 (* 10 w) (* 22 h))))
         (graph (plist-get page :graph)) (target (plist-get page :target))
         (link (plist-get page :relation)) (pair (plist-get page :example))
         (links (workbench-graph-relations page)) (status (plist-get page :status)))
    (cl-labels
        ((line (text face)
           (insert (propertize (truncate-string-to-width text w nil nil "~") 'face face) "\n")))
      (line (format "Chiasmus   %s %d/%d   %d%%   %s"
                    (if (eq (plist-get page :level) 'repo) "Folders" "Files")
                    (1+ (plist-get page :index)) (length (plist-get page :items))
                    (round (* 100 (aref (plist-get view :camera) 2))) (plist-get page :project)) 'bold)
      (line (format "%s  %d skipped  %d ambiguous%s"
                    (or status (format "%d saved files" (length (workbench-graph-files graph))))
                    (workbench-graph-skipped graph) (workbench-graph-ambiguous graph)
                    (if (< w 63) "" (concat "  " (workbench-graph-language-label graph))))
            (if status 'warning 'shadow))
      (workbench-graph-text--draw (append view page) w h)
      (let* ((path (plist-get target :file))
             (label (if (> (+ (string-width path) 12) w)
                        (concat "{...}" (truncate-string-to-width
                                          path (string-width path) (max 0 (- (+ (string-width path) 5) w))))
                      (concat "{Selected} " path))))
        (line (format "%s   %s" label (workbench-graph-summary graph target)) 'bold))
      (if link
          (progn
            (line (format "%d/%d %s  %s  %d/%d [ ]  %s" (1+ (cl-position link links :test #'equal))
                          (length links) (if (eq (car link) :left) "Used by" "Uses")
                          (workbench-graph-fact-label (plist-get page :fact))
                          (1+ (plist-get page :fact-index)) (nth 2 link) (plist-get (cadr link) :file))
                  'font-lock-constant-face)
            (line (format "From  %s   %s" (workbench-graph-at (car pair) (>= w 70))
                          (plist-get (car pair) :name)) 'default)
            (line (format "To    %s   %s" (workbench-graph-at (cdr pair) (>= w 70))
                          (plist-get (cdr pair) :name)) 'default))
        (line (workbench-graph-text--peers page :left) 'font-lock-constant-face)
        (line (workbench-graph-text--peers page :right) 'success)
        (line (or (plist-get page :observe-hint)
                  (format "A -> B means A uses B    a %s"
                          (if (plist-get view :all) "focus links" "show all links"))) 'shadow))
      (line (workbench-graph-text--legend graph w) 'bold)
      (workbench-graph-text--keys page w))
    view))

(defun workbench-graph-text--code (page limit line action)
  "Write up to LIMIT numbered lines using LINE, with ACTION on click."
  (if-let* ((lines (plist-get page :lines)))
      (let ((start (plist-get (or (plist-get page :preview) (plist-get page :choice)) :line)))
        (cl-loop for s in (seq-take lines limit) for i from (or (plist-get page :first) start)
                 do (funcall line (format "%5d  %s" i s)
                             (if (= i start) 'font-lock-function-name-face 'default) action)))
    (funcall line "Source unavailable or changed. Refresh with r" 'warning)))

(defun workbench-graph-text--local-peers (page side width)
  "Fit names, evidence and line numbers within this direction's WIDTH."
  (let* ((links (plist-get page side)) (left (length links)) (total left)
         (label (if (eq side :left) "From" "To")))
    (while links
      (let* ((item (caar links)) (line (format " L%d" (plist-get item :line)))
             (mark (workbench-graph-text--mark (workbench-graph-step-kind page item side)))
             (more (if (> left 1) (format " +%d" (1- left)) ""))
             (room (- width (string-width label) 4 (length line) (length more))))
        (if (and (< room (string-width (plist-get item :name))) (< left total))
            (setq links nil)
          (setq label (concat label " " mark " " (workbench-flow-name item (max 1 room) #'string-width) line))
          (cl-decf left)
          (pop links))))
    (if (zerop left) label (format "%s +%d" label left))))

(defun workbench-graph-text-definitions (page window)
  "Show local starts, steps and ends on the same plane as Canvas."
  (let* ((w (max 1 (1- (window-body-width window)))) (height (window-body-height window))
         (graph (plist-get page :graph)) (target (plist-get page :target))
         (link (plist-get page :relation)) (status (plist-get page :status))
         (wide (>= w 76)) (outside (plist-get page :outside)) (data (plist-get page :data))
         (room (max 1 (- height 9 (if status 1 0) (if wide 1 0))))
         (rows (max 1 (- room (min 6 (/ room 3)))))
         ;; Each function occupies just one text row. Keep the columns legible
         ;; by tightening vertical spacing first in a short terminal.
         (pitch (max 22 (min 44 (/ 264 rows))))
         (view (workbench-graph-viewport page (list 0 0 (* 10 w) (* pitch rows)) .5))
         (layout (plist-get view :layout))
         (summary (if (workbench-graph-filter graph)
                      (concat "e " (workbench-graph-filter-label graph) "   o Observe")
                    (workbench-graph-layout-summary layout)))
         (role (gethash target (workbench-graph-layout-roles layout))))
    (cl-labels ((line (s face &optional action)
                  (insert (propertize (truncate-string-to-width s w nil nil "…")
                                      'face face 'workbench-graph-item action) "\n")))
      (line (format "%s  %s  %s  %d%%" (if data "Data flow" "File flow")
                    (or data (workbench-graph-node-name (cadr (plist-get page :focus))
                                                       (max 6 (- w 19 (string-width summary)))))
                    (if data (format "%d downstream" (plist-get page :downstream)) summary)
                    (round (* 100 (aref (plist-get view :camera) 2)))) 'bold)
      (line (cond (link (if data "j/k link  RET follow  Tab back  p code  q hide"
                          "j/k link  RET follow  Tab back  p pair  q hide"))
                  (data (format "hjkl move  RET %s  i %s  BS back  p code  D calls  q hide"
                                (if (plist-get target :owner) "code" "column")
                                (if (plist-get page :impact-map) "back" "impact")))
                  (wide "hjkl move  RET in  x flow  d list  p code  Tab links  BS back  q hide")
                  (t "hjkl RET in x flow d list p code Tab q hide")) 'help-key-binding)
      (line (workbench-graph-text--legend graph w page) 'shadow)
      (line (if wide
                (concat "? keys  +/- zoom  0 fit  ^ start  $ end  f find  " (if (plist-get view :all) "a focus" "a all")
                        "  HJKL pan  c centre" (when (> w 86) "  s source"))
              (concat "? keys +/- 0 fit ^ start $ end f find " (if (plist-get view :all) "a focus" "a all")))
            'help-key-binding)
      (when status (line status 'warning))
      (workbench-graph-text--draw (append view page) w rows)
      (line (format "› %s  %s  %s   %d in / %d out"
                    (or (plist-get target :data-kind) (workbench-graph-role-label role))
                    (plist-get target :name)
                    (if data (workbench-graph-at target) (format "L%d" (plist-get target :line)))
                    (length (plist-get page :left)) (length (plist-get page :right)))
            'font-lock-function-name-face 'preview)
      (if link
          (line (format "%s %s L%d   %s" (if (eq (car link) :left) "From" "To")
                        (plist-get (cadr link) :name) (plist-get (cadr link) :line)
                        (workbench-graph-fact-label (plist-get page :fact))) 'bold 'open)
        (line (or (plist-get page :observe-hint)
                  (if (or (plist-get page :left) (plist-get page :right))
                      (let ((limit (if (and (plist-get page :left) (plist-get page :right)) (/ (- w 3) 2) w)))
                        (string-join (cl-loop for side in '(:left :right) when (plist-get page side)
                                              collect (workbench-graph-text--local-peers page side limit)) "   "))
                    (if (workbench-graph-filter graph)
                        (format "No %s links here. e changes filter" (workbench-graph-filter graph))
                      "No mapped links for this selection"))) 'default))
      (when wide
        (if data
            (line "Tab inspect link   m datasets   s source   r refresh" 'shadow 'inspect)
          (line (format "Other files   %d incoming   %d outgoing    x expand across files" (car outside) (cdr outside))
                'shadow 'flow)))
      (if data
          (line (plist-get page :data-summary) (if (> (plist-get page :partial) 0) 'warning 'shadow))
        (line (format "%d candidate tests   Repo  %d ambiguous   %d skipped%s"
                      (length (plist-get (plist-get page :impact) :tests)) (workbench-graph-ambiguous graph)
                      (workbench-graph-skipped graph)
                      (if (workbench-graph-filter graph) "   Roles use all links" "")) 'shadow))
      (when (> room rows)
        (workbench-graph-text--code page (- room rows) #'line 'preview)))
    view))

(defun workbench-graph-text--location (item width &optional prefix)
  "Fit ITEM's source in WIDTH. Give the filename and line priority over PREFIX."
  (let* ((short (workbench-graph-at item))
         (prefix (if (and prefix (<= (+ (string-width prefix) (min 18 (string-width short))) width))
                     prefix ""))
         (room (- width (string-width prefix)))
         (path (workbench-graph-fit-label (workbench-graph-at item t) room #'string-width)))
    (concat prefix (if (or (string-suffix-p short path) (> (string-width short) room)) path short))))

(defun workbench-graph-text--reader (page window)
  "Use the whole terminal for the definition, preserving the underlying list."
  (let* ((width (max 1 (- (window-body-width window) 3)))
         (item (plist-get page :preview))
         (fact (workbench-graph-step-fact page item (plist-get page :preview-side))))
    (cl-labels ((line (label face &optional action)
                  (insert "  " (propertize (truncate-string-to-width label width nil nil "…")
                                           'face face 'workbench-graph-item action) "\n")))
      (line (concat "Code   " (plist-get item :name)) 'bold)
      (line (workbench-graph-text--location item width) 'font-lock-function-name-face 'source)
      (line (string-join (delq nil (list (workbench-graph-code-label page)
                                         (and fact (workbench-graph-fact-label fact))
                                         (plist-get page :status))) "   ") 'shadow)
      (line (if (< width 69) "j/k scroll  h/l pan  BS back  s open  q hide"
              "j/k scroll   h/l pan   PgUp/PgDn   BS back   s source   q hide") 'help-key-binding)
      (workbench-graph-text--code page (length (plist-get page :lines)) #'line 'source))))

(defun workbench-graph-text-details (page window)
  "Show the expanded reader or the selected card and its context."
  (cond ((plist-get page :reading) (workbench-graph-text--reader page window))
        ((eq (plist-get page :level) 'flow) (workbench-graph-text--flow page window))
        (t (workbench-graph-text--index page window))))

(defun workbench-graph-text--flow-location (item width &optional full)
  "Fit a function and its source side by side, always reserving a gap."
  (let* ((gap (if (< width 32) 1 2))
         (path (workbench-graph-at item full))
         (name (plist-get item :name)))
    (when (and full (> (+ (string-width path) gap (string-width name)) width))
      (setq path (workbench-graph-at item)))
    (let* ((room (max 0 (- width gap)))
           (file-cols (min (string-width path) (max (/ room 2) (- room (string-width name)))))
           (name (workbench-flow-name item (- room file-cols) #'string-width)))
      (concat name (make-string (max gap (- width file-cols (string-width name))) ?\s)
              (workbench-graph-fit-label path file-cols #'string-width)))))

(defun workbench-graph-text--flow-row (page card width)
  "Fit one occurrence of CARD including its evidence and file into WIDTH."
  (let* ((item (plist-get card :item)) (depth (plist-get card :depth))
         (kind (workbench-graph-step-kind page item card)) (narrow (< width 65))
         (solo (plist-get page :solo))
         (flag (or (workbench-flow-badge page card 'compact) ""))
         (marker (if (eq card (plist-get page :column)) "›" " "))
         (side (cond ((< depth 0) "In") ((> depth 0) "Out") (t "")))
         (indent (cond (solo 0) (narrow (min 2 (abs depth))) (t (* 2 (min 8 (abs depth))))))
         (prefix (if narrow
                     (format "%s%s%-8s %2s " marker (if solo "" (format "%-3s " side))
                             (if kind (capitalize (symbol-name kind)) "Start") flag)
                   (format "%s %-3s %s %-4s " marker side
                           (if kind (workbench-graph-text--evidence kind) "   Start   ") flag))))
    (concat prefix (make-string indent ?\s)
            (workbench-graph-text--flow-location item (- width (string-width prefix) indent)))))

(defun workbench-graph-text--flow-path (route width)
  "Show a complete path or both named endpoints when space is tight."
  (let* ((names (mapcar (lambda (c) (plist-get (plist-get c :item) :name)) route))
         (path (string-join names " -> "))
         (w (max 1 (/ (- width 6) 2))))
    (if (<= (string-width path) width) path
      (concat (workbench-flow-name (plist-get (car route) :item) w #'string-width)
              (if (cddr route) " … -> " " -> ")
              (workbench-flow-name (plist-get (car (last route)) :item) w #'string-width)))))

(defun workbench-graph-text--flow (page window)
  "Keep the starting point, selected path and source visible even in a short TTY."
  (let* ((width (max 1 (- (window-body-width window) 3)))
         (height (window-body-height window))
         (narrow (< width 75)) (choice (plist-get page :choice))
         (action (symbol-name (workbench-flow-action page)))
         (root (plist-get (plist-get page :root) :item))
         (route (plist-get page :route)) (solo (plist-get page :solo))
         (filter (workbench-graph-filter-label (plist-get page :graph))))
    (cl-labels
        ((line (s face &optional action)
           (insert "  " (propertize (truncate-string-to-width s width nil nil "…")
                                    'face face 'workbench-graph-item action) "\n")))
      (line (concat "Start   " (workbench-graph-text--flow-location root (- width 8) t)) 'bold 'start)
      (line (format (if narrow "hjkl move  RET %s  ^ start  f path  x exit"
                      "hjkl move   RET %s   ^ start   f path   p code   s source   x cards")
                    action)
            'help-key-binding)
      (line (string-join
             (delq nil (list (format "e %s  %d/%d" filter (1+ (plist-get page :index))
                                     (length (plist-get page :items)))
                             (cond (solo "a branches") ((cdr route) "a path only"))
                             (if (plist-get page :outline) "c preview" "0 fit")
                             (if narrow "p code" "In upstream   Out downstream")))
             "  ") 'shadow)
      (when-let* ((status (or (plist-get page :status) (plist-get page :observe-hint))))
        (line status 'warning))
      (when (and (not solo) (> (length route) 1))
        (line (concat "Path   " (workbench-graph-text--flow-path route (- width 7)))
              'font-lock-function-name-face))
      (let* ((room (max 1 (- height (line-number-at-pos))))
             (rows (workbench-graph-rows page
                                         (if (plist-get page :outline) room
                                           (max 1 (- room (min 9 (max 3 (/ room 3)))))))))
        (dolist (card rows)
          (let ((selected (eq card (plist-get page :column))))
            (line (workbench-graph-text--flow-row page card width)
                  (cond (selected 'highlight) ((memq card route) 'bold)
                        ((plist-get card :cycle) 'warning) (t 'default))
                  (list :card (plist-get card :item) card))))
        (unless (plist-get page :outline)
          (line (workbench-graph-text--flow-location choice width t)
                'font-lock-function-name-face 'preview)
          (workbench-graph-text--code page (max 0 (- room (length rows) 1)) #'line 'preview))))))

(defun workbench-graph-text--index (page window)
  "Keep the selected definition, source and impact counts in WINDOW."
  (let* ((graph (plist-get page :graph)) (level (plist-get page :level))
         (target (plist-get page :target)) (choice (plist-get page :choice))
         (impact (plist-get page :impact))
         (groups (if (eq level 'impact)
                     (list (cons "Direct callers" (plist-get impact :direct)))
                   (list (cons "Incoming" (mapcar #'car (plist-get page :left)))
                         (cons "Outgoing" (mapcar #'car (plist-get page :right))))))
         (width (max 1 (- (window-body-width window) 3))) (narrow (< width 68)))
    (cl-labels
        ((line (label face &optional item)
           (insert "  " (propertize (truncate-string-to-width label width nil nil "…")
                                    'face face 'workbench-graph-item item) "\n"))
         (count-label (group) (format "%s  %d" (car group) (length (cdr group)))))
      (line (format "Chiasmus / %s   e %s   o Observe%s"
                    (pcase level ('impact (if narrow "Impact" "Change impact"))
                           ('file (if narrow "File" "Definitions")) (_ "Function"))
                    (workbench-graph-filter-label graph)
                    (if narrow "" (concat "   " (plist-get page :project)))) 'bold)
      (line (if (and choice (memq level '(function file)))
                (if narrow "hjkl move RET in BS back x flow p code q hide"
                  "hjkl move   RET enter   BS back   x flow   p code   s source   q hide")
              (if narrow "hjkl move  RET in  BS back  p code  q hide"
                "hjkl move   RET enter   BS back   p code   s source   q hide"))
            'help-key-binding)
      (line (concat "? keys   -- Static  .. Possible  == Observed"
                    (if (and (eq level 'file) choice) "   d file flow" "")
                    (cond (narrow "") ((< width 93) "   / find   r refresh")
                          (t "    / find   . cursor   r refresh   v view"))) 'shadow)
      (line (if narrow
                (format "%d files  %d skipped  %d ambiguous" (length (workbench-graph-files graph))
                        (workbench-graph-skipped graph) (workbench-graph-ambiguous graph))
              (format "%s   ·   %s" (workbench-graph-language-label graph) (plist-get page :summary)))
            'shadow)
      (when-let* ((status (plist-get page :status))) (line status 'warning))
      (when-let* ((hint (plist-get page :observe-hint))) (line hint 'font-lock-keyword-face))
      (when target
        (line (if (plist-get target :line)
                  (format "%s   %s" (plist-get target :name) (workbench-graph-at target t))
                (workbench-graph-at target t))
              'font-lock-function-name-face))
      (line (format "%s   %d / %d"
                    (pcase level ('file "Definitions") ('function "Connected functions")
                      ('impact (concat (plist-get page :section-title) "   Tab section")))
                    (if choice (1+ (plist-get page :index)) 0) (length (plist-get page :items))) 'bold)
      ;; Reserve the footer before filling the list. Drop duplicate neighbour
      ;; previews first. All results stay reachable with j/k and Tab.
      (let* ((room (- (window-body-height window) (line-number-at-pos) 1))
             (links-height (cl-loop for group in groups sum (1+ (min 3 (length (cdr group))))))
             ;; In a short terminal make room for the focus plus three
             ;; neighbours before allocating extra lines to the preview.
             (compact (or (eq level 'function) (< room (+ 9 links-height))))
             (body (- room (if compact 1 links-height)))
             (preferred (if (eq level 'function) 4 3))
             (reserved (min 13 (max 6 (/ body 2))))
             (row-limit (max 1 (min (- body 2) (max preferred (- body reserved)))))
             (rows (workbench-graph-rows page row-limit))
             (preview (max 0 (min 12 (- body (length rows) 1)))))
        (unless rows (line "No matching locations in this scope" 'shadow))
        (dolist (item rows)
          (let ((selected (eq item choice)) (kind (workbench-graph-step-kind page item)))
            (line (format "%s %s%s   %s" (if selected "›" " ")
                          (workbench-graph-text--step page item narrow) (plist-get item :name)
                          (workbench-graph-summary graph item))
                  (cond (selected 'highlight) ((eq kind 'observed) '(bold font-lock-keyword-face))
                        ((eq item target) 'bold) (t 'default)) item)))
        (when choice
          (let* ((fact (workbench-graph-step-fact page choice))
                 (prefix (cond ((plist-get page :excerpt) "Excerpt   ")
                               ((not fact) "Saved source   ")
                               ((eq level 'impact) "First hop   ")
                               ((not narrow) (concat (workbench-graph-fact-label fact) "   ")))))
            (line (workbench-graph-text--location choice width prefix)
                  'font-lock-function-name-face 'preview))
          (workbench-graph-text--code page preview #'line 'preview))
        (if compact
            (line (mapconcat #'count-label groups "    ") 'bold)
          (dolist (group groups)
            (line (count-label group) 'bold)
            (dolist (item (seq-take (cdr group) 3))
              (let ((kind (workbench-graph-step-kind page item
                                                    (unless (eq level 'impact)
                                                      (if (eq group (car groups)) :left :right)))))
                (line (format "  %s  %s   %s" (workbench-graph-text--evidence kind)
                              (plist-get item :name) (workbench-graph-at item)) 'default item))))))
      (line (format (if narrow "%d indirect  %d events  %d candidate tests"
                      "%d indirect callers   ·   %d events   ·   %d candidate tests")
                    (length (plist-get impact :indirect)) (length (plist-get impact :events))
                    (length (plist-get impact :tests))) 'shadow))))

(provide 'workbench-chiasmus-text)
;;; chiasmus-text.el ends here
