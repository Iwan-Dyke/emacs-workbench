;;; knot-data.el --- Verified asynchronous owner session -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'json)
(require 'subr-x)
(require 'filenotify)

(defvar workbench-knot-poll-seconds 30
  "Seconds between safety checks, clamped to 1..600.  Nil disables polling.")
(defvar workbench-knot-watch-enabled t
  "Use filesystem notifications. Set nil before opening to rely on polling.")
(defvar workbench-knot-debounce 0.18)
(defvar workbench-knot-timeout 90)
(defvar workbench-knot--directory)
(defconst workbench-knot--script
  (expand-file-name "../../../tools/knot_bridge.py" workbench-knot--directory))

;; One data owner per daemon. Frames own their actual windows and pixel buffers.
(cl-defstruct (workbench-knot--session (:conc-name workbench-knot--))
  config model folders signature last stale reader writer debounce poll watches watch-ids
  (generation 0) pending simulation wheel paused stages (name "KNOT") views
  (desks (make-hash-table :test 'eq))
  (positions (make-hash-table :test 'equal))
  (library t) inspector selected edge anchor overview filter layer back forward
  (depth 1) (zoom 1.0) (x 0) (y 0) (width 800) (height 600))

(defvar workbench-knot--current nil)
(defvar-local workbench-knot--owner nil)

(defun workbench-knot--active-p (s)
  (and s (eq s workbench-knot--current)
       (equal (car (workbench-knot--config s)) workbench/profile)))

(defun workbench-knot--get (s table &optional id)
  (when-let* ((model (workbench-knot--model s))
              (rows (gethash table model)))
    (if id (gethash id rows) rows)))

(defun workbench-knot--node (s &optional id)
  (when-let* ((key (or id (workbench-knot--selected s))))
    (workbench-knot--get s "nodes" key)))

(defun workbench-knot--relation (s &optional id)
  (when-let* ((key (or id (workbench-knot--edge s))))
    (workbench-knot--get s "edges" key)))

(defun workbench-knot--known (s)
  "Send a bounded map of block digests. Avoid a pipe stall on large Libraries."
  (let ((known (make-hash-table :test 'equal)))
    (puthash "question_stamp" (workbench-knot--get s "question_stamp") known)
    (puthash "blocks" (vconcat (workbench-knot--get s "blocks")) known)
    known))

(defun workbench-knot--assemble (s data)
  "Resolve references in private DATA before publishing it."
  (when (gethash "question_stamp" data)
    (unless (stringp (gethash "question_input" data))
      (unless (and (equal (gethash "question_stamp" data)
                          (workbench-knot--get s "question_stamp"))
                   (stringp (workbench-knot--get s "question_input")))
        (error "Unknown Questions base"))
      (puthash "question_input" (workbench-knot--get s "question_input") data)))
  (dolist (name '("nodes" "edges" "sources" "bodies"))
    (let ((table (gethash name data)))
      (maphash (lambda (id row)
                 (let ((old (workbench-knot--get s name id)))
                   (cond ((null row) (puthash id (or old (error "Unknown base")) table))
                         ;; A changed block includes unchanged neighbours.
                         ;; Retain their object identity for incremental redraw.
                         ((and old
                               (if (stringp row) (equal row old)
                                 (and (stringp (gethash "stamp" row))
                                      (equal (gethash "stamp" row) (gethash "stamp" old)))))
                          (puthash id old table)))))
               table)))
  (let ((nodes (gethash "nodes" data)) (order (gethash "order" data 'missing))
        (edges (gethash "edges" data)) (sources (gethash "sources" data))
        (seen (make-hash-table :test 'equal))
        (outgoing (make-hash-table :test 'equal))
        (incoming (make-hash-table :test 'equal)))
    (unless (and (listp order) (= (length order) (hash-table-count nodes)))
      (error "Bad index size"))
    (dolist (id order)
      (let ((node (gethash id nodes)))
        (unless (and (not (gethash id seen)) (stringp (gethash "title" node))
                     (or (equal (gethash "type" node) "entity")
                         (and (equal (gethash "type" node) "note")
                              (gethash (gethash "revision" node) sources)))
                     (cl-every (lambda (pin) (gethash (gethash "revision" pin) sources))
                               (gethash "pins" node)))
          (error "Bad node"))
        (dolist (key (gethash "edges" node))
          (let* ((edge (gethash key edges))
                 (from (equal id (gethash "from" edge))) (to (equal id (gethash "to" edge))))
            (unless (or from to) (error "Unrelated edge"))
            (when from (puthash key t outgoing))
            (when to (puthash key t incoming))))
        (puthash id t seen)))
    (maphash (lambda (_ source)
               (unless (stringp (gethash (gethash "body" source) (gethash "bodies" data)))
                 (error "Missing body")))
             sources)
    (maphash (lambda (key edge)
               (unless (and (stringp (gethash "label" edge)) (gethash key outgoing)
                            (or (gethash "literal" edge) (gethash key incoming))
                            (cl-every (lambda (pin) (gethash (gethash "revision" pin) sources))
                                      (gethash "pins" edge)))
                 (error "Bad relationship")))
             edges))
  data)

(defun workbench-knot--request (s payload callback)
  (pcase-let ((`(,_ ,root ,python) (workbench-knot--config s)))
    (workbench-knot--pipe
     s (list python "-I" "-X" "utf8" workbench-knot--script)
     (json-serialize (append (list :version 1 :root root) payload) :null-object nil)
     callback)))

(defun workbench-knot--pipe (s command input callback)
  "Run one private pipe exchange. No knowledge in argv, process names or logs."
  (let* ((default-directory workbench-knot--directory)
         (coding-system-for-write 'utf-8-unix)
         (out (generate-new-buffer " *knot-response*"))
         (err (generate-new-buffer " *knot-errors*"))
         (proc nil) (timeout nil))
    (condition-case nil
        (progn
          (setq proc
                (make-process
                 :name "knot" :buffer out :stderr err :noquery t
                 :command command
                 :connection-type 'pipe :coding 'utf-8-unix
                 :sentinel
                 (lambda (p _)
                   (when (memq (process-status p) '(exit signal failed))
                     (when timeout (cancel-timer timeout))
                     (let ((reply
                            (ignore-errors
                              (when (and (eq (process-status p) 'exit)
                                         (zerop (process-exit-status p)))
                                (with-current-buffer out
                                  (goto-char (point-min))
                                  (let ((value (json-parse-buffer :array-type 'list
                                                                  :null-object nil :false-object nil)))
                                    (skip-chars-forward " \t\n\r")
                                    (and (eobp) (equal (gethash "version" value) 1) value)))))))
                       (dolist (b (list out err)) (when (buffer-live-p b) (kill-buffer b)))
                       (when (workbench-knot--active-p s)
                         (funcall callback p reply)))))))
          (setq timeout (run-at-time workbench-knot-timeout nil
                                     (lambda () (when (and proc (process-live-p proc)) (delete-process proc)))))
          (process-send-string proc input)
          (process-send-eof proc)
          proc)
      (error
       (when timeout (cancel-timer timeout))
       (when (and proc (process-live-p proc)) (delete-process proc))
       (dolist (b (list out err)) (when (buffer-live-p b) (kill-buffer b)))
       (error "KNOT process unavailable")))))

(defun workbench-knot--accept (s reply)
  (let ((state (and reply (gethash "state" reply))))
    (cond
     ((equal state "snapshot")
      (let ((old (workbench-knot--model s))
            (camera (workbench-knot--camera s))
            (data (workbench-knot--assemble s (gethash "data" reply))))
        (workbench-knot--freeze s)
        (setf (workbench-knot--model s) data
              (workbench-knot--signature s) (gethash "signature" reply))
        (let ((arrivals (workbench-knot--index s)))
          (workbench-knot--watch s (gethash "watch" reply))
          (workbench-knot--sync-readers s)
          (workbench-knot--sync-questions s)
          (workbench-knot--redraw s (and (equal camera (workbench-knot--camera s)) old))
          (when (or (not old) arrivals) (workbench-knot--animate s nil arrivals)))))
     ((and (equal state "unchanged") (workbench-knot--model s)))
     (t (error "Invalid snapshot")))
    (setf (workbench-knot--last s) (format-time-string "%H:%M:%S")
          (workbench-knot--stale s) nil)))

(defun workbench-knot--finish (s generation proc reply)
  (when (and (workbench-knot--active-p s) (eq proc (workbench-knot--reader s)))
    (setf (workbench-knot--reader s) nil)
    (if (/= generation (workbench-knot--generation s))
        (when (workbench-knot--pending s) (workbench-knot--refresh s))
      (condition-case nil
          (workbench-knot--accept s reply)
        (error
         (setf (workbench-knot--stale s)
               (or (and reply (gethash "error" reply))
                   "Worker failed, timed out or returned invalid data"))))
      (force-mode-line-update t))))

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
  "Track directories by identity. A checkout can replace a tree with identical bytes."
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

(defun workbench-knot--refresh (s &optional force)
  (when (workbench-knot--active-p s)
    (if (workbench-knot--reader s)
        (setf (workbench-knot--pending s) t)
      (setf (workbench-knot--pending s) nil)
      ;; Re-arm even when the next read is unchanged or fails validation.
      (workbench-knot--watch s workbench-knot--directories)
      (let ((generation (workbench-knot--generation s)))
        (condition-case nil
            (setf (workbench-knot--reader s)
                  (workbench-knot--request
                   s (list :op "snapshot" :known (workbench-knot--known s)
                           :signature (unless (or force (workbench-knot--stale s))
                                        (workbench-knot--signature s)))
                   (lambda (proc reply) (workbench-knot--finish s generation proc reply))))
          (error (setf (workbench-knot--stale s) "Cannot start KNOT Python")))
        (force-mode-line-update t)))))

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
    (when-let* ((timer (workbench-knot--debounce s))) (cancel-timer timer))
    (setf (workbench-knot--debounce s)
          (run-at-time (max 0.05 workbench-knot-debounce) nil
                       (lambda ()
                         (setf (workbench-knot--debounce s) nil)
                         (workbench-knot--refresh s))))))

(defun workbench-knot--monitor (s)
  (workbench-knot--watch s workbench-knot--directories)
  (when (and workbench-knot-poll-seconds (not (workbench-knot--poll s)))
    (let ((interval (min 600 (max 1 workbench-knot-poll-seconds))))
      (setf (workbench-knot--poll s)
            (run-at-time interval interval
                         (lambda ()
                           (when (and (workbench-knot--active-p s)
                                      (not (workbench-knot--reader s))
                                      (not (workbench-knot--debounce s)))
                             (workbench-knot--refresh s))))))))

(defun workbench-knot--stop (s)
  (when (eq s workbench-knot--current)
    (setq workbench-knot--current nil)
    (maphash (lambda (_ desk) (workbench-knot--cancel-question desk))
             (workbench-knot--desks s))
    (workbench-knot--freeze s)
    (dolist (timer (list (workbench-knot--debounce s) (workbench-knot--poll s)))
      (when timer (cancel-timer timer)))
    (dolist (entry (workbench-knot--watches s))
      (ignore-errors (file-notify-rm-watch (cdr entry))))
    (dolist (p (list (workbench-knot--reader s) (workbench-knot--writer s)))
      (when (and p (process-live-p p)) (delete-process p)))
    (workbench-knot--release-readers s)
    (dolist (view (workbench-knot--views s))
      (when (buffer-live-p view) (kill-buffer view)))))
