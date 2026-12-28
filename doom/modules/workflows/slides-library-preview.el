;;; workflows/slides-library-preview.el --- Browse one verified deck beside the tree -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'workbench-slides-library-tree
         (expand-file-name "slides-library-tree" (file-name-directory (macroexp-file-name))))
(require 'workbench-slides-library-view
         (expand-file-name "slides-library-view" (file-name-directory (macroexp-file-name))))
(require 'workbench-slides-thumbnails
         (expand-file-name "slides-thumbnails" (file-name-directory (macroexp-file-name))))
(declare-function hl-line-unhighlight "hl-line")
(defvar workbench-slides--name)
(defvar workbench-slides--deck)
(defvar workbench-slides--index)
(defvar workbench-slides--opening-file)
(defvar workbench-slides--failure)
(defvar workbench-slides--cache)
(defvar workbench-slides--controls)
(defvar workbench-slides--panel)

(defvar-local workbench-slide-library--deck nil "Path of the one unfolded presentation.")
(defvar-local workbench-slide-library--pages nil "Visible pages borrowed from the current viewer.")
(defvar-local workbench-slide-library--playing nil "Zero-based page marked in the outline.")
(defvar-local workbench-slide-library--notice nil "Pending or failed preview status.")
(defvar-local workbench-slides--library nil "Library observing this viewer, if any.")
(declare-function workbench/open-slide-library "slides-library")
(declare-function workbench-slide-library-next "slides-library")
(declare-function workbench-slides-mode "slides")
(declare-function workbench-slides--go "slides")
(declare-function workbench-slides--install "slides")
(declare-function workbench-slides--read-saved "slides")
(declare-function workbench-slides-reload "slides")
(declare-function workbench-slides--powerpoint-p "slides-powerpoint")
(declare-function workbench-slides--dismiss-import "slides")
(declare-function workbench-slides--render "slides")
(declare-function workbench-slides--resume-p "slides-powerpoint")
(declare-function workbench-slides--retry-changed-p "slides-powerpoint")
(declare-function workbench-slides--import "slides-powerpoint")
(declare-function workbench-view-buffer "../tools/display")

;; Doom saves/restores writable window states when switching workspaces.
;; Only the boolean marker travels with the window, never a file path.
(add-to-list 'window-persistent-parameters '(workbench-slide-preview . writable))

(defun workbench-slide-library--forget-outline ()
  (workbench-slide-thumbnails--reset)
  (setq workbench-slide-library--deck nil workbench-slide-library--pages nil
        workbench-slide-library--playing nil workbench-slide-library--notice nil))

