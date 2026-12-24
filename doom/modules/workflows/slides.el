;;; workflows/slides.el --- Present saved decks in a dedicated workspace -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'subr-x)
(unless (featurep 'workbench-canvas-ui) (load! "../tools/canvas-ui"))
(load! "slides-canvas")
(load! "slides-markdown")
(load! "slides-source")
(declare-function workbench-slides--read "slides-source")
(declare-function workbench-slides--markdown-p "slides-source")
(declare-function workbench-canvas-write-png "../tools/canvas-png")
(defconst workbench-slides--encoder
  (expand-file-name "../tools/canvas-png" (file-name-directory load-file-name)))

(declare-function org-fold-show-context "org-fold")
(declare-function workbench-view-buffer "../tools/display")
(declare-function workbench-canvas-insert "../tools/canvas-ui")
(declare-function workbench/open-home "session")

(defconst workbench-slides--example
  (expand-file-name "../../examples/after-hours.org" (file-name-directory load-file-name)))
(defconst workbench-slides--example-markdown
  (expand-file-name "../../examples/pipeline.md" (file-name-directory load-file-name)))
(defvar workbench-slides--name "*Workbench Slides*")
(defvar-local workbench-slides--deck nil)
(defvar-local workbench-slides--index 0)
(defvar-local workbench-slides--image nil)
(defvar-local workbench-slides--geometry nil)
(defvar-local workbench-slides--text nil)
(defvar-local workbench-slides--controls t)
(defvar-local workbench-slides--panel nil)

(defun workbench-slides--pages ()
  (plist-get workbench-slides--deck :slides))

(defun workbench-slides--fit ()
  "Return common logical width, height and safe backing density, or nil."
  (when-let* ((workbench-slides--deck)
              ((not (or workbench-slides--text workbench-slides--panel)))
              (windows (get-buffer-window-list (current-buffer) nil 'visible))
              (supported (if (plist-get (aref (workbench-slides--pages) workbench-slides--index)
                                        :image)
                             #'display-graphic-p
                           #'workbench-canvas-available-p))
              ((cl-every (lambda (w) (funcall supported (window-frame w))) windows)))
    (list (cl-loop for w in windows minimize (- (window-body-width w t) 8))
          (cl-loop for w in windows minimize (- (window-body-height w t) 4))
          (cl-loop for w in windows minimize (workbench-canvas-pixel-scale (window-frame w))))))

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
      (error (when workbench-slides--controls
               (message "Slides using text (%s)" (error-message-string err)))
             nil))))

(defun workbench-slides--help ()
  "Describe viewer actions without showing a file path or speaker notes."
  (let ((spec (cdr workbench-slides--image)))
    (concat
     (propertize "  Slides" 'face '(:weight bold :height 1.5))
     (cond ((eq (plist-get spec :type) 'canvas)
            (format "     Canvas   %d × %d pixels" (plist-get spec :data-width)
                    (plist-get spec :data-height)))
           (spec "     Image") (workbench-slides--text "     Text")
           (t "     Text fallback"))
     "\n\n"
     "  Move      j / l / RET   Next        k / h   Previous\n"
     "            ← / →         Change slide     Home / End   First / last\n"
     "            /             Jump by title    1–4          Follow choice\n\n"
     "  Present   f             Controls          F11          Full screen\n"
     "            b             Blank / resume    v            Text / auto\n\n"
     "  Prepare   o             Open deck         d            Example decks\n"
     "            e             Edit source       g            Reload saved deck\n"
     "            SPC w v       Preview source    E            Export PNGs\n\n"
     "  Return    ? / q         Close this guide. Press q on a slide to leave.")))

(defun workbench-slides--render ()
  "Redraw the selected slide entirely from the in-memory deck."
  (let* ((inhibit-read-only t)
         (page (aref (workbench-slides--pages) workbench-slides--index))
         (text (concat (propertize (plist-get page :title) 'face '(:height 1.5 :weight bold))
                       "\n\n" (plist-get page :body))))
    (erase-buffer)
    (setq header-line-format (and workbench-slides--controls (not workbench-slides--panel)
                                  '(:eval (workbench-slides--header)))
          truncate-lines nil
          workbench-slides--geometry (workbench-slides--fit))
    (pcase workbench-slides--panel
      ('blank nil)
      ('guide (insert (workbench-slides--help)))
      (_
       (setq workbench-slides--image (workbench-slides--show (plist-get page :image) text)
             truncate-lines (and workbench-slides--image t))
       (unless workbench-slides--image (insert text))))
    (goto-char (point-min))
    (dolist (window (get-buffer-window-list nil nil 'visible))
      (set-window-start window (point-min))
      (set-window-hscroll window 0))
    (set-buffer-modified-p nil)))

(defun workbench-slides--go (index)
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
  (let ((choices (cl-loop for slide across (workbench-slides--pages) for i from 0
                          collect (cons (format "%02d  %s" (1+ i) (plist-get slide :title)) i))))
    (when-let* ((choice (assoc (completing-read "Slide: " choices nil t) choices)))
      (workbench-slides--go (cdr choice)))))

(defun workbench-slides-choose (number)
  "Follow choice NUMBER to a unique visible slide in this deck."
  (interactive (list (if (memq last-command-event '(?1 ?2 ?3 ?4))
                         (- last-command-event ?0)
                       (read-number "Choice: "))))
  (let* ((pages (workbench-slides--pages))
         (choices (plist-get (aref pages workbench-slides--index) :choices))
         (title (and (integerp number) (<= 1 number (length choices))
                     (car (nth (1- number) choices))))
         (matches (cl-loop for page across pages for i from 0
                           when (equal (plist-get page :title) title) collect i)))
    (unless title (user-error "No such choice on this slide"))
    (unless (length= matches 1) (user-error "Expected one slide named %s" title))
    (workbench-slides--go (car matches))))

(defun workbench-slides-reload ()
  "Reload the saved deck, keeping the current slide when possible."
  (interactive)
  (let ((title (plist-get (aref (workbench-slides--pages) workbench-slides--index) :title))
        (index workbench-slides--index))
    (setq workbench-slides--deck (workbench-slides--read (plist-get workbench-slides--deck :file)))
    ;; The exporter can replace every PNG, including pages already visited
    ;; at different sizes. Invalidate only files belonging to this deck.
    (cl-loop for page across (workbench-slides--pages)
             for file = (plist-get page :image) when file do (clear-image-cache file))
    (let ((pages (workbench-slides--pages)))
      (workbench-slides--go
       (or (and (< index (length pages)) (equal title (plist-get (aref pages index) :title)) index)
           (cl-position title pages :key (lambda (s) (plist-get s :title)) :test #'equal)
           index)))))

(defun workbench-slides-source ()
  "Visit the current slide’s source heading or image."
  (interactive)
  (let ((page (aref (workbench-slides--pages) workbench-slides--index)))
    (if (not (plist-get page :begin))
        (find-file (plist-get page :image))
      (find-file (plist-get workbench-slides--deck :file))
      (goto-char (plist-get page :begin))
      (when (derived-mode-p 'org-mode) (org-fold-show-context)))))

(defun workbench-slides-toggle-text ()
  "Switch between native text and automatic Canvas display."
  (interactive)
  (when (eq workbench-slides--panel 'guide) (setq workbench-slides--panel nil))
  (setq workbench-slides--text (not workbench-slides--text))
  (workbench-slides--render))

(defun workbench-slides-open-file (file)
  "Open an Org or Slidev FILE or a directory of exported slides."
  (interactive "fOrg, Slidev Markdown or image folder: ")
  (workbench/open-slides file))

(defun workbench-slides-quit ()
  "Dismiss the guide or blank screen, then return to the previous workspace."
  (interactive)
  (if workbench-slides--panel
      (progn (setq workbench-slides--panel nil) (workbench-slides--render))
    (let ((previous (frame-parameter nil 'workbench-slides-return)))
      (if (and previous (+workspace-exists-p previous))
          (+workspace-switch previous)
        (workbench/open-home)))))

(defun workbench-slides-guide ()
  "Toggle the local key reference and current display information."
  (interactive)
  (unless (eq workbench-slides--panel 'blank)
    (setq workbench-slides--panel (unless workbench-slides--panel 'guide))
    (workbench-slides--render)))

(defun workbench-slides-blank ()
  "Blank all copies of the viewer. Turn pages privately and press b to resume."
  (interactive)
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
  (unless workbench-slides--deck (user-error "Open a deck in Slides first"))
  (let* ((target (directory-file-name (expand-file-name directory)))
         (parent (file-name-directory target))
         (deck workbench-slides--deck)
         (pages (plist-get deck :slides))
         (width (if ultra 3840 1920)) (height (if ultra 2160 1080)))
    (when (or (file-remote-p target) (file-exists-p target) (file-symlink-p target)
              (not (file-directory-p parent)))
      (user-error "Choose a new local folder inside an existing directory"))
    (when (seq-some (lambda (s) (plist-get s :image)) pages)
      (user-error "PNG export is for native Canvas decks. Keep the original image files"))
    (unless (featurep 'workbench-canvas-png) (load workbench-slides--encoder nil t))
    ;; Keep the viewer's surface intact, reuse one export surface, and
    ;; publish the directory only when every page has rendered successfully.
    (let ((surface (workbench-canvas-make-surface width height))
          (stage (make-temp-file (expand-file-name ".slides-" parent) t)))
      (unwind-protect
          (progn
            (dotimes (i (length pages))
              (message "Rendering slide %d of %d" (1+ i) (length pages))
              (unless (workbench-slides--paint surface deck i)
                (user-error "Slide %d needs text fallback. Simplify it before exporting" (1+ i)))
              (workbench-canvas-write-png surface (expand-file-name (format "%03d.png" (1+ i)) stage)))
            (rename-file stage target)
            (setq stage nil)
            (message "Exported %d slides at %d × %d" (length pages) width height)
            target)
        (when stage (delete-directory stage t))))))

(defun workbench-slides--hint (key action)
  "Style the shortcut separately from the action in the control strip."
  (concat "   " (propertize key 'face 'font-lock-keyword-face) " " action))

(defun workbench-slides--header ()
  "Prioritize navigation and reserve space for the return key on narrow screens."
  (let* ((pages (workbench-slides--pages))
         (choices (and pages (plist-get (aref pages workbench-slides--index) :choices)))
         (header (concat (propertize "  Slides" 'face 'bold)
                         (if pages (format "  %d/%d" (1+ workbench-slides--index) (length pages)) "")
                         (if (and pages (not workbench-slides--image)) "  Text" "")))
         (quit (workbench-slides--hint "q" "return"))
         (room (- (window-body-width) (string-width quit) 2)))
    (dolist (hint (list (if choices
                            (workbench-slides--hint
                             (if (cdr choices) (format "1-%d" (length choices)) "1") "choose")
                          "")
                        (workbench-slides--hint "?" "help")
                        (workbench-slides--hint "j/k" "move")
                        (workbench-slides--hint "/" "jump")
                        (workbench-slides--hint "f" "hide bar")
                        (workbench-slides--hint "b" "blank")
                        (workbench-slides--hint "o" "open")
                        (workbench-slides--hint "d" "examples")
                        (workbench-slides--hint "e" "source")
                        (workbench-slides--hint "g" "reload")
                        (workbench-slides--hint "v" (if workbench-slides--text "auto" "text"))))
      (when (<= (+ (string-width header) (string-width hint)) room)
        (setq header (concat header hint))))
    (concat header quit)))

(defun workbench-slides-present ()
  "Show or hide the control strip in this viewer."
  (interactive)
  (setq workbench-slides--controls (not workbench-slides--controls))
  (when (eq workbench-slides--panel 'guide) (setq workbench-slides--panel nil))
  (message nil)
  (workbench-slides--render))

(defconst workbench-slides--keys
  '((workbench-slides-next "n" "j" "l" "<right>" "<next>" "RET")
    (workbench-slides-previous "p" "k" "h" "<left>" "<prior>")
    (workbench-slides-first "<home>") (workbench-slides-last "<end>")
    (workbench-slides-choose "1" "2" "3" "4")
    (workbench-slides-jump "/") (workbench-slides-reload "g")
    (workbench-slides-source "e") (workbench-slides-present "f")
    (workbench-slides-guide "?") (workbench-slides-blank "b") (workbench-slides-demo "d")
    (workbench-slides-export "E")
    (workbench-slides-toggle-text "v") (workbench-slides-open-file "o")
    (workbench-slides-quit "q")))

(defvar workbench-slides-mode-map (make-sparse-keymap))

;; A running viewer keeps its keymap when the module is reloaded.
(dolist (entry workbench-slides--keys)
  (dolist (key (cdr entry))
    (define-key workbench-slides-mode-map (kbd key) (car entry))))

(define-derived-mode workbench-slides-mode special-mode "Slides"
  "Read a deck one slide at a time."
  (buffer-disable-undo)
  (setq-local cursor-type nil cursor-in-non-selected-windows nil
              evil-normal-state-cursor '(nil) line-spacing nil word-wrap t
              mode-line-format nil header-line-format '(:eval (workbench-slides--header)))
  (when (display-graphic-p)
    (face-remap-add-relative 'default :background "#0b1729" :foreground "#fff6e6"))
  (workbench-canvas-watch #'workbench-slides--render
                          (lambda (_) (not (equal workbench-slides--geometry (workbench-slides--fit))))))

(after! evil
  (evil-set-initial-state 'workbench-slides-mode 'normal)
  (dolist (entry workbench-slides--keys)
    (dolist (key (cdr entry))
      (evil-define-key 'normal workbench-slides-mode-map (kbd key) (car entry)))))

(defun workbench/open-slides (&optional file)
  "View FILE, a saved Org or Markdown buffer, or the last deck in Slides.
The first visit outside a deck shows the example. Use a prefix to choose a file."
  (interactive
   (list (cond (current-prefix-arg (read-file-name "Org, Slidev Markdown or image folder: " nil nil t))
               ((and buffer-file-name (or (derived-mode-p 'org-mode)
                                          (workbench-slides--markdown-p buffer-file-name)))
                (when (buffer-modified-p) (user-error "Save the deck before presenting"))
                buffer-file-name))))
  (let* ((previous (+workspace-current-name))
         (buffer (workbench-view-buffer workbench-slides--name 'workbench-slides-mode))
         (source (or file (unless (buffer-local-value 'workbench-slides--deck buffer)
                            workbench-slides--example)))
         (deck (when source (workbench-slides--read (expand-file-name source))))
         (pos (and file (equal buffer-file-name file) (point))))
    (unless (equal previous "slides")
      (+workspace-switch "slides" t)
      (set-frame-parameter nil 'workbench-slides-return previous))
    (switch-to-buffer buffer)
    (message nil)
    (unless (derived-mode-p 'workbench-slides-mode) (workbench-slides-mode))
    (when deck
      (setq workbench-slides--deck deck workbench-slides--text nil workbench-slides--panel nil
            workbench-slides--index
            (or (and pos (cl-position-if (lambda (s) (<= (or (plist-get s :start)
                                                            (plist-get s :begin)) pos))
                                         (workbench-slides--pages) :from-end t))
                0)))
    (workbench-slides--render)))

(provide 'workbench-slides)
;;; slides.el ends here
