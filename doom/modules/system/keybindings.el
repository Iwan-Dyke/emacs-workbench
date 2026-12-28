;;; system/keybindings.el -*- lexical-binding: t; -*-

(defvar evil-emacs-state-map)
(defvar evil-insert-state-map)
(defvar evil-markdown-mode-map)
(defvar evil-motion-state-map)
(defvar evil-org-agenda-mode-map)
(defvar evil-org-mode-map)
(defvar evil-normal-state-map)
(defvar evil-visual-state-map)
(defvar org-agenda-mode-map)
(defvar org-mode-map)
(defvar treemacs-mode-map)
(defvar vterm-keymap-exceptions)
(defvar vterm-mode-map)
(defvar workbench-ai-terminal-tool)
(declare-function workbench/ai-codex-transcript "../workflows/ai")
(declare-function workbench/ai-scroll-up "../workflows/ai")
(declare-function evil-window-down "ext:evil-commands")
(declare-function evil-window-up "ext:evil-commands")
(declare-function evil-local-set-key "ext:evil-core")
(declare-function evil-get-auxiliary-keymap "ext:evil-core")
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
(declare-function workbench/toggle-chiasmus "../workflows/chiasmus")
(declare-function workbench/window-left "interface")
(declare-function workbench/window-right "interface")

(load! "key-hints")
(defvar workbench/profile)
(defvar +dashboard-menu-sections)
(defvar doom-leader-map)
(defvar workbench--workspace-destinations)
(defvar workbench-workspace-actions)
(declare-function workbench-workspace-available-p "workspace-registry")
(declare-function workbench-visit-workspace "../workflows/home")

