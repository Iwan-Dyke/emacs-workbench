;;; workflows/coding.el -*- lexical-binding: t; -*-

(require 'subr-x)
(declare-function workbench--treemacs-window "../system/interface")
(declare-function workbench--directory-name "../tools/files")
(declare-function workbench--selected-path "../tools/files")
(declare-function workbench--project-directory-for-path "../tools/files")
(declare-function workbench/open-selected-path-as-project-workspace "../tools/files")
(declare-function workbench--treemacs-display "../tools/files")
(declare-function workbench/open-project-dashboard "project-dashboard")
(declare-function workbench--show-project-ai "ai")
(declare-function workbench--project-ai-window "ai")

(defun workbench--project-identity-name (directory)
  "Return a workspace name for DIRECTORY: the bare directory name.
If a workspace with that name already exists for a different directory,
appends a numeric suffix (e.g. utils<2>)."
  (let ((base (file-name-nondirectory (directory-file-name (file-truename directory)))))
    (if (or (not (fboundp '+workspace-exists-p))
            (not (+workspace-exists-p base)))
        base
      (let ((n 2) candidate)
        (while (progn
                 (setq candidate (format "%s<%d>" base n))
                 (+workspace-exists-p candidate))
          (when (> n 100)
            (error "Too many workspace name collisions for %s" base))
          (setq n (1+ n)))
        candidate))))

(defvar workbench--workspace-directories (make-hash-table :test 'equal)
  "Hash table mapping workspace name → project directory (truename).
Used as a fallback when the dashboard buffer has been killed.")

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

(defun workbench/open-project-workspace-dwim ()
  "Open a project workspace from the selected path, or by prompting."
  (interactive)
  (if (derived-mode-p 'dired-mode)
      (workbench/open-selected-path-as-project-workspace)
    (call-interactively #'workbench/open-project-workspace)))

(defun workbench--full-layout-active-p (directory)
  "Return non-nil for a coding layout already displaying DIRECTORY.
After opening a file, the editor normally replaces the dashboard.  Preserve
those editing windows and their splits when returning to this workspace."
  (and (workbench--treemacs-window)
       (workbench--project-ai-window)
       (or (get-buffer-window (workbench--workspace-buffer-name "workbench")
                              (selected-frame))
           (seq-some
            (lambda (window)
              (unless (window-dedicated-p window)
                (when-let* ((file (buffer-file-name (window-buffer window))))
                  (file-in-directory-p file directory))))
            (window-list (selected-frame) 'no-minibuf)))))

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

(defun workbench/open-project-workspace-full-layout ()
  "Open a project workspace with the full coding layout: Treemacs | Code | AI.
From Dired/Dirvish, uses the selected path. Otherwise prompts.
Creates or switches to the workspace, then builds the three-pane layout:
  - Treemacs tree on the left (project root)
  - Project dashboard in the centre
  - Profile default AI pane on the right

When called repeatedly for an already-open workspace that has the full layout
intact, simply switches to that workspace without rebuilding.

This is the one-shot equivalent of: SPC p o → SPC e → SPC t c/k."
  (interactive)
  ;; Step 1: resolve the target directory
  (let ((directory (if (derived-mode-p 'dired-mode)
                       (workbench--project-directory-for-path
                        (workbench--selected-path))
                     (read-directory-name "Project directory: "))))
    ;; Step 2: open or switch to the workspace
    (let ((workbench--suppress-initial-dashboard t))
      (workbench/open-project-workspace directory))
    ;; Step 3: if the layout is already intact, just focus the main window
    (if (workbench--full-layout-active-p directory)
        (workbench--select-main-window)
      ;; Step 4: build the layout from scratch
      ;; Clear any existing windows — ignore-window-parameters ensures side
      ;; windows (treemacs) are also removed.
      (let ((ignore-window-parameters t))
        (delete-other-windows))
      ;; Step 5: open Treemacs on the left
      (workbench--treemacs-display directory)
      ;; Step 6: select the main editing window (right of Treemacs)
      ;; If treemacs--init didn't create a second window (edge case: frame too
      ;; narrow, or treemacs internal state issue on subsequent workspace opens),
      ;; ensure one exists so the dashboard and AI pane have somewhere to land.
      (workbench--select-main-window)
      (when (or (window-dedicated-p)
                (eq (selected-window) (workbench--treemacs-window)))
        (select-window (split-window-right)))
      ;; Step 7: show the project dashboard in the centre
      (workbench/open-project-dashboard directory)
      ;; Step 8: open the AI pane on the right
      (workbench--show-project-ai workbench/default-ai-tool))))
