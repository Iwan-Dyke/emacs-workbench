;;; tools/shell.el -*- lexical-binding: t; -*-

(defun workbench-shell-or-error (dir &rest args)
  "Run ARGS in DIR. Return (:ok STDOUT) or (:error REASON).
Keep stderr out of machine-readable output.  Empty stdout is a success.
Use `call-process' directly so arguments never undergo shell expansion."
  (let ((default-directory (file-name-as-directory (expand-file-name (or dir "~/"))))
        (cmd (car args)))
    (condition-case err
        (if (not (executable-find cmd))
            (list :error (format "%s not found" cmd))
          (with-temp-buffer
            (let ((exit (apply #'call-process cmd nil '(t nil) nil (cdr args))))
              (cond ((eq exit 0) (list :ok (string-trim (buffer-string))))
                    ((integerp exit) (list :error (format "%s exited %d" cmd exit)))
                    (t (list :error (format "%s: %s" cmd exit)))))))
      (file-error (list :error (error-message-string err))))))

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
