# Build a Canvas view

[Canvas Draw](../doom/modules/tools/canvas-draw.el) paints ARGB pixels.
[Canvas UI](../doom/modules/tools/canvas-ui.el) manages the Emacs image,
display density, fonts and resize callbacks. Workbench loads both before
the workflows. From a standalone Doom workflow, use
`(unless (featurep 'workbench-canvas-ui) (load! "../tools/canvas-ui"))`.
Keep the data and controls in the workflow that owns the view.

## Paint and display

This example inserts a progress bar with a readable text equivalent.
Call it from a render function after clearing the old view in a writable
buffer. Each buffer publishes one private Canvas, shared by its windows.
Keep the reusable image in a buffer-local variable.

```elisp
(defvar-local workbench-example--image nil)

(defun workbench-example--paint (surface)
  (workbench-canvas-fill-rect surface 0 0 180 12 #xff69d7cd))

(defun workbench-example--insert ()
  (let ((text "3 of 4 complete"))
    (if (and (workbench-canvas-available-p) (>= (window-body-width nil t) 248))
        (progn
          (setq workbench-example--image
                (workbench-canvas-image workbench-example--image 240 12))
          (workbench-example--paint
           (workbench-canvas-image-surface workbench-example--image #xff2b405b))
          (workbench-canvas-insert workbench-example--image text))
      (workbench-canvas-release)
      (setq workbench-example--image nil)
      (insert text))))
```

- Pass logical dimensions to `workbench-canvas-image`. The optional fourth
  argument is the backing density from `workbench-canvas-pixel-scale`.
  For one image shared by several windows, use `workbench-canvas-common-scale`
  with the visible windows. Fit the smallest viewport and keep meaningful
  alternate text for terminals.
  A fifth argument of `t` enables transform smoothing for dense artwork.
  Equal dimensions, density and smoothing reuse the original image.
- `workbench-canvas-image-surface` wraps its pixels without a copy. Supply a
  background for a full redraw or omit it to retain previous pixels.
- For scaled layouts, give `workbench-canvas-make-brush` a surface, scale,
  colour plist and list of faces. Use `workbench-canvas-face` for a requested
  size in backing pixels. `workbench-canvas-box` and `workbench-canvas-label-at`
  take design coordinates. The [slide painter](../doom/modules/workflows/slides-canvas.el)
  shows a complete example.
- `workbench-canvas-insert` refreshes once and applies the original image to
  the alternate text. Extra arguments are text properties such as `keymap`
  and `pointer`. For an in-place update of an already displayed image, paint
  its surface and call `(workbench-canvas-refresh image)` once.
- Replacing an image, killing the buffer or changing major mode evicts
  that private image. When switching to native text or a file image in
  the same buffer, call `workbench-canvas-release` and drop the old spec.
  Erasing the display property alone leaves backing pixels in the Emacs
  image cache. Keep shared artwork and thumbnail caches separate.
- Use `workbench-panel-clear` when a dashboard changes to a native detail
  view. It releases the image, margins and click targets together.
- Register `(workbench-canvas-watch redraw changed-p)` in the view's mode.
  The check takes a live window. The redraw function takes no arguments and
  uses cached data. `workbench-canvas-redraw` requests an immediate repaint.
- For a Canvas header above a native table or list, pass `t` as the fourth
  argument to [`workbench-panel-insert`](../doom/modules/workflows/dashboard-canvas.el).
  Measure rows with `workbench-panel-columns` **after** insertion. The header
  and rows fill the pane with up to two columns of padding on each side.
  When the same buffer appears in two windows, both fit the narrower one.
  An optional column limit applies only to the text fallback.

Test the painter with `workbench-canvas-make-surface` in batch Emacs.
Use `just test` for the unit suite and `just test-behaviour personal` to
check real image display, resize and keyboard integration in Doom.

## Scalable drawing

Load [Canvas Type](../doom/modules/tools/canvas-type.el) for exact-size
outline faces and [Canvas Path](../doom/modules/tools/canvas-path.el)
for shapes. Type loads Path. Both use the same surface, brush and clipped
ARGB drawing routines as the dashboards. No font lookup or web service
is needed. This example draws in a 640 × 360 design space on a surface
of the same aspect ratio.

```elisp
(unless (featurep 'workbench-canvas-type) (load! "../tools/canvas-type"))

(defun my-canvas-caption (surface)
  (let* ((scale (/ (workbench-canvas-surface-width surface) 640.0))
         (brush (workbench-canvas-make-brush
                 :surface surface :scale scale
                 :colours '(:bg #xff0b1729 :ink #xfffff6e6 :mark #xff69d7cd)
                 :fonts (list (workbench-canvas-outline-face (* 42 scale) 'bold)))))
    (workbench-canvas-gradient brush 0 0 640 360 #xff0b1729 #xff194562)
    (workbench-canvas-path brush :mark
      [[48 204] [96 80 144 204] [96 178 48 204]])
    (workbench-canvas-segment brush 96 184 96 224 4 :mark)
    (workbench-canvas-disc brush 96 224 6 :ink)
    (workbench-canvas-label-at brush 0 "Read → Publish" 174 182 430 :ink)))
```

- Faces take **backing pixels per em**. Choose `regular`, `bold` or `mono`.
  Measure with `workbench-canvas-measure`. Outline metrics are available
  before drawing. Coverage is computed on first use of each character.
  A shared cache holds at most twelve size and style pairs.
- A path takes one or more closed contours. Start with `[x y]`, then use
  `[x y]` for a line or `[control-x control-y x y]` for a quadratic curve.
  Coordinates are absolute. Nested contours cut holes using the even-odd
  rule. Each paint call uses one opaque ARGB integer or palette keyword.
- Segments have flat ends. Put discs on the endpoints for round caps.
  Gradients take two opaque ARGB integers and run from top to bottom.
  See [the slide artwork](../doom/modules/workflows/slides-art.el) for
  layered illustrations and [the charts](../doom/modules/workflows/slides-charts.el)
  for a labelled line series.
- To save an opaque surface, load `../tools/canvas-png` and call
  `(workbench-canvas-write-png surface new-local-file)`. It supports
  sizes up to 3840 × 2160, refuses existing paths and uses a local
  [Python 3 standard library encoder](../tools/canvas_png.py). Only
  dimensions and RGB rows go to the encoder. Display has no such dependency.
