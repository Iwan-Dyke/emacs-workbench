;;; report.el --- Synthetic saved calls for graph tests -*- lexical-binding: t; -*-

(defun wb-demo/report (&optional export)
  (interactive)
  (when export (wb-demo/save))
  (funcall (if export #'wb-demo/csv #'wb-demo/table)))

(defun wb-demo/forward (function)
  (apply function nil))

;;; report.el ends here
