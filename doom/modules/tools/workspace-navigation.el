;;; workspace-navigation.el --- Frame-local workspace return paths -*- lexical-binding: t; -*-

(require 'cl-lib)
(defvar +workspaces-main)
(defvar workbench--startup-origin nil
  "Workspace to return to from tools opened during startup preparation.")
(defvar workbench-workspace-home-function nil
  "Command installed by the session to return to this profile's home.")
(declare-function workbench-workspace-name "../system/workspace-registry")

(defun workbench-workspace--switch (name &optional create)
  "Switch to NAME and route subsequent commands to the restored pane.
Persp can restore the window inside `save-current-buffer'.  Follow it
only for an action in that window, leaving background callers alone."
  (let ((follow (eq (current-buffer) (window-buffer))))
    (prog1 (+workspace-switch name create)
      (when follow (set-buffer (window-buffer))))))

(defun workbench-workspace-enter (destination)
  "Switch to DESTINATION and remember the caller on this frame.
Return t when switching. Re-entering a workspace never records itself."
  (let* ((frame (selected-frame))
         (current (+workspace-current-name))
         (origin (or workbench--startup-origin current)))
    (unless (equal current destination)
      (workbench-workspace--switch destination t)
      (let ((routes (frame-parameter frame 'workbench-workspace-returns)))
        (set-frame-parameter
         frame 'workbench-workspace-returns
         (cons (cons destination origin)
               (cl-remove destination routes :key #'car :test #'equal))))
      t)))

(defun workbench-workspace-return (destination)
  "Return from DESTINATION to its last live caller on the selected frame."
  (let ((origin (cdr (assoc destination (frame-parameter nil 'workbench-workspace-returns)))))
    (cond ((and origin (not (equal origin destination)) (+workspace-exists-p origin))
           (workbench-workspace--switch origin))
          (workbench-workspace-home-function (funcall workbench-workspace-home-function))
          (t (workbench-workspace--switch +workspaces-main t)))))

(defun workbench-workspace-leave-view (id)
  "Leave ID without burying its dashboard in an otherwise empty tab.
Preserve ordinary `quit-window' behaviour for an embedded view."
  (let ((name (workbench-workspace-name id)))
    (if (equal (+workspace-current-name) name)
        (workbench-workspace-return name)
      (quit-window))))

(defun workbench-workspace-update-routes (old new)
  "Update each frame after a rename from OLD to NEW or a deletion (nil NEW).
A new workspace with the deleted name must not inherit an earlier route."
  (dolist (frame (frame-list))
    (when-let* ((routes (frame-parameter frame 'workbench-workspace-returns)))
      (set-frame-parameter
       frame 'workbench-workspace-returns
       (cl-loop for (destination . origin) in routes
                for target = (if (equal destination old) new destination)
                for source = (if (equal origin old) new origin)
                when (and target source) collect (cons target source))))))

(provide 'workbench-workspace-navigation)
;;; workspace-navigation.el ends here
