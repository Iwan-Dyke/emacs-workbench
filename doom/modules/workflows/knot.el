;;; workflows/knot.el --- Optional owner-local knowledge workspace -*- lexical-binding: t; -*-

(declare-function workbench-knot--open "knot-workspace")

(require 'workbench-knot-config
         (expand-file-name "knot-config" (file-name-directory (macroexp-file-name))))

(defun workbench/open-knot ()
  "Open the KNOT workspace, leaving note bodies in normal editor buffers."
  (interactive)
  (let ((configuration (workbench-knot--configuration)))
    (unless (fboundp '+workspace-switch) (user-error "Enable Doom workspaces"))
    (require 'workbench-knot-workspace
             (expand-file-name "knot-workspace" workbench-knot--directory))
    (workbench-knot--open configuration)))
