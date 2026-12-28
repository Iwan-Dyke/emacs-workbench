;;; links-view.el --- Local link navigation in the current workspace -*- lexical-binding: t; -*-

(require 'workbench-display
         (expand-file-name "../tools/display" (file-name-directory (macroexp-file-name))))
(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(unless (featurep 'workbench-workspace-navigation) (load! "../tools/workspace-navigation"))
(unless (featurep 'workbench-links-location) (load! "links-location"))
(unless (featurep 'workbench-links-panel) (load! "links-panel"))
(declare-function workbench-links--open "links-location")
(declare-function workbench-links--highlight "links-panel")
(declare-function workbench-links--id "links-panel")
(declare-function workbench-links--render "links-panel")
(declare-function workbench-links--resize-p "links-panel")
(defvar workbench-panel-keys)
(defvar workbench-links--positions)
(defvar workbench-links--data)
(defvar workbench-action-local-entries)
(defvar-local workbench-links--origin nil)
(defvar-local workbench-links--rebuild nil)
(defvar-local workbench-links--pending nil)
(defvar-local workbench-links--remove nil)
(defvar-local workbench-links--frame nil)
(defvar-local workbench-links--name nil)
(defvar-local workbench-links--workspace nil)
(declare-function +workspace-current "ext:workspaces")
(declare-function workbench-workspace-leave-view "../tools/workspace-navigation")
(defvar evil-normal-state-cursor)
(declare-function workbench-canvas-watch "../tools/canvas-ui")
(declare-function workbench/trace "../workflows/trace")

(defun workbench-links--model ()
  "Read a fresh local snapshot from the current view's owner."
  (funcall workbench-links--rebuild))

(defun workbench-links--view ()
  (unless (and (derived-mode-p 'workbench-links-mode)
               (eq workbench-links--frame (selected-frame))
               (eq (+workspace-current) workbench-links--workspace))
    (user-error "Open this view from its original workspace")))

(defun workbench-links-refresh ()
  "Reread available local data. No network, test runner or new Git scan."
  (interactive)
  (workbench-links--view)
  (setq workbench-links--data (workbench-links--model))
  (workbench-links--render)
  (setq workbench-links--pending nil))

(defun workbench-links--refresh-pending (&optional window)
  "Apply coalesced changes when WINDOW returns to its owning workspace."
  (when (eq workbench-links--pending t)
    (with-selected-window (or window (selected-window))
      (when (and (eq workbench-links--pending t)
                 (eq workbench-links--frame (selected-frame))
                 (eq workbench-links--workspace (+workspace-current)))
        (condition-case nil
            (workbench-links-refresh)
          ;; A display error must never make a successful save look lost.
          (error (setq workbench-links--pending 'failed)))))))

(defun workbench-links-update-visible (rebuild)
  "Update REBUILD views now if visible, or once when next shown."
  (dolist (buffer (buffer-list))
    (when (eq (buffer-local-value 'workbench-links--rebuild buffer) rebuild)
      (with-current-buffer buffer
        (setq workbench-links--pending t)
        (when-let* ((frame workbench-links--frame)
                    ((frame-live-p frame))
                    (window (get-buffer-window buffer frame)))
          (workbench-links--refresh-pending window))))))

(defun workbench-links--move (delta)
  (workbench-links--view)
  (let* ((entries workbench-links--positions)
         (i (cl-position (workbench-links--id) entries :key #'car :test #'equal))
         (entry (nth (if i (max 0 (min (1- (length entries)) (+ i delta))) 0) entries)))
    (when entry (goto-char (cdr entry)))))
(defun workbench-links-next () (interactive) (workbench-links--move 1))
(defun workbench-links-previous () (interactive) (workbench-links--move -1))

(defun workbench-links--current ()
  "Recheck scope and location before a visit, including after a long pause."
  (workbench-links--view)
  (let* ((id (workbench-links--id))
         (match (lambda (row) (equal (plist-get row :id) id)))
         (old (seq-find match (plist-get workbench-links--data :rows)))
         (new (and old (seq-find match (plist-get (workbench-links--model) :rows)))))
    (unless old (user-error "Choose a row with j or k"))
    (unless (and new (equal (plist-get old :file) (plist-get new :file))
                 (equal (plist-get old :line) (plist-get new :line))
                 (equal (plist-get old :symbol) (plist-get new :symbol))
                 (equal (plist-get old :stop) (plist-get new :stop)))
      (user-error "Location changed. Refresh with r"))
    new))

(defun workbench-links-visit ()
  (interactive)
  (workbench-links--open (workbench-links--current)))

(defun workbench-links-trace ()
  "Open the saved code and explicitly invoke the existing local Trace command."
  (interactive)
  (let* ((row (workbench-links--current))
         (symbol (plist-get row :symbol)))
    (unless (and (eq 'source (plist-get row :kind)) symbol)
      (user-error "Choose code with a linked symbol"))
    (workbench-links--open row)
    (unless (and (not (buffer-modified-p))
                 (= (line-number-at-pos nil t) (plist-get row :line))
                 (equal (thing-at-point 'symbol t) symbol))
      (user-error "Check the saved source location, then trace with SPC c T"))
    (workbench/trace)))

(defun workbench-links-forget ()
  "Remove only the selected personal stop, leaving its project and files alone."
  (interactive)
  (let ((row (workbench-links--current)))
    (unless (and workbench-links--remove (plist-get row :stop))
      (user-error "Choose a saved step"))
    (when (yes-or-no-p "Remove this saved next step? ")
      (funcall workbench-links--remove row)
      (workbench-links-update-visible workbench-links--rebuild))))

(defun workbench-links-back ()
  "Restore the original editor or live PACE overview without resetting it."
  (interactive)
  (workbench-links--view)
  (cond ((eq (plist-get workbench-links--data :kind) 'personal)
         (workbench-workspace-leave-view 'resume))
        ((buffer-live-p workbench-links--origin) (switch-to-buffer workbench-links--origin))
        (t (quit-window))))

(defun workbench-links-click (event)
  (interactive "e")
  (mouse-set-point event)
  (when (workbench-links--id) (workbench-links-visit)))

(defvar workbench-links-mode-map (make-sparse-keymap))
(defconst workbench-links--keys
  (append '(("j" workbench-links-next) ("<down>" workbench-links-next)
            ("k" workbench-links-previous) ("<up>" workbench-links-previous)
            ("RET" workbench-links-visit) ("<return>" workbench-links-visit)
            ("r" workbench-links-refresh) ("t" workbench-links-trace)
            ("D" workbench-links-forget) ("q" workbench-links-back) ("?" workbench/find-action)
            ("<down-mouse-1>" ignore) ("<mouse-1>" workbench-links-click))
          workbench-panel-keys))
(workbench-view-bind-keys workbench-links-mode-map workbench-links--keys
                          'workbench-links-mode)

(defun workbench-links--strip ()
  (let ((w (window-body-width)))
    (cond
     ((eq workbench-links--pending 'failed) "  Out of date    r retry    q back")
     ((< w 74) (concat "  j/k move   RET open   q back" (when (> w 49) "   ? actions")))
     (t
      (concat "  j/k move    RET open    "
              (if workbench-links--remove "D remove step" "t trace code")
              "    r reread    q back" (when (> w 82) "    ? actions")
              (when (> w 112) "    C-c v text    +/- scale"))))))

(define-derived-mode workbench-links-mode special-mode "Project links"
  (buffer-disable-undo)
  (setq-local truncate-lines t line-spacing 0.24
              cursor-type nil mode-line-format nil
              header-line-format '(:eval (workbench-links--strip)))
  (setq-local evil-normal-state-cursor '(nil))
  (add-hook 'post-command-hook #'workbench-links--highlight nil t)
  (add-hook 'window-buffer-change-functions #'workbench-links--refresh-pending nil t)
  (workbench-canvas-watch #'workbench-links--render #'workbench-links--resize-p))

(defun workbench-links--buffer (name)
  "Own a distinct view per frame so returning never uses another frame's origin."
  (let* ((frame (selected-frame))
         (existing
          (seq-find (lambda (buffer)
                      (and (eq frame (buffer-local-value 'workbench-links--frame buffer))
                           (equal name (buffer-local-value 'workbench-links--name buffer))))
                    (buffer-list))))
    (workbench-view-buffer
     (if existing (buffer-name existing) (generate-new-buffer-name name))
     'workbench-links-mode)))

(defun workbench-links--release (owner value)
  "Dispose only of the private, read-only dashboards with OWNER equal to VALUE."
  (dolist (buffer (buffer-list))
    (with-current-buffer buffer
      (when (and (derived-mode-p 'workbench-links-mode)
                 (eq value (buffer-local-value owner buffer))
                 (not (buffer-modified-p)) (not buffer-file-name))
        (kill-buffer buffer)))))

(defun workbench-links--release-frame (frame)
  (workbench-links--release 'workbench-links--frame frame))

(defun workbench-links--release-workspace (workspace)
  (workbench-links--release 'workbench-links--workspace workspace))

(add-hook 'delete-frame-functions #'workbench-links--release-frame)
(add-hook 'persp-before-kill-functions #'workbench-links--release-workspace 80)
(add-hook 'workbench-workspace-change-hook #'workbench-links--refresh-pending)

(defun workbench-links-show (name data rebuild &optional remove-stop)
  "Display DATA in NAME with local callbacks REBUILD and REMOVE-STOP."
  (let ((origin (current-buffer))
        (view (workbench-links--buffer name)))
    (workbench-call-with-window-recovery
     (lambda ()
       (switch-to-buffer view)
       (unless (derived-mode-p 'workbench-links-mode) (workbench-links-mode))
       (unless (eq origin view) (setq workbench-links--origin origin))
       (unless (equal (plist-get workbench-links--data :owner) (plist-get data :owner))
         (goto-char (point-min))
         (set-window-start (selected-window) (point-min)))
       (setq workbench-links--workspace (+workspace-current)
             workbench-links--frame (selected-frame) workbench-links--name name
             workbench-links--rebuild rebuild workbench-links--remove remove-stop
             workbench-links--pending nil
             workbench-links--data data)
       (setq-local workbench-action-local-entries
                   (if remove-stop
                       '(("D" workbench-links-forget "Remove this saved next step" "forget resume"))
                     '(("t" workbench-links-trace "Trace the selected link"))))
       (workbench-links--render)))))

(provide 'workbench-links-view)
;;; links-view.el ends here
