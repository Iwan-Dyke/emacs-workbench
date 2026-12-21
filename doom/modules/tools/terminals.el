;;; tools/terminals.el -*- lexical-binding: t; -*-

(require 'workbench-popup)
(declare-function workbench--project-root "../tools/files")

(defvar workbench--workspace-directories) ; Defined in workflows/coding.el.
;; We access it as a fallback — guarded with hash-table-p at use site.

(defun workbench/open-terminal-workspace ()
  "Open a new workspace with a fresh terminal, like a tmux new window.
Start in the current project root or the configured code directory."
  (interactive)
  (let ((root (workbench--popup-terminal-sensible-root)))
    (+workspace/new)
    (let ((default-directory root))
      (vterm (generate-new-buffer-name "*terminal*")))))

;; Popup terminal — workspace-scoped.
;;
;; Each Doom workspace gets its own popup terminal buffer and saved window
;; config, mirroring the Neovim toggleterm behaviour where each tmux pane
;; has its own popup. The terminal starts in the project root and persists
;; across toggles within the same workspace.

;; Why a hash table instead of a buffer-name convention (like AI panes)?
;; The popup terminal saves/restores a full window-configuration object per
;; workspace — that cannot be encoded in a buffer name. AI panes only need
;; show/hide (window exists or not), so a naming convention suffices there.
(defvar workbench--popup-terminal-configs (make-hash-table :test 'equal)
  "Hash table mapping a frame and workspace to the saved window configuration.
Non-nil entry means the popup is active in that workspace.")

(defvar workbench--popup-terminal-buffers (make-hash-table :test 'equal)
  "Hash table mapping a frame and workspace to the popup terminal buffer.")

(defconst workbench--popup-terminal-role "workbench-popup-term")

(defun workbench--popup-terminal-buffer-name ()
  "Return the popup buffer name for the current workspace."
  (workbench--workspace-buffer-name workbench--popup-terminal-role))

(defun workbench--popup-terminal-sensible-root ()
  "Find an accessible directory for a shell, including on a new install.
Prefer the project, then the workspace, code root and finally home."
  (let ((project (condition-case nil (workbench--project-root) (file-error nil)))
        (home (expand-file-name "~/")))
    (or (seq-some
         (lambda (path)
           (when (and path (file-accessible-directory-p path))
             (file-name-as-directory (expand-file-name path))))
         (list (unless (or (null project) (file-equal-p project home)
                           (file-equal-p project "/"))
                 project)
               (and (boundp 'workbench--workspace-directories)
                    (hash-table-p workbench--workspace-directories)
                    (gethash (+workspace-current-name) workbench--workspace-directories))
               workbench-code-root))
        home)))

(defun workbench--terminal-buffer-p (buffer &optional role)
  "Return non-nil for a vterm BUFFER owned by ROLE when specified."
  (and (buffer-live-p buffer)
       (with-current-buffer buffer
         (and (derived-mode-p 'vterm-mode) (not buffer-file-name)
              (or (not role) (equal role workbench--workspace-buffer-role))))))

(defun workbench--terminal-for-reuse (name &optional role)
  "Return a live vterm named NAME, or free its name for a fresh shell.
When ROLE is given, require a Workbench terminal with that role.
Keep exited transcripts accessible.  Only discard an empty placeholder
left by an interrupted launch.  Refuse collisions with unrelated buffers."
  (when-let* ((buffer (get-buffer name)))
    (with-current-buffer buffer
      (let ((running (process-live-p (get-buffer-process buffer))))
        (cond
         ((workbench--terminal-buffer-p buffer role)
          (if running buffer
            (setq workbench--workspace-buffer-role nil)
            (rename-buffer (concat name " (exited)") t)
            nil))
         ((and (not running) (eq major-mode 'fundamental-mode)
               (not buffer-file-name) (not (buffer-modified-p))
               (zerop (buffer-size)) (not (get-buffer-window buffer t))
               (kill-buffer buffer))
          nil)
         (t (user-error "Buffer %s is in use. Rename it before starting a terminal" name)))))))

(defun workbench--popup-terminal-buffer ()
  "Return this workspace's live vterm or prepare a new popup buffer.
Defer vterm initialization until after display for accurate dimensions."
  (let* ((name (workbench--popup-terminal-buffer-name))
         (buffer (or (workbench--terminal-for-reuse name workbench--popup-terminal-role)
                     (let ((root (workbench--popup-terminal-sensible-root)))
                       (with-current-buffer (get-buffer-create name)
                         (setq default-directory root)
                         (current-buffer))))))
    (puthash (workbench-popup-key) buffer workbench--popup-terminal-buffers)
    buffer))

(defun workbench--popup-terminal-showing-p ()
  "Return non-nil if the popup terminal buffer is currently displayed."
  (let ((buf (get-buffer (workbench--popup-terminal-buffer-name))))
    (and (workbench--terminal-buffer-p buf workbench--popup-terminal-role)
         (get-buffer-window buf (selected-frame)))))

(defun workbench--popup-terminal-primary-window ()
  "Return the best window to return focus to after dismissing the popup.
Delegates to the shared popup infrastructure."
  (workbench-popup-primary-window))

(defun workbench/toggle-popup-terminal ()
  "Toggle a full-frame project shell scoped to the current workspace.
Each workspace maintains its own terminal and layout state independently.
On dismiss, selects the primary editing window rather than whichever window
was focused when the popup was opened."
  (interactive)
  (let ((key (workbench-popup-key)))
    (if (or (workbench--popup-terminal-showing-p)
            (gethash key workbench--popup-terminal-configs))
        ;; Hide — delegate to shared popup infrastructure
        (workbench-popup-hide workbench--popup-terminal-configs
                              (get-buffer (workbench--popup-terminal-buffer-name)))
      ;; Check for name collisions before a full-frame popup hides other
      ;; buffers. A visible empty editor is not a failed launch.
      (let ((terminal (workbench--popup-terminal-buffer)))
        (workbench-popup-show
         workbench--popup-terminal-configs
         (lambda ()
           (switch-to-buffer terminal)
           (unless (derived-mode-p 'vterm-mode)
             (condition-case err
                 (progn
                   (vterm-mode)
                   (setq-local workbench--workspace-buffer-role workbench--popup-terminal-role))
               (error (user-error "vterm-mode failed: %s" (error-message-string err)))))))))))

;; Workspace switch and frame deletion cleanup via shared popup infrastructure.
(defun workbench--popup-terminal-clear-stale (&rest _)
  "Discard stale popup terminal state when workspace layout changes."
  (workbench-popup-clear-stale workbench--popup-terminal-configs
                               workbench--popup-terminal-buffers
                               #'workbench--popup-terminal-showing-p))

(defun workbench--popup-terminal-clear-frame (frame)
  "Remove popup terminal entries for FRAME on frame deletion."
  (workbench-popup-clear-frame workbench--popup-terminal-configs
                               workbench--popup-terminal-buffers
                               frame))

(add-hook 'persp-activated-functions #'workbench--popup-terminal-clear-stale)
(add-hook 'delete-frame-functions #'workbench--popup-terminal-clear-frame)

(defun workbench--vterm-resize (buffer window)
  "Apply the terminal's sizing policy while WINDOW still displays BUFFER.
Use the same callback as Emacs on window changes.  It accounts for other
windows showing this process, the minimum width and vterm copy mode."
  (when (and (window-live-p window) (eq (window-buffer window) buffer))
    (with-current-buffer buffer
      (when-let* ((process (get-buffer-process buffer))
                  ((process-live-p process))
                  (adjust (or (process-get process 'adjust-window-size-function)
                              window-adjust-process-window-size-function))
                  (size (funcall adjust process (get-buffer-window-list buffer nil t))))
        (set-process-window-size process (cdr size) (car size))))))

(defun workbench--sync-vterm-size (&optional frame)
  "Coalesce terminal resize events independently for each client FRAME."
  (let ((target (or frame (selected-frame))))
    (when-let* ((timer (frame-parameter target 'workbench-vterm-resize-timer)))
      (cancel-timer timer))
    (set-frame-parameter
     target 'workbench-vterm-resize-timer
     (run-with-idle-timer
      0.05 nil
      (lambda ()
        (when (frame-live-p target)
          (set-frame-parameter target 'workbench-vterm-resize-timer nil)
          (let (seen)
            (dolist (window (window-list target 'no-minibuf))
              (let ((buffer (window-buffer window)))
                (when (and (not (memq buffer seen))
                           (with-current-buffer buffer (derived-mode-p 'vterm-mode)))
                  (push buffer seen)
                  (workbench--vterm-resize buffer window)))))))))))

(add-hook 'window-size-change-functions #'workbench--sync-vterm-size)

(provide 'workbench-terminals)
