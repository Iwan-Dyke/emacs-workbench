;;; workflows/slides-source.el --- Parse saved presentations as data -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'subr-x)

(declare-function org-element-parse-buffer "org-element")
(declare-function org-element-contents "org-element-ast")
(declare-function org-element-property "org-element-ast" (property node &optional default force) t)
(declare-function org-element-type "org-element-ast")
(declare-function workbench-slides--read-markdown "slides-markdown")
(declare-function workbench-slides--pairs "slides-canvas")

(defun workbench-slides--picture (file ref)
  "Resolve a single local PNG or JPEG reference REF within FILE's directory."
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

(defun workbench-slides--content (heading file)
  "Read the public section of HEADING in FILE, leaving subheadings for notes."
  (let* ((section (car (org-element-contents heading)))
         (blocks (when (eq (org-element-type section) 'section)
                   (cl-loop for block in (org-element-contents section)
                            when (memq (org-element-type block)
                                       '(paragraph plain-list table src-block example-block))
                            collect block)))
         (only (and (not (cdr blocks)) (car blocks)))
         (options (and (eq (org-element-type section) 'section)
                       (cl-loop for item in (org-element-contents section)
                                when (eq (org-element-type item) 'keyword)
                                collect (cons (org-element-property :key item)
                                              (org-element-property :value item)))))
         (body (string-trim
                (mapconcat (lambda (block)
                             (buffer-substring-no-properties
                              (org-element-property :post-affiliated block)
                              (org-element-property :end block)))
                           blocks "")))
         (choices (workbench-slides--pairs
                   body (rx bol (any "-+") (+ blank) "[[*" (group (+ (not (any "[]"))))
                            "][" (group (+ (not (any "[]")))) "]]" (* blank) eol))))
    (list :body body :layout (cdr (assoc "SLIDE_LAYOUT" options))
          :focus (cdr (assoc "SLIDE_FOCUS" options))
          :art (cdr (assoc "SLIDE_ART" options))
          :image (when (string-match (rx bos "[[file:" (group (+ (not (any "[]\n")))
                                                              "." (or "png" "jpg" "jpeg"))
                                         "]" (? "[" (+ (not (any "[]\n"))) "]") "]" eos) body)
                   (workbench-slides--picture file (match-string 1 body)))
          :choices (when (<= (length choices) 4) choices)
          :code (when (and only (eq (org-element-type only) 'src-block)
                           (org-element-property :language only)
                           (equal (org-element-property :switches only) "-n")
                           (not (org-element-property :parameters only)))
                  (cons (org-element-property :language only)
                        (split-string (string-remove-suffix "\n" (org-element-property :value only))
                                      "\n"))))))

(defun workbench-slides--read-org (file)
  "Read saved FILE as data without visiting it or processing Org startup options."
  (require 'org-element)
  (with-temp-buffer
    ;; Org's element parser requires eight-column stops for lists. Doom
    ;; otherwise supplies the editor default and Org opens *Warnings*.
    (setq-local tab-width 8)
    (insert-file-contents file)
    (let (title slides art)
      (dolist (item (org-element-contents (org-element-parse-buffer 'element)))
        (pcase (org-element-type item)
          ('section
           (dolist (keyword (org-element-contents item))
             (pcase (org-element-property :key keyword)
               ("TITLE" (setq title (org-element-property :value keyword)))
               ("SLIDES_ART" (setq art (org-element-property :value keyword))))))
          ('headline
           (when (and (= 1 (org-element-property :level item))
                      (not (org-element-property :commentedp item))
                      (not (member "noexport" (org-element-property :tags item))))
             (push (cl-list* :title (org-element-property :raw-value item)
                             :begin (org-element-property :begin item)
                             (workbench-slides--content item file))
                   slides)))))
      (unless slides (user-error "No visible top-level Org headings in this deck"))
      (list :file file :title (or title (file-name-base file)) :art art
            :slides (vconcat (nreverse slides))))))

(defun workbench-slides--markdown-p (source)
  (member (downcase (or (file-name-extension source) "")) '("md" "markdown")))

(defun workbench-slides--read (source)
  "Read an Org or Slidev deck, or index images in SOURCE without decoding them."
  (cond
   ((file-directory-p source)
    (let ((files (cl-loop for path in (directory-files source t "^[^.]" t)
                          when (and (member (downcase (or (file-name-extension path) ""))
                                            '("png" "jpg" "jpeg"))
                                    (file-regular-p path))
                          collect path)))
      (unless files (user-error "No PNG or JPEG slides in this directory"))
      (list :file source :title (file-name-nondirectory (directory-file-name source))
            :slides (vconcat
                     (mapcar (lambda (file)
                               (list :title (file-name-base file) :image file
                                     :body (file-name-nondirectory file)))
                             (sort files #'string-version-lessp))))))
   ((workbench-slides--markdown-p source) (workbench-slides--read-markdown source))
   ((member (downcase (or (file-name-extension source) ""))
            '("pdf" "ppt" "pptx" "pps" "ppsx" "pptm" "ppsm" "key" "odp"))
    (user-error "Export the slides to PNG or JPEG and choose the image folder"))
   (t (workbench-slides--read-org source))))

(provide 'workbench-slides-source)
;;; slides-source.el ends here
