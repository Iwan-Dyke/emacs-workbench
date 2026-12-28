;;; test/test-helper.el --- Doom stubs and test infrastructure -*- lexical-binding: t; -*-

;; Provides minimal Doom Emacs stubs so workbench modules can be loaded in
;; batch Emacs without the full Doom framework. Tests run against real source
;; rather than copying functions.

(require 'ert)
(require 'cl-lib)
(require 'seq)
(require 'dired)

;;; ── Paths ──────────────────────────────────────────────────────────────────

(defvar workbench-test-root
  (file-name-directory (directory-file-name (file-name-directory load-file-name)))
  "Root directory of the emacs-workbench project.")

(defvar doom-user-dir
  (expand-file-name "doom/" workbench-test-root)
  "Points to the repo's doom/ directory (stub for Doom's variable).")

(defvar workbench-test--emacs-directory
  (file-name-as-directory (make-temp-file "workbench-unit-" t))
  "Temporary Emacs state directory for the batch tests.")

;; Emacs may abbreviate the startup directory to "~/...".  Expand it before
;; HOME moves, or relative paths would resolve under the temporary HOME.
(setq default-directory (file-name-as-directory (expand-file-name default-directory))
      command-line-default-directory default-directory)

;; Keep generated Org files, caches and Git configuration away from real data.
(setenv "HOME" (directory-file-name workbench-test--emacs-directory))
(setenv "WORKBENCH_PROFILE" "personal")
(dolist (variable '("XDG_CONFIG_HOME" "XDG_DATA_HOME" "XDG_CACHE_HOME" "XDG_STATE_HOME"))
  (setenv variable (expand-file-name variable workbench-test--emacs-directory)))

;; Modules can write to user-emacs-directory while they load.
(setq user-emacs-directory workbench-test--emacs-directory)
(add-hook 'kill-emacs-hook
          (lambda () (delete-directory workbench-test--emacs-directory t)))

;;; ── Doom Macros (stubs) ────────────────────────────────────────────────────

(defun workbench-test-load-source (file dir &optional noerror)
  "Read FILE from DIR as source even when stale compiled files exist."
  (load (expand-file-name (if (string-suffix-p ".el" file) file (concat file ".el")) dir)
        noerror t t))

(defmacro load! (file &optional dir noerror)
  "Load FILE relative to its containing module, as Doom does."
  `(workbench-test-load-source ,file (or ,dir
                                        (and load-file-name (file-name-directory load-file-name))
                                        doom-user-dir)
                              ,noerror))

(defmacro after! (_feature &rest body)
  "Execute BODY immediately. In real Doom this defers until FEATURE loads."
  (declare (indent 1))
  `(progn ,@body))

(defmacro add-hook! (hook &rest body)
  "Stub — defines any embedded functions but does not add hooks."
  (declare (indent 1))
  (let ((forms (if (and (consp (car body))
                        (memq (caar body) '(defun defun*)))
                   body
                 ;; Single lambda or function reference — just expand the body
                 body)))
    `(progn ,@forms)))

(defmacro map! (&rest _args)
  "Stub — keybinding macro. No-op in tests."
  nil)

(defmacro set-formatter! (&rest _args)
  "Stub — formatter registration. No-op in tests."
  nil)

(defmacro doom! (&rest _args)
  "Stub — module declaration. No-op in tests."
  nil)

(defmacro use-package! (_name &rest _args)
  "Stub — package configuration macro. No-op in tests."
  nil)

;;; ── Doom Workspace Stubs ───────────────────────────────────────────────────

(defvar workbench-test--workspaces '()
  "List of workspace names that exist in the test environment.
Override in individual tests to simulate workspace state.")

(defvar workbench-test--current-workspace "main"
  "Current workspace name for the test environment.")

(defun +workspace-exists-p (name)
  "Return non-nil if NAME is in `workbench-test--workspaces'."
  (member name workbench-test--workspaces))

(defun +workspace-current-name ()
  "Return the test environment's current workspace name."
  workbench-test--current-workspace)

(defun +workspace-switch (_name &optional _create)
  "Stub — no-op in tests."
  nil)

(defun +workspace/new ()
  "Stub — no-op in tests."
  nil)

(defun +workspace/display ()
  "Stub — no-op in tests."
  nil)

(defun +workspaces-delete-associated-workspace-h (&rest _)
  "Stub — hook function that Doom defines."
  nil)

;;; ── Doom Variables ─────────────────────────────────────────────────────────

(defvar doom-modules '()
  "Stub — empty module list.")

(defvar doom-disabled-packages '()
  "Stub — no disabled packages.")

(defvar doom-init-ui-hook nil
  "Stub — UI init hook (not run in tests).")

(defvar persp-mode nil
  "Stub — persp-mode not active in tests.")

(defvar persp-auto-save-opt 1
  "Stub — persp auto-save option.")

(defvar persp-activated-functions nil
  "Stub — persp activation hook.")

;;; ── Feature Stubs ──────────────────────────────────────────────────────────

;; Stub only the packages supplied by the batch harness.  Missing required
;; libraries and errors while loading real source must still fail the suite.
(provide 'treemacs)
(provide 'treemacs-evil)
(provide 'nerd-icons)
(unless (fboundp 'nerd-icons-mdicon)
  (defun nerd-icons-mdicon (name &rest _) name))
(unless (fboundp 'nerd-icons-octicon)
  (defun nerd-icons-octicon (name &rest _) name))
(unless (fboundp 'nerd-icons-faicon)
  (defun nerd-icons-faicon (name &rest _) name))
(unless (fboundp 'nerd-icons-devicon)
  (defun nerd-icons-devicon (name &rest _) name))
(unless (fboundp 'nerd-icons-codicon)
  (defun nerd-icons-codicon (name &rest _) name))

;; Treemacs stubs
(unless (fboundp 'treemacs-get-local-window)
  (defun treemacs-get-local-window () nil))
(unless (fboundp 'treemacs-select-window)
  (defun treemacs-select-window () nil))
(unless (fboundp 'treemacs--canonical-path)
  (defun treemacs--canonical-path (p) p))
(unless (fboundp 'treemacs-is-path)
  (defun treemacs-is-path (_p &rest _) nil))
(unless (fboundp 'treemacs-do-add-project-to-workspace)
  (defun treemacs-do-add-project-to-workspace (&rest _) nil))
(unless (fboundp 'treemacs-do-remove-project-from-workspace)
  (defun treemacs-do-remove-project-from-workspace (&rest _) nil))
(unless (fboundp 'treemacs-current-workspace)
  (defun treemacs-current-workspace () nil))
(unless (fboundp 'treemacs-workspace->projects)
  (defun treemacs-workspace->projects (_ws) nil))
(unless (fboundp 'treemacs-project->path)
  (defun treemacs-project->path (_p) nil))
(unless (fboundp 'treemacs-follow-mode)
  (defun treemacs-follow-mode (&rest _) nil))
(unless (fboundp 'treemacs-git-mode)
  (defun treemacs-git-mode (&rest _) nil))

;; Vterm stubs
(unless (fboundp 'vterm-mode)
  (defun vterm-mode () nil))
(unless (fboundp 'vterm)
  (defun vterm (&optional _name) (get-buffer-create "*vterm*")))
(unless (fboundp 'vterm-send-string)
  (defun vterm-send-string (&rest _) nil))
(unless (fboundp 'vterm-send-return)
  (defun vterm-send-return () nil))

;; Evil stubs
(unless (fboundp 'evil-define-key)
  (defun evil-define-key (&rest _) nil))
(unless (fboundp 'evil-set-initial-state)
  (defun evil-set-initial-state (&rest _) nil))

;;; ── Module Loading Helpers ─────────────────────────────────────────────────

(defun workbench-test-load-module (path)
  "Load a module from PATH relative to doom-user-dir."
  (workbench-test-load-source path doom-user-dir))

;; Load the real core with only the tracked profile defaults.  In a developer
;; checkout the profiles directory can also contain private local and secrets files.
(let ((core (expand-file-name "modules/system/core.el" doom-user-dir))
      (registry (expand-file-name "modules/system/workspace-registry.el" doom-user-dir))
      (profile (expand-file-name "profiles/personal.el" doom-user-dir))
      (doom-user-dir workbench-test--emacs-directory))
  (make-directory (expand-file-name "profiles" doom-user-dir) t)
  (copy-file profile (expand-file-name "profiles/personal.el" doom-user-dir) t)
  (load core nil t t)
  (load registry nil t t)
  (workbench--load-profile-settings))
(workbench-test-load-module "modules/tools/shell")
(workbench-test-load-module "modules/tools/display")
(workbench-test-load-module "modules/tools/popup")
(workbench-test-load-module "modules/tools/async-eval")

;;; ── Test Utilities ─────────────────────────────────────────────────────────

(defun workbench-test-fresh-emacs (form)
  "Evaluate FORM before any other suite can load a missing dependency."
  (let ((default-directory workbench-test-root))
    (with-temp-buffer
      (unless (eq 0 (call-process (expand-file-name invocation-name invocation-directory)
                                  nil t nil "-Q" "--batch" "-L" "test" "-l" "test-helper"
                                  "--eval" (prin1-to-string form)))
        (ert-fail (buffer-string))))))

(defmacro workbench-test-with-temp-file (var content &rest body)
  "Create a temp file with CONTENT, bind path to VAR, execute BODY, clean up."
  (declare (indent 2))
  `(let ((,var (make-temp-file "wb-test-")))
     (unwind-protect
         (progn
           (with-temp-file ,var
             (insert ,content))
           ,@body)
       (delete-file ,var))))

(defmacro workbench-test-with-temp-dir (var &rest body)
  "Create a temp directory, bind path to VAR, execute BODY, clean up."
  (declare (indent 1))
  `(let ((,var (make-temp-file "wb-test-" t)))
     (unwind-protect
         (progn ,@body)
       (delete-directory ,var t))))

(defun workbench-test-wait-for (predicate &optional timeout)
  "Process events until PREDICATE succeeds or TIMEOUT seconds pass."
  (let ((deadline (+ (float-time) (or timeout 10))) result)
    (while (and (not (setq result (funcall predicate))) (< (float-time) deadline))
      (accept-process-output nil 0.05))
    result))

(provide 'test-helper)
;;; test-helper.el ends here
