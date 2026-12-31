;;; workflows/slides-original.el --- Reuse exported pages or run trusted Slidev -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'workbench-slides-import
         (expand-file-name "slides-import" (file-name-directory (macroexp-file-name))))
(require 'workbench-slides-source
         (expand-file-name "slides-source" (file-name-directory (macroexp-file-name))))
(declare-function workbench-view-graphics-p "../tools/display")

(defun workbench-slides--pdf-p (file)
  (equal "pdf" (downcase (or (file-name-extension file) ""))))

(defun workbench-slides--unambiguous-export-p (path)
  "Check the possible owners of a shared local export at PATH.
Brief-export.pdf may be the export of Brief or of Brief-export.
A full source name plus .pdf always belongs to that specific source."
  (let* ((pdf (workbench-slides--pdf-p path))
         (base (if pdf (file-name-sans-extension path) path))
         (name (file-name-nondirectory base))
         (short (string-remove-suffix "-export" name))
         (sources '("md" "markdown" "org" "pptx" "ppsx"))
         (names (if pdf (list name short) (list short)))
         (pattern (concat "\\`" (regexp-opt names) "[.][^.]+\\'")))
    (and (not (and pdf (member (downcase (or (file-name-extension base) "")) sources)
                   (file-exists-p base)))
         (length= (seq-filter (lambda (file) (member (downcase (file-name-extension file)) sources))
                              (directory-files (file-name-directory path) nil pattern t))
                  1))))

(defun workbench-slides--companion (file)
  "Find a local export next to FILE, without opening documents or running code.
The worker verifies freshness, page count and file type before adoption."
  (when (and file (not (file-remote-p file)) (workbench-view-graphics-p)
             (or (workbench-slides--markdown-p file)
                 (equal "org" (downcase (or (file-name-extension file) "")))
                 (and workbench-slides-powerpoint-graphics
                      (member (downcase (or (file-name-extension file) "")) '("pptx" "ppsx")))))
    (let* ((stem (file-name-sans-extension (expand-file-name file)))
           (base (concat stem "-export"))
           (pdf (concat stem ".pdf"))
           (named (concat file ".pdf"))
           (paths (list named (concat base ".pdf") base pdf))
           found)
      (dolist (path paths)
        (when-let* ((attrs (file-attributes path))
                    ((eq (file-attribute-type attrs) (equal path base)))
                    ((or (equal path named) (workbench-slides--unambiguous-export-p path)))
                    (revision (workbench-slides--revision attrs))
                    ((or (not found) (> (aref revision 3) (aref (plist-get found :revision) 3)))))
          (setq found (list :path path :revision revision))))
      found)))

(defun workbench-slides--approve-slidev (file stamp)
  "Ask before running project code. Approval is valid for one saved revision."
  (unless (and (workbench-view-graphics-p) stamp (not (file-remote-p file))
               (workbench-slides--markdown-p file))
    (user-error "Choose a saved local Slidev deck in a graphical Emacs frame"))
  (let ((message-log-max nil) (print-escape-newlines t))
    (when (yes-or-no-p
           (format "Trust %S and run its Slidev project once with your file and network access? "
                   file))
      (unless (workbench-slides--same-revision-p file stamp)
        (user-error "%s" (workbench-slides--explain "changed")))
      t)))

(defun workbench-slides--render-pages (stage result static)
  "Pair verified rasters with public source titles only when counts agree.
A trusted Slidev project may expand imported files into additional slides."
  (let* ((count (plist-get result :count))
         (pages (or (plist-get static :slides) (plist-get result :slides)))
         (pdf (equal (plist-get result :kind) "pdf"))
         (path (expand-file-name "deck.pdf" stage)))
    (when (and (integerp count) (<= 1 count 1500)
               (if pdf (and (not (file-symlink-p path)) (file-regular-p path))
                 (equal (plist-get result :kind) "png")))
      (catch 'invalid
        (let ((merged (make-vector count nil)))
          (dotimes (i count)
            (let ((page (if (= count (length pages))
                            (copy-sequence (aref pages i))
                          (list :title (format "Slide %d" (1+ i)) :body "")))
                  (image (unless pdf
                           (workbench-slides--staged-picture stage (format "art-%d.png" (1+ i))))))
              (unless (and (or pdf image) (stringp (plist-get page :title))
                           (stringp (plist-get page :body)))
                (throw 'invalid nil))
              (setf (plist-get page :pictures) nil (plist-get page :image) image
                    (plist-get page :notice) nil)
              (aset merged i page)))
          merged)))))

(defun workbench-slides--open-render (file static companion trusted notify fallback)
  "Open FILE's saved layout or run a TRUSTED Slidev export.
STATIC supplies public headings. A rejected COMPANION calls FALLBACK with
the reason and attempted page revision. Never auto-run a project or Office."
  (let* ((stamp (or (plist-get static :stamp) (workbench-slides--stamp file)))
         (request (list :file file :revision (car stamp) :companion companion
                        :expected (and static companion (length (plist-get static :slides)))))
         (office (and (not static) companion)))
    (when trusted
      (unless (workbench-slides--approve-slidev file stamp) (user-error "Slidev export cancelled"))
      (setq request (plist-put request :approved t)))
    (workbench-slides--start-import
     file "slide_render.py" request notify
     (lambda (stage result)
       (let* ((current (and (workbench-slides--same-revision-p file stamp)
                            (or (not companion) (equal companion (workbench-slides--companion file)))))
              (pages (and current (workbench-slides--render-pages stage result static)))
              (pdf (equal (plist-get result :kind) "pdf")))
         (if pages
             (funcall notify
                      (list :file file :stamp stamp :powerpoint (and office t)
                            :title (or (plist-get static :title) (file-name-base file))
                            :slides pages :assets (unless pdf stage)
                            :original (cond (trusted "Slidev") (pdf "PDF") (t "PNG"))
                            :companion companion :pages-id (plist-get result :pagesId) :trusted trusted)
                      (and pdf stage))
           (workbench-slides--discard stage)
           (if (and current companion)
               (funcall fallback (or (plist-get result :error) "invalid") (plist-get result :pagesId))
             (workbench-slides--import-error
              file stamp (if current (plist-get result :error) "changed") notify)))))
     trusted)))

(provide 'workbench-slides-original)
;;; slides-original.el ends here
