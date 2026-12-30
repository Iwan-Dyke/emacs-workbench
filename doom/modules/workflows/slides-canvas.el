;;; workflows/slides-canvas.el --- Presentation layouts -*- lexical-binding: t; -*-

;; Measure in backing pixels on a 1280-wide design grid. Dense slides
;; and unsupported glyphs go to the native reader instead of disappearing.
(require 'workbench-canvas-type
         (expand-file-name "../tools/canvas-type" (file-name-directory (macroexp-file-name))))
(require 'workbench-slides-typeset
         (expand-file-name "slides-typeset" (file-name-directory (macroexp-file-name))))
(require 'workbench-slides-art
         (expand-file-name "slides-art" (file-name-directory (macroexp-file-name))))
(require 'workbench-slides-charts
         (expand-file-name "slides-charts" (file-name-directory (macroexp-file-name))))
(require 'workbench-slides-preview
         (expand-file-name "slides-preview" (file-name-directory (macroexp-file-name))))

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
                    (workbench-canvas-box brush 80 (- y 28) 1120 56 :selection)
                    (workbench-canvas-box brush 80 (- y 28) 5 56 :blue))
               (workbench-canvas-label-at brush 0 (format "%02d" i) 105 y 64
                                          (if quiet :muted :accent))
               (workbench-canvas-text-line (workbench-canvas-brush-surface brush) face line
                                           (round (* 178 unit)) (round (* y unit)) width
                                           (plist-get (workbench-canvas-brush-colours brush)
                                                      (if quiet :muted :fg)))))))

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

