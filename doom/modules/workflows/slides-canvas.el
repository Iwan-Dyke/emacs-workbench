;;; workflows/slides-canvas.el --- 16:9 presentation layouts -*- lexical-binding: t; -*-

;; Measure in backing pixels on a 1280 by 720 design grid. Dense slides
;; and unsupported glyphs go to the native reader instead of disappearing.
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

(defun workbench-slides--bars (body)
  "Return label/value pairs for a simple nonnegative two-column Org table."
  (let ((rows (workbench-slides--pairs
               body (rx bol (* blank) "|" (* blank)
                        (group (not (any " \t|")) (*? (not (any "|"))))
                        (* blank) "|" (* blank)
                        (group (+ digit) (? "." (+ digit))) (* blank) "|" (* blank) eol))))
    (when (seq-some (lambda (row) (> (string-to-number (cdr row)) 0)) rows)
      rows)))

(defun workbench-slides--comparison (body)
  "Read a three-column table with a header rule and two numeric series."
  (when (and (string-prefix-p "|" body)
             (string-match-p (rx bol (* blank) "|-" (+ (any "-+")) "|" (* blank) eol) body))
    (require 'org-table)
    (let* ((table (org-table-to-lisp body))
           (rows (cddr table)))
      ;; The Org reader stops at the first non-table line.  Never lose a caption.
      (when (and (= (length table) (1+ (cl-count ?\n body)))
                 (eq (cadr table) 'hline)
                 (<= 1 (length rows) 5)
                 (cl-every (lambda (row)
                             (and (listp row) (= 3 (length row))
                                  (not (seq-some #'string-empty-p row))))
                           (cons (car table) rows))
                 (cl-every (lambda (row)
                             (cl-every (lambda (s)
                                         (string-match-p (rx bos (+ digit) (? "." (+ digit)) eos) s))
                                       (cdr row)))
                           rows))
        (cons (car table) rows)))))

(defun workbench-slides--figures (body)
  "Return the values and captions in a short numeric description list."
  (let ((rows (workbench-slides--pairs
               body (rx bol (any "-+") (+ blank)
                        (group (? (any "+-")) (+ digit) (? "." (+ digit)) (? "%"))
                        (+ blank) "::" (+ blank) (group (+ nonl)) eol))))
    (when (<= 2 (length rows) 3) rows)))

(defun workbench-slides--lines (brush style text width)
  "Wrap TEXT in STYLE at WIDTH or request native text for a missing glyph."
  (let* ((face (nth style (workbench-canvas-brush-fonts brush)))
         (font (car face))
         (glyphs (plist-get font :glyphs))
         (width (floor (* width (workbench-canvas-brush-scale brush)))))
    (unless (cl-every (lambda (ch) (or (memq ch '(?\t ?\n)) (gethash ch glyphs))) text)
      (throw 'text nil))
    (workbench-canvas-wrap font text width (1+ (length text)) (cdr face))))

(defun workbench-slides--label (brush style text x y width colour &optional align)
  (let ((lines (workbench-slides--lines brush style text width)))
    (when (cdr lines) (throw 'text nil))
    (workbench-canvas-label-at brush style (car lines) x y width colour align)))

(defun workbench-slides--orbit (brush)
  "Draw the cover motif using only clipped circles in design coordinates."
  (let ((surface (workbench-canvas-brush-surface brush))
        (unit (workbench-canvas-brush-scale brush))
        (bg (plist-get workbench-slides--ink :bg)))
    (dotimes (i 15)
      (let* ((r (round (* unit (- 295 (* 16 i)))))
             (x (- (round (* unit (+ 1040 (* 4 i)))) r))
             (y (- (round (* unit (- 360 (* 3 i)))) r))
             (ink (workbench-canvas-mix #xff255588 #xff70dbd2 (/ i 14.0))))
        (workbench-canvas-round-rect surface x y (* 2 r) (* 2 r) r bg
                                     ink (max 1 (round (* unit (+ 2 (* 0.6 i))))) bg)))
    (workbench-canvas-box brush 783 452 72 72 :accent 36)))

(defun workbench-slides--statement (brush title body compact)
  (let* ((head (workbench-slides--lines brush 3 title 640))
         (lines (workbench-slides--lines brush 1 body 600))
         (heading (if compact 98 112))
         (leading (if compact 44 56))
         (height (+ (* heading (length head)) (* leading (length lines))))
         (y (- 360 (/ height 2))))
    (when (> height 475) (throw 'text nil))
    (workbench-slides--orbit brush)
    (dolist (line head)
      (workbench-canvas-label-at brush 3 line 76 (+ y 44) 640 :fg)
      (setq y (+ y heading)))
    (dolist (line lines)
      (workbench-canvas-label-at brush 1 line 80 (+ y 42) 600 :muted)
      (setq y (+ y leading)))))

(defun workbench-slides--totals (brush figures)
  (let ((width (/ 1120 (length figures))))
    (cl-loop for (number . caption) in figures for x from 80 by width
             for lines = (workbench-slides--lines brush 1 caption (- width 36))
             do (when (> (length lines) 2) (throw 'text nil))
             (when (> x 80) (workbench-canvas-box brush x 282 2 246 :line))
             (workbench-slides--label brush 3 number (+ x 18) 354 (- width 36) :accent 'centre)
             (cl-loop for line in lines for y from 464 by 56
                      do (workbench-canvas-label-at brush 1 line (+ x 18) y (- width 36)
                                                   :fg 'centre)))))

(defun workbench-slides--code (brush code)
  "Display CODE verbatim in a fixed-width face.  Never wrap source lines."
  (let* ((lines (cdr code))
         (unit (workbench-canvas-brush-scale brush))
         ;; Rounding a single bitmap up can make it taller than the line.
         (large (floor (* 2 unit)))
         (small (floor (* 3 unit)))
         (face (if (>= (* 24 large) (* 16 small))
                   (cons (workbench-canvas-font '12x24) large)
                 (cons (workbench-canvas-font '8x16) small)))
         (glyphs (plist-get (car face) :glyphs))
         (width (round (* unit 982))))
    (when (or (> (length lines) 6)
              (seq-some (lambda (line)
                          (or (> (workbench-canvas-measure face line) width)
                              (not (cl-every (lambda (ch) (gethash ch glyphs)) line))))
                        lines))
      (throw 'text nil))
    (workbench-slides--label brush 0 (upcase (car code)) 80 242 1120 :blue)
    (workbench-canvas-box brush 80 274 1120 2 :line)
    (cl-loop for line in lines for i from 1
             for y = (+ 456 (* 56 (- i (/ (1+ (length lines)) 2.0))))
             do (workbench-canvas-label-at brush 0 (format "%02d" i) 80 y 64 :accent)
             (workbench-canvas-text-line (workbench-canvas-brush-surface brush) face line
                                         (round (* 178 unit)) (round (* y unit)) width
                                         (plist-get workbench-slides--ink :fg)))))

(defun workbench-slides--compare (brush table)
  "Draw the two series side by side with the same zero and maximum."
  (let* ((rows (cdr table))
         (maximum (cl-loop for (_ a b) in rows maximize (max (string-to-number a)
                                                            (string-to-number b))))
         (step (min 92 (/ 350 (length rows)))))
    (when (zerop maximum) (throw 'text nil))
    (cl-loop for name in (car table) for x in '(80 400 820)
             do (workbench-slides--label brush 0 name x 247 300 :muted))
    (workbench-canvas-box brush 80 277 1120 2 :line)
    (cl-loop for (name . values) in rows for i from 0
             for y = (+ 458 (* step (- i (/ (1- (length rows)) 2.0))))
             do (workbench-slides--label brush 1 name 80 y 300 :fg)
             (cl-loop for value in values for x in '(400 820) for colour in '(:blue :accent)
                      do (workbench-canvas-box brush x (- y 10) 248 20 :line)
                      (workbench-canvas-box brush x (- y 10)
                                            (round (* 248.0 (/ (float (string-to-number value))
                                                               maximum))) 20 colour)
                      (workbench-slides--label brush 1 value (+ x 260) y 120 :fg 'right)))))

(defun workbench-slides--chart (brush rows)
  (when (> (length rows) 6) (throw 'text nil))
  (let ((max-value (cl-loop for (_ . value) in rows maximize (string-to-number value)))
        (step (min 100 (/ 390 (length rows)))))
    (cl-loop for (label . value) in rows for i from 0
             for n = (string-to-number value)
             for y = (+ 425 (* step (- i (/ (1- (length rows)) 2.0))))
             do (workbench-slides--label brush 1 label 80 y 300 :fg)
             (workbench-canvas-box brush 400 (- y 15) 630 30 :line)
             (workbench-canvas-box brush 400 (- y 15) (round (* 630.0 (/ (float n) max-value))) 30
                                   (if (= n max-value) :accent :blue))
             (workbench-slides--label brush 1 value 1050 y 146 :fg 'right))))

(defun workbench-slides--points (brush body compact choices)
  (let* ((bullets (string-match-p (rx bos (any "-+") blank) body))
         (blocks (cond (choices (mapcar #'cdr choices))
                       (bullets (split-string body (rx bol (any "-+") blank) t))
                       (t (split-string body "\n\n+" t))))
         (leading (if compact 46 56))
         (y 250))
    (cl-loop for block in blocks for i from 1
             do (when bullets
                  (workbench-canvas-label-at brush 0 (format (if choices "[%d]" "%02d") i)
                                             80 (+ y 22) 64 :accent))
             (dolist (line (workbench-slides--lines brush 1 block 1030))
               (when (> y 590) (throw 'text nil))
               (workbench-canvas-label-at brush 1 line (if bullets 160 80) (+ y 22) 1030 :fg)
               (setq y (+ y leading)))
             (when bullets (workbench-canvas-box brush 80 (+ y 16) 1120 2 :line))
             (setq y (+ y (if bullets (- 100 leading) 18))))))

(defun workbench-slides--paint-page (surface deck index compact)
  (catch 'text
    (let* ((pages (plist-get deck :slides))
           (slide (aref pages index))
           (title (plist-get slide :title))
           (body (plist-get slide :body))
           (code (plist-get slide :code))
           (unit (/ (workbench-canvas-surface-width surface) 1280.0))
           (brush (workbench-canvas-make-brush
                   :surface surface :colours workbench-slides--ink :scale unit
                   :fonts (list (workbench-canvas-face (* unit (if compact 20 24)) t)
                                (workbench-canvas-face (* unit (if compact 30 42)))
                                (workbench-canvas-face (* unit (if compact 60 72)) t)
                                (workbench-canvas-face (* unit (if compact 80 88)) t))))
           (rows (workbench-slides--bars body))
           (comparison (workbench-slides--comparison body))
           (figures (workbench-slides--figures body)))
      ;; Wrapping as prose would destroy indentation and column boundaries.
      (when (and (not rows) (not comparison) (not code)
                 (string-match-p (rx bol (* blank) (or "|" (seq "#+begin_" (or "src" "example") word-end)))
                                 body))
        (throw 'text nil))
      (fillarray (workbench-canvas-surface-vec surface) (plist-get workbench-slides--ink :bg))
      (if (and (not rows) (not comparison) (not code)
               (not (string-match-p (rx bol (any "-+") blank) body))
               (or (zerop index) (string-empty-p body) (= (1+ index) (length pages))))
          (workbench-slides--statement brush title body compact)
        (workbench-slides--label brush 2 title 78 156 1124 :fg)
        (cond (rows (workbench-slides--chart brush rows))
              (comparison (workbench-slides--compare brush comparison))
              (code (workbench-slides--code brush code))
              (figures (workbench-slides--totals brush figures))
              (t (workbench-slides--points brush body compact (plist-get slide :choices)))))
      (workbench-canvas-box brush 80 58 32 8 :accent 4)
      (workbench-slides--label brush 0 (upcase (plist-get deck :title)) 129 61 600 :muted)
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
