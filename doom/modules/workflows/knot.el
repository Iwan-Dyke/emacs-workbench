;;; workflows/knot.el --- Optional owner-local knowledge workspace -*- lexical-binding: t; -*-

(declare-function workbench-knot--open "knot-workspace")

(load! "knot-config")
(declare-function workbench-knot--configuration "knot-config")
(defconst workbench-knot--directory (file-name-directory (file-truename load-file-name)))

(defun workbench/open-knot ()
  "Open the KNOT workspace, leaving note bodies in normal editor buffers."
  (interactive)
  (let ((configuration (workbench-knot--configuration)))
    (unless (fboundp '+workspace-switch) (user-error "Enable Doom workspaces"))
    (unless (featurep 'workbench-knot-workspace)
      (dolist (name '("knot-data" "knot-graph" "knot-reader" "knot-ui" "knot-workspace"))
        (load (expand-file-name name workbench-knot--directory) nil t)))
    (workbench-knot--open configuration)))
