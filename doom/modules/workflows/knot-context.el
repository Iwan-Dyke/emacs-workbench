;;; knot-context.el --- Native note navigation alongside the editor -*- lexical-binding: t; -*-

(require 'workbench-knot-types
         (expand-file-name "knot-types" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-reader
         (expand-file-name "knot-reader" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-tabs
         (expand-file-name "knot-tabs" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-ui
         (expand-file-name "knot-ui" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-physics
         (expand-file-name "knot-physics" (file-name-directory (macroexp-file-name))))

(declare-function workbench-knot--active-p "knot-data")
(declare-function workbench-knot--get "knot-data")
(declare-function workbench-knot--node "knot-data")
(defvar workbench-knot--owner)

(defun workbench-knot--reader-width (s)
  "Adapt the reading column. Never replace a user's split or a conflict view."
  (let* ((desk (workbench-knot--desk-for s))
         (windows (window-list nil 'no-minibuffer))
         (context (seq-find
                   (lambda (w) (with-current-buffer (window-buffer w)
                                 (and (eq workbench-knot--owner s)
                                      (eq workbench-knot--role 'context)))) windows))
         (wide (and (not (workbench-knot--desk-full desk))
                    (not workbench-knot--historical) (>= (frame-width) 112)
                    (workbench-knot--node s workbench-knot--note-id))))
    (set-window-parameter nil 'workbench-knot-width (frame-width))
    (cond
     ((and context (not wide) (= 2 (length windows))) (delete-window context))
     ((and wide (not (cdr windows)))
      (let ((side (split-window nil (- (min 39 (/ (window-total-width) 3))) 'left)))
        (set-window-buffer side (workbench-knot--view s 'context))
        (workbench-knot--render s side))))
    (let ((margin (if workbench-knot--reading-faces
                      (max 0 (/ (- (window-total-width) 90) 2)) 0)))
      (set-window-margins nil margin margin))))

(defun workbench-knot--resize-reader (s window)
  "Defer window operations until after the resize hook."
  (when (and workbench-knot--reading-faces (eq workbench-knot--owner s)
             (not (equal (frame-width (window-frame window))
                         (window-parameter window 'workbench-knot-width))))
    (when workbench-knot--resize (cancel-timer workbench-knot--resize))
    (let ((buffer (current-buffer)))
      (setq workbench-knot--resize
            (run-at-time 0.1 nil
                         (lambda ()
                           (when (and (workbench-knot--active-p s) (window-live-p window)
                                      (eq buffer (window-buffer window)))
                             (with-selected-window window
                               (when (and workbench-knot--reading-faces
                                          (not workbench-knot--conflict))
                                 (workbench-knot--reader-width s))))))))))

(defun workbench-knot--reader-layout (s buffer &optional back)
  "Open BUFFER in its real major mode. Track only links followed from a reader."
  (let* ((desk (workbench-knot--desk-for s))
         (history (buffer-local-value 'workbench-knot--historical buffer))
         (id (buffer-local-value 'workbench-knot--note-id buffer))
         (full (workbench-knot--desk-full desk)))
    (unless back
      (if (eq workbench-knot--role 'context)
          (when-let* ((previous (workbench-knot--find-reader s (workbench-knot--desk-reading desk) nil))
                      (window (get-buffer-window previous)))
            (push (list previous (window-point window) (window-start window))
                  (workbench-knot--desk-trail desk)))
        (setf (workbench-knot--desk-trail desk) nil)))
    (setf (workbench-knot--desk-reading desk) (unless history id))
    (when (and (not history) (workbench-knot--node s id))
      (setf (workbench-knot--desk-visits desk)
            (cons id (seq-take (remove id (workbench-knot--desk-visits desk)) 5))))
    (delete-other-windows)
    (switch-to-buffer buffer)
    (workbench-knot--reading-style (not full))
    (workbench-knot--reader-width s)))

(defun workbench-knot--toggle-reading (s)
  (let* ((desk (workbench-knot--desk-for s))
         (b (if workbench-knot-reader-mode (current-buffer)
              (workbench-knot--find-reader s (workbench-knot--desk-reading desk) nil))))
    (when (buffer-live-p b)
      (setf (workbench-knot--desk-full desk) (not (workbench-knot--desk-full desk)))
      (workbench-knot--reader-layout s b t))))

(defun workbench-knot--reader-back (s)
  (let ((desk (workbench-knot--desk-for s)) previous)
    (while (and (workbench-knot--desk-trail desk) (not (buffer-live-p (car previous))))
      (setq previous (pop (workbench-knot--desk-trail desk))))
    (if (and (buffer-live-p (car previous))
             (eq s (buffer-local-value 'workbench-knot--owner (car previous))))
        (progn
          (workbench-knot--reader-layout s (car previous) t)
          (goto-char (min (point-max) (nth 1 previous)))
          (set-window-start nil (min (point) (nth 2 previous)) t))
      (workbench-knot--arrange s))))

(defun workbench-knot--read (s id &optional pin)
  "Open exactly PIN's revision, or the native note ID at its current head."
  (let* ((revision (if pin (gethash "revision" pin) (gethash "revision" (workbench-knot--node s id))))
         (source (and revision (workbench-knot--get s "sources" revision)))
         (key (if pin revision id)))
    (unless source (user-error "No verified source available"))
    (let ((b (or (workbench-knot--find-reader s key (and pin t))
                 (generate-new-buffer (if pin "*KNOT pinned*" "*KNOT note*")))))
      (unless (buffer-local-value 'workbench-knot-reader-mode b)
        (workbench-knot--populate s b key revision (and pin t)))
      (workbench-knot--freeze s)
      (workbench-knot--save-place s)
      (workbench-knot--reader-layout s b)
      (when pin
        (widen)
        (let* ((locator (gethash "locator" pin))
               (offset (or (gethash "character_offset" pin)
                           (and locator (gethash "characterOffset" locator))))
               (quote (gethash "quote" pin)))
          (remove-overlays (point-min) (point-max) 'workbench-knot-pin t)
          (goto-char (point-min))
          (cond (offset (forward-char (if (stringp offset) (string-to-number offset) offset)))
                ((and locator (gethash "startLine" locator))
                 (forward-line (1- (string-to-number (format "%s" (gethash "startLine" locator)))))))
          (when (and quote (not (looking-at-p (regexp-quote quote)))
                     (search-forward quote nil t))
            (goto-char (match-beginning 0)))
          (when (and quote (looking-at-p (regexp-quote quote)))
            (let ((ov (make-overlay (point) (+ (point) (length quote)))))
              (overlay-put ov 'workbench-knot-pin t)
              (overlay-put ov 'face 'highlight))))))))

(defun workbench-knot-return ()
  (interactive)
  (let ((s workbench-knot--owner))
    (unless (workbench-knot--active-p s) (user-error "Reopen KNOT for this profile"))
    (+workspace-switch (workbench-knot--name s) t)
    (workbench-knot--reader-back s)))

(provide 'workbench-knot-context)
;;; knot-context.el ends here
