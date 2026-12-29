;;; journey-helpers.el --- Shared KNOT journey fixtures and input -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'ert)
(defconst knot-test-dir (file-name-directory load-file-name))
(defconst knot-test-python (getenv "WORKBENCH_KNOT_PYTHON"))
(defconst knot-test-root (make-temp-file "garden-" t))
(defvar knot-test-result (getenv "WORKBENCH_KNOT_RESULT"))
(defvar knot-test-capture nil "Optional local function for synthetic screenshots.")

(defun knot-test-report (fmt &rest args)
  (write-region (concat (apply #'format fmt args) "\n") nil knot-test-result t 'silent))

(defun knot-test-keys (keys)
  (execute-kbd-macro (kbd keys)))

(defun knot-test-wait (condition &optional limit)
  ;; read-event services inotify as well as pipes and timers.
  (let ((deadline (+ (float-time) (or limit 12))))
    (while (and (not (funcall condition)) (< (float-time) deadline))
      (read-event nil nil 0.015))
    (unless (funcall condition) (error "KNOT timeout"))))

(defun knot-test-idle (s)
  (knot-test-wait (lambda () (not (or (workbench-knot--reader s) (workbench-knot--writer s)
                                      (workbench-knot--debounce s))))))

(defun knot-test-fixture (action &rest args)
  (should (zerop (apply #'call-process knot-test-python nil nil nil "-I" "-B"
                        (expand-file-name "fixture.py" knot-test-dir) knot-test-root action args))))

(defun knot-test-cli (body &rest args)
  (with-temp-buffer
    (insert body)
    (should (zerop (apply #'call-process-region nil nil knot-test-python nil '(t nil) nil
                          "-I" "-m" "knot.interfaces.note_cli" "--data-root" knot-test-root args)))))

(defun knot-test-find (s title)
  (seq-find (lambda (id) (equal title (workbench-knot--title s id))) (workbench-knot--get s "order")))

(defun knot-test-shot (name)
  (when knot-test-capture (funcall knot-test-capture name)))

;;; journey-helpers.el ends here
