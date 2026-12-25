;;; system/keybindings.el -*- lexical-binding: t; -*-

(defvar evil-emacs-state-map)
(defvar evil-motion-state-map)
(defvar evil-normal-state-map)
(defvar evil-visual-state-map)
(defvar org-agenda-mode-map)
(defvar treemacs-mode-map)
(defvar vterm-keymap-exceptions)
(defvar vterm-mode-map)
(defvar workbench-ai-terminal-tool)
(declare-function workbench/ai-codex-transcript "../workflows/ai")
(declare-function workbench/ai-scroll-up "../workflows/ai")
(declare-function evil-window-down "ext:evil-commands")
(declare-function evil-window-up "ext:evil-commands")
(declare-function evil-local-set-key "ext:evil-core")
(declare-function general-define-key "ext:general")
(declare-function vterm-send-escape "ext:vterm")
(declare-function vterm-yank "ext:vterm")
(declare-function org-agenda-clock-in "org-agenda")
(declare-function org-agenda-clock-out "org-agenda")
(declare-function org-agenda-deadline "org-agenda")
(declare-function org-agenda-earlier "org-agenda")
(declare-function org-agenda-filter-by-tag "org-agenda")
(declare-function org-agenda-later "org-agenda")
(declare-function org-agenda-next-line "org-agenda")
(declare-function org-agenda-open-link "org-agenda")
(declare-function org-agenda-previous-line "org-agenda")
(declare-function org-agenda-quit "org-agenda")
(declare-function org-agenda-redo "org-agenda")
(declare-function org-agenda-schedule "org-agenda")
(declare-function org-agenda-switch-to "org-agenda")
(declare-function org-agenda-todo "org-agenda")
(declare-function workbench/toggle-popup-terminal "../tools/terminals")
(declare-function workbench/window-left "interface")
(declare-function workbench/window-right "interface")

