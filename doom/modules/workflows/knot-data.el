;;; knot-data.el --- Verified asynchronous owner session -*- lexical-binding: t; -*-

(require 'workbench-knot-types
         (expand-file-name "knot-types" (file-name-directory (macroexp-file-name))))

(require 'cl-lib)
(require 'json)
(require 'subr-x)
(require 'filenotify)
(unless (featurep 'workbench-knot-snapshot) (load! "knot-snapshot"))
(declare-function workbench-knot-snapshot-get "knot-snapshot")
(declare-function workbench-knot-snapshot-assemble "knot-snapshot")
(declare-function workbench-knot-snapshot-known "knot-snapshot")
(defvar workbench-knot-snapshot-installed-hook nil
  "Functions called with the session and previous model after verification.")
(define-error 'workbench-knot-view-error "KNOT view refresh failed")
(declare-function workbench-async-run "../tools/async-eval")
(declare-function workbench-knot--configuration "knot-config")


(defvar workbench-knot-poll-seconds 30
  "Seconds between safety checks, clamped to 1..600.  Nil disables polling.")
(defvar workbench-knot-watch-enabled t
  "Use filesystem notifications. Set nil before opening to rely on polling.")
(defvar workbench-knot-debounce 0.18)
(defvar workbench-knot-timeout 90)
(defconst workbench-knot--reply-limit (* 32 1024 1024)
  "Maximum UTF-8 bytes in a single Library, Questions or note response.")
(defconst workbench-knot--limit-message "KNOT transfer exceeds the 32 MiB limit")
(defconst workbench-knot--grant-message "KNOT grant unavailable. Check the profile and reopen")
(defvar workbench-knot--directory)
(defconst workbench-knot--script
  (expand-file-name "../../../tools/knot_bridge.py" workbench-knot--directory))

(defvar workbench-knot--current nil)
(defvar-local workbench-knot--owner nil)

(defun workbench-knot--active-p (s)
  (and s (eq s workbench-knot--current)
       (equal (car (workbench-knot--config s)) (default-value 'workbench/profile))))

(defun workbench-knot--granted-p (s)
  "Recheck the dataset and executable at I/O boundaries, outside redisplay."
  (and (workbench-knot--active-p s)
       (equal (workbench-knot--config s) (ignore-errors (workbench-knot--configuration)))))

(defun workbench-knot--get (s table &optional id)
  (workbench-knot-snapshot-get (workbench-knot--model s) table id))

(defun workbench-knot--node (s &optional id)
  (when-let* ((key (or id (workbench-knot--selected s))))
    (workbench-knot--get s "nodes" key)))

(defun workbench-knot--relation (s &optional id)
  (when-let* ((key (or id (workbench-knot--edge s))))
    (workbench-knot--get s "edges" key)))

(defun workbench-knot--pins (s)
  (when-let* ((item (or (workbench-knot--relation s) (workbench-knot--node s))))
    (gethash "pins" item)))

(defun workbench-knot--request (s payload started callback)
  (pcase-let ((`(,_ ,root ,python) (workbench-knot--config s)))
    (workbench-knot--pipe
     s (list python "-I" "-X" "utf8" workbench-knot--script)
     (json-serialize (append (list :version 1 :root root) payload) :null-object nil)
     started callback)))

(defun workbench-knot--failure (reason)
  "Deliver a fixed REASON without forwarding any partial data or diagnostics."
  (let ((error (make-hash-table :test 'equal)))
    (puthash "version" 1 error)
    (puthash "error" reason error)
    error))

(defun workbench-knot--reply (text)
  "Decode exactly one versioned KNOT reply."
  (ignore-errors
    (let ((value (json-parse-string text :array-type 'list :null-object nil :false-object nil)))
      (when (equal (gethash "version" value) 1)
        (if-let* ((reason (gethash "error" value)))
            ;; Only the protocol's public recovery instructions may be displayed.
            (workbench-knot--failure
             (if (member reason
                         (list workbench-knot--limit-message
                               "Install KNOT with the knot.text/1 contract in the configured Python"
                               "Questions requires KNOT knot.text/1."
                               "Questions unavailable. Check KNOT and Node versions."
                               "Dataset changed during read" "Dataset file unavailable"
                               "Incomplete or invalid dataset JSON"
                               "KNOT validation failed or incompatible API"
                               "Identity already exists. Inspect Library before retrying"
                               "An observed note revision is required"
                               "Use KNOT curation for derived notes"))
                 reason "KNOT request failed. Check Library and retry"))
          value)))))

(defun workbench-knot--pipe (s command input started callback)
  "Register the worker with STARTED before it can deliver to CALLBACK.
Independent frames and write jobs must never cancel each other."
  (unless (workbench-knot--granted-p s) (user-error "%s" workbench-knot--grant-message))
  (let ((default-directory workbench-knot--directory) owner)
    (workbench-async-run
     (make-symbol "knot") command
     (lambda (status text)
       (when (and owner (eq s workbench-knot--current))
         (funcall callback owner
                  (cond ((not (workbench-knot--granted-p s))
                         (workbench-knot--failure workbench-knot--grant-message))
                        ((eq status 0) (workbench-knot--reply text))
                        ((eq status 'limit) (workbench-knot--failure workbench-knot--limit-message))))))
     :input input :timeout workbench-knot-timeout :label "KNOT" :private t
     :limit workbench-knot--reply-limit
     :started (lambda (proc) (setq owner proc) (funcall started proc)))
    (unless owner (error "KNOT process unavailable"))))

(defun workbench-knot--accept (s reply since)
  "Install REPLY only against the signature SINCE supplied by this read."
  (let ((state (and reply (gethash "state" reply))))
    (cond
     ((equal state "snapshot")
      (let* ((old (workbench-knot--model s))
             (data (workbench-knot-snapshot-assemble old (gethash "data" reply))))
        (setf (workbench-knot--model s) data
              (workbench-knot--signature s) (gethash "signature" reply))
        (workbench-knot--watch s (gethash "watch" reply))
        (run-hook-with-args 'workbench-knot-snapshot-installed-hook s old)))
     ((and (equal state "unchanged") (workbench-knot--model s)
           (stringp since) (not (string-empty-p since))
           (equal since (workbench-knot--signature s))))
     (t (error "Invalid snapshot")))
    (setf (workbench-knot--last s) (format-time-string "%H:%M:%S")
          (workbench-knot--stale s) nil)))

(defun workbench-knot--finish (s generation proc reply &optional since)
  (when (and (eq s workbench-knot--current) (eq proc (workbench-knot--reader s)))
    (setf (workbench-knot--reader s) nil)
    (when (= generation (workbench-knot--generation s))
      (condition-case nil
          (workbench-knot--accept s reply since)
        (workbench-knot-view-error
         ;; A verified snapshot can still have an incomplete display.
         ;; Retain the existing stale/save guard until the next good refresh.
         (setf (workbench-knot--stale s) "View refresh failed. Press r to retry"))
        (error
         (setf (workbench-knot--stale s)
               (or (and reply (gethash "error" reply))
                   "Worker failed, timed out or returned invalid data"))))
      (force-mode-line-update t))
    ;; Returning to the workspace can queue a read without advancing the
    ;; generation. A foreground refresh or a file event can advance it.
    (when (workbench-knot--pending s) (workbench-knot--refresh s))))

(defconst workbench-knot--directories
  '("graph" "notes" "notes/revisions" "sources" "sources/revisions"
    "reviews" "reviews/events" "organisation" "curation" "migration"))

(defun workbench-knot--watch-event (s dir event)
  "Ignore callbacks from a replaced directory and ordinary lock activity."
  (when (and (workbench-knot--active-p s)
             (equal (car event) (cdr (assoc dir (workbench-knot--watches s)))))
    (cond
     ((eq (nth 1 event) 'stopped)
      (setf (workbench-knot--watches s) (assoc-delete-all dir (workbench-knot--watches s))
            (workbench-knot--watch-ids s) (assoc-delete-all dir (workbench-knot--watch-ids s)))
      (workbench-knot--changed s))
     ((or (not (string-suffix-p ".lock" (or (nth 2 event) "")))
          (and (eq (nth 1 event) 'renamed) (nth 3 event)
               (not (string-suffix-p ".lock" (nth 3 event)))))
      (workbench-knot--changed s)))))

(defun workbench-knot--watch (s paths)
  "Track directory identity even when a checkout preserves the file contents."
  (when-let* ((root (nth 1 (workbench-knot--config s))))
    (dolist (name (and workbench-knot-watch-enabled (cons "." paths)))
      (when (or (equal name ".") (member name workbench-knot--directories))
        (let* ((dir (expand-file-name name root))
               (old (cdr (assoc dir (workbench-knot--watches s))))
               (identity (ignore-errors
                           (when-let* ((attrs (file-attributes dir))
                                       ((eq t (file-attribute-type attrs)))
                                       ((equal dir (file-truename dir))))
                             (file-attribute-file-identifier attrs)))))
          (unless (and old identity (file-notify-valid-p old)
                       (equal identity (cdr (assoc dir (workbench-knot--watch-ids s)))))
            (when old
              ;; Retire the descriptor before removing it. A stopped callback
              ;; can run synchronously and must not invalidate the new watch.
              (setf (workbench-knot--watches s) (assoc-delete-all dir (workbench-knot--watches s))
                    (workbench-knot--watch-ids s) (assoc-delete-all dir (workbench-knot--watch-ids s)))
              (ignore-errors (file-notify-rm-watch old)))
            (when-let* ((descriptor
                         (and identity
                              (ignore-errors
                                (file-notify-add-watch
                                 dir '(change attribute-change)
                                 (lambda (event) (workbench-knot--watch-event s dir event)))))))
              (push (cons dir descriptor) (workbench-knot--watches s))
              (push (cons dir identity) (workbench-knot--watch-ids s)))))))))

(defun workbench-knot--cancel-debounce (s)
  "Retire the file change timer for S before it can queue another read."
  (when-let* ((timer (workbench-knot--debounce s)))
    (setf (workbench-knot--debounce s) nil)
    (cancel-timer timer)))

(defun workbench-knot--refresh (s &optional force)
  (when (workbench-knot--active-p s)
    ;; A read requested now also covers any already observed file events.
    (workbench-knot--cancel-debounce s)
    (cond
     ((not (workbench-knot--granted-p s))
      (workbench-knot--unwatch s)
      (setf (workbench-knot--pending s) nil
            (workbench-knot--stale s) workbench-knot--grant-message)
      (force-mode-line-update t))
     ((workbench-knot--reader s) (setf (workbench-knot--pending s) t))
     (t
      (setf (workbench-knot--pending s) nil)
      ;; Re-arm even when the next read is unchanged or fails validation.
      (workbench-knot--watch s workbench-knot--directories)
      (let ((generation (workbench-knot--generation s))
            (since (unless (or force (workbench-knot--stale s))
                     (workbench-knot--signature s))))
        (condition-case nil
            (workbench-knot--request
             s (list :op "snapshot" :known (workbench-knot-snapshot-known (workbench-knot--model s))
                     :signature since)
             (lambda (proc) (setf (workbench-knot--reader s) proc))
             (lambda (proc reply) (workbench-knot--finish s generation proc reply since)))
          (error (setf (workbench-knot--stale s) "Cannot start KNOT Python")))
        (force-mode-line-update t))))))

(defun workbench-knot-refresh ()
  (interactive)
  (let ((s workbench-knot--current))
    (unless (workbench-knot--active-p s) (user-error "Open KNOT first"))
    (cl-incf (workbench-knot--generation s))
    (setf (workbench-knot--signature s) nil)
    (workbench-knot--refresh s t)))

(defun workbench-knot--changed (s)
  "Invalidate an in-flight read immediately, launch once after the burst."
  (when (workbench-knot--active-p s)
    (cl-incf (workbench-knot--generation s))
    (setf (workbench-knot--pending s) nil)
    (workbench-knot--cancel-debounce s)
    (let (timer)
      (setq timer (run-at-time (max 0.05 workbench-knot-debounce) nil
                               (lambda ()
                                 (when (eq timer (workbench-knot--debounce s))
                                   (setf (workbench-knot--debounce s) nil)
                                   (workbench-knot--refresh s)))))
      (setf (workbench-knot--debounce s) timer))))

(defun workbench-knot--monitor (s)
  (when (workbench-knot--granted-p s)
    (workbench-knot--watch s workbench-knot--directories))
  (when (and workbench-knot-poll-seconds (not (workbench-knot--poll s)))
    (let ((interval (min 600 (max 1 workbench-knot-poll-seconds))))
      (setf (workbench-knot--poll s)
            (run-at-time interval interval
                         (lambda ()
                           (when (and (workbench-knot--active-p s)
                                      (not (workbench-knot--reader s))
                                      (not (workbench-knot--debounce s)))
                             (workbench-knot--refresh s))))))))

(defun workbench-knot--unwatch (s)
  (let ((watches (workbench-knot--watches s)))
    (setf (workbench-knot--watches s) nil (workbench-knot--watch-ids s) nil)
    (dolist (entry watches)
      (ignore-errors (file-notify-rm-watch (cdr entry))))))

(defun workbench-knot--stop-monitor (s)
  "Release the watches, polling and workers owned by session S."
  (workbench-knot--cancel-debounce s)
  (when-let* ((timer (workbench-knot--poll s))) (cancel-timer timer))
  (setf (workbench-knot--poll s) nil (workbench-knot--pending s) nil)
  (workbench-knot--unwatch s)
  (let ((jobs (list (workbench-knot--reader s) (workbench-knot--writer s))))
    (setf (workbench-knot--reader s) nil (workbench-knot--writer s) nil)
    (dolist (p jobs)
      (when (and (processp p) (process-live-p p)) (delete-process p)))))
