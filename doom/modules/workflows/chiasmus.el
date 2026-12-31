;;; chiasmus.el --- Workspace-local code explorer -*- lexical-binding: t; -*-

(require 'workbench-display
         (expand-file-name "../tools/display" (file-name-directory (macroexp-file-name))))
(require 'workbench-popup)
(require 'workbench-trace-source
         (expand-file-name "trace-source" (file-name-directory (macroexp-file-name))))
(require 'workbench-chiasmus-model
         (expand-file-name "chiasmus-model" (file-name-directory (macroexp-file-name))))
(require 'workbench-chiasmus-flow
         (expand-file-name "chiasmus-flow" (file-name-directory (macroexp-file-name))))
(require 'workbench-chiasmus-data
         (expand-file-name "chiasmus-data" (file-name-directory (macroexp-file-name))))
(require 'workbench-chiasmus-source
         (expand-file-name "chiasmus-source" (file-name-directory (macroexp-file-name))))
(require 'workbench-chiasmus-observe
         (expand-file-name "chiasmus-observe" (file-name-directory (macroexp-file-name))))
(require 'workbench-chiasmus-view
         (expand-file-name "chiasmus-view" (file-name-directory (macroexp-file-name))))
(require 'workbench-chiasmus-viewport
         (expand-file-name "chiasmus-viewport" (file-name-directory (macroexp-file-name))))
(require 'thingatpt)
(require 'xref)
(declare-function +workspace-current "ext:workspaces")
(declare-function workbench--workspace-directory "../system/core")
(declare-function workbench-repos--path-at-point "repos-render")
(declare-function workbench-canvas-watch "../tools/canvas-ui")
(defvar workbench--dashboard-directory)

;; Like the terminal popup, use one saved layout per frame and workspace.
;; A hidden popup keeps the graph and selection, never a worker or bitmap.
(defvar workbench-chiasmus--layouts (make-hash-table :test 'equal))
(defvar workbench-chiasmus--buffers (make-hash-table :test 'equal))
(defvar-local workbench-chiasmus--key nil)
(defvar-local workbench-chiasmus--origin nil)
(defvar-local workbench-chiasmus--scope nil)
(defvar-local workbench-chiasmus--anchor nil)
(defvar-local workbench-chiasmus--source-only nil "Restrict this scan to the editor's language family.")
(defvar-local workbench-chiasmus--data nil "Map saved SQL and Python datasets together.")
(defvar-local workbench-chiasmus--policy nil)
(defvar-local workbench-chiasmus--started nil)
(defvar-local workbench-chiasmus--page nil)
(defvar-local workbench-chiasmus--previous nil)
(defvar-local workbench-chiasmus--link-origin nil "Recent pages before following links in this snapshot.")
(defvar-local workbench-chiasmus--notice nil)
(defvar-local workbench-chiasmus--text nil)
(defvar-local workbench-chiasmus--reader nil "Expanded code position, never the source text.")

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
    (cond (saved "Saved changes · r refresh") (dirty "Unsaved edits excluded"))))

(defun workbench-chiasmus--preview (window page hover)
  "Build a temporary preview without moving PAGE's keyboard selection."
  (unless (eq page (plist-get workbench-chiasmus--reader :page))
    (setq workbench-chiasmus--reader nil))
  (when (memq (plist-get page :level) '(file function flow impact))
    (let* ((reader workbench-chiasmus--reader)
           (item (or (plist-get reader :item) (cadr hover) (plist-get page :choice)))
           (side (cond (reader (plist-get reader :side)) (hover (nth 2 hover))
                       (t (plist-get page :column))))
           (size (workbench-graph-code-size window workbench-chiasmus--text reader
                                            (if (workbench-graph-file-map-p page) 'local (plist-get page :level))))
           (outline (and (plist-get page :outline) (not reader)
                         (or workbench-chiasmus--text
                             (not (workbench-graph-fit (workbench-graph--geometry window) t)))))
           (slice (and item (not outline) (workbench-graph-source-slice
                             (plist-get page :graph) workbench-chiasmus--scope workbench-chiasmus--started
                             item size (plist-get reader :row) (plist-get reader :col)))))
      (when reader
        (setf (plist-get reader :row) (or (plist-get slice :row) 0)
              (plist-get reader :col) (or (plist-get slice :col) 0)
              (plist-get reader :rows) (car size)))
      (append (list :preview item :preview-side side :hover hover :reading (and reader t)) slice))))

(defun workbench-chiasmus--redraw (&optional hover)
  "Paint only a live owner's window. Never start a graph job here."
  (when-let* ((scope workbench-chiasmus--scope)
              (frame (workbench-context--scope-frame scope))
              ((frame-live-p frame))
              (window (get-buffer-window (current-buffer) frame)))
    (with-selected-window window
      (when (workbench-chiasmus--owner-p)
        (unless (equal workbench-chiasmus--policy workbench-context-exclude-regexp)
          (setq workbench-chiasmus--page nil workbench-chiasmus--link-origin nil
                workbench-chiasmus--notice "Project exclusions changed. Refresh with r"))
        (let* ((page workbench-chiasmus--page)
               (graph (plist-get page :graph)))
          (unless page (setq workbench-chiasmus--reader nil))
          (workbench-graph-display
           window workbench-chiasmus--text workbench-chiasmus--notice
           (when page
             (append (list :project (file-name-nondirectory (directory-file-name default-directory))
                           :data-summary (when (plist-get page :data) (workbench-data-summary page))
                           :status (workbench-chiasmus--status graph)
                           :scope-action (and workbench-chiasmus--anchor
                                              (if workbench-chiasmus--source-only
                                                  "M   Map all languages" "M   Source language only")))
                     (workbench-chiasmus--preview window page hover)
                     page))))))))

(defun workbench-chiasmus--select (level focus &optional step section column)
  (when (and (memq level '(function impact)) (not (nth 2 focus))
             (or (eq level 'function) (memq workbench-chiasmus--previous '(file function))))
    (user-error "No definitions mapped in this file"))
  (unless (and (eq level (plist-get workbench-chiasmus--page :level))
               (or (not (eq level 'function)) (eq focus (plist-get workbench-chiasmus--page :focus))))
    (setq workbench-chiasmus--link-origin nil))
  (setq workbench-chiasmus--page
        (if (plist-get workbench-chiasmus--page :data)
            (workbench-data-select workbench-chiasmus--page (nth 2 focus))
          (workbench-graph-page workbench-chiasmus--page focus level workbench-chiasmus--previous step section column)))
  (workbench-chiasmus--redraw))

(defun workbench-chiasmus--follow (level &optional item step)
  "Remember the exact card before following ITEM or inspecting its impact."
  (let ((page workbench-chiasmus--page) (history workbench-chiasmus--link-origin))
    (workbench-chiasmus--select level (if item (workbench-graph-focus (plist-get page :graph) item)
                                      (plist-get page :focus)) step)
    (setq workbench-chiasmus--link-origin (cons page (seq-take history 23)))))

(defun workbench-chiasmus--restore (graph old)
  "Keep the pinned start only when it can still be resolved in GRAPH."
  (if (eq (plist-get old :level) 'flow)
      (if-let* ((flow (workbench-flow-rebind old graph)))
          (progn (setq workbench-chiasmus--notice nil)
                 (workbench-chiasmus--show-flow flow))
        (workbench-chiasmus--restore-page graph nil)
        (message "Flow start no longer mapped. Use / to find a definition"))
    (workbench-chiasmus--restore-page graph old)))

(defun workbench-chiasmus--restore-page (graph old)
  "Rebind the selection to GRAPH by saved location, never by a stale node ID."
  (cl-labels ((locate (item)
                (when item
                  (workbench-graph-locate graph (plist-get item :file)
                                          (plist-get item :name) (plist-get item :line)))))
    (let* ((anchor (locate workbench-chiasmus--anchor))
           (trail (plist-get old :focus))
           (picked (or (locate (or (nth 2 trail) (cadr trail)))
                       (and (eq (plist-get old :level) 'repo) (locate (car trail))) anchor))
           (level (cond ((or (not old) (not picked)) 'repo)
                        ((or (plist-get picked :line) (memq (plist-get old :level) '(repo folder)))
                         (plist-get old :level))
                        (t 'file))))
      (setq workbench-chiasmus--notice nil
            workbench-chiasmus--page (list :graph graph :listing (plist-get old :listing)))
      (workbench-chiasmus--select level (workbench-graph-focus graph picked)
                                  (locate (plist-get old :choice)) (plist-get old :section)
                                  (plist-get old :column))
      (when-let* ((link (plist-get old :relation))
                  ((equal (plist-get (plist-get old :target) :file)
                          (plist-get (plist-get workbench-chiasmus--page :target) :file)))
                  (peer (locate (cadr link)))
                  (row (assq peer (plist-get workbench-chiasmus--page (car link)))))
        (let* ((side (car link))
               (groups (workbench-graph-peer-groups workbench-chiasmus--page side peer)))
          (when (alist-get (nth 3 link) groups)
            (workbench-chiasmus--inspect (list side peer (cdr row) (nth 3 link)))))))))

(defun workbench-chiasmus--setup-result (status)
  "Retry a successful install only in the original visible map."
  (setq workbench-chiasmus--notice
        (pcase status
          (0 "Chiasmus is ready. Press r to map saved files.")
          (75 "Setup needs npm. Install it with Node.js 22+.")
          (76 "Setup needs Python 3, make and a C++ compiler.")
          (77 "npm could not install the locked packages. Check the connection and npm registry.")
          (78 "Could not build the Lisp parser. Check the compiler and Node.js headers.")
          (79 "Setup is already running or this Workbench checkout is read-only.")
          ('timeout "Setup timed out. Check the npm connection.")
          (_ (or (workbench-trace-source-problem status)
                 "Setup failed. Run just setup-trace in Workbench for diagnostics."))))
  (if (not (eq status 0))
      (progn
        (setq workbench-chiasmus--notice (concat workbench-chiasmus--notice "\n\n  S   Retry setup"))
        (workbench-chiasmus--redraw))
    (when-let* ((frame (workbench-context--scope-frame workbench-chiasmus--scope))
                ((frame-live-p frame))
                (window (get-buffer-window (current-buffer) frame)))
      (with-selected-window window
        (when (workbench-chiasmus--owner-p) (workbench/chiasmus-refresh))))))

(defun workbench/chiasmus-setup ()
  "Offer to install the locked reader in Workbench and retry this map."
  (interactive)
  (workbench-chiasmus--require-owner)
  (when (y-or-n-p "Download locked npm packages and rebuild the Lisp parser in Workbench? ")
    (workbench-chiasmus--require-owner)
    (setq workbench-chiasmus--notice "Setting up Chiasmus in Workbench…")
    (workbench-chiasmus--redraw)
    (workbench-trace-source-setup workbench-chiasmus--scope #'workbench-chiasmus--setup-result)))

(defun workbench-chiasmus--data-anchor ()
  "Keep Python and SQL in one scope even when opened from source."
  (when (member (file-name-extension (or (plist-get workbench-chiasmus--anchor :file) ""))
                '("py" "pyw" "sql"))
    workbench-chiasmus--anchor))

(defun workbench-chiasmus--result (status text old)
  (let ((graph (when (eq status 0)
                 (condition-case nil
                     (if workbench-chiasmus--data
                         (workbench-data-read text (workbench-chiasmus--data-anchor) old)
                       (workbench-graph-read text (plist-get workbench-chiasmus--anchor :file)))
                   (error nil)))))
    (if graph
        (if workbench-chiasmus--data
            (progn (setq workbench-chiasmus--notice nil) (workbench-chiasmus--show-flow graph))
          (workbench-chiasmus--restore graph old))
      (setq workbench-chiasmus--notice
            (pcase status
              ('timeout "Analysis timed out. Open a smaller package from Dired")
              ('limit "Map too large. Open a smaller package from Dired")
              ('exclusions "Could not check project exclusions. Refresh with r")
              (0 "Incomplete map. Check the installed Workbench version")
              ((or 66 67) (concat (workbench-trace-source-problem status)
                                  "\n\n  S   Set up Chiasmus and retry"
                                  "\n  Or run just setup-trace in Workbench, then press r."))
              (3 "Data Flow needs SQLGlot. Run just setup-data-flow in Workbench, then press r")
              (4 "No supported SQL queries or named outputs. D switches to code")
              ((guard workbench-chiasmus--data)
               (or (workbench-trace-source-problem status)
                   "Could not map datasets. Check tracked .py/.sql files, just setup-trace and just setup-data-flow"))
              (_ (concat (or (workbench-trace-source-problem status)
                             "Could not read saved code. Run just setup-trace in Workbench to check the reader.")
                         (when (and workbench-chiasmus--anchor (not workbench-chiasmus--source-only))
                           "\n  M   Retry with the original source language")))))
      (workbench-chiasmus--redraw))))

(defun workbench/chiasmus-refresh ()
  "Rebuild this project map from disk, keeping the selected definition."
  (interactive)
  (workbench-chiasmus--require-owner)
  (workbench-trace-source-cancel)
  (let ((old workbench-chiasmus--page))
    (setq workbench-chiasmus--started (current-time)
          workbench-chiasmus--policy workbench-context-exclude-regexp
          workbench-chiasmus--page nil workbench-chiasmus--link-origin nil
          workbench-chiasmus--notice (if workbench-chiasmus--data
                                         "Mapping saved Python and SQL datasets…"
                                       "Mapping saved files locally…"))
    (workbench-chiasmus--redraw)
    (condition-case nil
        (workbench-trace-source-run
         workbench-chiasmus--scope
         (if workbench-chiasmus--data (plist-get (workbench-chiasmus--data-anchor) :file)
           (and workbench-chiasmus--source-only (plist-get workbench-chiasmus--anchor :file)))
         (if workbench-chiasmus--data '("--lineage") '("--explore"))
         (lambda (status text) (workbench-chiasmus--result status text old)))
      (error (workbench-chiasmus--result 'failed "" nil)))))

(defun workbench/chiasmus-data ()
  "Switch this popup between code calls and Python/SQL dataset lineage."
  (interactive)
  (workbench-chiasmus--require-owner)
  (setq workbench-chiasmus--data (not workbench-chiasmus--data)
        workbench-chiasmus--page nil)
  (when (and (not workbench-chiasmus--data)
             (equal (file-name-extension (or (plist-get workbench-chiasmus--anchor :file) "")) "sql"))
    (setq workbench-chiasmus--source-only nil workbench-chiasmus--anchor nil))
  (workbench/chiasmus-refresh))

(defun workbench/chiasmus-languages ()
  "Toggle all supported languages within the same project or package."
  (interactive)
  (workbench-chiasmus--require-owner)
  (when workbench-chiasmus--data (user-error "Data Flow already covers Python and SQL together"))
  (unless workbench-chiasmus--anchor
    (user-error "This map already covers all supported languages in this directory"))
  (setq workbench-chiasmus--source-only (not workbench-chiasmus--source-only))
  (unless (eq (plist-get workbench-chiasmus--page :level) 'flow)
    (setq workbench-chiasmus--page nil))
  (workbench/chiasmus-refresh))

(defun workbench-chiasmus--require-page ()
  (workbench-chiasmus--require-owner)
  (unless (and workbench-chiasmus--page
               (equal workbench-chiasmus--policy workbench-context-exclude-regexp))
    (user-error "Wait for a map or press r to refresh"))
  workbench-chiasmus--page)

(defun workbench/chiasmus-next (count)
  "Move COUNT places in list order, wrapping at the ends of this level."
  (interactive "p")
  (let* ((page (workbench-chiasmus--require-page))
         (relation (plist-get page :relation))
         (view (workbench-flow-visible page))
         (items (if relation (workbench-graph-relations page) (plist-get view :items)))
         (index (if relation (cl-position relation items :test #'equal) (plist-get view :index)))
         (level (plist-get page :level))
         (choice (and items (nth (mod (+ index count) (length items)) items))))
    (when choice
      (cond ((eq level 'flow) (workbench-chiasmus--show-flow (workbench-flow-select page choice)))
            (relation (workbench-chiasmus--inspect choice))
            ((memq level '(function impact))
             (workbench-chiasmus--select level (plist-get page :focus) choice))
            (t (workbench-chiasmus--select level (workbench-graph-focus (plist-get page :graph) choice)))))))

(defun workbench/chiasmus-previous (count)
  "Move COUNT places back in list order at this level."
  (interactive "p")
  (workbench/chiasmus-next (- count)))

(defun workbench-chiasmus--inspect (link &optional index)
  (setq workbench-chiasmus--page (workbench-graph-inspect (workbench-chiasmus--require-page) link index))
  (workbench-chiasmus--redraw))

(defun workbench/chiasmus-example (direction)
  "Inspect the next or previous definition pair in this evidence group."
  (interactive (list (if (eq last-command-event ?\[) -1 1)))
  (let* ((page (workbench-chiasmus--require-page))
         (link (or (plist-get page :relation) (user-error "Press Tab to inspect a link first"))))
    (workbench-chiasmus--inspect link (+ direction (plist-get page :fact-index)))))

(defun workbench-chiasmus--reproject (page graph)
  "Install GRAPH only on the original PAGE, keeping the selection and camera."
  (unless (and (eq page workbench-chiasmus--page) (workbench-chiasmus--owner-p)
               (equal workbench-context-exclude-regexp workbench-chiasmus--policy))
    (user-error "Map changed. Evidence discarded"))
  ;; Never return to a stale set of edges. Rebuild a suspended flow when the
  ;; user filters an impact query or searches for another definition.
  (let ((origin (car workbench-chiasmus--link-origin)))
    (setq workbench-chiasmus--page
          (if (eq (plist-get page :level) 'flow) (workbench-flow-rebind page graph)
            (workbench-graph-page (list :graph graph :listing (plist-get page :listing)) (plist-get page :focus)
                                  (plist-get page :level) workbench-chiasmus--previous
                                  (plist-get page :choice) (plist-get page :section) (plist-get page :column)))
          workbench-chiasmus--link-origin
          (when (eq (plist-get origin :level) 'flow)
            (list (workbench-flow-rebind origin graph)))))
  (workbench-chiasmus--redraw))

(defun workbench/chiasmus-evidence (&optional type)
  "Cycle evidence without rescanning, or toggle a specific TYPE in the legend."
  (interactive)
  (let* ((page (workbench-chiasmus--require-page)) (graph (plist-get page :graph))
         (current (workbench-graph-filter graph))
         (kind (if type (unless (eq current type) type)
                 (cadr (memq current '(nil possible observed static))))))
    (if (plist-get page :data)
        (workbench-chiasmus--show-flow
         (workbench-data-filter page (if (eq kind 'observed) 'static kind)))
      (workbench-chiasmus--reproject page (workbench-graph-project graph kind)))))

(defun workbench-chiasmus--show-flow (page)
  (setq workbench-chiasmus--page page)
  (workbench-chiasmus--redraw))

(defun workbench/chiasmus-flow ()
  "Pin a function and open a call tree, or restore the exact original cards."
  (interactive)
  (let ((page (workbench-chiasmus--require-page)))
    (pcase (plist-get page :level)
      ((guard (plist-get page :data)) (workbench/chiasmus-links))
      ('flow (workbench-chiasmus--show-flow (plist-get page :return)))
      ((or 'file 'function) (workbench-chiasmus--show-flow (workbench-flow-start page)))
      (_ (user-error "Select a function first. Use / to search")))))

(defun workbench/chiasmus-start ()
  "Jump to a local start, or select the pinned start in an expanded flow."
  (interactive)
  (let ((page (workbench-chiasmus--require-page)))
    (cond ((workbench-graph-file-map-p page) (workbench-chiasmus--find-in-file page 'start))
          ((plist-get page :root)
           (workbench-graph-reveal 'flow)
           (workbench-chiasmus--show-flow (workbench-flow-select page (plist-get page :root))))
          (t (user-error "Use d for the file flow or x to pin a function")))))

(defun workbench/chiasmus-end ()
  "Jump to a local end downstream of the selection."
  (interactive)
  (let ((page (workbench-chiasmus--require-page)))
    (unless (workbench-graph-file-map-p page) (user-error "Use d for the file flow"))
    (workbench-chiasmus--find-in-file page 'end)))

(defun workbench-chiasmus--branch (page)
  "Toggle an open branch, follow a loop or read a leaf."
  (if (eq (workbench-flow-action page) 'code)
      (workbench/chiasmus-preview t)
    (workbench-chiasmus--show-flow (workbench-flow-toggle page))))

(defun workbench-chiasmus--path (page)
  "Select a reachable endpoint without probing source files."
  (let* ((paths (or (workbench-flow-paths page)
                    (user-error "No calls from or to this start in the current filter")))
         (path (workbench-view-choose-private "Show path to: " paths t)))
    (when (and path (eq page (workbench-chiasmus--require-page)))
      (workbench-chiasmus--show-flow (workbench-flow-reveal page path)))))

(defun workbench/chiasmus-preview (&optional selection)
  "Expand the displayed definition in place, or return to its card.
With SELECTION use the keyboard selection even during a pointer preview."
  (interactive)
  (let* ((page (workbench-chiasmus--require-page))
         (hover (unless selection (plist-get workbench-graph--display :hover)))
         (item (or (cadr hover) (plist-get page :choice))))
    (cond
     ((and (plist-get page :relation) (not (plist-get page :data))) (workbench/chiasmus-down))
     ((not (plist-get item :line)) (user-error "Select a definition or inspect a link with Tab"))
     (t
      (setq workbench-chiasmus--reader
            (unless workbench-chiasmus--reader
              (list :page page :item item :side (if hover (nth 2 hover) (plist-get page :column))
                    :row 0 :col 0 :rows 1)))
      (workbench-chiasmus--redraw)))))

(defun workbench-chiasmus--scroll (rows &optional columns)
  (let ((reader workbench-chiasmus--reader))
    (cl-incf (plist-get reader :row) rows)
    (cl-incf (plist-get reader :col) (or columns 0))
    (workbench-chiasmus--redraw)))

(defun workbench/chiasmus-page (direction)
  "Scroll one page of code, retaining one line of context."
  (interactive (list (if (eq last-command-event 'prior) -1 1)))
  (workbench-chiasmus--require-page)
  (unless workbench-chiasmus--reader (user-error "Expand code with p first"))
  (workbench-chiasmus--scroll (* direction (max 1 (1- (plist-get workbench-chiasmus--reader :rows))))))

(defun workbench/chiasmus-direction (direction)
  "Move in DIRECTION within the current level.  Arrows and hjkl are equivalent."
  (interactive
   (list (pcase last-command-event
           ((or ?h 'left) 'left) ((or ?j 'down) 'down)
           ((or ?k 'up) 'up) ((or ?l 'right) 'right))))
  (let* ((page (workbench-chiasmus--require-page))
         (level (plist-get page :level))
         (vertical (memq direction '(up down)))
         (step (if (memq direction '(up left)) -1 1)))
    (cond
     (workbench-chiasmus--reader
      (if vertical (workbench-chiasmus--scroll step)
        (workbench-chiasmus--scroll 0 (* 8 step))))
     ((eq level 'flow)
      (let ((next (workbench-flow-move page direction (plist-get workbench-graph--display :image))))
        (unless (eq next page) (workbench-chiasmus--show-flow next))))
     ((plist-get page :relation)
      (if vertical (workbench/chiasmus-next step) (workbench/chiasmus-example step)))
     ((or (memq level '(repo folder)) (workbench-graph-file-map-p page))
      (when-let* ((layout (plist-get workbench-graph--display :layout))
                  (next (workbench-graph-neighbour layout (plist-get page :items)
                                                   (plist-get page :target) direction)))
        (workbench-chiasmus--select level (workbench-graph-focus (plist-get page :graph) next))))
     ((and (eq level 'function) (or (not vertical) (plist-get workbench-graph--display :image)))
      (when-let* ((next (workbench-graph-function-step page direction)))
        (workbench-chiasmus--select level (plist-get page :focus) (car next) nil (cadr next))))
     (vertical (workbench/chiasmus-next step)))))

(defun workbench-chiasmus--level (to)
  (let* ((page (workbench-chiasmus--require-page))
         (from (plist-get page :level)))
    (cond ((plist-get page :data)
           (workbench-chiasmus--show-flow
            (if (eq to 'impact) (workbench-data-impact page) (workbench-data-root page))))
          ((not (eq to 'impact)) (workbench-chiasmus--select to (plist-get page :focus)))
          ((eq from 'impact) (workbench/chiasmus-up))
          (t (setq workbench-chiasmus--previous (if (eq from 'flow) 'function from))
             (workbench-chiasmus--follow 'impact)))))

(defun workbench/chiasmus-up ()
  (interactive)
  (cond
   (workbench-chiasmus--reader (workbench/chiasmus-preview))
   ((plist-get (workbench-chiasmus--require-page) :relation) (workbench-chiasmus--inspect nil))
   ((plist-get workbench-chiasmus--page :data)
    (when-let* ((parent (plist-get workbench-chiasmus--page :parent)))
      (workbench-chiasmus--show-flow parent)))
   ((eq (plist-get workbench-chiasmus--page :level) 'flow)
    (let* ((page workbench-chiasmus--page) (parent (plist-get (plist-get page :column) :parent)))
      (if parent (workbench-chiasmus--show-flow (workbench-flow-select page parent))
        (workbench/chiasmus-flow))))
   (workbench-chiasmus--link-origin
    (setq workbench-chiasmus--page (pop workbench-chiasmus--link-origin))
    (workbench-chiasmus--redraw))
   (t (workbench-chiasmus--level
       (pcase (plist-get workbench-chiasmus--page :level)
         ('impact workbench-chiasmus--previous) ('function 'file) ('file 'folder) (_ 'repo))))))

(defun workbench/chiasmus-down ()
  (interactive)
  (let* ((page (workbench-chiasmus--require-page))
         (example (plist-get page :example))
         (choice (plist-get page :choice)))
    (cond ((plist-get page :data) (workbench-chiasmus--drill-data page))
          (example (workbench-chiasmus--follow 'function (car example) (cdr example)))
          ((eq (plist-get page :level) 'file) (workbench-chiasmus--follow 'function))
          ((and (memq (plist-get page :level) '(function impact))
                choice (not (eq choice (plist-get page :target))))
           (workbench-chiasmus--follow 'function choice))
          (t (workbench-chiasmus--level
              (pcase (plist-get page :level) ('repo 'folder) ('folder 'file) (_ 'impact)))))))

(defun workbench/chiasmus-impact () (interactive) (workbench-chiasmus--level 'impact))

(defun workbench-chiasmus--drill-data (page)
  "Follow an input/output link, choose a column, or read its transformation."
  (cond ((plist-get page :relation) (workbench/chiasmus-open))
        ((plist-get (plist-get page :target) :owner) (workbench/chiasmus-preview t))
        (t
         (let* ((options (workbench-data-fields page))
                (field (if (cdr options) (workbench-view-choose-private "Trace column: " options t)
                         (cdar options))))
           (cond ((not options) (user-error "No explicit column mapping here. Use p to inspect source"))
                 ((and field (eq page (workbench-chiasmus--require-page)))
                  (workbench-chiasmus--show-flow (workbench-data-column page field))))))))

(defun workbench/chiasmus-enter ()
  "Descend into the selected card, following a link or opening a leaf."
  (interactive)
  (let* ((page (workbench-chiasmus--require-page))
         (level (plist-get page :level)))
    (cond (workbench-chiasmus--reader (workbench/chiasmus-source))
          ((eq level 'flow) (workbench-chiasmus--branch page))
          ((or (plist-get page :relation) (eq level 'impact)
               (and (eq level 'file) (not (plist-get page :choice))))
           (workbench/chiasmus-open))
          ((and (eq level 'function) (not (plist-get page :column))) (workbench/chiasmus-preview t))
          (t (workbench/chiasmus-down)))))

(defun workbench/chiasmus-map ()
  "Return to the full folder map, retaining the current path."
  (interactive)
  (if (eq (plist-get (workbench-chiasmus--require-page) :level) 'flow)
      (workbench-chiasmus--follow 'repo)
    (workbench-chiasmus--level 'repo)))

(defun workbench/chiasmus-definitions ()
  "Open the selected file's flow, or toggle between flow and source order."
  (interactive)
  (let* ((page (workbench-chiasmus--require-page))
         (focus (plist-get page :focus)) (file (cadr focus))
         (level (plist-get page :level)))
    (cond
     ((plist-get page :data) (workbench/chiasmus-map))
     ((eq level 'file)
      (unless (plist-get page :target) (user-error "No definitions mapped in this file"))
      (setq workbench-chiasmus--page
            (plist-put (copy-sequence page) :listing
                       (unless (plist-get page :listing) (plist-get file :file))))
      (workbench-chiasmus--select 'file focus))
     ((memq level '(flow function impact))
      (workbench-chiasmus--follow 'file (or (plist-get page :choice) file)))
     (t (workbench-chiasmus--follow 'file)))))

(defun workbench-chiasmus--visit (page level item)
  "Visit ITEM, leaving a pinned flow available on Backspace."
  (if (eq (plist-get page :level) 'flow)
      (workbench-chiasmus--follow level item)
    (workbench-chiasmus--select level (workbench-graph-focus (plist-get page :graph) item))))

(defun workbench/chiasmus-here ()
  "Go straight to the original editor location in this snapshot."
  (interactive)
  (let* ((page (workbench-chiasmus--require-page))
         (graph (plist-get page :graph))
         (anchor workbench-chiasmus--anchor)
         (item (if (plist-get page :data) (workbench-data-locate (workbench-data-root page) anchor)
                 (and anchor (workbench-graph-locate graph (plist-get anchor :file)
                                                     (plist-get anchor :name) (plist-get anchor :line))))))
    (unless item (user-error "Open from source or use / to find a definition"))
    (if (plist-get page :data)
        (workbench-chiasmus--show-flow (workbench-data-select (workbench-data-root page) item))
      (workbench-chiasmus--visit page (if (plist-get item :line) 'function 'file) item))))

(defun workbench/chiasmus-section ()
  "Inspect a dependency on the map, or cycle through change impact."
  (interactive)
  (let* ((page (workbench-chiasmus--require-page))
         (current (plist-get page :section)))
    (cond
     ((or (memq (plist-get page :level) '(repo folder)) (workbench-graph-file-map-p page))
      (workbench-chiasmus--inspect
       (unless (plist-get page :relation)
         (or (car (workbench-graph-relations page)) (user-error "No links resolved for this selection")))))
     ((not current) (workbench/chiasmus-impact))
     (t
      (let* ((sections (mapcar #'car workbench-graph-sections))
             (rest (cdr (memq current sections)))
             (next (seq-find (lambda (s) (or (eq s :tests) (plist-get (plist-get page :impact) s)))
                             (append rest sections))))
        (workbench-chiasmus--select 'impact (plist-get page :focus) nil next))))))

(defun workbench-chiasmus--locations (graph)
  "List full paths and labelled definitions in GRAPH, including empty files."
  (let (options)
    (dolist (dir (workbench-graph-folders graph))
      (push (cons (plist-get dir :file) dir) options)
      (dolist (file (workbench-graph-members graph dir))
        (push (cons (plist-get file :file) file) options)
        (dolist (node (workbench-graph-members graph file))
          (push (cons (concat (plist-get node :name) "  ·  " (workbench-graph-at node t)) node)
                options))))
    (nreverse options)))

(defun workbench-chiasmus--find-in-file (page &optional role)
  "Pick a local definition, optionally limited to a reachable endpoint ROLE."
  (let* ((layout (plist-get workbench-graph--display :layout))
         (roles (and layout (workbench-graph-layout-roles layout)))
         (nodes (cond ((not role) (plist-get page :items))
                      (layout (workbench-graph-file-endpoints page layout role))
                      (t (user-error "Press p to return to the file flow"))))
         (item
          (cond
           ((not nodes) (user-error "No mapped %s in this view" (or role 'definition)))
           ((and role (not (cdr nodes))) (car nodes))
           (t
            (workbench-view-choose-private
             (pcase role ('start "Upstream start: ") ('end "Downstream end: ")
               (_ (if (plist-get page :data) "Find in flow: " "Definition in file: ")))
             (cl-loop for node in nodes
                      for label = (format "%s   · %s" (plist-get node :name)
                                          (if (plist-get page :data) (workbench-graph-at node t)
                                            (format "L%d" (plist-get node :line))))
                      collect (cons (if roles (format "%-9s %s" (workbench-graph-role-label (gethash node roles))
                                                     label) label) node)) t)))))
    (when (and item (eq page (workbench-chiasmus--require-page)))
      (workbench-graph-reveal 'file)
      (workbench-chiasmus--select 'file (workbench-graph-focus (plist-get page :graph) item)))))

(defun workbench/chiasmus-find (&optional visible)
  "Find a location, VISIBLE map item or reachable flow endpoint."
  (interactive (list (eq last-command-event ?f)))
  (let ((page (workbench-chiasmus--require-page)))
    (pcase (and (or visible (plist-get page :data)) (plist-get page :level))
      ('flow (workbench-chiasmus--path page))
      ('file (workbench-chiasmus--find-in-file page))
      (_ (workbench-chiasmus--find-location visible)))))

(defun workbench-chiasmus--find-location (visible)
  (let* ((page (workbench-chiasmus--require-page))
         (graph (plist-get page :graph))
         (options (if visible
                      (mapcar (lambda (item) (cons (plist-get item :file) item))
                              (workbench-graph-visible-items workbench-graph--display))
                    (workbench-chiasmus--locations graph)))
         (item (workbench-view-choose-private
                (if visible "Choose on screen: " "Find in map: ") options t)))
    (when (and item (eq page (workbench-chiasmus--require-page)))
      (let ((level (pcase (plist-get item :kind) ('folder 'repo) ('file 'folder) (_ 'function))))
        (workbench-graph-reveal level)
        (workbench-chiasmus--visit page level item)))))

(defun workbench/chiasmus-toggle-text ()
  (interactive)
  (workbench-chiasmus--require-owner)
  (setq workbench-chiasmus--text (not workbench-chiasmus--text))
  (workbench-chiasmus--redraw))

(defun workbench-chiasmus--cleanup ()
  (workbench-trace-source-cancel)
  (workbench-graph-track-cards nil)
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
    (setq workbench-chiasmus--reader nil)
    (workbench-trace-source-cancel)
    (workbench-view--cancel-resize)
    (workbench-graph-clear)
    (workbench-popup-hide workbench-chiasmus--layouts (current-buffer))
    (when (and (window-live-p origin) (eq (window-frame origin) (selected-frame)))
      (select-window origin))))

(defun workbench-chiasmus--observe-command (page scope since live)
  "Run one confirmed, already loaded command in the original editor."
  (let* ((graph (plist-get page :graph))
         (choices (cl-loop for symbol being the hash-keys of live using (hash-values node)
                           when (and (eq (plist-get node :kind) 'entry)
                                     (commandp symbol) (not (get symbol 'disabled))
                                     (not (eq symbol 'workbench/chiasmus-observe)))
                           collect (cons (symbol-name symbol) symbol)))
         (command (workbench-view-choose-private "Observe command: " (sort choices :key #'car) t)))
    (when (and command (yes-or-no-p (format "Run %s once in the editor with normal permissions? " command)))
      (unless (eq page (workbench-chiasmus--require-page)) (user-error "Map changed"))
      (let ((checked (workbench-graph-observe-targets graph scope since))
            (policy workbench-chiasmus--policy))
        (unless (and (gethash command checked) (commandp command) (not (get command 'disabled)))
          (user-error "Command changed. Choose again"))
        (workbench/chiasmus-hide)
        (unless (equal policy workbench-context-exclude-regexp) (user-error "Project exclusions changed"))
        (workbench-graph-observe-run
         graph scope since checked
         (lambda ()
           (let ((this-command command) (current-prefix-arg nil))
             (call-interactively command))))))))

(defun workbench/chiasmus-observe ()
  "Observe a redraw or one Emacs command, import a local run, or clear evidence."
  (interactive)
  (when workbench-chiasmus--data (user-error "Data Flow reads saved source only"))
  (let* ((page (workbench-chiasmus--require-page)) (graph (plist-get page :graph))
         (view (current-buffer)) (scope workbench-chiasmus--scope)
         (since workbench-chiasmus--started)
         (key (read-char-choice "Observe   r redraw   c command   f run file   x clear   q cancel  "
                                '(?r ?c ?f ?x ?q)))
         (next
          (pcase key
            (?x (workbench-graph-observed graph nil nil))
            (?f (let* ((history-add-new-input nil) (file-name-history nil)
                       (file (read-file-name "Trusted local run (.json): " nil nil t)))
                  (unless (eq page (workbench-chiasmus--require-page)) (user-error "Map changed"))
                  (workbench-graph-observe-import graph scope since file)))
            ((or ?c ?r)
             (let ((live (workbench-graph-observe-targets graph scope since)))
               (if (eq key ?c)
                   (workbench-chiasmus--observe-command page scope since live)
                 (unless (gethash 'workbench-graph-display live)
                   (user-error "Redraw requires the loaded Workbench checkout. Try o c or o f"))
                 (workbench-graph-observe-run graph scope since live #'workbench-chiasmus--redraw)))))))
    (when next
      (unless (buffer-live-p view) (user-error "Original map closed. Recording discarded"))
      (with-current-buffer view
        (workbench-chiasmus--reproject page next)
        (message "Chiasmus · %d observed links%s" (alist-get 'observed (workbench-graph-totals next) 0)
                 (if (get-buffer-window view (selected-frame)) "" " · SPC c g to resume"))))))

(defun workbench/chiasmus-open ()
  "Enter the selected group or return to the editor at a verified source line."
  (interactive)
  (let* ((page (workbench-chiasmus--require-page))
         (level (plist-get page :level)))
    (cond ((and (plist-get page :data) (plist-get page :relation))
           (workbench-chiasmus--show-flow (workbench-data-select page (cadr (plist-get page :relation)))))
          ((plist-get page :relation)
           (workbench-chiasmus--follow level (cadr (plist-get page :relation))))
          ((memq level '(repo folder)) (workbench/chiasmus-down))
          (t (workbench/chiasmus-source t)))))

(defun workbench/chiasmus-source (&optional selection)
  "Open the previewed source, or the keyboard SELECTION, in the editor."
  (interactive)
  (let* ((page (workbench-chiasmus--require-page))
         (item (or (plist-get workbench-chiasmus--reader :item)
                   (unless selection (cadr (plist-get workbench-graph--display :hover)))
                   (plist-get page :choice)
                   (and (eq (plist-get page :level) 'file) (cadr (plist-get page :focus))))))
    (unless (and item (not (eq 'folder (plist-get item :kind))))
      (user-error "Select a file or definition first"))
    ;; A checkout can change bytes without advancing the modification time.
    ;; Don't visit a location whose preview failed its digest check.
    (let ((scope workbench-chiasmus--scope) (since workbench-chiasmus--started))
      (with-temp-buffer
        (workbench-graph-insert-source (plist-get page :graph) scope since (plist-get item :file))))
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
      (goto-char position))))

(defun workbench/chiasmus-size (step)
  "Resize this popup's entire interface, independently of diagram zoom."
  (interactive (list (pcase (event-basic-type last-command-event) (?- -10) (?0 0) (_ 10))))
  (let ((page (workbench-chiasmus--require-page)))
    (when (and workbench-chiasmus--text (not (zerop step)))
      (user-error "Text uses the editor or terminal font. Use + and - to zoom a map"))
    (workbench-graph-resize-ui (selected-window) (or (memq (plist-get page :level) '(repo folder flow))
                                                     (workbench-graph-file-map-p page)) step)
    (workbench-chiasmus--redraw)))

(defun workbench/chiasmus-camera (action &optional pos)
  "Pan, centre, fit or zoom the current map without changing the selection."
  (interactive
   (list (pcase (key-description (vector last-command-event))
           ((or "+" "=") 1.25) ("-" .8) ("0" 'fit) ("c" 'centre)
           ((or "H" "S-<left>") 'west) ((or "L" "S-<right>") 'east)
           ((or "K" "S-<up>") 'north) ((or "J" "S-<down>") 'south)
           (_ (user-error "Pan with HJKL, zoom with +/-, fit with 0 or centre with c")))))
  (let ((page (workbench-chiasmus--require-page)))
    (cond
     ((and (eq (plist-get page :level) 'flow) (not workbench-graph--display)
           (memq action '(fit centre)))
      (workbench-chiasmus--show-flow (plist-put (copy-sequence page) :outline (eq action 'fit))))
     ((and (not (plist-get workbench-graph--display :layout))
           (or (numberp action) (eq action 'fit)))
      (workbench/chiasmus-size (cond ((eq action 'fit) 0) ((< action 1) -10) (t 10))))
     (t
      (workbench-graph-adjust action (plist-get page (if (plist-get page :root) :column :target)) pos)
      (workbench-chiasmus--redraw)))))

(defun workbench/chiasmus-links ()
  "Isolate the selected flow path or switch between selected and all map links."
  (interactive)
  (let ((page (workbench-chiasmus--require-page)))
    (if (eq (plist-get page :level) 'flow)
        (workbench-chiasmus--show-flow (workbench-flow-path-only page))
      (when (plist-get page :relation) (workbench-chiasmus--inspect nil))
      (workbench/chiasmus-camera 'links))))

(defun workbench/chiasmus-wheel (event)
  (interactive "e")
  (workbench-chiasmus--require-page)
  (if (workbench-graph-wheel event) (workbench-chiasmus--redraw)
    (unless (eq (event-basic-type event) 'pinch)
      (let ((step (if (memq (event-basic-type event) '(mouse-4 wheel-up)) -1 1)))
        (if workbench-chiasmus--reader (workbench-chiasmus--scroll (* step 3))
          (workbench/chiasmus-next step))))))

(defun workbench/chiasmus-hover (event)
  "Preview a function under the pointer without selecting or following it."
  (interactive "e")
  (when (and (plist-get workbench-graph--display :image) (not workbench-chiasmus--reader)
             (memq (plist-get workbench-chiasmus--page :level) '(file function flow impact))
             (workbench-chiasmus--owner-p))
    (workbench-graph-hover (event-start event) #'workbench-chiasmus--redraw)))

(defun workbench/chiasmus-press (event)
  "Keep a drag distinct from a click, even when starting over a node."
  (interactive "e")
  (let ((page (workbench-chiasmus--require-page)))
    (unless (or (workbench-graph-drag event #'workbench-chiasmus--redraw)
                (not (eq page workbench-chiasmus--page)))
      (workbench/chiasmus-click event))))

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
              ((eq hit 'preview) (workbench/chiasmus-preview))
              ((eq hit 'source) (workbench/chiasmus-source))
              ((eq hit 'definitions) (workbench/chiasmus-definitions))
              ((eq hit 'enter) (workbench/chiasmus-enter))
              ((eq hit 'data-toggle) (workbench/chiasmus-data))
              ((eq hit 'flow) (workbench/chiasmus-flow))
              ((eq hit 'start) (workbench/chiasmus-start))
              ((eq hit 'end) (workbench/chiasmus-end))
              ((eq hit 'path) (workbench-chiasmus--path page))
              ((eq hit 'pick) (workbench/chiasmus-find t))
              ((and (eq level 'flow) (eq (car-safe hit) :card))
               (let ((next (workbench-flow-select page (nth 2 hit))))
                 (if (eq (nth 3 hit) 'toggle) (workbench-chiasmus--branch next)
                   (workbench-chiasmus--show-flow next))))
              ((eq (car-safe hit) :card)
               (if (eq level 'file)
                   (workbench-chiasmus--select 'file (workbench-graph-focus (plist-get page :graph) (cadr hit)))
                 (workbench-chiasmus--select level (plist-get page :focus) (cadr hit) nil (nth 2 hit))))
              ((eq hit 'inspect) (workbench/chiasmus-section))
              ((eq hit 'example) (workbench/chiasmus-preview t))
              ((eq hit 'links) (workbench/chiasmus-links))
              ((eq hit 'evidence) (workbench/chiasmus-evidence))
              ((eq (car-safe hit) :evidence) (workbench/chiasmus-evidence (cadr hit)))
              ((eq hit 'observe) (workbench/chiasmus-observe))
              ((eq hit 'languages) (workbench/chiasmus-languages))
              ((eq (car-safe hit) :size) (workbench/chiasmus-size (cadr hit)))
              ((or (numberp hit) (memq hit '(fit centre mini))) (workbench/chiasmus-camera hit pos))
              ((memq (car-safe hit) '(:left :right)) (workbench-chiasmus--inspect hit))
              ((symbolp hit) (workbench-chiasmus--level hit))
              ((and (memq level '(repo folder)) (eq hit (plist-get page :target))
                    (not (plist-get page :relation))) (workbench/chiasmus-down))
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

(workbench-view-bind-keys
 workbench-chiasmus-mode-map
 '((("h" "j" "k" "l" "<left>" "<down>" "<up>" "<right>") workbench/chiasmus-direction)
   ("RET" workbench/chiasmus-enter) (("DEL" "<backspace>") workbench/chiasmus-up)
   ("p" workbench/chiasmus-preview) ("i" workbench/chiasmus-impact)
   ("d" workbench/chiasmus-definitions)
   (("s" [remap evil-snipe-s]) workbench/chiasmus-source)
   ("x" workbench/chiasmus-flow) (("^" "<home>") workbench/chiasmus-start)
   (("$" "<end>") workbench/chiasmus-end)
   (("<prior>" "<next>") workbench/chiasmus-page)
   ("m" workbench/chiasmus-map) ("M" workbench/chiasmus-languages) ("." workbench/chiasmus-here)
   ("D" workbench/chiasmus-data)
   ("a" workbench/chiasmus-links)
   ("e" workbench/chiasmus-evidence) ("o" workbench/chiasmus-observe)
   (("[" "]") workbench/chiasmus-example)
   (("z -" "C--" "s--" "C-x C--" "z +" "z =" "C-+" "C-=" "s-+" "s-=" "C-x C-+" "C-x C-="
     "z 0" "C-0" "s-0" "C-x C-0") workbench/chiasmus-size)
   (("+" "=" "-" "0" "c" "H" "J" "K" "L" "S-<left>" "S-<right>" "S-<up>" "S-<down>")
    workbench/chiasmus-camera)
   (("TAB" "<tab>") workbench/chiasmus-section)
   (("/" "f" [remap evil-snipe-f]) workbench/chiasmus-find) (("r" "g") workbench/chiasmus-refresh)
   (("S" [remap evil-snipe-S]) workbench/chiasmus-setup) ("?" workbench/find-action)
   (("v" "C-c v") workbench/chiasmus-toggle-text)
   ("<mouse-movement>" workbench/chiasmus-hover)
   (("<wheel-up>" "<wheel-down>" "<mouse-4>" "<mouse-5>" "<pinch>") workbench/chiasmus-wheel)
   (("<down-mouse-1>" "<double-down-mouse-1>") workbench/chiasmus-press)
   ("<mouse-1>" workbench/chiasmus-click) ("q" workbench/chiasmus-hide))
 'workbench-chiasmus-mode)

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
                  (file (plist-get anchor :file))
                  (sql (and file (equal (file-name-extension file) "sql"))))
             (setq workbench-chiasmus--origin origin workbench-chiasmus--anchor anchor)
             (cond ((or (not graph) (and sql (not workbench-chiasmus--data))
                        (not (equal workbench-chiasmus--policy workbench-context-exclude-regexp))
                        (and file (not (workbench-graph-find graph file)))
                        (and old (not anchor) workbench-chiasmus--source-only))
                    (setq workbench-chiasmus--page nil workbench-chiasmus--source-only (and file t)
                          workbench-chiasmus--data
                          (or sql (and workbench-chiasmus--data
                                       (or (not file) (and (workbench-chiasmus--data-anchor) t)))))
                    (workbench/chiasmus-refresh))
                   ;; Scrolling or editing a mapped file does not abandon
                   ;; a pinned route.  Dot visits the new editor location.
                   ((or workbench-chiasmus--data (equal old anchor)
                        (eq (plist-get workbench-chiasmus--page :level) 'flow))
                    (workbench-chiasmus--redraw))
                   (t (workbench-chiasmus--restore graph nil))))))))))

(provide 'workbench-chiasmus)
;;; chiasmus.el ends here
