;;; system/action-search.el --- Find actions by intent and learn their keys -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'subr-x)
(load! "action-catalogue")
(load! "action-screens")
(defvar workbench-actions--local)
(defvar workbench-actions--screens)
(defvar workbench-actions--groups)
(defvar workbench-workspace-actions)
(defvar workbench-context--share)
(declare-function workbench-menu-actions "key-hints")

(defvar workbench/profile)
(defvar workbench/default-ai-tool)
(defvar workbench-ai-terminal-tool)
(declare-function workbench--project-ai-window "../workflows/ai")
(defvar evil-state)
(defvar evil-want-Y-yank-to-eol)
(defvar doom-leader-alt-key)
(defvar orderless-component-separator)
(defvar orderless-matching-styles)
(defvar orderless-smart-case)
(defvar orderless-style-dispatchers)
(defvar vertico-count)
(defvar vertico-resize)

;; Each entry names an existing binding, the command it must resolve to,
;; a short action, optional search terms and optional equivalent shortcuts.
;; Never install bindings here.  In particular, "i" in a file must never
;; offer a Jira action.  Checking the active binding handles transient views
;; which share a major mode but have completely different controls.
(defvar-local workbench-action-local-entries nil
  "Additional actions for the current buffer, checked against its live keymap.")

(defun workbench-actions--workspaces ()
  "Use a tile's live Open, Resume or Retry title for both of its shortcuts."
  (cl-loop for (key command title terms) in (bound-and-true-p workbench-workspace-actions)
           for tile = (assoc (substring key -1) workbench-action-local-entries)
           collect (list key command
                         (if (eq (cadr tile) 'workbench-home-shortcut) (nth 2 tile) title)
                         terms)))

(defun workbench-actions--assistant (tool visible key command &rest aliases)
  "Label a TOOL shortcut using the VISIBLE project pane on this frame."
  (let ((hide (equal tool visible)))
    (append (list key command
                  (concat (if hide "Hide AI pane · " "Open AI beside code · ") (capitalize tool))
                  (concat "assistant agent pane toggle " (if hide "close" "show ask chat")
                          (when (eq command 'workbench/toggle-project-ai) " default")))
            aliases)))

(defun workbench-actions--start ()
  "Lead with the configured assistant and the current profile's home."
  (let* ((tool (default-value 'workbench/default-ai-tool))
         (agent (if (member tool '("codex" "kiro" "claude")) tool "default"))
         (visible (when-let* (((fboundp 'workbench--project-ai-window))
                              (window (workbench--project-ai-window)))
                    (buffer-local-value 'workbench-ai-terminal-tool (window-buffer window)))))
    `(("Everyday"
       ,(workbench-actions--assistant agent visible "SPC a p" 'workbench/toggle-project-ai "a")
       ("C-t" workbench/toggle-popup-terminal "Toggle terminal" "open close popup shell" "SPC t p" "t")
       ("SPC w h" workbench/open-home "Go home" "dashboard tiles launcher" "C-x H")
       ("SPC w /" workbench/choose-workspace "Find a workspace or tab" "open switch list workspaces launcher" "/")
       ("SPC TAB ." +workspace/switch-to "Switch to an open tab" "jump workspace")
       ("SPC TAB TAB" +workspace/display "Show open tabs" "list workspaces")
       ("SPC P o" workbench/open-project-workspace-full-layout "Open project with coding layout"
        "tree pane" "SPC w o" "SPC p o")
       ("SPC P p" projectile-switch-project "Switch project" "show list projects" "SPC p p")
       ("SPC P f" projectile-find-file "Find a project file" "locate" "SPC SPC" "SPC p f")
       ("SPC P s" +default/search-project "Search project code" "find text grep" "SPC /" "SPC s p" "SPC p s")
       ("C-x d" dired "Open a folder" "directory browser dired")
       ("SPC g g" workbench/toggle-popup-magit "Toggle Git status" "open magit changes diff")
       ,@(when buffer-file-name
           '(("SPC f y" +default/yank-buffer-path "Copy file path" "clipboard filename")))
       ,@(unless buffer-read-only
           '(("SPC f s" save-buffer "Save changes" "file write" "C-x C-s")))
       ,@(when (equal (default-value 'workbench/profile) "personal")
           '(("SPC P m" workbench/remember-project "Remember a next step" "save stop" "SPC w m"))))
      ("Workspaces" ,@(workbench-actions--workspaces))
      ("AI assistants"
       ("SPC a a" workbench/open-default-ai-workspace ,(concat "Focus AI full screen · " (capitalize agent))
        "agent default maximise maximize relaunch")
       ,(workbench-actions--assistant "codex" visible "SPC a x" 'workbench/toggle-project-codex "SPC t x")
       ,(workbench-actions--assistant "kiro" visible "SPC a k" 'workbench/toggle-project-kiro "SPC t k")
       ,(workbench-actions--assistant "claude" visible "SPC a c" 'workbench/toggle-project-claude "SPC t c")
       ("SPC a v" workbench/preview-ai-context "Preview AI context" "share project privacy")
       ("SPC a s" workbench/toggle-ai-context
        ,(if (bound-and-true-p workbench-context--share) "Stop sharing AI context"
           "Share this project with local AI")
        "toggle context sharing agent permissions")
       ("SPC a r" workbench/copy-ai-review-prompt "Copy a code review prompt" "ai assistant")))))

(defun workbench-active-key (key)
  "Use the typing leader for KEY when Space inserts text."
  (if (and (string-prefix-p "SPC " key)
           (memq (bound-and-true-p evil-state) '(insert emacs))
           (bound-and-true-p doom-leader-alt-key))
      (concat doom-leader-alt-key (substring key 3))
    key))

(defun workbench-workspace-shortcut (letter)
  "Return the live workspace shortcut for LETTER, respecting local overrides."
  (let* ((key (concat "SPC w " letter))
         (command (if (equal letter "h") 'workbench/open-home
                    (cadr (assoc key (bound-and-true-p workbench-workspace-actions)))))
         (label (workbench-active-key key)))
    (when (and command (eq command (key-binding (kbd label)))) label)))

(defun workbench-actions--binding (key command)
  "Resolve KEY in the current state, including a local remap of COMMAND."
  (let* ((label (workbench-active-key key))
         (sequence (kbd label))
         (target (key-binding sequence)))
    ;; PACE remaps Evil's s to support.  KNOT remaps save-buffer in the
    ;; opposite direction, so the original or the effective binding can match.
    (when (and (commandp target)
               (not (memq target '(ignore ignore-event undefined)))
               (or (eq target command) (eq (key-binding sequence nil t) command)))
      (cons label target))))

(cl-defstruct (workbench-action (:constructor workbench-action--make))
  group command keys terms)

(defun workbench-actions--add (rows group entry)
  "Add a verified shortcut for ENTRY to ROWS under GROUP.
Identical titles denote the same action.  Prefer the most local binding
and show alternate routes, including the profile's named assistant."
  (pcase-let* ((`(,key ,command ,title . ,rest) entry)
               (bindings (delq nil (mapcar (lambda (name)
                                             (workbench-actions--binding name command))
                                           (cons key (cdr rest)))))
               (target (cdar bindings)))
    (when target
      (let* ((keys (cl-loop for (name . cmd) in bindings when (eq cmd target) collect name))
             (row (cdr (assoc title rows)))
             (terms (string-join (cons (or (car rest) "") keys) " ")))
        (if row
            (setf (workbench-action-keys row) (delete-dups (append (workbench-action-keys row) keys))
                  (workbench-action-terms row) (concat (workbench-action-terms row) " " terms))
          (push (cons title (workbench-action--make
                             :group group :command target :keys keys
                             :terms terms))
                rows)))))
  rows)

(defun workbench-actions--editing ()
  "Offer editing commands only where text entry makes sense."
  (unless buffer-read-only
    `(("Editing"
       ("i" evil-insert "Start typing" "edit insert mode vim evil")
       ("a" evil-append "Type after the cursor" "append insert edit")
       ("I" evil-insert-line "Type at the start of the line" "insert indent")
       ("A" evil-append-line "Type at the end of the line" "append insert")
       ("o" evil-open-below "New line below" "open insert blank")
       ("O" evil-open-above "New line above" "open insert blank")
       ("<escape>" evil-exit-visual-state "Leave selection mode" "stop visual normal escape")
       ("v" evil-visual-char "Select text" "visual mode mark vim evil")
       ("V" evil-visual-line "Select a line" "visual mode mark")
       ("C-v" evil-visual-block "Select a block" "visual column rectangle mark")
       ("Y" evil-yank-line ,(cond ((eq (bound-and-true-p evil-state) 'visual)
                                   "Copy selected lines")
                                  ((bound-and-true-p evil-want-Y-yank-to-eol)
                                   "Copy to end of line")
                                  (t "Copy whole line"))
        "clipboard yank")
       ("p" evil-paste-after ,(if (use-region-p) "Paste over selection" "Paste after cursor")
        "text clipboard yank")
       ("P" evil-paste-before "Paste before cursor" "text clipboard yank")
       ("M-y" consult-yank-pop "Paste from clipboard history" "kill ring yank")
       ("C-x i" insert-file "Insert file contents" "read copy text")
       ("u" evil-undo "Undo last edit")
       ("C-x u" undo "Undo last edit")
       ("C-r" evil-redo "Redo last edit")
       ,@(when buffer-file-name
           '(("SPC f S" write-file "Save as" "file" "C-x C-w")))
       ("M-;" comment-dwim "Comment or uncomment" "code selection")
       ("M-%" query-replace "Find and replace text" "search change")
       ("C-x F" company-files "Complete a file path")
       ("C-x T" evil-shift-right-line "Indent line" "shift right")
       ("C-x T" org-metaright "Move or demote in Org" "shift right heading indent" "M-<right>")
       ("C-x T" evil-markdown-shift-right-line "Indent or demote in Markdown" "shift right heading")
       ("C-x S" company-yasnippet "Complete a snippet"))
      ("Move in text"
       ("g g" evil-goto-first-line "Go to the first line" "jump start file top")
       ("G" evil-goto-line "Go to the last line" "jump end file bottom")
       ("0" evil-beginning-of-line "Go to line start" "beginning")
       ("$" evil-end-of-line "Go to line end")
       ("w" evil-forward-word-begin "Next word" "move forward")
       ("b" evil-backward-word-begin "Previous word" "move back")
       ("C-d" evil-scroll-down "Scroll half a page down")
       ("C-u" evil-scroll-up "Scroll half a page up")
       ("n" evil-ex-search-next "Next search match" "vim repeat find")
       ("N" evil-ex-search-previous "Previous search match" "vim repeat find")))))

(defun workbench-actions--choices ()
  "Take a fresh snapshot of available actions.  Do not open any tools."
  (let ((local (append workbench-action-local-entries
                       (alist-get major-mode workbench-actions--screens)
                       workbench-actions--local)) rows)
    (when (use-region-p)
      (push '("M-w" kill-ring-save "Copy selection" "text clipboard yank") local)
      (when (eq (bound-and-true-p evil-state) 'visual)
        (push '("y" evil-yank "Copy selection" "text clipboard yank") local)))
    (dolist (group (append (list (cons "On this screen" local))
                           (workbench-actions--start) (workbench-actions--editing)
                           workbench-actions--groups))
      (dolist (entry (cdr group))
        (setq rows (workbench-actions--add rows (car group) entry))))
    ;; Prefer the curated vocabulary where we have it. Never replace a
    ;; verified entry with an unverified or shadowed shortcut.
    (when (fboundp 'workbench-menu-actions)
      (let ((known (cl-loop for (_ . row) in rows append (workbench-action-keys row))))
        (dolist (group (workbench-menu-actions))
          (dolist (entry (cdr group))
            (unless (member (workbench-active-key (car entry)) known)
              (setq rows (workbench-actions--add rows (car group) entry)))))))
    (nreverse rows)))

(defun workbench-actions--key-label (key)
  (string-replace "<escape>" "Esc"
                  (string-replace "C-" "Ctrl-" (string-replace "M-" "Alt-" key))))

(defun workbench-actions--affix (rows candidates)
  "Show the active shortcut and, where they fit, equivalent keys."
  (let* ((width (window-body-width))
         (pad (if (>= width 74) "%-16s  " "%-12s  ")))
    (mapcar
     (lambda (title)
       (let* ((keys (workbench-action-keys (cdr (assoc title rows))))
              (key (format pad (workbench-actions--key-label (car keys))))
              (other (mapconcat #'workbench-actions--key-label (cdr keys) "   "))
              (gap (max 3 (- 37 (string-width title)))))
         (list title (propertize key 'face 'font-lock-keyword-face)
               (if (and (cdr keys)
                        (< (+ (length key) (string-width title) gap (length other) 4) width))
                   (propertize (concat (make-string gap ?\s) other) 'face 'shadow)
                 ""))))
     candidates)))

(defun workbench-actions--words (input)
  "Split INPUT into words, keeping shortcuts like SPC tx or Ctrl-t together."
  (let ((case-fold-search t)
        (text (string-trim input)))
    (cond ((string-match "\\`\\(?:space\\|spc\\) +\\(.+\\)\\'" text)
           (let ((keys (match-string 1 text)))
             (list (concat "SPC " (if (string-match-p "\\`[[:alpha:]][^ ]\\'" keys)
                                      (string-join (split-string keys "" t) " ")
                                    keys)))))
          ((string-match-p "\\`\\(?:ctrl[-+ ]\\|C-\\)" text)
           (list (replace-regexp-in-string "\\bctrl[-+ ]" "C-" text t t)))
          (t (split-string text)))))

(defun workbench-actions--match (rows word)
  "Match one literal WORD against titles, synonyms and keys.
Keep completion candidates clean so TAB inserts only visible text."
  (let ((term (concat (when (string-equal (downcase word) "ai") "\\b")
                      (regexp-quote word)))
        (case-fold-search t) extra)
    (pcase-dolist (`(,title . ,row) rows)
      (when (and (not (string-match-p term title))
                 ;; Preserve explicit case in a shortcut.  SPC p o and SPC p O
                 ;; deliberately open different layouts.
                 (let ((case-fold-search (not (string-prefix-p "SPC " word))))
                   (string-match-p term (workbench-action-terms row))))
        (push title extra)))
    (if extra (concat term "\\|\\`" (regexp-opt extra) "\\'") term)))

(defun workbench-actions--table (rows)
  "Group and annotate plain action names using Emacs completion metadata."
  (lambda (string predicate action)
    (if (eq action 'metadata)
        `(metadata
          (category . workbench-action)
          (display-sort-function . identity)
          (cycle-sort-function . identity)
          (group-function . ,(lambda (title transform)
                               (if transform title (workbench-action-group (cdr (assoc title rows))))))
          (affixation-function . ,(apply-partially #'workbench-actions--affix rows)))
      (complete-with-action action rows string predicate))))

(defun workbench-actions--read (rows)
  "Read an action without storing the query or changing other prompts."
  (let ((orderless-matching-styles (list (apply-partially #'workbench-actions--match rows)))
        (orderless-component-separator #'workbench-actions--words)
        (orderless-style-dispatchers nil)
        (orderless-smart-case nil)
        (completion-ignore-case t)
        (vertico-count (max 4 (min 14 (/ (frame-height) 3))))
        (vertico-resize t)
        (prompt (concat "Find an action  "
                        (when (>= (frame-width) 84)
                          (propertize "↑↓ choose   RET run   Ctrl-g cancel    " 'face 'shadow)))))
    ;; An empty default keeps Return on a blank prompt from starting a tool.
    (cdr (assoc (completing-read prompt (workbench-actions--table rows) nil t nil t "")
                rows))))

(defun workbench-actions--run (row)
  "Invoke ROW as if its verified shortcut was pressed, including key-aware tabs."
  (let* ((key (vconcat (kbd (car (workbench-action-keys row)))))
         (command (workbench-action-command row))
         (this-command command)
         (real-this-command command)
         (last-command-event (aref key (1- (length key)))))
    (unless (eq command (key-binding key))
      (user-error "The shortcut changed. Find the action again"))
    (command-execute command nil key)))

(defun workbench-actions--confirm (row sharing)
  "Confirm an opt-in from search. Never invert a stale stop into a start."
  (or (not (eq (workbench-action-command row) 'workbench/toggle-ai-context))
      (and (or sharing (y-or-n-p "Share this project, including unsaved edits, with local AI? "))
           (or (eq sharing (bound-and-true-p workbench-context--share))
               (user-error "Sharing changed. Find the action again")))))

(defun workbench/find-action ()
  "Search actions by intent, learn their shortcuts and run one with Return."
  (interactive)
  (when (minibufferp) (user-error "Finish the current prompt first"))
  (let ((source (current-buffer))
        (origin (selected-window))
        (sharing (bound-and-true-p workbench-context--share)))
    (when-let* ((row (workbench-actions--read (workbench-actions--choices)))
                ((workbench-actions--confirm row sharing)))
      (unless (and (eq origin (selected-window)) (eq source (current-buffer))
                   (eq source (window-buffer origin)))
        (user-error "The active pane changed. Find the action again"))
      (workbench-actions--run row))))

(provide 'workbench-action-search)
;;; action-search.el ends here
