;;; knot-reader.el --- Native text and immutable evidence -*- lexical-binding: t; -*-

(require 'workbench-display
         (expand-file-name "../tools/display" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-types
         (expand-file-name "knot-types" (file-name-directory (macroexp-file-name))))
(declare-function workbench-knot-preview-slides "knot-slides")

(declare-function workbench-knot--configuration "knot-config")
(declare-function workbench-knot--reader-back "knot-context")
(declare-function workbench-knot--reader-layout "knot-context")
(declare-function workbench-knot--short-revision "knot-context")
(declare-function workbench-knot--active-p "knot-data")
(declare-function workbench-knot--changed "knot-data")
(declare-function workbench-knot--get "knot-data")
(declare-function workbench-knot--node "knot-data")
(declare-function workbench-knot--request "knot-data")
(declare-function workbench-knot--freeze "knot-physics")
(declare-function workbench-knot--header-button "knot-tabs")
(declare-function workbench-knot--save-place "knot-tabs")
(declare-function workbench-knot--tabs "knot-tabs")
(declare-function workbench-knot--status "knot-ui")
(declare-function workbench-knot--title "knot-labels")

(defvar workbench-knot--current)
(defvar workbench-knot--owner)
(defvar workbench-knot--reading-faces)

(declare-function org-id-uuid "org-macs")
(declare-function markdown-mode "ext:markdown-mode")
(autoload 'workbench-knot-preview-slides
  (expand-file-name "knot-slides" (file-name-directory load-file-name)) nil t)
(defvar workbench-slides-buffer-preview-function)

(defvar-local workbench-knot--note-id nil)
(defvar-local workbench-knot--revision nil)
(defvar-local workbench-knot--historical nil)

(define-minor-mode workbench-knot-reader-mode
  "Return to the previous KNOT tab with C-c C-g. Never visit source files."
  :lighter " KNOT"
  :keymap (let ((map (make-sparse-keymap)))
            (define-key map (kbd "C-c C-g") #'workbench-knot-return)
            (define-key map (kbd "C-c C-s") #'workbench-knot-save)
            (define-key map (kbd "C-c C-r") #'workbench-knot-reconcile)
            (define-key map (kbd "C-c C-p") #'workbench-knot-preview-slides)
            (define-key map [remap save-buffer] #'workbench-knot-save)
            (define-key map [remap evil-write] #'workbench-knot-save)
            map)
  (setq-local workbench-slides-buffer-preview-function
              (and workbench-knot-reader-mode #'workbench-knot-preview-slides)))

(defvar-local workbench-knot--title-draft nil)
(defvar-local workbench-knot--format nil)
(defvar-local workbench-knot--editable nil)
(defvar-local workbench-knot--conflict nil)
(defvar-local workbench-knot--writing nil)
(defvar-local workbench-knot--save-error nil)
(defvar-local workbench-knot--draft-config nil)
(defvar-local workbench-knot--missing nil)

(defun workbench-knot--attach-drafts (s)
  "A kept draft can rejoin only its original profile and canonical dataset."
  (dolist (b (buffer-list))
    (with-current-buffer b
      (when (and workbench-knot-reader-mode (not workbench-knot--owner)
                 workbench-knot--editable
                 (equal workbench-knot--draft-config (workbench-knot--config s)))
        (setq workbench-knot--owner s)))))

(defvar workbench-knot-reader-detach-hook nil
  "Buffer-local cleanup for temporary views of a KNOT reader.")

(defun workbench-knot--release-readers (s)
  (dolist (b (buffer-list))
    ;; Detaching a reader can remove its preview from this same buffer list.
    (when (buffer-live-p b)
      (with-current-buffer b
        (when (and workbench-knot-reader-mode (eq workbench-knot--owner s))
          (setq workbench-knot--owner nil)
          (run-hooks 'workbench-knot-reader-detach-hook)
          (unless (buffer-modified-p) (kill-buffer b)))))))

(defun workbench-knot--check-exit ()
  (or (not (seq-some
            (lambda (b) (with-current-buffer b
                          (and workbench-knot-reader-mode workbench-knot--editable
                               (or workbench-knot--writing (buffer-modified-p)))))
            (buffer-list)))
      (yes-or-no-p "KNOT has unsaved drafts or pending writes. Exit anyway? ")))

(add-hook 'kill-emacs-query-functions #'workbench-knot--check-exit)

(defun workbench-knot--guard-draft ()
  (cond (workbench-knot--writing (message "KNOT save pending") nil)
        ((and workbench-knot--editable (buffer-modified-p))
         (yes-or-no-p "Discard unsaved KNOT draft? "))
        (t t)))

(defun workbench-knot--editor (s id format)
  (pcase format
    ("org" (org-mode))
    ("markdown" (if (require 'markdown-mode nil t) (markdown-mode) (text-mode)))
    (_ (text-mode)))
  (workbench-knot-reader-mode 1)
  (setq-local workbench-knot--owner s workbench-knot--note-id id
              workbench-knot--format format workbench-knot--draft-config (workbench-knot--config s)
              header-line-format '(:eval (workbench-knot--reader-header))
              ;; The Workbench stop/restart guard checks buffer-offer-save
              ;; for non-file buffers. Never let it drop a modified draft.
              require-final-newline nil buffer-offer-save t
              buffer-auto-save-file-name nil
              write-contents-functions '(workbench-knot-save))
  (add-hook 'kill-buffer-query-functions #'workbench-knot--guard-draft nil t))

(defun workbench-knot-new ()
  (interactive)
  (let* ((s workbench-knot--current)
         (history-add-new-input nil)
         (title (string-trim (read-string "Title  " nil t)))
         (format (completing-read "Format  " '("markdown" "org") nil t nil t "markdown")))
    ;; org-id-uuid in org-macs calls org-time-convert-to-list.  A cold KNOT
    ;; session no longer inherits this dependency from an open Org Agenda.
    (require 'org-macs)
    (require 'org-compat)
    (workbench-knot--save-place s)
    (delete-other-windows)
    (switch-to-buffer (generate-new-buffer "*KNOT draft*"))
    (workbench-knot--editor s (concat "urn:knot:note:" (org-id-uuid)) format)
    (setq workbench-knot--editable t workbench-knot--title-draft (unless (string-empty-p title) title))
    (set-buffer-modified-p t)))

(defun workbench-knot-drafts ()
  "Resume a modified buffer belonging to this session, including a new note."
  (interactive)
  (let* ((s workbench-knot--current)
         (drafts
          (cl-loop for b in (buffer-list)
                   when (with-current-buffer b
                          (and (eq workbench-knot--owner s) workbench-knot-reader-mode
                               workbench-knot--editable (buffer-modified-p)))
                   collect (with-current-buffer b
                             (cons (or workbench-knot--title-draft
                                       (when (workbench-knot--node s workbench-knot--note-id)
                                         (workbench-knot--title s workbench-knot--note-id))
                                       (buffer-name)) b))))
         (buffer (workbench-view-choose-private "Draft  " drafts)))
    (workbench-knot--save-place s)
    (delete-other-windows)
    (switch-to-buffer buffer)
    (when workbench-knot--conflict (workbench-knot--show-conflict s workbench-knot--conflict))))

(defun workbench-knot--show-conflict (s latest)
  "Retain the exact draft and show a separate read-only head for reconciliation."
  (let* ((revision (gethash "revision" latest))
         (b (or (workbench-knot--find-reader s revision t)
                (generate-new-buffer "*KNOT newer revision*"))))
    (setq workbench-knot--conflict latest)
    (unless (buffer-local-value 'workbench-knot-reader-mode b)
      (with-current-buffer b
        (workbench-knot--editor s revision (gethash "format" latest))
        (setq workbench-knot--historical t workbench-knot--revision revision)
        (insert (gethash "body" latest))
        (goto-char 1)
        (set-buffer-modified-p nil)
        (setq buffer-read-only t)))
    (when-let* ((window (get-buffer-window (current-buffer) t)))
      (with-selected-window window
        (let ((other (or (split-window-sensibly window) (ignore-errors (split-window window)))))
          (if other (set-window-buffer other b) (display-buffer b)))))
    (message "KNOT conflict. Compare the newer revision. C-c C-r after reconciling")))

(defun workbench-knot-reconcile ()
  (interactive)
  (unless workbench-knot--conflict (user-error "No conflicting revision"))
  (when (yes-or-no-p "Use the displayed newer revision as base for the reconciled draft? ")
    (setq workbench-knot--revision (gethash "revision" workbench-knot--conflict)
          workbench-knot--conflict nil)
    (set-buffer-modified-p t)
    (message "Reconciled draft ready for explicit save")))

(defun workbench-knot--record-save (tick)
  "Make only this acknowledged edit a clean undo checkpoint.
Emacs uses the visited time to recognise old clean entries during undo.
These notes have no backing file, so give each receipt a distinct local
time token.  Never touch the timestamp of a file the user has visited."
  (unless buffer-file-name
    (set-visited-file-modtime
     (time-convert (time-add (visited-file-modtime) 1) 'list)))
  ;; Undo can have returned to the old clean checkpoint during the save.
  (set-buffer-modified-p (/= (buffer-chars-modified-tick) tick)))

(defun workbench-knot--saved (s b tick proc reply)
  (when (eq proc (workbench-knot--writer s))
    (setf (workbench-knot--writer s) nil)
    (when (buffer-live-p b)
      (with-current-buffer b
        (setq workbench-knot--writing nil)
        (cond
         ((and reply (equal (gethash "state" reply) "saved")
               (equal workbench-knot--note-id (gethash "note" reply))
               (stringp (gethash "revision" reply)))
          (setq workbench-knot--revision (gethash "revision" reply))
          (when (string-prefix-p "*KNOT draft*" (buffer-name)) (rename-buffer "*KNOT note*" t))
          (workbench-knot--record-save tick)
          (message "KNOT saved%s" (if (buffer-modified-p) " · further edits pending" "")))
         ((and reply (equal (gethash "state" reply) "conflict"))
          (workbench-knot--show-conflict s (gethash "current" reply)))
         (t (setq workbench-knot--save-error
                  (or (and reply (gethash "error" reply)) "Save uncertain. Check Library"))
            (message "KNOT · %s · draft kept" workbench-knot--save-error)))))
    (workbench-knot--changed s)
    (force-mode-line-update t)))

(defun workbench-knot-save ()
  "Save the entire body, never a narrowed region. A receipt clears only that edit."
  (interactive)
  (let ((s workbench-knot--owner) (b (current-buffer)) (tick (buffer-chars-modified-tick)))
    (unless (and (workbench-knot--active-p s)
                 (equal workbench-knot--draft-config (workbench-knot--configuration))
                 workbench-knot--editable (not workbench-knot--historical))
      (user-error "No editable ordinary note in the active KNOT dataset"))
    (when (or workbench-knot--missing (not (workbench-knot--model s)))
      (user-error "No current validated KNOT head"))
    (when (workbench-knot--writer s) (user-error "A KNOT save is pending"))
    (when workbench-knot--conflict (user-error "Compare and reconcile first with C-c C-r"))
    (when (workbench-knot--stale s) (user-error "Refresh stale KNOT data before saving"))
    (setq workbench-knot--save-error nil)
    (save-restriction
      (widen)
      (workbench-knot--request
       s (list :op (if workbench-knot--revision "save" "create")
               :note workbench-knot--note-id :expected workbench-knot--revision
               :title workbench-knot--title-draft :format workbench-knot--format
               :body (buffer-substring-no-properties (point-min) (point-max)))
       (lambda (proc)
         (setf (workbench-knot--writer s) proc)
         (with-current-buffer b (setq workbench-knot--writing t)))
       (lambda (proc reply) (workbench-knot--saved s b tick proc reply))))
    (force-mode-line-update t)
    t))

(defun workbench-knot--find-reader (s id historical)
  (seq-find (lambda (b)
              (and (eq s (buffer-local-value 'workbench-knot--owner b))
                   (equal historical (buffer-local-value 'workbench-knot--historical b))
                   (equal id (buffer-local-value 'workbench-knot--note-id b))
                   (buffer-local-value 'workbench-knot-reader-mode b)))
            (buffer-list)))

(defun workbench-knot--populate (s b id revision historical)
  (let* ((source (workbench-knot--get s "sources" revision))
         (text (and source (workbench-knot--get s "bodies" (gethash "body" source)))))
    (unless (stringp text) (user-error "Exact revision unavailable"))
    (with-current-buffer b
      (let ((inhibit-read-only t) (pos (point))
            (starts (mapcar (lambda (w) (cons w (window-start w))) (get-buffer-window-list b nil t))))
        (unless (and workbench-knot-reader-mode
                     (equal workbench-knot--format (gethash "format" source)))
          (workbench-knot--editor s id (gethash "format" source)))
        (setq workbench-knot--historical historical workbench-knot--revision revision
              workbench-knot--editable (not (or historical (gethash "derivation" source))))
        (save-restriction
          (widen)
          (let ((buffer-undo-list t)) (erase-buffer) (insert text))
          (setq buffer-undo-list nil)
          (goto-char (min pos (point-max)))
          (dolist (entry starts) (set-window-start (car entry) (min (cdr entry) (point-max)) t)))
        (set-buffer-modified-p nil)
        (setq buffer-read-only (not workbench-knot--editable))))))

(defun workbench-knot--reader-header ()
  (let ((s workbench-knot--owner))
    (list (if (workbench-knot--active-p s)
              (workbench-knot--tabs t)
            (list "  KNOT   " (workbench-knot--status s)))
          (when (and (> (window-total-width) 83) (workbench-knot--active-p s)
                     workbench-knot--revision (not workbench-knot--conflict))
            (workbench-knot--header-button
             (if workbench-knot--reading-faces "Full width" "Reading view") 'reading))
          (cond (workbench-knot--historical "   PINNED   ")
                (workbench-knot--missing (propertize "   MISSING HEAD   " 'face 'error))
                (workbench-knot--conflict (workbench-knot--header-button "Conflict · Reconcile" 'reconcile))
                (workbench-knot--save-error (propertize workbench-knot--save-error 'face 'error))
                (workbench-knot--writing "   Saving…   ")
                (workbench-knot--editable (workbench-knot--header-button
                                          (if (buffer-modified-p) "Save changes" "Save") 'save t))
                (t "   CURATED   "))
          (when (and (workbench-knot--active-p s)
                     (not (or workbench-knot--historical workbench-knot--conflict))
                     (workbench-knot--node s workbench-knot--note-id)
                     (not (seq-some (lambda (w) (eq (buffer-local-value 'workbench-knot--role
                                                                       (window-buffer w)) 'context))
                                    (window-list nil 'no-minibuffer))))
            (workbench-knot--header-button "Show in graph" (list 'show workbench-knot--note-id)))
          "  " (workbench-knot--short-revision workbench-knot--revision))))

(defun workbench-knot--sync-readers (s)
  (dolist (b (buffer-list))
    (with-current-buffer b
      (when (and workbench-knot-reader-mode (eq workbench-knot--owner s)
                 (not workbench-knot--historical) (not workbench-knot--writing)
                 workbench-knot--revision)
        (let* ((node (workbench-knot--node s workbench-knot--note-id))
               (head (and node (gethash "revision" node))))
          (setq workbench-knot--missing (null head))
          (when (and head (not workbench-knot--conflict) (not (buffer-modified-p))
                     (not (equal head workbench-knot--revision)))
            (workbench-knot--populate s b workbench-knot--note-id head nil)))))))

(defun workbench-knot--read (s id &optional pin)
  "Open exactly PIN's revision, or the native note ID at its current head."
  (let* ((revision (if pin (gethash "revision" pin) (gethash "revision" (workbench-knot--node s id))))
         (source (and revision (workbench-knot--get s "sources" revision)))
         (key (if pin revision id)))
    (unless source (user-error "No verified source available"))
    (let ((b (or (workbench-knot--find-reader s key (and pin t))
                 (generate-new-buffer (if pin "*KNOT pinned*" "*KNOT note*")))))
      (unless (buffer-local-value 'workbench-knot-reader-mode b)
        (workbench-knot--populate s b key revision (and pin t)))
      (workbench-knot--freeze s)
      (workbench-knot--save-place s)
      (workbench-knot--reader-layout s b)
      (when pin
        (widen)
        (let* ((locator (gethash "locator" pin))
               (offset (or (gethash "character_offset" pin)
                           (and locator (gethash "characterOffset" locator))))
               (quote (gethash "quote" pin)))
          (remove-overlays (point-min) (point-max) 'workbench-knot-pin t)
          (goto-char (point-min))
          (cond (offset (forward-char (if (stringp offset) (string-to-number offset) offset)))
                ((and locator (gethash "startLine" locator))
                 (forward-line (1- (string-to-number (format "%s" (gethash "startLine" locator)))))))
          (when (and quote (not (looking-at-p (regexp-quote quote)))
                     (search-forward quote nil t))
            (goto-char (match-beginning 0)))
          (when (and quote (looking-at-p (regexp-quote quote)))
            (let ((ov (make-overlay (point) (+ (point) (length quote)))))
              (overlay-put ov 'workbench-knot-pin t)
              (overlay-put ov 'face 'highlight))))))))

(defun workbench-knot-return ()
  (interactive)
  (let ((s workbench-knot--owner))
    (unless (workbench-knot--active-p s) (user-error "Reopen KNOT for this profile"))
    (+workspace-switch (workbench-knot--name s) t)
    (workbench-knot--reader-back s)))
