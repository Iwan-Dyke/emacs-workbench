;;; tools/git.el -*- lexical-binding: t; -*-

(require 'seq)
(require 'workbench-popup)
(declare-function workbench--project-root "../tools/files")
(declare-function magit-status "ext:magit-status")
(declare-function magit-refresh "ext:magit-mode")

;; Popup magit — workspace-scoped, using shared popup infrastructure.
;;
;; Each Doom workspace gets its own magit-status buffer and saved window
;; config. Toggle saves the current layout, takes over the frame with
;; magit-status at the project root, and restores on dismiss.

(defun workbench--popup-magit-buffer ()
  "Return the live magit-status buffer for the current workspace, or nil."
  (let ((buf (gethash (workbench-popup-key) workbench--popup-magit-buffers)))
    (when (buffer-live-p buf)
      buf)))

(defun workbench--popup-magit-showing-p ()
  "Return the visible Magit status buffer in this frame, or nil."
  (seq-some (lambda (win)
              (with-current-buffer (window-buffer win)
                (and (derived-mode-p 'magit-status-mode) (current-buffer))))
            (window-list)))

(defun workbench/toggle-popup-magit ()
  "Toggle a full-frame magit-status scoped to the current workspace.
Each workspace maintains its own magit buffer and layout state independently.
On dismiss, selects the primary editing window."
  (interactive)
  (unless (fboundp 'magit-status)
    (user-error "Magit is not available"))
  (let ((key (workbench-popup-key))
        (visible (workbench--popup-magit-showing-p)))
    (if (or (gethash key workbench--popup-magit-configs) visible)
        ;; Hide — delegate to shared popup infrastructure
        (workbench-popup-hide workbench--popup-magit-configs
                              (or visible (workbench--popup-magit-buffer)))
      (let ((root (workbench--project-root))
            (existing (workbench--popup-magit-buffer)))
        (workbench-popup-show
         workbench--popup-magit-configs
         (lambda ()
           ;; Repos can open several checkouts from a single workspace.
           (if (and existing
                    (file-equal-p root (buffer-local-value 'default-directory existing)))
               (progn
                 (switch-to-buffer existing)
                 (magit-refresh))
             (magit-status root)
             (puthash key (current-buffer) workbench--popup-magit-buffers))))))))

(defun workbench--popup-magit-clear-stale (&rest _)
  "Discard stale popup Magit state when the workspace layout changes."
  (workbench-popup-clear-stale workbench--popup-magit-configs
                               #'workbench--popup-magit-showing-p
                               workbench--popup-magit-buffers))

(add-hook 'persp-activated-functions #'workbench--popup-magit-clear-stale)

(provide 'workbench-git)
