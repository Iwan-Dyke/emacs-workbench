;;; tools/async-eval.el -*- lexical-binding: t; -*-

;; Shared async evaluation infrastructure for workbench modules.
;; Spawns a child Emacs in batch mode to evaluate a form, parses the
;; result via `read', and calls a callback with the parsed sexp (or nil
;; on failure). Handles process lifecycle, timeout, and buffer cleanup.
;;
;; The child's stdout can contain arbitrary noise before the result:
;; obsolete-macro warnings (e.g. `when-let' in Emacs 31.1), `message'
;; output, or byte-compile chatter. To parse the result unambiguously,
;; the child is wrapped so it prints a start sentinel, then the result,
;; then an end sentinel. The parent reads the single sexp that follows
;; the start sentinel and ignores everything before it.
;;
;; Shared by the Jira cache, Command Centre and Repos collectors.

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

(defun workbench-async--deliver (callback result label)
  "Call CALLBACK with RESULT, logging any error using LABEL."
  (condition-case err
      (funcall callback result)
    (error (message "%s: callback error: %s" label (error-message-string err)))))

(defun workbench-async--release (key process)
  "Release KEY only if PROCESS still owns it.  Return non-nil on success."
  (let ((entry (gethash key workbench-async--processes)))
    (when (and entry (eq (car entry) process))
      (remhash key workbench-async--processes)
      (when (timerp (cdr entry)) (cancel-timer (cdr entry)))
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
  (when (memq (process-status process) '(exit signal))
    (let ((buffer (process-buffer process)))
      (unwind-protect
          (when (workbench-async--release key process)
            (let ((status (process-exit-status process)) result)
              (cond
               ((not (zerop status)) (message "%s: process exited %d" label status))
               ((buffer-live-p buffer)
                (with-current-buffer buffer
                  (setq result (workbench-async--extract-result (buffer-string) label)))))
              (workbench-async--deliver callback result label)))
        (when (buffer-live-p buffer) (kill-buffer buffer))))))

;;; ── Public API ─────────────────────────────────────────────────────────────

(defun workbench-async-eval (key form callback &optional timeout name)
  "Evaluate FORM in a child Emacs and call CALLBACK with its value.
KEY names the operation.  Replacing an active operation with the same
KEY cancels the old one without calling its callback.  On failure or
TIMEOUT (default 60 seconds), pass nil to CALLBACK.  NAME labels messages.

FORM is trusted workbench Lisp.  A batch minibuffer reads a line from
standard input, keeping the form and its configuration out of the process
arguments and avoiding the OS limit on a single argument."
  (let* ((seconds (or timeout 60))
         (label (or name (symbol-name key)))
         (existing (gethash key workbench-async--processes))
         (default-directory (if (and (not (file-remote-p default-directory))
                                     (file-accessible-directory-p default-directory))
                                default-directory
                              (expand-file-name "~/")))
         (emacs-bin (expand-file-name invocation-name invocation-directory))
         (output (generate-new-buffer (format " *%s-async*" label)))
         proc)
    (when existing (workbench-async--cancel key (car existing)))
    (condition-case err
        (progn
          (setq proc
                (make-process
                 :name (format "%s-async" label)
                 :buffer output :connection-type 'pipe :coding 'utf-8-unix :noquery t
                 :command (list emacs-bin "--batch" "--no-site-file" "--eval"
                                "(eval (read-from-minibuffer \"\" nil nil t) t)")
                 :sentinel (lambda (process _event)
                             (workbench-async--finish key process callback label))))
          ;; Sending a large request can run timers and sentinels. Register
          ;; ownership first so a replacement cannot deliver the old result.
          (let ((entry (cons proc nil)))
            (puthash key entry workbench-async--processes)
            (setcdr entry
                    (run-at-time seconds nil
                                 (lambda ()
                                   (when (workbench-async--cancel key proc)
                                     (message "%s: timed out after %gs" label seconds)
                                     (workbench-async--deliver callback nil label))))))
          (process-send-string proc (workbench-async--request form))
          (when (process-live-p proc) (process-send-eof proc)))
      ((error quit)
       (when (or (not proc) (workbench-async--cancel key proc))
         (when (buffer-live-p output) (kill-buffer output))
         (message "%s: failed to start request: %s" label (error-message-string err))
         (workbench-async--deliver callback nil label))
       (when (eq (car err) 'quit) (signal 'quit nil))))))

(provide 'workbench-async-eval)
;;; tools/async-eval.el ends here
