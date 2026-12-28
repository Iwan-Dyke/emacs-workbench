# shellcheck shell=bash
# Sourced by test/run-behaviour-tests.sh in the disposable test environment.

test_keybindings() {
    info "── Keybindings ──"

    assert_true "Files, Projects and Git keep the built-in Doom actions next to Workbench" \
        '(with-temp-buffer
           (emacs-lisp-mode)
           (evil-normal-state)
           (cl-every
            (lambda (pair) (eq (key-binding (kbd (car pair))) (cdr pair)))
            (quote (("SPC f f" . find-file) ("SPC f s" . save-buffer)
                    ("SPC f m" . workbench/open-files)
                    ("SPC p p" . projectile-switch-project)
                    ("SPC p f" . projectile-find-file)
                    ("SPC p s" . +default/search-project)
                    ("SPC p S" . projectile-save-project-buffers)
                    ("SPC P p" . projectile-switch-project)
                    ("SPC P f" . projectile-find-file)
                    ("SPC P o" . workbench/open-project-workspace-full-layout)
                    ("SPC P r" . projectile-recentf)
                    ("SPC P k" . projectile-kill-buffers)
                    ("SPC p r" . workbench/resize-mode)
                    ("SPC p k" . evil-window-up)
                    ("SPC p 0" . workbench/close-pane)
                    ("C-x 0" . workbench/close-pane)
                    ("SPC w /" . workbench/choose-workspace)
                    ("SPC w x" . workbench/close-workspace)
                    ("SPC w T" . workbench/open-terminal-workspace)
                    ("SPC c g" . workbench/toggle-chiasmus)
                    ("SPC c T" . workbench/trace)
                    ("SPC f v" . workbench/open-slides)
                    ("SPC g b" . magit-branch-checkout)
                    ("SPC g g" . workbench/toggle-popup-magit)))))'
    assert_true "All registered letters use Home activation in normal, visual and insert states" \
        '(with-temp-buffer
           (emacs-lisp-mode)
           (cl-letf (((symbol-function (quote workbench-workspace-activate)) (function identity)))
             (cl-every
              (lambda (state)
                (evil-change-state state)
                (let ((prefix (if (eq state (quote insert)) "M-SPC w " "SPC w ")))
                  (cl-every
                   (lambda (entry)
                     (when-let* ((key (plist-get (cdr entry) :key)))
                       (let ((command (key-binding (kbd (concat prefix key)))))
                         (if (workbench-workspace-available-p (car entry))
                             (and (commandp command)
                                  (eq (call-interactively command) (car entry)))
                           (not command)))))
                   workbench--workspace-destinations)))
              (quote (normal visual insert)))))'
    assert_true "Close pane refuses the last split from Ctrl-X and Space without changing tabs" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (save-window-excursion
             (delete-other-windows)
             (let ((before (+workspace-list-names)))
               (with-temp-buffer
                 (emacs-lisp-mode)
                 (evil-normal-state)
                 (and (cl-every (lambda (key)
                                  (condition-case nil
                                      (progn (call-interactively (key-binding (kbd key))) nil)
                                    (user-error t)))
                                (quote ("SPC p 0" "C-x 0")))
                      (one-window-p t) (equal before (+workspace-list-names)))))))'
    assert_true "An agent has the same pane under AI and the existing terminal keys" \
        '(cl-every (lambda (key)
                     (let ((agent (lookup-key doom-leader-map (concat "a" key))))
                       (and (commandp agent) (eq agent (lookup-key doom-leader-map (concat "t" key))))))
                   (quote ("x" "k" "c")))'
    assert_true "Typing code keeps Save, Open, terminal and a literal space in reach" \
        '(with-temp-buffer
           (emacs-lisp-mode)
           (evil-insert-state)
           (and (eq (key-binding (kbd "SPC")) (quote self-insert-command))
                (eq (key-binding (kbd "C-t")) (quote workbench/toggle-popup-terminal))
                (eq (key-binding (kbd "C-x C-f")) (quote find-file))
                (eq (key-binding (kbd "C-x C-s")) (quote save-buffer))
                (eq (key-binding (kbd "C-x F")) (quote company-files))
                (eq (key-binding (kbd "C-x S")) (quote company-yasnippet))
                (eq (key-binding (kbd "M-SPC a p")) (quote workbench/toggle-project-ai))))'

    assert_equal "SPC n k → optional KNOT workspace" \
        '(lookup-key doom-leader-map "nk")' "workbench/open-knot"
    assert_true "KNOT needs an explicit profile dataset" \
        '(condition-case nil (progn (workbench/open-knot) nil)
           (user-error (not (member "KNOT" (+workspace-list-names)))))'

    assert_equal "SPC f t → open-project-tree" \
        '(lookup-key doom-leader-map "ft")' \
        "workbench/open-project-tree"

    assert_equal "SPC p o → full layout" \
        '(lookup-key doom-leader-map "po")' \
        "workbench/open-project-workspace-full-layout"

    assert_equal "SPC P h → return to the current project dashboard" \
        '(lookup-key doom-leader-map "Ph")' \
        "workbench/show-project-dashboard"

    assert_true "SPC w t selects the same Weeknote ID as Home from an editor" \
        '(with-temp-buffer
           (emacs-lisp-mode)
           (evil-normal-state)
           (cl-letf (((symbol-function (quote workbench-workspace-activate)) (function identity)))
             (eq (call-interactively (key-binding (kbd "SPC w t"))) (quote weeknote))))'

    assert_equal "SPC g g → popup magit" \
        '(lookup-key doom-leader-map "gg")' \
        "workbench/toggle-popup-magit"

    assert_equal "SPC t p → popup terminal" \
        '(lookup-key doom-leader-map "tp")' \
        "workbench/toggle-popup-terminal"

    assert_equal "SPC t c → project claude" \
        '(lookup-key doom-leader-map "tc")' \
        "workbench/toggle-project-claude"

    assert_equal "SPC t k → project kiro" \
        '(lookup-key doom-leader-map "tk")' \
        "workbench/toggle-project-kiro"

    assert_equal "SPC a a → default AI workspace" \
        '(lookup-key doom-leader-map "aa")' \
        "workbench/open-default-ai-workspace"

    assert_equal "SPC a p → toggle project AI" \
        '(lookup-key doom-leader-map "ap")' \
        "workbench/toggle-project-ai"

    assert_equal "SPC n a → profile agenda" \
        '(lookup-key doom-leader-map "na")' \
        "workbench/open-agenda"

    assert_equal "SPC f m → file manager" \
        '(lookup-key doom-leader-map "fm")' \
        "workbench/open-files"

    assert_true "Org and Markdown keep their editing commands without stealing terminal or pane keys" \
        '(cl-every
          (lambda (entry)
            (with-temp-buffer
              (funcall (car entry))
              (evil-normal-state)
              (and (eq (key-binding (kbd "C-j")) (quote evil-window-down))
                   (eq (key-binding (kbd "C-k")) (quote evil-window-up))
                   (or (not (derived-mode-p (quote org-mode)))
                       (and (eq (key-binding (kbd "] h")) (quote org-forward-heading-same-level))
                            (eq (key-binding (kbd "[ h")) (quote org-backward-heading-same-level))))
                   (progn (evil-insert-state)
                          (and (eq (key-binding (kbd "C-t")) (quote workbench/toggle-popup-terminal))
                               (eq (key-binding (kbd "C-x T")) (cdr entry))
                               (eq (key-binding (kbd "C-x C-s")) (quote save-buffer))
                               (eq (key-binding (kbd "C-x ?")) (quote workbench/find-action)))))))
          (quote ((org-mode . org-metaright) (markdown-mode . evil-markdown-shift-right-line)
                  (emacs-lisp-mode . evil-shift-right-line))))'
}

