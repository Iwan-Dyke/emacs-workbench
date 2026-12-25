;;; web-workspace.el --- Local browser start page and EWW workspace -*- lexical-binding: t; -*-

;; Session prepares a local buffer. Only an explicit address or approved
;; query reaches the transport in tools/web.el.
(require 'button)
(require 'seq)
(unless (featurep 'workbench-web) (load! "../tools/web"))
(unless (featurep 'workbench-workspace-navigation) (load! "../tools/workspace-navigation"))
(unless (featurep 'workbench-dashboard-canvas) (load! "dashboard-canvas"))
(unless (featurep 'workbench-canvas-path) (load! "../tools/canvas-path"))
(declare-function workbench-web--endpoint "../tools/web")
(declare-function workbench-web-browse "../tools/web")
(declare-function workbench/web-search "../tools/web")
(declare-function workbench/web-open-url "../tools/web")
(declare-function workbench-workspace-enter "../tools/workspace-navigation")
(declare-function workbench-workspace-return "../tools/workspace-navigation")
(declare-function workbench-view-buffer "../tools/display")
(declare-function workbench-call-with-window-recovery "../tools/display")
(declare-function workbench-panel-insert "dashboard-canvas")
(declare-function workbench-panel--changed "dashboard-canvas")
(declare-function workbench-canvas-watch "../tools/canvas-ui")
(declare-function workbench-canvas-box "../tools/canvas-ui")
(declare-function workbench-canvas-label-at "../tools/canvas-ui")
(declare-function workbench-canvas-disc "../tools/canvas-path")
(declare-function workbench-canvas-segment "../tools/canvas-path")
(declare-function evil-local-set-key "ext:evil-core")
(declare-function eww-switch-to-buffer "eww")
(defvar workbench/profile)
(defvar workbench-panel-keys)

(defconst workbench-web--name "*Workbench Web*")

(defun workbench-web-leave ()
  "Keep the current page, returning to the caller on this frame."
  (interactive)
  (if (equal (+workspace-current-name) "web")
      (workbench-workspace-return "web")
    (quit-window)))

(defun workbench-web--pages-p ()
  "Check other live buffers only. Never read history or load EWW at startup."
  (seq-some (lambda (buf) (and (not (eq buf (current-buffer)))
                               (eq 'eww-mode (buffer-local-value 'major-mode buf))))
            (buffer-list)))

(defun workbench-web-pages ()
  "Choose an open EWW page without the browser's fallback search prompt."
  (interactive)
  (unless (workbench-web--pages-p) (user-error "No open pages yet"))
  (eww-switch-to-buffer))

(defun workbench-web--paint (brush width profile provider)
  "Draw a small local header. All controls remain native buttons."
  (let ((room (- width 104)))
    (workbench-canvas-box brush 3 4 (- width 6) 94 :panel 12)
    (workbench-canvas-box brush 18 24 52 52 :focus 14)
    (workbench-canvas-disc brush 44 50 16 :accent)
    (workbench-canvas-disc brush 44 50 14 :focus)
    (workbench-canvas-box brush 37 35 14 30 :focus 7 :accent 2)
    (workbench-canvas-segment brush 29 50 59 50 2 :accent)
    (workbench-canvas-label-at brush 0 profile 88 25 room :accent)
    (workbench-canvas-label-at brush 2 "Web browser" 88 50 room :fg)
    (workbench-canvas-label-at brush 1 provider 88 75 room :muted)))

(defun workbench-web--button (key title command)
  "Insert a keyboard and mouse action for COMMAND."
  (insert "  ")
  (insert-text-button (concat "  " key "    " title "  ")
                      'face '(:inherit font-lock-function-name-face :weight bold)
                      'follow-link t 'help-echo title
                      'action (lambda (_) (call-interactively command)))
  (insert "\n\n"))

(defun workbench-web--render ()
  "Show only local actions. Preserve button selection across resizes."
  (let* ((inhibit-read-only t)
         (selected (when-let* ((button (button-at (point)))) (button-label button)))
         (profile (default-value 'workbench/profile))
         (name (concat (upcase profile) "   /   EWW"))
         (pages (workbench-web--pages-p))
         (prefix (condition-case nil (workbench-web--endpoint profile) (user-error nil)))
         (provider (if prefix
                       (concat "Search with " (car (split-string (substring prefix 8) "/")))
                     "Web search is off for this profile")))
    (setq header-line-format (if (or pages prefix)
                                 "  j/k move    RET choose    q back"
                               "  RET open address    q back"))
    (erase-buffer)
    (unless (workbench-panel-insert
             (lambda (_) 102)
             (lambda (brush width) (workbench-web--paint brush width name provider))
             (concat name "   Web browser   " provider))
      (insert "  " (propertize name 'face 'font-lock-keyword-face)
              "\n  " (propertize "Web browser" 'face 'bold)
              "\n  " (propertize provider 'face 'shadow) "\n"))
    (insert "\n")
    (when prefix (workbench-web--button "/" "Search the web" #'workbench/web-search))
    (workbench-web--button "o" "Open an HTTPS address" #'workbench/web-open-url)
    (when pages (workbench-web--button "b" "Open pages" #'workbench-web-pages))
    (when (equal profile "work")
      (insert (if prefix "  Confirm each address or search before sending.\n\n"
                "  Confirm the address before opening it.\n\n")))
    (insert (propertize "  ON A PAGE\n\n" 'face 'shadow)
            "    TAB       Next link\n    RET       Follow link\n    H / L     Back / forward\n"
            "    SPC w b   Show this start page\n    q         Return to workspace\n")
    (goto-char (point-min))
    (unless (and selected (search-forward selected nil t) (goto-char (match-beginning 0)))
      (forward-button 1 t))
    (set-buffer-modified-p nil)))

(defun workbench-web-next () (interactive) (forward-button 1 t))
(defun workbench-web-previous () (interactive) (backward-button 1 t))

(defvar workbench-web-mode-map (make-sparse-keymap))
(defconst workbench-web--keys
  (append '(("/" workbench/web-search) ("o" workbench/web-open-url)
            ("b" workbench-web-pages) ("q" workbench-web-leave)
            ("j" workbench-web-next) ("k" workbench-web-previous)
            ("TAB" workbench-web-next) ("<tab>" workbench-web-next)
            ("<backtab>" workbench-web-previous)
            ("RET" push-button) ("<return>" push-button))
          workbench-panel-keys))
(dolist (entry workbench-web--keys)
  (define-key workbench-web-mode-map (kbd (car entry)) (cadr entry)))
(with-eval-after-load 'evil
  (evil-set-initial-state 'workbench-web-mode 'normal)
  (dolist (entry workbench-web--keys)
    (evil-define-key 'normal workbench-web-mode-map (kbd (car entry)) (cadr entry))))

(define-derived-mode workbench-web-mode special-mode "Web"
  "Start an explicit browser action without opening a network connection."
  (buffer-disable-undo)
  (setq-local default-directory (expand-file-name "~/")
              mode-line-format nil line-spacing 0.18 word-wrap t truncate-lines nil)
  (workbench-canvas-watch #'workbench-web--render #'workbench-panel--changed))

(defun workbench-web--open-page (address)
  "Display approved ADDRESS without changing global EWW bindings."
  (workbench-web-browse address)
  (when (derived-mode-p 'eww-mode)
    (use-local-map (copy-keymap (current-local-map)))
    (local-set-key (kbd "q") #'workbench-web-leave)
    (local-set-key (kbd "o") #'workbench/web-open-url)
    (when (featurep 'evil)
      (evil-local-set-key 'normal "q" #'workbench-web-leave)
      (evil-local-set-key 'normal "o" #'workbench/web-open-url))))

(defun workbench-web-display-in-workspace (&optional address)
  "Visit approved ADDRESS, resume a page or show the local start screen.
Restore the calling workspace if either the dashboard or EWW fails."
  (let* ((existing (+workspace-exists-p "web"))
         (entered (workbench-workspace-enter "web"))
         shown)
    (unwind-protect
        (workbench-call-with-window-recovery
         (lambda ()
           (cond (address (workbench-web--open-page address))
                 ((and entered existing
                       (with-current-buffer (window-buffer) (derived-mode-p 'eww-mode))))
                 (t
                  (switch-to-buffer (workbench-view-buffer workbench-web--name 'workbench-web-mode))
                  (unless (derived-mode-p 'workbench-web-mode) (workbench-web-mode))
                  (workbench-web--render)))
           (setq shown t)))
      (when (and entered (not shown) (equal (+workspace-current-name) "web"))
        (workbench-workspace-return "web")))))

(defun workbench/open-web ()
  "Resume the Web workspace. Inside Web, show the local start page."
  (interactive)
  (workbench-web-display-in-workspace))

(provide 'workbench-web-workspace)
;;; web-workspace.el ends here
