;;; system/core.el -*- lexical-binding: t; -*-

;; Error handling convention for workbench modules:
;; - Interactive commands signal `user-error' (clean message, no debugger).
;; - Internal functions let errors propagate — don't catch unless you can
;;   handle meaningfully (Henney).
;; - `condition-case' only where recovery is possible (e.g. windmove fallback).

(defgroup workbench nil
  "Emacs Workbench profiles, tools and workflows."
  :group 'applications)

;; ── Environment ──────────────────────────────────────────────────────────────
;;
;; Import the login shell's PATH into the Emacs process. The workbench runs as a
;; macOS daemon (see profile detection below), which inherits only a minimal
;; PATH (/usr/bin:/bin:...) that omits Homebrew (/opt/homebrew/bin). The shell
;; helpers in tools/shell.el call git/just by bare name via `call-process', so
;; without this the project dashboard, repos, and jira modules silently return
;; nil for every git/just-backed section.
;;
;; Must run before any module uses a shell helper. core.el is the first module
;; loaded (see config.el load order), so this is the correct home.
(use-package! exec-path-from-shell
  :when (or (daemonp) (memq window-system '(mac ns)))
  :config
  (exec-path-from-shell-initialize))

(global-auto-revert-mode +1)

;; UK Mac keyboard: right Option passes through for # £ € etc.
;; Left Option remains Meta for Emacs bindings.
(setq ns-right-alternate-modifier 'none)

(defvar workbench/valid-profiles '("personal" "work")
  "List of valid workbench profile names.")

(defun workbench--detect-profile (daemon-name env-profile)
  "Select a profile from DAEMON-NAME, then ENV-PROFILE, then personal.
The daemon name has priority because macOS can retain an old environment."
  (let ((profile (or (and (stringp daemon-name)
                          (string-prefix-p "workbench-" daemon-name)
                          (substring daemon-name (length "workbench-")))
                     env-profile
                     "personal")))
    (if (member profile workbench/valid-profiles)
        profile
      (display-warning 'workbench (format "Unknown profile '%s', defaulting to personal" profile) :warning)
      "personal")))

(defvar workbench/profile
  (workbench--detect-profile (daemonp) (getenv "WORKBENCH_PROFILE"))
  "Active Emacs Workbench profile.")

;; A named daemon may have inherited the other profile's environment.
;; Terminals, including the AI panes, must query their actual daemon.
(setenv "WORKBENCH_PROFILE" workbench/profile)

(defun workbench--load-profile-file (file)
  "Load profile FILE from the workbench profiles directory when it exists."
  (let ((path (expand-file-name file (expand-file-name "profiles" doom-user-dir))))
    (when (file-exists-p path)
      (load path nil 'nomessage))))

(defvar workbench/default-ai-tool "claude"
  "Default AI tool for the active workbench profile. Overridden by profile files.")

(defvar workbench/command-centre-view 'ic
  "Dashboard view, `delivery', `ic', `team-lead' or `jira-canvas'.
Delivery uses workflow cards and a text tree with the Jira board on b.
The canvas view falls back to `team-lead' without graphical canvas support.")

(defvar workbench-code-root "~/code/"
  "Root directory containing git repositories.
Used by terminals (fallback root), repos workspace, and command centre.")

(workbench--load-profile-file (concat workbench/profile ".el"))
(workbench--load-profile-file "local.el")
(workbench--load-profile-file "secrets.el")

(defvar-local workbench--workspace-buffer-role nil
  "Role of a Workbench-owned buffer that should follow a workspace rename.")

(defvar workbench--workspace-directories (make-hash-table :test 'equal)
  "Canonical project directory for each named Workbench workspace.")

(defconst workbench--workspace-destinations
  '((agenda . "agenda") (weeknote . "weeknote") (knot . "KNOT")
    (repos . "repos") (files . "files") (ai . "ai")
    (slides . "slides") (slide-library . "slides") (web . "web"))
  "Reserve tool workspace names even when the profile opens them on demand.")

(defun workbench--workspace-directory ()
  "Return the current workspace's explicit project directory, if any."
  (gethash (+workspace-current-name) workbench--workspace-directories))

(defun workbench--workspace-buffer-name (role &optional workspace)
  "Name a ROLE buffer in WORKSPACE, defaulting to the current workspace."
  (format "*%s:%s*" role (or workspace (+workspace-current-name))))

(defun workbench/show-profile ()
  "Show the active Emacs Workbench profile."
  (interactive)
  (message "Workbench profile: %s" workbench/profile))

(defun workbench/show-default-ai-tool ()
  "Show the default AI tool for the active workbench profile."
  (interactive)
  (message "Workbench default AI tool: %s" workbench/default-ai-tool))

