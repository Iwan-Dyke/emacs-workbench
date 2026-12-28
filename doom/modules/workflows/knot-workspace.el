;;; knot-workspace.el --- One dataset and camera, one desk per frame -*- lexical-binding: t; -*-

(require 'workbench-knot-types
         (expand-file-name "knot-types" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-data
         (expand-file-name "knot-data" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-questions
         (expand-file-name "knot-questions" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-commands
         (expand-file-name "knot-commands" (file-name-directory (macroexp-file-name))))
(require 'seq)
(require 'subr-x)
(declare-function safe-persp-name "ext:persp-mode")

(defun workbench-knot--update-views (s old camera arrivals)
  "Refresh the session views after a validated snapshot replaces OLD."
  (condition-case nil
      (progn
        (workbench-knot--sync-readers s)
        (workbench-knot--sync-questions s)
        (workbench-knot--redraw s (and (not (workbench-knot--stale s))
                                       (equal camera (workbench-knot--camera s)) old))
        (when (or (not old) arrivals) (workbench-knot--animate s nil arrivals)))
    (error (signal 'workbench-knot-view-error nil))))

(defun workbench-knot--snapshot-installed (s old)
  "Update the shared graph and then each live view after installing S."
  (let ((camera (workbench-knot--camera s)))
    (workbench-knot--freeze s)
    (workbench-knot--update-views s old camera (workbench-knot--index s))))

(add-hook 'workbench-knot-snapshot-installed-hook #'workbench-knot--snapshot-installed)

(defun workbench-knot--open (config)
  (let ((s (or workbench-knot--current (make-workbench-knot--session :config config))))
    (unless (equal config (workbench-knot--config s)) (user-error "Close KNOT before changing dataset"))
    (+workspace-switch (workbench-knot--name s) t)
    (setq workbench-knot--current s)
    (workbench-knot--attach-drafts s)
    (workbench-knot--monitor s)
    (workbench-knot--arrange s)
    (workbench-knot--refresh s)))

(defun workbench-knot--closing (persp)
  (when-let* ((s workbench-knot--current)
              ((equal (safe-persp-name persp) (workbench-knot--name s))))
    (when (workbench-knot--writer s) (user-error "KNOT is finishing a note save"))
    (workbench-knot--stop s)))

(defun workbench-knot--renamed (_persp old new)
  (when-let* ((s workbench-knot--current) ((equal old (workbench-knot--name s))))
    (setf (workbench-knot--name s) new)))

(add-hook 'persp-before-kill-functions #'workbench-knot--closing)
(add-hook 'persp-renamed-functions #'workbench-knot--renamed)
(defun workbench-knot--activated (&rest _)
  ;; Let persp restore the frame before drawing or selecting any buffer.
  (when-let* ((s workbench-knot--current)
              ((equal (workbench-knot--name s) (+workspace-current-name))))
    (let ((frame (selected-frame)))
      (run-at-time
       0 nil
       (lambda ()
         (when (and (frame-live-p frame) (workbench-knot--active-p s))
           (with-selected-frame frame
             (when (equal (workbench-knot--name s) (+workspace-current-name))
               (unless (or (workbench-knot--reader s) (workbench-knot--debounce s))
                 (workbench-knot--refresh s))
               (if (and (buffer-local-value 'workbench-knot--role (window-buffer))
                        (not (eq frame (buffer-local-value 'workbench-knot--frame (window-buffer)))))
                   (workbench-knot--arrange s)
                 (workbench-knot--sync-questions s)
                 (workbench-knot--redraw s))))))))))

(defun workbench-knot--different-size-p (window)
  (not (equal (workbench-knot--panel-size window) workbench-knot--size)))

(defun workbench-knot--resize-panel (s window buffer)
  "Coalesce resize events without touching a recycled window or a live drag."
  (when (and (workbench-knot--active-p s) (window-live-p window)
             (eq buffer (window-buffer window))
             (not (eq window workbench-knot--drag-window)))
    (with-selected-window window
      (setq workbench-knot--resize nil)
      (when (workbench-knot--different-size-p window)
        (if (and (< (frame-width) (if (workbench-knot--page-p) 94 106))
                 (> (length (window-list)) 1)
                 (cl-every (lambda (w) (buffer-local-value 'workbench-knot--role (window-buffer w)))
                           (window-list)))
            (workbench-knot--arrange s)
          ;; Ignore small modeline height changes when preserving manual zoom.
          (when-let* (((eq workbench-knot--role 'graph)) (size workbench-knot--size))
            (workbench-knot--measure s window)
            (when (or (/= (car size) (window-body-width window t))
                      (> (abs (- (cadr size) (window-body-height window t)))
                         (* 2 (frame-char-height))))
              (workbench-knot--fit s)))
          (workbench-knot--render s window))))))

(defun workbench-knot--resized (frame)
  (when-let* ((s workbench-knot--current))
    (dolist (window (window-list frame 'no-minibuffer))
      (with-current-buffer (window-buffer window)
        (when workbench-knot-reader-mode (workbench-knot--resize-reader s window))
        (when (and (memq workbench-knot--role '(graph catalogue questions))
                   (workbench-knot--different-size-p window))
          (when workbench-knot--resize (cancel-timer workbench-knot--resize))
          (setq workbench-knot--resize
                (run-at-time 0.1 nil #'workbench-knot--resize-panel s window (current-buffer))))))))

(defun workbench-knot--theme (&rest _)
  (when workbench-knot--current
    ;; Both the small graph's timer and the live solver own old Canvas
    ;; geometry. Neither may paint after switching to the text graph.
    (workbench-knot--freeze workbench-knot--current)
    (workbench-knot--invalidate-views workbench-knot--current)))

(defun workbench-knot--release-frame (frame)
  (when-let* ((s workbench-knot--current))
    (when-let* ((desk (gethash frame (workbench-knot--desks s))))
      (workbench-knot--cancel-question desk)
      (remhash frame (workbench-knot--desks s)))
    (dolist (b (workbench-knot--views s))
      (when (and (buffer-live-p b) (eq frame (buffer-local-value 'workbench-knot--frame b)))
        (kill-buffer b)))
    (setf (workbench-knot--views s) (seq-filter #'buffer-live-p (workbench-knot--views s)))))

(defun workbench-knot--stop (s)
  (when (eq s workbench-knot--current)
    (setq workbench-knot--current nil)
    (maphash (lambda (_ desk) (workbench-knot--cancel-question desk))
             (workbench-knot--desks s))
    (workbench-knot--freeze s)
    (workbench-knot--stop-monitor s)
    (workbench-knot--release-readers s)
    (dolist (view (workbench-knot--views s))
      (when (buffer-live-p view) (kill-buffer view)))))

(add-hook 'persp-activated-functions #'workbench-knot--activated)
(add-hook 'window-size-change-functions #'workbench-knot--resized)
(add-hook 'workbench-frame-font-change-functions #'workbench-knot--resized)
(add-hook 'delete-frame-functions #'workbench-knot--release-frame)
(add-hook 'disable-theme-functions #'workbench-knot--theme)
(add-hook 'enable-theme-functions #'workbench-knot--theme)

;; Doom loads source. Compile the hot loops once, when all providers are
;; present (ADR 0073). Loading an individual renderer never compiles its peers.
(dolist (fn '(workbench-knot--get workbench-knot--node workbench-knot--relation workbench-knot--point
              workbench-knot--layer-p workbench-knot--neighbours workbench-knot--other
              workbench-knot-snapshot-get workbench-knot-snapshot-assemble
              workbench-knot--line workbench-knot--caption workbench-knot--dot workbench-knot--marker
              workbench-knot--arrow workbench-knot--paint-edges workbench-knot--paint
              workbench-knot--live-valid-p workbench-knot--live-apply workbench-knot--live-bounds
              workbench-knot--live-request workbench-knot--gesture-paths workbench-knot--scene
              workbench-knot--nearest workbench-knot--nearest-route workbench-knot--line-distance
              workbench-knot--relax workbench-knot--index workbench-knot--visible
              workbench-knot--title workbench-knot--screen workbench-knot--folders-for
              workbench-knot--head-text workbench-knot--search-meta workbench-knot--catalogue-ids))
  (unless (byte-code-function-p (symbol-function fn)) (byte-compile fn)))

(provide 'workbench-knot-workspace)
;;; knot-workspace.el ends here
