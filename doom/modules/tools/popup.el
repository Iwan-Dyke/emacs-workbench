;;; tools/popup.el -*- lexical-binding: t; -*-

;; Shared popup infrastructure for workspace-scoped full-frame toggles.
;; Used by terminals.el (popup terminal) and git.el (popup magit).
;;
;; A popup takes over the frame, saving the current window configuration.
;; On dismiss, the saved configuration is restored and the primary editing
;; window is selected. A workspace can be open in multiple client frames.
;; Each frame owns its layout, while the terminal process remains shared.
;;
;; Callers retain separate terminal and Magit state tables.

(require 'seq)

(declare-function +workspace-current-name "ext:workspaces")

(defun workbench-popup-key (&optional workspace frame)
  "Identify the popup belonging to WORKSPACE on FRAME.
Both arguments default to the current selection."
  (cons (or frame (selected-frame)) (or workspace (+workspace-current-name))))

;;; ── Primary Window Selection ───────────────────────────────────────────────

(defun workbench-popup-primary-window ()
  "Return the best window to return focus to after dismissing a popup.
Prefers a window showing a file-visiting or code buffer."
  (or (seq-find (lambda (win)
                  (let ((buf (window-buffer win)))
                    (and (not (window-dedicated-p win))
                         (not (minibufferp buf))
                         (with-current-buffer buf
                           (and (not (derived-mode-p 'vterm-mode))
                                (not (string-prefix-p "*project-" (buffer-name)))
                                (not (string-prefix-p " *Treemacs" (buffer-name)))
                                (not (string-prefix-p "*workbench-popup-term" (buffer-name))))))))
                (window-list))
      (selected-window)))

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

(defun workbench-popup-clear-stale (configs buffers showing-p-fn)
  "Discard stale popup state from CONFIGS/BUFFERS when popup is not visible.
SHOWING-P-FN should return non-nil if the popup is currently displayed.
Call from `persp-activated-functions'."
  (let ((key (workbench-popup-key)))
    (when (and (gethash key configs)
               (not (funcall showing-p-fn)))
      (remhash key configs)
      (unless (buffer-live-p (gethash key buffers))
        (remhash key buffers)))))

(defun workbench-popup-clear-frame (configs buffers frame)
  "Forget all of FRAME's popup layouts and cached buffer references.
Include hidden buffers whose saved layout was cleared on dismissal."
  (dolist (table (list configs buffers))
    (maphash (lambda (key _value)
               (when (eq (car-safe key) frame)
                 (remhash key table)))
             table)))

;;; ── Icon Helper ─────────────────────────────────────────────────────────────

(defun workbench-icon (fn name &optional face)
  "Call nerd-icons FN with NAME and FACE, or return an empty string.
FACE is applied via `propertize' after the icon is generated."
  (if (fboundp fn)
      (let ((icon (funcall fn name)))
        (if face (propertize icon 'face face) icon))
    ""))

(provide 'workbench-popup)
;;; tools/popup.el ends here