(defun workbench-slide-library--sync (&optional closing)
  "Publish the current viewer's visible outline, without moving focus.
The reader owns sequencing, hidden slide filtering and the preview cache.
Never show the last good deck underneath a pending or failed file."
  (when (buffer-live-p workbench-slides--library)
    (let ((file (plist-get workbench-slides--deck :file))
          (pages (plist-get workbench-slides--deck :slides))
          (page workbench-slides--index)
          (cache workbench-slides--cache)
          (pending workbench-slides--opening-file)
          (failure workbench-slides--failure))
      (with-current-buffer workbench-slides--library
        (when (and (derived-mode-p 'workbench-slide-library-mode) workbench-slide-library--deck)
          (let* ((notice (cond (closing nil)
                               ((equal pending workbench-slide-library--deck) "Opening PowerPoint…")
                               ((equal (car failure) workbench-slide-library--deck) (cdr failure))))
                 (current (and (not closing) (not pending) (not failure)
                               (equal file workbench-slide-library--deck) pages)))
            (cond
             ((and current (eq pages workbench-slide-library--pages))
              ;; A page turn should never repaint the Canvas header, regroup
              ;; files or disturb the cursor on the other side of the split.
              (unless (eql page workbench-slide-library--playing)
                (setq workbench-slide-library--playing page)
                (workbench-slide-library--mark-playing)))
             ((and notice (equal notice workbench-slide-library--notice)))
             (t
              (if (or notice current)
                  (progn
                    (workbench-slide-thumbnails--reset (and current cache))
                    (setq workbench-slide-library--pages current
                          workbench-slide-library--playing (and current page)
                          workbench-slide-library--notice notice))
                (workbench-slide-library--forget-outline))
              (workbench-slide-library--render)))))))))

(defun workbench-slide-library--detach ()
  (workbench-slide-library--sync t)
  (setq workbench-slides--library nil))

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

(defun workbench-slide-library--close-preview ()
  "Return to the existing tree, leaving unrelated windows alone."
  (when-let* ((pair (workbench-slide-library--pair)))
    (with-current-buffer (window-buffer (cdr pair)) (workbench-slides--dismiss-import))
    (select-window (car pair))
    (delete-window (cdr pair))
    (set-frame-parameter nil 'workbench-slides-from-library nil)
    (workbench-slide-library--render)
    t))

(defun workbench-slide-library--fold-deck ()
  "Close the outline and dismiss a pending import, even without a split."
  (let ((owner (current-buffer)))
    (workbench-slide-library--forget-outline)
    (unless (workbench-slide-library--close-preview)
      (when-let* ((viewer (get-buffer workbench-slides--name)))
        (with-current-buffer viewer
          (when (eq workbench-slides--library owner) (workbench-slides--dismiss-import))))
      (workbench-slide-library--render))))

(defun workbench-slide-library--hide-tree ()
  "Keep just the viewer within the original window for presenting or blanking."
  (when-let* ((pair (workbench-slide-library--pair)))
    (let ((viewer (window-buffer (cdr pair))))
      (select-window (car pair))
      (set-frame-parameter nil 'workbench-slides-from-library
                           (or (workbench-slide-library--selection) t))
      (delete-window (cdr pair))
      (switch-to-buffer viewer))))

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

(defun workbench-slide-library--preview-window (viewer)
  "Reuse our preview, or split only if both panes will be usable."
  (or (cdr (workbench-slide-library--pair))
      (let ((width (window-body-width)))
        (when (and (>= width 106) (not (window-dedicated-p)) (not (window-parameter nil 'window-side)))
          (when-let* ((right (ignore-errors (split-window nil (min 46 (floor (* 0.32 width))) 'right))))
            (set-window-buffer right viewer)
            (set-window-parameter right 'workbench-slide-preview t)
            right)))))

(defun workbench-slide-library--local-row-p (row)
  "Recheck the scanned path before a manual or automatic preview."
  (let ((file (plist-get row :path)))
    (and file (not (file-remote-p file)) (equal (file-truename file) file)
         (file-in-directory-p file (plist-get row :root))
         (file-regular-p file) (file-readable-p file))))

(defun workbench-slide-library--reconcile-preview ()
  "Refresh an unfolded deck while browsing. Never change a live presentation.
Trusted Office graphics always need a fresh, explicit approval after a save."
  (let* ((owner (current-buffer))
         (viewer (get-buffer workbench-slides--name))
         (file workbench-slide-library--deck)
         (row (seq-find (lambda (item) (equal file (plist-get item :path)))
                        workbench-slide-library--rows)))
    (cond
     ((not row)
      (workbench-slide-library--forget-outline)
      (when (and viewer (get-buffer-window viewer 'visible))
        (setq workbench-slide-library--notice "File gone from list. Preview is stale.")))
     ((and viewer
           (eq owner (buffer-local-value 'workbench-slides--library viewer))
           (if workbench-slide-library--pages
               (with-current-buffer viewer
                 (and (equal file (plist-get workbench-slides--deck :file))
                      (not (workbench-slides--resume-p file))))
             (with-current-buffer viewer (workbench-slides--retry-changed-p file))))
      (setq workbench-slide-library--notice
            (condition-case nil
                (with-current-buffer viewer
                  (cond
                   ((or workbench-slides--cache workbench-slides--panel
                        (not workbench-slides--controls)
                        (seq-some (lambda (win) (not (window-parameter win 'workbench-slide-preview)))
                                  (get-buffer-window-list viewer nil 'visible)))
                    "Deck changed. Press r in the viewer.")
                   ((or (not (workbench-slide-library--local-row-p row))
                        ;; Never parse a large replacement in a timer on the UI thread.
                        (and (not (workbench-slides--powerpoint-p file))
                             (> (plist-get row :size) (* 2 1024 1024))))
                    "Deck changed. Reopen to check it.")
                   (t (workbench-slides-reload)
                      (buffer-local-value 'workbench-slide-library--notice owner))))
              (error "Reload failed. Previous copy shown. r retry")))))))

(defun workbench-slide-library--visit (row &optional browse)
  "Preview a deck or page ROW.  BROWSE keeps focus in the tree.
On narrow displays BROWSE loads the outline without replacing the tree."
  (let ((file (plist-get row :path))
        (page (plist-get row :page))
        (owner (current-buffer)))
    (unless (workbench-slide-library--local-row-p row)
      (user-error "Location changed or unavailable. Press r to refresh"))
    (let* ((viewer (workbench-view-buffer workbench-slides--name 'workbench-slides-mode))
           (resume (with-current-buffer viewer (workbench-slides--resume-p file)))
           (pending (equal file (buffer-local-value 'workbench-slides--opening-file viewer)))
           ;; Parse before switching panes. An invalid file must leave the
           ;; last working viewer, outline and selection intact.
           (deck (unless (or page pending resume (workbench-slides--powerpoint-p file))
                   (workbench-slides--read-saved file))))
      (when (and page (not resume))
        (user-error "Presentation changed. Press h and reopen the deck"))
      ;; Mouse point can be deep inside a row.  Always leave at its start,
      ;; just as j/k do, before Evil restores the window on return.
      (beginning-of-line)
      (unless (equal file workbench-slide-library--deck)
        (workbench-slide-library--forget-outline))
      (setq workbench-slide-library--deck file)
      (let ((right (workbench-slide-library--preview-window viewer)))
        (when (or right (not browse))
          ;; A full-width viewer replaces the library window.  Save the
          ;; logical row before any asynchronous redraw can reset point.
          (set-frame-parameter nil 'workbench-slides-from-library
                               (if right t (workbench-slide-library--selection))))
        (unless browse
          ;; The post-command hook runs in the viewer.  Remove the keyboard
          ;; cursor's old highlight before a click hands focus to that window.
          (when (bound-and-true-p hl-line-mode) (hl-line-unhighlight))
          (if right (select-window right) (switch-to-buffer viewer)))
        (with-current-buffer viewer
          (unless (derived-mode-p 'workbench-slides-mode) (workbench-slides-mode))
          (setq workbench-slides--library owner)
          (add-hook 'kill-buffer-hook #'workbench-slide-library--detach nil t)
          (add-hook 'change-major-mode-hook #'workbench-slide-library--detach nil t)
          (cond (pending (workbench-slides--render))
                (resume (workbench-slides--go (or page workbench-slides--index)))
                (deck (workbench-slides--install deck)
                      (workbench-slides--render))
                (t (workbench-slides--import file))))))))

(defun workbench-slide-library--fold-folder (path)
  "Toggle PATH without losing the state of nested branches."
  (if (gethash path workbench-slide-library--expanded)
      (remhash path workbench-slide-library--expanded)
    (puthash path t workbench-slide-library--expanded))
  (workbench-slide-library--render path))

(defun workbench-slide-library-open ()
  "Toggle a folder or open a presentation at the selected page."
  (interactive)
  (let ((row (workbench-slide-library--at-point)))
    (unless row (user-error "Select a folder, deck or slide first"))
    (if (eq 'folder (plist-get row :kind))
        (workbench-slide-library--fold-folder (plist-get row :path))
      (workbench-slide-library--visit row))))

(defun workbench-slide-library-toggle ()
  "Expand a folder or file in place.  Fold it again without losing the page."
  (interactive)
  (let* ((row (workbench-slide-library--at-point)) (path (plist-get row :path)))
    (cond ((or (null row) (plist-get row :kind)) (workbench-slide-library-open))
          ((equal path workbench-slide-library--deck) (workbench-slide-library--fold-deck))
          (t (workbench-slide-library--visit row t)))))

(defun workbench-slide-library-right ()
  "Expand, move to the first child or show the current slide."
  (interactive)
  (let* ((row (workbench-slide-library--at-point)) (path (plist-get row :path)))
    (if (or (gethash path workbench-slide-library--expanded)
            (and (not (plist-get row :kind)) (equal path workbench-slide-library--deck)
                 workbench-slide-library--pages))
        (workbench-slide-library-next)
      (if (and workbench-slide-library--notice (equal path workbench-slide-library--deck))
          (workbench-slide-library--visit row t)
        (workbench-slide-library-toggle)))))

(defun workbench-slide-library-left ()
  "Fold an open node or go to the parent, including across page breaks."
  (interactive)
  (let* ((row (workbench-slide-library--at-point)) (path (plist-get row :path)))
    (cond ((plist-get row :page) (workbench-slide-library--render path))
          ((and path (or (gethash path workbench-slide-library--expanded)
                         (equal path workbench-slide-library--deck)))
           (workbench-slide-library-toggle))
          ((and path (> (or (plist-get row :depth) 0) 0))
           (workbench-slide-library--render (car (workbench-slide-library--ancestors path)))))))

(defun workbench-slide-library-click (event)
  "Use a single click to open a row, or its disclosure arrow to toggle."
  (interactive "e")
  (mouse-set-point event)
  (when (workbench-slide-library--at-point)
    (if (get-text-property (point) 'slide-library-toggle)
        (workbench-slide-library-toggle)
      (workbench-slide-library-open))))

(provide 'workbench-slides-library-preview)
;;; slides-library-preview.el ends here
