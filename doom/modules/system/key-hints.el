;;; system/key-hints.el --- Short menus for Space and Ctrl-X -*- lexical-binding: t; -*-

;; Discovery uses real prefixes.  Changing what which-key displays never
;; unbinds a key or consumes the next event.
(defvar which-key-idle-delay)
(defvar which-key-replacement-alist)
(defvar which-key-highlighted-command-list)
(defvar workbench/default-ai-tool)
(defvar workbench-workspace-actions)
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
    ("p" "group:panes" "Panes") ("P" "group:project" "Projects")
    ("g" "group:git" "Git") ("f" "group:file" "Files")
    ("b" "group:buffer" "Buffers") ("e" "group:emacs" "Emacs")
    ("c" "group:code" "Code") ("n" "group:notes" "Notes & KNOT") ("s" "group:search" "Search")
    ("w" "group:workspaces" "Workspaces") ("TAB" "group:workspace" "Open tabs")
    ("SPC" "Find file in project" "Find project file") ("/" "Search project" "Search project")
    ("h" "group:help" "Help") (":" "M-x" "All commands") ("q" "group:quit/session" "Quit"))
  "Key, original description and concise label for the Space menu.")

;; Keep the built-in groups useful on a laptop.  These keys only control
;; visibility.  Read the actual descriptions so local overrides stay true.
(defconst workbench--short-groups
  '(("w" "h" "/" "x" "+" "o" "O" "T")
    ("e" "t" "p" "a" "s" "m" "f" "l" "w" "+" "-" "0")
    ("p" "0" "1" "2" "3" "=" "h" "j" "k" "l" "r")
    ("P" "p" "o" "O" "h" "m" "f" "s" "S" "r" "c" "T")
    ("a" "a" "p" "x" "k" "c" "r" "v" "s")
    ("t" "t" "p" "x" "k" "c")
    ("n" "a" "k" "w" "f" "c" "i" "b" "d" "j")
    ("f" "f" "r" "m" "s" "S" "R" "y" "t" "v")
    ("b" "b" "B" "k" "l" "n" "p" "N" "x")
    ("g" "g" "b" "B" "L" "S" "U" "/")
    ("c" "d" "D" "i" "k" "r" "f" "a" "x" "c" "t" "g" "T")
    ("s" "s" "B" "d" "f" "i" "p" "w")
    ("TAB" "TAB" "." "`" "r" "d" "[" "]")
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
    ("Switch workspace" . "Choose open tab") ("Switch to last workspace" . "Last tab")
    ("Next workspace" . "Next tab") ("Previous workspace" . "Previous tab")
    ("Display tab bar" . "Show open tabs") ("Rename workspace" . "Rename tab")
    ("Kill buffer" . "Close buffer") ("Kill this workspace" . "Close workspace")
    ("Delete frame" . "Close frame") ("LSP Rename" . "Rename symbol")
    ("LSP Execute code action" . "Code actions") ("Magit switch branch" . "Switch branch")
    ("Magit buffer log" . "File history") ("Magit dispatch" . "More Git actions")))

(defconst workbench--control-x-hints
  '(("Find an action" . "Find an action") ("Home" . "Home")
    ("find-file" . "Open file") ("save-buffer" . "Save changes")
    ("find-file-read-only" . "Open read-only") ("dired" . "Open folder")
    ("insert-file" . "Insert file contents") ("list-buffers" . "List buffers")
    ("previous-buffer" . "Previous buffer") ("next-buffer" . "Next buffer")
    ("workbench-knot-save" . "Save KNOT note") ("write-file" . "Save as")
    ("org-save-all-org-buffers" . "Save all Org buffers")
    ("consult-buffer" . "Switch buffer") ("switch-to-buffer" . "Switch buffer")
    ("kill-buffer" . "Close buffer") ("mark-whole-buffer" . "Select all")
    ("undo" . "Undo") ("other-window" . "Next pane")
    ("split-window-below" . "Split below") ("split-window-right" . "Split right")
    ("+vterm/split-below" . "Terminal below") ("+vterm/split-right" . "Terminal right")
    ("balance-windows" . "Balance panes") ("delete-other-windows" . "Keep only this pane")
    ("Close this pane" . "Close this pane")
    ("+workspace/close-window-or-workspace" . "Close pane or workspace")
    ("org-metaright" . "Move or demote")
    ("evil-markdown-shift-right-line" . "Indent or demote")
    ("evil-shift-right-line" . "Indent line")
    ("company-files" . "Complete file path") ("company-yasnippet" . "Complete snippet")))

