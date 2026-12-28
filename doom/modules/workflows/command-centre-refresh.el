;;; command-centre-refresh.el --- Collect and render the selected dashboard -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'workbench-command-centre-session
         (expand-file-name "command-centre-session" (file-name-directory (macroexp-file-name))))
(require 'workbench-command-centre-surface
         (expand-file-name "command-centre-surface" (file-name-directory (macroexp-file-name))))
(require 'workbench-command-centre-text
         (expand-file-name "command-centre-text" (file-name-directory (macroexp-file-name))))
(require 'workbench-command-centre-team
         (expand-file-name "command-centre-team" (file-name-directory (macroexp-file-name))))
(require 'workbench-command-centre-svg
         (expand-file-name "command-centre-svg" (file-name-directory (macroexp-file-name))))
(require 'workbench-command-centre-data
         (expand-file-name "command-centre-data" (file-name-directory (macroexp-file-name))))
(require 'workbench-command-centre-canvas
         (expand-file-name "command-centre-canvas" (file-name-directory (macroexp-file-name))))
(require 'workbench-delivery
         (expand-file-name "delivery" (file-name-directory (macroexp-file-name))))
(declare-function workbench-async-eval "../tools/async-eval")
(declare-function workbench-jira--config-form "../tools/jira")
(declare-function workbench-jira-refresh-consumer "../tools/jira")

