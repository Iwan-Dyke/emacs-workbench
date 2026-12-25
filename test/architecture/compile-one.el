;;; compile-one.el --- Check one module outside the loaded workspace -*- lexical-binding:t; -*-
(require 'test-helper)
(require 'bytecomp)
(let* ((byte-compile-error-on-warn t)
       (file (expand-file-name (pop command-line-args-left)))
       (byte-compile-dest-file-function
        (lambda (src)
          (expand-file-name (concat (file-name-nondirectory src) "c") user-emacs-directory))))
  (unless (byte-compile-file file) (error "Could not compile %s" file)))
