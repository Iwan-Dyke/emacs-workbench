;;; scan.el --- Inventory static Workbench references without loading Workbench -*- lexical-binding:t; -*-
;; Use via map.py from the Workbench repository root, under emacs -Q.
(require 'cl-lib)
(require 'seq)
(require 'json)

(defvar wb-audit-files nil)
(defvar wb-audit-definitions nil)
(defvar wb-audit-links nil)
(defconst wb-audit-definers
  '(defmacro defsubst defun cl-defun cl-defmacro cl-defsubst define-derived-mode
    define-minor-mode define-globalized-minor-mode define-global-minor-mode ert-deftest))
(defconst wb-audit-ignore
  '(declare-function cl-defstruct defvar defcustom defconst defgroup defface provide require
    defvar-local define-obsolete-variable-alias))

(defun wb-audit--symbol-p (symbol)
  (and (symbolp symbol) (string-prefix-p "workbench" (symbol-name symbol))))

(defun wb-audit-read-file (file)
  (let ((forms 0) (routines 0) (commands 0) (tests 0))
    (when (file-symlink-p file) (error "Inspect linked source before scanning %s" file))
    (with-temp-buffer
      (insert-file-contents-literally file)
      (decode-coding-region (point-min) (point-max) 'utf-8-unix)
      (emacs-lisp-mode)
      (check-parens)
      (goto-char (point-min))
      (let ((read-symbol-shorthands nil))
        (cl-labels
            ((link (caller line target kind)
               (push (vector file (symbol-name caller) line (symbol-name target)
                             (symbol-name kind)) wb-audit-links))
             (walk (form caller line)
               (when (consp form)
                 (let* ((head (car form)) (second (car-safe (cdr form))))
                   (cond
                    ((memq head wb-audit-ignore) nil)
                    ((and (memq head wb-audit-definers) (symbolp second))
                     (let* ((body (cdddr form))
                            (cmd (seq-some (lambda (e) (eq 'interactive (car-safe e))) body)))
                       (if (eq head 'ert-deftest) (cl-incf tests)
                         (push (vector file (symbol-name second) line (symbol-name head)
                                       (if cmd "yes" "") (line-number-at-pos)) wb-audit-definitions)
                         (cl-incf routines)
                         (when cmd (cl-incf commands)))
                       (dolist (expr body) (walk expr second line))))
                    ((and (memq head '(quote function)) (wb-audit--symbol-p second))
                     (link caller line second head))
                    ((eq head 'quote) nil)
                    ((memq head '(let let*))
                     ;; In a Lisp-2 a local binding can have the name of a
                     ;; function. Its initialiser can still call a routine.
                     (when (listp second)
                       (dolist (binding second)
                         (when (consp binding)
                           (walk (car-safe (cdr binding)) caller line))))
                     (dolist (expr (cddr form)) (walk expr caller line)))
                    ((eq head 'lambda)
                     (dolist (expr (cddr form)) (walk expr caller line)))
                    (t (when (wb-audit--symbol-p head) (link caller line head 'call))
                       (while (consp form)
                         (when (consp (car form)) (walk (car form) caller line))
                         (setq form (cdr form)))))))))
          (while (progn (forward-comment (point-max)) (not (eobp)))
            (let* ((line (line-number-at-pos)) (expr (read (current-buffer))))
              (cl-incf forms)
              (walk expr 'top-level line)))))
      (push (vector file (count-lines (point-min) (point-max))
                    forms routines commands tests) wb-audit-files))))

(dolist (file (append (directory-files-recursively "doom/modules" "\\.el\\'")
                      (directory-files-recursively "test/unit" "test-.*\\.el\\'")))
  (wb-audit-read-file file))
(with-temp-file (getenv "WORKBENCH_INVENTORY_JSON")
  (insert (json-encode
           (vector (vconcat (nreverse wb-audit-files))
                   (vconcat (nreverse wb-audit-definitions))
                   (vconcat (nreverse wb-audit-links))))))
;;; scan.el ends here
