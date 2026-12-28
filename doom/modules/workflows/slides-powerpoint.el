;;; workflows/slides-powerpoint.el --- Local PowerPoint previews -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'json)
(require 'seq)
(require 'subr-x)
(unless (featurep 'workbench-async-eval) (load! "../tools/async-eval"))
(declare-function workbench-view-graphics-p "../tools/display")
(declare-function workbench-view-text-only-p "../tools/display")
(declare-function workbench-async-run "../tools/async-eval")
(declare-function workbench-async-cancel "../tools/async-eval")
(declare-function workbench-slides--render "slides")
(declare-function workbench-slides--pages "slides")
(declare-function workbench-slides--flush-file "slides")
(declare-function workbench-slides--install "slides")
(defvar workbench-slides--deck)
(defvar workbench-slides--index)
(defvar workbench-slides--panel)
(defvar workbench-slides--text)
(defvar workbench/profile)

(defcustom workbench-slides-powerpoint-graphics t
  "Offer trusted LibreOffice rendering on interactive PowerPoint reload.
Set to nil for text only.  Browsing and opening never launch Office."
  :group 'workbench :type 'boolean)

(defconst workbench-slides--tools
  (expand-file-name "../../../tools/" (file-name-directory (file-truename load-file-name))))
(defvar workbench-slides--temporary nil "Private directories created by this Emacs.")
(defvar-local workbench-slides--opening nil)
(defvar-local workbench-slides--opening-file nil)
(defvar-local workbench-slides--failure nil)
(defvar-local workbench-slides--failed-stamp nil "Revision of the last failed read.")
(defvar-local workbench-slides--cache nil)
(defvar-local workbench-slides--rendering nil)
(defvar-local workbench-slides--recent nil)

(defun workbench-slides--powerpoint-p (file)
  (member (downcase (or (file-name-extension file) "")) '("pptx" "ppsx" "ppt" "pps")))

(defun workbench-slides--worker (key script input callback &optional directory)
  "Run a trusted local SCRIPT with JSON INPUT. Never evaluate process output."
  (let ((default-directory (file-name-as-directory (or directory (expand-file-name "~/"))))
        (python (executable-find "python3")))
    (if (not python)
        (funcall callback '(:error "python"))
      (workbench-async-run
       key (list python "-I" "-S" (expand-file-name script workbench-slides--tools))
       (lambda (status output)
         (funcall callback
                  (or (and (eq status 0)
                           (ignore-errors (json-parse-string output :object-type 'plist
                                                             :false-object nil :null-object nil)))
                      (list :error (pcase status ('timeout "timeout") ('limit "limits")
                                          (_ "worker"))))))
       :input (json-serialize input) :label "Workbench Slides" :private t
       :limit (* 16 1024 1024) :timeout (if directory 100 45)))))

(defun workbench-slides--explain (code)
  (pcase code
    ("tools" "Install LibreOffice and Poppler for graphical previews.")
    ("trust" "Press g in the viewer to render this deck only if you trust it.")
    ("disabled" "PowerPoint graphics are disabled in this profile.")
    ("terminal" (if (workbench-view-text-only-p)
                    "Choose a graphical theme with SPC e t to enable previews."
                  "Press g to request a preview of a trusted deck."))
    ("linked" "Active content or external media. Office rendering skipped.")
    ("mismatch" "The renderer returned a different slide count.")
    ("changed" "The presentation changed while opening. Try again.")
    ("hidden" "This deck has no visible slides.")
    ("limits" "The presentation or library exceeds the local size limit.")
    ("python" "Install Python 3.8 or newer to read PowerPoints and scan folders.")
    ("missing" "File unavailable. Refresh the library.")
    ("timeout" "The local reader timed out.")
    ("render" "Local rendering failed. Check LibreOffice and Poppler.")
    ("invalid" "Cannot read this deck. Check its format and password protection.")
    (_ "The local slide reader failed.")))

(defun workbench-slides--discard (directory)
  "Remove only a private preview DIRECTORY owned by this Emacs."
  (when (memq directory workbench-slides--temporary)
    (condition-case nil
        (progn (delete-directory directory t)
               (setq workbench-slides--temporary (delq directory workbench-slides--temporary)))
      (file-error nil))))

(defun workbench-slides--cancel-open ()
  (when workbench-slides--opening
    (workbench-async-cancel 'slides-open)
    (workbench-slides--discard workbench-slides--opening)
    (setq workbench-slides--opening nil workbench-slides--opening-file nil)))

(defun workbench-slides--release ()
  "Cancel pending work and drop the current preview when replacing its owner."
  (workbench-slides--cancel-open)
  (when workbench-slides--cache
    (workbench-async-cancel 'slides-page)
    (dolist (index workbench-slides--recent)
      (workbench-slides--flush-file (plist-get (aref (workbench-slides--pages) index) :image)))
    (workbench-slides--discard workbench-slides--cache))
  (setq workbench-slides--cache nil workbench-slides--recent nil
        workbench-slides--rendering nil workbench-slides--failure nil
        workbench-slides--failed-stamp nil))

(defun workbench-slides--cleanup ()
  (workbench-async-cancel 'slides-open)
  (workbench-async-cancel 'slides-page)
  (workbench-async-cancel 'slides-thumbnails)
  (mapc #'workbench-slides--discard (copy-sequence workbench-slides--temporary)))

(add-hook 'kill-emacs-hook #'workbench-slides--cleanup)

(defun workbench-slides--stamp (file)
  "Identify the local FILE revision and preview preference without reading it."
  (when-let* ((attrs (file-attributes file))
              ((null (file-attribute-type attrs))))
    (list (vector (file-attribute-inode-number attrs) (file-attribute-device-number attrs)
                  (file-attribute-size attrs)
                  (car (time-convert (file-attribute-modification-time attrs) 1000000000))
                  (car (time-convert (file-attribute-status-change-time attrs) 1000000000)))
          workbench-slides-powerpoint-graphics workbench/profile)))

(defun workbench-slides--same-revision-p (file stamp)
  "Return non-nil if the source and preview preference still match STAMP."
  (and stamp (condition-case nil
                 (equal (workbench-slides--stamp file) stamp)
               (file-error nil))))

(defun workbench-slides--resume-p (file)
  "Reuse only the last verified deck for the same unchanged FILE."
  (and (not (or workbench-slides--opening workbench-slides--failure))
       (equal file (plist-get workbench-slides--deck :file))
       (workbench-slides--same-revision-p file (plist-get workbench-slides--deck :stamp))
       (or (not workbench-slides--cache)
           (file-exists-p (expand-file-name "deck.pdf" workbench-slides--cache)))))

(defun workbench-slides--retry-changed-p (file)
  "Retry a failed preview only after FILE itself has changed."
  (and workbench-slides--failure (equal (car workbench-slides--failure) file)
       (not (workbench-slides--same-revision-p file workbench-slides--failed-stamp))))

(defun workbench-slides--finish-open (file stage result reload stamp)
  "Publish a complete deck from STAGE or keep the previous deck intact."
  (when (eq stage workbench-slides--opening)
    (setq workbench-slides--opening nil workbench-slides--opening-file nil)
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
          (progn
            (unless rendered (workbench-slides--discard stage))
            (workbench-slides--install
             (list :file file :title (file-name-base file) :powerpoint t :stamp stamp
                   :fallback fallback :slides pages)
             nil reload (and rendered stage)))
        (workbench-slides--discard stage)
        (setq workbench-slides--failed-stamp stamp
              workbench-slides--failure
              (cons file (workbench-slides--explain (if changed "changed" (plist-get result :error)))))))
    (workbench-slides--render)))

(defun workbench-slides--import (file &optional reload offer)
  "Open FILE asynchronously.  On interactive reload OFFER a one-use trust prompt."
  (workbench-slides--cancel-open)
  (let ((stamp (workbench-slides--stamp file))
        (stage (make-temp-file "workbench-slides-" t))
        (disabled (cond ((not workbench-slides-powerpoint-graphics) "disabled")
                        ((workbench-view-text-only-p) "terminal")))
        (owner (current-buffer))
        submitted)
    (push stage workbench-slides--temporary)
    (setq workbench-slides--opening stage workbench-slides--opening-file file
          workbench-slides--failure nil)
    (when (eq workbench-slides--panel 'guide) (setq workbench-slides--panel nil))
    ;; A redraw or interrupted launch can unwind before any callback owns the
    ;; stage. Never cancel a replacement that started during the redraw.
    (unwind-protect
        (let* ((graphics (and (not disabled) (executable-find "pdftoppm")))
               (print-escape-newlines t)
               (approved
                (and offer graphics stamp
                     (yes-or-no-p
                      (format "Trust %S and render once in LibreOffice with your user permissions? "
                              file))
                     (car stamp))))
          (when (and offer stamp (not (workbench-slides--same-revision-p file stamp)))
            (user-error "%s" (workbench-slides--explain "changed")))
          (workbench-slides--render)
          (when (eq stage workbench-slides--opening)
            (workbench-slides--worker
             'slides-open "slide_powerpoint.py"
             (append (list :file file :graphics (if graphics t :false))
                     (when approved (list :approved approved)))
             (lambda (result)
               (when (buffer-live-p owner)
                 (with-current-buffer owner
                   (when disabled
                     (dolist (key '(:error :fallback))
                       (when (equal (plist-get result key) "tools")
                         (setf (plist-get result key) disabled))))
                   (workbench-slides--finish-open file stage result reload stamp))))
             stage)
            (setq submitted t)))
      (when (and (not submitted) (eq stage workbench-slides--opening))
        (workbench-slides--cancel-open)
        (ignore-errors (workbench-slides--render))))))

(defun workbench-slides--remember-image (index)
  "Keep only the last six page rasters of the open PDF."
  (setq workbench-slides--recent (cons index (delq index workbench-slides--recent)))
  (when (> (length workbench-slides--recent) 6)
    (let* ((page (aref (workbench-slides--pages) (car (last workbench-slides--recent))))
           (file (plist-get page :image)))
      (workbench-slides--flush-file file)
      (ignore-errors (delete-file file))
      (setf (plist-get page :image) nil)
      (setq workbench-slides--recent (butlast workbench-slides--recent)))))

(defun workbench-slides--raster (index)
  "Request only INDEX and supersede slow earlier page requests."
  (let* ((pages (workbench-slides--pages))
         (directory workbench-slides--cache)
         (owner (current-buffer))
         (number (number-to-string (1+ index)))
         (prefix (make-temp-name (expand-file-name "page-" directory)))
         (file (concat prefix ".png"))
         (default-directory (file-name-as-directory directory)))
    (setq workbench-slides--rendering (cons index file))
    (workbench-async-run
     'slides-page
     (list "pdftoppm" "-f" number "-l" number "-singlefile" "-scale-to" "3840"
           "-png" "deck.pdf" prefix)
     (lambda (status _output)
       (when (buffer-live-p owner)
         (with-current-buffer owner
           (when (and (eq directory workbench-slides--cache)
                      (eq file (cdr workbench-slides--rendering)))
             (setq workbench-slides--rendering nil)
             (if (and (eq status 0) (file-regular-p file)
                      (> (file-attribute-size (file-attributes file)) 0))
                 (progn
                   ;; Adding a property can replace the head of a plist.
                   (setf (plist-get (aref pages index) :image) file)
                   (workbench-slides--remember-image index))
               (when (file-exists-p file) (ignore-errors (delete-file file)))
               (setq workbench-slides--recent (delq index workbench-slides--recent))
               (setf (plist-get (aref pages index) :image) nil
                     (plist-get (aref pages index) :raster-failed) t))
             (when (= index workbench-slides--index)
               (workbench-slides--render))))))
     :timeout 20 :limit 32768 :label "Slide preview" :private t)))

(defun workbench-slides--waiting-p (page)
  "Ensure a graphical PowerPoint page is ready without blocking Emacs."
  (when (and workbench-slides--cache (not workbench-slides--text)
             (not (plist-get page :raster-failed))
             (image-type-available-p 'png)
             (seq-some (lambda (w) (workbench-view-graphics-p (window-frame w)))
                       (get-buffer-window-list (current-buffer) nil 'visible)))
    (if (and (plist-get page :image) (file-readable-p (plist-get page :image)))
        (progn (workbench-slides--remember-image workbench-slides--index) nil)
      (unless (eql (car workbench-slides--rendering) workbench-slides--index)
        (when workbench-slides--rendering
          (workbench-async-cancel 'slides-page)
          (ignore-errors (delete-file (cdr workbench-slides--rendering))))
        (workbench-slides--raster workbench-slides--index))
      (and workbench-slides--rendering t))))

(provide 'workbench-slides-powerpoint)
;;; slides-powerpoint.el ends here
