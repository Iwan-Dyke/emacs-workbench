;;; project-context.el --- Local editor scope and project boundaries -*- lexical-binding: t; -*-

;; Trace and local navigation can resolve paths without acquiring an AI grant.
;; Grants, preview and live query policy stay in ai-context.el.
(require 'cl-lib)
(require 'project)
(require 'subr-x)
(require 'workbench-editor-context
         (expand-file-name "../tools/editor-context" (file-name-directory (macroexp-file-name))))
(declare-function +workspace-current "ext:workspaces")
(declare-function workbench--workspace-directory "../system/core")
(declare-function workbench--project-ai-window "ai")
(defvar workbench/profile)

(cl-defstruct (workbench-context--scope (:constructor workbench-context--make-scope))
  frame workspace root checkout profile)

(defun workbench-context--profile-p (scope)
  "Only the profile that created SCOPE can use it, regardless of local bindings."
  (and (equal workbench/profile (default-value 'workbench/profile))
       (equal workbench/profile (workbench-context--scope-profile scope))))

(defcustom workbench-context-exclude-regexp nil
  "Additional regexp matching project-relative paths to exclude from AI context."
  :group 'workbench :type '(choice (const nil) regexp) :risky t)

(defun workbench-context--deny (reason)
  "Refuse a query with a fixed REASON, without echoing buffer names or text."
  (signal 'workbench-context-unavailable (list reason)))

(defun workbench-context--editor ()
  "Resolve the selected editor, including when typing in its project AI pane.
Never fall back past an ineligible file to a different editor."
  (let ((window (frame-selected-window)))
    (if (eq window (workbench--project-ai-window))
        (or (get-mru-window nil nil t t)
            (workbench-context--deny 'no-editor))
      window)))

(defun workbench-context--local-file (window)
  "Return the local source filename of WINDOW when safe to inspect."
  (with-current-buffer (window-buffer window)
    (and buffer-file-name
         enable-multibyte-characters
         (not (file-remote-p buffer-file-name))
         (not (buffer-base-buffer))
         (not (window-parameter window 'window-side))
         (derived-mode-p 'prog-mode 'text-mode 'conf-mode)
         (not (derived-mode-p 'org-mode 'special-mode))
         (<= (buffer-size) 2000000)
         buffer-file-name)))

(defun workbench-context--directory (dir)
  "Canonicalize existing local directory DIR, keeping a trailing slash."
  (and dir (not (file-remote-p dir)) (file-directory-p dir)
       (file-name-as-directory (file-truename dir))))

(defun workbench-context--directory-scope (directory)
  "Validate a local project DIRECTORY, without acquiring an editor or AI grant."
  (let ((root (workbench-context--directory directory)))
    (when (or (not root) (equal root "/") (file-equal-p root "~/"))
      (workbench-context--deny 'no-project))
    ;; A workspace opened from Dired may be one package in a monorepo.
    ;; The project agent starts at the Git root. Keep its paths usable
    ;; there without extending the set of eligible editor files.
    (let* ((git (workbench-context--directory (locate-dominating-file root ".git")))
           (checkout (if (or (not git) (equal git "/") (file-equal-p git "~/")) root git)))
      ;; The checkout name itself disappears from all relative paths.
      (when (workbench-context--private-path-p (file-name-nondirectory
                                                (directory-file-name checkout)))
        (workbench-context--deny 'private-project))
      (workbench-context--make-scope
       :frame (selected-frame) :workspace (+workspace-current) :root root :checkout checkout
       :profile (default-value 'workbench/profile)))))

(defun workbench-context--scope ()
  "Choose a local project once, from the editor where the command started."
  (let ((window (workbench-context--editor)))
    (unless (workbench-context--local-file window)
      (workbench-context--deny 'no-editor))
    (workbench-context--directory-scope
     (or (workbench--workspace-directory)
         (with-current-buffer (window-buffer window)
           (when-let* ((project (and (not (file-remote-p default-directory))
                                     (project-current nil))))
             (project-root project)))))))

(defun workbench-context--inside-p (path root)
  "Check canonical PATH is in ROOT without crossing into a nested checkout."
  (and (string-prefix-p root path)
       (let ((dir (if (directory-name-p path) path (file-name-directory path))))
         (while (and dir (not (equal dir root))
                     (not (file-exists-p (expand-file-name ".git" dir))))
           (setq dir (file-name-parent-directory dir)))
         (equal dir root))))

(defun workbench-context--private-path-p (path)
  "Exclude private paths and common credential files, case insensitively."
  (let ((case-fold-search t))
    (or (string-match-p
         (rx (or string-start "/")
             (or "." "id_rsa" "id_ed25519" "id_ecdsa" "id_dsa"
                 (seq (or "secret" "secrets" "credentials" "passwords" "authinfo"
                          "kubeconfig" "local.el" "private")
                      (or string-end "." "/" "-" "_"))))
         path)
        (string-match-p (rx "." (or "gpg" "asc" "pem" "key" "p12" "pfx" "jks" "kdbx")
                            string-end) path))))

(defun workbench-context--excluded-p (path)
  "Apply built-in and user exclusions to a checkout-relative PATH."
  (or (workbench-context--private-path-p path)
      (and workbench-context-exclude-regexp
           (string-match-p workbench-context-exclude-regexp path))))

(defun workbench-context--path (window scope)
  "Return WINDOW's project-relative editor path, or nil if ineligible."
  (when-let* ((file (workbench-context--local-file window))
              (true (file-truename file))
              (checkout (workbench-context--scope-checkout scope))
              (relative (and (workbench-context--inside-p true (workbench-context--scope-root scope))
                             (substring true (length checkout)))))
    (when (and (not (workbench-context--excluded-p relative))
               (not (workbench-context--excluded-p (file-relative-name file checkout)))
               (not (file-symlink-p file))
               (let ((visited (buffer-local-value 'buffer-file-truename (window-buffer window))))
                 ;; Emacs abbreviates a true name under the user's home to ~/.
                 (or (not visited) (equal true (expand-file-name visited)))))
      relative)))

(provide 'workbench-project-context)
;;; project-context.el ends here
