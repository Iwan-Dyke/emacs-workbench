;;; workflows/slides-viewer.el --- Display and navigate one deck -*- lexical-binding: t; -*-

(require 'workbench-display
         (expand-file-name "../tools/display" (file-name-directory (macroexp-file-name))))
(require 'cl-lib)
(require 'subr-x)
(require 'workbench-canvas-ui
         (expand-file-name "../tools/canvas-ui" (file-name-directory (macroexp-file-name))))
;; Browsing files and reading a text deck never need the graphical stage.
(autoload 'workbench-slides--show
  (expand-file-name "slides-stage" (file-name-directory load-file-name)))
(declare-function workbench-slides--release-media "slides-stage")
(declare-function workbench-slides--native-reading "slides-stage")
(require 'workbench-slides-source
         (expand-file-name "slides-source" (file-name-directory (macroexp-file-name))))
(require 'workbench-slides-content
         (expand-file-name "slides-content" (file-name-directory (macroexp-file-name))))
(require 'workbench-slides-powerpoint
         (expand-file-name "slides-powerpoint" (file-name-directory (macroexp-file-name))))
(require 'workbench-slides-original
         (expand-file-name "slides-original" (file-name-directory (macroexp-file-name))))
(declare-function org-fold-show-context "org-fold")

(defface workbench-slides-stage
  '((((type graphic)) :background "#0b1729" :foreground "#fff6e6"))
  "Backdrop around the authored slide." :group 'workbench)
(defface workbench-slides-title
  '((t :height 1.5 :weight bold))
  "Heading when reading a presentation as text." :group 'workbench)

(defvar workbench-slides--name "*Workbench Slides*")
(defvar-local workbench-slides--deck nil)
(defvar-local workbench-slides--index 0)
(defvar-local workbench-slides--image nil)
(defvar-local workbench-slides--geometry nil)
(defvar-local workbench-slides--text nil)
(defvar-local workbench-slides--controls t)
(defvar-local workbench-slides--panel nil)
(defvar-local workbench-slides--preview-label nil)
(defvar-local workbench-slides--preview-check nil)
(defvar-local workbench-slides--replace-preview-hook nil
  "Close a prior transient presentation owned by this source buffer.")

(defvar-local workbench-slides--after-render-hook nil
  "Functions to run in this viewer after it displays a page or status.")

(defun workbench-slide-library--pair ()
  "Return the live (LIBRARY . PREVIEW) split we created on this frame.
Ignore windows repurposed by the user, even if a marker survived."
  (let* ((here (selected-window))
         (right (if (window-parameter here 'workbench-slide-preview)
                    here (window-next-sibling here)))
         (left (and right (window-prev-sibling right))))
    (when (and (window-live-p left) (window-live-p right)
               (window-parameter right 'workbench-slide-preview)
               (eq (window-buffer right) (get-buffer workbench-slides--name))
               (with-current-buffer (window-buffer right) (derived-mode-p 'workbench-slides-mode))
               (with-current-buffer (window-buffer left) (derived-mode-p 'workbench-slide-library-mode)))
      (cons left right))))

(defun workbench-slides--pages ()
  (plist-get workbench-slides--deck :slides))

(defun workbench-slides--page ()
  (when-let* ((pages (workbench-slides--pages)))
    (aref pages workbench-slides--index)))

(defun workbench-slides--slidev-p ()
  "Only a local saved Markdown deck can request a project render."
  (when-let* ((file (plist-get workbench-slides--deck :file)))
    (and (not (file-remote-p file)) (workbench-slides--markdown-p file))))

(defun workbench-slides--ready ()
  (when (or workbench-slides--opening workbench-slides--failure (not workbench-slides--deck))
    (user-error "Wait for the presentation or press q to return")))

(defun workbench-slides--body-height (window)
  "Measure WINDOW without counting Home's last image as the slide header.
Before the first redisplay Emacs can report the previous buffer's first
glyph row as the header.  Slides has one line of text.  Allow for borders
and theme padding, and use its actual face height for an oversized row."
  (let ((body (window-body-height window t)))
    (if-let* ((header-line-format)
              (header (window-header-line-height window))
              (line (save-excursion (window-font-height window 'header-line)))
              ((> header (* 2 line))))
        (+ body (- header line))
      body)))

(defun workbench-slides--body-width (window)
  "Usable width of WINDOW in pixels after allowing for the page gutters."
  (- (window-body-width window t) 8))

(defun workbench-slides--fit ()
  "Return common logical width, height and safe backing density, or nil."
  (when-let* ((workbench-slides--deck)
              ((not (or workbench-slides--text workbench-slides--panel
                        workbench-slides--opening workbench-slides--failure)))
              (windows (get-buffer-window-list (current-buffer) nil 'visible))
              (page (workbench-slides--page))
              (supported (if (or (plist-get page :image) (plist-get page :pictures))
                             #'workbench-view-graphics-p
                           #'workbench-canvas-available-p))
              ((cl-every (lambda (w) (funcall supported (window-frame w))) windows)))
    (list (cl-loop for w in windows minimize (workbench-slides--body-width w))
          (cl-loop for w in windows minimize (- (workbench-slides--body-height w) 4))
          (workbench-canvas-common-scale windows))))

(defun workbench-slides--help ()
  "Describe viewer actions without showing a file path or speaker notes."
  (let ((text-only (workbench-view-text-only-p))
        (spec (cdr workbench-slides--image))
        (office (plist-get workbench-slides--deck :powerpoint))
        (original (plist-get workbench-slides--deck :original)))
    (concat
     (propertize "  Slides" 'face 'workbench-slides-title)
     (cond ((eq (plist-get spec :type) 'canvas)
            (format "     Canvas   %d × %d pixels" (plist-get spec :data-width)
                    (plist-get spec :data-height)))
           (text-only "     Matrix / Terminal")
           ((and spec original) (concat "     " original " layout"))
           (spec "     Image") (workbench-slides--text "     Text")
           (t "     Text fallback"))
     "\n\n"
     "  Move      j / l / RET   Next        k / h   Previous\n"
     "            ← / →         Change slide     Home / End   First / last\n"
     (if office "            /             Jump by title or number\n\n"
       "            /             Jump by title    1–4          Follow choice\n\n")
     "  Present   f             Controls          F11          Full screen\n"
     "            b             Blank / resume    "
     (if text-only "SPC e t      Change theme" "v            Text / auto")
     "\n\n"
     "  Browse    TAB           Focus tree        L            Slide library\n"
     (when (and workbench-slides--cache (not text-only) (workbench-slide-library--pair))
       "            T             Toggle thumbnails in the tree\n")
     "            o             Open deck\n"
     (if workbench-slides--preview-label
         (concat "  Preview   " workbench-slides--preview-label
                 "   e  Return to note   E  Export public PNGs\n\n")
       (concat "            d             Example decks     r            Reload saved deck\n"
               (cond (office "            g             Request full layout for a trusted PowerPoint\n            PowerPoint previews are read-only.\n\n")
                     ((and original (workbench-slides--pdf-p (plist-get workbench-slides--deck :file)))
                      "            PDF presentations are read-only.\n\n")
                     (t (concat (when (workbench-slides--slidev-p)
                                  "            g             Full Slidev layout for a trusted project\n")
                                (if original "            e             Edit source\n\n"
                                  "            e             Edit source       E            Export PNGs\n\n"))))))
     "  Return    ? / q         Close this guide. Press q on a slide to leave."
     (when-let* ((notice (plist-get (workbench-slides--page) :notice)))
       (concat "\n\n  Simplified slide    " notice
               (when (workbench-slides--slidev-p)
                 "\n  Press g for a trusted Slidev render or open an export with o.")))
     (when-let* ((reason (plist-get workbench-slides--deck :layout-error)))
       (concat "\n\n  Export skipped    " (workbench-slides--explain reason)))
     (when (plist-get (workbench-slides--page) :raster-failed)
       "\n\n  Page unavailable    Poppler could not draw this page. Press r to retry.")
     (when-let* ((reason (plist-get workbench-slides--deck :fallback)))
       (unless (and (equal reason "trust") (plist-get (workbench-slides--page) :notice))
         (concat "\n\n  PowerPoint preview    " (workbench-slides--explain reason)))))))

(defvar workbench-action-local-entries)

(defun workbench-slides--release ()
  (when (featurep 'workbench-slides-stage) (workbench-slides--release-media))
  (workbench-slides--replace-cache workbench-slides--deck))

(defun workbench-slides--raster-ready (index)
  "Repaint a completed preview only while INDEX is still selected."
  (when (= index workbench-slides--index)
    (workbench-slides--render)))

(defun workbench-slides--raster (index)
  (workbench-slides--request-raster
   (workbench-slides--pages) index #'workbench-slides--raster-ready))

(defun workbench-slides--waiting-p (page)
  "Ensure a graphical PDF page is ready without blocking Emacs."
  (when (and workbench-slides--cache (not workbench-slides--text)
             (not (plist-get page :raster-failed))
             (image-type-available-p 'png)
             (seq-some (lambda (w) (workbench-view-graphics-p (window-frame w)))
                       (get-buffer-window-list (current-buffer) nil 'visible)))
    (if (and (plist-get page :image) (file-readable-p (plist-get page :image)))
        (progn
          (workbench-slides--remember-image
           (workbench-slides--pages) workbench-slides--index)
          nil)
      (unless (eql (car workbench-slides--rendering) workbench-slides--index)
        (workbench-slides--raster workbench-slides--index))
      (and workbench-slides--rendering t))))

(defun workbench-slides--aligned-table (page)
  "Use aligned native text when a table needs fonts outside Canvas."
  (when-let* (((< (length (plist-get page :body)) 4096))
              (rows (workbench-slides--preview-cells page)))
    (let ((widths (apply #'cl-mapcar (lambda (&rest column) (apply #'max (mapcar #'string-width column)))
                         rows)))
      (propertize
       (mapconcat
        (lambda (row)
          (string-trim-right
           (string-join (cl-mapcar (lambda (cell width)
                                     (concat cell (make-string (- width (string-width cell)) ?\s)))
                                   row widths) "   ")))
        rows "\n")
       'face 'fixed-pitch))))

(defun workbench-slides--readable-body (page)
  "Keep code literal and format the public outline when Canvas cannot fit."
  (cond
   (workbench-slides--text (plist-get page :body))
   ((plist-get page :blocks)
    (mapconcat (pcase-lambda (`(,kind . ,line))
                 (pcase kind
                   ('heading (propertize line 'face 'bold))
                   ('item (concat "  •  " line))
                   ('label (propertize line 'face 'font-lock-keyword-face))
                   ('quote (propertize line 'face 'italic))
                   ('code (propertize line 'face 'fixed-pitch))
                   (_ line)))
               (plist-get page :blocks) "\n"))
   ((plist-get page :code) (string-join (cdr (plist-get page :code)) "\n"))
   ((workbench-slides--aligned-table page))
   ((plist-get page :display-body))
   (t (plist-get page :body))))

(defun workbench-slides--render ()
  "Redraw the selected slide entirely from the in-memory deck."
  (unless (derived-mode-p 'workbench-slides-mode)
    (user-error "Open Slides with SPC f v first"))
  (let* ((inhibit-read-only t)
         (page (workbench-slides--page))
         (text (concat (when-let* ((caption (plist-get page :caption)))
                         (concat (propertize caption 'face 'shadow) "\n"))
                       (propertize (or (plist-get page :title) "") 'face 'workbench-slides-title)
                       "\n\n" (workbench-slides--readable-body page))))
    ;; Retain the last verified deck for cancellation, never its display
    ;; surface while a different file is being opened or has failed.
    (when (or workbench-slides--opening workbench-slides--failure (workbench-view-text-only-p))
      (setq workbench-slides--image nil))
    (setq-local workbench-action-local-entries
                (unless workbench-slides--panel
                  (workbench-view-numbered-actions "Follow slide choice" 'workbench-slides-choose
                                                  (min 4 (length (plist-get page :choices))))))
    (when (featurep 'workbench-slides-stage) (workbench-slides--release-media))
    (erase-buffer)
    (setq header-line-format (and workbench-slides--controls (not workbench-slides--panel)
                                  '(:eval (workbench-slides--header)))
          truncate-lines nil
          workbench-slides--geometry (workbench-slides--fit))
    (cond
     ((eq workbench-slides--panel 'blank))
     ((eq workbench-slides--panel 'guide) (insert (workbench-slides--help)))
     (workbench-slides--opening
      (insert "\n  Opening presentation…    q cancel\n\n  "
              (workbench-slides--file-label workbench-slides--opening-file)))
     (workbench-slides--failure
      (let* ((file (car workbench-slides--failure))
             (slidev (workbench-slides--markdown-p file)))
        (insert "\n  " (propertize (cond ((workbench-slides--powerpoint-p file) "PowerPoint unavailable")
                                        (slidev "Slidev export unavailable")
                                        (t "Presentation unavailable")) 'face 'warning)
                "    " (workbench-slides--file-label file)
                "\n\n  " (cdr workbench-slides--failure)
                (if slidev "\n\n  g retry export    r local preview" "\n\n  r retry")
                "    L library    q return")))
     ((null page) (insert "\n  L library    o open    d examples"))
     ((workbench-slides--waiting-p page)
      (setq workbench-slides--image nil)
      (insert (format "\n  Rendering slide %d…    v text" (1+ workbench-slides--index))))
     ((and (not workbench-slides--text) (plist-get page :raster-failed))
      (setq workbench-slides--image nil)
      (insert (propertize "  Page unavailable    r retry    ? details\n\n" 'face 'warning) text))
     (t
      (let ((pictures (plist-get page :pictures)))
        (setq workbench-slides--image
              (and workbench-slides--geometry
                   (workbench-slides--show workbench-slides--deck workbench-slides--index
                                           text workbench-slides--geometry workbench-slides--image))
              truncate-lines (and workbench-slides--image
                                  (or (not pictures)
                                      (eq (plist-get (cdr workbench-slides--image) :type) 'canvas))))
        (unless workbench-slides--image
          (insert text)
          (when (and workbench-slides--geometry
                     (or (plist-get page :markdown) (plist-get workbench-slides--deck :powerpoint)))
            (workbench-slides--native-reading page workbench-slides--geometry))
          (when pictures
            (insert (propertize (format "\n\nPictures not displayed   %d" (length pictures))
                                'face 'shadow)))))))
    (unless (eq 'canvas (plist-get (cdr-safe workbench-slides--image) :type))
      (workbench-canvas-release))
    (goto-char (point-min))
    (dolist (window (get-buffer-window-list nil nil 'visible))
      (set-window-start window (point-min))
      (set-window-hscroll window 0))
    (set-buffer-modified-p nil)
    (run-hooks 'workbench-slides--after-render-hook)))

(defun workbench-slides--go (index)
  (workbench-slides--ready)
  (when (eq workbench-slides--panel 'guide) (setq workbench-slides--panel nil))
  (setq workbench-slides--index (max 0 (min index (1- (length (workbench-slides--pages))))))
  (workbench-slides--render))

(defun workbench-slides-first ()
  "Go to the first slide."
  (interactive)
  (workbench-slides--go 0))

(defun workbench-slides-last ()
  "Go to the last slide."
  (interactive)
  (workbench-slides--go (1- (length (workbench-slides--pages)))))

(defun workbench-slides-next ()
  "Advance one slide."
  (interactive)
  (workbench-slides--go (1+ workbench-slides--index)))

(defun workbench-slides-previous ()
  "Go back one slide."
  (interactive)
  (workbench-slides--go (1- workbench-slides--index)))

(defun workbench-slides-jump ()
  "Choose a slide by number or title."
  (interactive)
  (workbench-slides--ready)
  (let ((choices (cl-loop for slide across (workbench-slides--pages) for i from 0
                          collect (cons (format "%02d  %s" (1+ i) (plist-get slide :title)) i))))
    (when-let* ((choice (assoc (completing-read "Slide: " choices nil t nil t) choices)))
      (workbench-slides--go (cdr choice)))))

(defun workbench-slides-choose (number)
  "Follow choice NUMBER to a unique visible slide in this deck."
  (interactive (list (if (memq last-command-event '(?1 ?2 ?3 ?4))
                         (- last-command-event ?0)
                       (read-number "Choice: "))))
  (workbench-slides--ready)
  (let* ((pages (workbench-slides--pages))
         (choices (plist-get (aref pages workbench-slides--index) :choices))
         (title (and (integerp number) (<= 1 number (length choices))
                     (car (nth (1- number) choices))))
         (matches (cl-loop for page across pages for i from 0
                           when (equal (plist-get page :title) title) collect i)))
    (unless title (user-error "No such choice on this slide"))
    (unless (length= matches 1) (user-error "Expected one slide named %s" title))
    (workbench-slides--go (car matches))))

(defun workbench-slides--restore-page (pages reload)
  "Locate an explicit (INDEX . TITLE) in PAGES, or resume on an ordinary RELOAD."
  (let* ((requested (consp reload))
         (index (if requested (car reload) workbench-slides--index))
         (title (if requested (cdr reload) (plist-get (workbench-slides--page) :title)))
         (key (lambda (slide) (plist-get slide :title))))
    (cond ((and (< index (length pages)) (equal title (funcall key (aref pages index)))) index)
          ((and requested (/= (cl-count title pages :key key :test #'equal) 1))
           (message "Slide changed. Opened the first slide. Press / to choose another.")
           0)
          (t (or (cl-position title pages :key key :test #'equal)
                 (min index (1- (length pages))))))))

(defun workbench-slides--install (deck &optional pos reload cache)
  "Adopt a verified DECK at source POS. Preserve location for RELOAD."
  (let* ((pages (plist-get deck :slides))
         (index (and reload (workbench-slides--restore-page pages reload))))
    (workbench-slides--replace-cache workbench-slides--deck cache)
    ;; An asynchronous load must never undo an intentional blackout.
    (when (or (not reload) cache) (setq workbench-slides--text nil))
    (when (eq workbench-slides--panel 'guide) (setq workbench-slides--panel nil))
    (setq workbench-slides--deck deck
          workbench-slides--image nil
          workbench-slides--index
          (cond
           (reload index)
           (pos (or (cl-position-if (lambda (s) (<= (or (plist-get s :start)
                                                         (plist-get s :begin) 1) pos))
                                   pages :from-end t) 0))
           (t 0)))))

(defun workbench-slides--resume-p (file)
  "Reuse only the last verified deck for the same unchanged FILE."
  (and (not (or workbench-slides--opening workbench-slides--failure))
       (equal file (plist-get workbench-slides--deck :file))
       (workbench-slides--same-revision-p file (plist-get workbench-slides--deck :stamp))
       (or (plist-get workbench-slides--deck :trusted)
           (equal (plist-get workbench-slides--deck :companion)
                  (workbench-slides--companion file)))
       (or (not (plist-get workbench-slides--deck :assets))
           (file-directory-p (plist-get workbench-slides--deck :assets)))
       (or (not workbench-slides--cache)
           (file-exists-p (expand-file-name "deck.pdf" workbench-slides--cache)))))

(defun workbench-slides--import (file &optional reload offer rejected)
  "Present a verified PowerPoint result without replacing a deck on failure."
  (when (eq workbench-slides--panel 'guide) (setq workbench-slides--panel nil))
  (workbench-slides--open-powerpoint
   file offer
   (lambda (&optional deck cache)
     (when deck
       (when cache (setq deck (plist-put deck :trusted t)))
       (when rejected (setq deck (append rejected deck)))
       (workbench-slides--install deck nil reload cache))
     (workbench-slides--render))))

(defun workbench-slides--show-saved (file static &optional reload pos original)
  "Choose one layout for FILE. Only ORIGINAL may run project code.
Use STATIC as the public outline and fallback for a saved Org or Markdown deck."
  (let* ((slidev (and original (workbench-slides--markdown-p file)))
         (pdf (workbench-slides--pdf-p file))
         (companion (unless original (workbench-slides--companion file))))
    (cl-labels
        ((show (&optional deck cache)
           (when deck (workbench-slides--install deck pos reload cache))
           (workbench-slides--render))
         (preview (reason &optional pages-id)
           (let ((rejected (when reason (list :companion companion :layout-error reason
                                              :pages-id pages-id))))
             (if static (show (append rejected static))
               (workbench-slides--import file reload original rejected)))))
      (cond ((and pdf (not (workbench-view-graphics-p)))
             (user-error "%s" (workbench-slides--explain "terminal")))
            ((or companion slidev pdf)
             (workbench-slides--open-render file static companion slidev #'show #'preview))
            (t (preview nil))))))

(defun workbench-slides--prepare-visit (file page &optional original)
  "Check a library selection before switching panes or replacing the outline.
Only ORIGINAL can request a trusted render if the local reader cannot
verify FILE's outline. Never guess titles or visibility for such a deck."
  (cond ((workbench-slides--resume-p file) 'resume)
        ((and page (not (workbench-slides--powerpoint-p file)))
         (user-error "Presentation changed. Press h and reopen the deck"))
        ((equal file workbench-slides--opening-file) 'pending)
        ((or (workbench-slides--powerpoint-p file) (workbench-slides--pdf-p file)) 'import)
        ((and original (workbench-slides--markdown-p file))
         (condition-case nil (workbench-slides--read-saved file)
           (user-error 'import)))
        (t (workbench-slides--read-saved file))))

(defun workbench-slides--visit (file prepared target original)
  "Open FILE with PREPARED action at TARGET (INDEX . TITLE) if supplied.
Only ORIGINAL can request a trusted render."
  (setq workbench-slides--controls t)
  (when original (setq workbench-slides--text nil))
  (pcase prepared
    ('resume
     (workbench-slides--go (or (car target) workbench-slides--index))
     (when original (workbench-slides-graphics)))
    ('pending (workbench-slides--render))
    ('import (workbench-slides--show-saved
              file nil target nil (and original (or (workbench-slides--markdown-p file)
                                                   (not (workbench-slides--companion file))))))
    (_ (workbench-slides--show-saved file prepared)
       (when (and original (not workbench-slides--opening)) (workbench-slides-graphics)))))

(defun workbench-slides--read-saved (file)
  "Read FILE as data and tag a local text deck with its verified revision.
Use the same revision check as PowerPoint before reusing its outline."
  (let* ((stamp (unless (or (file-remote-p file) (file-directory-p file))
                  (workbench-slides--stamp file)))
         (deck (workbench-slides--read file)))
    (when (and stamp (not (workbench-slides--same-revision-p file stamp)))
      (user-error "The presentation changed while opening. Try again"))
    (if stamp (plist-put deck :stamp stamp) deck)))

(defun workbench-slides-reload (&optional offer)
  "Reload the saved deck.  Interactively OFFER trusted PowerPoint rendering."
  (interactive (list t))
  (when workbench-slides--opening (user-error "Already opening a presentation"))
  (when workbench-slides--preview-label
    (user-error "Press q and preview the saved note again"))
  (let ((file (or (car workbench-slides--failure) (plist-get workbench-slides--deck :file))))
    (cond
     ((null file) (user-error "Open a deck first"))
     ((or (workbench-slides--powerpoint-p file) (workbench-slides--pdf-p file)
          (and (equal file (plist-get workbench-slides--deck :file))
               (plist-get workbench-slides--deck :powerpoint)))
      (workbench-slides--show-saved file nil (equal file (plist-get workbench-slides--deck :file))
                                    nil offer))
     (t
      (let ((deck (workbench-slides--read-saved file)))
        (cl-loop for page across (plist-get deck :slides)
                 do (workbench-slides--flush-file (plist-get page :image))
                 (mapc #'workbench-slides--flush-file (plist-get page :pictures)))
        (workbench-slides--show-saved file deck (equal file (plist-get workbench-slides--deck :file))))))))

(defun workbench-slides-graphics ()
  "Use the saved layout or ask before running Slidev or LibreOffice once."
  (interactive)
  (when workbench-slides--opening (user-error "Already opening a presentation"))
  (let ((file (or (car workbench-slides--failure) (plist-get workbench-slides--deck :file))))
    (cond
     ((or (not file) workbench-slides--preview-label) (workbench-slides-reload))
     ((and (or workbench-slides--cache (plist-get workbench-slides--deck :original))
           (workbench-slides--resume-p file))
      (setq workbench-slides--text nil)
      (workbench-slides--go workbench-slides--index))
     ((workbench-slides--markdown-p file)
      (workbench-slides--show-saved file (condition-case nil (workbench-slides--read-saved file)
                                           (user-error nil))
                                    (equal file (plist-get workbench-slides--deck :file)) nil t))
     ((or (workbench-slides--powerpoint-p file) (plist-get workbench-slides--deck :powerpoint))
      (workbench-slides--check-original)
      (workbench-slides-reload t))
     (t (workbench-slides-reload)))))

(defun workbench-slides-source ()
  "Visit the current slide’s source heading or image."
  (interactive)
  (workbench-slides--ready)
  (when (plist-get workbench-slides--deck :powerpoint)
    (user-error "PowerPoint is read-only. Use L for the library or r to reload"))
  (let ((page (workbench-slides--page)))
    (cond (workbench-slides--preview-label (quit-window t))
          ((plist-get page :begin)
           (find-file (plist-get workbench-slides--deck :file))
           (goto-char (plist-get page :begin))
           (when (derived-mode-p 'org-mode) (org-fold-show-context)))
          ((plist-get workbench-slides--deck :original)
           (if (workbench-slides--pdf-p (plist-get workbench-slides--deck :file))
               (user-error "PDF presentations are read-only")
             (find-file (plist-get workbench-slides--deck :file))))
          (t (find-file (plist-get page :image))))))

(defun workbench-slides-toggle-text ()
  "Switch between native text and automatic Canvas display."
  (interactive)
  (workbench-view-check-graphics)
  (when (eq workbench-slides--panel 'guide) (setq workbench-slides--panel nil))
  (setq workbench-slides--text (not workbench-slides--text))
  (workbench-slides--render))

(defun workbench-slides--dismiss-import ()
  "Dismiss a pending or failed import and restore the last verified deck."
  (when (workbench-slides--clear-import)
    (workbench-slides--render)
    t))

(defun workbench-slides-guide ()
  "Toggle the local key reference and current display information."
  (interactive)
  (unless (eq workbench-slides--panel 'blank)
    (setq workbench-slides--panel (unless workbench-slides--panel 'guide))
    (workbench-slides--render)))

(defun workbench-slides--control-hints (office)
  "Return controls in order of priority, omitting source editing for OFFICE."
  (let ((choices (plist-get (workbench-slides--page) :choices))
        (preview workbench-slides--preview-label)
        (split (workbench-slide-library--pair)))
    (list (when (and (not (or workbench-slides--opening workbench-slides--failure
                               workbench-slides--cache (plist-get workbench-slides--deck :original)))
                     (or (and office (equal (plist-get workbench-slides--deck :fallback) "trust"))
                         (workbench-slides--slidev-p))
                     (workbench-view-graphics-p))
            '("g" . "full layout"))
          (when choices (cons (if (cdr choices) (format "1-%d" (length choices)) "1") "choose"))
          (when preview (cons nil preview))
          (cond ((or (plist-get (workbench-slides--page) :notice)
                     (plist-get workbench-slides--deck :layout-error)) '("?" . "why"))
                ((and office (equal (plist-get workbench-slides--deck :fallback) "tools"))
                 '("?" . "graphics setup"))
                (t '("?" . "help")))
          '("j/k" . "move") (if split '("f" . "present") '("f" . "hide bar"))
          (if split '("TAB" . "tree") (unless preview '("L" . "library")))
          '("/" . "jump")
          (when preview '("E" . "export PNGs"))
          (when preview '("e" . "note"))
          (cond ((workbench-view-text-only-p) '("SPC e t" . "theme"))
                (workbench-slides--text '("v" . "auto")) (t '("v" . "text"))))))

(defun workbench-slides--hint (key action)
  "Style KEY separately from ACTION, or show an unkeyed preview label."
  (if key (concat "   " (propertize key 'face 'font-lock-keyword-face) " " action)
    (concat "   " action)))

(defun workbench-slides--header ()
  "Fit controls in the available width, reserving space for return."
  (let* ((pages (workbench-slides--pages))
         (office (plist-get workbench-slides--deck :powerpoint))
         (state (cond (workbench-slides--opening "  Opening")
                      (workbench-slides--failure "  Error")
                      (pages (format "  %d/%d" (1+ workbench-slides--index) (length pages)))))
         (mode (cond ((or workbench-slides--opening workbench-slides--failure) "")
                     ((and workbench-slides--text pages) "  Text")
                     ((plist-get (workbench-slides--page) :raster-failed)
                      (propertize "  ! Page unavailable" 'face 'warning))
                     ((plist-get workbench-slides--deck :original)
                      (concat "  " (plist-get workbench-slides--deck :original) " layout"))
                     ((plist-get workbench-slides--deck :layout-error)
                      (propertize "  ! Export skipped" 'face 'warning))
                     ((and office (plist-get (workbench-slides--page) :notice))
                      (propertize "  ! PPT preview" 'face 'warning))
                     (office (cond ((and (not workbench-slides--image) (not workbench-slides--rendering))
                                    "  PPT text")
                                   (workbench-slides--cache "  PPT")
                                   (t "  PPT preview")))
                     ((plist-get (workbench-slides--page) :notice)
                      (propertize "  Simplified" 'face 'warning))
                     ((workbench-slides--slidev-p) "  Markdown preview")
                     ((and pages (not workbench-slides--image)) "  Text")))
         (width (window-body-width))
         (file (and (or office (workbench-slides--slidev-p))
                    (not (or workbench-slides--opening workbench-slides--failure))
                    (plist-get workbench-slides--deck :file)))
         (label (if file
                    (truncate-string-to-width (workbench-slides--file-label file)
                                              (max 6 (min 40 (/ width 4))) nil nil "…")
                  "Slides"))
         (title (concat "  " (propertize label 'face 'bold) state mode))
         (quit (workbench-slides--hint "q" "return"))
         (room (- width (string-width title) (string-width quit) 2))
         (parts (list title)))
    (dolist (entry (workbench-slides--control-hints office))
      (when (and entry (> room 0))
        (let* ((text (workbench-slides--hint (car entry) (cdr entry)))
               (width (string-width text)))
          (when (<= width room)
            (cl-decf room width)
            (push text parts)))))
    (string-join (nreverse (cons quit parts)))))

(defvar workbench-slides-mode-map (make-sparse-keymap))

(define-derived-mode workbench-slides-mode special-mode "Slides"
  "Read a deck one slide at a time."
  (buffer-disable-undo)
  (add-hook 'kill-buffer-hook #'workbench-slides--release nil t)
  (add-hook 'change-major-mode-hook #'workbench-slides--release nil t)
  (setq-local hl-line-range-function #'workbench-view-empty-range
              cursor-type nil cursor-in-non-selected-windows nil
              evil-normal-state-cursor '(nil) line-spacing nil word-wrap t
              mode-line-format nil header-line-format '(:eval (workbench-slides--header)))
  (when (display-graphic-p)
    (face-remap-add-relative 'default 'workbench-slides-stage))
  (workbench-canvas-watch #'workbench-slides--render
                          (lambda (_) (not (equal workbench-slides--geometry (workbench-slides--fit))))))

(defun workbench-slides-preview (deck label check &optional detach-hook)
  "Preview DECK with source LABEL, revalidating with CHECK before export.
DETACH-HOOK is an optional source hook for closing a detached preview.
Keep the user's presentation and library selection in their own workspace."
  (run-hooks 'workbench-slides--replace-preview-hook)
  (let* ((source (current-buffer))
         (buffer (generate-new-buffer "*Slide preview*"))
         (hooks (delq nil (list 'kill-buffer-hook 'change-major-mode-hook
                                'workbench-slides--replace-preview-hook detach-hook)))
         (close (lambda ()
                  (when (and (buffer-live-p buffer)
                             (eq check (buffer-local-value 'workbench-slides--preview-check buffer)))
                    (kill-buffer buffer))))
         (release (lambda ()
                    (when (buffer-live-p source)
                      (with-current-buffer source
                        (dolist (hook hooks) (remove-hook hook close t))))))
         shown)
    (unwind-protect
        (progn
          (with-current-buffer buffer
            (workbench-slides-mode)
            (add-hook 'kill-buffer-hook release nil t)
            (add-hook 'change-major-mode-hook release nil t)
            (setq workbench-slides--preview-label label workbench-slides--preview-check check)
            (workbench-slides--install deck))
          (dolist (hook hooks) (add-hook hook close nil t))
          (pop-to-buffer-same-window buffer)
          (workbench-slides--render)
          (setq shown t))
      (when (and (not shown) (buffer-live-p buffer)) (kill-buffer buffer)))))

(provide 'workbench-slides-viewer)
;;; slides-viewer.el ends here
