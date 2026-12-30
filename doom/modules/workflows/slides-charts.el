;;; workflows/slides-charts.el --- Data and sequence layouts -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'subr-x)
(require 'workbench-slides-content
         (expand-file-name "slides-content" (file-name-directory (macroexp-file-name))))
(require 'workbench-slides-typeset
         (expand-file-name "slides-typeset" (file-name-directory (macroexp-file-name))))
(require 'workbench-canvas-path
         (expand-file-name "../tools/canvas-path" (file-name-directory (macroexp-file-name))))

(defun workbench-slides--bars (body)
  "Return label/value pairs for a simple nonnegative two-column Org table."
  (let ((rows (workbench-slides--pairs
               body (rx bol (* blank) "|" (* blank)
                        (group (not (any " \t|")) (*? (not (any "|"))))
                        (* blank) "|" (* blank)
                        (group (+ digit) (? "." (+ digit))) (* blank) "|" (* blank) eol))))
    (when (seq-some (lambda (row) (> (string-to-number (cdr row)) 0)) rows)
      rows)))

(defun workbench-slides--table (body)
  "Read an entire numeric table with a header and Org or Markdown rule.
Reject malformed or extra rows rather than silently dropping information."
  (when (string-prefix-p "|" body)
    (let* ((lines (split-string body "\n"))
           (fields (lambda (line)
                     (when (string-match (rx bos "|" (group (+ nonl)) "|" (* blank) eos) line)
                       (mapcar #'string-trim (split-string (match-string 1 line) "|" nil)))))
           (head (funcall fields (car lines)))
           (columns (length head))
           (rule (cadr lines)))
      (when (and (memq columns '(2 3)) (not (member "" head))
                 (<= 3 (length lines) (if (= columns 2) 10 7))
                 (let ((cells (funcall fields (subst-char-in-string ?+ ?| rule))))
                   (and (= (length cells) columns)
                        (cl-every (lambda (s) (string-match-p (rx bos (? ":") (+ "-") (? ":") eos) s))
                                  cells))))
        (let ((rows (mapcar fields (cddr lines))))
          (when (cl-every
                 (lambda (row)
                   (and (= (length row) columns) (not (string-empty-p (car row)))
                        (cl-every (lambda (s)
                                    (string-match-p (rx bos (+ digit) (? "." (+ digit)) eos) s))
                                  (cdr row))))
                 rows)
            (cons head rows)))))))

(defun workbench-slides--figures (body)
  "Return the values and captions in a short numeric description list."
  (let ((rows (workbench-slides--pairs
               body (rx bol (any "-+") (+ blank)
                        (group (? (any "+-")) (+ digit) (? "." (+ digit)) (? "%"))
                        (+ blank) "::" (+ blank) (group (+ nonl)) eol))))
    (when (<= 2 (length rows) 3) rows)))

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

(defun workbench-slides--chart (brush rows header)
  "Draw up to six zero-based bars from ROWS and optional HEADER."
  (when (> (length rows) 6) (throw 'text nil))
  (let ((max-value (cl-loop for (_ . value) in rows maximize (string-to-number value)))
        (step (min 100 (/ (if header 355 390) (length rows)))))
    (when (zerop max-value) (throw 'text nil))
    (when header
      (workbench-slides--label brush 0 (car header) 80 245 530 :muted)
      (workbench-slides--label brush 0 (cadr header) 670 245 530 :muted 'right)
      (workbench-canvas-box brush 80 273 1120 2 :line))
    (cl-loop for (label . value) in rows for i from 0
             for n = (string-to-number value)
             for y = (+ (if header 456 415) (* step (- i (/ (1- (length rows)) 2.0))))
             do (workbench-slides--label brush 1 label 80 y 300 :fg)
             (workbench-canvas-box brush 400 (- y 15) 630 30 :line)
             (workbench-canvas-box brush 400 (- y 15) (round (* 630.0 (/ (float n) max-value))) 30
                                   (if (= n max-value) :accent :blue))
             (workbench-slides--label brush 4 value 1050 y 146 :fg 'right))))

(defun workbench-slides--stored-chart (brush chart)
  "Draw the complete stored series from CHART. Never interpret slide prose."
  (let* ((pairs (plist-get chart :points))
         (name (plist-get chart :name))
         (rows (mapcar (lambda (pair) (cons (aref pair 0) (aref pair 1))) pairs))
         (header (list name "Stored values")))
    (if (equal (plist-get chart :direction) "bar")
        (workbench-slides--chart brush rows header)
      (let* ((height (/ (workbench-canvas-surface-height (workbench-canvas-brush-surface brush))
                        (workbench-canvas-brush-scale brush)))
             (bottom (- height 110)) (step (/ 1120.0 (length rows)))
             (width (min 176 (* step 0.52)))
             (peak (cl-loop for (_ . n) in rows maximize (string-to-number n))))
        (workbench-slides--label brush 0 name 80 245 820 :muted)
        (workbench-slides--label brush 0 (cadr header) 910 245 290 :muted 'right)
        (workbench-canvas-box brush 80 273 1120 2 :line)
        (cl-loop for (label . value) in rows for i from 0
                 for x = (+ 80 (* i step))
                 for h = (* (- bottom 350) (/ (float (string-to-number value)) peak))
                 do (unless (zerop h)
                      (workbench-canvas-box brush (+ x (/ (- step width) 2)) (- bottom h)
                                            width h :blue))
                 (workbench-slides--label brush 4 value x (- bottom h 35) step :fg 'centre)
                 (workbench-slides--label brush 1 label (+ x 6) (+ bottom 41)
                                          (- step 12) :fg 'centre))
        (workbench-canvas-box brush 80 bottom 1120 2 :line)))))

(defun workbench-slides--trend (brush rows header)
  "Plot a zero-based series in source order with every point labelled."
  (unless (<= 2 (length rows) 8) (throw 'text nil))
  (let* ((maximum (cl-loop for (_ . value) in rows maximize (string-to-number value)))
         (step (/ 984.0 (1- (length rows))))
         (width (min (- step 10) 208))
         (top (if header 320 284))
         (base 551)
         (points (cl-loop for (_ . value) in rows for i from 0
                          collect (vector (+ 148 (* i step))
                                          (- base (* (- base top)
                                                     (/ (float (string-to-number value))
                                                        (if (zerop maximum) 1 maximum))))))))
    (when (zerop maximum) (throw 'text nil))
    (when header
      (workbench-slides--label brush 0 (concat (cadr header) " by " (car header))
                               80 227 1120 :muted))
    (workbench-canvas-path brush #xff103543
                           (append (list (vector 148 base)) points (list (vector 1132 base))))
    (workbench-canvas-box brush 80 base 1120 2 :line)
    (cl-loop for (a b) on points while b
             do (workbench-canvas-segment brush (aref a 0) (aref a 1) (aref b 0) (aref b 1)
                                          6 :blue))
    (cl-loop for (label . value) in rows for p in points
             for x = (aref p 0) for y = (aref p 1)
             for left = (- x (/ width 2.0))
             do (workbench-canvas-disc brush x y 13 :bg)
             (workbench-canvas-disc brush x y 8 :blue)
             (workbench-slides--label brush 4 value left (- y 44) width :fg 'centre)
             (workbench-slides--label brush 0 label left 602 width :muted 'centre))))

(defun workbench-slides--timeline (brush body)
  "Show two to four named milestones in order, without inferring timings."
  (let* ((rows (workbench-slides--pairs
                body (rx bol (any "-+") (+ blank) (group (+? nonl))
                         (+ blank) "::" (+ blank) (group (+ nonl)) eol))))
    (unless (<= 2 (length rows) 4) (throw 'text nil))
    (let* ((step (min 156 (/ 380 (1- (length rows)))))
           (height (* step (1- (length rows))))
           (start (- 420 (/ height 2))))
      (workbench-canvas-box brush 336 start 4 height :line)
      (cl-loop for (name . text) in rows for y from start by step for i from 1
               for lines = (workbench-slides--lines brush 1 text 795)
               for ink = (if (= i (length rows)) :accent :blue)
               do (when (> (length lines) 2) (throw 'text nil))
               (workbench-slides--label brush 4 name 80 y 210 ink 'right)
               (workbench-canvas-disc brush 338 y 17 ink)
               (workbench-canvas-disc brush 338 y 11 :bg)
               (when (eq ink :accent) (workbench-canvas-disc brush 338 y 6 ink))
               (cl-loop for line in lines for j from 0
                        do (workbench-canvas-label-at
                            brush 1 line 400 (+ y (* 48 (- j (/ (1- (length lines)) 2.0)))) 795 :fg))))))

(provide 'workbench-slides-charts)
;;; slides-charts.el ends here
