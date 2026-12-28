;;; knot-config.el --- Resolve the daemon grant without opening the dataset -*- lexical-binding: t; -*-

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

(defun workbench-knot-home-status ()
  "Read only the presence of a grant. Validate it on explicit launch."
  (unless (assoc (default-value 'workbench/profile) (default-value 'workbench-knot-profiles))
    "Setup needed"))

(defun workbench-knot--configuration ()
  "Resolve exactly the active daemon's local grant before switching workspaces."
  (pcase-let ((`(,root ,python) (cdr (assoc (default-value 'workbench/profile)
                                               (default-value 'workbench-knot-profiles)))))
    (unless (and (equal workbench/profile (default-value 'workbench/profile))
                 (member workbench/profile '("personal" "work"))
                 (cl-every (lambda (path)
                             (and (stringp path) (file-name-absolute-p path)
                                  (not (file-remote-p path))))
                           (list root python))
                 (file-directory-p root) (file-regular-p python) (file-executable-p python))
      (user-error "Configure a local KNOT dataset and Python for this profile"))
    (list workbench/profile (directory-file-name (file-truename root))
          (expand-file-name python))))

(defvar workbench-knot-motion-enabled t
  "Animate small Canvas neighbourhoods on entry and expansion.
Set nil for reduced motion. No timer is needed for a settled graph.")

(defvar workbench-knot-live-profiles nil
  "Entries (PROFILE NODE [SOLVER]) enable KNOT Live network for 65..4096 nodes.
Use an absolute path to a trusted Node executable. An optional absolute
library_forces.js overrides the one in the configured KNOT package.
No npm packages, HTML, sockets, web browser or persistent service are involved.")

(put 'workbench-knot-live-profiles 'risky-local-variable t)

(defconst workbench-knot--directory (file-name-directory (file-truename load-file-name)))

(defun workbench-knot--motion-profile ()
  "Resolve the active daemon's optional solver, excluding buffer settings."
  (when (equal workbench/profile (default-value 'workbench/profile))
    (assoc workbench/profile (default-value 'workbench-knot-live-profiles))))

(defun workbench-knot--question-node ()
  "Use the approved Node program, falling back to the daemon's search path."
  (when (equal workbench/profile (default-value 'workbench/profile))
    (let* ((default-directory workbench-knot--directory)
           (exec-path (default-value 'exec-path))
           (node (or (default-value 'workbench-knot-node-program)
                     (cadr (workbench-knot--motion-profile))
                     (executable-find "node"))))
      (and (stringp node) (file-name-absolute-p node) (not (file-remote-p node))
           (file-regular-p node) (file-executable-p node) node))))

(provide 'workbench-knot-config)
;;; knot-config.el ends here
