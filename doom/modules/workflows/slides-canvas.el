;;; workflows/slides-canvas.el --- 16:9 presentation layouts -*- lexical-binding: t; -*-

;; Measure in backing pixels on a 1280 by 720 design grid. Dense slides
;; and unsupported glyphs go to the native reader instead of disappearing.
(unless (featurep 'workbench-canvas-type) (load! "../tools/canvas-type"))
(unless (featurep 'workbench-slides-art) (load! "slides-art"))
(unless (featurep 'workbench-slides-charts) (load! "slides-charts"))
(declare-function workbench-slides--art "slides-art")
(declare-function workbench-canvas-outline-face "../tools/canvas-type")
(declare-function workbench-canvas-path "../tools/canvas-path")
(declare-function workbench-canvas-disc "../tools/canvas-path")
(declare-function workbench-canvas-surface-vec "../tools/canvas-draw" (surface) t)
(declare-function workbench-canvas-surface-width "../tools/canvas-draw" (surface) t)
(declare-function workbench-canvas-wrap "../tools/canvas-draw")
(declare-function workbench-canvas-make-brush "../tools/canvas-ui" (&rest args) t)
(declare-function workbench-canvas-brush-surface "../tools/canvas-ui" (brush) t)
(declare-function workbench-canvas-brush-scale "../tools/canvas-ui" (brush) t)
(declare-function workbench-canvas-brush-fonts "../tools/canvas-ui" (brush) t)
(declare-function workbench-canvas-measure "../tools/canvas-ui")
(declare-function workbench-canvas-text-line "../tools/canvas-ui")
(declare-function workbench-canvas-label-at "../tools/canvas-ui")
(declare-function workbench-canvas-box "../tools/canvas-ui")
(declare-function workbench-slides--table "slides-charts")
(declare-function workbench-slides--bars "slides-charts")
(declare-function workbench-slides--figures "slides-charts")
(declare-function workbench-slides--chart "slides-charts")
(declare-function workbench-slides--compare "slides-charts")
(declare-function workbench-slides--totals "slides-charts")
(declare-function workbench-slides--trend "slides-charts")
(declare-function workbench-slides--timeline "slides-charts")
(defconst workbench-slides--ink
  '(:bg #xff0b1729 :fg #xfffff6e6 :muted #xffb5c9de :line #xff2b405b
    :accent #xffff845c :blue #xff69d7cd))

(defun workbench-slides--pairs (body pattern)
  "Return both captured fields per line only if all of BODY matches PATTERN."
  (let (rows)
    (when (cl-every
           (lambda (line)
             (when (string-match pattern line)
               (push (cons (match-string 1 line) (match-string 2 line)) rows)))
           (split-string body "\n"))
      (nreverse rows))))

(defun workbench-slides--lines (brush style text width)
  "Wrap TEXT in STYLE at WIDTH or request native text for a missing glyph."
  (let* ((face (nth style (workbench-canvas-brush-fonts brush)))
         (font (car face))
         (glyphs (plist-get font :glyphs))
         (width (floor (* width (workbench-canvas-brush-scale brush)))))
    (unless (cl-every (lambda (ch) (or (memq ch '(?\t ?\n)) (gethash ch glyphs))) text)
      (throw 'text nil))
    ;; Move a whole word to the following line or try smaller type. A
    ;; word broken at an arbitrary letter is particularly hard to read.
    (when (seq-some (lambda (word) (> (workbench-canvas-measure face word) width))
                    (split-string text "[ \t\n]+" t))
      (throw 'text nil))
    (workbench-canvas-wrap font text width (1+ (length text)) (cdr face))))

(defun workbench-slides--balance (brush style text width)
  "Tighten a short paragraph until lines have similar visual weight."
  (let* ((lines (workbench-slides--lines brush style text width))
         (count (length lines)))
    (when (<= 2 count 5)
      (cl-loop for percent downfrom 96 to 64 by 4
               for candidate = (catch 'text
                                 (workbench-slides--lines brush style text (* width percent 0.01)))
               while (= (length candidate) count)
               do (setq lines candidate)))
    lines))

(defun workbench-slides--label (brush style text x y width colour &optional align)
  (let ((lines (workbench-slides--lines brush style text width)))
    (when (cdr lines) (throw 'text nil))
    (workbench-canvas-label-at brush style (car lines) x y width colour align)))

(defun workbench-slides--statement (brush title body compact motif dawn)
  "Set a statement opposite the selected illustration, or full width with none."
  (let* ((width (if (equal motif "none") 1100 590))
         (head (workbench-slides--balance brush 3 title width))
         (lines (workbench-slides--balance brush 1 body width))
         (heading (if compact 94 106))
         (leading (if compact 46 55))
         (height (+ (* heading (length head)) (* leading (length lines))))
         (y (- 350 (/ height 2))))
    (when (> height 475) (throw 'text nil))
    (workbench-slides--art brush motif dawn)
    (dolist (line head)
      (workbench-canvas-label-at brush 3 line 76 (+ y 44) width :fg)
      (setq y (+ y heading)))
    (dolist (line lines)
      (workbench-canvas-label-at brush 1 line 80 (+ y 47) width :muted)
      (setq y (+ y leading)))))

(defun workbench-slides--focus-lines (spec count)
  "Resolve a static line selection like 1,3-4 within COUNT lines."
  (let (rows)
    (when spec
      (dolist (part (split-string spec "," nil "[ \t]+"))
        (unless (string-match (rx bos (group digit) (? "-" (group digit)) eos) part)
          (throw 'text nil))
        (let* ((a (string-to-number (match-string 1 part)))
               (b (if (match-string 2 part) (string-to-number (match-string 2 part)) a)))
          (unless (<= 1 a b count) (throw 'text nil))
          (setq rows (nconc rows (number-sequence a b))))))
    rows))

(defun workbench-slides--code (brush code focus)
  "Display CODE verbatim in a fixed-width face.  Never wrap source lines."
  (let* ((lines (cdr code))
         (unit (workbench-canvas-brush-scale brush))
         (face (workbench-canvas-outline-face (* 36 unit) 'mono))
         (glyphs (plist-get (car face) :glyphs))
         (width (round (* unit 982))))
    (when (or (> (length lines) 6)
              (seq-some (lambda (line)
                          (or (> (workbench-canvas-measure face line) width)
                              (not (cl-every (lambda (ch) (gethash ch glyphs)) line))))
                        lines))
      (throw 'text nil))
    (let ((active (workbench-slides--focus-lines focus (length lines))))
      (workbench-slides--label brush 0 (upcase (car code)) 80 242 1120 :blue)
      (workbench-canvas-box brush 80 274 1120 2 :line)
      (cl-loop for line in lines for i from 1
               for y = (+ 456 (* 56 (- i (/ (1+ (length lines)) 2.0))))
               for selected = (memq i active)
               for quiet = (and active (not selected))
               do (when selected
                    (workbench-canvas-box brush 80 (- y 28) 1120 56 #xff163348)
                    (workbench-canvas-box brush 80 (- y 28) 5 56 :blue))
               (workbench-canvas-label-at brush 0 (format "%02d" i) 105 y 64
                                          (if quiet :muted :accent))
               (workbench-canvas-text-line (workbench-canvas-brush-surface brush) face line
                                           (round (* 178 unit)) (round (* y unit)) width
                                           (plist-get workbench-slides--ink (if quiet :muted :fg)))))))

(defun workbench-slides--points (brush body compact choices)
  "Arrange whole paragraphs with even gaps, reserving space for the footer."
  (let* ((bullets (string-match-p (rx bos (any "-+") blank) body))
         (blocks (cond (choices (mapcar #'cdr choices))
                       (bullets (split-string body (rx bol (any "-+") blank) t))
                       (t (split-string body "\n\n+" t))))
         (x (if bullets 160 80))
         (width (- 1200 x))
         (groups (mapcar (lambda (block) (workbench-slides--lines brush 1 block width)) blocks))
         (leading (if compact 44 54))
         (ink (* leading (cl-loop for lines in groups sum (length lines))))
         (gaps (max 0 (1- (length groups))))
         (gap (min (if bullets 58 32) (/ (- 396 ink) (max 1 gaps))))
         (y (+ (- 420 (/ (+ ink (* gaps gap)) 2)) (/ leading 2))))
    (when (or (> ink 396) (and (> gaps 0) (< gap 18)) (memq nil groups))
      (throw 'text nil))
    (cl-loop for lines in groups for i from 1
             do (when bullets
                  (workbench-canvas-label-at brush 0 (format (if choices "[%d]" "%02d") i)
                                             80 y 64 :accent))
             (dolist (line lines)
               (workbench-canvas-label-at brush 1 line x y width :fg)
               (setq y (+ y leading)))
             (when (and bullets (<= i gaps))
               (workbench-canvas-box brush 80 (+ y (/ (- gap leading) 2)) 1120 2 :line))
             (setq y (+ y gap)))))

(defun workbench-slides--heading (brush title compact)
  "Allow a second balanced line in the compact layout."
  (let ((lines (workbench-slides--balance brush 2 title 1124)))
    (when (> (length lines) (if compact 2 1)) (throw 'text nil))
    (cl-loop for line in lines for y from (if (cdr lines) 120 156) by 58
             do (workbench-canvas-label-at brush 2 line 78 y 1124 :fg))))

(defun workbench-slides--column (brush x title body compact ink)
  "Set a headed column with short paragraphs or spaced bullet points."
  (let* ((items (string-match-p (rx bos (any "-+") blank) body))
         (blocks (split-string body (if items (rx bol (any "-+") blank) "\n\n+") t))
         (leading (if compact 42 52))
         (y 286))
    (workbench-slides--label brush 2 title x 164 520 :fg)
    (workbench-canvas-box brush x 224 518 3 :line)
    (workbench-canvas-box brush x 224 88 3 ink)
    (dolist (block blocks)
      (when items (workbench-canvas-disc brush (+ x 8) y 6 ink))
      (dolist (line (workbench-slides--lines brush 1 block (if items 484 518)))
        (when (> y 594) (throw 'text nil))
        (workbench-canvas-label-at brush 1 line (if items (+ x 33) x) y (if items 484 518) :fg)
        (setq y (+ y leading)))
      (setq y (+ y (if items 36 18))))))

(defun workbench-slides--columns (brush title body compact)
  "Split two columns at the Slidev right slot. Retain both headings."
  (let* ((parts (split-string body (rx bol "::right::" (* blank) eol) nil "[ \t\n]+"))
         (right (cadr parts)))
    (unless (and (= 2 (length parts))
                 (string-match (rx bos (? (seq (+ "#") (+ blank))) (group (+ nonl)) "\n") right))
      (throw 'text nil))
    (let ((heading (match-string 1 right)) (content (string-trim (substring right (match-end 0)))))
      (workbench-slides--column brush 80 title (car parts) compact :accent)
      (workbench-slides--column brush 682 heading content compact :blue))))

(defun workbench-slides--centre (brush title body compact)
  "Set a centred statement with an optional supporting paragraph."
  (let* ((head (workbench-slides--balance brush 3 title 1110))
         (lines (workbench-slides--balance brush 1 body 956))
         (heading (if compact 94 106))
         (leading (if compact 46 55))
         (height (+ (* heading (length head)) (* leading (length lines))))
         (y (- 338 (/ height 2))))
    (when (> height 445) (throw 'text nil))
    (dolist (line head)
      (workbench-canvas-label-at brush 3 line 80 (+ y 44) 1120 :fg 'centre)
      (setq y (+ y heading)))
    (workbench-canvas-box brush 585 (+ y 20) 110 6 :accent)
    (dolist (line lines)
      (workbench-canvas-label-at brush 1 line 160 (+ y 94) 960 :muted 'centre)
      (setq y (+ y leading)))))

(defun workbench-slides--reading (brush title body compact)
  "Typeset extracted text literally, preserving each paragraph and its order."
  (when (> (+ (length title) (length body)) 1400) (throw 'text nil))
  (workbench-slides--heading brush title compact)
  (let* ((lines (cl-loop for paragraph in (split-string body "\n" t)
                         append (workbench-slides--lines brush 1 paragraph 1084)))
         (leading (if compact 42 54))
         (height (* leading (length lines))))
    (when (> height 420) (throw 'text nil))
    (when lines
      (workbench-canvas-box brush 80 223 4 height :blue 2)
      (cl-loop for line in lines for y from (+ 223 (/ leading 2)) by leading
               do (workbench-canvas-label-at brush 1 line 110 y 1084 :fg)))))

(defun workbench-slides--paint-page (surface deck index compact)
  (catch 'text
    (let* ((pages (plist-get deck :slides))
           (slide (aref pages index))
           (title (plist-get slide :title))
           (body (or (plist-get slide :display-body) (plist-get slide :body)))
           (layout (plist-get slide :layout))
           (code (plist-get slide :code))
           (unit (/ (workbench-canvas-surface-width surface) 1280.0))
           (brush (workbench-canvas-make-brush
                   :surface surface :colours workbench-slides--ink :scale unit
                   :fonts (list (workbench-canvas-outline-face (* unit (if compact 20 22)) 'bold)
                                (workbench-canvas-outline-face (* unit (if compact 30 39)))
                                (workbench-canvas-outline-face (* unit (if compact 54 64)) 'bold)
                                (workbench-canvas-outline-face (* unit (if compact 74 90)) 'bold)
                                (workbench-canvas-outline-face (* unit (if compact 28 37)) 'bold))))
           (office (plist-get deck :powerpoint))
           (table (unless office (workbench-slides--table body)))
           (header (car table))
           (rows (if (= 2 (length header))
                     (mapcar (lambda (row) (cons (car row) (cadr row))) (cdr table))
                   (unless office (workbench-slides--bars body))))
           (comparison (and (= 3 (length header)) table))
           (figures (unless office (workbench-slides--figures body))))
      ;; Wrapping as prose would destroy indentation and column boundaries.
      (when (or (plist-get slide :plain)
                (and (not office) (not rows) (not comparison) (not code)
                     (string-match-p (rx bol (* blank)
                                         (or "|" (seq "#+begin_" (or "src" "example") word-end)))
                                     body)))
        (throw 'text nil))
      (fillarray (workbench-canvas-surface-vec surface) (plist-get workbench-slides--ink :bg))
      (cond
       (office (workbench-slides--reading brush title body compact))
       ((equal layout "two-cols")
        (if code (throw 'text nil) (workbench-slides--columns brush title body compact)))
       ((and (not rows) (not comparison) (not code)
             (not (string-match-p (rx bol (any "-+") blank) body))
             (or (member layout '("cover" "intro" "section" "center" "statement" "end"))
                 (and (not layout)
                      (or (zerop index) (string-empty-p body) (= (1+ index) (length pages))))))
        (if (member layout '("section" "center" "statement" "end"))
            (workbench-slides--centre brush title body compact)
          (let ((draw (lambda ()
                        (workbench-slides--statement
                         brush title body compact (or (plist-get slide :art) (plist-get deck :art))
                         (and (> index 0) (= (1+ index) (length pages))))
                        t)))
            (if (not compact) (funcall draw)
              ;; Give the words the whole stage before falling back to text.
              (unless (catch 'text (funcall draw))
                (workbench-slides--centre brush title body compact))))))
       (t
        (workbench-slides--heading brush title compact)
        (cond ((equal layout "timeline") (workbench-slides--timeline brush body))
              ((equal layout "trend") (workbench-slides--trend brush rows header))
              (rows (workbench-slides--chart brush rows header))
              (comparison (workbench-slides--compare brush comparison))
              (code (workbench-slides--code brush code (plist-get slide :focus)))
              (figures (workbench-slides--totals brush figures))
              (t (workbench-slides--points brush body compact (plist-get slide :choices))))))
      (workbench-canvas-path brush :accent
        [[80 73] [92 50] [101 50] [89 73]]
        [[95 73] [107 50] [116 50] [104 73]])
      (let ((label (workbench-slides--balance
                    brush 0 (if office "POWERPOINT   /   TEXT PREVIEW" (upcase (plist-get deck :title))) 600)))
        (when (> (length label) 2) (throw 'text nil))
        (cl-loop for line in label for y from (if (cdr label) 41 61) by 26
                 do (workbench-canvas-label-at brush 0 line 129 y 600 :muted)))
      (workbench-canvas-box brush 80 665 1000 3 :line)
      (workbench-canvas-box brush 80 665 (/ (* 1000 (1+ index)) (length pages)) 3 :accent)
      (workbench-canvas-label-at brush 0 (format "%02d  /  %02d" (1+ index) (length pages))
                                 1085 664 115 :fg 'right)
      t)))

(defun workbench-slides--paint (surface deck index)
  "Try large type, then the original layout, then request native text."
  (or (workbench-slides--paint-page surface deck index nil)
      (workbench-slides--paint-page surface deck index t)))

(provide 'workbench-slides-canvas)
;;; slides-canvas.el ends here
