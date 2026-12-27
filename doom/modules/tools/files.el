;;; tools/files.el -*- lexical-binding: t; -*-

(require 'cl-lib)
(declare-function dirvish--run-with-delay "ext:dirvish")
(declare-function project-root "project")
(declare-function treemacs--init "ext:treemacs-core-utils")
(declare-function treemacs-get-local-buffer "ext:treemacs-scope")
(declare-function treemacs-current-scope "ext:treemacs-scope")
(declare-function treemacs-current-scope-type "ext:treemacs-scope")
(declare-function treemacs-scope->current-scope-name "ext:treemacs-scope")
(declare-function treemacs-persp--ensure-workspace-exists "ext:treemacs-persp")
(declare-function treemacs--remove-project-from-current-workspace "ext:treemacs-workspaces")
(declare-function treemacs-workspace->name "ext:treemacs-workspaces" (workspace) t)
(declare-function treemacs-do-create-workspace "ext:treemacs-workspaces")
(declare-function workbench-view-text-only-p "display")
(declare-function workbench-call-with-window-recovery "display")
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
    ;; Switching from a split workspace can recreate the listing window.
    ;; The deferred layout runs before redisplay has registered the new
    ;; root, and toggling with the old window would quit a dead window.
    (when (and (fboundp 'dirvish-pre-redisplay-h) (fboundp 'dv-root-window)
               (not (eq (dv-root-window (dirvish-curr)) (selected-window))))
      (dirvish-pre-redisplay-h (selected-window)))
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

(defun workbench-files-selected-directory ()
  "Return the selected Dired or Dirvish folder, or a file's parent."
  (workbench--project-directory-for-path (workbench--selected-path)))

(defun workbench--treemacs-prepare-root (path name)
  "Prepare PATH as the only root named NAME before creating a tree buffer.
The interactive removal command edits live buffers only. On the first
open it leaves an inherited parent in place, preventing the actual
checkout from being added. Only edit the active ephemeral workspace."
  (dolist (project (copy-sequence (treemacs-workspace->projects (treemacs-current-workspace))))
    (unless (string= path (treemacs-project->path project))
      (treemacs--remove-project-from-current-workspace project)))
  (unless (treemacs-workspace->projects (treemacs-current-workspace))
    (unless (eq 'success (car (treemacs-do-add-project-to-workspace path name)))
      (user-error "Treemacs could not open the selected project"))))

(defun workbench--treemacs-display (directory)
  "Open the selected DIRECTORY as this workspace's only tree root.
Bind even a plain directory or subproject before the first Treemacs
buffer is created.  An empty tree prompts for a root during init, before
the optional root argument is processed."
  (require 'treemacs)
  (unless (file-accessible-directory-p directory)
    (user-error "The selected project directory is unavailable"))
  ;; The perspective hook runs on a timer. Do not let an immediate second
  ;; project open edit the first project's fallback workspace.
  (when (and (eq (treemacs-current-scope-type) 'treemacs-persp-scope)
             (not (equal (treemacs-workspace->name (treemacs-current-workspace))
                         (treemacs-scope->current-scope-name (treemacs-current-scope-type)
                                                             (treemacs-current-scope)))))
    (treemacs-persp--ensure-workspace-exists))
  (let* ((path (treemacs--canonical-path (file-truename directory)))
         (name (workbench--directory-name path))
         (tree (workbench--treemacs-window))
         (buffer (treemacs-get-local-buffer))
         (projects (treemacs-workspace->projects (treemacs-current-workspace)))
         (same (and (= (length projects) 1)
                    (string= path (treemacs-project->path (car projects))))))
    (cond
     ((and same tree) (select-window tree))
     ((and same (buffer-live-p buffer)) (treemacs-select-window))
     (t
      (when tree (delete-window tree))
      (when (buffer-live-p buffer) (kill-buffer buffer))
      (workbench--treemacs-prepare-root path name)
      (treemacs--init)))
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

(defvar dirvish-image-exts)
(defvar dirvish-video-exts)
(defvar dirvish-font-exts)

(defun workbench--files-text-preview (file extension &rest _)
  "Decline automatic media previews while keeping directory and code previews."
  (when (and (workbench-view-text-only-p)
             (or (member extension '("pdf" "epub" "gif" "icns"))
                 (member extension (bound-and-true-p dirvish-image-exts))
                 (member extension (bound-and-true-p dirvish-video-exts))
                 (member extension (bound-and-true-p dirvish-font-exts)))
             (not (file-directory-p file)))
    '(info . "Media preview off. Choose Matrix / Graphical with SPC w t.")))

(after! dirvish
  ;; This first dispatcher runs in new and already open Dirvish sessions.
  ;; Defer to its own restrictions. Leave explicit file visits alone.
  (when (fboundp 'dirvish-disable-dp)
    (advice-add 'dirvish-disable-dp :after-until #'workbench--files-text-preview))
  (when (fboundp 'dirvish-winbuf-change-h)
    (advice-add 'dirvish-winbuf-change-h :around #'workbench--dirvish-update-window)))

(after! (dired evil)
  (evil-define-key 'normal dired-mode-map
    "r" #'revert-buffer))

(defvar treemacs--width-is-locked)

(defvar treemacs-icon-dir-open)
(defvar treemacs-icon-dir-closed)

(defun workbench--tree-marker (char face)
  "Choose a text equivalent for a Treemacs decoration CHAR with FACE."
  (cond ((eq char (string-to-char (or (bound-and-true-p treemacs-icon-dir-open) ""))) "-")
        ((eq char (string-to-char (or (bound-and-true-p treemacs-icon-dir-closed) ""))) "+")
        ((eq (plist-get face :inherit) 'treemacs-nerd-icons-root-face) ">")
        (t " ")))

(defun workbench--tree-text-markers (start end &optional _removed)
  "Mask only Nerd Font decorations added between START and END.
Doom uses the same font icons in both Treemacs icon sets.  Overlays keep
paths, buttons and expansion state intact without rereading the tree."
  (while (< start end)
    (let* ((next (next-single-property-change start 'face nil end))
           (face (get-text-property start 'face))
           (family (and (listp face) (plist-get face :family))))
      (when (and (stringp family) (string-match-p "Nerd Font" family)
                 (not (get-text-property start :path))
                 (not (get-char-property start 'workbench-tree-marker)))
        (let ((marker (workbench--tree-marker (char-after start) face))
              (overlay (make-overlay start (1+ start) nil t)))
          (overlay-put overlay 'workbench-tree-marker t)
          (overlay-put overlay 'evaporate t)
          ;; The original symbol font has no ASCII glyphs.
          (overlay-put overlay 'face 'default)
          (overlay-put overlay 'display (propertize marker 'face 'font-lock-keyword-face))))
      (setq start next))))

(defun workbench--tree-presentation ()
  (if (workbench-view-text-only-p)
      (progn
        (add-hook 'after-change-functions #'workbench--tree-text-markers nil t)
        (workbench--tree-text-markers (point-min) (point-max)))
    (remove-hook 'after-change-functions #'workbench--tree-text-markers t)
    (remove-overlays (point-min) (point-max) 'workbench-tree-marker t)))

(defun workbench--files-theme-changed (theme)
  "Refresh open file views only when entering or leaving a text theme."
  (when (workbench-view-text-only-p theme)
    ;; Dirvish otherwise skips preview dispatch until the filename changes.
    (when (fboundp 'dirvish--run-with-delay) (dirvish--run-with-delay 'reset))
    (when (featurep 'treemacs)
      (dolist (buffer (buffer-list))
        (with-current-buffer buffer
          (when (derived-mode-p 'treemacs-mode) (workbench--tree-presentation)))))))

(add-hook 'treemacs-mode-hook #'workbench--tree-presentation)
(add-hook 'enable-theme-functions #'workbench--files-theme-changed)
(add-hook 'disable-theme-functions #'workbench--files-theme-changed)

(defun workbench--sync-tree-width-lock ()
  "Start the Treemacs toggle in sync with the actual buffer width lock.
Treemacs initialises window-size-fixed from its public setting, but the
toggle reads an independent buffer-local flag, initially true."
  (when (boundp 'treemacs--width-is-locked)
    (setq-local treemacs--width-is-locked (and (memq window-size-fixed '(t width)) t))))

(add-hook 'treemacs-mode-hook #'workbench--sync-tree-width-lock)

(defvar treemacs-persist-file)
(defvar treemacs-missing-project-action)
(defvar treemacs--workspaces)
(defvar treemacs-position)
(defvar treemacs-width)
(defvar treemacs-width-is-initially-locked)
(defvar treemacs-show-hidden-files)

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
          (message "Workbench could not prepare a project tree for this perspective")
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