(defun workbench-cc--viewport (window)
  "Return pixel dimensions, SVG backing scale and type zoom for WINDOW.
The wide layout needs room for its repository status and timestamp columns."
  (let* ((width (window-body-width window t))
         (frame (window-frame window))
         (zoom (max 100 (workbench-view-font-zoom frame))))
    (list width (window-body-height window t)
          (and (>= (* 100 width) (* 680 zoom))
               (workbench-view-graphics-p frame) (image-type-available-p 'svg)
               (max 1 (or (and (fboundp 'frame-scale-factor) (frame-scale-factor frame)) 1)))
          zoom)))

(defun workbench-cc--render (data)
  "Render individual DATA for the actual window displaying the dashboard."
  (let* ((buffer (workbench-view-buffer workbench-cc--buffer-name 'workbench-cc-mode))
         (window (workbench-view-window buffer))
         (viewport (workbench-cc--viewport window)))
    (with-current-buffer buffer
      (if (nth 2 viewport)
          (apply #'workbench-cc--render-svg data viewport)
        (workbench-cc--render-compact data))
      (setq workbench-cc--last-viewport viewport))
    buffer))

(defun workbench-cc--effective-view ()
  "Return the view to use, falling back from `jira-canvas' to `team-lead'.
The canvas board needs a graphical frame and Emacs with the `canvas' image type."
  (cond ((and (eq workbench/command-centre-view 'delivery)
              (not (workbench-delivery--work-profile-p))) 'ic)
        ((and (eq workbench/command-centre-view 'jira-canvas)
              (not (workbench-cc-canvas-available-p))) 'team-lead)
        (t workbench/command-centre-view)))

(defun workbench-cc--render-current ()
  "Render the current cached data without refetching."
  (let ((view (workbench-cc--effective-view)))
    (cond
     ((eq view 'delivery) (workbench-delivery-render))
     (workbench-cc--data
      (when-let* ((buffer (get-buffer workbench-cc--buffer-name)))
        (with-current-buffer buffer
          (workbench-delivery--leave)
          ;; The board bindings must not take over native views.
          (unless (eq view 'jira-canvas) (workbench-cc-canvas-clear))))
      (pcase view
        ('jira-canvas (workbench-cc--render-jira-canvas workbench-cc--data))
        ('team-lead (workbench-cc--render-team-lead workbench-cc--data))
        (_ (workbench-cc--render workbench-cc--data)))))))

(defun workbench-cc--async-collect (callback)
  "Run data collection asynchronously, calling CALLBACK with the result plist.
Spawns a child Emacs via `workbench-async-eval' that loads the data module
and runs the appropriate collect function. CALLBACK receives the parsed
plist on success, or nil on failure."
  (let* ((shell-file (expand-file-name "modules/tools/shell.el" doom-user-dir))
         (jira-file (expand-file-name "modules/tools/jira.el" doom-user-dir))
         (repos-data-file (expand-file-name "modules/workflows/repos-data.el" doom-user-dir))
         (data-file (expand-file-name "modules/workflows/command-centre-data.el"
                                      doom-user-dir))
         (view (workbench-cc--effective-view))
         (form `(progn
                  (require 'seq)
                  (load ,shell-file nil t)
                  ,(workbench-jira--config-form)
                  (load ,jira-file nil t)
                  (load ,repos-data-file nil t)
                  (load ,data-file nil t)
                  (let ((result ,(pcase view
                                   ('delivery (workbench-delivery--collect-form))
                                   ('jira-canvas '(workbench-cc--collect-jira-canvas))
                                   ('team-lead '(workbench-cc--collect-team-lead))
                                   (_ '(workbench-cc--collect-all)))))
                    result))))
    (workbench-async-eval 'cc form (workbench-jira-refresh-consumer callback)
                          60 "Command centre")))

(defun workbench-cc--report-refresh (view buffer)
  "Report any incomplete queues in the refreshed VIEW displayed by BUFFER."
  (if-let* (((eq view 'jira-canvas))
            ((buffer-live-p buffer))
            (state (buffer-local-value 'workbench-cc-canvas--state buffer))
            (warning (plist-get (plist-get state :model) :warning)))
      (message "Jira board: %s. Press R to retry." warning)
    (message "Command centre: refreshed")))

(defun workbench-cc-refresh ()
  "Refetch data asynchronously and refresh the command centre dashboard."
  (interactive)
  (message "Command centre: fetching...")
  (let ((view (workbench-cc--effective-view))
        (request (workbench-cc--begin-refresh))
        (owner (get-buffer workbench-cc--buffer-name)))
    (workbench-cc--async-collect
     (lambda (data)
       (workbench-cc--merge-personal-data view data request)
       (when (and (eq request workbench-cc--latest-refresh)
                  (workbench-cc--owner-p owner))
         (workbench-cc--record-refresh data)
         (cond
          ((not (eq view (workbench-cc--effective-view)))
           (workbench-cc-refresh))
          ((or data (eq view 'delivery))
           (when (eq view 'delivery)
             (setq data (workbench-delivery--merge workbench-cc--data data request)))
           (when (workbench-cc--publish request data)
             (workbench-cc--render-current)
             (if (eq view 'delivery)
                 (with-current-buffer owner (workbench-delivery--after-refresh))
               (workbench-cc--report-refresh view owner))))
          (t
           (when (and workbench-cc--data (eq view 'jira-canvas))
             ;; Keep the last snapshot and make the failure survive redisplay.
             (when (workbench-cc--publish
                    request (plist-put (copy-sequence workbench-cc--data) :refresh-failed t))
               (workbench-cc--render-current)))
           (unless workbench-cc--data
             (with-current-buffer owner
               (let ((inhibit-read-only t))
                 (erase-buffer)
                 (insert "Command centre unavailable. Press R to retry."))))
           (message "Command centre: fetch failed. Press R to retry."))))))))

(defun workbench-cc-refresh-sync ()
  "Refetch data synchronously (blocking). Use for startup or debugging."
  (interactive)
  (message "Command centre: fetching data...")
  (let ((view (workbench-cc--effective-view))
        (request (workbench-cc--begin-refresh)))
    (funcall
     (workbench-jira-refresh-consumer
      (lambda (data)
        (workbench-cc--merge-personal-data view data request)
        (when (workbench-cc--publish request data)
          (workbench-cc--render-current)
          (workbench-cc--report-refresh view (get-buffer workbench-cc--buffer-name)))))
     (pcase view
       ('delivery (workbench-delivery--sync request))
       ('jira-canvas (workbench-cc--collect-jira-canvas))
       ('team-lead (workbench-cc--collect-team-lead))
       (_ (workbench-cc--collect-all))))))

(defun workbench-cc-redraw ()
  "Redraw the command centre from cached data (instant)."
  (interactive)
  (if workbench-cc--data
      (workbench-cc--render-current)
    (workbench-cc-refresh)))

(defun workbench-cc--maybe-refresh (&rest _)
  "Refresh while the command centre owns the shared Jira data service.
Continue when hidden so Org consumers receive current personal tickets."
  (when (workbench-cc--owner-p (get-buffer workbench-cc--buffer-name))
    (workbench-cc-refresh)))

(provide 'workbench-command-centre-refresh)
;;; command-centre-refresh.el ends here
