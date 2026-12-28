;;; knot-labels.el --- Shared graph, reader and evidence vocabulary -*- lexical-binding: t; -*-

(require 'subr-x)
(declare-function workbench-knot--node "knot-data")

(defun workbench-knot--title (s id)
  (when id (gethash "title" (workbench-knot--node s id))))

(defun workbench-knot--readable (label)
  "Space camel-case vocabulary for reading. The inspector retains the IRI."
  (let ((case-fold-search nil))
    (replace-regexp-in-string
     "[a-z][A-Z]" (lambda (pair) (concat (substring pair 0 1) " " (downcase (substring pair 1))))
     label t t)))

(defun workbench-knot--verb (edge)
  (workbench-knot--readable (gethash "label" edge)))

(defun workbench-knot--source-caption (s source rev)
  (let* ((note (gethash "note" source)) (head (and note (workbench-knot--node s note))))
    (string-join
     (delq nil (list (gethash "title" source)
                     (when head (if (equal rev (gethash "revision" head))
                                    "Current revision" "Earlier revision"))
                     (gethash "author" source))) "  ·  ")))

(defun workbench-knot--verification (source)
  (string-join
   (list (workbench-knot--readable (or (gethash "verification" source) "Verification unknown"))
         (concat "Independence " (downcase (or (gethash "independence" source) "unknown")))) "  ·  "))

(defun workbench-knot--label (s edge)
  (let ((literal (gethash "literal" edge)))
    (format "%s  →  %s  →  %s   ·  %s"
            (workbench-knot--title s (gethash "from" edge)) (workbench-knot--verb edge)
            (if literal (gethash "value" literal) (workbench-knot--title s (gethash "to" edge)))
            (if (gethash "status" edge)
                (concat (gethash "status" edge) " / " (gethash "origin" edge))
              (concat "navigation / " (gethash "kind" edge))))))

(defun workbench-knot--short-revision (revision)
  (when revision
    (propertize (substring revision (max 0 (- (length revision) 10)))
                'face 'shadow 'help-echo revision)))

(provide 'workbench-knot-labels)
;;; knot-labels.el ends here
