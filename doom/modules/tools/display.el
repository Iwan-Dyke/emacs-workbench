;;; tools/display.el -*- lexical-binding: t; -*-

;; Shared text rendering for the command centre, project dashboard and Repos.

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
