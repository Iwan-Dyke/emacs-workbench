;;; tools/canvas-draw.el -*- lexical-binding: t; -*-

;; Drawing primitives for Emacs 32 `canvas' images (ADR 0073).  A surface is
;; a row-major vector of #xAARRGGBB pixels, the :data vector of a canvas.
;; Everything here is pure Elisp over that vector, so batch Emacs can test it
;; without a display.  Text uses the vendored Spleen bitmap fonts
;; (doom/fonts/spleen, BSD-2-Clause), parsed once from BDF.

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

(defun workbench-canvas-mix (from to ratio)
  "Return the opaque colour RATIO (0.0 to 1.0) of the way from FROM to TO."
  (let ((out #xFF000000))
    (dolist (shift '(16 8 0))
      (let ((a (logand (ash from (- shift)) 255))
            (b (logand (ash to (- shift)) 255)))
        (setq out (logior out (ash (round (+ a (* ratio (- b a)))) shift)))))
    out))

;;; ── Rectangles ─────────────────────────────────────────────────────────────

(defun workbench-canvas-fill-rect (surface x y width height colour)
  "Fill the WIDTH by HEIGHT rectangle at X, Y of SURFACE with COLOUR, clipped."
  (let* ((vec (workbench-canvas-surface-vec surface))
         (sw (workbench-canvas-surface-width surface))
         (sh (workbench-canvas-surface-height surface))
         (x0 (max 0 x)) (x1 (min sw (+ x width)))
         (row (max 0 y)) (row-end (min sh (+ y height))))
    (when (< x0 x1)
      (while (< row row-end)
        (let ((i (+ x0 (* row sw))) (end (+ x1 (* row sw))))
          (while (< i end)
            (aset vec i colour)
            (setq i (1+ i))))
        (setq row (1+ row))))))

(defun workbench-canvas-stroke-rect (surface x y width height thickness colour)
  "Draw a THICKNESS pixel border inside the rectangle at X, Y in COLOUR."
  (let ((inner (max 0 (- height (* 2 thickness)))))
    (workbench-canvas-fill-rect surface x y width thickness colour)
    (workbench-canvas-fill-rect surface x (+ y (- height thickness)) width thickness colour)
    (workbench-canvas-fill-rect surface x (+ y thickness) thickness inner colour)
    (workbench-canvas-fill-rect surface (+ x (- width thickness)) (+ y thickness)
                                thickness inner colour)))

(defun workbench-canvas--corner-inset (radius row)
  "Return how far ROW (0 at the top edge) is cut in by a corner of RADIUS."
  (if (>= row radius)
      0
    (let ((dy (- radius row 0.5)))
      (- radius (floor (sqrt (max 0.0 (- (* radius radius) (* dy dy)))))))))

(defun workbench-canvas-fill-round-rect (surface x y width height radius colour)
  "Fill a rectangle with corners of RADIUS pixels in COLOUR."
  (let ((radius (min radius (/ width 2) (/ height 2))))
    (dotimes (row height)
      (let ((inset (workbench-canvas--corner-inset
                    radius (min row (- height 1 row)))))
        (workbench-canvas-fill-rect surface (+ x inset) (+ y row)
                                    (- width (* 2 inset)) 1 colour)))))

(defun workbench-canvas-round-rect (surface x y width height radius fill
                                            &optional border thickness)
  "Draw a rounded rectangle of FILL, with a THICKNESS pixel BORDER colour."
  (if (and border thickness (> thickness 0))
      (progn
        (workbench-canvas-fill-round-rect surface x y width height radius border)
        (workbench-canvas-fill-round-rect surface (+ x thickness) (+ y thickness)
                                          (- width (* 2 thickness))
                                          (- height (* 2 thickness))
                                          (max 0 (- radius thickness)) fill))
    (workbench-canvas-fill-round-rect surface x y width height radius fill)))

;;; ── Fonts ──────────────────────────────────────────────────────────────────

(defconst workbench-canvas-font-directory
  (expand-file-name "../../fonts/spleen/"
                    (file-name-directory (or load-file-name buffer-file-name
                                             default-directory)))
  "Directory holding the vendored Spleen BDF files.")

(defconst workbench-canvas--extra-chars
  '(#x2013 #x2014 #x2018 #x2019 #x201C #x201D #x2022 #x2026)
  "Characters above Latin-1 kept when parsing a font.")

(defconst workbench-canvas--fallbacks
  '((#x2013 . "-") (#x2014 . "-") (#x2018 . "'") (#x2019 . "'")
    (#x201C . "\"") (#x201D . "\"") (#x2022 . "*") (#x2026 . "...") (#xA0 . " "))
  "ASCII replacements for characters a font lacks.")

(defun workbench-canvas-parse-bdf (text)
  "Parse the BDF font in string TEXT into a font plist.
The plist holds :glyphs (a hash of char to [ADVANCE RUNS]), :height and :width.
RUNS is a flat vector of y, x, length triples of lit pixels from the cell's
top-left, so drawing never reads bitmaps.  Keep ASCII, Latin-1 and the
punctuation in `workbench-canvas--extra-chars'."
  (let ((glyphs (make-hash-table :test 'eql :size 1100)) ascent height width)
    (with-temp-buffer
      (insert text)
      (goto-char (point-min))
      (unless (re-search-forward
               "^FONTBOUNDINGBOX \\([0-9]+\\) \\([0-9]+\\) \\(-?[0-9]+\\) \\(-?[0-9]+\\)" nil t)
        (error "BDF font has no FONTBOUNDINGBOX"))
      (setq width (string-to-number (match-string 1))
            height (string-to-number (match-string 2))
            ascent (+ height (string-to-number (match-string 4))))
      (while (re-search-forward "^ENCODING \\(-?[0-9]+\\)$" nil t)
        (let ((code (string-to-number (match-string 1))))
          (re-search-forward "^DWIDTH \\([0-9]+\\)")
          (let ((advance (string-to-number (match-string 1))))
            (re-search-forward "^BBX \\([0-9]+\\) \\([0-9]+\\) \\(-?[0-9]+\\) \\(-?[0-9]+\\)")
            (let ((bw (string-to-number (match-string 1)))
                  (bh (string-to-number (match-string 2)))
                  (xo (string-to-number (match-string 3)))
                  (yo (string-to-number (match-string 4))))
              (re-search-forward "^BITMAP\n")
              (when (or (<= 0 code #xFF) (memq code workbench-canvas--extra-chars))
                (let ((nbits (* 8 (ceiling bw 8))) (top (- ascent (+ yo bh))) runs)
                  (dotimes (r bh)
                    (let ((bits (string-to-number
                                 (buffer-substring-no-properties (point) (line-end-position))
                                 16))
                          (x 0))
                      (while (< x bw)
                        (if (zerop (logand bits (ash 1 (- nbits 1 x))))
                            (setq x (1+ x))
                          (let ((start x))
                            (while (and (< x bw) (not (zerop (logand bits (ash 1 (- nbits 1 x))))))
                              (setq x (1+ x)))
                            (push (+ top r) runs)
                            (push (+ xo start) runs)
                            (push (- x start) runs))))
                      (forward-line 1)))
                  (puthash code (vector advance (vconcat (nreverse runs))) glyphs))))))))
    (list :glyphs glyphs :height height :width width)))

(defvar workbench-canvas--font-cache nil
  "Alist of font name symbols to parsed fonts.")

(defun workbench-canvas-font (name)
  "Return the Spleen font NAME (`6x12', `8x16' or `12x24'), parsing it once."
  (or (alist-get name workbench-canvas--font-cache)
      (let* ((file (expand-file-name (format "spleen-%s.bdf" name)
                                     workbench-canvas-font-directory))
             (font (workbench-canvas-parse-bdf
                    (with-temp-buffer
                      (insert-file-contents file)
                      (buffer-string)))))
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
        (concat (string-trim-right (substring string 0 i)) ellipsis)))))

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
         (pen x))
    (dotimes (i (length string))
      (let* ((glyph (workbench-canvas--glyph font (aref string i)))
             (runs (aref glyph 1))
             (advance (* scale (aref glyph 0)))
             (k 0))
        (when (and (< pen cx1) (> (+ pen advance) cx0))
          (while (< k (length runs))
            (let* ((ry (+ y (* scale (aref runs k))))
                   (rx (+ pen (* scale (aref runs (+ k 1)))))
                   (rx1 (min cx1 (+ rx (* scale (aref runs (+ k 2))))))
                   (rx (max cx0 rx))
                   (dy 0))
              (when (< rx rx1)
                (while (< dy scale)
                  (let ((yy (+ ry dy)))
                    (when (and (>= yy cy0) (< yy cy1))
                      (let ((j (+ rx (* yy sw))) (end (+ rx1 (* yy sw))))
                        (while (< j end)
                          (aset vec j colour)
                          (setq j (1+ j))))))
                  (setq dy (1+ dy)))))
            (setq k (+ k 3))))
        (setq pen (+ pen advance))))
    pen))

;;; ── Speed ──────────────────────────────────────────────────────────────────

;; Doom loads user modules as source, and interpreted pixel loops are about
;; twenty times slower than compiled ones.  Compile the hot functions once, in
;; memory, so a full repaint stays within a frame or two.
(require 'bytecomp)
(defvar byte-compile-warnings)
(let ((byte-compile-warnings nil))
  (dolist (function '(workbench-canvas-mix workbench-canvas-fill-rect
                      workbench-canvas-stroke-rect workbench-canvas--corner-inset
                      workbench-canvas-fill-round-rect workbench-canvas-round-rect
                      workbench-canvas--glyph workbench-canvas-text-width
                      workbench-canvas-truncate workbench-canvas--break-word
                      workbench-canvas-wrap workbench-canvas-draw-text
                      workbench-canvas-parse-bdf))
    (unless (byte-code-function-p (symbol-function function))
      (byte-compile function))))

(provide 'workbench-canvas-draw)
;;; tools/canvas-draw.el ends here