test_additional_keybindings() {
    info "── Additional Keybindings ──"

    assert_equal "SPC e s → startup workspaces" \
        '(lookup-key doom-leader-map "es")' \
        "workbench/open-startup-workspaces"

    assert_equal "SPC e p → show profile" \
        '(lookup-key doom-leader-map "ep")' \
        "workbench/show-profile"

    assert_equal "SPC e t → switch theme" \
        '(lookup-key doom-leader-map "et")' \
        "workbench/switch-theme"

    assert_equal "SPC t t → terminal workspace" \
        '(lookup-key doom-leader-map "tt")' \
        "workbench/open-terminal-workspace"

    assert_equal "SPC t x → project codex" \
        '(lookup-key doom-leader-map "tx")' \
        "workbench/toggle-project-codex"

    assert_equal "SPC n w → weeknote" \
        '(lookup-key doom-leader-map "nw")' \
        "workbench-org/open-weeknote"

    assert_equal "SPC n f → org-roam find" \
        '(lookup-key doom-leader-map "nf")' \
        "org-roam-node-find"

    assert_equal "SPC n d → discover ADRs" \
        '(lookup-key doom-leader-map "nd")' \
        "workbench-org/discover-adrs"

    assert_equal "SPC p O → project workspace dwim" \
        '(lookup-key doom-leader-map "pO")' \
        "workbench/open-project-workspace-dwim"
}

