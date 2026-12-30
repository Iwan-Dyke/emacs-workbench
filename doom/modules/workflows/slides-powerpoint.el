;;; workflows/slides-powerpoint.el --- Local PowerPoint previews -*- lexical-binding: t; -*-

(require 'workbench-slides-import
         (expand-file-name "slides-import" (file-name-directory (macroexp-file-name))))
(declare-function workbench-view-graphics-p "../tools/display")

(defun workbench-slides--powerpoint-p (file)
  (member (downcase (or (file-name-extension file) "")) '("pptx" "ppsx" "ppt" "pps")))

(defun workbench-slides--adopt-pictures (pages stage)
  "Resolve only generated picture names in STAGE. Return it if in use.
Never interpret a worker reply as an arbitrary file path."
  (let (used)
    (cl-loop for page across pages for i from 0
             for names = (plist-get page :pictures)
             for files = (when (and (vectorp names) (<= (length names) 4))
                           (delq nil (mapcar (lambda (name) (workbench-slides--staged-picture stage name))
                                             names)))
             do (when files (setq used stage))
             (when (or (plist-get page :visualsOmitted)
                       (and names (not (and (vectorp names) (= (length files) (length names))))))
               (let ((notice "Some graphics need the full layout. Press g if you trust this deck."))
                 (setf (plist-get (aref pages i) :notice) notice)
                 (when (and (not files) (string-blank-p (or (plist-get page :body) "")))
                   (setf (plist-get (aref pages i) :body) notice))))
             (when (or names (plist-get page :image))
               (let ((only (and (plist-get page :pictureOnly) (length= files 1))))
                 (setf (plist-get (aref pages i) :image) (and only (car files))
                       (plist-get (aref pages i) :pictures) (unless only files)))))
    used))

(defun workbench-slides--finish-open (file stage result stamp notify)
  "Deliver a complete deck from the current STAGE or report the failure."
  (let* ((pages (plist-get result :slides))
         (fallback (plist-get result :fallback))
         ;; The worker cannot see edits after its final check, or a change
         ;; in preview policy while its reply waits in Emacs.
         (changed (and pages (not (workbench-slides--same-revision-p file stamp))))
         (rendered (and (not fallback) (file-regular-p (expand-file-name "deck.pdf" stage)))))
    (if (and (not changed) (vectorp pages) (> (length pages) 0)
             (cl-every (lambda (p) (and (stringp (plist-get p :title))
                                        (stringp (plist-get p :body)))) pages)
             (or fallback rendered))
        (let ((assets (workbench-slides--adopt-pictures pages stage)))
          (unless (or rendered assets) (workbench-slides--discard stage))
          (funcall notify
           (list :file file :title (file-name-base file) :powerpoint t :stamp stamp
                 :fallback fallback :assets assets :slides pages)
           (and rendered stage)))
      (workbench-slides--discard stage)
      (workbench-slides--import-error
       file stamp (if changed "changed" (plist-get result :error)) notify))))

(defun workbench-slides--office-tools-p ()
  "Check renderer availability without starting a process."
  (and (executable-find "pdftoppm") (executable-find "pdfinfo")
       (or (executable-find "soffice") (executable-find "libreoffice")
           (and (eq system-type 'darwin)
                (seq-some #'file-executable-p
                          '("/Applications/LibreOffice.app/Contents/MacOS/soffice"
                            "~/Applications/LibreOffice.app/Contents/MacOS/soffice"))))))

(defun workbench-slides--check-original ()
  "Explain why a full PowerPoint layout is unavailable before changing panes."
  (when-let* ((reason (cond ((not workbench-slides-powerpoint-graphics) "disabled")
                            ((not (workbench-view-graphics-p)) "terminal")
                            ((not (workbench-slides--office-tools-p)) "tools"))))
    (user-error "%s" (workbench-slides--explain reason))))

(defun workbench-slides--open-powerpoint (file offer notify)
  "Read FILE asynchronously. Only OFFER a trust prompt on explicit request."
  (let* ((stamp (workbench-slides--stamp file))
         (disabled (cond ((not workbench-slides-powerpoint-graphics) "disabled")
                         ((not (workbench-view-graphics-p)) "terminal")))
         (graphics (and (not disabled) (workbench-slides--office-tools-p)))
         (print-escape-newlines t)
         (approved
          (and offer graphics stamp
               (let ((message-log-max nil))
                 (yes-or-no-p
                  (format "Trust %S and render once in LibreOffice with your user permissions? "
                          file)))
               (car stamp))))
    (when (and offer stamp (not (workbench-slides--same-revision-p file stamp)))
      (user-error "%s" (workbench-slides--explain "changed")))
    (workbench-slides--start-import
     file "slide_powerpoint.py"
     (append (list :file file :graphics (if graphics t :false))
             (unless disabled (list :pictures t))
             (when approved (list :approved approved)))
     notify
     (lambda (stage result)
       (when disabled
         (dolist (key '(:error :fallback))
           (when (equal (plist-get result key) "tools")
             (setf (plist-get result key) disabled))))
       (workbench-slides--finish-open file stage result stamp notify)))))

(provide 'workbench-slides-powerpoint)
;;; slides-powerpoint.el ends here
