;;; workflows/ai.el -*- lexical-binding: t; -*-

(require 'seq)
(defvar vterm-copy-mode)
(declare-function evil-scroll-up "ext:evil-commands")
(declare-function vterm-copy-mode "ext:vterm")
(declare-function vterm-send-key "ext:vterm")
(declare-function vterm-reset-cursor-point "ext:vterm")
(declare-function workbench--vterm-resize "../tools/terminals")
(declare-function workbench--sync-vterm-size "../tools/terminals")
(declare-function workbench--terminal-for-reuse "../tools/terminals")
(declare-function workbench--terminal-buffer-p "../tools/terminals")
(declare-function workbench--project-root "../tools/files")

;; Two AI scopes (ADR 0034). Global/session agents run full-window in the "ai"
;; workspace; project AI panes dock on the far right of a coding layout
;; (ADR 0048). Buffer names: *<tool>* for session agents,
;; *project-<tool>:<workspace>* for workspace-scoped panes.

(defvar workbench/ai-commands
  '(("claude" . "claude")
    ("kiro"   . "kiro-cli")
    ("codex"  . "codex"))
  "Alist mapping an AI tool name to its launch command.")

(defvar workbench-ai-terminal-hook nil
  "Hook run in each new AI buffer after vterm initialization.")

(defvar-local workbench-ai-terminal-tool nil
  "Name of the agent in this buffer, available to `workbench-ai-terminal-hook'.")

(defun workbench--ai-command (tool)
  "Return the launch command string for TOOL."
  (let ((cmd (or (cdr (assoc tool workbench/ai-commands))
                 (user-error "No command configured for AI tool: %s" tool))))
    (unless (string-match-p "\\`[a-zA-Z0-9._/-]+\\'" cmd)
      (user-error "AI command contains unsafe characters: %s" cmd))
    ;; Alternate-screen output never enters vterm's scrollback.
    (if (equal tool "codex") (concat cmd " --no-alt-screen") cmd)))

(defun workbench/ai-codex-transcript ()
  "Send Ctrl+T to Codex without toggling the Workbench popup terminal."
  (interactive)
  (vterm-send-key "t" nil nil t))

(defun workbench--ai-resume-output ()
  "Resume the terminal when returning to insert state after scrolling."
  (remove-hook 'evil-insert-state-entry-hook #'workbench--ai-resume-output t)
  (when vterm-copy-mode
    (vterm-copy-mode -1)
    (workbench--sync-vterm-size)))

(defun workbench/ai-scroll-up ()
  "Scroll up with Evil and keep incoming output from moving the view."
  (interactive)
  (call-interactively #'evil-scroll-up)
  (unless vterm-copy-mode
    (vterm-copy-mode 1)
    (add-hook 'evil-insert-state-entry-hook #'workbench--ai-resume-output nil t)))

(defun workbench--ai-restore-live-cursor (window)
  "Restore the terminal cursor when WINDOW shows a live AI input buffer.
The workspace can restore a position saved before the agent printed its
answer while hidden.  Leave scrollback and other windows alone."
  ;; Emacs 30 can leave the client buffer current here.  Newer Emacs
  ;; also calls this hook for the buffer that just left the window.
  (with-current-buffer (window-buffer window)
    (when (and workbench-ai-terminal-tool
               (eq (bound-and-true-p evil-state) 'insert)
               (not (bound-and-true-p vterm-copy-mode))
               (process-live-p (get-buffer-process (current-buffer))))
      (set-window-point window (save-excursion (vterm-reset-cursor-point) (point))))))

(defvar-local workbench--ai-launch-timer nil)
(defvar workbench--agent-workspace-buffer nil
  "The full-window agent created here, separate from project panes and user terminals.")

(defun workbench--cancel-ai-launch ()
  "Release the pending PTY handoff when its owning terminal goes away."
  (when (timerp workbench--ai-launch-timer)
    (cancel-timer workbench--ai-launch-timer))
  (setq workbench--ai-launch-timer nil))

(defun workbench--ai-finish-launch (buffer process command)
  "Send COMMAND only if PROCESS still owns BUFFER after PTY setup."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (setq workbench--ai-launch-timer nil)
      (when (and process (eq process (get-buffer-process buffer)))
        (when-let* ((visible (get-buffer-window buffer t)))
          (workbench--vterm-resize buffer visible))
        (vterm-send-string command)
        (vterm-send-return)))))