test_action_search() {
    info "── Finding commands by intent ──"
    assert_true "short menus use real Doom labels and preserve the hidden shortcuts" \
        '(with-temp-buffer
           (emacs-lisp-mode)
           (evil-normal-state)
           (let ((workbench-short-key-menus t)
                 (hints (lambda (key)
                          (mapcar (function which-key--maybe-replace)
                                  (which-key--get-current-bindings (kbd key))))))
             (and (equal (cdr (assoc "SPC ?" (funcall hints "SPC"))) "Find an action")
                  (equal (cdr (assoc "SPC p" (funcall hints "SPC"))) "Panes")
                  (equal (cdr (assoc "SPC P" (funcall hints "SPC"))) "Projects")
                  (equal (cdr (assoc "SPC e" (funcall hints "SPC"))) "Emacs")
                  (equal (cdr (assoc "SPC TAB" (funcall hints "SPC"))) "Open tabs")
                  (equal (cdr (assoc "SPC w" (funcall hints "SPC"))) "Workspaces")
                  (equal (cdr (assoc "SPC w d" (funcall hints "SPC w"))) "Agenda")
                  (not (assoc "SPC w 0" (funcall hints "SPC w")))
                  (equal (cdr (assoc "SPC h k" (funcall hints "SPC h"))) "Explain a key")
                  (equal (cdr (assoc "C-x C-f" (funcall hints "C-x"))) "Open file")
                  (not (assoc "SPC p i" (funcall hints "SPC p")))
                  (commandp (key-binding (kbd "SPC p i")))
                  (let ((workbench-short-key-menus nil))
                    (consp (assoc "SPC p i" (funcall hints "SPC p")))))))'

    assert_true "Space, Ctrl-X and the typing leader open the same finder" \
        '(with-temp-buffer
           (emacs-lisp-mode)
           (cl-every
            (lambda (state)
              (evil-change-state state)
              (let ((leader (if (eq state (quote insert)) "M-SPC" "SPC")))
                (and (eq (key-binding (kbd (concat leader " ?"))) (quote workbench/find-action))
                     (eq (key-binding (kbd "C-x ?")) (quote workbench/find-action))
                     (eq (key-binding (kbd (concat leader " a C-g")) nil t) (quote keyboard-quit)))))
            (quote (normal insert visual))))'

    assert_true "Every advertised short-menu command in an editable file is searchable" \
        '(with-temp-buffer
           (load (expand-file-name "~/bin/key-steps.el") nil t)
           (emacs-lisp-mode)
           (setq buffer-file-name (expand-file-name "example.el" temporary-file-directory))
           (cl-every (lambda (state)
                       (evil-change-state state)
                       (wb-check-short-menu-actions))
                     (quote (normal insert visual))))'

    assert_true "one row teaches the default assistant and shows profile-specific shortcuts" \
        '(with-temp-buffer
           (emacs-lisp-mode)
           (evil-normal-state)
           (let* ((rows (workbench-actions--choices))
                  (label (concat "Open AI beside code · " (capitalize workbench/default-ai-tool)))
                  (item (cdr (assoc label rows))))
             (and (= (cl-count label rows :key (function car) :test (function equal)) 1)
                  (eq (workbench-action-command item) (quote workbench/toggle-project-ai))
                  (equal (workbench-action-keys item)
                         (if (equal workbench/profile "work")
                             (list "SPC a p" "SPC a k" "SPC t k")
                           (list "SPC a p" "SPC a x" "SPC t x")))
                  (eq (not (null (assoc "Open workspace · Resume" rows)))
                      (equal workbench/profile "personal"))
                  (not (assoc "Read ticket details and comments" rows))
                  (not (assoc "Show the KNOT graph" rows)))))'

    assert_true "the live completion table distinguishes shortcut case and ranks everyday requests" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (with-temp-buffer
             (emacs-lisp-mode)
             (evil-normal-state)
             (equal
              (catch (quote answers)
                (minibuffer-with-setup-hook
                    (lambda ()
                      (throw (quote answers)
                             (mapcar
                              (lambda (query)
                                (car (completion-all-completions query minibuffer-completion-table
                                                                nil (length query))))
                              (list "spc tx" "space tk" "ctrl t" "spc po" "SPC p O" "spc w0"
                                    "git" "search project" "all commands" "which key"
                                    "ask ai" "bigger text" "workspaces" "open project"
                                    "spc pr" "spc Pr" "space et" "SPC wn" "todo" "spc wr"
                                    "copy line" "open folder" "wrap text" "line numbers"
                                    "change theme" "type definition"))))
                  (workbench-actions--read (workbench-actions--choices))))
              (list "Open AI beside code · Codex" "Open AI beside code · Kiro" "Toggle terminal"
                    "Open project with coding layout" "Open project without panes" "Close this pane"
                    "Toggle Git status" "Search project code" "Run any Emacs command" "Explain a key"
                    (concat "Open AI beside code · " (capitalize workbench/default-ai-tool))
                    "Make text larger" "Find a workspace or tab" "Open project with coding layout"
                    "Resize panes" "Find recent project files" "Switch theme" "Open workspace · KNOT"
                    "Open workspace · Agenda" "Open workspace · Repos"
                    "Copy to end of line" "Open a folder" "Wrap long lines" "Cycle line numbers"
                    "Switch theme" "Go to type definition"))))'

    assert_true "Finder runs Evil copy, movement and insert commands in an editor" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (save-window-excursion
             (with-temp-buffer
               (switch-to-buffer (current-buffer))
               (emacs-lisp-mode)
               (evil-normal-state)
               (insert "first\nlast")
               (let ((kill-ring nil) (kill-ring-yank-pointer nil)
                     (interprogram-cut-function nil) (interprogram-paste-function nil) direct)
                 (goto-char 3)
                 (execute-kbd-macro (kbd "Y"))
                 (setq direct (car kill-ring) kill-ring nil kill-ring-yank-pointer nil)
                 (goto-char (point-max))
                 (execute-kbd-macro
                  (vconcat (kbd "SPC ?") "first line" (kbd "RET 0 l l SPC ?") "copy line" (kbd "RET")))
                 (and (equal direct "rst")
                      (equal (car kill-ring) direct)
                      (progn (execute-kbd-macro
                              (vconcat (kbd "SPC ?") "last line" (kbd "RET SPC ?")
                                       "type end line" (kbd "RET") "!"))
                             (eq evil-state (quote insert)))
                      (equal (buffer-string) "first\nlast!"))))))'

    assert_true "real completion starts typing, splits right from Insert and closes only the split" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (save-window-excursion
             (let ((editor (generate-new-buffer " *action test*")))
               (unwind-protect
                   (progn
                     (delete-other-windows)
                     (switch-to-buffer editor)
                     (emacs-lisp-mode)
                     (evil-normal-state)
                     (execute-kbd-macro (vconcat (kbd "SPC ?") "start typing" (kbd "RET") "one two"))
                     (and (eq evil-state (quote insert))
                          (equal (buffer-string) "one two")
                          (progn
                            (execute-kbd-macro (vconcat (kbd "C-x ?") "split right" (kbd "RET")))
                            (and (= (length (window-list)) 2) (window-in-direction (quote right))))
                          (progn
                            (execute-kbd-macro (vconcat (kbd "M-SPC ?") "close pane" (kbd "RET")))
                            (and (one-window-p t) (eq (window-buffer) editor)))
                          (progn
                            (execute-kbd-macro (vconcat (kbd "C-x ?") "leave insert" (kbd "RET")))
                            (eq evil-state (quote normal)))
                          (progn
                            (execute-kbd-macro (kbd "SPC ? RET"))
                            (and (one-window-p t) (eq (window-buffer) editor)
                                 (equal (buffer-string) "one two")))))
                 (when (buffer-live-p editor)
                   (with-current-buffer editor (set-buffer-modified-p nil))
                   (kill-buffer editor))))))'
}

