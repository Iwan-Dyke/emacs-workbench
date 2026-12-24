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
buffer. Give each independent image its own buffer-local variable.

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
      (insert text))))
```

- Pass logical dimensions to `workbench-canvas-image`. The optional fourth
  argument is the backing density from `workbench-canvas-pixel-scale`.
  The same dimensions and density reuse the original image.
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
  its surface and call `(canvas-refresh image t)` once.
- Register `(workbench-canvas-watch redraw changed-p)` in the view's mode.
  The check takes a live window. The redraw function takes no arguments and
  uses cached data. `workbench-canvas-redraw` requests an immediate repaint.

Test the painter with `workbench-canvas-make-surface` in batch Emacs.
Use `just test` for the unit suite and `just test-behaviour personal` to
check real image display, resize and keyboard integration in Doom.
