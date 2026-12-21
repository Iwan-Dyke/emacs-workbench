;;; tools/files.el -*- lexical-binding: t; -*-

(require 'cl-lib)
(declare-function workbench-call-with-window-recovery "display")
(declare-function workbench/open-project-workspace "../workflows/coding")
(declare-function workbench--treemacs-window "../system/interface")

(defun workbench--directory-name (directory)
  "Return a workspace-friendly name for DIRECTORY."
  (file-name-nondirectory (directory-file-name directory)))

(defun workbench--project-root ()
  "Return the current project root, or `default-directory' when outside a project."
  (or (when-let* ((project (project-current nil)))
        (project-root project))
      default-directory))

(defun workbench/open-files ()
  "Open the workbench file manager at the current project root.
Uses Dired (Dirvish-enhanced via `dirvish-override-dired-mode') as a single
stable window rather than full-frame Dirvish. Full-frame Dirvish runs
`delete-other-windows' and restores its saved window configuration when focus
leaves the session, so it collapses (\"closes\") as soon as you move to another
window and cannot coexist with a layout. A plain Dired window survives window
navigation and sits beside other panes. Toggle the full-frame preview with `F'."
  (interactive)
  (dired (workbench--project-root)))

(defun workbench--files-accessible-directory (directory)
  "Find the nearest accessible local ancestor of a saved DIRECTORY.
Leave remote paths to Dired and its file handler."
  (if (file-remote-p directory)
      directory
    (let ((candidate (expand-file-name directory)))
      (while (and candidate (not (file-accessible-directory-p candidate)))
        (setq candidate (file-name-parent-directory candidate)))
      (or candidate (user-error "Cannot open %s" directory)))))

(defun workbench--files-show-layout (directory file)
  "Show a single Dired listing of DIRECTORY with a preview and select FILE."
  (delete-other-windows)
  (dired directory)
  ;; Dired may return the original buffer if the listing failed.
  (unless (and (derived-mode-p 'dired-mode)
               (or (file-remote-p directory) (file-equal-p default-directory directory)))
    (user-error "Could not list %s" directory))
  (when (and (fboundp 'dirvish-layout-toggle)
             (fboundp 'dirvish-curr)
             (dirvish-curr)
             ;; Only toggle layout ON — skip if already active.
             (not (and (fboundp 'dv-curr-layout)
                       (dv-curr-layout (dirvish-curr)))))
    (dirvish-layout-toggle))
  (when (and file (file-exists-p file))
    (dired-goto-file file)))

(defun workbench/open-files-full-frame (&optional directory file)
  "Rebuild full-frame Dirvish at DIRECTORY or the current project root.
The Files workspace reopens the listing because a saved Dirvish layout
can restore as a blank buffer. If a remembered local folder has gone,
show the closest accessible parent. Restore FILE when it still exists."
  (interactive)
  (workbench-call-with-window-recovery
   #'workbench--files-show-layout
   (workbench--files-accessible-directory (or directory (workbench--project-root)))
   file))

(defun workbench--selected-path ()
  "Return the path at point in Dired or Dirvish.
Signal `user-error' when point is outside a file entry."
  (condition-case nil
      (dired-get-file-for-visit)
    (error (user-error "No file at point — move to a file entry first"))))

(defun workbench--project-directory-for-path (path)
  "Return the project directory to open for PATH."
  (file-truename
   (if (file-directory-p path)
       path
     (file-name-directory path))))

(defun workbench/open-selected-path-as-project-workspace ()
  "Open the selected Dired or Dirvish path as a project workspace."
  (interactive)
  (workbench/open-project-workspace
   (workbench--project-directory-for-path (workbench--selected-path))))

(defun workbench--treemacs-strip-extra-projects (keep-path)
  "Remove all projects from the current treemacs workspace except KEEP-PATH.
Defensive cleanup for when treemacs-persp or treemacs-projectile inject
extra projects during init or workspace switch."
  (let* ((ws (treemacs-current-workspace))
         (projects (treemacs-workspace->projects ws))
         (dominated (seq-filter
                     (lambda (p)
                       (not (treemacs-is-path keep-path :same-as (treemacs-project->path p))))
                     projects)))
    (dolist (p dominated)
      (treemacs-do-remove-project-from-workspace p))))

(defun workbench--treemacs-display (directory)
  "Open Treemacs showing DIRECTORY as its only project, and focus it.
Roots at DIRECTORY even when it is not a VCS project (ADR 0043).
Uses `treemacs--init' to create the treemacs buffer non-interactively,
avoiding `treemacs-select-window' and `treemacs' which prompt for a project.

When an existing Treemacs buffer shows a different project, kills it and
reinitialises from scratch. Reusing a stale buffer via project add/remove
leaves Treemacs in an inconsistent state when switching between project
workspaces."
  (require 'treemacs)
  (let ((path (treemacs--canonical-path (file-truename directory)))
        (name (workbench--directory-name directory)))
    (if (workbench--treemacs-window)
        ;; Already visible — check if it shows the right project
        (let ((current-projects (treemacs-workspace->projects (treemacs-current-workspace))))
          (if (and (= 1 (length current-projects))
                   (treemacs-is-path path :same-as (treemacs-project->path (car current-projects))))
              ;; Correct project already showing — just select it
              (select-window (workbench--treemacs-window))
            ;; Wrong project — kill and reinitialise
            (delete-window (workbench--treemacs-window))
            (when-let* ((buf (treemacs-get-local-buffer)))
              (kill-buffer buf))
            (treemacs--init path name)))
      ;; Not visible
      (let ((buf (treemacs-get-local-buffer)))
        (if buf
            ;; Buffer exists but hidden — check if it's for the right project
            (let ((current-projects (when (buffer-live-p buf)
                                      (treemacs-workspace->projects (treemacs-current-workspace)))))
              (if (and current-projects
                       (= 1 (length current-projects))
                       (treemacs-is-path path :same-as (treemacs-project->path (car current-projects))))
                  ;; Same project — just re-show it
                  (treemacs-select-window)
                ;; Different project — kill stale buffer and start fresh
                (kill-buffer buf)
                (treemacs--init path name)))
          ;; No buffer — create from scratch
          (treemacs--init path name))))
    ;; Defensive: strip any extra projects that treemacs-persp or
    ;; treemacs-projectile may have injected during init.
    (let ((current-projects (treemacs-workspace->projects (treemacs-current-workspace))))
      (when (> (length current-projects) 1)
        (workbench--treemacs-strip-extra-projects path)))
    (when-let* ((window (workbench--treemacs-window)))
      (select-window window))))

(defun workbench/open-project-tree ()
  "Toggle the project tree, rooted at the current project directory.
Closes the tree if it is visible; otherwise opens it rooted at the
current project (or `default-directory') and focuses it."
  (interactive)
  (unless (fboundp 'treemacs-select-window)
    (user-error "Treemacs is not available"))
  (let ((window (and (fboundp 'treemacs-get-local-window)
                     (treemacs-get-local-window))))
    (if window
        (delete-window window)
      (workbench--treemacs-display (workbench--project-root)))))

(defvar dired--ls-error-buffer)
(defvar ls-lisp-use-insert-directory-program)

(defun workbench--dired-retry-listing (open directory &rest args)
  "Retry OPEN for a readable local DIRECTORY when external ls fails."
  (or (apply open directory args)
      (when (and (buffer-live-p (bound-and-true-p dired--ls-error-buffer))
                 (stringp directory)
                 (not (file-remote-p directory))
                 (file-accessible-directory-p directory))
        ;; Emacs 31 discards the listing even if ls only failed to stat an
        ;; entry, as on Windows drives. Dirvish expects a Dired buffer.
        (require 'ls-lisp)
        (when-let* ((buffer (let ((ls-lisp-use-insert-directory-program nil)
                                 (dired--ls-error-buffer nil))
                             (apply open directory args))))
          (setq dired--ls-error-buffer nil)
          (message "Dired used a Lisp listing for %s (see *ls error*)" directory)
          buffer))))

(after! dired
  (advice-add 'dired-internal-noselect :around #'workbench--dired-retry-listing))

(defun workbench--dirvish-update-window (update window)
  "Run the Dirvish layout UPDATE in the frame that owns WINDOW.
Window change hooks also run for unselected frames. Dirvish looks up
the current session via selected-frame, so using the foreground frame
can retire the other client's listing and close its dedicated frame."
  (when (window-live-p window)
    (with-selected-window window
      (funcall update window))))

(after! dirvish
  (when (fboundp 'dirvish-winbuf-change-h)
    (advice-add 'dirvish-winbuf-change-h :around #'workbench--dirvish-update-window)))

(after! (dired evil)
  (evil-define-key 'normal dired-mode-map
    "r" #'revert-buffer))

(defvar treemacs--width-is-locked)

(defun workbench--sync-tree-width-lock ()
  "Start the Treemacs toggle in sync with the actual buffer width lock.
Treemacs initialises window-size-fixed from its public setting, but the
toggle reads an independent buffer-local flag, initially true."
  (when (boundp 'treemacs--width-is-locked)
    (setq-local treemacs--width-is-locked (and (memq window-size-fixed '(t width)) t))))

(add-hook 'treemacs-mode-hook #'workbench--sync-tree-width-lock)

(defvar treemacs-persist-file)
(defvar treemacs-missing-project-action)

;; Workbench sets its roots explicitly. Treemacs supports a nil persistence
;; path, so other sessions' saved workspaces can remain untouched on disk.
(setq treemacs-persist-file nil
      treemacs-missing-project-action 'remove)

(after! treemacs
  ;; Prevent treemacs-persp from copying fallback workspace projects into new
  ;; perspectives. When treemacs-persp can't find a user project for a new
  ;; perspective, it copies ALL projects from the first workspace — polluting
  ;; every new workspace with stale roots. Override to create empty workspaces
  ;; instead; `workbench--treemacs-display' will set the correct root.
  (with-eval-after-load 'treemacs-persp
    (defun treemacs-persp--create-workspace (name)
      "Create a new empty workspace for the given persp NAME.
Workbench override: always creates an empty workspace. Never auto-detects
a project from the current context because during workspace creation the
context still belongs to the PREVIOUS workspace — auto-detecting would
inject the wrong project root. `workbench--treemacs-display' sets the
correct root explicitly after the workspace switch completes."
      (let* ((ws-result (treemacs-do-create-workspace name))
             (ws-status (car ws-result))
             (ws (cadr ws-result)))
        (unless (eq ws-status 'success)
          (treemacs-log "Failed to create workspace for perspective: %s" ws)
          (setq ws (car treemacs--workspaces)))
        ws)))

  ;; Allow normal resizing with SPC w r.
  (setq treemacs-position 'left
        treemacs-width 25
        treemacs-width-is-initially-locked nil
        treemacs-show-hidden-files t)
  ;; Enable evil-compatible keybindings for file operations (cf, cd, d, R, etc.)
  ;; treemacs-evil lives in treemacs/src/extra/ which straight doesn't auto-add
  ;; to load-path, so ensure it's reachable.
  (let ((extra-dir (expand-file-name
                    "straight/repos/treemacs/src/extra/"
                    (or (bound-and-true-p straight-base-dir)
                        (expand-file-name ".local/" user-emacs-directory)))))
    (when (file-directory-p extra-dir)
      (add-to-list 'load-path extra-dir)))
  (require 'treemacs-evil)
  (treemacs-follow-mode +1)
  (treemacs-git-mode 'deferred))

(provide 'workbench-files)