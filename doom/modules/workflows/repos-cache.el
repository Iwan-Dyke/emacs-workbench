;;; repos-cache.el --- Publish local Git snapshots to interested views -*- lexical-binding: t; -*-

;; A scan can succeed with an empty list. A status check refreshes the
;; existing set of checkouts, so it can never clear a failed full scan.
(require 'seq)
(declare-function workbench-async-eval "../tools/async-eval")
(defvar doom-user-dir)

(defvar workbench-repos--statuses nil
  "Cached list of repo status plists.")

(defvar workbench-repos--scan-time nil
  "Time of the latest successful local collection, not a network timestamp.")

(defvar workbench-repos--refresh-generation 0
  "Generation of the latest scan or nonempty fetch allowed to publish statuses.")

(defvar workbench-repos--stale-reason nil
  "Latest outstanding data failure, either `scan', `status', or nil.")

(defvar workbench-repos-snapshot-functions nil
  "Functions called with the original Repos buffer after an accepted result.
The owner can be dead. Consumers may read the snapshot, including its
stale reason. Refreshing a view must not initiate a new scan.")

(defun workbench-repos-cached-status (root)
  "Return the last status for exactly ROOT with its stale reason, without I/O.
The returned plist is a shallow copy.  Missing comparisons have no counts."
  (when-let* ((path (and root (directory-file-name root)))
              (row (seq-find (lambda (entry)
                               (equal path (directory-file-name (plist-get entry :path))))
                             workbench-repos--statuses)))
    (let ((copy (copy-sequence row)))
      (unless (plist-get copy :compared)
        (setf (plist-get copy :ahead) nil (plist-get copy :behind) nil))
      (plist-put copy :stale-reason workbench-repos--stale-reason))))

(defun workbench-repos-begin-refresh ()
  "Reserve the next publication for a scan or a nonempty fetch."
  (setq workbench-repos--refresh-generation (1+ workbench-repos--refresh-generation)))

(defun workbench-repos--accept-snapshot (generation owner source result)
  "Publish RESULT from SOURCE if GENERATION is still current.
Notify OWNER and other readers once, including when preserving stale rows.
A successful scan returns (t . ROWS), a status check just ROWS."
  (when (= generation workbench-repos--refresh-generation)
    (when (or (eq source 'scan) (not (eq workbench-repos--stale-reason 'scan)))
      (setq workbench-repos--stale-reason (unless result source)))
    (when result
      (setq workbench-repos--statuses (if (eq source 'scan) (cdr result) result)
            workbench-repos--scan-time (current-time)))
    ;; Failed repaints cannot mark Git as unavailable or block other consumers.
    (run-hook-wrapped
     'workbench-repos-snapshot-functions
     (lambda (fn)
       (condition-case nil
           (funcall fn owner)
         (error (message "Repos: could not repaint a view. Press r to retry")))
       nil))
    t))

(defun workbench-repos--async-status-refresh (paths callback)
  "Collect repo statuses for PATHS asynchronously, then call CALLBACK with result.
Spawns a child Emacs to run `workbench-repos--get-all-statuses' without
blocking the UI. CALLBACK receives the list of status plists, or nil on failure."
  (let* ((shell-file (expand-file-name "modules/tools/shell.el" doom-user-dir))
         (data-file (expand-file-name "modules/workflows/repos-data.el" doom-user-dir))
         (form `(progn
                  (require 'seq)
                  (require 'cl-lib)
                  (load ,shell-file nil t)
                  (load ,data-file nil t)
                  (workbench-repos--get-all-statuses ',paths))))
    (workbench-async-eval 'repos-status form callback 30 "Repos status")))

(provide 'workbench-repos-cache)
;;; repos-cache.el ends here
