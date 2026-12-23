;;; workflows/knot.el --- Optional owner-local knowledge workspace -*- lexical-binding: t; -*-

(require 'cl-lib)
(defvar workbench-knot-profiles nil
  "Explicit (PROFILE DATASET PYTHON) entries.  Never inherit KNOT_DATA_ROOT.")
(defvar workbench-knot-startup nil "Create KNOT on personal startup.")
(defvar workbench-knot-start-tab 'library
  "Initial KNOT view for each frame. One of library, graph or questions.")
(defvar workbench-knot-node-program nil
  "Optional absolute path to a trusted Node executable for Questions.
By default use the current profile's physics program, then Node on exec-path.")
(dolist (name '(workbench-knot-profiles workbench-knot-node-program))
  (put name 'risky-local-variable t))
(defvar workbench/profile)
(defconst workbench-knot--directory (file-name-directory (file-truename load-file-name)))

(defun workbench-knot--configuration ()
  "Resolve exactly the active daemon's local grant before switching workspaces."
  (pcase-let ((`(,root ,python) (cdr (assoc workbench/profile workbench-knot-profiles))))
    (unless (and (member workbench/profile '("personal" "work"))
                 (cl-every (lambda (path)
                             (and (stringp path) (file-name-absolute-p path)
                                  (not (file-remote-p path))))
                           (list root python))
                 (file-directory-p root) (file-regular-p python) (file-executable-p python))
      (user-error "Configure a local KNOT dataset and Python for this profile"))
    (list workbench/profile (directory-file-name (file-truename root))
          (expand-file-name python))))

(defun workbench/open-knot ()
  "Open the KNOT workspace, leaving note bodies in normal editor buffers."
  (interactive)
  (let ((configuration (workbench-knot--configuration)))
    (unless (fboundp '+workspace-switch) (user-error "Enable Doom workspaces"))
    (unless (featurep 'workbench-knot-ui)
      (dolist (name '("knot-data" "knot-graph" "knot-reader" "knot-ui"))
        (load (expand-file-name name workbench-knot--directory) nil t)))
    (workbench-knot--open configuration)))
