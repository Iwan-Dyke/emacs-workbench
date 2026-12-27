;;; workflows/slides-library.el --- Local presentation catalogue -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'json)
(unless (featurep 'workbench-profile-state) (load! "../tools/profile-state"))
(declare-function workbench-view-graphics-p "../tools/display")
(declare-function workbench-state-file "../tools/profile-state")
(declare-function workbench-state-read-bytes "../tools/profile-state")
(declare-function workbench-state-write-bytes "../tools/profile-state")
(declare-function workbench-state-call-with-lock "../tools/profile-state")
(unless (featurep 'workbench-dashboard-canvas) (load! "dashboard-canvas"))
(defvar workbench/profile)
(defvar workbench-panel-keys)
(defvar evil-normal-state-cursor)
(declare-function workbench-slides--enter "slides")
(declare-function workbench-slides--leave "slides")
(declare-function workbench-slides--dismiss-import "slides")
(declare-function workbench/open-slides "slides")
(declare-function workbench-slides--worker "slides-powerpoint")
(declare-function workbench-slides--explain "slides-powerpoint")
(declare-function workbench-async-cancel "../tools/async-eval")
(declare-function workbench-slide-library--render "slides-library-view")
(declare-function workbench-slide-library--columns "slides-library-view")
(declare-function workbench-slide-library--at-point "slides-library-view")
(declare-function workbench-slide-library--path "slides-library-view")
(declare-function workbench-panel--changed "dashboard-canvas")
(declare-function workbench-canvas-watch "../tools/canvas-ui")

(defcustom workbench-slide-library-roots nil
  "Extra local folders to search recursively for PowerPoint files.
The interactive folder list is separate and private to the active profile."
  :type '(repeat directory) :group 'workbench :risky t)

(defvar workbench-slide-library--name "*Slide Library*")
(defvar-local workbench-slide-library--roots nil)
(defvar-local workbench-slide-library--scan-root nil
  "One configured root selected for a temporary rescan, or nil for all.")
(defvar-local workbench-slide-library--limited nil)
(defvar-local workbench-slide-library--rows nil)
(defvar-local workbench-slide-library--query "")
(defvar-local workbench-slide-library--folder nil)
(defvar-local workbench-slide-library--sort 'modified)
(defvar-local workbench-slide-library--scan nil)
(defvar-local workbench-slide-library--status nil)
(defvar-local workbench-slide-library--width nil)
(defvar-local workbench-slide-library--help nil)
(defconst workbench-slide-library--page-size 200)
(defvar-local workbench-slide-library--offset 0)
(defvar-local workbench-slide-library--matches 0)
(defvar workbench-slide-library--deck)
(defvar workbench-slide-library--expanded)
(defvar workbench-slide-library--children)
(defvar workbench-slide-library--total)
(defvar workbench-slide-library--notice)
(declare-function workbench-slide-library--fold-deck "slides-library-preview")
(declare-function workbench-slide-library--close-preview "slides-library-preview")
(declare-function workbench-slide-library--forget-outline "slides-library-tree")
(declare-function workbench-slide-library--selection "slides-library-tree")
(declare-function workbench-slide-library--reveal "slides-library-tree")
(declare-function workbench-slide-thumbnails--schedule "slides-thumbnails")
(declare-function workbench-slide-thumbnails--reset "slides-thumbnails")
(declare-function workbench-slide-thumbnails--layout "slides-thumbnails")
(defvar workbench-slide-thumbnails--size)
(defvar workbench-slide-thumbnails--source)
(defvar workbench-slide-library--page-starts)
(load! "slides-thumbnails")
(load! "slides-library-tree")

(defun workbench-slide-library--check-buffer ()
  "Never replace an editor when a library command is invoked via M-x."
  (unless (derived-mode-p 'workbench-slide-library-mode)
    (user-error "Open the slide library with SPC w l first")))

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

(defun workbench-slide-library--order (rows)
  "Sort ROWS on arrival or sort change, never on each search keystroke."
  (sort rows :key
        (lambda (row)
          (let ((path (plist-get row :path)))
            (list (pcase workbench-slide-library--sort
                    ('modified (- (plist-get row :modified)))
                    ('name (downcase (file-name-nondirectory path)))
                    ('folder (downcase (file-name-directory path))))
                  path)))))

(defun workbench-slide-library--receive (token result)
  "Only a current scan can replace indexed names or report a failure."
  (when (eq token workbench-slide-library--scan)
    (setq workbench-slide-library--scan nil)
    (let ((rows (plist-get result :rows)) (missing (plist-get result :unavailable)))
      (if (not (and (vectorp rows) (natnump missing)))
          (setq workbench-slide-library--status
                (concat (if workbench-slide-library--rows "Showing previous results. " "")
                        (workbench-slides--explain (plist-get result :error))))
        (setq workbench-slide-library--children nil
              workbench-slide-library--limited (eq t (plist-get result :limited))
              workbench-slide-library--rows (workbench-slide-library--order (append rows nil))
              workbench-slide-library--status
              (when (> missing 0) (format "Partial results. Could not read %d locations." missing)))
        (when (and workbench-slide-library--deck
                   (not (seq-some (lambda (row) (equal workbench-slide-library--deck (plist-get row :path)))
                                  workbench-slide-library--rows)))
          (workbench-slide-library--forget-outline))))
    (workbench-slide-library--render)))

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

(defun workbench-slide-library-refresh ()
  "Scan only configured roots, off the UI thread, without reading slide content."
  (interactive)
  (workbench-slide-library--check-buffer)
  (let ((roots (workbench-slide-library--scan-roots))
        (owner (current-buffer)) (token (list 'scan)))
    (workbench-slide-library--cancel)
    (unless (equal roots workbench-slide-library--roots)
      (workbench-slide-library--forget-outline)
      (clrhash workbench-slide-library--expanded)
      (setq workbench-slide-library--rows nil workbench-slide-library--status nil
            workbench-slide-library--limited nil
            workbench-slide-library--children nil
            workbench-slide-library--folder nil))
    (setq workbench-slide-library--roots roots
          workbench-slide-library--scan (and roots token))
    (workbench-slide-library--render)
    (when roots
      (workbench-slides--worker
       'slides-scan "slide_library.py" (list :roots (vconcat roots))
       (lambda (result)
         (when (buffer-live-p owner)
           (with-current-buffer owner (workbench-slide-library--receive token result))))))))

(defun workbench-slide-library--visible ()
  "Match each plain word anywhere in the full path, across all pages."
  (let ((case-fold-search t)
        (rows workbench-slide-library--rows))
    (when workbench-slide-library--folder
      (setq rows (cl-loop for row in rows
                          when (string-prefix-p workbench-slide-library--folder
                                                (plist-get row :path)) collect row)))
    (dolist (term (split-string workbench-slide-library--query nil t) rows)
      (let ((literal (regexp-quote term)))
        (setq rows (cl-loop for row in rows
                            when (string-match-p literal (plist-get row :path)) collect row))))))

(defun workbench-slide-library--folders ()
  "Return the represented folders and their ancestors up to each root."
  (let ((seen (make-hash-table :test 'equal)))
    (dolist (row workbench-slide-library--rows)
      (let ((dir (file-name-directory (plist-get row :path)))
            (top (file-name-as-directory (plist-get row :root))))
        (while (and dir (string-prefix-p top dir) (not (gethash dir seen)))
          (puthash dir t seen)
          (setq dir (unless (equal dir top) (file-name-directory (directory-file-name dir)))))))
    (sort (hash-table-keys seen) #'string<)))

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
  (setq workbench-slide-library--children nil
        workbench-slide-library--sort
        (pcase workbench-slide-library--sort ('modified 'name) ('name 'folder) (_ 'modified))
        workbench-slide-library--rows (workbench-slide-library--order workbench-slide-library--rows))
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

(load! "slides-library-view")
(load! "slides-library-preview")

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
    (unless row (user-error "Select a PowerPoint first"))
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
(dolist (entry workbench-slide-library--keys)
  (define-key workbench-slide-library-mode-map (kbd (car entry)) (cadr entry)))

(after! evil
  (evil-set-initial-state 'workbench-slide-library-mode 'normal)
  (dolist (entry workbench-slide-library--keys)
    (evil-define-key 'normal workbench-slide-library-mode-map (kbd (car entry)) (cadr entry))))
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
  "Search local presentation folders without opening the files."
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
  (add-hook 'kill-buffer-hook #'workbench-slide-library--cancel nil t)
  (add-hook 'change-major-mode-hook #'workbench-slide-library--cancel nil t))

(defun workbench/open-slide-library ()
  "Search local PowerPoints in the dedicated Slides workspace."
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
