;;; tools/popup.el -*- lexical-binding: t; -*-

;; Shared popup infrastructure for workspace-scoped full-frame toggles.
;; Used by terminals.el (popup terminal) and git.el (popup magit).
;;
;; A popup takes over the frame, saving the current window configuration.
;; On dismiss, the saved configuration is restored and the primary editing
;; window is selected. A workspace can be open in multiple client frames.
;; Each frame owns its layout, while the terminal process remains shared.
;;
;; Keep every saved layout here so frame and workspace cleanup agree.

(require 'seq)

(declare-function +workspace-current-name "ext:workspaces")

(defvar workbench--popup-terminal-configs (make-hash-table :test 'equal)
  "Saved layouts for terminal popups. The terminal itself is named by workspace.")
(defvar workbench--popup-magit-configs (make-hash-table :test 'equal)
  "Saved layouts for Magit popups, independent of nested terminal layouts.")
(defvar workbench--popup-magit-buffers (make-hash-table :test 'equal)
  "Last Magit status buffer for each frame and workspace, even after dismissal.")

(defun workbench-popup--tables ()
  "Return all tables indexed by frame and workspace."
  (list workbench--popup-terminal-configs workbench--popup-magit-configs workbench--popup-magit-buffers))

(defun workbench-popup-key (&optional workspace frame)
  "Identify the popup belonging to WORKSPACE on FRAME.
Both arguments default to the current selection."
  (cons (or frame (selected-frame)) (or workspace (+workspace-current-name))))

;;; ── Primary Window Selection ───────────────────────────────────────────────

(defun workbench-popup-primary-window ()
  "Return the best window to return focus to after dismissing a popup.
Prefer a file, code or text editor, including unsaved work."
  (let ((candidates
         (seq-remove (lambda (win)
                       (or (window-dedicated-p win)
                           (with-current-buffer (window-buffer win)
                             (or (derived-mode-p 'vterm-mode)
                                 (string-prefix-p "*project-" (buffer-name))
                                 (string-prefix-p " *Treemacs" (buffer-name))
                                 (string-prefix-p "*workbench-popup-term" (buffer-name))))))
                     (window-list nil 'no-minibuf))))
    (or (seq-find (lambda (win)
                    (with-current-buffer (window-buffer win)
                      (or buffer-file-name (derived-mode-p 'prog-mode 'text-mode))))
                  candidates)
        (car candidates) (selected-window))))

;;; ── Hide (restore layout) ──────────────────────────────────────────────────

(defun workbench-popup-hide (configs &optional buffer-to-bury)
  "Hide a popup: restore saved layout from CONFIGS hash table.
Dismiss a visible BUFFER-TO-BURY in this frame if the config is stale.
Selects the primary editing window after restoration."
  (let* ((key (workbench-popup-key))
         (config (gethash key configs)))
    (remhash key configs)
    (if (and (window-configuration-p config)
             (eq (window-configuration-frame config) (selected-frame)))
        (progn
          (set-window-configuration config)
          ;; Guard against stale configs referencing killed buffers
          (unless (buffer-live-p (window-buffer))
            (switch-to-buffer (other-buffer)))
          (select-window (workbench-popup-primary-window)))
      ;; Explicitly burying a buffer only moves it down the buffer list.
      (when (buffer-live-p buffer-to-bury)
        (if-let* ((window (get-buffer-window buffer-to-bury (selected-frame))))
            (quit-window nil window)
          (bury-buffer buffer-to-bury)))
      (select-window (workbench-popup-primary-window)))))

;;; ── Show (prepare frame) ───────────────────────────────────────────────────

(defun workbench-popup--prepare-frame ()
  "Select an ordinary window and make it fill the current frame."
  (when (window-dedicated-p)
    (if-let* ((target (seq-find (lambda (w) (not (window-dedicated-p w)))
                                (window-list))))
        (select-window target)
      (set-window-dedicated-p (selected-window) nil)))
  (let ((ignore-window-parameters t))
    (delete-other-windows))
  (set-window-dedicated-p (selected-window) nil))

(defun workbench-popup-show (configs show)
  "Run SHOW in a full-frame popup, restoring the layout on error or quit.
A successful SHOW keeps the saved configuration for the next toggle."
  (let ((key (workbench-popup-key))
        (original (current-window-configuration))
        shown)
    (unwind-protect
        (progn
          ;; Capture dedication and focus before changing the frame.
          (puthash key original configs)
          (workbench-popup--prepare-frame)
          (prog1 (funcall show) (setq shown t)))
      (unless shown
        (remhash key configs)
        (set-window-configuration original)))))

;;; ── Cleanup Hooks ──────────────────────────────────────────────────────────

(defun workbench-popup-clear-stale (configs showing-p &optional buffers)
  "Forget hidden layouts in CONFIGS and dead references in BUFFERS.
SHOWING-P checks visibility only when a saved layout exists. A buffer
can be killed after its layout was restored."
  (let ((key (workbench-popup-key)))
    (when (and (gethash key configs) (not (funcall showing-p)))
      (remhash key configs))
    (when (and buffers (not (buffer-live-p (gethash key buffers))))
      (remhash key buffers))))

(defun workbench-popup-clear-frame (frame)
  "Forget FRAME's layouts and cached buffers, including dismissed popups."
  (dolist (table (workbench-popup--tables))
    (maphash (lambda (key _value)
               (when (eq (car-safe key) frame) (remhash key table)))
             table)))

(add-hook 'delete-frame-functions #'workbench-popup-clear-frame)

(defun workbench-popup-update-workspace (old new)
  "Move OLD's entries across all frames to NEW, or forget them when NEW is nil."
  (dolist (table (workbench-popup--tables))
    (dolist (key (hash-table-keys table))
      (when (equal (cdr-safe key) old)
        (when new (puthash (workbench-popup-key new (car key)) (gethash key table) table))
        (remhash key table)))))

(provide 'workbench-popup)
;;; tools/popup.el ends here