test_evil_states() {
    info "── Evil States ──"

    # Command centre should be in normal state
    if [[ "$PROFILE" == "work" ]]; then
        assert_equal "CC buffer evil state is normal" \
            '(with-current-buffer "*command-centre*" evil-state)' \
            "normal"
    fi

    assert_equal "C-t toggles the popup in normal state" \
        '(with-temp-buffer
           (evil-local-mode 1)
           (evil-normal-state)
           (key-binding (kbd "C-t")))' \
        "workbench/toggle-popup-terminal"
}

test_vterm_bindings() {
    info "── vterm TUI Bindings ──"

    # Start in insert state for typing, with bare Escape reserved for Evil.
    assert_equal "vterm-mode initial evil state is insert" \
        '(evil-initial-state (quote vterm-mode))' \
        "insert"

    # C-<escape> sends a real Escape to the process (single chord)
    assert_equal "C-<escape> → vterm-send-escape" \
        '(lookup-key vterm-mode-map (kbd "C-<escape>"))' \
        "vterm-send-escape"

    # C-c <escape> is the prefix-style fallback for the same
    assert_equal "C-c <escape> → vterm-send-escape" \
        '(lookup-key vterm-mode-map (kbd "C-c <escape>"))' \
        "vterm-send-escape"

    # C-c C-c still sends SIGINT to the process
    assert_equal "C-c C-c → vterm-send-C-c" \
        '(lookup-key vterm-mode-map (kbd "C-c C-c"))' \
        "vterm-send-C-c"

    assert_true "vterm insert keys resolve to workbench navigation and paste" \
        '(with-current-buffer (format "*%s*" workbench/default-ai-tool)
           (and (eq evil-state (quote insert))
                (eq (key-binding (kbd "C-x ?")) (quote workbench/find-action))
                (eq (key-binding (kbd "M-SPC ?")) (quote workbench/find-action))
                (eq (key-binding (kbd "M-SPC a p")) (quote workbench/toggle-project-ai))
                (equal (mapcar (lambda (key) (key-binding (kbd key)))
                               (list "C-h" "C-j" "C-k" "C-l" "C-t" "C-y"))
                       (quote (workbench/window-left evil-window-down evil-window-up
                               workbench/window-right workbench/toggle-popup-terminal vterm-yank)))))'
}

