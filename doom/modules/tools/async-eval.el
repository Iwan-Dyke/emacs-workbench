;;; tools/async-eval.el -*- lexical-binding: t; -*-

;; Share process ownership, timeouts and cleanup across Workbench jobs.
;; Only workbench-async-eval reads trusted Lisp from a child Emacs.
;; External commands return plain text to their own decoders.
;;
;; The child's stdout can contain arbitrary noise before the result:
;; obsolete-macro warnings (e.g. `when-let' in Emacs 31.1), `message'
;; output, or byte-compile chatter. To parse the result unambiguously,
;; the child is wrapped so it prints a start sentinel, then the result,
;; then an end sentinel. The parent reads the single sexp that follows
;; the start sentinel and ignores everything before it.
;;
;; Shared by the Jira cache, Command Centre and Repos collectors.

(require 'cl-lib)

;;; ── State ──────────────────────────────────────────────────────────────────

(defvar workbench-async--processes (make-hash-table :test 'eq)
  "Map of caller-key → (process . timeout-timer) for tracking in-flight evals.")

(defconst workbench-async--result-begin "WORKBENCH-ASYNC-RESULT-BEGIN"
  "Sentinel printed by the child immediately before the result sexp.")

(defconst workbench-async--result-end "WORKBENCH-ASYNC-RESULT-END"
  "Sentinel printed by the child immediately after the result sexp.")

;;; ── Result parsing ─────────────────────────────────────────────────────────

(defun workbench-async--wrap-form (form)
  "Wrap FORM so the child prints its value between unique sentinels.
FORM is evaluated for its VALUE (it must no longer print the result
itself). The wrapper prints the start sentinel, then the value via
`prin1', then the end sentinel. Because the sentinels bracket only the
`prin1' of the final value, any stray stdout emitted while FORM runs
\(obsolete-macro warnings, `message' output) lands before the start
sentinel and is ignored by the parent."
  `(progn
     (let ((workbench-async--value (progn ,form)))
       (princ ,(concat "\n" workbench-async--result-begin "\n"))
       (prin1 workbench-async--value)
       (princ ,(concat "\n" workbench-async--result-end "\n")))))

(defun workbench-async--extract-result (text &optional label)
  "Read the framed result in TEXT, logging malformed output with LABEL.
A result of nil is valid.  Look for the end marker after reading so a
marker inside a result string is just data."
  (catch 'parsed
    (when (stringp text)
      (let* ((begin (concat "\n" workbench-async--result-begin "\n"))
             (start (string-search begin text)))
        (when start
          (condition-case nil
              (let ((result (read-from-string text (+ start (length begin)))))
                (when (string-search (concat "\n" workbench-async--result-end "\n")
                                     text (cdr result))
                  (throw 'parsed (car result))))
            (error nil)))))
    (when label (message "%s: failed to parse output" label))
    nil))

(defun workbench-async--request (form)
  "Encode FORM as one complete input line, independently of display settings."
  (let ((print-escape-newlines t)
        (print-escape-control-characters t)
        (print-length nil)
        (print-level nil))
    (concat (prin1-to-string (workbench-async--wrap-form form)) "\n")))

(defun workbench-async--deliver (callback status text label)
  "Call CALLBACK with STATUS and TEXT, logging any error using LABEL."
  (condition-case err
      (funcall callback status text)
    (error (message "%s: callback error: %s" label (error-message-string err)))))

(defun workbench-async-private-process (&rest args)
  "Make a pipe process with ARGS and discard diagnostics on a separate pipe.
Its owner must call `workbench-async-close-stderr' on exit or cancellation."
  (let ((sink (make-pipe-process :name "workbench-stderr" :noquery t
                                 :filter #'ignore :sentinel #'ignore))
        proc)
    (unwind-protect
        (progn
          (setq proc (apply #'make-process :stderr sink args))
          (process-put proc 'workbench-async--stderr sink)
          proc)
      (unless proc (delete-process sink)))))

(defun workbench-async-close-stderr (process)
  "Release the private diagnostic pipe owned by PROCESS, if any."
  (when-let* ((sink (process-get process 'workbench-async--stderr))
              ((process-live-p sink)))
    (delete-process sink)))

(defun workbench-async--release (key process)
  "Release KEY only if PROCESS still owns it.  Return non-nil on success."
  (let ((entry (gethash key workbench-async--processes)))
    (when (and entry (eq (car entry) process))
      (remhash key workbench-async--processes)
      (when (timerp (cdr entry)) (cancel-timer (cdr entry)))
      (workbench-async-close-stderr process)
      t)))

(defun workbench-async--cancel (key process)
  "Stop the current PROCESS for KEY without delivering a result."
  (when (workbench-async--release key process)
    ;; Deleting a process can immediately run its sentinel.
    (set-process-sentinel process #'ignore)
    (when (process-live-p process) (delete-process process))
    (when (buffer-live-p (process-buffer process))
      (kill-buffer (process-buffer process)))
    t))

(defun workbench-async--finish (key process callback label)
  "Deliver output from a terminal PROCESS if it still owns KEY."
  (when (memq (process-status process) '(exit signal failed))
    (let ((buffer (process-buffer process)))
      (unwind-protect
          (when (workbench-async--release key process)
            (workbench-async--deliver
             callback (process-exit-status process)
             (if (buffer-live-p buffer) (with-current-buffer buffer (buffer-string)) "")
             label))
        (when (buffer-live-p buffer) (kill-buffer buffer))))))

;;; ── Public API ─────────────────────────────────────────────────────────────

(defun workbench-async-cancel (key)
  "Cancel KEY's current job without calling its callback."
  (when-let* ((entry (gethash key workbench-async--processes)))
    (workbench-async--cancel key (car entry))))

(cl-defun workbench-async-run (key command callback &key input (timeout 60)
                                   (label "workbench") limit started private)
  "Run COMMAND as an argument list without a shell in `default-directory'.
Replace any existing job with the same KEY.  Send optional INPUT on stdin.
CALLBACK receives the exit code and combined output, or a symbol and an
empty string on startup failure, TIMEOUT in seconds or LIMIT in UTF-8 bytes.
LABEL identifies the process.  A cancelled job never delivers a result.
When PRIVATE, discard stderr separately and omit raw error text from
runner messages.  Call STARTED, if supplied, with the registered process
before sending any input.  Even a send can run a completion sentinel."
  (workbench-async-cancel key)
  (let ((output (generate-new-buffer (format " *%s-async*" label)))
        (callback (if (not private) callback
                    (lambda (status text)
                      (condition-case nil (funcall callback status text)
                        (error (message "%s: callback failed" label))))))
        (received 0) proc)
    (condition-case err
        (progn
          (setq proc
                (funcall
                 (if private #'workbench-async-private-process #'make-process)
                 :name (format "%s-async" label)
                 :buffer output :connection-type 'pipe :coding 'utf-8-unix :noquery t
                 :command command
                 :filter (when limit
                           (lambda (process chunk)
                             (when (buffer-live-p output)
                               (with-current-buffer output
                                 (if (<= (cl-incf received (string-bytes chunk)) limit)
                                     (insert chunk)
                                   (when (workbench-async--cancel key process)
                                     (workbench-async--deliver callback 'limit "" label)))))))
                 :sentinel (lambda (process _event)
                             (workbench-async--finish key process callback label))))
          ;; Sending a large request can run timers and sentinels. Register
          ;; ownership first so a replacement cannot deliver the old result.
          (let ((entry (cons proc nil)))
            (puthash key entry workbench-async--processes)
            (setcdr entry
                    (run-at-time timeout nil
                                 (lambda ()
                                   (when (workbench-async--cancel key proc)
                                     (workbench-async--deliver callback 'timeout "" label))))))
          (when started (funcall started proc))
          (when (and input (process-live-p proc)) (process-send-string proc input))
          (when (process-live-p proc) (process-send-eof proc)))
      ((error quit)
       (when (or (not proc) (workbench-async--cancel key proc))
         (when (buffer-live-p output) (kill-buffer output))
         (unless private
           (message "%s: failed to start request: %s" label (error-message-string err)))
         (workbench-async--deliver callback 'failed "" label))
       (when (eq (car err) 'quit) (signal 'quit nil))))))

(defun workbench-async-eval (key form callback &optional timeout name)
  "Evaluate trusted FORM in a child Emacs and call CALLBACK with its value.
KEY names the operation.  Replacing it cancels the old callback.  On
failure or TIMEOUT (default 60 seconds), pass nil.  NAME labels messages.
Read FORM from stdin to keep configuration out of process arguments."
  (let ((label (or name (symbol-name key)))
        (default-directory (if (and (not (file-remote-p default-directory))
                                    (file-accessible-directory-p default-directory))
                               default-directory
                             (expand-file-name "~/"))))
    (workbench-async-run
     key (list (expand-file-name invocation-name invocation-directory)
               "--batch" "--no-site-file" "--eval"
               "(eval (read-from-minibuffer \"\" nil nil t) t)")
     (lambda (status text)
       (if (eq status 0)
           (funcall callback (workbench-async--extract-result text label))
         (message "%s: process ended with %s" label status)
         (funcall callback nil)))
     :label label :timeout (or timeout 60) :input (workbench-async--request form)
     :private t)))

(provide 'workbench-async-eval)
;;; tools/async-eval.el ends here
