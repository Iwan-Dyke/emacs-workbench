;;; workflows/slides-content.el --- Shared slide input rules -*- lexical-binding: t; -*-

;; Keep source parsing and image resolution usable without a viewer.
(require 'cl-lib)
(require 'subr-x)

(defun workbench-slides--solid (value)
  "Accept only literal, opaque colours. Never interpret CSS or URLs."
  (when (stringp value)
    (let ((name (downcase (string-trim value))))
      (cond ((member name '("white" "light")) "#ffffff")
            ((member name '("black" "dark")) "#000000")
            ((string-match-p (rx bos "#" (= 6 xdigit) eos) name) name)
            ((string-match-p (rx bos "#" (= 3 xdigit) eos) name)
             (concat "#" (mapconcat (lambda (c) (make-string 2 c)) (substring name 1) "")))))))

(defun workbench-slides--picture (file ref)
  "Resolve a single local PNG or JPEG reference REF within FILE's directory."
  (unless file (user-error "A note preview cannot read external images"))
  (unless (and (not (file-remote-p file)) (not (file-name-absolute-p ref))
               (not (string-match-p (rx (or (any ":\\") (seq bos "~")
                                           (seq (or bos "/") ".." (or "/" eos)))) ref))
               (member (downcase (or (file-name-extension ref) "")) '("png" "jpg" "jpeg")))
    (user-error "Use a relative PNG or JPEG inside the deck folder, or open a Slidev PNG export"))
  (let* ((root (file-name-directory (expand-file-name file)))
         (path (expand-file-name ref root)))
    (unless (and (file-in-directory-p path root) (file-regular-p path) (file-readable-p path))
      (user-error "Slide image missing or outside the deck folder"))
    (file-truename path)))

(defun workbench-slides--pairs (body pattern)
  "Return both captured fields per line only if all of BODY matches PATTERN."
  (let (rows)
    (when (cl-every
           (lambda (line)
             (when (string-match pattern line)
               (push (cons (match-string 1 line) (match-string 2 line)) rows)))
           (split-string body "\n"))
      (nreverse rows))))

(provide 'workbench-slides-content)
;;; slides-content.el ends here
