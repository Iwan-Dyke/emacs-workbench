;;; slides-export.el --- Publish a complete native deck as PNG files -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'workbench-canvas-png
         (expand-file-name "../tools/canvas-png" (file-name-directory (macroexp-file-name))))
(require 'workbench-slides-canvas
         (expand-file-name "slides-canvas" (file-name-directory (macroexp-file-name))))

(defun workbench-slides--export-deck (deck directory ultra verify)
  "Publish DECK into a new local DIRECTORY in HD, or 4K if ULTRA.
VERIFY must signal if the source becomes invalid. Check it before rendering
and again before publishing. A single surface serves all pages."
  (funcall verify)
  (let* ((target (directory-file-name (expand-file-name directory)))
         (parent (file-name-directory target))
         (pages (plist-get deck :slides))
         (width (if ultra 3840 1920)) (height (if ultra 2160 1080)))
    (when (or (file-remote-p target) (file-exists-p target) (file-symlink-p target)
              (not (file-directory-p parent)))
      (user-error "Choose a new local folder inside an existing directory"))
    ;; Do not silently export a placeholder, omit a picture or paint the
    ;; remaining text as if it were the whole slide.
    (cl-loop for page across pages for n from 1
             when (plist-get page :notice)
             do (user-error "Slide %d is simplified (%s). Use Slidev for a complete export"
                            n (plist-get page :notice))
             when (or (plist-get page :image) (plist-get page :pictures))
             do (user-error "Slide %d contains an image. Keep the originals or export with Slidev" n))
    (let ((surface (workbench-canvas-make-surface width height))
          (stage (make-temp-file (expand-file-name ".slides-" parent) t)))
      (unwind-protect
          (progn
            (dotimes (i (length pages))
              (message "Rendering slide %d of %d" (1+ i) (length pages))
              (unless (workbench-slides--paint surface deck i)
                (user-error "Slide %d needs text fallback. Simplify it before exporting" (1+ i)))
              (workbench-canvas-write-png surface (expand-file-name (format "%03d.png" (1+ i)) stage)))
            (funcall verify)
            (rename-file stage target)
            (setq stage nil)
            (message "Exported %d slides at %d × %d" (length pages) width height)
            target)
        (when stage (delete-directory stage t))))))

(provide 'workbench-slides-export)
;;; slides-export.el ends here