;; The pinned Org-roam exposes node find/insert as autoloads but omits
;; the backlinks command. It must also work as the first Notes action.
(autoload 'org-roam-buffer-toggle "org-roam" nil t)

(when (boundp '+dashboard-menu-sections)
  (add-to-list '+dashboard-menu-sections
               '("Find an action" :icon "?" :action workbench/find-action :key "SPC ?")))

(map! :desc "Find an action" "C-x ?" #'workbench/find-action)

;; Keep the opt-in check in Find an action independent of the preview it opens.
(defvar workbench-ai-preview-mode-map)
(declare-function workbench-view-bind-keys "../tools/display")
(with-eval-after-load 'workbench-ai-context-preview
  (workbench-view-bind-keys workbench-ai-preview-mode-map '(("?" workbench/find-action))))
(map! :desc "Home" "C-x H" #'workbench/open-home)
(map! :desc "Close this pane" "C-x 0" #'workbench/close-pane)
(map! :leader
      :desc "Find an action" "?" #'workbench/find-action
      :desc "Show short menus" "+" #'workbench/toggle-key-menus
      :desc "Close workspace" "TAB d" #'workbench/close-workspace
      (:prefix-map ("w" . "workspaces")
       :desc "Home" "h" #'workbench/open-home
       :desc "Find workspace or tab" "/" #'workbench/choose-workspace
       :desc "New blank workspace" "+" #'+workspace/new
       :desc "Close workspace" "x" #'workbench/close-workspace)

      (:prefix-map ("e" . "emacs")
       :desc "Switch theme" "t" #'workbench/switch-theme
       :desc "Show profile" "p" #'workbench/show-profile
       :desc "Show default assistant" "a" #'workbench/show-default-ai-tool
       :desc "Reopen startup workspaces" "s" #'workbench/open-startup-workspaces
       :desc "Short or full menus" "m" #'workbench/toggle-key-menus
       :desc "Toggle full screen" "f" #'toggle-frame-fullscreen
       :desc "Cycle line numbers" "l" #'doom/toggle-line-numbers
       :desc "Wrap long lines" "w" #'visual-line-mode
       :desc "Larger text" "+" #'text-scale-adjust
       :desc "Smaller text" "-" #'text-scale-adjust
       :desc "Reset text size" "0" #'text-scale-adjust)

      ;; Reuse the *same* Doom project map, including module extensions.
      (:prefix-map ("P" . "project")
       :desc "Open coding layout" "o" #'workbench/open-project-workspace-full-layout
       :desc "Open dashboard only" "O" #'workbench/open-project-workspace-dwim
       :desc "Current project dashboard" "h" #'workbench/show-project-dashboard
       :desc "Search project" "s" #'+default/search-project
       :desc "Save project files" "S" #'projectile-save-project-buffers
       (:when (equal (default-value 'workbench/profile) "personal")
        :desc "Remember next step" "m" #'workbench/remember-project))

      (:prefix-map ("p" . "panes")
       :desc "Focus left" "h" #'workbench/window-left
       :desc "Focus down" "j" #'evil-window-down
       :desc "Focus up" "k" #'evil-window-up
       :desc "Focus right" "l" #'workbench/window-right
       :desc "Close this pane" "0" #'workbench/close-pane
       :desc "Keep only this pane" "1" #'delete-other-windows
       :desc "Split below" "2" #'split-window-below
       :desc "Split right" "3" #'split-window-right
       :desc "Balance panes" "=" #'balance-windows
       :desc "Resize panes" "r" #'workbench/resize-mode)

      (:prefix-map ("n" . "notes")
       :desc "Open KNOT" "k" #'workbench/open-knot
       :desc "Open agenda" "a" #'workbench/open-agenda
       :desc "This week's note" "w" #'workbench-org/open-weeknote
       :desc "Find note" "f" #'org-roam-node-find
       :desc "Insert note link" "i" #'org-roam-node-insert
       :desc "Toggle backlinks" "b" #'org-roam-buffer-toggle
       :desc "Capture a note" "c" #'org-capture
       :desc "Find project ADRs" "d" #'workbench-org/discover-adrs
       (:when (equal (default-value 'workbench/profile) "work")
        :desc "Open jira.org" "j" #'workbench-org/open-jira-file))

      (:prefix-map ("t" . "terminals")
       :desc "New terminal workspace" "t" #'workbench/open-terminal-workspace
       :desc "Toggle popup terminal" "p" #'workbench/toggle-popup-terminal
       :desc "Toggle Claude pane" "c" #'workbench/toggle-project-claude
       :desc "Toggle Kiro pane" "k" #'workbench/toggle-project-kiro
       :desc "Toggle Codex pane" "x" #'workbench/toggle-project-codex)

      (:prefix-map ("a" . "AI")
       :desc "Open AI workspace" "a" #'workbench/open-default-ai-workspace
       :desc "Toggle default AI pane" "p" #'workbench/toggle-project-ai
       :desc "Toggle Codex pane" "x" #'workbench/toggle-project-codex
       :desc "Toggle Kiro pane" "k" #'workbench/toggle-project-kiro
       :desc "Toggle Claude pane" "c" #'workbench/toggle-project-claude
       :desc "Start/stop project sharing" "s" #'workbench/toggle-ai-context
       :desc "Preview AI context" "v" #'workbench/preview-ai-context
       :desc "Toggle Chiasmus graph" "g" #'workbench/toggle-chiasmus
       :desc "Trace flow and impact" "t" #'workbench/trace
       :desc "Copy code review prompt" "r" #'workbench/copy-ai-review-prompt)

      ;; Extend Doom's other groups in place.
      :desc "Toggle Git status" "g g" #'workbench/toggle-popup-magit
      :desc "Search web in Emacs" "s w" #'workbench/web-search
      :desc "Toggle Chiasmus graph" "c g" #'workbench/toggle-chiasmus
      :desc "Trace flow and impact" "c T" #'workbench/trace
      :desc "Toggle file tree" "f t" #'workbench/open-project-tree
      :desc "Browse files here" "f m" #'workbench/open-files
      :desc "Present slides" "f v" #'workbench/open-slides
      :desc "Save file" "f s" #'save-buffer)

;; New project and terminal tabs have no Home tile.  Other entries are
;; compatibility routes. A locally registered letter always wins over them.
(defconst workbench--extra-workspace-keys
  '(("o" "Open coding project" workbench/open-project-workspace-full-layout)
    ("O" "Open project dashboard" workbench/open-project-workspace-dwim)
    ("T" "New terminal" workbench/open-terminal-workspace)
    ("b" "Web start page" workbench/open-web)
    ("c" "Open PACE" workbench/open-pace "work")
    ("g" "Repos dashboard" workbench/open-repos)
    ("l" "Slide library" workbench/open-slide-library)
    ("m" "Remember next step" workbench/remember-project "personal")
    ("v" "Present slides" workbench/open-slides)))

(defun workbench--bind-workspace-keys ()
  "Rebuild the inherited shortcuts from this profile's registration metadata.
Never call status or launch functions.  Keep user bindings in the child map."
  (when-let* (((boundp 'doom-leader-map))
              (map (lookup-key doom-leader-map "w"))
              ((keymapp map)))
    (let ((keys (make-sparse-keymap)) actions)
      (pcase-dolist (`(,key ,label ,command . ,profiles) workbench--extra-workspace-keys)
        (when (or (null profiles) (member (default-value 'workbench/profile) profiles))
          (define-key keys key (cons label command))))
      (pcase-dolist (`(,id . ,spec) workbench--workspace-destinations)
        (when-let* ((key (plist-get spec :key))
                    ((workbench-workspace-available-p id)))
          (let* ((label (plist-get spec :label))
                 (command (lambda () (interactive) (workbench-visit-workspace id))))
            (define-key keys key (cons label command))
            (push (list (concat "SPC w " key) command (concat "Open workspace · " label)
                        (concat "home tile open resume " (plist-get spec :description)
                                " " (plist-get spec :keywords))) actions))))
      (set-keymap-parent map keys)
      (setq workbench-workspace-actions (nreverse actions)))))

(workbench--bind-workspace-keys)
(add-hook 'workbench-workspace-registration-hook #'workbench--bind-workspace-keys)

;; Muscle memory for common project and pane shortcuts.  Only teach the
;; canonical routes in the short menus.  Never shadow a pane or a Home tile.
(when (boundp 'doom-leader-map)
  (pcase-dolist (`(,source ,destination ,letters)
                 '(("P" "p" "oOfpsScTi") ("p" "w" "0123=")))
    (when-let* ((target (lookup-key doom-leader-map destination))
                ((keymapp target)))
      (dolist (letter (string-to-list letters))
        (let* ((key (char-to-string letter))
               (command (lookup-key doom-leader-map (concat source key))))
          (when (and (commandp command) (not (lookup-key target key)))
            (define-key target key command)))))))

;; Escape on a graphical keyboard is distinct from Emacs' ESC (Meta)
;; prefix.  Leave existing commands and the terminal's ESC prefix intact.
(defun workbench--prefix-cancel (map)
  "Let Esc or C-g back out of MAP without an undefined-key error."
  (when (keymapp map)
    (dolist (key (list [escape] (kbd "C-g")))
      (unless (lookup-key map key)
        (define-key map key #'keyboard-quit)))))

(workbench--prefix-cancel ctl-x-map)
(when (boundp 'doom-leader-map)
  (workbench--prefix-cancel doom-leader-map)
  (dolist (group '("a" "b" "c" "e" "f" "g" "h" "n" "p" "P" "q" "s" "t" "w" "TAB"))
    (workbench--prefix-cancel (lookup-key doom-leader-map (kbd group)))))

(defun workbench--align-insert-keys (map)
  "Move stock insert commands in Evil MAP to capital letters after C-x.
Let Open and Save reach the buffer's handlers, including KNOT's writer.
Keep C-t available for the terminal even in Org and Markdown."
  (dolist (entry '(("C-x C-f" "C-x F" company-files)
                   ("C-x C-s" "C-x S" company-yasnippet)))
    (let ((key (kbd (car entry))) (alternate (kbd (cadr entry))))
      (when (and (eq (lookup-key map key) (nth 2 entry))
                 (not (lookup-key map alternate)))
        (define-key map alternate (nth 2 entry))
        (define-key map key nil))))
  (let ((indent (lookup-key map (kbd "C-t")))
        (prefix (lookup-key map (kbd "C-x"))))
    (when (and (memq indent '(evil-shift-right-line org-metaright evil-markdown-shift-right-line))
               (or (not prefix) (and (keymapp prefix) (not (lookup-key prefix "T")))))
      (define-key map (kbd "C-x T") indent)
      (define-key map (kbd "C-t") #'workbench/toggle-popup-terminal))))

(with-eval-after-load 'evil
  (workbench--align-insert-keys evil-insert-state-map))

(with-eval-after-load 'evil-markdown
  (when-let* ((map (evil-get-auxiliary-keymap evil-markdown-mode-map 'insert)))
    (workbench--align-insert-keys map)))

(with-eval-after-load 'evil-org
  (when-let* ((map (evil-get-auxiliary-keymap evil-org-mode-map 'insert)))
    (workbench--align-insert-keys map))
  ;; Evil Collection inherits these two bindings from Outline.  Org has
  ;; ] h and [ h for the same headings.  Leave Outline itself alone.
  (when-let* ((map (evil-get-auxiliary-keymap org-mode-map 'normal nil t)))
    (when (eq (lookup-key map (kbd "C-j")) 'outline-forward-same-level)
      (define-key map (kbd "C-j") nil))
    (when (eq (lookup-key map (kbd "C-k")) 'outline-backward-same-level)
      (define-key map (kbd "C-k") nil))))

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

;; Graphical frames distinguish this from C-g. TTY users have SPC c g.
(define-key global-map (kbd "C-S-g") #'workbench/toggle-chiasmus)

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
        (delete-dups (append '("C-t" "C-S-g" "C-h" "C-j" "C-k" "C-l") vterm-keymap-exceptions)))
  (map! :map vterm-mode-map
        "C-c C-c" #'vterm-send-C-c
        "C-h" #'workbench/window-left
        "C-j" #'evil-window-down
        "C-k" #'evil-window-up
        "C-l" #'workbench/window-right
        "C-S-g" #'workbench/toggle-chiasmus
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

;; Doom enables Evil Org's motion state in Agenda.  Remove only its
;; redundant item shortcuts, letting the global pane keys through.
(with-eval-after-load 'evil-org-agenda
  (when-let* ((map (evil-get-auxiliary-keymap evil-org-agenda-mode-map 'motion)))
    (pcase-dolist (`(,key ,other ,command)
                   '(("C-j" "g j" org-agenda-next-item)
                     ("C-k" "g k" org-agenda-previous-item)))
      (when (and (eq (lookup-key map (kbd key)) command)
                 (eq (lookup-key map (kbd other)) command))
        (define-key map (kbd key) nil)))))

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