(defun workbench-menu-actions ()
  "Offer labelled commands in Doom's short menus, including anonymous ones.
Use the actual keymap entries.  Editing, workspace and assistant actions
have context-sensitive availability and their own labels in the finder."
  (when (boundp 'doom-leader-map)
    (let (groups)
      (dolist (prefix '("b" "c" "g" "s" "q"))
        (let ((map (lookup-key doom-leader-map prefix))
              (title (nth 2 (assoc prefix workbench--space-hints)))
              (keys (cdr (assoc prefix workbench--short-groups)))
              entries)
          (when (keymapp map)
            (map-keymap
             (lambda (event binding)
               (when (and (characterp event) (member (char-to-string event) keys)
                          (stringp (car-safe binding)) (commandp (cdr binding)))
                 (push (list (concat "SPC " prefix " " (char-to-string event)) (cdr binding)
                             (or (cdr (assoc (car binding) workbench--short-labels)) (car binding))
                             title)
                       entries)))
             map))
          (when entries (push (cons title (nreverse entries)) groups))))
      (nreverse groups))))

(defun workbench--key-hint (pair)
  "Give a compact label to a which-key PAIR or omit it from the popup."
  (cond
   ((member (cdr pair) '("keyboard-quit" "doom/escape"))
    (when (string-suffix-p " <escape>" (car pair))
      (cons (string-replace "<escape>" "Esc" (car pair)) "Cancel")))
   ((not workbench-short-key-menus) pair)
   ((and buffer-read-only
         (member (cdr pair) '("insert-file" "undo" "save-buffer" "Save file"
                              "company-files" "company-yasnippet" "evil-shift-right-line"
                              "org-metaright" "evil-markdown-shift-right-line"))) nil)
   (t
    (pcase (split-string (car pair))
      ((and (or `(,_ "f" "S") `("C-x" "C-w"))
            (guard (or buffer-read-only (not buffer-file-name)))) nil)
      ((and `(,_ "f" "y") (guard (not buffer-file-name))) nil)
      (`("C-x" "ESC" "ESC") nil)
      ;; Keep one pair of buffer arrows in the short menu.
      ((and `("C-x" ,(or "C-<left>" "C-<right>"))
            (guard (member (cdr pair) '("previous-buffer" "next-buffer")))) nil)
      ((and `("C-x" ,key) (guard (equal (cdr pair) "text-scale-adjust")))
       (when-let* ((hint (cdr (assoc key '(("C-=" . "Larger text") ("C--" . "Smaller text")
                                           ("C-0" . "Reset text size"))))))
         (cons (car pair) hint)))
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
             (cons (car pair) (concat (if (equal key "a") "Full screen · " "Default pane · ")
                                      (capitalize tool)))
           pair)))
      ((and `(,_ "w" ,key)
            (guard (assoc (concat "SPC w " key) (bound-and-true-p workbench-workspace-actions))))
       pair)
      ((and `(,_ "c" ,_)
            (let command (cdr (assoc (cdr pair) '(("LSP Rename" . lsp-rename)
                                                   ("LSP Execute code action" . lsp-execute-code-action)))))
            (guard (and command (not (commandp command))))) nil)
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

(provide 'workbench-key-hints)
;;; key-hints.el ends here