test_window_navigation() {
    info "── Window Navigation ──"

    # C-h/j/k/l should be bound in normal and visual states
    assert_equal "C-h bound in normal state" \
        '(lookup-key evil-normal-state-map (kbd "C-h"))' \
        "workbench/window-left"

    assert_equal "C-l bound in normal state" \
        '(lookup-key evil-normal-state-map (kbd "C-l"))' \
        "workbench/window-right"

    assert_equal "C-j bound in normal state" \
        '(lookup-key evil-normal-state-map (kbd "C-j"))' \
        "evil-window-down"

    assert_equal "C-k bound in normal state" \
        '(lookup-key evil-normal-state-map (kbd "C-k"))' \
        "evil-window-up"

    # C-t should be in emacs state too
    assert_equal "C-t bound in emacs state" \
        '(lookup-key evil-emacs-state-map (kbd "C-t"))' \
        "workbench/toggle-popup-terminal"

    # vterm should have C-h/j/k/l in exceptions
    assert_not_nil "vterm-keymap-exceptions includes C-h" \
        '(member "C-h" vterm-keymap-exceptions)'

    assert_not_nil "vterm-keymap-exceptions includes C-t" \
        '(member "C-t" vterm-keymap-exceptions)'
    assert_true "C-S-g stays in Emacs for the Chiasmus graph" \
        '(and (member "C-S-g" vterm-keymap-exceptions)
              (eq (lookup-key vterm-mode-map (kbd "C-S-g")) (quote workbench/toggle-chiasmus)))'
}

