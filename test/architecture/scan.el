;;; scan.el --- Inventory static Workbench references without loading Workbench -*- lexical-binding:t; -*-
;; Use via map.py from the Workbench repository root, under emacs -Q.
(require 'cl-lib)
(require 'seq)
(require 'json)

(defvar wb-audit-files nil)
(defvar wb-audit-definitions nil)
(defvar wb-audit-links nil)
(defvar wb-audit-state nil)
(defconst wb-audit-definers
  '(defmacro defsubst defun cl-defun cl-defmacro cl-defsubst define-derived-mode
    define-minor-mode define-globalized-minor-mode define-global-minor-mode ert-deftest))
(defconst wb-audit-ignore
  '(declare-function cl-defstruct defvar defcustom defconst defgroup defface provide require
    defvar-local define-obsolete-variable-alias))

(defun wb-audit--symbol-p (symbol)
  (and (symbolp symbol) (string-prefix-p "workbench" (symbol-name symbol))))

(defun wb-audit--slots (file line form)
  "Register simple cl-defstruct accessors, including custom :conc-name prefixes."
  (let* ((record (ensure-list (cadr form)))
         (prefix (or (cadr (assq :conc-name (cdr record)))
                     (concat (symbol-name (car record)) "-"))))
    (dolist (entry (cddr form))
      (let ((slot (if (consp entry) (car entry) entry)))
        (when (symbolp slot)
          (push (vector file (format "%s%s" prefix slot) line "slot") wb-audit-state))))))

(defun wb-audit--place (form)
  "Name the storage behind a simple assignment, without evaluating FORM."
  (cond ((symbolp form) form)
        ((memq (car-safe form) '(quote default-value symbol-value car cdr plist-get alist-get))
         (wb-audit--place (if (eq (car form) 'alist-get) (nth 2 form) (cadr form))))
        ((memq (car-safe form) '(gethash nth buffer-local-value))
         (wb-audit--place (if (eq (car form) 'buffer-local-value) (cadr form) (nth 2 form))))
        ((memq (car-safe form) '(aref elt)) (wb-audit--place (cadr form)))
        (t (car-safe form))))

(defun wb-audit--writes (form)
  "Recognise direct mutations, including common generalized variables."
  (pcase (car form)
    ((or 'setq 'setq-local 'setq-default 'setf 'cl-psetf)
     (cl-loop for (place _) on (cdr form) by #'cddr collect place))
    ((or 'push 'cl-pushnew 'remhash) (list (nth 2 form)))
    ('puthash (list (nth 3 form)))
    ((or 'set 'set-default 'pop 'cl-incf 'cl-decf 'clrhash 'add-to-list 'kill-local-variable
         'aset 'setcar 'setcdr)
     (list (cadr form)))))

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
             (walk (form caller line &optional context)
               (when (wb-audit--symbol-p form) (link caller line form 'read))
               (when (consp form)
                 (let* ((head (car form)) (second (car-safe (cdr form))))
                   (cond
                    ((and (memq head '(defvar defvar-local defconst defcustom))
                          (wb-audit--symbol-p second) (cddr form))
                     ;; A bare defvar is a declaration in a consumer, never an owner.
                     (push (vector file (symbol-name second) line (symbol-name head)) wb-audit-state)
                     (walk (nth 2 form) caller line))
                    ((eq head 'cl-defstruct) (wb-audit--slots file line form))
                    ((and (eq head 'load!) (stringp second) (null (cddr form)))
                     (push (vector file (symbol-name caller) line second "load!") wb-audit-links))
                    ((and (memq head '(provide require autoload with-eval-after-load))
                          (eq (car-safe second) 'quote)
                          (wb-audit--symbol-p (cadr second)))
                     (link caller line (cadr second) head)
                     ;; A delayed registration also has executable arguments.
                     (when (memq head '(autoload with-eval-after-load))
                       (dolist (expr (cddr form)) (walk expr caller line))))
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
                    ((and (eq head 'function) (wb-audit--symbol-p second))
                     (link caller line second 'function))
                    ((and (eq head 'quote) (wb-audit--symbol-p second))
                     (cond ((memq context '(funcall apply mapcar mapc call-interactively
                                             run-at-time run-with-idle-timer advice-add
                                             add-hook remove-hook))
                            (link caller line second 'callback))
                           ((memq context '(run-hooks run-hook-wrapped run-hook-with-args))
                            (link caller line second 'publish))
                           ((memq context '(default-value symbol-value buffer-local-value))
                            (link caller line second 'read))))
                    ;; A literal view table registers commands, even when
                    ;; its keys are alternatives or remapping vectors.
                    ((and (eq head 'quote) (eq context 'workbench-view-bind-keys)
                          (proper-list-p second))
                     (dolist (entry second)
                       (let ((command (car-safe (cdr-safe entry))))
                         (when (wb-audit--symbol-p command)
                           (link caller line command 'callback)))))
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
                       (dolist (place (wb-audit--writes form))
                         (let ((symbol (wb-audit--place place)))
                           (when (wb-audit--symbol-p symbol) (link caller line symbol 'write))))
                       (when (memq head '(add-hook remove-hook))
                         (let ((hook (wb-audit--place second)))
                           (when (wb-audit--symbol-p hook) (link caller line hook 'subscribe))))
                       (when (consp head) (walk head caller line))
                       (let ((args (cdr form)))
                         (while (consp args)
                           (walk (car args) caller line head)
                           (setq args (cdr args))))))))))
          (while (progn (forward-comment (point-max)) (not (eobp)))
            (let* ((line (line-number-at-pos)) (expr (read (current-buffer))))
              (cl-incf forms)
              (walk expr 'top-level line)))))
      (push (vector file (count-lines (point-min) (point-max))
                    forms routines commands tests) wb-audit-files))))

(dolist (file (append (list (expand-file-name "doom/config.el"))
                      (directory-files-recursively "doom/modules" "\\.el\\'")
                      (directory-files-recursively "test/unit" "test-.*\\.el\\'")))
  ;; Emacs 30 can return relative paths for a relative directory.
  (wb-audit-read-file (expand-file-name file)))
(with-temp-file (getenv "WORKBENCH_INVENTORY_JSON")
  (insert (json-encode
           (vector (vconcat (nreverse wb-audit-files))
                   (vconcat (nreverse wb-audit-definitions))
                   (vconcat (nreverse wb-audit-links))
                   (vconcat (nreverse wb-audit-state))))))
;;; scan.el ends here
