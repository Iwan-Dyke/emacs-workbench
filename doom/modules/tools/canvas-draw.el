;;; tools/canvas-draw.el -*- lexical-binding: t; -*-

;; Drawing primitives for Emacs 32 `canvas' images (ADR 0073).  A surface is
;; a row-major vector of #xAARRGGBB pixels, the :data vector of a canvas.
;; Everything here is pure Elisp over that vector, so batch Emacs can test it
;; without a display.  Text uses Spleen and Open Sans bitmaps under doom/fonts/,
;; parsed once from BDF.  No font lookups or external processes at run time.

(require 'cl-lib)
(require 'seq)

;;; ── Surface ────────────────────────────────────────────────────────────────

(cl-defstruct (workbench-canvas-surface (:constructor workbench-canvas--surface)
                                        (:copier nil))
  "A pixel VEC of WIDTH by HEIGHT."
  vec width height)

(defun workbench-canvas-make-surface (width height &optional colour vec)
  "Return a WIDTH by HEIGHT surface filled with COLOUR (default transparent).
Wrap VEC, which must hold WIDTH * HEIGHT pixels, instead of allocating."
  (let ((vec (or vec (make-vector (* width height) 0))))
    (unless (= (length vec) (* width height))
      (error "Pixel vector has %d elements, expected %d" (length vec) (* width height)))
    (when colour (fillarray vec colour))
    (workbench-canvas--surface :vec vec :width width :height height)))

(defun workbench-canvas-blit (surface tile x y)
  "Copy TILE onto SURFACE at pixel X, Y, clipping and skipping zero pixels.
TILE must be a distinct surface. Nonzero pixels replace the destination."
  (let* ((pixels (workbench-canvas-surface-vec surface))
         (stride (workbench-canvas-surface-width surface))
         (src (workbench-canvas-surface-vec tile))
         (width (workbench-canvas-surface-width tile))
         (left (max 0 (- x))) (right (min width (- stride x)))
         (row (max 0 (- y)))
         (bottom (min (workbench-canvas-surface-height tile)
                      (- (workbench-canvas-surface-height surface) y))))
    (while (< row bottom)
      (let* ((i (+ (* row width) left)) (end (+ (* row width) right))
             (offset (- (+ x (* (+ y row) stride)) (* row width))))
        (while (< i end)
          (let ((value (aref src i)))
            (unless (zerop value) (aset pixels (+ offset i) value)))
          (setq i (1+ i))))
      (setq row (1+ row)))))

(defun workbench-canvas-mix (from to ratio)
  "Return the opaque colour RATIO (0.0 to 1.0) of the way from FROM to TO."
  (let ((out #xFF000000))
    (dolist (shift '(16 8 0))
      (let ((a (logand (ash from (- shift)) 255))
            (b (logand (ash to (- shift)) 255)))
        (setq out (logior out (ash (round (+ a (* ratio (- b a)))) shift)))))
    out))

;;; ── Rectangles ─────────────────────────────────────────────────────────────

(defun workbench-canvas--solid-span (vec i end colour)
  "Fill VEC from I up to but excluding END, with clipping done by the caller.
Process eight pixels per loop. In byte-compiled Lisp the loop overhead
otherwise accounts for nearly half the cost of a long opaque run."
  (let ((stop (- end 7)))
    (while (< i stop)
      (aset vec i colour)
      (aset vec (+ i 1) colour)
      (aset vec (+ i 2) colour)
      (aset vec (+ i 3) colour)
      (aset vec (+ i 4) colour)
      (aset vec (+ i 5) colour)
      (aset vec (+ i 6) colour)
      (aset vec (+ i 7) colour)
      (setq i (+ i 8))))
  (while (< i end)
    (aset vec i colour)
    (setq i (1+ i))))

(defun workbench-canvas-fill-rect (surface x y width height colour)
  "Fill the WIDTH by HEIGHT rectangle at X, Y of SURFACE with COLOUR, clipped."
  (let* ((vec (workbench-canvas-surface-vec surface))
         (sw (workbench-canvas-surface-width surface))
         (sh (workbench-canvas-surface-height surface))
         (x0 (max 0 x)) (x1 (min sw (+ x width)))
         (row (max 0 y)) (row-end (min sh (+ y height))))
    (cond
     ((and (zerop x0) (= x1 sw) (zerop row) (= row-end sh))
      (fillarray vec colour)
      nil)
     ((< x0 x1)
      (while (< row row-end)
        (let ((base (* row sw)))
          (workbench-canvas--solid-span vec (+ x0 base) (+ x1 base) colour))
        (setq row (1+ row)))))))

(defun workbench-canvas-stroke-rect (surface x y width height thickness colour)
  "Draw a THICKNESS pixel border inside the rectangle at X, Y in COLOUR."
  (let ((inner (max 0 (- height (* 2 thickness)))))
    (workbench-canvas-fill-rect surface x y width thickness colour)
    (workbench-canvas-fill-rect surface x (+ y (- height thickness)) width thickness colour)
    (workbench-canvas-fill-rect surface x (+ y thickness) thickness inner colour)
    (workbench-canvas-fill-rect surface (+ x (- width thickness)) (+ y thickness)
                                thickness inner colour)))

(defun workbench-canvas--round-edge (surface x y colour coverage background)
  "Blend the partial pixel at X, Y with BACKGROUND or the surface underneath."
  (let ((width (workbench-canvas-surface-width surface)))
    (when (and (< -1 x width) (< -1 y (workbench-canvas-surface-height surface)))
      (let* ((pixels (workbench-canvas-surface-vec surface))
             (index (+ x (* y width)))
             (base (or background (aref pixels index))))
        (aset pixels index (workbench-canvas-mix base colour coverage))))))

(defun workbench-canvas-fill-round-rect (surface x y width height radius colour
                                                 &optional background rim)
  "Fill a clipped rounded rectangle.  Blend opaque edges against BACKGROUND.
An explicit backdrop keeps in-place redraws independent of the old edge.
When a second fill will cover the centre, draw only RIM pixels at the sides."
  (let* ((radius (max 0 (min radius (/ width 2) (/ height 2))))
         (middle (- height (* 2 radius))))
    (if (and rim (<= rim radius))
        (progn
          (workbench-canvas-fill-rect surface x (+ y radius) rim middle colour)
          (workbench-canvas-fill-rect surface (+ x width (- rim)) (+ y radius) rim middle colour))
      (workbench-canvas-fill-rect surface x (+ y radius) width middle colour))
    (dotimes (row radius)
      (let* ((dy (- radius row 0.5))
             (edge (- radius (sqrt (- (* radius radius) (* dy dy)))))
             (inset (ceiling edge))
             (coverage (- inset edge))
             (left (+ x inset)))
        (dolist (yy (list (+ y row) (+ y (- height 1 row))))
          (workbench-canvas-fill-rect surface left yy (- width (* 2 inset)) 1 colour)
          (when (and (> coverage 0) (= (ash colour -24) #xFF))
            (workbench-canvas--round-edge surface (1- left) yy colour coverage background)
            (workbench-canvas--round-edge surface (+ x width (- inset)) yy
                                          colour coverage background)))))))

(defun workbench-canvas-round-rect (surface x y width height radius fill
                                            &optional border thickness background)
  "Draw a rounded rectangle with an optional BORDER over BACKGROUND."
  (if (and border thickness (> thickness 0))
      (progn
        (workbench-canvas-fill-round-rect surface x y width height radius border background
                                          thickness)
        (workbench-canvas-fill-round-rect surface (+ x thickness) (+ y thickness)
                                          (- width (* 2 thickness))
                                          (- height (* 2 thickness))
                                          (max 0 (- radius thickness)) fill border))
    (workbench-canvas-fill-round-rect surface x y width height radius fill background)))

;;; ── Fonts ──────────────────────────────────────────────────────────────────

(defconst workbench-canvas-font-directory
  (expand-file-name "../../fonts/spleen/"
                    (file-name-directory (or load-file-name buffer-file-name
                                             default-directory)))
  "Directory holding the vendored Spleen BDF files.")

(defconst workbench-canvas--extra-chars
  '(#x2013 #x2014 #x2018 #x2019 #x201C #x201D #x2022 #x2026 #x20AC)
  "Characters above Latin-1 kept when parsing a font.")

(defconst workbench-canvas--fallbacks
  '((#x2013 . "-") (#x2014 . "-") (#x2018 . "'") (#x2019 . "'")
    (#x201C . "\"") (#x201D . "\"") (#x2022 . "*") (#x2026 . "...") (#xA0 . " "))
  "ASCII replacements for characters a font lacks.")

(defun workbench-canvas--read-runs (width height left top depth)
  "Read HEIGHT bitmap rows of WIDTH pixels at LEFT, TOP with DEPTH 1 or 4.
Return runs of equal coverage as Y, X, length triples.  For 4-bit fonts
each run also includes the ink coverage from 1 through 15."
  (let ((bits-per-row (* 8 (ceiling (* depth width) 8)))
        (mask (1- (ash 1 depth))) runs)
    (dotimes (row height)
      (let ((bits (string-to-number (buffer-substring-no-properties
                                     (point) (line-end-position)) 16))
            (start 0) (last 0))
        (dotimes (x (1+ width))
          ;; A transparent sentinel closes the last run, ignoring row padding.
          (let ((ink (if (= x width) 0
                       (logand mask (ash bits (- (* depth (1+ x)) bits-per-row))))))
            (unless (= ink last)
              (when (> last 0)
                (push (+ top row) runs)
                (push (+ left start) runs)
                (push (- x start) runs)
                (when (= depth 4) (push last runs)))
              (setq start x last ink)))))
      (forward-line 1))
    (vconcat (nreverse runs))))

(defun workbench-canvas-parse-bdf (text)
  "Parse a mono or 4-bit BDF in TEXT into glyphs, metrics and depth.
Each glyph stores [ADVANCE RUNS].  Keep Latin through Extended-A and
the punctuation in `workbench-canvas--extra-chars'."
  (let ((glyphs (make-hash-table :test 'eql :size 384)) ascent height width depth)
    (with-temp-buffer
      (insert text)
      (goto-char (point-min))
      (setq depth (if (re-search-forward "^SIZE [0-9]+ [0-9]+ [0-9]+ 4$" nil t) 4 1))
      (unless (re-search-forward
               "^FONTBOUNDINGBOX \\([0-9]+\\) \\([0-9]+\\) \\(-?[0-9]+\\) \\(-?[0-9]+\\)" nil t)
        (error "BDF font has no FONTBOUNDINGBOX"))
      (setq width (string-to-number (match-string 1))
            height (string-to-number (match-string 2))
            ascent (+ height (string-to-number (match-string 4))))
      (while (re-search-forward "^ENCODING \\(-?[0-9]+\\)$" nil t)
        (let ((code (string-to-number (match-string 1))))
          (when (or (<= 0 code #x17F) (memq code workbench-canvas--extra-chars))
            (re-search-forward "^DWIDTH \\([0-9]+\\)")
            (let ((advance (string-to-number (match-string 1))))
              (re-search-forward "^BBX \\([0-9]+\\) \\([0-9]+\\) \\(-?[0-9]+\\) \\(-?[0-9]+\\)")
              (let ((bw (string-to-number (match-string 1)))
                    (bh (string-to-number (match-string 2)))
                    (xo (string-to-number (match-string 3)))
                    (yo (string-to-number (match-string 4))))
                (re-search-forward "^BITMAP\n")
                (puthash code (vector advance (workbench-canvas--read-runs
                                               bw bh xo (- ascent yo bh) depth))
                         glyphs)))))))
    (list :glyphs glyphs :height height :width width :depth depth)))

(defvar workbench-canvas--font-cache nil
  "Alist of font name symbols to parsed fonts.")

(defun workbench-canvas-font (name)
  "Return the cached Spleen (NxM) or Open Sans (ui-N) bitmap font NAME."
  (or (alist-get name workbench-canvas--font-cache)
      (let* ((ui (string-prefix-p "ui-" (symbol-name name)))
             (file (expand-file-name
                    (format (if ui "../open-sans/%s.bdf.gz" "spleen-%s.bdf") name)
                    workbench-canvas-font-directory))
             (font (with-temp-buffer
                     (set-buffer-multibyte nil)
                     (insert-file-contents-literally file)
                     (when ui (zlib-decompress-region (point-min) (point-max)))
                     (workbench-canvas-parse-bdf (buffer-string)))))
        (push (cons name font) workbench-canvas--font-cache)
        font)))

(defun workbench-canvas--glyph (font char)
  "Return the glyph of CHAR in FONT, an ASCII stand-in, or the `?' glyph."
  (let ((glyphs (plist-get font :glyphs)))
    (or (gethash char glyphs)
        (when-let* ((stand-in (cdr (assq char workbench-canvas--fallbacks))))
          (gethash (aref stand-in 0) glyphs))
        (gethash ?\? glyphs))))

;;; ── Text measure, truncate and wrap ───────────────────────────────────────

(defun workbench-canvas-text-width (font string &optional scale)
  "Return the pixel width of STRING in FONT at integer SCALE."
  (let ((width 0))
    (dotimes (i (length string))
      (setq width (+ width (aref (workbench-canvas--glyph font (aref string i)) 0))))
    (* width (or scale 1))))

(defun workbench-canvas--ellipsis (font)
  "Return the ellipsis FONT can draw."
  (if (gethash #x2026 (plist-get font :glyphs)) "…" "..."))

(defun workbench-canvas-truncate (font string max-width &optional scale)
  "Return STRING cut with an ellipsis so that it fits MAX-WIDTH pixels."
  (let ((scale (or scale 1)))
    (if (<= (workbench-canvas-text-width font string scale) max-width)
        string
      (let* ((ellipsis (workbench-canvas--ellipsis font))
             (room (- max-width (workbench-canvas-text-width font ellipsis scale)))
             (used 0) (i 0))
        (while (and (< i (length string))
                    (<= (+ used (workbench-canvas-text-width font (substring string i (1+ i)) scale))
                        room))
          (setq used (+ used (workbench-canvas-text-width font (substring string i (1+ i)) scale))
                i (1+ i)))
        (if (< room 0) ""
          (concat (string-trim-right (substring string 0 i)) ellipsis))))))

(defun workbench-canvas--break-word (font word max-width scale)
  "Split WORD into pieces that each fit MAX-WIDTH pixels."
  (let (pieces (start 0) (i 0) (used 0))
    (while (< i (length word))
      (let ((w (workbench-canvas-text-width font (substring word i (1+ i)) scale)))
        (when (and (> i start) (> (+ used w) max-width))
          (push (substring word start i) pieces)
          (setq start i used 0))
        (setq used (+ used w) i (1+ i))))
    (push (substring word start) pieces)
    (nreverse pieces)))

(defun workbench-canvas-wrap (font string max-width max-lines &optional scale)
  "Wrap STRING to at most MAX-LINES lines of MAX-WIDTH pixels.
Break at spaces and split words that are too wide.  End the last line with an
ellipsis when text is left over."
  (let* ((scale (or scale 1)) lines (line "")
         (words (mapcan (lambda (word)
                          (if (<= (workbench-canvas-text-width font word scale) max-width)
                              (list word)
                            (workbench-canvas--break-word font word max-width scale)))
                        (split-string string "[ \t\n]+" t))))
    (dolist (word words)
      (let ((candidate (if (string-empty-p line) word (concat line " " word))))
        (if (<= (workbench-canvas-text-width font candidate scale) max-width)
            (setq line candidate)
          (push line lines)
          (setq line word))))
    (unless (string-empty-p line) (push line lines))
    (setq lines (nreverse lines))
    (if (<= (length lines) max-lines)
        lines
      (let ((kept (seq-take lines max-lines)))
        (append (butlast kept)
                (list (workbench-canvas-truncate
                       font (concat (car (last kept)) " "
                                    (mapconcat #'identity (nthcdr max-lines lines) " "))
                       max-width scale)))))))

;;; ── Text drawing ───────────────────────────────────────────────────────────

(defun workbench-canvas-draw-text (surface font string x y colour &optional scale clip)
  "Draw STRING in FONT at X, Y in COLOUR at integer SCALE.
X, Y is the top-left of the text.  CLIP is (X0 Y0 X1 Y1), by default the
whole SURFACE.  Return the x after the text."
  (let* ((scale (or scale 1))
         (vec (workbench-canvas-surface-vec surface))
         (sw (workbench-canvas-surface-width surface))
         (sh (workbench-canvas-surface-height surface))
         (cx0 (max 0 (if clip (nth 0 clip) 0)))
         (cy0 (max 0 (if clip (nth 1 clip) 0)))
         (cx1 (min sw (if clip (nth 2 clip) sw)))
         (cy1 (min sh (if clip (nth 3 clip) sh)))
         (grey (= (plist-get font :depth) 4))
         (stride (if grey 4 3))
         (palette (and grey (make-vector 16 nil)))
         (background nil)
         (pen x))
    (dotimes (i (length string))
      (let* ((glyph (workbench-canvas--glyph font (aref string i)))
             ;; Outline faces expose the same metrics as bitmaps. Only
             ;; rasterize a glyph when it is actually needed for drawing.
             (runs (or (aref glyph 1) (funcall (plist-get font :rasterize) font glyph)))
             (advance (* scale (aref glyph 0)))
             (k 0))
        (when (and (< pen cx1) (> (+ pen advance) cx0))
          (while (< k (length runs))
            (let* ((ry (+ y (* scale (aref runs k))))
                   (rx (+ pen (* scale (aref runs (+ k 1)))))
                   (rx1 (min cx1 (+ rx (* scale (aref runs (+ k 2))))))
                   (rx (max cx0 rx))
                   (coverage (if grey (aref runs (+ k 3)) 15))
                   (dy 0))
              (when (< rx rx1)
                (while (< dy scale)
                  (let ((yy (+ ry dy)))
                    (when (and (>= yy cy0) (< yy cy1))
                      (let ((j (+ rx (* yy sw))) (end (+ rx1 (* yy sw))))
                        (while (< j end)
                          ;; Each text run normally has one background.  Cache
                          ;; blends locally and re-sample at a colour boundary.
                          (if (= coverage 15)
                              (aset vec j colour)
                            (unless (eq background (aref vec j))
                              (setq background (aref vec j))
                              (fillarray palette nil))
                            (unless (aref palette coverage)
                              (aset palette coverage
                                    (workbench-canvas-mix background colour (/ coverage 15.0))))
                            (aset vec j (aref palette coverage)))
                          (setq j (1+ j))))))
                  (setq dy (1+ dy)))))
            (setq k (+ k stride))))
        (setq pen (+ pen advance))))
    pen))

;;; ── Speed ──────────────────────────────────────────────────────────────────

;; Doom loads user modules as source, and interpreted pixel loops are about
;; twenty times slower than compiled ones.  Compile the hot functions once, in
;; memory, so a full repaint stays within a frame or two.
(require 'bytecomp)
(defvar byte-compile-warnings)
(let ((byte-compile-warnings nil))
  (dolist (function '(workbench-canvas-blit workbench-canvas-mix
                      workbench-canvas--solid-span workbench-canvas-fill-rect
                      workbench-canvas-stroke-rect workbench-canvas--round-edge
                      workbench-canvas-fill-round-rect workbench-canvas-round-rect
                      workbench-canvas--glyph workbench-canvas-text-width
                      workbench-canvas-truncate workbench-canvas--break-word
                      workbench-canvas-wrap workbench-canvas-draw-text
                      workbench-canvas--read-runs workbench-canvas-parse-bdf))
    (unless (compiled-function-p (symbol-function function))
      (byte-compile function))))

(provide 'workbench-canvas-draw)
;;; tools/canvas-draw.el ends here