(defun workbench--start-ai-terminal (buffer window tool command)
  "Run setup for TOOL and send COMMAND once to the new terminal in BUFFER.
WINDOW can be hidden or reused while the pty is settling.  The launch
belongs to the original process, while sizing belongs to a visible window."
  (with-current-buffer buffer
    (setq-local workbench-ai-terminal-tool tool)
    (workbench--cancel-ai-launch)
    (add-hook 'kill-buffer-hook #'workbench--cancel-ai-launch nil t)
    (add-hook 'change-major-mode-hook #'workbench--cancel-ai-launch nil t)
    (add-hook 'window-buffer-change-functions #'workbench--ai-restore-live-cursor nil t)
    (run-hooks 'workbench-ai-terminal-hook)
    (workbench--vterm-resize buffer window)
    (setq workbench--ai-launch-timer
          (run-at-time 0.05 nil
                       (apply-partially #'workbench--ai-finish-launch
                                        buffer (get-buffer-process buffer) command)))))

(defun workbench--launch-vterm-agent (buffer-name tool command)
  "Launch TOOL with validated COMMAND in a fresh vterm named BUFFER-NAME."
  (let ((buffer (vterm buffer-name)))
    (setq workbench--agent-workspace-buffer buffer)
    (workbench--start-ai-terminal buffer (selected-window) tool command)))

(declare-function workbench-workspace-name "../system/workspace-registry")

(defun workbench-ai-home-status ()
  "Show the configured agent without looking for executables or starting it."
  (when-let* ((tool (default-value 'workbench/default-ai-tool)))
    (capitalize tool)))

(defun workbench-ai-close ()
  "Terminate only the full-screen agent started in this workspace."
  (when (buffer-live-p workbench--agent-workspace-buffer)
    (with-current-buffer workbench--agent-workspace-buffer
      (when (and workbench-ai-terminal-tool (derived-mode-p 'vterm-mode))
        (workbench--cancel-ai-launch)
        (when-let* ((process (get-buffer-process (current-buffer))))
          (delete-process process))
        (when (buffer-live-p workbench--agent-workspace-buffer)
          (kill-buffer workbench--agent-workspace-buffer)))))
  (setq workbench--agent-workspace-buffer nil))

(defun workbench--open-agent-workspace (tool)
  "Open TOOL full-window in the \"ai\" workspace, relaunching dead sessions."
  (let* ((command (workbench--ai-command tool))
         (buffer-name (format "*%s*" tool))
         (running (workbench--terminal-for-reuse buffer-name)))
    (+workspace-switch (workbench-workspace-name 'ai) t)
    (if running
        (switch-to-buffer running)
      (workbench--launch-vterm-agent buffer-name tool command))
    (delete-other-windows)))

(defun workbench/open-default-ai-workspace ()
  "Open the profile default AI agent full-window in the \"ai\" workspace."
  (interactive)
  (workbench--open-agent-workspace workbench/default-ai-tool))

;; Modelled on the user's Neovim toggleterm AI terminals (ADR 0048; see also
;; ADR 0034, ADR 0035). Each workspace gets its own AI pane buffer so switching
;; workspaces doesn't bleed context between projects.

(defvar workbench-project-ai-width 0.30
  "Width of the project AI pane as a fraction of the *available* editing area.
This fraction is applied to the frame width minus any side windows (e.g.
Treemacs), so the code buffer keeps a consistent proportion regardless of
whether the project tree is open.")

(defun workbench--ai-pane-window-width (&optional available)
  "Choose the pane width within AVAILABLE columns of the main window."
  (let ((columns (or available (window-total-width (window-main-window)))))
    ;; A 40-column minimum would crowd out the editor on small frames.
    (max window-min-width (min 40 (/ columns 2))
         (round (* columns workbench-project-ai-width)))))

(defun workbench--project-ai-role (tool)
  "Return the workspace role for TOOL in a project pane."
  (concat "project-" tool))

(defun workbench--project-ai-buffer-name (tool)
  "Return the project AI buffer name for TOOL scoped to the current workspace."
  (workbench--workspace-buffer-name (workbench--project-ai-role tool)))

(defun workbench--project-ai-window (&optional tool)
  "Find a project agent on the selected frame, optionally only TOOL."
  (seq-some
   (lambda (name)
     (let ((buffer (get-buffer (workbench--project-ai-buffer-name name))))
       (and (workbench--terminal-buffer-p buffer (workbench--project-ai-role name))
            (get-buffer-window buffer (selected-frame)))))
   (if tool (list tool) (mapcar #'car workbench/ai-commands))))

(defvar-local workbench--ai-pane-resize-timer nil
  "Pending resize retry timer for an AI pane buffer.")

(defun workbench--split-project-ai-window ()
  "Split the editing area on the right, keeping side windows intact.
An explicit split size bypasses Emacs minimum widths.  Check both
sides first.  A generic display fallback could replace an editor."
  (let* ((main (window-main-window))
         (columns (window-total-width main))
         (width (min (- columns (window-min-size main t))
                     (workbench--ai-pane-window-width columns)))
         (window-combination-limit t))
    (and (not (frame-parameter nil 'unsplittable))
         (>= width window-min-width)
         (split-window-no-error main (- width) 'right))))

(defun workbench--project-ai-display-buffer (buffer)
  "Show BUFFER on the right, reusing the existing AI pane and its width."
  (let ((pane (or (workbench--project-ai-window)
                  (workbench--split-project-ai-window)
                  (user-error "No room for a project AI pane. Widen the frame or close a split"))))
    (set-window-buffer pane buffer)
    pane))

(defun workbench--show-project-ai (tool)
  "Show TOOL as the far-right AI pane for the current workspace.
Keep other sessions running while hidden.  Resolve the project root
before selecting the terminal, which may have its own directory."
  (let* ((command (workbench--ai-command tool))
         (root (workbench--project-root))
         (name (workbench--project-ai-buffer-name tool))
         (role (workbench--project-ai-role tool))
         (running (workbench--terminal-for-reuse name role))
         (original (current-window-configuration))
         buffer shown)
    (unwind-protect
        (progn
          (setq buffer (or running (get-buffer-create name)))
          (let ((window (workbench--project-ai-display-buffer buffer)))
            (select-window window)
            (unless running
              (with-current-buffer buffer
                (setq default-directory root)
                (vterm-mode)
                ;; vterm defaults to at least 80 columns.  A docked agent
                ;; must wrap at the pane edge.  Honour explicit mode hooks.
                (unless (local-variable-p 'vterm-min-window-width)
                  (setq-local vterm-min-window-width 1))
                (setq-local workbench--workspace-buffer-role role)
                (workbench--start-ai-terminal buffer window tool command)))
            (workbench--ai-pane-ensure-resize buffer window (not running))
            (setq shown t)))
      (unless shown
        (set-window-configuration original)
        (when (and (not running) (buffer-live-p buffer) (not (get-buffer-process buffer)))
          (kill-buffer buffer))))))

(defun workbench--ai-pane-ensure-resize (buffer window &optional already-sized)
  "Size BUFFER to WINDOW and retry at 0.1s, 0.5s, and 2s intervals.
Skip the first resize if the new terminal is ALREADY-SIZED."
  (with-current-buffer buffer
    (when (timerp workbench--ai-pane-resize-timer)
      (cancel-timer workbench--ai-pane-resize-timer))
    (unless already-sized
      (workbench--vterm-resize buffer window))
    (setq workbench--ai-pane-resize-timer
          (run-at-time 0.1 nil
                       (lambda ()
                         (workbench--ai-pane-resize-retry buffer window '(0.5 2.0)))))))

(defun workbench--ai-pane-resize-retry (buffer window remaining-delays)
  "Retry resizing while WINDOW displays BUFFER, using REMAINING-DELAYS."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (setq workbench--ai-pane-resize-timer nil)
      (when (and (window-live-p window) (eq (window-buffer window) buffer))
        (workbench--vterm-resize buffer window)
        (when remaining-delays
          (setq workbench--ai-pane-resize-timer
                (run-at-time
                 (car remaining-delays) nil
                 (lambda ()
                   (workbench--ai-pane-resize-retry
                    buffer window (cdr remaining-delays))))))))))

(defun workbench--toggle-project-ai (tool)
  "Toggle TOOL as the project AI pane for the current workspace."
  (if-let* ((window (workbench--project-ai-window tool)))
      (if (eq (window-deletable-p window) t)
          (delete-window window)
        (switch-to-prev-buffer window t))
    (workbench--show-project-ai tool)))

(defun workbench/toggle-project-codex ()
  "Toggle Codex as the project AI pane."
  (interactive)
  (workbench--toggle-project-ai "codex"))

(defun workbench/toggle-project-kiro ()
  "Toggle Kiro as the project AI pane."
  (interactive)
  (workbench--toggle-project-ai "kiro"))

(defun workbench/toggle-project-claude ()
  "Toggle Claude as the project AI pane."
  (interactive)
  (workbench--toggle-project-ai "claude"))

(defun workbench/toggle-project-ai ()
  "Toggle the profile default AI as the project pane (ADR 0034, ADR 0048)."
  (interactive)
  (workbench--toggle-project-ai workbench/default-ai-tool))