(defun workbench-slides--mixed (brush blocks compact)
  "Lay out public prose and code BLOCKS in order. Never wrap a code line."
  (let* ((unit (workbench-canvas-brush-scale brush))
         (mono (workbench-canvas-outline-face (* unit (if compact 23 28)) 'mono))
         (glyphs (plist-get (car mono) :glyphs))
         (y 224))
    (pcase-dolist (`(,kind . ,text) blocks)
      (pcase kind
        ('gap (cl-incf y (if compact 9 16)))
        ('code
         (let ((height (if compact 33 39)))
           (unless (and (<= (workbench-canvas-measure mono text) (* unit 1056))
                        (cl-every (lambda (ch) (gethash ch glyphs)) text))
             (throw 'text nil))
           (workbench-canvas-box brush 80 y 1120 height :selection)
           (workbench-canvas-box brush 80 y 4 height :blue)
           (workbench-canvas-text-line
            (workbench-canvas-brush-surface brush) mono text
            (round (* unit 110)) (round (* unit (+ y (/ height 2)))) (round (* unit 1056))
            (plist-get (workbench-canvas-brush-colours brush) :fg))
           (cl-incf y height)))
        (_
         (let* ((style (pcase kind ('heading 4) ('label 0) (_ 1)))
                (x (if (memq kind '(item quote)) 116 80))
                (height (cond ((eq kind 'label) 32) (compact 40) (t 48)))
                (ink (pcase kind ((or 'label 'heading) :blue) ('quote :muted) (_ :fg))))
           (when (eq kind 'item)
             (workbench-canvas-disc brush 90 (+ y (/ height 2)) 5 :accent))
           (dolist (line (workbench-slides--lines brush style text (- 1200 x)))
             (workbench-canvas-label-at brush style line x (+ y (/ height 2)) (- 1200 x) ink)
             (cl-incf y height)
             (when (> y 646) (throw 'text nil))))))
      (when (> y 646) (throw 'text nil)))))

(defun workbench-slides--folio (brush deck index pages)
  "Add the Workbench deck title and progress indicator."
  (workbench-canvas-path brush :accent
    [[80 73] [92 50] [101 50] [89 73]]
    [[95 73] [107 50] [116 50] [104 73]])
  (let ((label (workbench-slides--balance
                brush 0 (upcase (plist-get deck :title)) 600)))
    (when (> (length label) 2) (throw 'text nil))
    (cl-loop for line in label for y from (if (cdr label) 41 61) by 26
             do (workbench-canvas-label-at brush 0 line 129 y 600 :muted)))
  (workbench-canvas-box brush 80 665 1000 3 :line)
  (workbench-canvas-box brush 80 665 (/ (* 1000 (1+ index)) (length pages)) 3 :accent)
  (workbench-canvas-label-at brush 0 (format "%02d  /  %02d" (1+ index) (length pages))
                             1085 664 115 :fg 'right))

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
                   :surface surface :colours (workbench-slides--palette slide) :scale unit
                   :fonts (list (workbench-canvas-outline-face (* unit (if compact 20 22)) 'bold)
                                (workbench-canvas-outline-face (* unit (if compact 30 39)))
                                (workbench-canvas-outline-face (* unit (if compact 54 64)) 'bold)
                                (workbench-canvas-outline-face (* unit (if compact 74 90)) 'bold)
                                (workbench-canvas-outline-face (* unit (if compact 28 37)) 'bold))))
           (office (plist-get deck :powerpoint))
           (cells (if office (workbench-slides--preview-cells slide) (workbench-slides--table body)))
           (table (and (not office) (workbench-slides--numeric-table-p cells) cells))
           (grid (and (not table)
                      (or office (and (plist-get slide :markdown) (member layout '(nil "default" "full"))))
                      cells))
           (header (car table))
           (rows (if (= 2 (length header))
                     (mapcar (lambda (row) (cons (car row) (cadr row))) (cdr table))
                   (unless office (workbench-slides--bars body))))
           (comparison (and (= 3 (length header)) table))
           (figures (unless office (or (plist-get slide :figures) (workbench-slides--figures body)))))
      ;; Wrapping as prose would destroy indentation and column boundaries.
      (when (and (not office) (not grid) (not rows) (not comparison) (not code) (not (plist-get slide :blocks))
                 (string-match-p (rx bol (* blank)
                                     (or "|" (seq "#+begin_" (or "src" "example") word-end)))
                                 body))
        (throw 'text nil))
      (fillarray (workbench-canvas-surface-vec surface) (plist-get (workbench-canvas-brush-colours brush) :bg))
      (cond
       (grid
        (workbench-slides--heading brush title compact)
        (workbench-slides--grid brush grid (or (not office) (equal (plist-get slide :table) "header"))))
       ((and office (plist-get slide :chart))
        (workbench-slides--heading brush title compact)
        (workbench-slides--stored-chart brush (plist-get slide :chart)))
       (office
        (when (string-search "\t" body) (throw 'text nil))
        (workbench-slides--office-reading brush slide compact))
       ((plist-get slide :blocks)
        (workbench-slides--heading brush title compact)
        (workbench-slides--mixed brush (plist-get slide :blocks) compact))
       ((equal layout "two-cols")
        (if code (throw 'text nil) (workbench-slides--columns brush title body compact)))
       ((and (not rows) (not comparison) (not code) (not figures)
             (not (string-match-p (rx bol (any "-+") blank) body))
             (or (member layout '("cover" "intro" "section" "center" "statement" "end" "fact" "quote"))
                 (and (not layout)
                      (or (zerop index) (string-empty-p body) (= (1+ index) (length pages))))
                 (and (equal layout "default") (zerop index)
                      (< (length body) 160) (not (string-search "\n" body)))))
        (if (member layout '("section" "center" "statement" "end" "fact" "quote"))
            (workbench-slides--centre brush title body compact)
          (let ((draw (lambda ()
                        (workbench-slides--statement
                         brush title body compact (or (plist-get slide :art) (plist-get deck :art) "none")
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
      (cond
       ((plist-get slide :caption)
        (workbench-slides--label brush 0 (plist-get slide :caption) 80 59 1120 :accent))
       ((not (or office (plist-get slide :markdown)))
        (workbench-slides--folio brush deck index pages)))
      t)))

(defun workbench-slides--paint (surface deck index)
  "Try large type, then the original layout, then request native text."
  (or (workbench-slides--draw-objects surface (aref (plist-get deck :slides) index))
      (workbench-slides--paint-page surface deck index nil)
      (workbench-slides--paint-page surface deck index t)))

(provide 'workbench-slides-canvas)
;;; slides-canvas.el ends here
