;;; workflows/slides-library-watch.el --- Visible library change detection -*- lexical-binding: t; -*-

(require 'filenotify)
(require 'seq)
(require 'subr-x)

(defcustom workbench-slide-library-refresh-seconds 30
  "Recheck visible slide folders after this many seconds without a change.
File notifications usually refresh sooner. Nil disables automatic updates."
  :type '(choice (const :tag "Manual only" nil) (integer :tag "Seconds"))
  :group 'workbench)

(defvar-local workbench-slide-watch--directories nil "Directory to (descriptor . identity).")
(defvar-local workbench-slide-watch--refresh nil)
(defvar-local workbench-slide-watch--timer nil)
(defvar-local workbench-slide-watch--pending nil)

(defun workbench-slide-watch-pause ()
  "Stop the clock for a scan. Changes during the read queue one follow-up."
  (when workbench-slide-watch--timer (cancel-timer workbench-slide-watch--timer))
  (setq workbench-slide-watch--timer nil workbench-slide-watch--pending nil))

(defun workbench-slide-watch--fire (owner timer)
  "Never wake a hidden library or a timer's replacement."
  (when (buffer-live-p owner)
    (with-current-buffer owner
      (when (eq timer workbench-slide-watch--timer)
        (workbench-slide-watch-pause)
        (cond ((not workbench-slide-library-refresh-seconds) (workbench-slide-watch-stop))
              ((get-buffer-window owner 'visible) (funcall workbench-slide-watch--refresh))
              (t (workbench-slide-watch--schedule)))))))

(defun workbench-slide-watch--schedule ()
  "Use a single clock for coalescing bursts and catching missed notifications."
  (when workbench-slide-watch--timer (cancel-timer workbench-slide-watch--timer))
  (let ((owner (current-buffer)) timer)
    (setq timer
          (run-at-time
           (if workbench-slide-watch--pending 0.4 (max 1 workbench-slide-library-refresh-seconds))
           nil (lambda () (workbench-slide-watch--fire owner timer))))
    (setq workbench-slide-watch--timer timer)))

(defun workbench-slide-watch--changed (&optional window)
  "Coalesce file events. Also check on return, when WINDOW shows this library."
  (when (and workbench-slide-watch--refresh workbench-slide-library-refresh-seconds
             (not workbench-slide-watch--pending)
             (or (null window) (eq (window-buffer window) (current-buffer))))
    (setq workbench-slide-watch--pending t)
    ;; A nil timer means a scan is running. Its completion arms the next one.
    (when workbench-slide-watch--timer (workbench-slide-watch--schedule))))

(defun workbench-slide-watch--event (owner dir event)
  "Ignore stale descriptors and noisy writes to unrelated files."
  (when (buffer-live-p owner)
    (with-current-buffer owner
      (when (and workbench-slide-watch--directories
                 (equal (car event) (car (gethash dir workbench-slide-watch--directories))))
        (let ((action (nth 1 event)) (case-fold-search t))
          (when (eq action 'stopped) (remhash dir workbench-slide-watch--directories))
          ;; Creation and removal may be entire subtrees, including empty ones.
          (when (or (memq action '(created deleted renamed stopped))
                    (string-match-p (rx (or (seq "-export/" (+ (not "/")) ".png")
                                            (seq "." (or "org" "md" "markdown" "ppt" "pptx"
                                                         "pps" "ppsx" "pdf"))) eos)
                                    (or (nth 2 event) "")))
            (workbench-slide-watch--changed)))))))

(defun workbench-slide-watch--remove (dir)
  (let ((entry (gethash dir workbench-slide-watch--directories)))
    ;; Removing a watch can synchronously deliver its final 'stopped event.
    (remhash dir workbench-slide-watch--directories)
    (when entry (ignore-errors (file-notify-rm-watch (car entry))))))

(defun workbench-slide-watch--reconcile (dirs)
  "Watch the worker's bounded DIRS, retaining valid handles across scans."
  (unless workbench-slide-watch--directories
    (setq workbench-slide-watch--directories (make-hash-table :test 'equal)))
  (let ((owner (current-buffer)))
    (dolist (dir (hash-table-keys workbench-slide-watch--directories))
      (unless (seq-contains-p dirs dir #'equal) (workbench-slide-watch--remove dir)))
    (seq-doseq (dir dirs)
      (let* ((old (gethash dir workbench-slide-watch--directories))
             (id (ignore-errors
                   (when-let* (((not (file-remote-p dir)))
                               (attrs (file-attributes dir))
                               ((eq t (file-attribute-type attrs))))
                     (file-attribute-file-identifier attrs)))))
        (unless (and old id (equal id (cdr old)) (file-notify-valid-p (car old)))
          (workbench-slide-watch--remove dir)
          (when-let* ((id)
                      (handle (ignore-errors
                                (file-notify-add-watch
                                 dir '(change attribute-change)
                                 (apply-partially #'workbench-slide-watch--event owner dir)))))
            (puthash dir (cons handle id) workbench-slide-watch--directories)))))))

(defun workbench-slide-watch-stop ()
  "Release this library's timers and watches, even during a mode change."
  (workbench-slide-watch-pause)
  (setq workbench-slide-watch--refresh nil)
  (remove-hook 'window-buffer-change-functions #'workbench-slide-watch--changed t)
  (when workbench-slide-watch--directories
    (mapc #'workbench-slide-watch--remove (hash-table-keys workbench-slide-watch--directories))
    (setq workbench-slide-watch--directories nil)))

(defun workbench-slide-watch-update (dirs refresh)
  "After a scan, track DIRS and call REFRESH only for a visible library.
Keep previous handles on a worker failure. Poll even with no watch backend."
  (if (not workbench-slide-library-refresh-seconds)
      (workbench-slide-watch-stop)
    (setq workbench-slide-watch--refresh refresh)
    (add-hook 'window-buffer-change-functions #'workbench-slide-watch--changed nil t)
    (when (vectorp dirs) (workbench-slide-watch--reconcile dirs))
    (workbench-slide-watch--schedule)))

(provide 'workbench-slides-library-watch)
;;; slides-library-watch.el ends here
