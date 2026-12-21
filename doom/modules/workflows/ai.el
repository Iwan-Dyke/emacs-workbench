;;; workflows/ai.el -*- lexical-binding: t; -*-

(require 'seq)
(declare-function workbench--project-root "../tools/files")
(declare-function workbench--treemacs-window "../system/interface")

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

(defun workbench--ai-command (tool)
  "Return the launch command string for TOOL."
  (let ((cmd (or (cdr (assoc tool workbench/ai-commands))
                 (user-error "No command configured for AI tool: %s" tool))))
    (unless (string-match-p "\\`[a-zA-Z0-9._/-]+\\'" cmd)
      (user-error "AI command contains unsafe characters: %s" cmd))
    cmd))

(defun workbench--start-ai-terminal (buffer window command)
  "Run setup and send COMMAND once to the new terminal in BUFFER.
WINDOW can be hidden or reused while the pty is settling.  The launch
belongs to the original process, while sizing belongs to a visible window."
  (with-current-buffer buffer
    (run-hooks 'workbench-ai-terminal-hook))
  (workbench--vterm-resize buffer window)
  (let ((process (get-buffer-process buffer)))
    (run-at-time
     0.05 nil
     (lambda ()
       (when (and process (buffer-live-p buffer)
                  (eq process (get-buffer-process buffer)))
         (with-current-buffer buffer
           (when-let* ((visible (get-buffer-window buffer t)))
             (workbench--vterm-resize buffer visible))
           (vterm-send-string command)
           (vterm-send-return)))))))

(defun workbench--launch-vterm-agent (buffer-name command)
  "Launch a validated COMMAND in a fresh vterm named BUFFER-NAME."
  (let ((buffer (vterm buffer-name)))
    (workbench--start-ai-terminal buffer (selected-window) command)))

(defun workbench--open-agent-workspace (tool)
  "Open TOOL full-window in the \"ai\" workspace, relaunching dead sessions."
  (let ((command (workbench--ai-command tool))
        (buffer-name (format "*%s*" tool)))
    (+workspace-switch "ai" t)
    (let ((buf (get-buffer buffer-name)))
      (if (and buf (get-buffer-process buf))
          (switch-to-buffer buf)
        (when buf (kill-buffer buf))
        (workbench--launch-vterm-agent buffer-name command)))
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

(defun workbench--ai-pane-window-width ()
  "Compute the AI pane width in columns, accounting for side windows.
Returns a column count (integer) so `display-buffer' doesn't miscalculate
when Treemacs is consuming part of the frame."
  (let* ((frame-cols (frame-width))
         (tree-cols (if-let* ((tw (workbench--treemacs-window)))
                        (window-total-width tw)
                      0))
         (available (- frame-cols tree-cols)))
    ;; A 40-column minimum would crowd out the editor on small frames.
    (max 1 (min 40 (/ available 2))
         (round (* available workbench-project-ai-width)))))

(defun workbench--project-ai-buffer-name (tool)
  "Return the project AI buffer name for TOOL scoped to the current workspace."
  (workbench--workspace-buffer-name (concat "project-" tool)))

(defun workbench--project-ai-window ()
  "Return a visible project AI window for this workspace, or nil.
Only searches the selected frame to avoid affecting panes on other frames."
  (seq-some (lambda (tool)
              (when-let* ((buffer (get-buffer (workbench--project-ai-buffer-name tool))))
                (get-buffer-window buffer (selected-frame))))
            (mapcar #'car workbench/ai-commands)))

(defvar-local workbench--ai-pane-resize-timer nil
  "Pending resize retry timer for an AI pane buffer.")

(defun workbench--project-ai-display-buffer (buffer)
  "Show BUFFER on the right, reusing the existing AI pane and its width."
  (if-let* ((pane (workbench--project-ai-window)))
      (progn (set-window-buffer pane buffer) pane)
    (or (display-buffer
         buffer
         `((display-buffer-in-direction)
           (direction . right)
           (window . root)
           (window-width . ,(workbench--ai-pane-window-width))))
        (user-error "No room for a project AI pane"))))

(defun workbench--show-project-ai (tool)
  "Show TOOL as the far-right AI pane for the current workspace.
Keep other sessions running while hidden.  Resolve the project root
before selecting the terminal, which may have its own directory."
  (let* ((command (workbench--ai-command tool))
         (root (workbench--project-root))
         (name (workbench--project-ai-buffer-name tool))
         (existing (get-buffer name))
         (running (and existing (get-buffer-process existing)))
         (original (current-window-configuration))
         buffer shown)
    (unwind-protect
        (progn
          (when (and existing (not running))
            (kill-buffer existing))
          (setq buffer (get-buffer-create name))
          (let ((window (workbench--project-ai-display-buffer buffer)))
            (select-window window)
            (unless running
              (with-current-buffer buffer
                (setq default-directory root)
                (vterm-mode)
                (setq-local workbench--workspace-buffer-role (concat "project-" tool))
                (workbench--start-ai-terminal buffer window command)))
            (workbench--ai-pane-ensure-resize buffer window (not running))
            (setq shown t)))
      (unless shown
        (set-window-configuration original)
        (when (and (buffer-live-p buffer) (not (get-buffer-process buffer)))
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
  (let* ((buffer-name (workbench--project-ai-buffer-name tool))
         (window (and (get-buffer buffer-name)
                      (get-buffer-window buffer-name (selected-frame)))))
    (if window
        (delete-window window)
      (workbench--show-project-ai tool))))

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

;; Vterm buffers are read-only, so resizing the libvterm grid requires
;; inhibit-read-only. Without this, vterm--set-size silently fails and the
;; pty keeps its stale column count.
(defun workbench--vterm-resize (buffer window)
  "Resize vterm BUFFER to match WINDOW dimensions."
  (with-current-buffer buffer
    (when (and (boundp 'vterm--term) vterm--term)
      (let ((inhibit-read-only t)
            (h (window-body-height window))
            (w (window-body-width window)))
        (vterm--set-size vterm--term h w)
        (when-let* ((proc (get-buffer-process buffer)))
          (set-process-window-size proc h w))))))

(defvar workbench--vterm-resize-timer nil
  "Debounce timer for vterm resize sync.")

(defun workbench--sync-vterm-size (&optional frame)
  "Resize all visible vterm buffers to match their current window.
Debounced: schedules the actual resize after 0.05s idle to avoid excessive
calls during interactive window dragging."
  (when (timerp workbench--vterm-resize-timer)
    (cancel-timer workbench--vterm-resize-timer))
  (let ((f (or frame (selected-frame))))
    (setq workbench--vterm-resize-timer
          (run-with-idle-timer
           0.05 nil
           (lambda ()
             (setq workbench--vterm-resize-timer nil)
             (when (frame-live-p f)
               (dolist (window (window-list f))
                 (let ((buf (window-buffer window)))
                   (when (and (buffer-live-p buf)
                              (window-live-p window)
                              (with-current-buffer buf
                                (and (derived-mode-p 'vterm-mode)
                                     (boundp 'vterm--term)
                                     vterm--term)))
                     (workbench--vterm-resize buf window))))))))))

(add-hook 'window-size-change-functions #'workbench--sync-vterm-size)
