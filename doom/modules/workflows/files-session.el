;;; files-session.el --- Dirvish positions across frames and reattachment -*- lexical-binding: t; -*-

(require 'seq)
(declare-function workbench-workspace-name "../system/workspace-registry")
(declare-function workbench/open-files-full-frame "../tools/files")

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
  (when (and (equal (+workspace-current-name) (workbench-workspace-name 'files))
             (workbench--files-real-dired-p))
    (set-frame-parameter
     nil 'workbench-files-position
     (cons default-directory (ignore-errors (dired-get-filename nil t))))))

(defun workbench--files-track-point ()
  "Debounce recording the Files position in the originating window."
  (when (and (fboundp '+workspace-current-name)
             (equal (+workspace-current-name) (workbench-workspace-name 'files))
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

(defun workbench--files-rebuild (frame)
  "Rebuild only if FRAME still displays the Files session that requested it."
  (when (frame-live-p frame)
    (with-selected-frame frame
      (set-frame-parameter frame 'workbench-files-rebuild-timer nil)
      (set-buffer (window-buffer))
      (when (and (equal (+workspace-current-name) (workbench-workspace-name 'files))
                 (not (workbench--files-dirvish-layout-active-p)))
        (let ((position (frame-parameter frame 'workbench-files-position)))
          (workbench/open-files-full-frame (car position) (cdr position)))))))

(defun workbench--files-workspace-full-frame (&rest _)
  "Rebuild Dirvish after persp restores this frame's windows."
  (when (and (fboundp '+workspace-current-name)
             (equal (+workspace-current-name) (workbench-workspace-name 'files))
             (display-graphic-p)
             (not (frame-parameter nil 'workbench-files-rebuild-timer)))
    (let ((frame (selected-frame)))
      (set-frame-parameter frame 'workbench-files-rebuild-timer
                           (run-at-time 0 nil (lambda () (workbench--files-rebuild frame)))))))

(defvar workbench--files-detached-position nil
  "Files position from the last graphical frame, for daemon reattachment.")

(defun workbench--files-cancel-frame (frame)
  "Retire FRAME's pending position tracker and delayed rebuild."
  (dolist (key '(workbench-files-track-timer workbench-files-rebuild-timer))
    (when-let* ((timer (frame-parameter frame key)))
      (cancel-timer timer)
      (set-frame-parameter frame key nil))))

(defun workbench-files-close ()
  "Drop per-frame browsing state on explicit close, not on a trip Home."
  (setq workbench--files-detached-position nil)
  (dolist (frame (frame-list))
    (workbench--files-cancel-frame frame)
    (set-frame-parameter frame 'workbench-files-position nil)))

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
(add-hook 'delete-frame-functions #'workbench--files-cancel-frame)
(add-hook 'after-make-frame-functions #'workbench--files-restore-detached-position)