test_theme() {
    info "── Theme ──"

    assert_not_nil "a theme is loaded" \
        '(car custom-enabled-themes)'

    if [[ "$PROFILE" == "work" ]]; then
        assert_equal "work profile uses wayne-tech theme" \
            '(car custom-enabled-themes)' \
            "workbench-wayne-tech"
    fi

    # Check the faces Doom actually resolves, including theme inheritance.
    assert_true "all themes keep secondary text and selected rows legible" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (let ((original workbench/default-theme))
             (cl-labels
                 ((linear (channel)
                    (let ((x (/ channel 65535.0)))
                      (if (<= x 0.04045) (/ x 12.92) (expt (/ (+ x 0.055) 1.055) 2.4))))
                  (luminance (color)
                    (apply (function +)
                           (cl-mapcar (lambda (v weight) (* weight (linear v)))
                                      (color-values color) (quote (0.2126 0.7152 0.0722)))))
                  (pixel-luminance (pixel)
                    (luminance (format "#%06x" (logand #xffffff pixel))))
                  (readable (ink fill)
                    (>= (/ (+ 0.05 (pixel-luminance ink)) (+ 0.05 (pixel-luminance fill))) 4.5))
                  (board (role) (workbench-cc-canvas--colour role))
                  (console-contrast (palette)
                    (and
                     (not (= (plist-get palette :active) (plist-get palette :bad)))
                     (seq-every-p
                      (lambda (role)
                        (readable (plist-get palette role) (plist-get palette :focus)))
                      (quote (:fg :muted :accent :active :good :warn :bad)))
                     (seq-every-p
                      (lambda (ink)
                        (readable ink (workbench-canvas-mix (board :focused) ink 0.15)))
                      (list (board :decoration) (board :dim)))))
                  (select-theme (theme)
                    (cl-letf (((symbol-function (quote completing-read))
                               (lambda (&rest _) (workbench--theme-label theme))))
                      (workbench/switch-theme))))
               (unwind-protect
                   (seq-every-p
                    (lambda (theme)
                      (select-theme theme)
                      (let ((background (luminance (face-background (quote default)))))
                        (let* ((row (quote workbench-selected-row))
                               (fill (luminance (face-background row nil t)))
                               (text (luminance (face-foreground row nil t))))
                          (and (>= (/ (+ 0.05 fill) (+ 0.05 background)) 3)
                               (>= (/ (+ 0.05 fill) (+ 0.05 text)) 4.5)
                               (or (not (eq theme (quote workbench-matrix)))
                                   (readable (board :dim) (board :focused)))
                               (or (not (get theme (quote workbench-canvas-design)))
                                   (console-contrast (workbench-canvas-palette)))
                               (seq-every-p
                                (lambda (face)
                                  (>= (/ (+ 0.05 (luminance (face-foreground face nil t)))
                                         (+ 0.05 background)) 4.5))
                                (quote (shadow font-lock-comment-face line-number)))))))
                    workbench/themes)
                 (select-theme original)))))'

    if [[ $(timeout "$TIMEOUT" emacsclient --socket-name "$SOCKET" --eval \
        '(image-type-available-p (quote svg))' 2>/dev/null) == nil ]]; then
        info "This Emacs lacks SVG support. Exercising the text dashboard."
    fi
    assert_true "a theme switch preserves dashboard position, rendering and terminal spacing" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (with-temp-buffer
             (workbench-cc-mode)
             (let* ((original workbench/default-theme)
                    (alternate (if (eq original (quote workbench-matrix))
                                   (quote workbench-wayne-tech) (quote workbench-matrix)))
                    (workbench-cc--buffer-name (buffer-name))
                    (svg (image-type-available-p (quote svg)))
                    (workbench/command-centre-view (quote ic))
                    (workbench-cc--data (list :time "today" :infra
                                              (list :containers (make-list 45 "test"))))
                    (terminal (get-buffer (format "*%s*" workbench/default-ai-tool))))
               (if svg
                   (progn
                     (setq workbench-cc--last-viewport (list 900 380 1))
                     (apply (function workbench-cc--render-svg)
                            workbench-cc--data workbench-cc--last-viewport))
                 (workbench-cc--render workbench-cc--data))
               (forward-line 6)
               (let ((before (get-text-property (point-min) (quote display))))
                 (unwind-protect
                     (progn
                       (workbench--load-theme alternate)
                       (and (if svg
                                (and before
                                     (not (equal before (get-text-property (point-min) (quote display)))))
                              (and (not before) (not (nth 2 workbench-cc--last-viewport))
                                   (string-search "Docker" (buffer-string))))
                            (= (line-number-at-pos) 7)
                            (buffer-live-p terminal)
                            (not (buffer-local-value (quote line-spacing) terminal))))
                   (workbench--load-theme original))))))'
}

test_resize_mode() {
    info "── Window Resize ──"

    # Resize functions should exist
    assert_true "resize-left is a command" \
        '(commandp #'"'"'workbench/resize-left)'

    assert_true "resize-right is a command" \
        '(commandp #'"'"'workbench/resize-right)'

    assert_true "resize-mode is a command" \
        '(commandp #'"'"'workbench/resize-mode)'

    # SPC p r should be bound
    assert_equal "SPC p r → resize mode" \
        '(lookup-key doom-leader-map "pr")' \
        "workbench/resize-mode"

    # Resize mode actually changes window width
    assert_true "resize-mode changes window width" \
        '(with-selected-frame (seq-find #'"'"'display-graphic-p (frame-list))
           (save-window-excursion
             (delete-other-windows)
             (split-window-horizontally)
             (let ((before (window-total-width)))
               (workbench/resize-mode)
               (call-interactively (key-binding [left]))
               (workbench--resize-exit)
               (not (= before (window-total-width))))))'

    # Resize exit clears the overriding map
    assert_equal "resize exit clears overriding map" \
        '(progn
           (workbench/resize-mode)
           (workbench--resize-exit)
           overriding-terminal-local-map)' \
        "nil"

    assert_true "Enter and Escape finish resizing without running the next action" \
        '(with-selected-frame (seq-find (function display-graphic-p) (frame-list))
           (save-window-excursion
             (with-temp-buffer
               (switch-to-buffer (current-buffer))
               (cl-every
                (lambda (key)
                  (workbench/resize-mode)
                  (execute-kbd-macro key)
                  (and (zerop (buffer-size))
                       (not (terminal-parameter nil (quote workbench-resize-cancel)))))
                (list [escape] [return] (kbd "RET"))))))'
}

