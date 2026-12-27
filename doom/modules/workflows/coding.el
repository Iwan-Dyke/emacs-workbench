;;; workflows/coding.el -*- lexical-binding: t; -*-

(require 'subr-x)
(declare-function workbench-call-with-window-recovery "../tools/display")
(declare-function workbench--treemacs-window "../system/interface")
(declare-function workbench--directory-name "../tools/files")
(declare-function workbench-files-selected-directory "../tools/files")
(declare-function workbench--treemacs-display "../tools/files")
(declare-function workbench/open-project-dashboard "project-dashboard")
(declare-function workbench--show-project-ai "ai")
(declare-function workbench--project-ai-window "ai")
(declare-function workbench-repos--selected-checkout "repos-render")
(declare-function workbench-workspace-for-name "../system/workspace-registry")

(defun workbench--project-identity-name (directory)
  "Name DIRECTORY by its basename, suffixing collisions with tools or projects."
  (let ((base (file-name-nondirectory (directory-file-name (file-truename directory)))))
    (if (not (or (equal base "Home") (workbench-workspace-for-name base t)
                 (and (fboundp '+workspace-exists-p) (+workspace-exists-p base))))
        base
      (let ((n 2) candidate)
        (while (progn
                 (setq candidate (format "%s<%d>" base n))
                 (and (fboundp '+workspace-exists-p) (+workspace-exists-p candidate)))
          (when (> n 100)
            (error "Too many workspace name collisions for %s" base))
          (setq n (1+ n)))
        candidate))))

(defvar workbench--workspace-directories) ; Shared with terminals and AI via system/core.
(defvar workbench--recent-projects nil
  "Recently visited checkout roots in this daemon, most recent first.")

(defun workbench--remember-open-project (&rest _)
  "Remember a visited workspace using only its registered directory."
  (when-let* ((root (gethash (+workspace-current-name) workbench--workspace-directories)))
    (setq workbench--recent-projects
          (seq-take (cons root (remove root workbench--recent-projects)) 12))))

(add-hook 'persp-activated-functions #'workbench--remember-open-project)

(defun workbench/open-selected-path-as-project-workspace ()
  "Open the selected Dired or Dirvish path as a project workspace."
  (interactive)
  (workbench/open-project-workspace (workbench-files-selected-directory)))

(defvar workbench--suppress-initial-dashboard nil
  "When non-nil, `open-project-workspace' skips the initial dashboard.
Set by `open-project-workspace-full-layout' which renders its own layout.")

(defun workbench/open-project-workspace (directory)
  "Open DIRECTORY as a workbench project workspace.
Reuse the workspace registered for DIRECTORY, even after a rename.
If another project owns the base name, append a numeric suffix."
  (interactive "DProject directory: ")
  (let* ((project-directory (file-name-as-directory (file-truename directory)))
         (base (file-name-nondirectory (directory-file-name project-directory))))
    (unless (fboundp '+workspace-switch)
      (user-error "Doom workspaces are not available"))
    (let* ((match (workbench--find-workspace-for-directory base project-directory))
           (name (or match (workbench--project-identity-name project-directory))))
      (+workspace-switch name (not match))
      (puthash name project-directory workbench--workspace-directories)
      (workbench--remember-open-project)
      (unless (or match workbench--suppress-initial-dashboard)
        ;; Doom can initially display a buffer shared with another workspace.
        (let ((default-directory project-directory))
          (workbench/open-project-dashboard project-directory))))))

(defun workbench--find-workspace-for-directory (base directory)
  "Find DIRECTORY under BASE, a suffixed name or a user-chosen name."
  (let ((target (file-name-as-directory (file-truename directory))))
    (if (and (+workspace-exists-p base)
             (workbench--workspace-matches-directory-p base target))
        base
      (seq-find (lambda (name)
                  (and (equal (gethash name workbench--workspace-directories) target)
                       (+workspace-exists-p name)
                       (workbench--workspace-matches-directory-p name target)))
                (hash-table-keys workbench--workspace-directories)))))

(defun workbench--workspace-matches-directory-p (workspace-name directory)
  "Return non-nil if WORKSPACE-NAME belongs to DIRECTORY.
Checks the dashboard buffer first, then falls back to the workspace
directory registry (for when the buffer has been killed)."
  (let ((target (file-name-as-directory (file-truename directory)))
        (dashboard (get-buffer (workbench--workspace-buffer-name "workbench" workspace-name))))
    (if dashboard
        (equal (file-name-as-directory
                (file-truename (buffer-local-value 'default-directory dashboard)))
               target)
      (equal (gethash workspace-name workbench--workspace-directories) target))))

(defun workbench--project-choice ()
  "Resolve the selected checkout or file, asking only outside a listing."
  (cond ((derived-mode-p 'workbench-repos-mode)
         (workbench-repos--selected-checkout nil))
        ((derived-mode-p 'dired-mode)
         (workbench-files-selected-directory))
        (t (read-directory-name "Project directory: " nil nil t))))

(defun workbench/open-project-workspace-dwim ()
  "Open a project workspace from the selected path, or by prompting."
  (interactive)
  (workbench/open-project-workspace (workbench--project-choice)))

(defun workbench/show-project-dashboard ()
  "Return to the current project's dashboard without rebuilding its layout."
  (interactive)
  (let ((root (gethash (+workspace-current-name) workbench--workspace-directories)))
    (unless root (user-error "Open a project with SPC p o first"))
    (workbench--select-main-window)
    (workbench/open-project-dashboard root)))

(defun workbench--project-editor-window (directory)
  "Return an ordinary window editing a file under DIRECTORY."
  (seq-find
   (lambda (window)
     (unless (window-dedicated-p window)
       (when-let* ((file (buffer-file-name (window-buffer window))))
         (file-in-directory-p file directory))))
   (window-list (selected-frame) 'no-minibuf)))

(defun workbench--full-layout-active-p (directory)
  "Return non-nil for a coding layout already displaying DIRECTORY."
  (and (workbench--treemacs-window)
       (workbench--project-ai-window)
       (or (get-buffer-window (workbench--workspace-buffer-name "workbench")
                              (selected-frame))
           (workbench--project-editor-window directory))))

(defun workbench--select-main-window ()
  "Select the main editing window (largest non-Treemacs, non-AI window).
Falls back to `other-window 1' from Treemacs if heuristic fails."
  (let ((tree-win (workbench--treemacs-window))
        (ai-win (workbench--project-ai-window))
        (best nil)
        (best-area 0))
    (dolist (win (window-list (selected-frame) 'no-minibuf))
      (unless (or (eq win tree-win) (eq win ai-win))
        (let ((area (* (window-total-width win) (window-total-height win))))
          (when (> area best-area)
            (setq best win best-area area)))))
    (if best
        (select-window best)
      ;; Fallback: if treemacs is selected, move one window right
      (when (eq (selected-window) tree-win)
        (other-window 1)))))

(defun workbench--build-project-layout (directory)
  "Complete the coding layout, preserving editor windows in DIRECTORY."
  (if-let* ((editor (workbench--project-editor-window directory)))
      (progn
        ;; A hidden tool is not a reason to replace an editing session.
        (unless (workbench--treemacs-window)
          (workbench--treemacs-display directory))
        (select-window editor)
        (unless (workbench--project-ai-window)
          (workbench--show-project-ai workbench/default-ai-tool))
        (select-window editor))
    (let ((ignore-window-parameters t))
      (delete-other-windows))
    (workbench--treemacs-display directory)
    (workbench--select-main-window)
    ;; Treemacs can leave only its dedicated window on a narrow frame.
    (when (or (window-dedicated-p)
              (eq (selected-window) (workbench--treemacs-window)))
      (select-window (split-window-right)))
    (workbench/open-project-dashboard directory)
    (workbench--show-project-ai workbench/default-ai-tool)))

(defun workbench/open-project-workspace-full-layout ()
  "Open Treemacs, an editor or project dashboard, and the profile AI pane.
Use the selected path in Dired or Repos. Else prompt for a directory.
Preserve existing editor splits when bringing back a missing tool."
  (interactive)
  (let ((directory (workbench--project-choice)))
    (let ((workbench--suppress-initial-dashboard t))
      (workbench/open-project-workspace directory))
    (if (workbench--full-layout-active-p directory)
        (workbench--select-main-window)
      (workbench-call-with-window-recovery #'workbench--build-project-layout directory))))

(provide 'workbench-coding)
;;; coding.el ends here
