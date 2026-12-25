;;; workflows/session.el -*- lexical-binding: t; -*-

(require 'subr-x)
(require 'cl-lib)
(declare-function workbench/open-files "../tools/files")
(declare-function workbench/open-files-full-frame "../tools/files")
(declare-function workbench/open-default-ai-workspace "ai")
(declare-function workbench/open-knot "knot")
(declare-function workbench/open-slides "slides")
(declare-function workbench/open-slide-library "slides-library")
(declare-function workbench-org/open-weeknote "../workflows/org")
(declare-function workbench-org/open-agenda "../workflows/org")
(declare-function workbench-cc-open "command-centre")
(declare-function workbench-delivery-overview "delivery")
(declare-function workbench/open-repos "repos")
(defvar workbench--workspace-destinations)
(defvar workbench-cc--buffer-name)
(defvar workbench/profile)
(defvar workbench/command-centre-view)
(defvar +workspaces-main)

(declare-function safe-persp-name "ext:persp-mode")
(defvar workbench--workspace-directories)
(defvar workbench--popup-terminal-configs)
(defvar workbench--popup-terminal-buffers)
(defvar workbench--popup-magit-configs)
(defvar workbench--popup-magit-buffers)

;; Session startup: the workspaces a fresh daemon opens, and the persp-mode
;; tweaks that keep them stable. Composes the files browser (tools/files) and
;; the default AI agent (workflows/ai) into the start-of-day layout (ADR 0042,
;; ADR 0049). Future home for fuller session/layout restore (ADR 0013) and the
;; default workspace set (ADR 0038).

;; Start clean each launch (ADR 0013) and keep the daemon's workspaces alive
;; across frame open/close (ADR 0023). By default Doom autosaves the session on
;; kill and tears a frame's workspace down with the frame, which fights the
;; reconnect model and can replay a stale window layout into the just-born (still
;; tiny) frame ("window too small to accommodate state"), corrupting the startup
;; workspaces and deleting the dashboard. Disable both.
(after! persp-mode
  (setq persp-auto-save-opt 0)
  (unless (fboundp '+workspaces-delete-associated-workspace-h)
    (display-warning 'workbench "Doom workspace cleanup hook not found — frame/workspace lifecycle may misbehave" :warning))
  (remove-hook 'delete-frame-functions #'+workspaces-delete-associated-workspace-h)
  (remove-hook 'server-done-hook #'+workspaces-delete-associated-workspace-h))

(defun workbench--workspace-state-change (_persp old &optional new)
  "Move the state of workspace OLD to NEW, or release it on deletion.
Only rename Workbench-owned buffers with their original generated names.
A user can keep buffers alive when closing a workspace.  Release the old
names without killing those buffers or their terminal processes."
  (when (and new (boundp '+workspaces-main) (equal old +workspaces-main))
    (setq +workspaces-main new))
  (when-let* ((dir (gethash old workbench--workspace-directories)))
    (remhash old workbench--workspace-directories)
    (when new (puthash new dir workbench--workspace-directories)))
  (dolist (table (list workbench--popup-terminal-configs workbench--popup-terminal-buffers
                       workbench--popup-magit-configs workbench--popup-magit-buffers))
    (dolist (key (hash-table-keys table))
      (when (and (consp key) (equal (cdr key) old))
        (when new (puthash (workbench-popup-key new (car key)) (gethash key table) table))
        (remhash key table))))
  (dolist (buffer (buffer-list))
    (when-let* ((role (buffer-local-value 'workbench--workspace-buffer-role buffer))
                ((equal (buffer-name buffer) (workbench--workspace-buffer-name role old))))
      (with-current-buffer buffer
        (if new
            (rename-buffer (workbench--workspace-buffer-name role new) t)
          (setq workbench--workspace-buffer-role nil)
          (rename-buffer (concat (buffer-name) " (closed)") t))))))

(defun workbench--workspace-before-kill (persp)
  "Release the state for PERSP before Doom reuses its name."
  (workbench--workspace-state-change persp (safe-persp-name persp)))

(add-hook 'persp-renamed-functions #'workbench--workspace-state-change)
(add-hook 'persp-before-kill-functions #'workbench--workspace-before-kill)

(defvar workbench-startup-workspaces '(agenda knot repos files slide-library ai)
  "Ordered startup destinations after the profile home.
Supported entries are agenda, weeknote, knot, repos, files, ai and either
slides or slide-library.  KNOT still needs the personal startup grant.")

(defun workbench/open-home ()
  "Return to the profile home.  Reuse the live PACE overview on work."
  (interactive)
  (+workspace-switch +workspaces-main t)
  (when (equal workbench/profile "work")
    (let ((buffer (get-buffer workbench-cc--buffer-name)))
      (if (and buffer (with-current-buffer buffer (derived-mode-p 'workbench-cc-mode)))
          (progn
            (switch-to-buffer buffer)
            (when (eq workbench/command-centre-view 'delivery)
              (workbench-delivery-overview)))
        (workbench-cc-open)))))

(defun workbench/open-weeknote-workspace ()
  "Open this week's note without replacing the active editor or team view."
  (interactive)
  (+workspace-switch "weeknote" t)
  (workbench-org/open-weeknote))

(defun workbench--startup-destination (step)
  "Open STEP using the same commands as the interactive workspaces."
  (pcase step
    ('agenda
     (+workspace-switch "agenda" t)
     (workbench-org/open-agenda))
    ('weeknote (workbench/open-weeknote-workspace))
    ('slides (workbench/open-slides))
    ('slide-library (workbench/open-slide-library))
    ('knot (workbench/open-knot))
    ('repos (workbench/open-repos))
    ('files
     (+workspace-switch "files" t)
     (workbench/open-files))
    ('ai (workbench/open-default-ai-workspace))
    (_ (user-error "Unknown startup workspace"))))

(defvar workbench--failed-startup-steps nil
  "Destinations to retry even if their workspace was partially created.")

(defvar workbench--startup-origin nil
  "Workspace to return to from tools opened during startup preparation.")

(defun workbench/open-startup-workspaces ()
  "Prepare missing profile workspaces in order, then restore the caller.
Isolate failed openers and leave existing editors and terminals alone."
  (interactive)
  (unless (and (fboundp '+workspace-switch)
               (fboundp '+workspace-current-name))
    (user-error "Doom workspaces are not available"))
  (let ((workbench--startup-origin (+workspace-current-name)))
    (unwind-protect
        (dolist (step (delete-dups (copy-sequence workbench-startup-workspaces)))
          (condition-case err
              (let ((name (or (alist-get step workbench--workspace-destinations)
                              (user-error "Unknown startup workspace"))))
                (when (and (or (not (eq step 'knot))
                               (and (bound-and-true-p workbench-knot-startup)
                                    (equal workbench/profile "personal")))
                           (or (memq step workbench--failed-startup-steps)
                               (not (+workspace-exists-p name))))
                  (workbench--startup-destination step)
                  (setq workbench--failed-startup-steps
                        (delq step workbench--failed-startup-steps))))
            (error
             (cl-pushnew step workbench--failed-startup-steps)
             (if (eq step 'knot)
                 (message "Workbench: check personal KNOT configuration")
               (message "Workbench: failed to open %s: %s" step (error-message-string err))))))
      (+workspace-switch workbench--startup-origin t)
      (+workspace/display))))

(defvar workbench--startup-workspaces-opened nil
  "Whether startup workspaces have been opened for this Emacs process.")

(defun workbench--open-startup-workspaces-on-frame (&rest _)
  "Open startup workspaces once persp-mode is active and a graphic frame exists."
  (when (and (not workbench--startup-workspaces-opened)
             (display-graphic-p))
    (condition-case err
        (progn
          (workbench/open-startup-workspaces)
          (setq workbench--startup-workspaces-opened t)
          ;; Remove self from the hook — no longer needed.
          (remove-hook 'server-after-make-frame-hook
                       #'workbench--open-startup-workspaces-on-frame))
      (error
       (message "Workbench startup workspaces failed: %s"
                (error-message-string err))))))

(add-hook! 'persp-mode-hook
  (defun workbench--startup-workspaces-after-persp ()
    "Open startup workspaces after persp-mode initialises."
    (when (and persp-mode (not workbench--startup-workspaces-opened))
      (if (display-graphic-p)
          (workbench--open-startup-workspaces-on-frame)
        ;; Daemon started headless — wait for first frame.
        (add-hook 'server-after-make-frame-hook
                  #'workbench--open-startup-workspaces-on-frame)))))

;; The files workspace shows full-frame Dirvish (listing + preview). Full-frame
;; Dirvish cannot survive persp's window-config save/restore across a workspace
;; switch — it returns as a blank buffer — so rebuild it fresh on every entry
;; rather than persisting it. To make the rebuild seamless, return to the
;; directory and file last browsed. Those are tracked live while you browse
;; (below), not read when leaving: by switch time full-frame Dirvish has already
;; collapsed and killed its index buffer, so the position is no longer readable
;; from window or buffer state.

(defun workbench--files-real-dired-p ()
  "Non-nil if the current buffer is a browsable Dired index.
Excludes Dirvish's parent and preview panes, which are also `dired-mode'."
  (and (derived-mode-p 'dired-mode)
       (let ((name (buffer-name)))
         (and (not (string-prefix-p " " name))
              (not (string-match-p "\\*dirvish-" name))))))

(defun workbench--files-track-point-now ()
  "Record the selected frame's Files directory and file at point."
  (when (and (equal (+workspace-current-name) "files")
             (workbench--files-real-dired-p))
    (set-frame-parameter
     nil 'workbench-files-position
     (cons default-directory (ignore-errors (dired-get-filename nil t))))))

(defun workbench--files-track-point ()
  "Debounce recording the Files position in the originating window."
  (when (and (fboundp '+workspace-current-name)
             (equal (+workspace-current-name) "files")
             (workbench--files-real-dired-p))
    (let ((frame (selected-frame))
          (window (selected-window))
          (buffer (current-buffer)))
      (when-let* ((timer (frame-parameter frame 'workbench-files-track-timer)))
        (cancel-timer timer))
      (set-frame-parameter
       frame 'workbench-files-track-timer
       (run-with-idle-timer
        0.15 nil
        (lambda ()
          (when (frame-live-p frame)
            (set-frame-parameter frame 'workbench-files-track-timer nil)
            (when (and (window-live-p window)
                       (eq (window-buffer window) buffer))
              (with-selected-window window
                (workbench--files-track-point-now))))))))))

(defun workbench--files-install-tracker ()
  "Install the Files position tracker in this Dired buffer."
  (add-hook 'post-command-hook #'workbench--files-track-point nil t))

(defun workbench--files-dirvish-layout-active-p ()
  "Return non-nil when the current buffer has an active Dirvish layout."
  (and (fboundp 'dirvish-curr)
       (fboundp 'dv-curr-layout)
       (when-let* ((dirvish (dirvish-curr)))
         (dv-curr-layout dirvish))))

(defun workbench--files-workspace-full-frame (&rest _)
  "Rebuild Dirvish in the frame whose Files workspace was activated.
Defer until persp has finished restoring the frame's windows."
  (when (and (fboundp '+workspace-current-name)
             (equal (+workspace-current-name) "files")
             (display-graphic-p))
    (let ((frame (selected-frame)))
      (run-at-time
       0 nil
       (lambda ()
         (when (frame-live-p frame)
           (with-selected-frame frame
             (set-buffer (window-buffer))
             (when (and (equal (+workspace-current-name) "files")
                        (not (workbench--files-dirvish-layout-active-p)))
               (let ((position (frame-parameter frame 'workbench-files-position)))
                 (workbench/open-files-full-frame (car position) (cdr position)))))))))))

(defvar workbench--files-detached-position nil
  "Files position from the last graphical frame, for daemon reattachment.")

(defun workbench--files-client-frame-p (frame)
  "Return non-nil for a top-level graphical FRAME."
  (and (display-graphic-p frame) (not (frame-parent frame))))

(defun workbench--files-save-detached-position (frame)
  "Keep FRAME's history if it is the last graphical client frame."
  (when (and (workbench--files-client-frame-p frame)
             (not (seq-some #'workbench--files-client-frame-p
                            (remq frame (frame-list)))))
    (setq workbench--files-detached-position
          (frame-parameter frame 'workbench-files-position))))

(defun workbench--files-restore-detached-position (frame)
  "Give the first graphical client FRAME the detached Files position."
  (when (and workbench--files-detached-position
             (workbench--files-client-frame-p frame))
    (set-frame-parameter frame 'workbench-files-position workbench--files-detached-position)
    (setq workbench--files-detached-position nil)))

(add-hook 'dired-mode-hook #'workbench--files-install-tracker)
(add-hook 'persp-activated-functions #'workbench--files-workspace-full-frame)
(add-hook 'delete-frame-functions #'workbench--files-save-detached-position)
(add-hook 'after-make-frame-functions #'workbench--files-restore-detached-position)
