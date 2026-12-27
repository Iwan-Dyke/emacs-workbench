;;; test/unit/test-canvas-draw.el --- Tests for canvas drawing primitives -*- lexical-binding: t; -*-

(require 'ert)
(require 'cl-lib)
(require 'test-helper)

(workbench-test-load-module "modules/tools/canvas-draw")

(ert-deftest canvas-draw/tiles-clip-at-every-edge-and-keep-transparent-holes ()
  (let ((src (workbench-canvas-make-surface 3 2 nil [1 0 2 3 4 5])))
    (dolist (case '((0 0 [1 8 2 3 4 5]) (-1 -1 [4 5 8 8 8 8])
                    (1 1 [8 8 8 8 1 8]) (-3 0 [8 8 8 8 8 8])
                    (7 0 [8 8 8 8 8 8]) (0 3 [8 8 8 8 8 8])))
      (let ((dest (workbench-canvas-make-surface 3 2 8)))
        (workbench-canvas-blit dest src (car case) (cadr case))
        (should (equal (workbench-canvas-surface-vec dest) (caddr case)))))))

(ert-deftest canvas-draw/solid-runs-clip-every-partial-batch ()
  (let* ((s (workbench-canvas-make-surface 19 3))
         (pixels (workbench-canvas-surface-vec s)))
    (cl-loop for x from -3 to 21 do
             (cl-loop for w from 0 to 23 do
                      (workbench-canvas-fill-rect s -1 -1 22 5 0)
                      (workbench-canvas-fill-rect s x 1 w 2 5)
                      (let ((expected (make-vector 57 0)))
                        (cl-loop for j from (max x 0) below (min (+ x w) 19)
                                 do (aset expected (+ j 19) 5)
                                 (aset expected (+ j 38) 5))
                        (should (equal pixels expected)))))))

(defconst test-canvas-draw--bdf
  "STARTFONT 2.1
FONTBOUNDINGBOX 4 4 0 -1
CHARS 3
STARTCHAR A
ENCODING 65
DWIDTH 4 0
BBX 4 4 0 -1
BITMAP
F0
90
F0
90
ENDCHAR
STARTCHAR question
ENCODING 63
DWIDTH 4 0
BBX 2 2 0 0
BITMAP
C0
C0
ENDCHAR
STARTCHAR wide
ENCODING 8000
DWIDTH 4 0
BBX 2 2 0 0
BITMAP
C0
C0
ENDCHAR
ENDFONT
"
  "A four pixel font with A and ?, plus a character the parser drops.")

(defun test-canvas-draw--font ()
  (workbench-canvas-parse-bdf test-canvas-draw--bdf))

(defun test-canvas-draw--row (surface y)
  "Return the pixels of row Y of SURFACE as a list."
  (let ((w (workbench-canvas-surface-width surface)))
    (cl-loop for x below w collect (aref (workbench-canvas-surface-vec surface) (+ x (* y w))))))

(ert-deftest canvas-draw/parse-bdf-reads-metrics-and-glyph-runs ()
  (let* ((font (test-canvas-draw--font))
         (glyph (gethash ?A (plist-get font :glyphs))))
    (should (= (plist-get font :height) 4))
    (should (= (aref glyph 0) 4))
    ;; Row 0 is one run of four pixels; row 1 is the two edge pixels.
    (should (equal (append (aref glyph 1) nil) '(0 0 4  1 0 1  1 3 1  2 0 4  3 0 1  3 3 1)))
    (should (gethash ?? (plist-get font :glyphs)))
    ;; Characters outside ASCII, Latin-1 and the kept punctuation are dropped.
    (should-not (gethash 8000 (plist-get font :glyphs)))))

(ert-deftest canvas-draw/text-width-uses-advances-and-the-question-mark-fallback ()
  (let ((font (test-canvas-draw--font)))
    (should (= (workbench-canvas-text-width font "AA") 8))
    (should (= (workbench-canvas-text-width font "AA" 2) 16))
    ;; A missing character is measured as `?'.
    (should (= (workbench-canvas-text-width font "Aé") 8))))

(ert-deftest canvas-draw/truncate-ends-with-an-ellipsis-that-fits ()
  (let ((font (test-canvas-draw--font)))
    (should (equal (workbench-canvas-truncate font "AAA" 12) "AAA"))
    (should (equal (workbench-canvas-truncate font "AAAA" 4) ""))
    (let ((cut (workbench-canvas-truncate font "AAAAAA" 14)))
      ;; Room for "..." (3 x ?) is 12, leaving 2 pixels, so no letter fits.
      (should (equal cut "..."))
      (should (<= (workbench-canvas-text-width font cut) 14)))
    (should (<= (workbench-canvas-text-width
                 font (workbench-canvas-truncate font "AAAAAAAAAA" 24) 1)
                24))))

(ert-deftest canvas-draw/wrap-breaks-at-spaces-and-marks-overflow ()
  (let ((font (test-canvas-draw--font)))
    (should (equal (workbench-canvas-wrap font "AA AA AA" 20 3) '("AA AA" "AA")))
    (let ((lines (workbench-canvas-wrap font "AA AA AA AA AA" 12 2)))
      (should (= (length lines) 2))
      (should (string-suffix-p "..." (cadr lines)))
      (should (<= (workbench-canvas-text-width font (cadr lines)) 12)))
    ;; A word wider than the line is split instead of overflowing.
    (should (cl-every (lambda (l) (<= (workbench-canvas-text-width font l) 8))
                      (workbench-canvas-wrap font "AAAAAAAA" 8 5)))))

(ert-deftest canvas-draw/board-fonts-are-proportional-and-blend-edges ()
  (dolist (name '(ui-12 ui-14 ui-15 ui-20 ui-24 ui-28 ui-30 ui-40))
    (let* ((font (workbench-canvas-font name))
           (surface (workbench-canvas-make-surface 120 70 #xFF000000)))
      (should (< (workbench-canvas-text-width font "iii")
                 (workbench-canvas-text-width font "WWW")))
      (should (gethash ?é (plist-get font :glyphs)))
      (should (gethash ?… (plist-get font :glyphs)))
      (workbench-canvas-draw-text surface font "Aé" 0 0 #xFFFFFFFF)
      (should (cl-loop for p across (workbench-canvas-surface-vec surface)
                       thereis (< #xFF000000 p #xFFFFFFFF))))))

(ert-deftest canvas-draw/fill-rect-clips-to-the-surface ()
  (let ((s (workbench-canvas-make-surface 4 3 0)))
    (workbench-canvas-fill-rect s -2 -1 4 3 7)
    (should (equal (test-canvas-draw--row s 0) '(7 7 0 0)))
    (should (equal (test-canvas-draw--row s 1) '(7 7 0 0)))
    (should (equal (test-canvas-draw--row s 2) '(0 0 0 0)))
    ;; Fully outside rectangles touch nothing.
    (workbench-canvas-fill-rect s 10 10 5 5 9)
    (workbench-canvas-fill-rect s 0 5 5 5 9)
    (should-not (cl-find 9 (workbench-canvas-surface-vec s)))
    (should (= (length (workbench-canvas-surface-vec s)) 12))))

(ert-deftest canvas-draw/stroke-and-round-rect-shape ()
  (let ((s (workbench-canvas-make-surface 6 6 0)))
    (workbench-canvas-stroke-rect s 0 0 6 6 1 5)
    (should (equal (test-canvas-draw--row s 0) '(5 5 5 5 5 5)))
    (should (equal (test-canvas-draw--row s 2) '(5 0 0 0 0 5))))
  (let ((s (workbench-canvas-make-surface 12 12 0)))
    (workbench-canvas-fill-round-rect s 0 0 12 12 4 1)
    (should (= (aref (workbench-canvas-surface-vec s) 0) 0))       ; corner cut
    (should (= (aref (workbench-canvas-surface-vec s) (+ 6 (* 6 12))) 1))
    (should (= (aref (workbench-canvas-surface-vec s) 6) 1))        ; edge middle
    ;; A border shows around the fill.
    (workbench-canvas-round-rect s 0 0 12 12 4 2 3 1)
    (should (= (aref (workbench-canvas-surface-vec s) 6) 3))
    (should (= (aref (workbench-canvas-surface-vec s) (+ 6 (* 6 12))) 2))))

(ert-deftest canvas-draw/mix-blends-each-channel ()
  (should (= (workbench-canvas-mix #xFF000000 #xFFFFFFFF 0.0) #xFF000000))
  (should (= (workbench-canvas-mix #xFF000000 #xFFFFFFFF 1.0) #xFFFFFFFF))
  (should (= (workbench-canvas-mix #xFF0000FF #xFFFF0000 0.5) #xFF800080)))

(ert-deftest canvas-draw/draw-text-paints-scales-and-clips ()
  (let ((font (test-canvas-draw--font)) (s (workbench-canvas-make-surface 16 8 0)))
    (should (= (workbench-canvas-draw-text s font "A" 1 1 9) 5))
    (should (equal (cl-subseq (test-canvas-draw--row s 1) 0 6) '(0 9 9 9 9 0)))
    (should (equal (cl-subseq (test-canvas-draw--row s 2) 0 6) '(0 9 0 0 9 0)))
    ;; Scale 2 doubles each pixel in both directions.
    (let ((big (workbench-canvas-make-surface 16 8 0)))
      (should (= (workbench-canvas-draw-text big font "A" 0 0 9 2) 8))
      (should (equal (cl-subseq (test-canvas-draw--row big 0) 0 9) '(9 9 9 9 9 9 9 9 0)))
      (should (equal (cl-subseq (test-canvas-draw--row big 1) 0 9) '(9 9 9 9 9 9 9 9 0))))
    ;; A clip box keeps text inside it, and drawing off the surface is harmless.
    (let ((clipped (workbench-canvas-make-surface 16 8 0)))
      (workbench-canvas-draw-text clipped font "AA" 0 0 9 1 '(0 0 6 1))
      (should (equal (cl-subseq (test-canvas-draw--row clipped 0) 0 8) '(9 9 9 9 9 9 0 0)))
      (should (equal (test-canvas-draw--row clipped 1) (make-list 16 0))))
    (workbench-canvas-draw-text s font "AAAA" 12 6 9)
    (workbench-canvas-draw-text s font "A" -10 -10 9)
    (should (= (length (workbench-canvas-surface-vec s)) 128))))

(ert-deftest canvas-draw/vendored-fonts-parse-with-glyphs-and-an-ellipsis ()
  (dolist (spec '((6x12 6 12) (8x16 8 16) (12x24 12 24)))
    (let ((font (workbench-canvas-font (car spec))))
      (should (= (plist-get font :width) (nth 1 spec)))
      (should (= (plist-get font :height) (nth 2 spec)))
      (should (gethash ?A (plist-get font :glyphs)))
      (should (= (workbench-canvas-text-width font "Hello") (* 5 (nth 1 spec))))
      ;; Characters the font lacks still measure as one cell.
      (should (= (workbench-canvas-text-width font "…") (nth 1 spec)))))
  (should (equal (workbench-canvas-truncate (workbench-canvas-font '8x16)
                                            "A long title that will not fit" 80)
                 "A long ti…"))
  (should (file-exists-p (expand-file-name "LICENSE" workbench-canvas-font-directory))))
