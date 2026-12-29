;;; tools/git.el -*- lexical-binding: t; -*-

(require 'seq)
(require 'workbench-popup)
(declare-function workbench--project-root "../tools/files")
(declare-function magit-status "ext:magit-status")

(defun workbench--popup-magit-showing-p ()
  "Return the visible Magit status buffer in this frame, or nil."
  (seq-some (lambda (win)
              (with-current-buffer (window-buffer win)
                (and (derived-mode-p 'magit-status-mode) (current-buffer))))
            (window-list)))

(defun workbench/toggle-popup-magit ()
  "Toggle Magit status, saving this workspace's layout on the current frame."
  (interactive)
  (let ((visible (workbench--popup-magit-showing-p)))
    (if (or visible (gethash (workbench-popup-key) workbench--popup-magit-configs))
        (workbench-popup-hide workbench--popup-magit-configs visible)
      (unless (fboundp 'magit-status)
        (user-error "Magit is not available"))
      (let ((root (workbench--project-root)))
        (workbench-popup-show
         workbench--popup-magit-configs
         (lambda ()
           ;; Magit finds and refreshes the unlocked status buffer by checkout.
           ;; Declining repository creation returns normally without showing it.
           (magit-status root)
           (or (workbench--popup-magit-showing-p)
               (user-error "Magit status did not open"))))))))

(defun workbench--popup-magit-clear-stale (&rest _)
  "Discard a saved layout when Magit is no longer visible."
  (workbench-popup-clear-stale workbench--popup-magit-configs #'workbench--popup-magit-showing-p))

(add-hook 'persp-activated-functions #'workbench--popup-magit-clear-stale)

(provide 'workbench-git)
