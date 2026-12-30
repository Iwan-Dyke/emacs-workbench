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
(require 'workbench-slides-viewer
         (expand-file-name "slides-viewer" (file-name-directory (macroexp-file-name))))
(declare-function hl-line-unhighlight "hl-line")
(defvar-local workbench-slides--library nil "Library observing this viewer, if any.")
;; Doom saves/restores writable window states when switching workspaces.
;; Only the boolean marker travels with the window, never a file path.
(add-to-list 'window-persistent-parameters '(workbench-slide-preview . writable))

(defun workbench-slide-library--forget-outline (&optional next-deck)
  "Release thumbnails and clear the previous outline before NEXT-DECK."
  (workbench-slide-thumbnails--reset)
  (workbench-slide-library--set-outline next-deck))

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
                               ((equal pending workbench-slide-library--deck) "Opening presentation…")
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
                    (workbench-slide-library--set-outline workbench-slide-library--deck
                                                         current page notice))
                (workbench-slide-library--forget-outline))
              (workbench-slide-library--render)))))))))

(defun workbench-slide-library--detach ()
  (remove-hook 'workbench-slides--after-render-hook #'workbench-slide-library--sync t)
  (workbench-slide-library--sync t)
  (setq workbench-slides--library nil))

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

(defun workbench-slide-library--preview-window (viewer)
  "Reuse our preview, or split only if both panes will be usable."
  (or (cdr (workbench-slide-library--pair))
      (let* ((width (window-body-width))
             (tree (min 46 (floor (* 0.32 width)))))
        ;; A fixed column split can lose Canvas at small font sizes. Reserve
        ;; the viewer's actual pixel budget before spending columns on the tree.
        (when (workbench-view-graphics-p)
          (setq tree (min tree (/ (- (workbench-slides--body-width (selected-window))
                                     workbench-slides--minimum-page-width)
                                  (frame-char-width)))))
        (when (and (>= width 106) (>= tree 28)
                   (not (window-dedicated-p)) (not (window-parameter nil 'window-side)))
          (when-let* ((right (ignore-errors (split-window nil tree 'right))))
            (set-window-buffer right viewer)
            (set-window-parameter right 'workbench-slide-preview t)
            right)))))

(defun workbench-slide-library--local-row-p (row)
  "Recheck the scanned path before a manual or automatic preview."
  (let ((file (plist-get row :path)))
    (and file (not (file-remote-p file)) (equal (file-truename file) file)
         (file-in-directory-p file (plist-get row :root))
         (file-regular-p file) (file-readable-p file))))

(defun workbench-slide-library--reconcile-preview (&optional export)
  "Refresh an unfolded deck while browsing. Never change a live presentation.
EXPORT carries the selected PNG folder's revision, even on a quiet scan."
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
                      (or (not (workbench-slides--resume-p file))
                          (and export (plist-get workbench-slides--deck :pages-id)
                               (equal (plist-get export :path)
                                      (plist-get (plist-get workbench-slides--deck :companion) :path))
                               (not (equal (plist-get export :id)
                                           (plist-get workbench-slides--deck :pages-id)))))))
             (with-current-buffer viewer (workbench-slides--retry-changed-p file))))
      (setq workbench-slide-library--notice
            (condition-case nil
                (with-current-buffer viewer
                  (cond
                   ((or (plist-get workbench-slides--deck :trusted) workbench-slides--panel
                        (not workbench-slides--controls)
                        (seq-some (lambda (win) (not (window-parameter win 'workbench-slide-preview)))
                                  (get-buffer-window-list viewer nil 'visible)))
                    "Deck changed. Press r in the viewer.")
                   ((or (not (workbench-slide-library--local-row-p row))
                        ;; Never parse a large replacement in a timer on the UI thread.
                        (and (not (or (workbench-slides--powerpoint-p file)
                                      (workbench-slides--pdf-p file)))
                             (> (plist-get row :size) (* 2 1024 1024))))
                    "Deck changed. Reopen to check it.")
                   (t (workbench-slides-reload)
                      (buffer-local-value 'workbench-slide-library--notice owner))))
              (error "Reload failed. Previous copy shown. r retry")))))))

(defun workbench-slide-library--visit (row &optional browse original)
  "Preview a deck or page ROW.  BROWSE keeps focus in the tree.
On narrow displays BROWSE loads the outline without replacing the tree.
Only an explicit request for ORIGINAL may offer a trusted render."
  (let ((file (plist-get row :path))
        (page (plist-get row :page))
        (owner (current-buffer)))
    (unless (condition-case nil (workbench-slide-library--local-row-p row) (file-error nil))
      ;; A sync can move a file after the scan. Don't leave another deck
      ;; beside the selection or retry an unchecked path from the viewer.
      (when file
        (workbench-slide-library--fold-deck)
        (setq workbench-slide-library--notice
              (concat "Unavailable · " (workbench-slides--file-label file) "    r refresh"))
        (workbench-slide-library--render file))
      (user-error "Location changed or unavailable. Press r to refresh"))
    (let* ((viewer (workbench-view-buffer workbench-slides--name 'workbench-slides-mode))
           (prepared (with-current-buffer viewer (workbench-slides--prepare-visit file page original))))
      ;; Mouse point can be deep inside a row.  Always leave at its start,
      ;; just as j/k do, before Evil restores the window on return.
      (beginning-of-line)
      (unless (equal file workbench-slide-library--deck)
        (workbench-slide-library--forget-outline file))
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
          (add-hook 'workbench-slides--after-render-hook #'workbench-slide-library--sync nil t)
          (add-hook 'kill-buffer-hook #'workbench-slide-library--detach nil t)
          (add-hook 'change-major-mode-hook #'workbench-slide-library--detach nil t)
          (workbench-slides--visit file prepared (and page (cons page (plist-get row :title)))
                                   original))))))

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

(defun workbench-slide-library-original ()
  "Request the selected presentation's full layout with one-time consent."
  (interactive)
  (let* ((row (workbench-slide-library--at-point)) (file (plist-get row :path)))
    (unless (and file (not (eq (plist-get row :kind) 'folder)))
      (user-error "Choose a deck or one of its slides"))
    (cond ((workbench-slides--markdown-p file) (workbench-view-check-graphics))
          ((workbench-slides--powerpoint-p file)
           (unless (workbench-slides--companion file) (workbench-slides--check-original)))
          (t (user-error "Choose a Slidev or PowerPoint deck")))
    (workbench-slide-library--visit row nil t)))

(defun workbench-slide-library-toggle ()
  "Expand a folder or file in place.  Fold it again without losing the page."
  (interactive)
  (let* ((row (workbench-slide-library--at-point)) (path (plist-get row :path)))
    (cond ((or (null row) (plist-get row :kind)) (workbench-slide-library-open))
          ((equal path workbench-slide-library--deck) (workbench-slide-library--fold-deck))
          (t (workbench-slide-library--visit row t)))))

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