test_visual_enhancements() {
    info "── Visual Enhancements ──"

    # Lin is available
    assert_true "lin-mode is a function" \
        '(fboundp #'"'"'lin-mode)'

    # org-modern is available
    assert_true "org-modern is available" \
        '(fboundp #'"'"'global-org-modern-mode)'

    assert_true "Org displays Workbench heading markers, progress and checkboxes without editing text" \
        '(with-temp-buffer
           (rename-buffer "Workbench Org sample" t)
           (let ((sample "***** Plant fruit [2/4]\n- [X] Order seeds\n- [ ] Choose pots\n"))
             (insert sample)
             (org-mode)
             (font-lock-ensure)
             (and (bound-and-true-p org-modern-mode)
                  (equal (get-text-property 5 (quote display)) "▸")
                  (get-text-property 19 (quote display))
                  (equal (get-text-property 27 (quote display)) "☑")
                  (equal sample (buffer-substring-no-properties (point-min) (point-max))))))'

    assert_true "Lin highlights the current row in Dired and Agenda" \
        '(and (with-temp-buffer (dired-mode default-directory)
                                (bound-and-true-p lin-mode))
              (with-temp-buffer (org-agenda-mode)
                                (bound-and-true-p lin-mode)))'

    # Agenda block separator is configured
    assert_not_nil "agenda block separator configured" \
        '(bound-and-true-p org-agenda-block-separator)'

    # hl-line module is active (Doom :ui hl-line)
    assert_true "global-hl-line-mode active" \
        '(bound-and-true-p global-hl-line-mode)'
}
