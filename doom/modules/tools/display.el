;;; tools/display.el -*- lexical-binding: t; -*-

;; Shared window handling and rendering for Workbench views.

(defun workbench-call-with-window-recovery (function &rest args)
  "Call FUNCTION with ARGS and keep its layout only when it finishes.
Restore the current frame on errors and quits, then propagate the signal."
  (let ((original (current-window-configuration))
        finished)
    (unwind-protect
        (prog1 (apply function args) (setq finished t))
      (unless finished
        (set-window-configuration original)))))

(defvar-local workbench--view-mode nil
  "Dashboard mode that owns a view while its initial content is loading.")

(defun workbench-view-buffer (name mode)
  "Claim an empty buffer for MODE or reuse a matching dashboard named NAME.
Never erase files, running processes or other buffers that happen to
share a Workbench name."
  (with-current-buffer (get-buffer-create name)
    (unless (and (not buffer-file-name) (not (get-buffer-process (current-buffer)))
                 (or (derived-mode-p mode)
                     (eq mode workbench--view-mode)
                     (and (eq major-mode 'fundamental-mode)
                          (zerop (buffer-size)) (not (buffer-modified-p)))))
      (user-error "Buffer %s is in use. Rename it before opening the dashboard" name))
    (setq workbench--view-mode mode)
    (current-buffer)))

(defun workbench-view-window (buffer)
  "Return the narrowest visible window displaying BUFFER.
A single rendered buffer can be on screen in multiple client frames.
Fall back to the selected window while preparing a hidden view."
  (let (smallest)
    (dolist (window (get-buffer-window-list buffer nil 'visible))
      (when (or (not smallest)
                (< (window-body-width window t) (window-body-width smallest t)))
        (setq smallest window)))
    (or smallest (selected-window))))

(defun workbench-icon (fn name &optional face)
  "Call nerd-icons FN with NAME and FACE, or return an empty string.
FACE is applied via `propertize' after the icon is generated."
  (if (fboundp fn)
      (let ((icon (funcall fn name)))
        (if face (propertize icon 'face face) icon))
    ""))

(defun workbench-insert-groups (groups &optional width)
  "Wrap non-nil GROUPS as units in WIDTH columns, defaulting to the window.
Each group includes its own label and optional icon or shortcut."
  (let ((available (or width (- (window-body-width) 2)))
        (used 0))
    (dolist (group groups)
      (when group
        ;; Icon fonts can consume more space than their character width.
        (let ((size (+ 2 (if (display-graphic-p)
                             (ceiling (string-pixel-width group) (frame-char-width))
                           (string-width group)))))
          (when (and (> used 0) (> (+ used size) available))
            (insert "\n")
            (setq used 0))
          (insert "  " group)
          (setq used (+ used size)))))
    (insert "\n")))

(provide 'workbench-display)
;;; tools/display.el ends here
