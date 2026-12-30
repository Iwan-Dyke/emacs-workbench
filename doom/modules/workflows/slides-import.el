;;; workflows/slides-import.el --- Private slide jobs, stores and page rasters -*- lexical-binding: t; -*-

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

(defun workbench-slides--file-label (file)
  "Show only a single line of FILE's name in the local preview."
  (replace-regexp-in-string "[[:cntrl:]]" " "
                            (file-name-nondirectory (substring-no-properties file))))

(defun workbench-slides--explain (code)
  (pcase code
    ("tools" "For the full layout install LibreOffice and Poppler (pdfinfo and pdftoppm).")
    ("pdf-tools" "PDF slides need Poppler (pdfinfo and pdftoppm).")
    ("slidev-tools" "Install Slidev in the project and put Node on the Emacs PATH. See docs/slides.md.")
    ("slidev" "Slidev could not export. Check the project, themes, Playwright and browser. See docs/slides.md.")
    ("stale" "The export predates the source. Refresh the export to use its layout.")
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
    ("storage" "Cannot create a private preview. Check the daemon’s temporary folder and free space.")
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

(defun workbench-slides--revision (attrs)
  "Encode file or directory ATTRS for the local reader."
  (vector (file-attribute-inode-number attrs) (file-attribute-device-number attrs)
          (file-attribute-size attrs)
          (car (time-convert (file-attribute-modification-time attrs) 1000000000))
          (car (time-convert (file-attribute-status-change-time attrs) 1000000000))))

(defun workbench-slides--stamp (file)
  "Identify the local FILE revision and preview preference without reading it."
  (when-let* ((attrs (file-attributes file))
              ((null (file-attribute-type attrs))))
    (list (workbench-slides--revision attrs) workbench-slides-powerpoint-graphics workbench/profile)))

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

(defun workbench-slides--make-stage (browser)
  "Create a private directory with room for a BROWSER socket if needed."
  ;; A Unix socket path can be limited to 104 bytes. Reserve 23 for
  ;; the stage name and 45 for Chromium's random dir and SingletonSocket.
  (let ((short (and browser (memq system-type '(gnu/linux darwin))
                    (> (string-bytes (file-truename temporary-file-directory)) 35)
                    (file-writable-p "/tmp")
                    (/= 0 (logand #o1000 (or (file-modes "/tmp") 0))))))
    (make-temp-file (if short "/tmp/workbench-slides-" "workbench-slides-") t)))

(defun workbench-slides--start-import (file script request notify finish &optional browser)
  "Run SCRIPT with REQUEST in a private stage owned by this viewer.
Use a short socket path for BROWSER exports.
Notify before starting. Only the current request can pass its stage and
reply to FINISH, which must adopt or discard the stage."
  (workbench-slides--cancel-open)
  (if-let* ((stage (condition-case nil (workbench-slides--make-stage browser)
                     (file-error nil))))
      (workbench-slides--submit-import stage file script request notify finish)
    (workbench-slides--import-error file (workbench-slides--stamp file) "storage" notify)))

(defun workbench-slides--submit-import (stage file script request notify finish)
  "Publish STAGE before starting SCRIPT and deliver only its current reply."
  (let ((owner (current-buffer)) submitted)
    (push stage workbench-slides--temporary)
    (setq workbench-slides--opening stage workbench-slides--opening-file file
          workbench-slides--failure nil)
    (unwind-protect
        (progn
          (funcall notify)
          (when (eq stage workbench-slides--opening)
            (workbench-slides--worker
             'slides-open script request
             (lambda (result)
               (when (buffer-live-p owner)
                 (with-current-buffer owner
                   (when (eq stage workbench-slides--opening)
                     (setq workbench-slides--opening nil workbench-slides--opening-file nil)
                     (funcall finish stage result)))))
             stage)
            (setq submitted t)))
      (when (and (not submitted) (eq stage workbench-slides--opening))
        (workbench-slides--cancel-open)
        (ignore-errors (funcall notify))))))

(defun workbench-slides--import-error (file stamp reason notify)
  "Leave the last verified presentation available after a failed import."
  (setq workbench-slides--failed-stamp stamp
        workbench-slides--failure (cons file (workbench-slides--explain reason)))
  (funcall notify))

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

(provide 'workbench-slides-import)
;;; slides-import.el ends here
