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

;; Discovery uses real prefixes.  Changing what which-key displays never
;; unbinds a key or consumes the next event.
(defvar which-key-idle-delay)
(defvar which-key-replacement-alist)
(defvar which-key-highlighted-command-list)
(defvar workbench/profile)
(defvar workbench/default-ai-tool)
(defvar +dashboard-menu-sections)
(defvar doom-leader-map)

(defcustom workbench-short-key-menus t
  "Offer a short first page for Space and Ctrl-X.
Set this to nil to display the full menus.  SPC + switches for this
session.  SPC h b b lists bindings regardless of this setting."
  :type 'boolean :group 'workbench)

(defun workbench/toggle-key-menus ()
  "Switch the Space and Ctrl-X hints between short and full for this session."
  (interactive)
  (setq workbench-short-key-menus (not workbench-short-key-menus))
  (message "%s key menus. Press SPC + to switch back"
           (if workbench-short-key-menus "Short" "Full")))

(defconst workbench--space-hints
  '(("?" "Find an action" "Find an action") ("+" "Show short menus" "Show full menus")
    ("a" "group:AI" "AI assistants") ("t" "group:terminals" "Terminals")
    ("p" "group:project" "Projects") ("g" "group:git" "Git") ("f" "group:file" "Files")
    ("b" "group:buffer" "Buffers") ("e" "Toggle project tree" "Toggle file tree")
    ("c" "group:code" "Code") ("n" "group:notes" "Notes & KNOT") ("s" "group:search" "Search")
    ("w" "group:workbench" "Windows & tools") ("TAB" "group:workspace" "Workspaces")
    ("SPC" "Find file in project" "Find project file") ("/" "Search project" "Search project")
    ("h" "group:help" "Help") (":" "M-x" "All commands") ("q" "group:quit/session" "Quit"))
  "Key, original description and concise label for the Space menu.")

;; Keep the built-in groups useful on a laptop.  These keys only control
;; visibility.  Read the actual descriptions so local overrides stay true.
(defconst workbench--short-groups
  '(("f" "f" "r" "m" "s" "S" "R" "y")
    ("b" "b" "B" "k" "l" "n" "p" "N" "x")
    ("p" "p" "o" "O" "f" "s" "S" "r" "c" "T")
    ("g" "g" "b" "B" "L" "S" "U" "/")
    ("c" "d" "D" "i" "k" "r" "f" "a" "x" "c")
    ("s" "s" "B" "d" "f" "i" "p" "w")
    ("TAB" "TAB" "." "`" "n" "r" "d" "[" "]")
    ("h" "b" "k" "m" "w" "x" "e" "h" "r")
    ("q" "f" "q" "r" "s" "l")))

(defconst workbench--short-labels
  '(("helpful-key" . "Explain a key") ("describe-key" . "Explain a key")
    ("where-is" . "Find a command's keys") ("describe-mode" . "Explain this mode")
    ("helpful-command" . "Explain a command") ("doom/help" . "Doom help")
    ("view-echo-area-messages" . "Recent messages") ("group:bindings" . "Shortcuts")
    ("group:reload" . "Reload")
    ("embark-bindings" . "All key bindings") ("which-key-show-major-mode" . "This mode")
    ("which-key-show-minor-mode-keymap" . "Minor mode shortcuts")
    ("which-key-show-keymap" . "Choose a keymap") ("which-key-show-top-level" . "Top level")
    ("which-key-show-full-keymap" . "Full keymap")
    ("Find file" . "Open file") ("Yank file path" . "Copy file path")
    ("Kill buffer" . "Close buffer") ("Kill this workspace" . "Close workspace")
    ("Delete frame" . "Close frame") ("LSP Rename" . "Rename symbol")
    ("LSP Execute code action" . "Code actions") ("Magit switch branch" . "Switch branch")
    ("Magit buffer log" . "File history") ("Magit dispatch" . "More Git actions")))

(defconst workbench--control-x-hints
  '(("Find an action" . "Find an action") ("Home" . "Home")
    ("find-file" . "Open file") ("save-buffer" . "Save changes")
    ("workbench-knot-save" . "Save KNOT note") ("write-file" . "Save as")
    ("org-save-all-org-buffers" . "Save all Org buffers")
    ("consult-buffer" . "Switch buffer") ("switch-to-buffer" . "Switch buffer")
    ("kill-buffer" . "Close buffer") ("mark-whole-buffer" . "Select all")
    ("undo" . "Undo") ("other-window" . "Next pane")
    ("split-window-below" . "Split below") ("split-window-right" . "Split right")
    ("+vterm/split-below" . "Terminal below") ("+vterm/split-right" . "Terminal right")
    ("balance-windows" . "Balance panes") ("delete-other-windows" . "Keep only this pane")
    ("+workspace/close-window-or-workspace" . "Close pane or workspace")
    ("org-metaright" . "Move or demote")
    ("evil-markdown-shift-right-line" . "Indent or demote")
    ("evil-shift-right-line" . "Indent line")
    ("company-files" . "Complete file path") ("company-yasnippet" . "Complete snippet")))

