;;; trace-source.el --- Local graph transport and checked source locations -*- lexical-binding: t; -*-

(require 'workbench-async-eval)
(require 'workbench-project-context
         (expand-file-name "project-context" (file-name-directory (macroexp-file-name))))
(require 'subr-x)
(declare-function workbench-shell-git-environment "../tools/shell")
(defvar doom-user-dir)

(defcustom workbench-trace-program nil
  "Absolute path to the trusted Workbench launcher, or nil to use the installation."
  :group 'workbench :type '(choice (const nil) file) :risky t)

(defun workbench-trace--launcher ()
  (let* ((bundled (expand-file-name "../bin/workbench" (file-truename doom-user-dir)))
         (program (or workbench-trace-program
                      (and (file-executable-p bundled) bundled)
                      (executable-find "workbench"))))
    (unless (and program (file-name-absolute-p program) (not (file-remote-p program))
                 (file-regular-p program) (file-executable-p program))
      (user-error "Set workbench-trace-program to the Workbench bin/workbench launcher"))
    program))

(defun workbench-trace-source-path (scope name)
  "Convert NAME relative to SCOPE's package to a checkout-relative path."
  (substring (concat (workbench-context--scope-root scope) name)
             (length (workbench-context--scope-checkout scope))))

(defun workbench-trace-source-root-p (scope)
  "Recheck a retained SCOPE before a job, including a map with no editor file."
  (let* ((root (workbench-context--scope-root scope))
         (prefix (workbench-trace-source-path scope "")))
    (and (workbench-context--profile-p scope)
         (equal root (workbench-context--directory root))
         (workbench-context--inside-p root (workbench-context--scope-checkout scope))
         (or (string-empty-p prefix) (not (workbench-context--excluded-p prefix))))))

(defun workbench-trace-source-file (scope name &optional since)
  "Recheck NAME at the point of use, including symlinks swapped since analysis."
  (let ((root (workbench-context--scope-root scope)))
    (unless (and (stringp name) (not (string-empty-p name))
                 (not (file-name-absolute-p name))
                 (not (string-match-p (rx (or cntrl (seq (or string-start "/") "."))) name))
                 (not (workbench-context--excluded-p (workbench-trace-source-path scope name))))
      (user-error "Trace location outside the allowed project"))
    (let ((file (expand-file-name name root)))
      (unless (and (equal file (file-truename file))
                   (workbench-context--inside-p file root)
                   (file-regular-p file))
        (user-error "Location moved or outside the project. Refresh with g"))
      (when since
        (let ((attributes (file-attributes file)))
          (when (or (not attributes) (> (file-attribute-size attributes) 2000000)
                    (time-less-p since (file-attribute-modification-time attributes)))
            (user-error "The saved file changed. Refresh with g"))))
      file)))

(defun workbench-trace--line (line)
  "Move to saved LINE if it exists."
  (goto-char (point-min))
  (unless (and (= 0 (forward-line (1- line))) (not (eobp)))
    (user-error "Location moved on disk. Refresh with g")))

(defun workbench-trace--position (file line)
  "Locate saved LINE of FILE in the current buffer without moving point.
In a modified buffer, accept only a unique exact match for that line."
  (let ((visible-start (point-min)) (visible-end (point-max)))
    (save-restriction
      (widen)
      (save-excursion
        (if (not (buffer-modified-p))
            (workbench-trace--line line)
          (let* ((text (with-temp-buffer
                         (insert-file-contents file)
                         (workbench-trace--line line)
                         (buffer-substring-no-properties (point) (line-end-position))))
                 (pattern (concat "^" (regexp-quote text) "$")))
            (goto-char (point-min))
            (unless (and (not (string-blank-p text))
                         (let ((case-fold-search nil))
                           (and (re-search-forward pattern nil t)
                                (not (save-excursion (re-search-forward pattern nil t))))))
              (user-error "Saved line %d changed or repeats. Check unsaved edits" line))
            (beginning-of-line)))
        (unless (and (<= visible-start (point)) (< (point) visible-end))
          (user-error "The location is outside the narrowing. Widen the source first"))
        (point)))))

(defun workbench-trace-source-location (scope name line since recheck)
  "Locate saved LINE in NAME. Call RECHECK after running file hooks."
  (let* ((file (workbench-trace-source-file scope name since))
         (buffer (find-file-noselect file)))
    (funcall recheck)
    (unless (and (buffer-live-p buffer)
                 (equal file (workbench-trace-source-file scope name since))
                 (equal file (buffer-local-value 'buffer-file-name buffer))
                 (verify-visited-file-modtime buffer))
      (user-error "The buffer and saved file differ. Review the disk changes first"))
    (cons buffer (with-current-buffer buffer (workbench-trace--position file line)))))

(defvar-local workbench-trace-source--request nil)

(defun workbench-trace-source-problem (status)
  "Explain an exit STATUS shared by Trace and Chiasmus without disclosing stderr."
  (pcase status
    (64 "Emacs cannot find Node.js. Put Node.js 22+ on PATH and restart the daemon.")
    (65 "Emacs needs a working Node.js 22 or newer. Check node -v and restart the daemon.")
    (66 "Chiasmus is not installed in this Workbench checkout.")
    (67 "The Emacs Lisp parser could not read a test definition.")
    (68 "Git could not list tracked files. Open a local Git checkout.")
    (69 "No supported tracked source files here. Check the folder and exclusions.")
    (70 "Map too large. Open a smaller package from Dired.")
    (71 "This file is untracked. Choose a saved file tracked by Git.")
    (72 "Unsupported source type. Choose a supported code file or open the project map.")
    ('failed "Could not start the Workbench launcher. Check workbench-trace-program.")))

(defun workbench-trace-source-cancel ()
  "Retire this buffer's request. Give setup a chance to clean its staging area."
  (let ((request workbench-trace-source--request))
    (setq workbench-trace-source--request nil)
    (if (and (eq (car request) 'setup) (processp (cdr request)) (process-live-p (cdr request)))
        (interrupt-process (cdr request))
      (workbench-async-cancel (current-buffer)))))

(defun workbench-trace-source-setup (scope callback)
  "Run an explicitly approved setup outside SCOPE. Only return an exit status."
  (let* ((program (workbench-trace--launcher))
         (default-directory (file-name-directory program))
         (view (current-buffer))
         (token (list 'setup)))
    (workbench-trace-source-cancel)
    (setq workbench-trace-source--request token)
    (workbench-async-run
     view (list program "setup-trace")
     (lambda (status _)
       (when (buffer-live-p view)
         (with-current-buffer view
           (when (eq workbench-trace-source--request token)
             (setq workbench-trace-source--request nil)
             (when (workbench-context--profile-p scope)
               (funcall callback status))))))
     :started (lambda (process) (setcdr token process))
     :timeout 300 :limit 65536 :label "Chiasmus setup" :private t)))

(defun workbench-trace-source-run (scope source args callback)
  "Run the local graph query ARGS under SCOPE. SOURCE restricts the language.
Resolve any extra path exclusions in Emacs before reading files. Deliver only
the current request to CALLBACK in the original buffer, with no diagnostics."
  (let* ((view (current-buffer))
         (program (workbench-trace--launcher))
         (policy workbench-context-exclude-regexp)
         (token (list scope)))
    (unless (workbench-trace-source-root-p scope)
      (user-error "Project outside the current profile or scope"))
    (when source (workbench-trace-source-file scope source))
    (setq workbench-trace-source--request token)
    (cl-labels
        ((launch (&rest options)
           ;; The exclusion read and the later scan must see the same index.
           (let ((default-directory (workbench-context--scope-root scope))
                 (process-environment (workbench-shell-git-environment)))
             (apply #'workbench-async-run view options)))
         (accept (fn)
           (when (buffer-live-p view)
             (with-current-buffer view
               (when (and (eq token workbench-trace-source--request)
                          (workbench-context--profile-p scope))
                 (if (and (equal policy workbench-context-exclude-regexp)
                          (workbench-trace-source-root-p scope))
                     (funcall fn)
                   (workbench-trace-source-cancel)
                   (funcall callback 'exclusions ""))))))
         (run (exclusions)
           (launch
            (append (list program "trace")
                    (when source (list (concat "--source=" source)))
                    (when exclusions '("--exclude-stdin")) args)
            (lambda (status text)
              (accept (lambda ()
                        (setq workbench-trace-source--request nil)
                        (funcall callback status text))))
            :input exclusions :timeout 20 :limit 2000000 :label "Trace" :private t)))
      (if (not policy) (run nil)
        (launch
         '("git" "-c" "core.fsmonitor=false" "ls-files" "--cached" "-z" "--")
         (lambda (status names)
           (accept
            (lambda ()
              (if (not (eq status 0)) (funcall callback 'exclusions "")
                (let ((blocked (seq-filter
                                (lambda (path)
                                  (workbench-context--excluded-p
                                   (workbench-trace-source-path scope path)))
                                (split-string names "\0" t))))
                  (run (string-join blocked "\0")))))))
         :label "Trace exclusions" :timeout 5 :limit 4000000 :private t)))))

(provide 'workbench-trace-source)
;;; trace-source.el ends here
