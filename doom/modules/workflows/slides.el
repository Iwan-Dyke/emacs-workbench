;;; workflows/slides.el --- Present saved decks in a dedicated workspace -*- lexical-binding: t; -*-

(require 'workbench-display
         (expand-file-name "../tools/display" (file-name-directory (macroexp-file-name))))
(require 'cl-lib)
(require 'subr-x)
(declare-function workbench-workspace-name "../system/workspace-registry")
(autoload 'workbench-slides--export-deck
  (expand-file-name "slides-export" (file-name-directory load-file-name)))
(require 'workbench-slides-viewer
         (expand-file-name "slides-viewer" (file-name-directory (macroexp-file-name))))
(require 'workbench-slides-library
         (expand-file-name "slides-library" (file-name-directory (macroexp-file-name))))
(require 'workbench-workspace-navigation
         (expand-file-name "../tools/workspace-navigation" (file-name-directory (macroexp-file-name))))

(defconst workbench-slides--example
  (expand-file-name "../../examples/after-hours.org" (file-name-directory load-file-name)))
(defconst workbench-slides--example-markdown
  (expand-file-name "../../examples/pipeline.md" (file-name-directory load-file-name)))

(defvar-local workbench-slides-buffer-preview-function nil
  "Command for previewing a verified fileless source in this buffer.")
(put 'workbench-slides-buffer-preview-function 'risky-local-variable t)

(defun workbench-slides-open-file (file)
  "Open a PowerPoint, Org or Slidev FILE or a directory of exported slides."
  (interactive "fPowerPoint, Org, Slidev, PDF or image folder: ")
  (workbench/open-slides file))

(defun workbench-slides--enter ()
  "Enter Slides while remembering the original workspace per frame."
  (when (workbench-workspace-enter (workbench-workspace-name 'slides))
    (set-frame-parameter nil 'workbench-slides-from-library nil)))

(defun workbench-slides--leave ()
  (set-frame-parameter nil 'workbench-slides-from-library nil)
  (workbench-workspace-return (workbench-workspace-name 'slides)))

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
    (when (plist-get deck :original)
      (user-error "This is already a rendered deck. Export from its original application"))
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

(defun workbench/open-slide-library ()
  "Browse local presentations in the dedicated Slides workspace."
  (interactive)
  (let* ((returning (derived-mode-p 'workbench-slides-mode))
         (origin (and returning (frame-parameter nil 'workbench-slides-from-library)))
         (buffer (workbench-view-buffer workbench-slide-library--name 'workbench-slide-library-mode)))
    (workbench-slides--enter)
    (when (derived-mode-p 'workbench-slides-mode)
      (workbench-slides--dismiss-import))
    (workbench-slide-library--close-preview)
    (set-frame-parameter nil 'workbench-slides-from-library nil)
    (switch-to-buffer buffer)
    (unless (derived-mode-p 'workbench-slide-library-mode)
      (workbench-slide-library-mode))
    ;; Visiting the workspace during startup should not restart its scan.
    (if (and (or returning workbench-slide-library--scan)
             workbench-slide-library--width
             (equal workbench-slide-library--roots (workbench-slide-library--scan-roots)))
        (workbench-slide-library--render (and (not (eq origin t)) origin))
      (workbench-slide-library-refresh))))

(defun workbench-slide-library-focus ()
  "Focus the current slide in the tree without closing a preview."
  (interactive)
  (if-let* ((pair (workbench-slide-library--pair))) (select-window (car pair))
    (workbench/open-slide-library))
  (when workbench-slide-library--playing
    (if-let* ((pos (gethash workbench-slide-library--playing workbench-slide-library--page-starts)))
        (goto-char pos)
      ;; A jump can cross a page boundary.  Respect an unrelated search.
      (when (or (workbench-slide-library--tree-p)
                (seq-some (lambda (row) (equal (plist-get row :path) workbench-slide-library--deck))
                          (workbench-slide-library--visible)))
        (workbench-slide-library--reveal workbench-slide-library--deck)
        (workbench-slide-library--render (cons workbench-slide-library--deck workbench-slide-library--playing))))))

(defun workbench-slide-library-quit ()
  (interactive)
  (cond (workbench-slide-library--help (workbench-slide-library-help))
        (workbench-slide-library--notice (workbench-slide-library--fold-deck))
        ((workbench-slide-library--close-preview))
        (t (workbench-slides--leave))))

;; Bind both sides here so neither view needs to load the workspace.
(defconst workbench-slide-library--keys
  (append workbench-panel-keys
          '(("j" workbench-slide-library-next) ("<down>" workbench-slide-library-next)
            ("k" workbench-slide-library-previous) ("<up>" workbench-slide-library-previous)
            ("]" workbench-slide-library-next-page) ("[" workbench-slide-library-previous-page)
            ("h" workbench-slide-library-left) ("<left>" workbench-slide-library-left)
            ("l" workbench-slide-library-right) ("<right>" workbench-slide-library-right)
            ("TAB" workbench-slide-library-toggle) ("<tab>" workbench-slide-library-toggle)
            ("t" workbench-slide-library-toggle-list) ("T" workbench-slide-library-toggle-thumbnails)
            ("u" workbench-slide-library-toggle-unmarked)
            ("<down-mouse-1>" ignore)
            (("RET" "<return>" "<kp-enter>") workbench-slide-library-open)
            ("<mouse-1>" workbench-slide-library-click)
            ("g" workbench-slide-library-original)
            ("o" workbench-slides-open-file) ("/" workbench-slide-library-search)
            ("f" workbench-slide-library-filter) ("s" workbench-slide-library-sort)
            ("R" workbench-slide-library-scan-folder)
            ("c" workbench-slide-library-clear) ("a" workbench-slide-library-add)
            ("D" workbench-slide-library-forget) ("i" workbench-slide-library-info)
            ("r" workbench-slide-library-refresh) ("?" workbench-slide-library-help)
            ("q" workbench-slide-library-quit))))

(workbench-view-bind-keys workbench-slide-library-mode-map workbench-slide-library--keys
                          'workbench-slide-library-mode)

;; A running viewer keeps its keymap when the module is reloaded.
(workbench-view-bind-keys
 workbench-slides-mode-map
 '((("n" "j" "l" "<right>" "<next>" "RET" "<return>" "<kp-enter>") workbench-slides-next)
   (("p" "k" "h" "<left>" "<prior>") workbench-slides-previous)
   ("<home>" workbench-slides-first) ("<end>" workbench-slides-last)
   (("1" "2" "3" "4") workbench-slides-choose)
   ("/" workbench-slides-jump) ("r" workbench-slides-reload) ("g" workbench-slides-graphics)
   ("e" workbench-slides-source) ("f" workbench-slides-present)
   ("?" workbench-slides-guide) ("b" workbench-slides-blank) ("d" workbench-slides-demo)
   ("E" workbench-slides-export) ("T" workbench-slide-library-toggle-thumbnails)
   (("TAB" "<tab>") workbench-slide-library-focus) ("L" workbench/open-slide-library)
   (("v" "C-c v") workbench-slides-toggle-text) ("o" workbench-slides-open-file)
   ("q" workbench-slides-quit))
 'workbench-slides-mode)

(defun workbench/open-slides (&optional file)
  "View a PowerPoint FILE, saved Org, Markdown, KNOT revision or the last deck.
The first visit outside a deck shows the example. Use a prefix to choose a file."
  (interactive
   (list (cond (current-prefix-arg (read-file-name "PowerPoint, Org, Slidev, PDF or image folder: " nil nil t))
               ((and (derived-mode-p 'dired-mode) (fboundp 'dired-get-filename)
                     (when-let* ((name (dired-get-filename nil t)))
                       (and (or (workbench-slides--powerpoint-p name) (workbench-slides--pdf-p name)
                                (workbench-slides--markdown-p name)
                                (equal "org" (downcase (or (file-name-extension name) ""))))
                            name))))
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
         (binary (and source (or (workbench-slides--powerpoint-p source)
                                 (workbench-slides--pdf-p source))
                      (or (file-remote-p source) (not (file-directory-p source)))))
         (deck (when (and source (not binary)) (workbench-slides--read-saved source)))
         (pos (and file (equal buffer-file-name file) (point))))
    (when (and binary (or (file-remote-p source) (file-symlink-p source)
                          (not (file-regular-p source)) (not (file-readable-p source))))
      (user-error "Choose an available local PowerPoint or PDF file"))
    (workbench-slides--enter)
    (when library (set-frame-parameter nil 'workbench-slides-from-library t))
    (when-let* ((pair (workbench-slide-library--pair)))
      (select-window (cdr pair)))
    (switch-to-buffer buffer)
    (message nil)
    (unless (derived-mode-p 'workbench-slides-mode) (workbench-slides-mode))
    (when file (setq workbench-slides--controls t))
    (if (and source (not (and library (workbench-slides--resume-p source))))
        (workbench-slides--show-saved source deck nil pos)
      (workbench-slides--render))))

(defun workbench-slides-close ()
  "Release the viewer, thumbnails and catalogue, preserving source documents."
  (workbench-view-release workbench-slides--name 'workbench-slides-mode)
  (workbench-view-release workbench-slide-library--name 'workbench-slide-library-mode)
  (dolist (frame (frame-list))
    (set-frame-parameter frame 'workbench-slides-from-library nil)))

(provide 'workbench-slides)
;;; slides.el ends here
