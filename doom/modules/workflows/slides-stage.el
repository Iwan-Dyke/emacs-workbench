;;; workflows/slides-stage.el --- Fit native images, captions and Canvas pages -*- lexical-binding: t; -*-

;; Raster pictures remain in Emacs's image decoder. A single adjacent
;; Canvas lays out the text. Never downsample the slide to a screenshot.
(require 'cl-lib)
(require 'face-remap)
(require 'image)
(require 'workbench-slides-content
         (expand-file-name "slides-content" (file-name-directory (macroexp-file-name))))
(require 'workbench-slides-typeset
         (expand-file-name "slides-typeset" (file-name-directory (macroexp-file-name))))
(require 'workbench-canvas-type
         (expand-file-name "../tools/canvas-type" (file-name-directory (macroexp-file-name))))
(declare-function image-size "ext:image.c" (spec &optional pixels frame) t)
(declare-function image-flush "ext:image.c" (spec &optional frame) t)

;; Opening an exported picture or viewing a PowerPoint raster does not need
;; the authored Canvas layouts, outline artwork or chart library.
(autoload 'workbench-slides--paint
  (expand-file-name "slides-canvas" (file-name-directory load-file-name)))

(defvar-local workbench-slides--media nil
  "Face remapping cookie and native image specs of the displayed page only.")

(defun workbench-slides--release-media ()
  "Release just the displayed picture cells, also on blackout and resize."
  (when workbench-slides--media
    (when-let* ((cookie (car workbench-slides--media))) (face-remap-remove-relative cookie))
    (dolist (spec (cdr workbench-slides--media)) (image-flush spec t))
    (setq workbench-slides--media nil)))

(defun workbench-slides--native-reading (page geometry &optional pictures)
  "Set the native text of PAGE for a graphical preview at GEOMETRY.
Keep any PICTURES under the same owner as the page colours.
Use Emacs's own font fallback for Unicode. Keep every character selectable,
including on dense pages where the user will need to scroll."
  (pcase-let* ((`(,width ,height . ,_) geometry)
               (colours (workbench-slides--palette page))
               (hex (lambda (key) (format "#%06x" (logand #xffffff (plist-get colours key)))))
               (margin (max 8 (/ width 16)))
               (pixels (min 44.0 (/ width 34.0)
                            (sqrt (/ (* 1.1 width height) (max 1 (buffer-size))))))
               (scale (max 1.0 (/ pixels (max 1 (frame-char-height)))))
               (indent (propertize " " 'display `(space :width (,margin))))
               (top (min (/ height 4) (* 2 margin))))
    (setq workbench-slides--media
          (cons (face-remap-add-relative 'default :foreground (funcall hex :fg)
                                         :background (funcall hex :bg)) pictures))
    (add-face-text-property (point-min) (point-max)
                            (if (or (plist-get page :code) (plist-get page :blocks))
                                `(:height ,scale)
                              `(:height ,scale :inherit variable-pitch)) t)
    (add-text-properties (point-min) (point-max)
                         (list 'line-prefix indent 'wrap-prefix indent
                               'line-spacing (min 14 (/ height 72))))
    (put-text-property (point-min) (1+ (point-min)) 'line-prefix
                       (propertize " " 'display
                                   `(space :width (,margin) :height (,top) :ascent 100)))))

(defun workbench-slides--media-caption (surface page scale compact)
  "Draw PAGE's complete title and paragraphs on SURFACE at SCALE, or decline."
  (catch 'text
    (let* ((title-size (if compact 38 50))
           (size (if compact 25 31))
           (brush (workbench-canvas-make-brush
                   :surface surface :colours (workbench-slides--palette page) :scale scale
                   :fonts (list (workbench-canvas-outline-face (* scale title-size) 'bold)
                                (workbench-canvas-outline-face (* scale size)))))
           (width (- (/ (workbench-canvas-surface-width surface) scale) 64))
           (height (/ (workbench-canvas-surface-height surface) scale))
           (title (plist-get page :title))
           (body (or (plist-get page :display-body) (plist-get page :body)))
           (head (workbench-slides--balance brush 0 title width))
           (rows (cl-loop for line in (split-string body "\n" t "[ \t]+")
                          for bullet = (string-match (rx bos (any "-*+•") (+ blank)) line)
                          for words = (if bullet (substring line (match-end 0)) line)
                          collect (cons bullet (workbench-slides--lines
                                                brush 1 words (- width (if bullet 28 0))))))
           (heading (+ title-size 10))
           (leading (+ size 13))
           (space (+ (* heading (length head))
                     (if rows (+ 24 (cl-loop for row in rows
                                            sum (+ 10 (* leading (length (cdr row)))))) 0)))
           (y (/ (- height space) 2)))
      (when (or (< y 10) (not head)) (throw 'text nil))
      (dolist (line head)
        (workbench-canvas-label-at brush 0 line 32 (+ y (/ heading 2)) width :fg)
        (cl-incf y heading))
      (when rows
        (workbench-canvas-box brush 32 (+ y 12) 68 4 :accent)
        (cl-incf y 24)
        (dolist (row rows)
          (cl-incf y 10)
          (let ((indent (if (car row) 28 0)))
            (when (car row) (workbench-canvas-disc brush 40 (+ y (/ leading 2)) 5 :blue))
            (dolist (line (cdr row))
              (workbench-canvas-label-at brush 1 line (+ 32 indent) (+ y (/ leading 2))
                                         (- width indent) :muted)
              (cl-incf y leading)))))
      t)))

(defun workbench-slides--unit (width height &optional page-height)
  "Fit a 1280-wide page in WIDTH and HEIGHT within the 4K backing budget."
  (min 240 (/ width 16) (/ (* (min 2160 height) 80) (or page-height 720))))

(defun workbench-slides--media-layout (page width height)
  "Fit PAGE inside WIDTH and HEIGHT. Return caption and picture cell dimensions.
Use columns for a single image with prose and a grid for several pictures."
  (let* ((design (or (plist-get page :pageHeight) 720))
         (unit (max 1 (workbench-slides--unit width height design)))
         (w (* unit 16)) (h (/ (* unit design) 80))
         (count (length (plist-get page :pictures)))
         (cols (min count 2)) (rows (ceiling count 2))
         (words (not (string-blank-p (plist-get page :body))))
         (side (and (= count 1) (not (plist-get page :pictureOnly))
                    (or words (member (plist-get page :layout) '("image-left" "image-right")))))
         (cw (if side (floor (* w 0.44)) w))
         (ch (cond ((plist-get page :pictureOnly) 0) (side h)
                   (words (/ h 3)) (t (/ h 6)))))
    (list :width w :height h :side side :caption-width cw :caption-height ch
          :columns cols :cell-width (/ (- w (if side cw 0)) cols)
          :cell-height (/ (- h (if side 0 ch)) rows))))

(defun workbench-slides--native-image (file width height)
  "Decode a PNG or JPEG within WIDTH and HEIGHT without changing its aspect."
  (create-image file (if (equal "png" (downcase (file-name-extension file))) 'png 'jpeg)
                nil :scale 1 :max-width width :max-height height :transform-smoothing t))

(defun workbench-slides--media-image (file w h side)
  "Centre FILE in a W by H pixel cell, optionally at the SIDE of a caption."
  (when (and (> w 20) (> h 20) (file-regular-p file) (not (file-symlink-p file)))
    (let* ((image (workbench-slides--native-image file (- w 16) (- h 16)))
           (size (and image (image-size image t))))
      (when size (image-flush image t))
      (when (and size (< 0 (car size) w) (< 0 (cdr size) h))
        ;; Alongside the caption the common 50% baseline centres both
        ;; images. Emacs counts only one vertical margin in its ascent.
        (setf (image-property image :ascent) 50
              (image-property image :margin)
              (cons (/ (- w (car size)) 2) (if side 0 (/ (- h (cdr size)) 2))))
        image))))

(defun workbench-slides--media-panel (page layout density previous)
  "Paint the caption of PAGE if it fits, keeping PREVIOUS's private Canvas."
  (let* ((width (plist-get layout :caption-width))
         (height (plist-get layout :caption-height))
         (total (plist-get layout :width))
         (k (if (and (eql density 2) (<= total 1920) (<= height 1080)) 2 1)))
    (when (and (> height 0) (>= total workbench-slides--minimum-page-width)
               (cl-every (lambda (win) (workbench-canvas-available-p (window-frame win)))
                         (get-buffer-window-list (current-buffer) nil 'visible)))
      (let* ((image (workbench-canvas-image previous width height k (= k 2)))
             (surface (workbench-canvas-image-surface image (plist-get (workbench-slides--palette page) :bg)))
             (scale (/ (* total k) 1280.0)))
        (when (or (workbench-slides--media-caption surface page scale nil)
                  (workbench-slides--media-caption surface page scale t))
          (setf (image-property image :ascent) 50)
          image)))))

(defun workbench-slides--show-media (page text geometry previous)
  "Show PAGE at GEOMETRY with TEXT retained beneath the caption or as native text.
Return the displayed Canvas or native image. Reuse PREVIOUS on resize."
  (pcase-let* ((`(,w ,h . ,rest) geometry)
               (layout (workbench-slides--media-layout page w h))
               (panel (workbench-slides--media-panel page layout (car rest) previous))
               (native (not (or panel (plist-get page :pictureOnly))))
               (side (and panel (plist-get layout :side)))
               (left (and side (equal (plist-get page :layout) "image-left")))
               (cols (plist-get layout :columns))
               (width (if native (/ w cols) (plist-get layout :cell-width)))
               (height (if native (/ h (if (<= (length (plist-get page :pictures)) 2) 2 4))
                         (plist-get layout :cell-height)))
               (paths (plist-get page :pictures))
               (pictures (cl-loop for path in paths
                                  for img = (ignore-errors
                                              (workbench-slides--media-image path width height side))
                                  when img collect img))
               (missing (- (length paths) (length pictures)))
               (x (if native 0 (/ (- w (plist-get layout :width)) 2)))
               (y (if native 0 (/ (- h (plist-get layout :height)) 2))))
    (when pictures
      (when (> missing 0)
        ;; Never silently drop one picture from a comparison. Keep the
        ;; remaining pictures with the complete, scrollable text.
        (setq panel nil native t side nil left nil x 0 y 0))
      (atomic-change-group
        (when (> y (frame-char-height))
          (insert (propertize " " 'display `(space :height (,y))) "\n"))
        (when native (insert text "\n\n"))
        (when (> missing 0)
          (insert (propertize (format "Pictures unavailable   %d\n" missing) 'face 'warning)))
        (when (> x 0) (insert (propertize " " 'display `(space :width (,x)))))
        (when (and panel (not left))
          (workbench-canvas-insert panel text 'pointer 'arrow))
        (cl-loop for image in pictures for i from 0 do
                 (when (and (zerop (% i cols)) (or (> i 0) (and panel (not side))))
                   (insert "\n")
                   (when (> x 0) (insert (propertize " " 'display `(space :width (,x))))))
                 (insert (propertize " " 'display image 'rear-nonsticky t)))
        (when left (workbench-canvas-insert panel text 'pointer 'arrow)))
      ;; Match the gutters to the painted caption, including on light themes.
      ;; The viewer's normal theme returns with the last picture.
      (if native
          ;; Prefix only the caption. Indenting the images would clip their right edge.
          (save-restriction
            (narrow-to-region (point-min) (+ (point-min) (length text)))
            (workbench-slides--native-reading page geometry pictures))
        (let* ((bg (format "#%06x" (logand #xffffff (plist-get (workbench-slides--palette page) :bg))))
               (cookie (when panel (face-remap-add-relative 'default :background bg))))
          (setq workbench-slides--media (cons cookie pictures))))
      (or panel (car pictures)))))

(defun workbench-slides--canvas (width height &optional density previous page-height)
  "Fit a private Canvas in WIDTH and HEIGHT. Default to a 16:9 page."
  (let* ((unit (workbench-slides--unit width height page-height))
         (w (* unit 16)) (h (/ (* unit (or page-height 720)) 80)))
    (when (>= w workbench-slides--minimum-page-width)
      (if (and (eql density 2) (<= w 1920) (<= h 1080))
          (workbench-canvas-image previous w h 2 t)
        (workbench-canvas-image previous w h)))))

(defun workbench-slides--place (image text width height)
  "Centre IMAGE over its alternate TEXT within WIDTH and HEIGHT."
  (when image
    (let* ((size (image-size image t))
           (x (/ (- width (car size)) 2)) (y (/ (- height (cdr size)) 2)))
      (when (and (>= x 0) (>= y 0))
        (atomic-change-group
          (when (> y (frame-char-height))
            (insert (propertize " " 'display `(space :height (,y))) "\n"))
          (when (> x 0) (insert (propertize " " 'display `(space :width (,x)))))
          (if (eq (plist-get (cdr image) :type) 'canvas)
              (workbench-canvas-insert image text 'pointer 'arrow)
            (insert (propertize text 'display image 'rear-nonsticky t))))
        image))))

(defun workbench-slides--show (deck index text geometry previous)
  "Place DECK's slide INDEX over TEXT at GEOMETRY, reusing PREVIOUS.
Return nil without partial artwork when a layout or image cannot be drawn."
  (pcase-let* ((`(,width ,height . ,rest) geometry)
               (page (aref (plist-get deck :slides) index))
               (file (plist-get page :image)))
    (condition-case nil
        (cond
         ((plist-get page :pictures) (workbench-slides--show-media page text geometry previous))
         (file (workbench-slides--place (workbench-slides--native-image file width height)
                                        text width height))
         (t (when-let* ((image (workbench-slides--canvas width height (car rest) previous
                                                         (plist-get page :pageHeight)))
                        ((workbench-slides--paint (workbench-canvas-image-surface image) deck index)))
              (workbench-slides--place image text width height))))
      (error nil))))

(provide 'workbench-slides-stage)
;;; slides-stage.el ends here
