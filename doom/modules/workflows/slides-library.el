;;; workflows/slides-library.el --- Local presentation catalogue -*- lexical-binding: t; -*-

(require 'workbench-display
         (expand-file-name "../tools/display" (file-name-directory (macroexp-file-name))))
(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'json)
(require 'workbench-profile-state
         (expand-file-name "../tools/profile-state" (file-name-directory (macroexp-file-name))))
(require 'workbench-dashboard-canvas
         (expand-file-name "dashboard-canvas" (file-name-directory (macroexp-file-name))))
(require 'workbench-slides-library-tree
         (expand-file-name "slides-library-tree" (file-name-directory (macroexp-file-name))))
(require 'workbench-slides-library-watch
         (expand-file-name "slides-library-watch" (file-name-directory (macroexp-file-name))))
(require 'workbench-slides-thumbnails
         (expand-file-name "slides-thumbnails" (file-name-directory (macroexp-file-name))))
(require 'workbench-slides-library-view
         (expand-file-name "slides-library-view" (file-name-directory (macroexp-file-name))))
(require 'workbench-slides-library-preview
         (expand-file-name "slides-library-preview" (file-name-directory (macroexp-file-name))))
(defvar workbench-slide-library--notice)
(defvar evil-normal-state-cursor)
(declare-function workbench-slides--enter "slides")
(declare-function workbench-slides--leave "slides")
(declare-function workbench-slides--dismiss-import "slides")
(declare-function workbench-slides--worker "slides-powerpoint")
(declare-function workbench-slides--explain "slides-powerpoint")
(declare-function workbench-async-cancel "../tools/async-eval")

(defcustom workbench-slide-library-roots nil
  "Extra local folders to search recursively for PowerPoint, Org and Slidev decks.
The interactive folder list is separate and private to the active profile."
  :type '(repeat directory) :group 'workbench :risky t)

(defcustom workbench-slide-library-probe-text t
  "Check the first 16 KiB of local Org and Markdown files for slide markers.
Nil limits discovery to PowerPoints and explicitly named text decks."
  :type 'boolean :group 'workbench :risky t)

(defvar workbench-slide-library--name "*Slide Library*")
(defvar-local workbench-slide-library--roots nil)
(defvar-local workbench-slide-library--query "")
(defvar-local workbench-slide-library--folder nil)
(defvar-local workbench-slide-library--flat nil "Show all files even without a search.")
(defvar-local workbench-slide-library--sort 'modified)
(defvar-local workbench-slide-library--scan-root nil
  "One configured root selected for a temporary rescan, or nil for all.")
(defvar-local workbench-slide-library--limited nil)
(defvar-local workbench-slide-library--scan nil)
(defvar-local workbench-slide-library--signature nil)
(defvar-local workbench-slide-library--probes nil "Opaque text detection results, for this scan scope only.")
(defvar-local workbench-slide-library--status nil)
(defvar-local workbench-slide-library--help nil)
(defconst workbench-slide-library--page-size 200)

(defun workbench-slide-library--settings ()
  "Store only folder paths and keep work out of the personal profile."
  (workbench-state-file "slide-folders.json"))

(defun workbench-slide-library--local (path)
  (unless (and (stringp path) (file-name-absolute-p path)
               (not (file-remote-p path)) (not (string-match-p "[\n\r]" path)))
    (user-error "Choose an absolute local slide folder"))
  (directory-file-name (expand-file-name path)))

(defun workbench-slide-library--saved ()
  (when-let* ((bytes (workbench-state-read-bytes (workbench-slide-library--settings))))
    (condition-case nil
        (let ((roots (json-parse-string (decode-coding-string bytes 'utf-8-unix)
                                        :array-type 'array)))
          (unless (vectorp roots) (error "Invalid folder list"))
          (mapcar #'workbench-slide-library--local roots))
      (error (user-error "Check your local slide-folders.json before editing folders")))))

(defun workbench-slide-library--save (roots)
  "Atomically save only the user's explicitly added ROOTS."
  (workbench-state-write-bytes
   (workbench-slide-library--settings)
   (encode-coding-string (json-serialize (vconcat roots)) 'utf-8-unix)))

(defun workbench-slide-library--profile-roots ()
  (mapcar #'workbench-slide-library--local
          (default-value 'workbench-slide-library-roots)))

(defun workbench-slide-library--configured ()
  (delete-dups (append (workbench-slide-library--profile-roots)
                       (workbench-slide-library--saved))))

(defun workbench-slide-library--change-root (root forget)
  "Change ROOT under a short lock, merging other folder edits since the prompt."
  (workbench-state-call-with-lock
   (workbench-slide-library--settings)
   (lambda ()
     (let ((current (workbench-slide-library--saved)))
       (cond (forget (unless (member root current)
                       (user-error "Folder list changed. Press r to refresh"))
                     (workbench-slide-library--save (delete root current)))
             ((or (member root current) (member root (workbench-slide-library--profile-roots)))
              (user-error "Folder already added. Press r to refresh"))
             (t (workbench-slide-library--save (append current (list root)))))))))

(defun workbench-slide-library-add (&optional directory)
  "Remember DIRECTORY in this profile and refresh the library."
  (interactive)
  (workbench-slide-library--check-buffer)
  (let* ((directory (or directory (read-directory-name "Add local slide folder: " "~/" nil t)))
         (root (workbench-slide-library--local directory)))
    (unless (file-accessible-directory-p root) (user-error "Folder unavailable"))
    (workbench-slide-library--change-root root nil)
    (setq workbench-slide-library--query "" workbench-slide-library--folder nil
          workbench-slide-library--scan-root nil)
    (workbench-slide-library-refresh)))

(defun workbench-slide-library-forget ()
  "Stop indexing an added folder. No file in it is changed."
  (interactive)
  (workbench-slide-library--check-buffer)
  (let ((roots (workbench-slide-library--saved)))
    (unless roots
      (user-error "No added folders. Change configured roots in your local profile"))
    (let ((root (completing-read "Forget folder (keep files): " roots nil t nil t)))
      (when (member root roots)
        (workbench-slide-library--change-root root t)
        (setq workbench-slide-library--folder nil workbench-slide-library--scan-root nil)
        (workbench-slide-library-refresh)))))

(defun workbench-slide-library--cancel ()
  (when workbench-slide-library--scan
    (setq workbench-slide-library--scan nil)
    (workbench-async-cancel 'slides-scan)))

(defun workbench-slide-library--stop ()
  (workbench-slide-watch-stop)
  (workbench-slide-library--cancel)
  (setq workbench-slide-library--signature nil workbench-slide-library--probes nil))

(defun workbench-slide-library--receive (token result)
  "Only a current scan can replace indexed names or report a failure."
  (when (eq token workbench-slide-library--scan)
    (setq workbench-slide-library--scan nil)
    (let* ((rows (plist-get result :rows)) (missing (plist-get result :unavailable))
           (status workbench-slide-library--status)
           (limited workbench-slide-library--limited)
           (same (and workbench-slide-library--signature (plist-get result :unchanged)
                      (equal workbench-slide-library--signature (plist-get result :signature))
                      (natnump missing))))
      (when workbench-slide-library--roots
        (workbench-slide-watch-update (plist-get result :directories)
                                      #'workbench-slide-library--auto-refresh))
      (if (not (or same (and (vectorp rows) (natnump missing))))
          (setq workbench-slide-library--status
                (concat (if workbench-slide-library--rows "Showing previous results. " "")
                        (workbench-slides--explain (plist-get result :error))))
        (unless same (workbench-slide-library--set-rows (append rows nil)))
        (when (plist-member result :probes)
          (setq workbench-slide-library--probes (plist-get result :probes)))
        (setq workbench-slide-library--signature (plist-get result :signature)
              workbench-slide-library--limited (eq t (plist-get result :limited))
              workbench-slide-library--status
              (when (> missing 0) (format "Partial results. Could not read %d locations." missing))))
      ;; A second save can reach the index before an older PowerPoint read
      ;; fails. Recheck that failed outline even on the next unchanged poll.
      (when (and workbench-slide-library--deck
                 (or (vectorp rows) (and same (not workbench-slide-library--pages))))
        (workbench-slide-library--reconcile-preview))
      ;; A quiet poll must not move a cursor or rebuild the Canvas or tree.
      (unless (and same (equal status workbench-slide-library--status)
                   (eq limited workbench-slide-library--limited))
        (workbench-slide-library--render)))))

(defun workbench-slide-library-scan-folder ()
  "Scan one configured source without altering the saved folder list."
  (interactive)
  (workbench-slide-library--check-buffer)
  (let* ((roots (workbench-slide-library--configured))
         (root (and roots (completing-read "Rescan source: " roots nil t nil t))))
    (unless (member root roots) (user-error "Add a source folder first"))
    (setq workbench-slide-library--scan-root root
          workbench-slide-library--folder nil)
    (workbench-slide-library-refresh)))

(defun workbench-slide-library--scan-roots ()
  (let ((roots (workbench-slide-library--configured)))
    (if (member workbench-slide-library--scan-root roots)
        (list workbench-slide-library--scan-root)
      (setq workbench-slide-library--scan-root nil)
      roots)))

(defun workbench-slide-library--start-scan (automatic)
  "Start a scoped read. AUTOMATIC reads reuse metadata and avoid flashing the UI."
  (let ((roots (workbench-slide-library--scan-roots))
        (owner (current-buffer)) (token (list (if automatic 'auto 'scan))))
    (workbench-slide-library--cancel)
    (workbench-slide-watch-pause)
    (unless (equal roots workbench-slide-library--roots)
      (workbench-slide-library--stop)
      (workbench-slide-library--forget-outline)
      (clrhash workbench-slide-library--expanded)
      (workbench-slide-library--set-rows nil)
      (setq workbench-slide-library--status nil workbench-slide-library--limited nil
            workbench-slide-library--folder nil automatic nil))
    (setq workbench-slide-library--roots roots
          workbench-slide-library--scan (and roots token))
    (unless automatic (workbench-slide-library--render))
    (when roots
      (workbench-slides--worker
       'slides-scan "slide_library.py"
       (list :roots (vconcat roots) :probe (if workbench-slide-library-probe-text t :false)
             :known (and automatic workbench-slide-library--signature)
             :probes (or (and automatic workbench-slide-library--probes) []))
       (lambda (result)
         (when (buffer-live-p owner)
           (with-current-buffer owner (workbench-slide-library--receive token result))))))))

(defun workbench-slide-library--auto-refresh ()
  "Refresh the current scope without interrupting a foreground operation."
  (when (and (derived-mode-p 'workbench-slide-library-mode) (not workbench-slide-library--scan))
    (condition-case nil
        (workbench-slide-library--start-scan t)
      (error
       (workbench-slide-library--cancel)
       (workbench-slide-watch-update nil #'workbench-slide-library--auto-refresh)
       (setq workbench-slide-library--status "Automatic scan failed. Check slide folders and press r.")
       (workbench-slide-library--render)))))

(defun workbench-slide-library-refresh ()
  "Rescan configured folders in the background, including format checks."
  (interactive)
  (workbench-slide-library--check-buffer)
  (workbench-slide-library--start-scan nil))

(defun workbench-slide-library-toggle-list ()
  "Switch between the folder tree and all files, revealing the selected file."
  (interactive)
  (let ((key (workbench-slide-library--selection)))
    (setq workbench-slide-library--flat (workbench-slide-library--tree-p)
          workbench-slide-library--query "" workbench-slide-library--folder nil)
    (workbench-slide-library--reveal key)
    (workbench-slide-library--render key)))

(defun workbench-slide-library-toggle-thumbnails ()
  "Switch this library between thumbnails and compact slide titles."
  (interactive)
  (workbench-view-check-graphics)
  (let ((library (if (derived-mode-p 'workbench-slides-mode)
                     (if-let* ((pair (workbench-slide-library--pair)))
                         (window-buffer (car pair))
                       (user-error "Expand a deck in the library first"))
                   (current-buffer))))
    (with-current-buffer library
      (workbench-slide-library--check-buffer)
      (setq-local workbench-slide-library-thumbnails (not workbench-slide-library-thumbnails))
      (workbench-slide-library--render))))

(defun workbench-slide-library-filter ()
  "Narrow to one branch of your existing folder tree."
  (interactive)
  (let* ((folders (mapcar (lambda (f) (cons (abbreviate-file-name f) f))
                          (workbench-slide-library--folders)))
         (name (completing-read "Folder and subfolders: " (cons '("All folders") folders)
                                nil t nil t)))
    (setq workbench-slide-library--folder (cdr (assoc name folders)))
    (workbench-slide-library--render)))

(defun workbench-slide-library-sort ()
  (interactive)
  (setq workbench-slide-library--sort
        (pcase workbench-slide-library--sort ('modified 'name) ('name 'folder) (_ 'modified)))
  (workbench-slide-library--set-rows workbench-slide-library--rows)
  (workbench-slide-library--render))

(defun workbench-slide-library-clear ()
  (interactive)
  (workbench-slide-library--check-buffer)
  (setq workbench-slide-library--query "" workbench-slide-library--folder nil)
  (if workbench-slide-library--scan-root
      (progn (setq workbench-slide-library--scan-root nil)
             (workbench-slide-library-refresh))
    (workbench-slide-library--reveal (workbench-slide-library--selection))
    (workbench-slide-library--render)))

(defun workbench-slide-library-search (&optional term)
  "Filter file and folder names interactively, or apply TERM directly."
  (interactive)
  (workbench-slide-library--check-buffer)
  (let ((old workbench-slide-library--query)
        (path (workbench-slide-library--selection))
        (owner (current-buffer)) timer accepted)
    (unwind-protect
        (progn
          (setq workbench-slide-library--query
                (or term
                    (minibuffer-with-setup-hook
                        (lambda ()
                          (add-hook
                           'post-command-hook
                           (lambda ()
                             (let ((value (minibuffer-contents-no-properties)))
                               (when (timerp timer) (cancel-timer timer))
                               (setq timer
                                     (run-at-time
                                      0.09 nil
                                      (lambda ()
                                        (when (buffer-live-p owner)
                                          (with-current-buffer owner
                                            (unless (equal value workbench-slide-library--query)
                                              (setq workbench-slide-library--query value)
                                              (workbench-slide-library--render)))))))))
                           nil t))
                      (read-from-minibuffer "Search name or folder: " old nil nil t))))
          (setq accepted t))
      (when (timerp timer) (cancel-timer timer))
      (unless accepted (setq workbench-slide-library--query old))
      (workbench-slide-library--render (unless accepted path)))))

(defun workbench-slide-library-next-page ()
  (interactive)
  (let ((start (+ workbench-slide-library--offset workbench-slide-library--page-size)))
    (when (< start workbench-slide-library--total)
      (workbench-slide-library--render start))))

(defun workbench-slide-library-previous-page ()
  (interactive)
  (when (> workbench-slide-library--offset 0)
    (workbench-slide-library--render
     (- workbench-slide-library--offset workbench-slide-library--page-size))))

(defun workbench-slide-library--move (delta)
  (let ((saved (point))
        (first (text-property-not-all (point-min) (point-max) 'slide-library-row nil)))
    (when first
      (cond ((< saved first) (goto-char first))
            ((= saved (point-max)) (forward-line -1))
            ((and (< delta 0) (= (line-beginning-position) first))
             (when (> workbench-slide-library--offset 0)
               (workbench-slide-library--render (1- workbench-slide-library--offset))))
            (t
             (forward-line delta)
             (unless (workbench-slide-library--at-point)
               (goto-char saved)
               (workbench-slide-library-next-page)))))))

(defun workbench-slide-library-next () (interactive) (workbench-slide-library--move 1))
(defun workbench-slide-library-previous () (interactive) (workbench-slide-library--move -1))

(defun workbench-slide-library-info ()
  "Show path and file details without logging them."
  (interactive)
  (let ((row (workbench-slide-library--at-point)) (message-log-max nil))
    (unless row (user-error "Select a presentation first"))
    (message "%s    %s" (abbreviate-file-name (plist-get row :path))
             (pcase (plist-get row :kind)
               ('folder (format "%d decks" (plist-get row :count)))
               ('slide (format "%02d  %s" (1+ (plist-get row :page)) (plist-get row :title)))
               (_ (concat (format-time-string "%Y-%m-%d %H:%M" (plist-get row :modified))
                          "    " (file-size-human-readable (plist-get row :size) 'si " " "B")))))))

(defun workbench-slide-library-help ()
  (interactive)
  (setq workbench-slide-library--help (not workbench-slide-library--help))
  (workbench-slide-library--render))

(defun workbench-slide-library-quit ()
  (interactive)
  (cond (workbench-slide-library--help (workbench-slide-library-help))
        (workbench-slide-library--notice (workbench-slide-library--fold-deck))
        ((workbench-slide-library--close-preview))
        (t (workbench-slides--leave))))

(defconst workbench-slide-library--keys
  (append workbench-panel-keys
          '(("j" workbench-slide-library-next) ("<down>" workbench-slide-library-next)
            ("k" workbench-slide-library-previous) ("<up>" workbench-slide-library-previous)
            ("]" workbench-slide-library-next-page) ("[" workbench-slide-library-previous-page)
            ("h" workbench-slide-library-left) ("<left>" workbench-slide-library-left)
            ("l" workbench-slide-library-right) ("<right>" workbench-slide-library-right)
            ("TAB" workbench-slide-library-toggle) ("<tab>" workbench-slide-library-toggle)
            ("t" workbench-slide-library-toggle-list) ("T" workbench-slide-library-toggle-thumbnails)
            ("<down-mouse-1>" ignore)
            ("RET" workbench-slide-library-open) ("<mouse-1>" workbench-slide-library-click)
            ("o" workbench-slides-open-file) ("/" workbench-slide-library-search)
            ("f" workbench-slide-library-filter) ("s" workbench-slide-library-sort)
            ("R" workbench-slide-library-scan-folder)
            ("c" workbench-slide-library-clear) ("a" workbench-slide-library-add)
            ("D" workbench-slide-library-forget) ("i" workbench-slide-library-info)
            ("r" workbench-slide-library-refresh) ("?" workbench-slide-library-help)
            ("q" workbench-slide-library-quit))))

(defvar workbench-slide-library-mode-map (make-sparse-keymap))
(workbench-view-bind-keys workbench-slide-library-mode-map workbench-slide-library--keys
                          'workbench-slide-library-mode)

(defvar evil-snipe-disabled-modes)
(with-eval-after-load 'evil-snipe
  (add-to-list 'evil-snipe-disabled-modes 'workbench-slide-library-mode))

(defun workbench-slide-library--strip ()
  "Keep search and return visible even in a narrow pane."
  (let ((strip (if workbench-slide-library--roots "  / search" "  a add folder"))
        (end "   ? keys   q back"))
    (dolist (hint (append (when (and workbench-slide-thumbnails--source (workbench-view-graphics-p)
                                     workbench-slide-library--page-starts
                                     (> (hash-table-count workbench-slide-library--page-starts) 0))
                            '("T thumbnails"))
                          (cond ((not workbench-slide-library--roots) '("o open file"))
                                ((or workbench-slide-library--folder
                                     (not (string-empty-p workbench-slide-library--query)))
                                 '("c clear" "RET open" "j/k move" "TAB toggle" "t tree" "s sort"))
                                (t '("RET open" "h/l tree" "j/k move" "TAB toggle" "t tree/list" "r refresh")))))
      (when (<= (+ (length strip) (length hint) (length end) 4) (window-body-width))
        (setq strip (concat strip "   " hint))))
    (concat strip end)))

(define-derived-mode workbench-slide-library-mode special-mode "Slide library"
  "Search local presentation folders without launching a viewer."
  (buffer-disable-undo)
  (setq-local cursor-type nil cursor-in-non-selected-windows nil line-spacing 0.36
              evil-normal-state-cursor '(nil) truncate-lines t mode-line-format nil
              header-line-format '(:eval (workbench-slide-library--strip)))
  (setq workbench-slide-library--expanded (make-hash-table :test 'equal))
  (workbench-view-highlight-rows #'workbench-slide-library--selection)
  (workbench-canvas-watch
   #'workbench-slide-library--render
   (lambda (win) (or (not (equal workbench-slide-library--width
                                  (workbench-slide-library--columns)))
                     (not (equal workbench-slide-thumbnails--size
                                 (workbench-slide-thumbnails--layout)))
                     (workbench-panel--changed win))))
  (add-hook 'window-scroll-functions #'workbench-slide-thumbnails--schedule nil t)
  (add-hook 'window-size-change-functions #'workbench-slide-thumbnails--schedule nil t)
  (add-hook 'window-buffer-change-functions #'workbench-slide-thumbnails--schedule nil t)
  (add-hook 'kill-buffer-hook #'workbench-slide-thumbnails--reset nil t)
  (add-hook 'change-major-mode-hook #'workbench-slide-thumbnails--reset nil t)
  (add-hook 'kill-buffer-hook #'workbench-slide-library--stop nil t)
  (add-hook 'change-major-mode-hook #'workbench-slide-library--stop nil t))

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

(provide 'workbench-slides-library)
;;; slides-library.el ends here
