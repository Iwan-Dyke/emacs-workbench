;;; workflows/repos-queue.el --- Pace remote Git operations -*- lexical-binding: t; -*-

;; One queue per profile daemon, shared across frames, worktrees and commands.
;; A concurrency cap alone doesn't bound the rate of short Git requests.

(require 'cl-lib)
(require 'subr-x)
(declare-function workbench-repos--git-environment "repos-data")
(declare-function workbench-repos--pull-refusal "repos-data")
(declare-function workbench-repos--async-status-refresh "repos-cache")
(declare-function workbench-repos--accept-snapshot "repos-cache")
(declare-function workbench-repos-begin-refresh "repos-cache")
(declare-function workbench-async-cancel "../tools/async-eval")
(defvar workbench-repos--buffer-name)
(defvar workbench-repos--statuses)
(defvar workbench-repos--refresh-generation)

(defvar workbench-repos-network-interval 3
  "Minimum seconds between Git network starts, even across batches.")
(defvar workbench-repos-fetch-concurrency 1
  "Maximum simultaneous fetches.  Pulls always run one at a time.")
(defvar workbench-repos-fetch-timeout 60
  "Timeout in seconds for a fetch.  Never interrupt a live pull.")
(defvar workbench-repos-after-pull-hook nil
  "Functions called with the checkout path after a successful fast-forward.")

(cl-defstruct (workbench-repos--batch (:conc-name workbench-queue-))
  kind pending total owner generation paths limit interval
  (active 0) (success 0) (failed 0) (skipped 0) (consecutive 0)
  timer dispatching stopped refreshing retired failures)

(defvar workbench-repos--fetch-in-progress nil
  "Current network batch through publication of its local status refresh.")
(defvar workbench-repos--next-start 0 "Earliest next Git network start.")
(defvar workbench-repos--cooldown 0 "Earliest manual restart after a refusal.")
(defvar workbench-repos--last-operation nil "Last remote summary, independent of local scans.")
(defvar workbench-repos--failures nil "Checkout paths that failed in the last batch.")

(defun workbench-repos--update-header ()
  "Show progress only when there is queue activity or a remote result."
  (when-let* ((buffer (get-buffer workbench-repos--buffer-name)))
    (with-current-buffer buffer
      (when (derived-mode-p 'workbench-repos-mode)
        (setq header-line-format (when (or workbench-repos--fetch-in-progress
                                           workbench-repos--last-operation)
                                   '(:eval (workbench-repos--progress-line))))
        (force-mode-line-update)))))

(defun workbench-repos--now ()
  "Return the current time in seconds for the Git pacing clock."
  (float-time))

(defun workbench-repos--progress-line ()
  "Show progress while the user scrolls, without rebuilding the table."
  (if-let* ((job workbench-repos--fetch-in-progress))
      (format "  %s  %d/%d   %s"
              (if (eq (workbench-queue-kind job) 'pull) "Pull" "Fetch")
              (+ (workbench-queue-success job) (workbench-queue-failed job)
                 (workbench-queue-skipped job))
              (workbench-queue-total job)
              (cond ((workbench-queue-refreshing job) "Checking local status…")
                    ((workbench-queue-stopped job) "Stopping after active Git…")
                    (t (format "x stop queue   ·   %ds between starts   ·   %d failed"
                               (workbench-queue-interval job) (workbench-queue-failed job)))))
    (when workbench-repos--last-operation
      (concat "  " workbench-repos--last-operation
              (when workbench-repos--failures "   ·   ! next failure")))))

(defun workbench-repos--git-job (kind repo complete)
  "Run remote KIND in REPO.  Notify COMPLETE once with t, nil or a delay.
Keep only a bounded tail of Git diagnostics for rate-limit detection.
Never publish the remote, its output or credentials."
  (let ((default-directory (expand-file-name "~/"))
        (process-connection-type nil)
        (process-environment (workbench-repos--git-environment))
        (fetch (eq kind 'fetch))
        (tail "") retry timer finished proc)
    (cl-labels
        ((finish (ok)
           (unless finished
             (setq finished t tail nil)
             (when (timerp timer) (cancel-timer timer))
             (funcall complete (or ok retry))))
         (output (_child text)
           (unless finished
             (let ((case-fold-search t)
                   (chunk (concat tail text)))
               (when (string-match-p
                      (rx (or (seq word-start "429" word-end)
                              "too many requests" "too many connections"
                              "rate limit" "rate-limit" "temporarily blocked"
                              "connection throttled")) chunk)
                 (setq retry (max 300 (or retry 0))))
               (when (string-match (rx "retry-after:" (* blank) (group (+ digit))) chunk)
                 (setq retry (max 300 (or retry 0) (string-to-number (match-string 1 chunk)))))
               (setq tail (substring chunk (max 0 (- (length chunk) 256))))))))
      (condition-case nil
          (progn
            (setq proc
                  (make-process
                   :name (format "repos-%s" kind)
                   :command (append (list "git" "-C" (plist-get repo :path)
                                          "-c" "fetch.parallel=1" "-c" "fetch.all=false")
                                    (if fetch '("fetch" "--quiet") '("pull" "--ff-only" "--quiet"))
                                    '("--no-recurse-submodules"))
                   :noquery t :filter #'output
                   :sentinel (lambda (child _)
                               (when (memq (process-status child) '(exit signal))
                                 (finish (and (eq (process-status child) 'exit)
                                              (zerop (process-exit-status child))))))))
            (when (and fetch (not finished))
              (setq timer
                    (run-at-time
                     workbench-repos-fetch-timeout nil
                     (lambda ()
                       (when (and (not finished) (process-live-p proc))
                         ;; Deleting a child may run the sentinel synchronously.
                         (unwind-protect (delete-process proc) (finish nil))))))))
        (error (finish nil))))))

(defun workbench-repos--fetch-one (repo complete)
  "Start a single fetch of REPO with callback COMPLETE."
  (workbench-repos--git-job 'fetch repo complete))

(defun workbench-repos--summary (job)
  "Report JOB without implying that skipped or unstarted rows succeeded."
  (let ((failed (workbench-queue-failed job))
        (skipped (workbench-queue-skipped job))
        (left (length (workbench-queue-pending job))))
    (concat (format "%s %d" (if (eq (workbench-queue-kind job) 'pull) "pulled" "fetched")
                    (workbench-queue-success job))
            (when (> failed 0) (format " (%d failed)" failed))
            (when (> skipped 0) (format " · %d changed or unavailable" skipped))
            (when (> left 0) (format " · %d not started" left))
            (when (workbench-queue-stopped job)
              (concat " · " (workbench-queue-stopped job))))))

(defun workbench-repos--publish (job result)
  "Finish JOB with local RESULT.  A more recent scan owns its own cache."
  (when (eq job workbench-repos--fetch-in-progress)
    (let ((summary (workbench-repos--summary job))
          (current (= (workbench-queue-generation job) workbench-repos--refresh-generation)))
      (setq workbench-repos--fetch-in-progress nil
            workbench-repos--failures (nreverse (workbench-queue-failures job))
            workbench-repos--last-operation
            (concat (format-time-string "%H:%M   ") summary
                    (unless current " · separate scan in use, r to check again")))
      (workbench-repos--update-header)
      (workbench-repos--accept-snapshot
       (workbench-queue-generation job) (workbench-queue-owner job) 'status result)
      (unless (workbench-queue-retired job)
        (message "Repos: %s%s" summary
                 (if result "" " — status refresh failed. Press [r] to retry."))))))

(defun workbench-repos--check-results (job)
  "Refresh the known checkout set once when JOB drains."
  (setf (workbench-queue-refreshing job) t)
  (condition-case nil
      (workbench-repos--async-status-refresh
       (workbench-queue-paths job)
       (lambda (result) (workbench-repos--publish job result)))
    (error (workbench-repos--publish job nil))))

(defun workbench-repos--stop-starts (job reason)
  "Prevent further launches for JOB, recording REASON.  Let active Git exit."
  (when (timerp (workbench-queue-timer job))
    (cancel-timer (workbench-queue-timer job)))
  (setf (workbench-queue-stopped job) reason (workbench-queue-timer job) nil))

(defun workbench-repos--complete (job repo result)
  "Account for REPO's RESULT once and continue JOB."
  (when (eq job workbench-repos--fetch-in-progress)
    (cl-decf (workbench-queue-active job))
    (cond
     ((eq result 'skipped) (cl-incf (workbench-queue-skipped job)))
     ((eq result t)
      (cl-incf (workbench-queue-success job))
      (setf (workbench-queue-consecutive job) 0)
      (when (eq (workbench-queue-kind job) 'pull)
        (condition-case nil
            (run-hook-with-args 'workbench-repos-after-pull-hook (plist-get repo :path))
          (error (message "Repos: post-pull update failed")))))
     (t
      (cl-incf (workbench-queue-failed job))
      (push (plist-get repo :path) (workbench-queue-failures job))
      (cl-incf (workbench-queue-consecutive job))
      (when (or (numberp result) (>= (workbench-queue-consecutive job) 3))
        (setq workbench-repos--cooldown
              (max workbench-repos--cooldown (+ (workbench-repos--now) (or result 60))))
        (workbench-repos--stop-starts
         job (format "%s · retry after %s"
                     (if (numberp result) "Rate limited" "Repeated failures")
                     (format-time-string "%H:%M:%S" (seconds-to-time workbench-repos--cooldown)))))))
    (workbench-repos--dispatch job)))

(defun workbench-repos--launch (job repo)
  "Recheck queued pulls immediately before starting remote work on REPO."
  (let ((pull (eq (workbench-queue-kind job) 'pull))
        (done (lambda (result) (workbench-repos--complete job repo result))))
    (cl-incf (workbench-queue-active job))
    (if (and pull (condition-case nil
                      (workbench-repos--pull-refusal (plist-get repo :path) repo)
                    (error t)))
        (funcall done 'skipped)
      (if pull (workbench-repos--git-job 'pull repo done)
        (workbench-repos--fetch-one repo done))
      ;; The dispatcher guards reentry, including synchronous failure.
      ;; Account for time spent preparing the process before Git starts.
      (setq workbench-repos--next-start (+ (workbench-repos--now) (workbench-queue-interval job))))))

(defun workbench-repos--resume-dispatch (job)
  "Release JOB's pacing timer and recheck ownership and the clock."
  (setf (workbench-queue-timer job) nil)
  (workbench-repos--dispatch job))

(defun workbench-repos--dispatch (job)
  "Start eligible work or arm one timer. Never catch up missed slots in bursts."
  (when (and (eq job workbench-repos--fetch-in-progress)
             (not (workbench-queue-dispatching job))
             (not (workbench-queue-refreshing job)))
    (setf (workbench-queue-dispatching job) t)
    (unwind-protect
        (progn
          (while (and (workbench-queue-pending job)
                      (not (workbench-queue-stopped job))
                      (not (workbench-queue-timer job))
                      (< (workbench-queue-active job) (workbench-queue-limit job)))
            (let ((wait (- workbench-repos--next-start (workbench-repos--now))))
              (if (> wait 0)
                  (setf (workbench-queue-timer job)
                        (run-at-time wait nil #'workbench-repos--resume-dispatch job))
                (workbench-repos--launch job (pop (workbench-queue-pending job))))))
          (when (and (zerop (workbench-queue-active job))
                     (or (workbench-queue-stopped job) (null (workbench-queue-pending job))))
            (if (workbench-queue-retired job)
                (workbench-repos--publish job nil)
              (workbench-repos--check-results job))))
      (setf (workbench-queue-dispatching job) nil)
      (workbench-repos--update-header))))

(defun workbench-repos-retire ()
  "Release the queue on workspace close without launching a status scan.
Allow active Git to finish. Retain its result and mark the old snapshot
stale unless a newer scan already owns the cache."
  (when-let* ((job workbench-repos--fetch-in-progress))
    (setf (workbench-queue-retired job) t)
    (workbench-repos--stop-starts job "Closed")
    (when (workbench-queue-refreshing job)
      (workbench-async-cancel 'repos-status))
    (when (zerop (workbench-queue-active job))
      (workbench-repos--publish job nil))))

(defun workbench-repos-stop ()
  "Stop pending requests.  Never interrupt a checkout or lose its result."
  (interactive)
  (if-let* ((job workbench-repos--fetch-in-progress)
            ((workbench-queue-pending job))
            ((not (workbench-queue-stopped job))))
      (progn
        (workbench-repos--stop-starts job "Stopped")
        (workbench-repos--dispatch job))
    (message "Repos: no pending requests")))

(defun workbench-repos--schedule (kind rows &optional single)
  "Pace a snapshot of ROWS for KIND.  Check a SINGLE pull up front too."
  (when workbench-repos--fetch-in-progress (user-error "Repository update already in progress"))
  (unless (and (integerp workbench-repos-fetch-concurrency) (> workbench-repos-fetch-concurrency 0)
               (integerp workbench-repos-network-interval) (>= workbench-repos-network-interval 0)
               (numberp workbench-repos-fetch-timeout) (> workbench-repos-fetch-timeout 0))
    (user-error "Check Repos concurrency, interval and timeout settings"))
  (when (< (workbench-repos--now) workbench-repos--cooldown)
    (user-error "Remote cooldown. Retry in %ds"
                (ceiling (- workbench-repos--cooldown (workbench-repos--now)))))
  (when-let* ((single)
              (reason (workbench-repos--pull-refusal (plist-get (car rows) :path) (car rows))))
    (user-error "%s" reason))
  (if (null rows)
      (message "Repos: nothing to %s" kind)
    (let ((job (make-workbench-repos--batch
                :kind kind :pending rows :total (length rows)
                :owner (get-buffer workbench-repos--buffer-name)
                :generation (workbench-repos-begin-refresh)
                :paths (mapcar (lambda (r) (plist-get r :path)) workbench-repos--statuses)
                :limit (if (eq kind 'pull) 1 workbench-repos-fetch-concurrency)
                :interval workbench-repos-network-interval)))
      (setq workbench-repos--fetch-in-progress job)
      (workbench-repos--dispatch job))))

(provide 'workbench-repos-queue)
;;; repos-queue.el ends here
