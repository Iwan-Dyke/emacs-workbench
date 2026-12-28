;;; chiasmus.el --- Workspace-local code explorer -*- lexical-binding: t; -*-

(require 'workbench-popup)
(require 'workbench-trace-source
         (expand-file-name "trace-source" (file-name-directory (macroexp-file-name))))
(require 'workbench-chiasmus-model
         (expand-file-name "chiasmus-model" (file-name-directory (macroexp-file-name))))
(require 'workbench-chiasmus-view
         (expand-file-name "chiasmus-view" (file-name-directory (macroexp-file-name))))
(require 'thingatpt)
(require 'xref)
(declare-function +workspace-current "ext:workspaces")
(declare-function workbench--workspace-directory "../system/core")
(declare-function workbench-repos--path-at-point "repos-render")
(declare-function workbench-canvas-watch "../tools/canvas-ui")
(declare-function workbench-view--cancel-resize "../tools/display")
(defvar workbench--dashboard-directory)

;; Like the terminal popup, use one saved layout per frame and workspace.
;; A hidden popup keeps the graph and selection, never a worker or bitmap.
(defvar workbench-chiasmus--layouts (make-hash-table :test 'equal))
(defvar workbench-chiasmus--buffers (make-hash-table :test 'equal))
(defvar-local workbench-chiasmus--key nil)
(defvar-local workbench-chiasmus--origin nil)
(defvar-local workbench-chiasmus--scope nil)
(defvar-local workbench-chiasmus--anchor nil)
(defvar-local workbench-chiasmus--policy nil)
(defvar-local workbench-chiasmus--started nil)
(defvar-local workbench-chiasmus--page nil)
(defvar-local workbench-chiasmus--previous nil)
(defvar-local workbench-chiasmus--notice nil)
(defvar-local workbench-chiasmus--text nil)

(defun workbench-chiasmus--context ()
  "Resolve the requested checkout or saved source, without starting services."
  (condition-case nil
      (let ((directory
             (cond ((derived-mode-p 'workbench-repos-mode)
                    (or (workbench-repos--path-at-point) (user-error "Choose a repository first")))
                   ((derived-mode-p 'workbench-project-dashboard-mode) workbench--dashboard-directory)
                   ((derived-mode-p 'dired-mode) default-directory)
                   ((and (not buffer-file-name) (derived-mode-p 'vterm-mode))
                    (workbench--workspace-directory)))))
        (if directory
            (cons (workbench-context--directory-scope directory) nil)
          (let* ((scope (workbench-context--scope))
                 (editor (workbench-context--editor))
                 (path (or (workbench-context--path editor scope)
                           (user-error "Choose eligible local source inside this project")))
                 (relative (substring path (length (workbench-trace-source-path scope "")))))
            (workbench-trace-source-file scope relative)
            (with-selected-window editor
              (list scope :file relative :line (line-number-at-pos nil t)
                    :name (thing-at-point 'symbol t))))))
    (workbench-context-unavailable
     (user-error "Open a project, select a repository or visit tracked source first"))))

(defun workbench-chiasmus--owner-p ()
  (and workbench-chiasmus--scope
       (workbench-context--profile-p workbench-chiasmus--scope)
       (eq (selected-frame) (workbench-context--scope-frame workbench-chiasmus--scope))
       (eq (+workspace-current) (workbench-context--scope-workspace workbench-chiasmus--scope))
       (eq (gethash (workbench-popup-key) workbench-chiasmus--buffers) (current-buffer))))

(defun workbench-chiasmus--require-owner ()
  (unless (and (workbench-chiasmus--owner-p) (eq (window-buffer) (current-buffer)))
    (user-error "Reopen Chiasmus in the original workspace")))

(defun workbench-chiasmus--status (graph)
  "Describe live edits without reading their contents."
  (let ((root (workbench-context--scope-root workbench-chiasmus--scope)) dirty saved)
    (dolist (buffer (buffer-list))
      (when-let* ((path (buffer-local-value 'buffer-file-name buffer))
                  ((string-prefix-p root path))
                  ((workbench-graph-find graph (substring path (length root)))))
        (if (buffer-modified-p buffer) (setq dirty t)
          (when (time-less-p workbench-chiasmus--started (with-current-buffer buffer (visited-file-modtime)))
            (setq saved t)))))
    (cond (saved "Saved changes · g refresh") (dirty "Unsaved edits excluded"))))

(defun workbench-chiasmus--preview (item)
  "Read a few saved lines of ITEM without visiting the file or running modes."
  (condition-case nil
      (let* ((line (or (plist-get item :line) 1))
             (end (or (plist-get item :end) 0))
             (file (workbench-trace-source-file
                    workbench-chiasmus--scope (plist-get item :file) workbench-chiasmus--started)))
        (with-temp-buffer
          (set-buffer-multibyte nil)
          (insert-file-contents-literally file nil 0 2000000)
          (workbench-trace--line line)
          (cl-loop for n from line below (+ line 9) until (or (eobp) (and (> end 0) (> n end)))
                   collect (let* ((stop (min (line-end-position) (+ (point) 600)))
                                  (s (decode-coding-string (buffer-substring (point) stop) 'utf-8)))
                             (replace-regexp-in-string "[[:cntrl:]]" " " s))
                   do (forward-line 1))))
    (error nil)))

(defun workbench-chiasmus--redraw ()
  "Paint only a live owner's window. Never start a graph job here."
  (when-let* ((scope workbench-chiasmus--scope)
              (frame (workbench-context--scope-frame scope))
              ((frame-live-p frame))
              (window (get-buffer-window (current-buffer) frame)))
    (with-selected-window window
      (when (workbench-chiasmus--owner-p)
        (unless (equal workbench-chiasmus--policy workbench-context-exclude-regexp)
          (setq workbench-chiasmus--page nil workbench-chiasmus--notice
                "Project exclusions changed. Refresh with g"))
        (let* ((page workbench-chiasmus--page)
               (graph (plist-get page :graph))
               (preview (and (memq (plist-get page :level) '(file function impact))
                             (plist-get page :choice))))
          (workbench-graph-display
           window workbench-chiasmus--text workbench-chiasmus--notice
           (when page
             (append (list :project (file-name-nondirectory (directory-file-name default-directory))
                           :status (workbench-chiasmus--status graph)
                           :lines (and preview (workbench-chiasmus--preview preview)))
                     page))))))))

(defun workbench-chiasmus--select (level focus &optional step section)
  (let ((graph (plist-get workbench-chiasmus--page :graph)))
    (when (and (memq level '(function impact)) (not (nth 2 focus))
               (or (eq level 'function) (memq workbench-chiasmus--previous '(file function))))
      (user-error "No definitions mapped in this file"))
    (setq workbench-chiasmus--page
          (workbench-graph-page graph focus level workbench-chiasmus--previous step
                                (or section (plist-get workbench-chiasmus--page :section))))
    (workbench-chiasmus--redraw)))

(defun workbench-chiasmus--restore (graph old)
  "Rebind the selection to GRAPH by saved location, never by a stale node ID."
  (cl-labels ((locate (item)
                (when item
                  (workbench-graph-locate graph (plist-get item :file)
                                          (plist-get item :name) (plist-get item :line)))))
    (let* ((anchor (locate workbench-chiasmus--anchor))
           (trail (plist-get old :focus))
           (picked (or (locate (or (nth 2 trail) (cadr trail))) anchor))
           (level (cond ((not picked) 'repo)
                        ((and old (plist-get picked :line)) (plist-get old :level))
                        ((memq (plist-get old :level) '(repo folder)) (plist-get old :level))
                        ((plist-get picked :line) 'function)
                        (t 'file))))
      (setq workbench-chiasmus--notice nil
            workbench-chiasmus--page (list :graph graph))
      (workbench-chiasmus--select level (workbench-graph-focus graph picked)
                                  (locate (plist-get old :choice)) (plist-get old :section)))))

(defun workbench-chiasmus--result (status text old)
  (let ((graph (when (eq status 0)
                 (condition-case nil
                     (workbench-graph-read text (plist-get workbench-chiasmus--anchor :file))
                   (error nil)))))
    (if graph (workbench-chiasmus--restore graph old)
      (setq workbench-chiasmus--notice
            (pcase status
              ('timeout "Analysis timed out. Open a smaller package from Dired")
              ('limit "Map too large. Open a smaller package from Dired")
              ('exclusions "Could not check project exclusions. Refresh with g")
              (0 "Incomplete map. Check the installed Workbench version")
              (_ "Could not map saved code. Check tracked sources, package size and just setup-trace")))
      (workbench-chiasmus--redraw))))

(defun workbench/chiasmus-refresh ()
  "Rebuild this project map from disk, keeping the selected definition."
  (interactive)
  (workbench-chiasmus--require-owner)
  (workbench-trace-source-cancel)
  (let ((old workbench-chiasmus--page))
    (setq workbench-chiasmus--started (current-time)
          workbench-chiasmus--policy workbench-context-exclude-regexp
          workbench-chiasmus--page nil
          workbench-chiasmus--notice "Mapping saved files locally…")
    (workbench-chiasmus--redraw)
    (condition-case nil
        (workbench-trace-source-run
         workbench-chiasmus--scope (plist-get workbench-chiasmus--anchor :file)
         '("--explore") (lambda (status text) (workbench-chiasmus--result status text old)))
      (error (workbench-chiasmus--result 'failed "" nil)))))

(defun workbench-chiasmus--require-page ()
  (workbench-chiasmus--require-owner)
  (unless (and workbench-chiasmus--page
               (equal workbench-chiasmus--policy workbench-context-exclude-regexp))
    (user-error "Wait for a map or press g to refresh"))
  workbench-chiasmus--page)

(defun workbench-chiasmus--move (count)
  (let* ((page (workbench-chiasmus--require-page))
         (items (plist-get page :items))
         (level (plist-get page :level))
         (choice (and items (nth (mod (+ (plist-get page :index) count) (length items)) items))))
    (when choice
      (if (memq level '(function impact))
          (workbench-chiasmus--select level (plist-get page :focus) choice)
        (workbench-chiasmus--select level (workbench-graph-focus (plist-get page :graph) choice))))))

(defun workbench/chiasmus-next (count) (interactive "p") (workbench-chiasmus--move count))
(defun workbench/chiasmus-previous (count) (interactive "p") (workbench-chiasmus--move (- count)))

(defun workbench-chiasmus--level (to)
  (let* ((page (workbench-chiasmus--require-page))
         (from (plist-get page :level)))
    (when (eq to 'impact)
      (if (eq from 'impact) (setq to workbench-chiasmus--previous)
        (setq workbench-chiasmus--previous from)))
    (workbench-chiasmus--select to (plist-get page :focus))))

(defun workbench/chiasmus-up ()
  (interactive)
  (workbench-chiasmus--level
   (pcase (plist-get workbench-chiasmus--page :level)
     ('impact workbench-chiasmus--previous) ('function 'file) ('file 'folder) (_ 'repo))))

(defun workbench/chiasmus-down ()
  (interactive)
  (let* ((page (workbench-chiasmus--require-page))
         (choice (plist-get page :choice)))
    (if (and (memq (plist-get page :level) '(function impact))
             choice (not (eq choice (plist-get page :target))))
        (workbench-chiasmus--select 'function (workbench-graph-focus (plist-get page :graph) choice))
      (workbench-chiasmus--level
       (pcase (plist-get page :level) ('repo 'folder) ('folder 'file) ('file 'function) (_ 'impact))))))

(defun workbench/chiasmus-impact () (interactive) (workbench-chiasmus--level 'impact))

(defun workbench/chiasmus-section ()
  "Cycle through tests, direct and indirect callers and registered events."
  (interactive)
  (let* ((page (workbench-chiasmus--require-page))
         (current (plist-get page :section)))
    (if (not current) (workbench/chiasmus-impact)
      (let* ((sections (mapcar #'car workbench-graph-sections))
             (rest (cdr (memq current sections)))
             (next (seq-find (lambda (s) (or (eq s :tests) (plist-get (plist-get page :impact) s)))
                             (append rest sections))))
        (workbench-chiasmus--select 'impact (plist-get page :focus) nil next)))))

(defun workbench/chiasmus-find ()
  "Jump to a file or definition within the map. Keep source names out of history."
  (interactive)
  (let* ((page (workbench-chiasmus--require-page))
         (graph (plist-get page :graph))
         options)
    (dolist (dir (workbench-graph-folders graph))
      (dolist (file (workbench-graph-members graph dir))
        (push (cons (plist-get file :file) file) options)
        (dolist (node (workbench-graph-members graph file))
          (push (cons (concat (plist-get node :name) "  ·  " (workbench-graph-at node t)) node)
                options))))
    (let* ((name (completing-read "Find in map: " options nil t nil t))
           (item (cdr (assoc name options))))
      (when (and item (eq page (workbench-chiasmus--require-page)))
        (workbench-chiasmus--select (if (plist-get item :line) 'function 'file)
                                    (workbench-graph-focus graph item))))))

(defun workbench/chiasmus-toggle-text ()
  (interactive)
  (workbench-chiasmus--require-owner)
  (setq workbench-chiasmus--text (not workbench-chiasmus--text))
  (workbench-chiasmus--redraw))

(defun workbench-chiasmus--cleanup ()
  (workbench-trace-source-cancel)
  (workbench-view--cancel-resize)
  (when (eq (gethash workbench-chiasmus--key workbench-chiasmus--buffers) (current-buffer))
    (remhash workbench-chiasmus--key workbench-chiasmus--buffers)
    (remhash workbench-chiasmus--key workbench-chiasmus--layouts)))

(defun workbench-chiasmus--discard (owner)
  "Release the maps owned by a disappearing frame or perspective."
  (maphash
   (lambda (key buffer)
     (when (and (buffer-live-p buffer)
                (or (eq (car key) owner)
                    (eq (workbench-context--scope-workspace
                         (buffer-local-value 'workbench-chiasmus--scope buffer)) owner)))
       (kill-buffer buffer)))
   workbench-chiasmus--buffers))

(add-hook 'delete-frame-functions #'workbench-chiasmus--discard)
(add-hook 'persp-before-kill-functions #'workbench-chiasmus--discard)

(defun workbench/chiasmus-hide ()
  "Cancel a pending query, retaining completed navigation and the original layout."
  (interactive)
  (workbench-chiasmus--require-owner)
  (let ((origin workbench-chiasmus--origin))
    (workbench-trace-source-cancel)
    (workbench-view--cancel-resize)
    (workbench-graph-clear)
    (workbench-popup-hide workbench-chiasmus--layouts (current-buffer))
    (when (and (window-live-p origin) (eq (window-frame origin) (selected-frame)))
      (select-window origin))))

(defun workbench/chiasmus-open ()
  "Enter the selected group or return to the editor at a verified source line."
  (interactive)
  (let* ((page (workbench-chiasmus--require-page))
         (level (plist-get page :level))
         (item (or (plist-get page :choice)
                   (and (eq level 'file) (cadr (plist-get page :focus))))))
    (cond ((memq level '(repo folder)) (workbench/chiasmus-down))
          ((not item) (user-error "No location selected"))
          (t
           (pcase-let ((`(,buffer . ,position)
                        (workbench-trace-source-location
                         workbench-chiasmus--scope (plist-get item :file)
                         (or (plist-get item :line) 1) workbench-chiasmus--started
                         (lambda ()
                           (unless (eq page (workbench-chiasmus--require-page))
                             (user-error "Selection changed. Choose a location again"))))))
             (workbench/chiasmus-hide)
             (when (or (window-dedicated-p) (derived-mode-p 'vterm-mode))
               (select-window (workbench-popup-primary-window)))
             (xref-push-marker-stack)
             (switch-to-buffer buffer)
             (goto-char position))))))

(defun workbench/chiasmus-click (event)
  "Choose the level or source represented by EVENT."
  (interactive "e")
  (let* ((pos (event-start event))
         (window (posn-window pos)))
    (when (and (windowp window) (eq (window-buffer window) (current-buffer)))
      (let* ((page (workbench-chiasmus--require-page))
             (hit (workbench-graph-hit pos))
             (level (plist-get page :level)))
        (cond ((null hit) nil)
              ((eq hit 'hide) (workbench/chiasmus-hide))
              ((eq hit 'open) (workbench/chiasmus-open))
              ((symbolp hit) (workbench-chiasmus--level hit))
              ((and (memq level '(function impact)) (memq hit (plist-get page :items)))
               (workbench-chiasmus--select level (plist-get page :focus) hit))
              (t (workbench-chiasmus--select
                  (pcase (plist-get hit :kind)
                    ('folder 'repo) ('file 'folder) (_ (if (eq level 'file) 'file 'function)))
                  (workbench-graph-focus (plist-get page :graph) hit))))))))

(define-derived-mode workbench-chiasmus-mode special-mode "Chiasmus"
  "Navigate saved code and possible impact without editing or sharing source."
  (buffer-disable-undo)
  (setq-local cursor-type nil evil-normal-state-cursor '(nil)
              show-trailing-whitespace nil line-spacing 0)
  (when (bound-and-true-p display-line-numbers-mode) (display-line-numbers-mode -1))
  (when (bound-and-true-p hl-line-mode) (hl-line-mode -1))
  (add-hook 'kill-buffer-hook #'workbench-chiasmus--cleanup nil t)
  (add-hook 'change-major-mode-hook #'workbench-chiasmus--cleanup nil t)
  (workbench-canvas-watch #'workbench-chiasmus--redraw #'workbench-graph-resized-p))

(defconst workbench-chiasmus--keys
  '(("h" . workbench/chiasmus-up) ("l" . workbench/chiasmus-down)
    ("j" . workbench/chiasmus-next) ("k" . workbench/chiasmus-previous)
    ("<left>" . workbench/chiasmus-up) ("<right>" . workbench/chiasmus-down)
    ("<down>" . workbench/chiasmus-next) ("<up>" . workbench/chiasmus-previous)
    ("RET" . workbench/chiasmus-open) ("i" . workbench/chiasmus-impact)
    ("TAB" . workbench/chiasmus-section) ("<tab>" . workbench/chiasmus-section)
    ("/" . workbench/chiasmus-find) ("g" . workbench/chiasmus-refresh)
    ("v" . workbench/chiasmus-toggle-text) ("C-c v" . workbench/chiasmus-toggle-text)
    ("<mouse-1>" . workbench/chiasmus-click) ("q" . workbench/chiasmus-hide)))

(dolist (key workbench-chiasmus--keys)
  (define-key workbench-chiasmus-mode-map (kbd (car key)) (cdr key)))
(after! evil
  (evil-set-initial-state 'workbench-chiasmus-mode 'normal)
  (dolist (key workbench-chiasmus--keys)
    (evil-define-key 'normal workbench-chiasmus-mode-map (kbd (car key)) (cdr key))))

;;;###autoload
(defun workbench/toggle-chiasmus ()
  "Open, resume or hide the Chiasmus graph for this frame and workspace."
  (interactive)
  (let* ((key (workbench-popup-key))
         (buffer (gethash key workbench-chiasmus--buffers)))
    (if (and (buffer-live-p buffer) (get-buffer-window buffer (selected-frame)))
        (progn
          (select-window (get-buffer-window buffer (selected-frame)))
          (workbench/chiasmus-hide))
      (pcase-let* ((`(,scope . ,anchor) (workbench-chiasmus--context))
                   (root (workbench-context--scope-root scope))
                   (origin (selected-window)))
        (unless (workbench-context--profile-p scope)
          (user-error "Project outside the current profile"))
        (when (and (buffer-live-p buffer)
                   (not (equal scope (buffer-local-value 'workbench-chiasmus--scope buffer))))
          (kill-buffer buffer))
        (unless (buffer-live-p buffer)
          (setq buffer (generate-new-buffer "*Chiasmus*"))
          (with-current-buffer buffer
            (workbench-chiasmus-mode)
            (setq default-directory root workbench-chiasmus--scope scope workbench-chiasmus--key key))
          (puthash key buffer workbench-chiasmus--buffers))
        (workbench-popup-show
         workbench-chiasmus--layouts
         (lambda ()
           (switch-to-buffer buffer)
           (let* ((old workbench-chiasmus--anchor)
                  (graph (plist-get workbench-chiasmus--page :graph))
                  (file (plist-get anchor :file)))
             (setq workbench-chiasmus--origin origin workbench-chiasmus--anchor anchor)
             (cond ((or (not graph) (not (equal workbench-chiasmus--policy workbench-context-exclude-regexp))
                        (and file (not (workbench-graph-find graph file)))
                        (and old (not anchor)))
                    (setq workbench-chiasmus--page nil)
                    (workbench/chiasmus-refresh))
                   ((equal old anchor) (workbench-chiasmus--redraw))
                   (t (workbench-chiasmus--restore graph nil))))))))))

(provide 'workbench-chiasmus)
;;; chiasmus.el ends here
