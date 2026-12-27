;;; tools/shell.el -*- lexical-binding: t; -*-

(defun workbench-shell-run (dir args &optional empty-result-p verbatim)
  "Run ARGS in DIR. Return (:ok STDOUT) or (:error REASON).
Keep stderr separate.  For tools that signal empty queries with a nonzero
status, EMPTY-RESULT-P may recognize that status and its diagnostic.
VERBATIM preserves whitespace in machine-readable records.
Never publish raw diagnostics in parsed data or user-visible errors."
  (let ((default-directory (file-name-as-directory (expand-file-name (or dir "~/"))))
        (cmd (car args)))
    (condition-case nil
        (if (not (executable-find cmd))
            (list :error (format "%s not found" cmd))
          (let ((stderr (when empty-result-p (make-temp-file "workbench-stderr-"))))
            (unwind-protect
                (with-temp-buffer
                  (let* ((exit (apply #'call-process cmd nil (list t stderr) nil (cdr args)))
                         (output (if verbatim (buffer-string) (string-trim (buffer-string)))))
                    (cond
                     ((eq exit 0) (list :ok output))
                     ((and stderr (string-empty-p output)
                           (funcall empty-result-p exit
                                    (with-temp-buffer
                                      (insert-file-contents stderr)
                                      (string-trim (buffer-string)))))
                      '(:ok ""))
                     ((integerp exit) (list :error (format "%s exited %d" cmd exit)))
                     (t (list :error (format "%s: %s" cmd exit))))))
              (when stderr (delete-file stderr)))))
      (file-error (list :error (format "%s unavailable" cmd))))))

(defun workbench-shell-or-error (dir &rest args)
  "Run ARGS directly in DIR. Empty stdout is a successful (:ok \"\")."
  (workbench-shell-run dir args))

(defun workbench-shell (dir &rest args)
  "Run ARGS in DIR, returning trimmed stdout or nil on failure or empty output.
DIR defaults to ~/ when nil."
  (pcase (apply #'workbench-shell-or-error dir args)
    (`(:ok ,output) (unless (string-empty-p output) output))))

(defun workbench-shell-lines (dir &rest args)
  "Run ARGS in DIR, return non-empty stdout lines as a list.
Returns nil when the command fails or produces no output."
  (when-let* ((out (apply #'workbench-shell dir args)))
    (split-string out "\n" t)))

(provide 'workbench-shell)
;;; tools/shell.el ends here