(map! :leader
      :desc "Toggle project tree" "e" #'workbench/open-project-tree
      :desc "Search web in Emacs" "s w" #'workbench/web-search

      (:prefix-map ("w" . "workbench")
       :desc "Home (PACE at work)" "h" #'workbench/open-home
       :desc "Resume personal projects" "u" #'workbench/resume
       :desc "Remember personal next step" "m" #'workbench/remember-project
       :desc "Weeknote workspace" "n" #'workbench/open-weeknote-workspace
       :desc "Project dashboard" "d" #'workbench/show-project-dashboard
       :desc "Show profile" "p" #'workbench/show-profile
       :desc "Show default AI tool" "a" #'workbench/show-default-ai-tool
       :desc "Open startup workspaces" "s" #'workbench/open-startup-workspaces
       :desc "Resize windows" "r" #'workbench/resize-mode
       :desc "Switch theme" "t" #'workbench/switch-theme
       :desc "View slides" "v" #'workbench/open-slides
       :desc "PowerPoint library" "l" #'workbench/open-slide-library
       :desc "Web browser" "b" #'workbench/open-web
       :desc "Repos dashboard" "g" #'workbench/open-repos)

      (:prefix-map ("n" . "notes")
       :desc "Open KNOT" "k" #'workbench/open-knot
       :desc "Open agenda" "a" #'workbench-org/open-agenda
       :desc "Weeknote" "w" #'workbench-org/open-weeknote
       :desc "Find node" "f" #'org-roam-node-find
       :desc "Insert link" "i" #'org-roam-node-insert
       :desc "Backlinks" "b" #'org-roam-buffer-toggle
       :desc "Capture" "c" #'org-capture
       :desc "Discover ADRs" "d" #'workbench-org/discover-adrs
       :desc "Open jira.org" "j" #'workbench-org/open-jira-file)

      (:prefix-map ("t" . "terminals")
       :desc "New terminal workspace" "t" #'workbench/open-terminal-workspace
       :desc "Toggle popup terminal" "p" #'workbench/toggle-popup-terminal
       :desc "Toggle Claude pane" "c" #'workbench/toggle-project-claude
       :desc "Toggle Kiro pane" "k" #'workbench/toggle-project-kiro
       :desc "Toggle Codex pane" "x" #'workbench/toggle-project-codex)

      (:prefix-map ("a" . "AI")
       :desc "Open default AI workspace" "a" #'workbench/open-default-ai-workspace
       :desc "Toggle default AI project pane" "p" #'workbench/toggle-project-ai
       :desc "Share or stop sharing this project" "s" #'workbench/toggle-ai-context
       :desc "Preview AI context" "v" #'workbench/preview-ai-context
       :desc "Trace flow and impact" "t" #'workbench/trace
       :desc "Copy code review prompt" "r" #'workbench/copy-ai-review-prompt)

      (:prefix ("g" . "git")
       :desc "Toggle popup magit" "g" #'workbench/toggle-popup-magit)

      (:prefix ("f" . "files")
       :desc "Open file manager (Dirvish)" "m" #'workbench/open-files)

      (:prefix ("p" . "projects")
       :desc "Open project workspace" "o" #'workbench/open-project-workspace-full-layout
       :desc "Open project (no layout)" "O" #'workbench/open-project-workspace-dwim))

(map! :nvm "C-h" #'workbench/window-left
      :nvm "C-j" #'evil-window-down
      :nvm "C-k" #'evil-window-up
      :nvm "C-l" #'workbench/window-right)

;; Doom's workspaces module binds C-t to +workspace/new in
;; `evil-normal-state-map'. Use general-override-mode-map which has higher
;; priority than evil state maps, making it immune to persp re-assertion.
(after! persp-mode
  (define-key evil-normal-state-map (kbd "C-t") nil)
  (define-key evil-visual-state-map (kbd "C-t") nil)
  (define-key evil-motion-state-map (kbd "C-t") nil))

;; Fallback for before general loads
(map! :nvm "C-t" #'workbench/toggle-popup-terminal)

;; Authoritative binding — general-override-mode-map wins over all evil state maps
(after! general
  (general-define-key :keymaps 'override :states '(normal visual motion)
    "C-t" #'workbench/toggle-popup-terminal))

;; ── Global coverage for window navigation and popup terminal ──────────────
;;
;; The :nvm bindings above only cover normal/visual/motion states. Treemacs
;; uses a custom `treemacs' evil state and some special buffers use `emacs'
;; state (e.g. command-centre, magit-popup). Bind C-t and C-h/j/k/l in those
;; additional states so navigation works from ANY pane in the workspace.

(after! treemacs
  (evil-define-key 'treemacs treemacs-mode-map
    (kbd "C-t") #'workbench/toggle-popup-terminal
    (kbd "C-h") #'workbench/window-left
    (kbd "C-j") #'evil-window-down
    (kbd "C-k") #'evil-window-up
    (kbd "C-l") #'workbench/window-right))

;; Emacs state: covers special-mode buffers (command centre, help, etc.)
;; NOTE: C-h is intentionally NOT bound here — it shadows the Emacs help
;; system in emacs-state buffers. Use C-l or other window commands instead.
(define-key evil-emacs-state-map (kbd "C-t") #'workbench/toggle-popup-terminal)
(define-key evil-emacs-state-map (kbd "C-j") #'evil-window-down)
(define-key evil-emacs-state-map (kbd "C-k") #'evil-window-up)
(define-key evil-emacs-state-map (kbd "C-l") #'workbench/window-right)

(defun workbench--bind-vterm-evil-keys (mode &rest _)
  "Preserve workbench navigation and paste bindings in vterm Evil state maps."
  (when (eq mode 'vterm)
    (evil-define-key 'normal vterm-mode-map
      "p" #'vterm-yank
      "P" #'vterm-yank)
    (evil-define-key 'insert vterm-mode-map
      (kbd "C-h") #'workbench/window-left
      (kbd "C-j") #'evil-window-down
      (kbd "C-k") #'evil-window-up
      (kbd "C-l") #'workbench/window-right
      (kbd "C-t") #'workbench/toggle-popup-terminal
      (kbd "C-y") #'vterm-yank)))

;; Evil Collection assigns its own insert bindings when vterm loads.
(add-hook 'evil-collection-setup-hook #'workbench--bind-vterm-evil-keys)

(defun workbench--bind-ai-terminal-keys ()
  "Bind AI menu and scrollback keys, keeping bare Escape for Evil."
  (evil-local-set-key 'insert (kbd "M-<escape>") #'vterm-send-escape)
  (evil-local-set-key 'normal (kbd "C-u") #'workbench/ai-scroll-up)
  (when (equal workbench-ai-terminal-tool "codex")
    (evil-local-set-key 'insert (kbd "C-c t") #'workbench/ai-codex-transcript)))

(add-hook 'workbench-ai-terminal-hook #'workbench--bind-ai-terminal-keys)

(after! vterm
  (setq vterm-keymap-exceptions
        (delete-dups (append '("C-t" "C-h" "C-j" "C-k" "C-l") vterm-keymap-exceptions)))
  (map! :map vterm-mode-map
        "C-c C-c" #'vterm-send-C-c
        "C-h" #'workbench/window-left
        "C-j" #'evil-window-down
        "C-k" #'evil-window-up
        "C-l" #'workbench/window-right
        "C-t" #'workbench/toggle-popup-terminal)

  ;; Paste into vterm — evil-paste-after fails because vterm buffers are
  ;; read-only. Override p/P/C-y/Cmd+v to use vterm-yank which sends the
  ;; kill-ring content through the pty to the running process.
  (workbench--bind-vterm-evil-keys 'vterm)
  (map! :map vterm-mode-map
        "s-v" #'vterm-yank)

  ;; Keep both Escape alternatives available in all terminals.
  (evil-set-initial-state 'vterm-mode 'insert)
  (map! :map vterm-mode-map
        "C-<escape>" #'vterm-send-escape
        "C-c <escape>" #'vterm-send-escape))

;;; ── Org Agenda ─────────────────────────────────────────────────────────────

(after! org-agenda
  (evil-set-initial-state 'org-agenda-mode 'normal)
  (evil-define-key 'normal org-agenda-mode-map
    "j" #'org-agenda-next-line
    "k" #'org-agenda-previous-line
    (kbd "RET") #'org-agenda-switch-to
    "o" #'org-agenda-open-link
    "t" #'org-agenda-todo
    "s" #'org-agenda-schedule
    "d" #'org-agenda-deadline
    "r" #'org-agenda-redo
    "q" #'org-agenda-quit
    "i" #'org-agenda-clock-in
    "O" #'org-agenda-clock-out
    "/" #'org-agenda-filter-by-tag
    "f" #'org-agenda-later
    "b" #'org-agenda-earlier))
