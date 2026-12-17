;;; system/core.el -*- lexical-binding: t; -*-

;; Error handling convention for workbench modules:
;; - Interactive commands signal `user-error' (clean message, no debugger).
;; - Internal functions let errors propagate — don't catch unless you can
;;   handle meaningfully (Henney).
;; - `condition-case' only where recovery is possible (e.g. windmove fallback).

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

(defvar workbench/profile
  (let ((profile (or ;; Prefer daemon name — env var is unreliable across macOS daemon restarts
                     (let ((name (daemonp)))
                       (when (and (stringp name)
                                  (string-prefix-p "workbench-" name))
                         (substring name (length "workbench-"))))
                     (getenv "WORKBENCH_PROFILE")
                     "personal")))
    (if (member profile workbench/valid-profiles)
        profile
      (display-warning 'workbench (format "Unknown profile '%s', defaulting to personal" profile) :warning)
      "personal"))
  "Active Emacs Workbench profile.")

(defun workbench--load-profile-file (file)
  "Load profile FILE from the workbench profiles directory when it exists."
  (let ((path (expand-file-name file (expand-file-name "profiles" doom-user-dir))))
    (when (file-exists-p path)
      (load path nil 'nomessage))))

(defvar workbench/default-ai-tool "claude"
  "Default AI tool for the active workbench profile. Overridden by profile files.")

(defvar workbench/command-centre-view 'ic
  "Which command centre view to render: 'ic (default) or 'team-lead.
Set in profile files to switch between individual contributor and team lead dashboards.")

(defvar workbench-code-root "~/code/"
  "Root directory containing git repositories.
Used by terminals (fallback root), repos workspace, and command centre.")

(workbench--load-profile-file (concat workbench/profile ".el"))
(workbench--load-profile-file "local.el")
(workbench--load-profile-file "secrets.el")

(defun workbench/show-profile ()
  "Show the active Emacs Workbench profile."
  (interactive)
  (message "Workbench profile: %s" workbench/profile))

(defun workbench/show-default-ai-tool ()
  "Show the default AI tool for the active workbench profile."
  (interactive)
  (message "Workbench default AI tool: %s" workbench/default-ai-tool))

