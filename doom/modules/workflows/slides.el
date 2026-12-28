;;; workflows/slides.el --- Present saved decks in a dedicated workspace -*- lexical-binding: t; -*-

(require 'workbench-display
         (expand-file-name "../tools/display" (file-name-directory (macroexp-file-name))))
(require 'cl-lib)
(require 'subr-x)
(declare-function workbench-workspace-name "../system/workspace-registry")
(declare-function image-size "ext:image.c" (spec &optional pixels frame) t)
(require 'workbench-canvas-ui
         (expand-file-name "../tools/canvas-ui" (file-name-directory (macroexp-file-name))))
;; Browsing files and viewing image decks do not require the stage renderer.
(autoload 'workbench-slides--paint
  (expand-file-name "slides-canvas" (file-name-directory load-file-name)))
(autoload 'workbench-slides--export-deck
  (expand-file-name "slides-export" (file-name-directory load-file-name)))
(require 'workbench-slides-source
         (expand-file-name "slides-source" (file-name-directory (macroexp-file-name))))
(require 'workbench-slides-powerpoint
         (expand-file-name "slides-powerpoint" (file-name-directory (macroexp-file-name))))
(require 'workbench-slides-library
         (expand-file-name "slides-library" (file-name-directory (macroexp-file-name))))
(require 'workbench-workspace-navigation
         (expand-file-name "../tools/workspace-navigation" (file-name-directory (macroexp-file-name))))
(declare-function workbench-slides--paint "slides-canvas")
(declare-function org-fold-show-context "org-fold")

(defconst workbench-slides--example
  (expand-file-name "../../examples/after-hours.org" (file-name-directory load-file-name)))
(defconst workbench-slides--example-markdown
  (expand-file-name "../../examples/pipeline.md" (file-name-directory load-file-name)))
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
(defvar-local workbench-slides-buffer-preview-function nil
  "Command for previewing a verified fileless source in this buffer.")
(put 'workbench-slides-buffer-preview-function 'risky-local-variable t)
(defvar-local workbench-slides--preview-label nil)
(defvar-local workbench-slides--preview-check nil)
(defvar-local workbench-slides--replace-preview-hook nil
  "Close a prior transient presentation owned by this source buffer.")

(defun workbench-slides--pages ()
  (plist-get workbench-slides--deck :slides))

(defun workbench-slides--page ()
  (when-let* ((pages (workbench-slides--pages)))
    (aref pages workbench-slides--index)))

(defun workbench-slides--ready ()
  (when (or workbench-slides--opening workbench-slides--failure (not workbench-slides--deck))
    (user-error "Wait for the presentation or press q to return")))

(defun workbench-slides--fit ()
  "Return common logical width, height and safe backing density, or nil."
  (when-let* ((workbench-slides--deck)
              ((not (or workbench-slides--text workbench-slides--panel
                        workbench-slides--opening workbench-slides--failure)))
              (windows (get-buffer-window-list (current-buffer) nil 'visible))
              (supported (if (plist-get (aref (workbench-slides--pages) workbench-slides--index)
                                        :image)
                             #'workbench-view-graphics-p
                           #'workbench-canvas-available-p))
              ((cl-every (lambda (w) (funcall supported (window-frame w))) windows)))
    (list (cl-loop for w in windows minimize (- (window-body-width w t) 8))
          (cl-loop for w in windows minimize (- (window-body-height w t) 4))
          (workbench-canvas-common-scale windows))))

(defun workbench-slides--canvas (width height &optional density)
  "Fit WIDTH and HEIGHT, with a 4K budget for the backing pixels at DENSITY."
  (let ((unit (min 240 (/ width 16) (/ height 9))))
    (when (>= unit 40)
      (let* ((w (* 16 unit)) (h (* 9 unit))
             (image (if (and (= (or density 1) 2) (<= unit 120))
                        (workbench-canvas-image workbench-slides--image w h 2 t)
                      (workbench-canvas-image workbench-slides--image w h))))
        (when (workbench-slides--paint (workbench-canvas-image-surface image)
                                       workbench-slides--deck workbench-slides--index)
          image)))))

(defun workbench-slides--show (file text)
  "Centre the image from FILE or a painted slide over its alternate TEXT."
  (when workbench-slides--geometry
    (condition-case err
        (pcase-let* ((`(,w ,h . ,rest) workbench-slides--geometry)
                     (image (if file (create-image file
                                                   (if (equal "png" (downcase (file-name-extension file)))
                                                       'png 'jpeg)
                                                   nil :scale 1 :max-width w :max-height h
                                                   :transform-smoothing t)
                              (workbench-slides--canvas w h (car rest)))))
          (when image
            (let* ((size (image-size image t))
                   (x (/ (- w (car size)) 2)) (y (/ (- h (cdr size)) 2)))
              (when (and (>= x 0) (>= y 0))
                (atomic-change-group
                  (when (> y (frame-char-height))
                    (insert (propertize " " 'display `(space :height (,y))) "\n"))
                  (when (> x 0) (insert (propertize " " 'display `(space :width (,x)))))
                  (if file (insert (propertize text 'display image 'rear-nonsticky t))
                    (workbench-canvas-insert image text 'pointer 'arrow)))
                image))))
      (error (when (and workbench-slides--controls (not (plist-get workbench-slides--deck :powerpoint)))
               (message "Slides using text (%s)" (error-message-string err)))
             nil))))

(defun workbench-slides--help ()
  "Describe viewer actions without showing a file path or speaker notes."
  (let ((text-only (workbench-view-text-only-p))
        (spec (cdr workbench-slides--image))
        (office (plist-get workbench-slides--deck :powerpoint)))
    (concat
     (propertize "  Slides" 'face 'workbench-slides-title)
     (cond ((eq (plist-get spec :type) 'canvas)
            (format "     Canvas   %d × %d pixels" (plist-get spec :data-width)
                    (plist-get spec :data-height)))
           (text-only "     Matrix / Terminal")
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
               (if office "            PowerPoint previews are read-only.\n\n"
                 "            e             Edit source       E            Export PNGs\n\n")))
     "  Return    ? / q         Close this guide. Press q on a slide to leave."
     (when-let* ((reason (or (plist-get workbench-slides--deck :fallback)
                             (and (plist-get (workbench-slides--page) :raster-failed) "render"))))
       (concat "\n\n  PowerPoint text    " (workbench-slides--explain reason))))))

(defvar workbench-action-local-entries)

(defun workbench-slides--release ()
  (workbench-slides--replace-cache (workbench-slides--pages)))

(defun workbench-slides--raster-ready (index)
  "Repaint a completed preview only while INDEX is still selected."
  (when (= index workbench-slides--index)
    (workbench-slides--render)))

(defun workbench-slides--raster (index)
  (workbench-slides--request-raster
   (workbench-slides--pages) index #'workbench-slides--raster-ready))

(defun workbench-slides--waiting-p (page)
  "Ensure a graphical PowerPoint page is ready without blocking Emacs."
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

(defun workbench-slides--render ()
  "Redraw the selected slide entirely from the in-memory deck."
  (unless (derived-mode-p 'workbench-slides-mode)
    (user-error "Open Slides with SPC f v first"))
  (let* ((inhibit-read-only t)
         (page (workbench-slides--page))
         (text (concat (propertize (or (plist-get page :title) "") 'face 'workbench-slides-title)
                       "\n\n" (plist-get page :body))))
    (when (workbench-view-text-only-p)
      (setq workbench-slides--image nil))
    (setq-local workbench-action-local-entries
                (unless workbench-slides--panel
                  (workbench-view-numbered-actions "Follow slide choice" 'workbench-slides-choose
                                                  (min 4 (length (plist-get page :choices))))))
    (erase-buffer)
    (setq header-line-format (and workbench-slides--controls (not workbench-slides--panel)
                                  '(:eval (workbench-slides--header)))
          truncate-lines nil
          workbench-slides--geometry (workbench-slides--fit))
    (cond
     ((eq workbench-slides--panel 'blank))
     ((eq workbench-slides--panel 'guide) (insert (workbench-slides--help)))
     (workbench-slides--opening
      (insert "\n  Opening PowerPoint…    q cancel"))
     (workbench-slides--failure
      (insert "\n  " (propertize "PowerPoint unavailable" 'face 'warning)
              "\n\n  " (cdr workbench-slides--failure) "\n\n  r retry    L library    q return"))
     ((null page) (insert "\n  L library    o open    d examples"))
     ((workbench-slides--waiting-p page)
      (setq workbench-slides--image nil)
      (insert (format "\n  Rendering slide %d…    v text" (1+ workbench-slides--index))))
     (t
      (setq workbench-slides--image (workbench-slides--show (plist-get (workbench-slides--page) :image) text)
            truncate-lines (and workbench-slides--image t))
      (unless workbench-slides--image (insert text))))
    (goto-char (point-min))
    (dolist (window (get-buffer-window-list nil nil 'visible))
      (set-window-start window (point-min))
      (set-window-hscroll window 0))
    (set-buffer-modified-p nil)
    (workbench-slide-library--sync)))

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

(defun workbench-slides--install (deck &optional pos reload cache)
  "Adopt a verified DECK at source POS. Preserve location for RELOAD."
  (let ((pages (plist-get deck :slides))
        (title (plist-get (workbench-slides--page) :title))
        (index workbench-slides--index))
    (workbench-slides--replace-cache (workbench-slides--pages) cache)
    ;; An asynchronous load must never undo an intentional blackout.
    (unless reload (setq workbench-slides--text nil))
    (when (eq workbench-slides--panel 'guide) (setq workbench-slides--panel nil))
    (setq workbench-slides--deck deck
          workbench-slides--image nil
          workbench-slides--index
          (cond
           (reload
            (or (and (< index (length pages))
                     (equal title (plist-get (aref pages index) :title)) index)
                (cl-position title pages :key (lambda (s) (plist-get s :title)) :test #'equal)
                (min index (1- (length pages)))))
           (pos (or (cl-position-if (lambda (s) (<= (or (plist-get s :start)
                                                         (plist-get s :begin)) pos))
                                   pages :from-end t) 0))
           (t 0)))))

(defun workbench-slides--resume-p (file)
  "Reuse only the last verified deck for the same unchanged FILE."
  (and (not (or workbench-slides--opening workbench-slides--failure))
       (equal file (plist-get workbench-slides--deck :file))
       (workbench-slides--same-revision-p file (plist-get workbench-slides--deck :stamp))
       (or (not workbench-slides--cache)
           (file-exists-p (expand-file-name "deck.pdf" workbench-slides--cache)))))

(defun workbench-slides--import (file &optional reload offer)
  "Present a verified PowerPoint result without replacing a deck on failure."
  (when (eq workbench-slides--panel 'guide) (setq workbench-slides--panel nil))
  (workbench-slides--open-powerpoint
   file offer
   (lambda (&optional deck cache)
     (when deck (workbench-slides--install deck nil reload cache))
     (workbench-slides--render))))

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
     ((or workbench-slides--failure (plist-get workbench-slides--deck :powerpoint))
      (workbench-slides--import file (equal file (plist-get workbench-slides--deck :file)) offer))
     (t
      (let ((deck (workbench-slides--read-saved file)))
        (cl-loop for page across (plist-get deck :slides)
                 do (workbench-slides--flush-file (plist-get page :image)))
        (workbench-slides--install deck nil t)
        (workbench-slides--render))))))

(defun workbench-slides-source ()
  "Visit the current slide’s source heading or image."
  (interactive)
  (workbench-slides--ready)
  (when (plist-get workbench-slides--deck :powerpoint)
    (user-error "PowerPoint is read-only. Use L for the library or r to reload"))
  (let ((page (workbench-slides--page)))
    (cond (workbench-slides--preview-label (quit-window t))
          ((not (plist-get page :begin)) (find-file (plist-get page :image)))
          (t (find-file (plist-get workbench-slides--deck :file))
             (goto-char (plist-get page :begin))
             (when (derived-mode-p 'org-mode) (org-fold-show-context))))))

(defun workbench-slides-toggle-text ()
  "Switch between native text and automatic Canvas display."
  (interactive)
  (workbench-view-check-graphics)
  (when (eq workbench-slides--panel 'guide) (setq workbench-slides--panel nil))
  (setq workbench-slides--text (not workbench-slides--text))
  (workbench-slides--render))

(defun workbench-slides-open-file (file)
  "Open a PowerPoint, Org or Slidev FILE or a directory of exported slides."
  (interactive "fPowerPoint, Org, Slidev or image folder: ")
  (workbench/open-slides file))

(defun workbench-slides--enter ()
  "Enter Slides while remembering the original workspace per frame."
  (when (workbench-workspace-enter (workbench-workspace-name 'slides))
    (set-frame-parameter nil 'workbench-slides-from-library nil)))

(defun workbench-slides--leave ()
  (set-frame-parameter nil 'workbench-slides-from-library nil)
  (workbench-workspace-return (workbench-workspace-name 'slides)))

(defun workbench-slides--dismiss-import ()
  "Dismiss a pending or failed import and restore the last verified deck."
  (when (workbench-slides--clear-import)
    (workbench-slides--render)
    t))

(defun workbench-slides-quit ()
  "Dismiss the guide or blank screen, then return to the previous workspace."
  (interactive)
  (cond (workbench-slides--panel
         (setq workbench-slides--panel nil)
         (workbench-slides--render))
        (workbench-slides--preview-label (quit-window t))
        ((frame-parameter nil 'workbench-slides-from-library) (workbench/open-slide-library))
        ((and (workbench-slides--dismiss-import) workbench-slides--deck))
        (t (workbench-slides--leave))))

(defun workbench-slides-guide ()
  "Toggle the local key reference and current display information."
  (interactive)
  (unless (eq workbench-slides--panel 'blank)
    (setq workbench-slides--panel (unless workbench-slides--panel 'guide))
    (workbench-slides--render)))

(defun workbench-slides-blank ()
  "Blank all copies of the viewer. Turn pages privately and press b to resume."
  (interactive)
  (workbench-slide-library--hide-tree)
  (setq workbench-slides--panel (unless (eq workbench-slides--panel 'blank) 'blank))
  (message nil)
  (workbench-slides--render))

(defun workbench-slides-demo ()
  "Choose a bundled example to present and inspect."
  (interactive)
  (let* ((choices `(("After hours   /   Org" . ,workbench-slides--example)
                    ("The 7am feed  /   Slidev" . ,workbench-slides--example-markdown)))
         (choice (completing-read "Example deck: " choices nil t)))
    (when-let* ((file (cdr (assoc choice choices)))) (workbench/open-slides file))))

(defun workbench-slides-export (directory &optional ultra)
  "Paint the saved Canvas deck into a new local DIRECTORY as numbered PNGs.
Use a prefix argument ULTRA for 4K instead of full HD. Export the public
slides already loaded in the viewer, never source buffers or speaker notes."
  (interactive
   (let ((ultra (or current-prefix-arg
                    (equal "4K   3840 × 2160"
                           (completing-read "Export size: " '("HD   1920 × 1080" "4K   3840 × 2160")
                                            nil t nil nil "HD   1920 × 1080")))))
     (list (read-file-name "New local PNG folder: " nil nil nil
                           (if ultra "slides-4k" "slides-hd"))
           ultra)))
  (workbench-slides--ready)
  (let ((viewer (current-buffer))
        (deck workbench-slides--deck)
        (check workbench-slides--preview-check))
    (when (plist-get deck :powerpoint)
      (user-error "Use PowerPoint to export the original presentation"))
    (when (and check (not (yes-or-no-p (format "Write public slides from %s as local PNGs? "
                                               workbench-slides--preview-label))))
      (user-error "Export cancelled"))
    (workbench-slides--export-deck
     deck directory ultra
     (lambda ()
       ;; Encoding yields to Emacs. A closed preview loses its buffer-local guard.
       (unless (and (buffer-live-p viewer)
                    (eq deck (buffer-local-value 'workbench-slides--deck viewer))
                    (eq check (buffer-local-value 'workbench-slides--preview-check viewer)))
         (user-error "The presentation changed or closed during export"))
       (when check (with-current-buffer viewer (funcall check)))))))

(defun workbench-slides--control-hints (office)
  "Return controls in order of priority, omitting source editing for OFFICE."
  (let ((choices (plist-get (workbench-slides--page) :choices))
        (preview workbench-slides--preview-label)
        (split (workbench-slide-library--pair)))
    (list (when choices (cons (if (cdr choices) (format "1-%d" (length choices)) "1") "choose"))
          (when preview (cons nil preview))
          '("?" . "help") '("j/k" . "move") (when split '("TAB" . "tree")) '("/" . "jump")
          (if preview '("E" . "export PNGs") '("L" . "library"))
          (if split '("f" . "present") '("f" . "hide bar")) '("b" . "blank")
          (unless preview '("o" . "open")) (unless preview '("d" . "examples"))
          (unless office (if preview '("e" . "note") '("e" . "source")))
          (unless preview '("r" . "reload"))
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
                     (office (if (or workbench-slides--text
                                     (and (not workbench-slides--rendering)
                                          (not (eq 'png (plist-get (cdr workbench-slides--image) :type)))))
                                 "  PPT text" "  PPT"))
                     ((and pages (not workbench-slides--image)) "  Text")))
         (title (concat (propertize "  Slides" 'face 'bold) state mode))
         (quit (workbench-slides--hint "q" "return"))
         (room (- (window-body-width) (string-width title) (string-width quit) 2))
         (parts (list title)))
    (dolist (entry (workbench-slides--control-hints office))
      (when (and entry (> room 0))
        (let* ((text (workbench-slides--hint (car entry) (cdr entry)))
               (width (string-width text)))
          (when (<= width room)
            (cl-decf room width)
            (push text parts)))))
    (string-join (nreverse (cons quit parts)))))

(defun workbench-slides-present ()
  "Present without the library or controls.  Once alone, toggle controls."
  (interactive)
  (if (workbench-slide-library--pair)
      (progn (workbench-slide-library--hide-tree)
             (setq workbench-slides--controls nil))
    (setq workbench-slides--controls (not workbench-slides--controls)))
  (when (eq workbench-slides--panel 'guide) (setq workbench-slides--panel nil))
  (message nil)
  (workbench-slides--render))

(defvar workbench-slides-mode-map (make-sparse-keymap))
;; A running viewer keeps its keymap when the module is reloaded.
(workbench-view-bind-keys
 workbench-slides-mode-map
 '((("n" "j" "l" "<right>" "<next>" "RET") workbench-slides-next)
   (("p" "k" "h" "<left>" "<prior>") workbench-slides-previous)
   ("<home>" workbench-slides-first) ("<end>" workbench-slides-last)
   (("1" "2" "3" "4") workbench-slides-choose)
   ("/" workbench-slides-jump) (("r" "g") workbench-slides-reload)
   ("e" workbench-slides-source) ("f" workbench-slides-present)
   ("?" workbench-slides-guide) ("b" workbench-slides-blank) ("d" workbench-slides-demo)
   ("E" workbench-slides-export) ("T" workbench-slide-library-toggle-thumbnails)
   (("TAB" "<tab>") workbench-slide-library-focus) ("L" workbench/open-slide-library)
   (("v" "C-c v") workbench-slides-toggle-text) ("o" workbench-slides-open-file)
   ("q" workbench-slides-quit))
 'workbench-slides-mode)

(define-derived-mode workbench-slides-mode special-mode "Slides"
  "Read a deck one slide at a time."
  (buffer-disable-undo)
  (add-hook 'kill-buffer-hook #'workbench-slides--release nil t)
  (add-hook 'change-major-mode-hook #'workbench-slides--release nil t)
  (setq-local cursor-type nil cursor-in-non-selected-windows nil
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

(defun workbench/open-slides (&optional file)
  "View a PowerPoint FILE, saved Org, Markdown, KNOT revision or the last deck.
The first visit outside a deck shows the example. Use a prefix to choose a file."
  (interactive
   (list (cond (current-prefix-arg (read-file-name "PowerPoint, Org, Slidev or image folder: " nil nil t))
               ((and (derived-mode-p 'dired-mode) (fboundp 'dired-get-filename)
                     (when-let* ((name (dired-get-filename nil t)))
                       (and (workbench-slides--powerpoint-p name) name))))
               ((and buffer-file-name (or (derived-mode-p 'org-mode)
                                          (workbench-slides--powerpoint-p buffer-file-name)
                                          (workbench-slides--markdown-p buffer-file-name)))
                (when (buffer-modified-p) (user-error "Save the deck before presenting"))
                buffer-file-name))))
  (if (and (not file) workbench-slides-buffer-preview-function)
      (funcall workbench-slides-buffer-preview-function)
    (workbench-slides--open-file-or-resume file)))

(defun workbench-slides--open-file-or-resume (file)
  (let* ((library (derived-mode-p 'workbench-slide-library-mode))
         (buffer (workbench-view-buffer workbench-slides--name 'workbench-slides-mode))
         (source (or (and file (expand-file-name file))
                     (unless (or (buffer-local-value 'workbench-slides--deck buffer)
                                 (buffer-local-value 'workbench-slides--opening buffer))
                       workbench-slides--example)))
         (office (and source (workbench-slides--powerpoint-p source)
                      (or (file-remote-p source) (not (file-directory-p source)))))
         (deck (when (and source (not office)) (workbench-slides--read-saved source)))
         (pos (and file (equal buffer-file-name file) (point))))
    (when (and office (or (file-remote-p source) (file-symlink-p source)
                          (not (file-regular-p source)) (not (file-readable-p source))))
      (user-error "Choose an available local PowerPoint file"))
    (workbench-slides--enter)
    (when library (set-frame-parameter nil 'workbench-slides-from-library t))
    (when-let* ((pair (workbench-slide-library--pair)))
      (select-window (cdr pair)))
    (switch-to-buffer buffer)
    (message nil)
    (unless (derived-mode-p 'workbench-slides-mode) (workbench-slides-mode))
    (if (and office (not (and library (workbench-slides--resume-p source))))
        (workbench-slides--import source)
      (when deck (workbench-slides--install deck pos))
      (workbench-slides--render))))

(defvar workbench-slide-library--name)

(defun workbench-slides-close ()
  "Release the viewer, thumbnails and catalogue, preserving source documents."
  (workbench-view-release workbench-slides--name 'workbench-slides-mode)
  (workbench-view-release workbench-slide-library--name 'workbench-slide-library-mode)
  (dolist (frame (frame-list))
    (set-frame-parameter frame 'workbench-slides-from-library nil)))

(provide 'workbench-slides)
;;; slides.el ends here
