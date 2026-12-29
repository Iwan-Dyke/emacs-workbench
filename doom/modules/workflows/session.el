;;; workflows/session.el -*- lexical-binding: t; -*-

(require 'subr-x)
(require 'cl-lib)
(unless (featurep 'workbench-workspace-navigation) (load! "../tools/workspace-navigation"))
(defvar workbench--startup-origin)
(defvar workbench-workspace-home-function)
(declare-function workbench-workspace-update-routes "../tools/workspace-navigation")
(load! "files-session")
(declare-function workbench-workspace-enter "../tools/workspace-navigation")
(declare-function workbench-workspace-available-p "../system/workspace-registry")
(declare-function workbench-workspace-name "../system/workspace-registry")
(declare-function workbench-workspace-for-name "../system/workspace-registry")
(declare-function workbench/open-slides "slides")
(declare-function workbench-org-notebook-p "../workflows/org")
(declare-function workbench-org/open-today "../workflows/org")
(declare-function +workspace-kill "ext:workspaces")
(declare-function +workspace/kill "ext:workspaces")
(declare-function get-frame-persp "ext:persp-mode")
(declare-function +workspaces-associate-frame-fn "ext:workspaces")
(declare-function persp-activate "ext:persp-mode")
(declare-function persp-add-new "ext:persp-mode")
(declare-function persp-set-frame-buffer-predicate "ext:persp-mode")
(defvar persp-emacsclient-init-frame-behaviour-override)
(defvar persp-init-frame-behaviour)
(defvar persp-buffer-props-hash)
(defvar workbench--workspace-destinations)
(declare-function workbench-workspace-notify "../system/workspace-registry")
(defvar workbench/profile)
(defvar +workspaces-main)
(declare-function safe-persp-name "ext:persp-mode")
(defvar workbench--workspace-directories)
(defvar workbench--popup-terminal-configs)
(defvar workbench--popup-terminal-buffers)
(defvar workbench--popup-magit-configs)
(defvar workbench--popup-magit-buffers)

(defun workbench--associate-client-frame (frame &optional new)
  "Give a `workbench terminal' client Home without a spare numbered tab.
Leave ordinary graphical frames and editor requests to Doom."
  (if (and (frame-parameter frame 'workbench-tty) (not (display-graphic-p frame)))
      (progn
        ;; Restoring another client's pixel layout into this TTY can fail.
        ;; Home's regular server hook supplies its own buffer and selection.
        (let ((persp-init-frame-behaviour nil))
          (persp-activate (persp-add-new +workspaces-main) frame t))
        (persp-set-frame-buffer-predicate frame)
        (set-frame-parameter frame 'workspace +workspaces-main))
    (+workspaces-associate-frame-fn frame new)))

;; Start clean each launch (ADR 0013) and keep the daemon's workspaces alive
;; across frame open/close (ADR 0023). By default Doom autosaves the session on
;; kill and tears a frame's workspace down with the frame, which fights the
;; reconnect model and can replay a stale window layout into the just-born (still
;; tiny) frame ("window too small to accommodate state"), corrupting the startup
;; workspaces and deleting the dashboard. Disable both.
(after! persp-mode
  (setq persp-auto-save-opt 0)
  (when (eq (bound-and-true-p persp-emacsclient-init-frame-behaviour-override)
            #'+workspaces-associate-frame-fn)
    (setq persp-emacsclient-init-frame-behaviour-override #'workbench--associate-client-frame))
  (unless (fboundp '+workspaces-delete-associated-workspace-h)
    (display-warning 'workbench "Doom workspace cleanup hook not found — frame/workspace lifecycle may misbehave" :warning))
  (remove-hook 'delete-frame-functions #'+workspaces-delete-associated-workspace-h)
  (remove-hook 'server-done-hook #'+workspaces-delete-associated-workspace-h))

(defun workbench--workspace-state-change (_persp old &optional new)
  "Move the state of workspace OLD to NEW, or release it on deletion.
Only rename Workbench-owned buffers with their original generated names.
A user can keep buffers alive when closing a workspace.  Release the old
names without killing those buffers or their terminal processes."
  (when-let* ((id (workbench-workspace-for-name old))
              (entry (alist-get id workbench--workspace-destinations)))
    (when-let* (((not new)) (release (plist-get entry :close)))
      (funcall release))
    (setf (plist-get entry :live-name) new)
    (unless new (setf (plist-get entry :phase) 'closed)))
  (workbench-workspace-update-routes old new)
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

(defun workbench--workspace-prune-dead-buffers (_scope)
  "Drop only dead buffer keys from persp-mode's property cache.
Dirvish rebuilds its listing and previews on reentry.  Older persp-mode
releases use a strong table and keep even the killed buffers in it."
  (when-let* ((cache (bound-and-true-p persp-buffer-props-hash))
              ((hash-table-p cache))
              ((not (hash-table-weakness cache))))
    (maphash (lambda (buffer _props)
               (when (and (bufferp buffer) (not (buffer-live-p buffer)))
                 (remhash buffer cache)))
             cache)))

(defun workbench--workspace-before-kill (persp)
  "Release the state for PERSP before Doom reuses its name."
  (workbench--workspace-state-change persp (safe-persp-name persp)))

(add-hook 'persp-renamed-functions #'workbench--workspace-state-change)
(add-hook 'persp-activated-functions #'workbench--workspace-prune-dead-buffers 90)
;; Run after owner guards, including KNOT's pending-write check.
(add-hook 'persp-before-kill-functions #'workbench--workspace-before-kill 80)

(defvar workbench-startup-workspaces nil
  "Optional ordered workspace IDs to initialise behind Home on first use.
The default leaves all destinations unopened.  A personal KNOT startup
still requires its explicit opt-in and the current profile's grant.")

(defun workbench--workspace-on-another-frame-p (name)
  "Does another live client display NAME?"
  (and (fboundp 'get-frame-persp)
       (cl-some (lambda (frame)
                  (and (not (eq frame (selected-frame)))
                       (not (frame-parent frame))
                       ;; Include minimised/hidden clients, but not the daemon's
                       ;; internal tty frame, which can retain a stale persp.
                       (or (frame-visible-p frame) (display-graphic-p frame)
                           (frame-parameter frame 'client))
                       (equal name (safe-persp-name (get-frame-persp frame)))))
                (frame-list))))

(defun workbench-workspace-state (id)
  "Describe ID from its registration and the actual Doom sessions.
An open but hidden session is inactive.  No opening is done here."
  (let* ((name (workbench-workspace-name id))
         (phase (plist-get (alist-get id workbench--workspace-destinations) :phase)))
    (cond ((eq phase 'opening) phase)
          ((and (fboundp '+workspace-exists-p) (+workspace-exists-p name))
           (if (or (equal name (+workspace-current-name))
                   (workbench--workspace-on-another-frame-p name))
               'active 'inactive))
          ((memq phase '(failed closed)) phase)
          (t 'registered))))

(defun workbench-workspace-catalogue ()
  "Describe registered destinations without initialising them.
Status callbacks must use memory only.  Their errors are local to one row."
  (cl-loop for (id . spec) in workbench--workspace-destinations
           when (workbench-workspace-available-p id)
           collect
           (let* ((status (plist-get spec :status))
                  (detail (and status
                               (condition-case nil (funcall status)
                                 (error "Status unknown")))))
             (list :id id :label (plist-get spec :label) :icon (plist-get spec :icon)
                   :description (plist-get spec :description) :key (plist-get spec :key)
                   :state (workbench-workspace-state id)
                   :status (when (stringp detail)
                             (truncate-string-to-width
                              (replace-regexp-in-string "[[:cntrl:]]+" " "
                                                        (substring-no-properties detail)) 48))))))

(defun workbench-workspace-activate (id &optional alternate)
  "Resume ID, calling its command only when no usable session exists.
ALTERNATE is an explicit startup entry point for a shared destination.
A failed launch rolls back the new perspective, never a pre-existing one."
  (unless (workbench-workspace-available-p id)
    (user-error "Workspace unavailable for this profile"))
  (let* ((entry (alist-get id workbench--workspace-destinations))
         (name (workbench-workspace-name id))
         (state (workbench-workspace-state id))
         (origin (+workspace-current-name))
         (existing (+workspace-exists-p name))
         (frame (selected-frame)))
    (cond
     ((eq state 'opening) (user-error "Workspace is already opening"))
     ((memq state '(active inactive)) (workbench-workspace-enter name))
     (t
      (setf (plist-get entry :phase) 'opening)
      (condition-case err
          (progn
            (workbench-workspace-enter name)
            (unless (equal name (+workspace-current-name))
              (user-error "Could not switch to workspace"))
            (set-buffer (window-buffer))
            (funcall (or alternate (plist-get entry :command)))
            (unless (equal name (+workspace-current-name))
              (user-error "Workspace did not open"))
            (setf (plist-get entry :phase) nil))
        ((error quit)
         ;; A failing teardown hook must not leave the re-entry guard set.
         ;; If Doom retained the tab, it still owns its buffers and layout.
         (unwind-protect
             (when (frame-live-p frame)
               (with-selected-frame frame
                 (unless (equal origin (+workspace-current-name))
                   (+workspace-switch origin t))
                 (when (and (not existing) (+workspace-exists-p name)
                            (not (workbench--workspace-on-another-frame-p name)))
                   (+workspace-kill name t))))
           (setf (plist-get entry :phase) (if (eq (car err) 'quit) state 'failed))
           (workbench-workspace-notify))
         (signal (car err) (cdr err))))))
    (workbench-workspace-notify)))

(defun workbench-workspace-close (id)
  "Close the registered session for ID, retaining unrelated buffers and drafts."
  (unless (workbench-workspace-available-p id)
    (user-error "Workspace unavailable for this profile"))
  (let ((name (workbench-workspace-name id)))
    (unless (+workspace-exists-p name) (user-error "Workspace is not open"))
    (when (workbench--workspace-on-another-frame-p name)
      (user-error "This workspace is open in another frame"))
    ;; The owner releases its resources in `persp-before-kill-functions'.
    ;; Let persp detach the rest, including unsaved files, without killing them.
    (let ((current (equal name (+workspace-current-name))))
      (unless (+workspace-kill name t) (user-error "Workspace could not be closed"))
      (when current (funcall workbench-workspace-home-function)))
    (workbench-workspace-notify)))

(defun workbench/close-workspace (&optional id)
  "Confirm closing a tool, optionally ID selected on Home.
Keep Doom's usual close command for projects."
  (interactive)
  (let* ((name (+workspace-current-name))
         (tool (or id (workbench-workspace-for-name name))))
    (cond (tool
           (unless (memq (workbench-workspace-state tool) '(active inactive))
             (user-error "Select an open workspace to close"))
           (when (y-or-n-p (format "Close %s and stop its services? "
                                   (plist-get (alist-get tool workbench--workspace-destinations) :label)))
             (workbench-workspace-close tool)))
          ((equal name +workspaces-main)
           (user-error "Home stays open. Select a workspace and press x to close it"))
          (t (call-interactively #'+workspace/kill)))))

(defun workbench/open-pace ()
  "Start or resume the work profile's Command Centre."
  (interactive)
  (workbench-workspace-activate 'pace))

(defun workbench/open-agenda ()
  "Resume Work Agenda, preserving the original Org shortcut in other setups."
  (interactive)
  (if (workbench-org-notebook-p)
      (workbench-workspace-activate 'agenda)
    (workbench-org/open-today)))

(defun workbench/open-weeknote-workspace ()
  "Open this week's note without replacing the active editor or team view."
  (interactive)
  (workbench-workspace-activate 'weeknote))

(defun workbench/open-startup-workspaces ()
  "Open only explicitly requested destinations, then restore the caller."
  (interactive)
  (unless (and (fboundp '+workspace-switch) (fboundp '+workspace-current-name))
    (user-error "Doom workspaces are not available"))
  (let* ((workbench--startup-origin (+workspace-current-name))
         (knot (and (bound-and-true-p workbench-knot-startup)
                    (equal (default-value 'workbench/profile) "personal")))
         (steps (or workbench-startup-workspaces (and knot '(knot)))))
    (unwind-protect
        (dolist (step (delete-dups (copy-sequence steps)))
          ;; Existing configurations use `slides' for the viewer, and
          ;; `slide-library' for the library. Both own a single slides tab.
          (let ((id (if (eq step 'slide-library) 'slides step)))
            (when (or (not (eq id 'knot)) knot)
              (condition-case nil
                  (unless (memq (workbench-workspace-state id) '(inactive active))
                    (workbench-workspace-activate id (and (eq step 'slides) #'workbench/open-slides)))
                (error (message "Could not open %s. Retry from Home" step))))))
      (unless (equal workbench--startup-origin (+workspace-current-name))
        (+workspace-switch workbench--startup-origin t))
      (when steps
        (workbench-workspace-notify)
        (+workspace/display)))))

(defvar workbench--startup-workspaces-opened nil
  "Non-nil after the first interactive frame of this daemon.")

(defun workbench--open-startup-workspaces-on-frame (&rest _)
  "Show Home once.  Reconnecting clients keep their existing sessions."
  (when (and (bound-and-true-p persp-mode) (not (frame-parent (selected-frame))))
    (unless workbench--startup-workspaces-opened
      (when (and (equal (+workspace-current-name) +workspaces-main)
                 (not (buffer-local-value 'buffer-file-name (window-buffer)))
                 (not (buffer-modified-p (window-buffer))))
        (funcall workbench-workspace-home-function))
      (workbench/open-startup-workspaces)
      (setq workbench--startup-workspaces-opened t))))

(add-hook 'server-after-make-frame-hook #'workbench--open-startup-workspaces-on-frame 90)
(unless (daemonp)
  (add-hook 'window-setup-hook #'workbench--open-startup-workspaces-on-frame 90))

(provide 'workbench-session)
;;; session.el ends here
