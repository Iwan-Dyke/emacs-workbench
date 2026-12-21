;;; workflows/trace.el --- Trace saved project code locally -*- lexical-binding: t; -*-

(require 'workbench-async-eval)
(require 'json)
(require 'subr-x)
(require 'thingatpt)
(require 'xref)

(defvar doom-user-dir)
(declare-function +workspace-current "ext:workspaces")
(declare-function workbench--workspace-directory "../system/core")
(declare-function workbench-trace--render "trace-view")
(declare-function workbench-trace--notice "trace-view")

(defcustom workbench-trace-program nil
  "Absolute path to the trusted Workbench launcher, or nil to use the installation."
  :group 'workbench :type '(choice (const nil) file) :risky t)

;; A Trace is owned by a single frame and workspace. Its buffer is also
;; the cancellation key, so a replaced request cannot paint the new view.
(defvar-local workbench-trace--scope nil)
(defvar-local workbench-trace--editor nil)
(defvar-local workbench-trace--source nil)
(defvar-local workbench-trace--target nil)
(defvar-local workbench-trace--from nil)
(defvar-local workbench-trace--data nil)
(defvar-local workbench-trace--watched nil)
(defvar-local workbench-trace--started nil)
(defvar-local workbench-trace--selection nil)

(load! "trace-view")

(defun workbench-trace--launcher ()
  (let* ((bundled (expand-file-name "../bin/workbench" (file-truename doom-user-dir)))
         (program (or workbench-trace-program
                      (and (file-executable-p bundled) bundled)
                      (executable-find "workbench"))))
    (unless (and program (file-name-absolute-p program) (not (file-remote-p program))
                 (file-regular-p program) (file-executable-p program))
      (user-error "Set workbench-trace-program to the Workbench bin/workbench launcher"))
    program))

(defun workbench-trace--symbol (name)
  "Accept a single symbol, never an arbitrary selection of source text."
  (unless (and name (<= 1 (length name) 200)
               (string-match-p (rx string-start (+ (or alnum (any "_./:+?!*<>=#$-"))) string-end) name))
    (user-error "Choose one symbol of up to 200 characters"))
  name)

(defun workbench-trace--at-point (window)
  (with-selected-window window
    (if-let* ((range (workbench-context--selection)))
        (let ((beg (car range)) (end (cdr range)))
          (when (> (- end beg) 202) (user-error "Select only the symbol to trace"))
          (workbench-trace--symbol (string-trim (buffer-substring-no-properties beg end))))
      (thing-at-point 'symbol t))))

(defun workbench-trace--buffer (&optional frame)
  (let ((buffer (frame-parameter frame 'workbench-trace)))
    (and (buffer-live-p buffer)
         (eq (buffer-local-value 'major-mode buffer) 'workbench-trace-mode)
         buffer)))

(defun workbench-trace--discard (frame)
  (when-let* ((buffer (workbench-trace--buffer frame)))
    (kill-buffer buffer)))

(defun workbench-trace--workspace-changed (&rest _)
  (when-let* ((buffer (workbench-trace--buffer))
              (scope (buffer-local-value 'workbench-trace--scope buffer)))
    (unless (eq (+workspace-current) (workbench-context--scope-workspace scope))
      (kill-buffer buffer))))

(defun workbench-trace--workspace-killed (workspace)
  (dolist (frame (frame-list))
    (when-let* ((buffer (workbench-trace--buffer frame))
                (scope (buffer-local-value 'workbench-trace--scope buffer)))
      (when (eq workspace (workbench-context--scope-workspace scope))
        (kill-buffer buffer)))))

(add-hook 'delete-frame-functions #'workbench-trace--discard)
(add-hook 'persp-activated-functions #'workbench-trace--workspace-changed)
(add-hook 'persp-before-kill-functions #'workbench-trace--workspace-killed)

(defun workbench-trace--cleanup ()
  (workbench-async-cancel (current-buffer))
  (when workbench-trace--scope
    (let ((frame (workbench-context--scope-frame workbench-trace--scope)))
      (when (and (frame-live-p frame) (eq (current-buffer) (workbench-trace--buffer frame)))
        (set-frame-parameter frame 'workbench-trace nil)))))

(defun workbench-trace--require-owner ()
  (unless (and workbench-trace--scope
               (eq (current-buffer) (workbench-trace--buffer))
               (eq (current-buffer) (window-buffer))
               (eq (+workspace-current) (workbench-context--scope-workspace workbench-trace--scope))
               (or (not (workbench--workspace-directory))
                   (equal (workbench-context--directory (workbench--workspace-directory))
                          (workbench-context--scope-root workbench-trace--scope))))
    (user-error "Open Trace with SPC a t in this project")))

(defun workbench-trace--checkout-path (name)
  (substring (concat (workbench-context--scope-root workbench-trace--scope) name)
             (length (workbench-context--scope-checkout workbench-trace--scope))))

(defun workbench-trace--file (name)
  "Recheck NAME at the point of use, including symlinks swapped since analysis."
  (let ((root (workbench-context--scope-root workbench-trace--scope)))
    (unless (and (stringp name) (not (string-empty-p name))
                 (not (file-name-absolute-p name))
                 (not (string-match-p (rx (or cntrl (seq (or string-start "/") "."))) name))
                 (not (workbench-context--excluded-p (workbench-trace--checkout-path name))))
      (user-error "Trace location outside the allowed project"))
    (let ((file (expand-file-name name root)))
      (unless (and (equal file (file-truename file))
                   (workbench-context--inside-p file root)
                   (file-regular-p file))
        (user-error "Location moved or outside the project. Refresh with g"))
      file)))

(defun workbench-trace--result (status text)
  "Accept only a supported response. Never evaluate output from the project."
  (condition-case err
      (progn
        (pcase status
          ('timeout (user-error "Timed out. Try tracing a smaller package"))
          ('limit (user-error "Trace too large. Choose a smaller package"))
          ('failed (user-error "Could not start Trace. Check the Workbench launcher"))
          (0 nil)
          (_ (user-error "%s" (if (string-empty-p text) "Trace stopped before it completed"
                                (string-trim (truncate-string-to-width text 800))))))
        (let ((data (json-parse-string text :object-type 'plist :array-type 'list :null-object nil)))
          (unless (and (eq (plist-get data :version) 1)
                       (member workbench-trace--source (plist-get data :scope))
                       (plist-get (plist-get data :target) :name))
            (user-error "Incomplete Trace response. Check the installed version"))
          (setq workbench-trace--data data)
          (workbench-trace--render)))
    (error
     (setq workbench-trace--data nil)
     (workbench-trace--notice (error-message-string err) 'warning))))

(defun workbench-trace--run (launcher &optional exclusions)
  "Run the local graph tool with an argument list. No shell or agent is involved."
  (let ((view (current-buffer))
        (default-directory (workbench-context--scope-root workbench-trace--scope)))
    (workbench-async-run
     view (append (list launcher "trace" (concat "--source=" workbench-trace--source))
                  (when exclusions '("--exclude-stdin"))
                  (when workbench-trace--from (list (concat "--from=" workbench-trace--from)))
                  (list "--" workbench-trace--target))
     (lambda (status text)
       (when (buffer-live-p view)
         (with-current-buffer view (workbench-trace--result status text))))
     :input exclusions :timeout 20 :limit 2000000 :label "Trace")))

(defun workbench/trace-refresh (&optional keep-selection)
  "Rebuild from disk without saving. Interactive refreshes KEEP-SELECTION."
  (interactive (list t))
  (workbench-trace--require-owner)
  (workbench-async-cancel (current-buffer))
  (setq workbench-trace--selection (and keep-selection (get-text-property (point) 'workbench-row))
        workbench-trace--data nil workbench-trace--watched nil
        workbench-trace--started (current-time))
  (workbench-trace--notice "Reading saved files…" 'shadow)
  (condition-case err
      (let ((view (current-buffer))
            (launcher (workbench-trace--launcher))
            (default-directory (workbench-context--scope-root workbench-trace--scope)))
        (workbench-trace--file workbench-trace--source)
        (if (not workbench-context-exclude-regexp)
            (workbench-trace--run launcher)
          ;; Resolve custom Emacs regular expressions before reading any files.
          (workbench-async-run
           view '("git" "-c" "core.fsmonitor=false" "ls-files" "--cached" "-z" "--")
           (lambda (status names)
             (when (buffer-live-p view)
               (with-current-buffer view
                 (if (not (eq status 0))
                     (workbench-trace--notice "Could not check project exclusions" 'warning)
                   (let ((blocked
                          (seq-filter
                           (lambda (name)
                             (workbench-context--excluded-p (workbench-trace--checkout-path name)))
                           (split-string names "\0" t))))
                     (workbench-trace--run launcher (string-join blocked "\0")))))))
           :label "Trace exclusions" :timeout 5 :limit 4000000)))
    (error (workbench-trace--notice (error-message-string err) 'warning))))

(defun workbench/trace (&optional prompt)
  "Trace a selected symbol or the symbol at point. With PROMPT, ask for a name."
  (interactive "P")
  (let* ((scope (condition-case nil (workbench-context--scope)
                  (workbench-context-unavailable (user-error "Trace needs a local project editor"))))
         (editor (workbench-context--editor))
         (path (or (workbench-context--path editor scope)
                   (user-error "Choose a local source file inside this project")))
         (root (workbench-context--scope-root scope))
         (source (file-relative-name (expand-file-name path (workbench-context--scope-checkout scope))
                                     root))
         (name (workbench-trace--at-point editor))
         (target (workbench-trace--symbol
                  (if (or prompt (not name)) (read-string "Trace symbol: " name) name)))
         (buffer (or (workbench-trace--buffer) (generate-new-buffer "*Workbench Trace*"))))
    (with-current-buffer buffer
      (unless (derived-mode-p 'workbench-trace-mode) (workbench-trace-mode))
      (setq default-directory root workbench-trace--scope scope workbench-trace--editor editor
            workbench-trace--source source workbench-trace--target target workbench-trace--from nil))
    (set-frame-parameter nil 'workbench-trace buffer)
    (pop-to-buffer buffer
                   '((display-buffer-in-side-window) (side . bottom) (slot . 2)
                     (window-height . 0.4)))
    (workbench/trace-refresh)))