(defun workbench--key-hint (pair)
  "Give a compact label to a which-key PAIR or omit it from the popup."
  (cond
   ((member (cdr pair) '("keyboard-quit" "doom/escape"))
    (when (string-suffix-p " <escape>" (car pair))
      (cons (string-replace "<escape>" "Esc" (car pair)) "Cancel")))
   ((not workbench-short-key-menus) pair)
   (t
    (pcase (split-string (car pair))
      (`("C-x" "ESC" "ESC") nil)
      (`("C-x" ,_)
       (when-let* ((hint (cdr (assoc (cdr pair) workbench--control-x-hints))))
         (cons (car pair) hint)))
      (`(,_ ,key)
       ;; which-key also asks for each submenu title with a blank description.
       (when-let* ((entry (assoc key workbench--space-hints)))
         (cond ((member (cdr pair) (list "" (cadr entry))) (cons (car pair) (nth 2 entry)))
               (t pair))))
      ((and `(,_ "a" ,(and key (or "a" "p")))
            (guard (member (cdr pair) '("Open AI workspace" "Toggle default AI pane"))))
       (let ((tool (default-value 'workbench/default-ai-tool)))
         (if (member tool '("codex" "kiro" "claude"))
             (cons (car pair) (concat (if (equal key "a") "Workspace · " "Default pane · ")
                                      (capitalize tool)))
           pair)))
      (`(,_ "w" ,(or "m" "u"))
       (and (equal (default-value 'workbench/profile) "personal") pair))
      ((and `(,_ ,group ,key)
            (let allowed (cdr (assoc group workbench--short-groups)))
            (guard (and allowed (not (member key allowed))))) nil)
      (_ (cons (car pair) (or (cdr (assoc (cdr pair) workbench--short-labels)) (cdr pair))))))))

(setq which-key-idle-delay 0.35)
(with-eval-after-load 'which-key
  (add-to-list 'which-key-highlighted-command-list '("\\`Find an action\\'" . success))
  ;; Doom chains replacements.  A second copy after a config reload would
  ;; filter the labels produced by the first one as unknown commands.
  (setq which-key-replacement-alist
        (seq-remove (lambda (rule) (eq (cdr-safe rule) #'workbench--key-hint))
                    which-key-replacement-alist))
  (add-to-list 'which-key-replacement-alist
               (cons (list (rx string-start
                               (or (seq "C-x " (or (+ (not " ")) "ESC ESC"))
                                   (seq (optional "M-") "SPC "
                                        (optional (or "h b " (seq (+ (not " ")) " ")))
                                        (+ (not " "))))
                               string-end))
                     #'workbench--key-hint)))

(when (boundp '+dashboard-menu-sections)
  (add-to-list '+dashboard-menu-sections
               '("Find an action" :icon "?" :action workbench/find-action :key "SPC ?")))

(map! :desc "Find an action" "C-x ?" #'workbench/find-action)
(map! :desc "Home" "C-x H" #'workbench/open-home)
(map! :leader
      :desc "Close workspace" "TAB d" #'workbench/close-workspace
      :desc "Find an action" "?" #'workbench/find-action
      :desc "Show short menus" "+" #'workbench/toggle-key-menus
      :desc "Toggle project tree" "e" #'workbench/open-project-tree
      :desc "Search web in Emacs" "s w" #'workbench/web-search

      (:prefix-map ("w" . "workbench")
       :desc "Home" "h" #'workbench/open-home
       :desc "Resume personal projects" "u" #'workbench/resume
       :desc "Remember personal next step" "m" #'workbench/remember-project
       :desc "Weeknote workspace" "n" #'workbench/open-weeknote-workspace
       :desc "Project dashboard" "d" #'workbench/show-project-dashboard
       :desc "Show profile" "p" #'workbench/show-profile
       :desc "Show default AI tool" "a" #'workbench/show-default-ai-tool
       :desc "Open startup workspaces" "s" #'workbench/open-startup-workspaces
       :desc "Close this pane" "0" #'workbench/close-pane
       :desc "Keep only this pane" "1" #'delete-other-windows
       :desc "Split below" "2" #'split-window-below
       :desc "Split right" "3" #'split-window-right
       :desc "Balance panes" "=" #'balance-windows
       :desc "Resize panes" "r" #'workbench/resize-mode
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

      ;; Extend Doom's maps in place.  A named :prefix here replaces the
      ;; entire group, hiding built-ins such as f f, p f and g b.
      :desc "Toggle Git status"       "g g" #'workbench/toggle-popup-magit
      :desc "Open file manager"       "f m" #'workbench/open-files
      :desc "Save file"               "f s" #'save-buffer
      :desc "Open coding layout"      "p o" #'workbench/open-project-workspace-full-layout
      :desc "Open project dashboard"  "p O" #'workbench/open-project-workspace-dwim
      :desc "Search project"          "p s" #'+default/search-project
      :desc "Save project files"      "p S" #'projectile-save-project-buffers)

(map! :leader :when (equal (default-value 'workbench/profile) "work")
      :desc "Open PACE" "w c" #'workbench/open-pace)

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
  (dolist (group '("a" "b" "c" "f" "g" "h" "n" "p" "q" "s" "t" "w" "TAB"))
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

;; Graphical frames distinguish this from C-g. TTY users have SPC a g.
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
