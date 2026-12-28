;;; knot-slides.el --- Explicit saved-note previews -*- lexical-binding: t; -*-

(require 'workbench-knot-types
         (expand-file-name "knot-types" (file-name-directory (macroexp-file-name))))
(require 'subr-x)
(declare-function workbench-knot--configuration "knot-config")
(declare-function workbench-knot--active-p "knot-data")
(declare-function workbench-knot--node "knot-data")
(declare-function workbench-knot--get "knot-data")
(declare-function workbench-slides-read-text "slides-source")
(declare-function workbench-slides-preview "slides-viewer")
(defvar workbench-knot-reader-mode)
(defvar workbench-knot--owner)
(defvar workbench-knot--note-id)
(defvar workbench-knot--revision)
(defvar workbench-knot--format)
(defvar workbench-knot--historical)
(defvar workbench-knot--missing)
(defvar workbench-knot--conflict)
(defvar workbench-knot--writing)
(defvar workbench-knot--save-error)

(defun workbench-knot--preview-body (session note revision)
  "Return verified text only while this reader still shows NOTE at REVISION."
  (unless (and workbench-knot-reader-mode
               (eq session workbench-knot--owner)
               (workbench-knot--active-p session)
               (equal (workbench-knot--config session) (workbench-knot--configuration))
               (equal note workbench-knot--note-id)
               (stringp revision) (not (string-empty-p revision))
               (equal revision workbench-knot--revision)
               (not (or (buffer-modified-p) workbench-knot--historical workbench-knot--missing
                        workbench-knot--conflict workbench-knot--writing workbench-knot--save-error)))
    (user-error "Preview needs a saved, current KNOT note. Save or reconcile first"))
  (when (or (workbench-knot--stale session) (workbench-knot--reader session)
            (workbench-knot--pending session) (workbench-knot--writer session)
            (workbench-knot--debounce session))
    (user-error "Wait for a successful KNOT refresh before previewing"))
  (let* ((node (and note (workbench-knot--node session note)))
         (source (workbench-knot--get session "sources" revision))
         (body (and source (gethash "body" source)))
         (text (and body (workbench-knot--get session "bodies" body))))
    (unless (and node (equal "note" (gethash "type" node))
                 (equal revision (gethash "revision" node))
                 (stringp text) (equal note (gethash "note" source))
                 (equal workbench-knot--format (gethash "format" source))
                 (save-restriction
                   (widen)
                   (equal text (buffer-substring-no-properties (point-min) (point-max)))))
      (user-error "KNOT revision changed or unavailable. Refresh the reader first"))
    text))

(defun workbench-knot-preview-slides ()
  "Preview only the public slides in the saved Org or Markdown revision."
  (interactive)
  (unless (bound-and-true-p workbench-knot-reader-mode)
    (user-error "Open a saved KNOT note first"))
  (let* ((reader (current-buffer))
         (session workbench-knot--owner)
         (note workbench-knot--note-id)
         (revision workbench-knot--revision)
         (text (workbench-knot--preview-body session note revision))
         (deck (workbench-slides-read-text workbench-knot--format text
                                          (gethash "title" (workbench-knot--node session note))))
         (pages (length (plist-get deck :slides)))
         (label (concat "KNOT " (substring revision (max 0 (- (length revision) 10)))))
         (check (lambda ()
                  (unless (buffer-live-p reader) (user-error "The KNOT reader was closed"))
                  (with-current-buffer reader
                    (workbench-knot--preview-body session note revision))
                  t)))
    (unless (yes-or-no-p (format "Preview saved revision %s · %d public slide%s? "
                                 label pages (if (= pages 1) "" "s")))
      (user-error "Preview cancelled"))
    (funcall check)
    (workbench-slides-preview deck label check 'workbench-knot-reader-detach-hook)))

(provide 'workbench-knot-slides)
;;; knot-slides.el ends here
