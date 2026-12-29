;;; workflows/slides-powerpoint.el --- Local PowerPoint previews -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'json)
(require 'seq)
(require 'subr-x)
(unless (featurep 'workbench-async-eval) (load! "../tools/async-eval"))
(declare-function workbench-view-text-only-p "../tools/display")
(declare-function workbench-view-graphics-p "../tools/display")
(declare-function workbench-async-run "../tools/async-eval")
(declare-function workbench-async-cancel "../tools/async-eval")
(defvar workbench/profile)

(defcustom workbench-slides-powerpoint-graphics t
  "Preview embedded pictures and offer one trusted LibreOffice conversion.
Set to nil for text only. Browsing and ordinary opens never launch Office."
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
    ("tools" "For the full layout install LibreOffice and Poppler (pdfinfo and pdftoppm).")
    ("trust" "Press g for the full layout and thumbnails. Approve only a deck you trust.")
    ("disabled" "PowerPoint graphics are disabled in this profile.")
    ("terminal" (if (workbench-view-text-only-p)
                    "Choose a graphical theme with SPC e t to enable previews."
                  "Use a graphical Emacs frame for pictures and full layout."))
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

(defun workbench-slides--flush-file (file)
  "Evict FILE only on builds that cache graphical images."
  (when (and file (fboundp 'clear-image-cache))
    (clear-image-cache file)))

(defun workbench-slides--replace-cache (deck &optional next)
  "Release DECK's embedded pictures or rendered PDF before adopting NEXT."
  (workbench-slides--cancel-open)
  (when-let* ((assets (plist-get deck :assets)))
    ;; Mixed pages release their own display specs on page turn. A single
    ;; picture filling a slide follows the ordinary image-deck path instead.
    (cl-loop for page across (plist-get deck :slides)
             do (workbench-slides--flush-file (plist-get page :image)))
    (workbench-slides--discard assets))
  (when workbench-slides--cache
    (workbench-slides--cancel-raster)
    (dolist (index workbench-slides--recent)
      (workbench-slides--flush-file (plist-get (aref (plist-get deck :slides) index) :image)))
    (workbench-slides--discard workbench-slides--cache))
  (setq workbench-slides--cache next workbench-slides--recent nil
        workbench-slides--rendering nil workbench-slides--failure nil
        workbench-slides--failed-stamp nil))

(defun workbench-slides--clear-import ()
  "Dismiss any pending read or failure. Return non-nil on a change."
  (when (or workbench-slides--opening workbench-slides--failure)
    (workbench-slides--cancel-open)
    (setq workbench-slides--failure nil workbench-slides--failed-stamp nil)
    t))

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

(defun workbench-slides--retry-changed-p (file)
  "Retry a failed preview only after FILE itself has changed."
  (and workbench-slides--failure (equal (car workbench-slides--failure) file)
       (not (workbench-slides--same-revision-p file workbench-slides--failed-stamp))))

(defun workbench-slides--staged-picture (stage name)
  "Return only an ordinary generated picture inside STAGE."
  (when (and (stringp name)
             (string-match-p (rx bos "art-" (+ digit) "." (or "png" "jpeg" "jpg") eos) name))
    (let ((file (expand-file-name name stage)))
      (and (file-regular-p file) (not (file-symlink-p file)) file))))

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
          (let ((assets (workbench-slides--adopt-pictures pages stage)))
            (unless (or rendered assets) (workbench-slides--discard stage))
            (funcall notify
             (list :file file :title (file-name-base file) :powerpoint t :stamp stamp
                   :fallback fallback :assets assets :slides pages)
             (and rendered stage)))
        (workbench-slides--discard stage)
        (setq workbench-slides--failed-stamp stamp
              workbench-slides--failure
              (cons file (workbench-slides--explain (if changed "changed" (plist-get result :error)))))
        (funcall notify)))))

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
  "Read FILE asynchronously.  Only OFFER a trust prompt on explicit request.
Call NOTIFY with the deck and cache on success, without arguments for status."
  (workbench-slides--cancel-open)
  (let ((stamp (workbench-slides--stamp file))
        (stage (make-temp-file "workbench-slides-" t))
        (disabled (cond ((not workbench-slides-powerpoint-graphics) "disabled")
                        ((not (workbench-view-graphics-p)) "terminal")))
        (owner (current-buffer))
        submitted)
    (push stage workbench-slides--temporary)
    (setq workbench-slides--opening stage workbench-slides--opening-file file
          workbench-slides--failure nil)
    ;; A redraw or interrupted launch can unwind before any callback owns the
    ;; stage. Never cancel a replacement that started during the redraw.
    (unwind-protect
        (let* ((graphics (and (not disabled) (workbench-slides--office-tools-p)))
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
          (funcall notify)
          (when (eq stage workbench-slides--opening)
            (workbench-slides--worker
             'slides-open "slide_powerpoint.py"
             (append (list :file file :graphics (if graphics t :false))
                     (unless disabled (list :pictures t))
                     (when approved (list :approved approved)))
             (lambda (result)
               (when (buffer-live-p owner)
                 (with-current-buffer owner
                   (when disabled
                     (dolist (key '(:error :fallback))
                       (when (equal (plist-get result key) "tools")
                         (setf (plist-get result key) disabled))))
                   (workbench-slides--finish-open file stage result stamp notify))))
             stage)
            (setq submitted t)))
      (when (and (not submitted) (eq stage workbench-slides--opening))
        (workbench-slides--cancel-open)
        (ignore-errors (funcall notify))))))

(defun workbench-slides--remember-image (pages index)
  "Keep only the last six page rasters of the open PDF."
  (setq workbench-slides--recent (cons index (delq index workbench-slides--recent)))
  (when (> (length workbench-slides--recent) 6)
    (let* ((page (aref pages (car (last workbench-slides--recent))))
           (file (plist-get page :image)))
      (workbench-slides--flush-file file)
      (ignore-errors (delete-file file))
      (setf (plist-get page :image) nil)
      (setq workbench-slides--recent (butlast workbench-slides--recent)))))

(defun workbench-slides--cancel-raster ()
  (when workbench-slides--rendering
    (let ((file (cdr workbench-slides--rendering)))
      (setq workbench-slides--rendering nil)
      (workbench-async-cancel 'slides-page)
      (ignore-errors (delete-file file)))))

(defun workbench-slides--request-raster (pages index ready)
  "Populate PAGES at INDEX.  Notify READY with INDEX on deferred completion."
  (workbench-slides--cancel-raster)
  (let* ((directory workbench-slides--cache)
         (pending nil)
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
                   (workbench-slides--remember-image pages index))
               (when (file-exists-p file) (ignore-errors (delete-file file)))
               (setq workbench-slides--recent (delq index workbench-slides--recent))
               (setf (plist-get (aref pages index) :image) nil
                     (plist-get (aref pages index) :raster-failed) t))
             (when pending (funcall ready index))))))
     :timeout 20 :limit 32768 :label "Slide preview" :private t)
    ;; A launch error can deliver a result before async-run returns. The
    ;; caller is still painting and will use the updated page itself.
    (setq pending t)))

(provide 'workbench-slides-powerpoint)
;;; slides-powerpoint.el ends here
