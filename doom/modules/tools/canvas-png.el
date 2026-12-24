;;; tools/canvas-png.el --- Optional local export of opaque Canvas pixels -*- lexical-binding: t; -*-

(unless (featurep 'workbench-canvas-draw) (load! "canvas-draw"))
(declare-function workbench-canvas-surface-width "canvas-draw" (surface) t)
(declare-function workbench-canvas-surface-height "canvas-draw" (surface) t)
(declare-function workbench-canvas-surface-vec "canvas-draw" (surface) t)

(defconst workbench-canvas--png-script
  (expand-file-name "../../../tools/canvas_png.py" (file-name-directory (file-truename load-file-name))))

(defun workbench-canvas--insert-rgb (pixels width height)
  "Append opaque RGB rows from PIXELS to the current unibyte buffer."
  (let ((row (make-string (* width 3) 0)) (i 0))
    (dotimes (_ height)
      (let ((j 0))
        (while (< j (length row))
          (let ((pixel (aref pixels i)))
            (aset row j (logand (ash pixel -16) 255))
            (aset row (1+ j) (logand (ash pixel -8) 255))
            (aset row (+ j 2) (logand pixel 255)))
          (setq j (+ j 3) i (1+ i))))
      (insert row))))

(unless (compiled-function-p (symbol-function 'workbench-canvas--insert-rgb))
  (byte-compile 'workbench-canvas--insert-rgb))

(defun workbench-canvas-write-png (surface file)
  "Write opaque pixels from SURFACE to a new local PNG FILE, up to 4K.
Only RGB bytes, width and height go to the isolated standard library encoder."
  (let ((file (expand-file-name file))
        (python (executable-find "python3"))
        (width (workbench-canvas-surface-width surface))
        (height (workbench-canvas-surface-height surface)))
    (unless (and python (file-readable-p workbench-canvas--png-script))
      (user-error "PNG export requires Python 3 and Workbench's tools/canvas_png.py"))
    (when (or (file-remote-p file) (file-exists-p file) (file-symlink-p file))
      (user-error "Choose a new local PNG file"))
    (unless (and (<= 1 width 3840) (<= 1 height 2160))
      (user-error "PNG export supports up to 3840 × 2160"))
    (with-temp-buffer
      (set-buffer-multibyte nil)
      (let ((default-directory (file-name-directory workbench-canvas--png-script))
            (coding-system-for-write 'no-conversion)
            (coding-system-for-read 'no-conversion))
        (workbench-canvas--insert-rgb (workbench-canvas-surface-vec surface) width height)
        (unless (and (equal 0 (call-process-region
                               (point-min) (point-max) python t t nil
                               "-I" "-S" workbench-canvas--png-script
                               (number-to-string width) (number-to-string height)))
                     (equal (buffer-substring (point-min) (min (point-max) 9)) "\211PNG\r\n\032\n"))
          (error "PNG encoder failed"))
        (write-region (point-min) (point-max) file nil 'silent nil 'excl)))))

(provide 'workbench-canvas-png)
;;; canvas-png.el ends here
