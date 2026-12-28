;;; system/interface.el -*- lexical-binding: t; -*-

(declare-function treemacs-get-local-window "ext:treemacs-scope")

;; ── Theming ─────────────────────────────────────────────────────────────────

(add-to-list 'custom-theme-load-path
             (expand-file-name "themes/" doom-user-dir))

(defvar workbench/themes
  '(workbench-matrix workbench-matrix-terminal workbench-professional
    workbench-wayne-tech workbench-imperial workbench-tardis)
  "List of workbench themes available for switching.")

(defvar workbench/default-theme nil
  "Default theme for the active profile. Set by profile files.")

(defun workbench--refresh-theme-cursor (theme)
  "Resolve THEME's cursor on each frame before Doom caches it for Evil."
  (when (memq theme workbench/themes)
    (custom-theme-recalc-face 'cursor)))

;; Setting a frame's background can reset the cursor to black or white.
;; Do this after all theme faces are applied and before Doom's hook at -90.
(add-hook 'enable-theme-functions #'workbench--refresh-theme-cursor -100)

(defun workbench--sync-client-cursor ()
  "Seed Doom's Evil colours from a graphical client of a headless daemon."
  (when (and (display-graphic-p) (memq (car custom-enabled-themes) workbench/themes)
             (fboundp '+evil-update-cursor-color-h))
    (face-spec-recalc 'cursor (selected-frame))
    (+evil-update-cursor-color-h)))

(add-hook 'server-after-make-frame-hook #'workbench--sync-client-cursor)

(defun workbench--load-theme (theme)
  "Load THEME, restoring the previous theme order on failure or quit."
  (let ((previous (copy-sequence custom-enabled-themes))
        loaded)
    (unwind-protect
        (progn
          (mapc #'disable-theme previous)
          (load-theme theme t)
          (setq loaded t))
      (unless loaded
        (mapc #'disable-theme (copy-sequence custom-enabled-themes))
        (mapc #'enable-theme (reverse previous))))))

(defun workbench--theme-label (theme)
  "Name THEME in the picker without changing its profile identifier."
  (pcase theme
    ('workbench-wayne-tech "Wayne Tech")
    ('workbench-imperial "Imperial")
    ('workbench-tardis "TARDIS OS / Twelve")
    ('workbench-matrix "Matrix / Graphical")
    ('workbench-matrix-terminal "Matrix / Terminal")
    ('workbench-professional "Professional")
    (_ (symbol-name theme))))

(defun workbench/switch-theme ()
  "Switch the current daemon's theme, keeping existing workspaces open."
  (interactive)
  (let* ((choices (mapcar (lambda (theme) (cons (workbench--theme-label theme) theme))
                          workbench/themes))
         (label (completing-read (if-let* ((current (car custom-enabled-themes)))
                                     (format "Theme (%s): " (workbench--theme-label current))
                                   "Theme: ")
                                 choices nil t))
         (theme (or (cdr (assoc label choices)) (user-error "Select a theme"))))
    (workbench--load-theme theme)
    (setq workbench/default-theme theme)
    (message "Theme: %s" label)))

(defun workbench--apply-default-theme ()
  "Apply the profile default theme if set."
  (when workbench/default-theme
    (workbench--load-theme workbench/default-theme)))

;; ── Frame ───────────────────────────────────────────────────────────────────

;; Open frames maximized so the workbench fills the screen. The
;; default-frame-alist entry covers a plain `emacs'; the hook covers
;; emacsclient frames created against the workbench daemon, which do not
;; reliably honor default-frame-alist.
(add-to-list 'default-frame-alist '(fullscreen . maximized))

(defun workbench--maximize-frame (&optional frame)
  "Maximize FRAME, or the selected frame."
  (set-frame-parameter (or frame (selected-frame)) 'fullscreen 'maximized))

(add-hook 'server-after-make-frame-hook #'workbench--maximize-frame)

(load! "monitor")

(defun workbench--treemacs-window ()
  "Return the visible Treemacs window in this frame, or nil."
  (and (fboundp 'treemacs-get-local-window)
       (treemacs-get-local-window)))

(defun workbench/window-left ()
  "Move to the window on the left.
If there is none but Treemacs is open, jump into the Treemacs tree."
  (interactive)
  (condition-case nil
      (windmove-left)
    (error
     (let ((tree (workbench--treemacs-window)))
       (when (and tree (not (eq tree (selected-window))))
         (select-window tree))))))

(defun workbench/window-right ()
  "Move to the window on the right.
From the Treemacs tree, return to the editing window."
  (interactive)
  (condition-case nil
      (windmove-right)
    (error
     (when (eq (selected-window) (workbench--treemacs-window))
       (other-window 1)))))

;; Window resizing. The default Emacs/Doom resize bindings are one-shot chords,
;; which makes meaningful resizing tedious. Enter a transient resize state, then
;; tap bare h/j/k/l to resize the selected window repeatedly until you press a
;; key outside the map (e.g. ESC). The keys mirror the C-h/j/k/l navigation.

(defvar workbench/resize-step 4
  "Number of columns or lines each resize keypress adjusts a window by.")

;; Resize directionally: h/l move the vertical divider left/right and j/k move
;; the horizontal divider down/up, regardless of which window is selected. A
;; plain enlarge/shrink would feel inverted in a window docked on the right or
;; bottom (e.g. the AI pane), because there \"grow\" pulls the divider the other
;; way. Keying off the neighbor in each direction keeps the divider moving the
;; way you press.

(defun workbench/resize-left ()
  "Move the selected window's vertical divider left by `workbench/resize-step'."
  (interactive)
  (if (window-in-direction 'right)
      (shrink-window-horizontally workbench/resize-step)
    (enlarge-window-horizontally workbench/resize-step))
  (workbench--resize-message))

(defun workbench/resize-right ()
  "Move the selected window's vertical divider right by `workbench/resize-step'."
  (interactive)
  (if (window-in-direction 'right)
      (enlarge-window-horizontally workbench/resize-step)
    (shrink-window-horizontally workbench/resize-step))
  (workbench--resize-message))

(defun workbench/close-pane ()
  "Close one pane.  Never let a window remap delete the last workspace."
  (interactive)
  (when (one-window-p t) (user-error "This is the only pane"))
  (delete-window))

(defun workbench/resize-down ()
  "Move the selected window's horizontal divider down by `workbench/resize-step'."
  (interactive)
  (if (window-in-direction 'below)
      (enlarge-window workbench/resize-step)
    (shrink-window workbench/resize-step))
  (workbench--resize-message))

(defun workbench/resize-up ()
  "Move the selected window's horizontal divider up by `workbench/resize-step'."
  (interactive)
  (if (window-in-direction 'below)
      (shrink-window workbench/resize-step)
    (enlarge-window workbench/resize-step))
  (workbench--resize-message))

(defun workbench--resize-message ()
  "Show the resize mode indicator."
  (message "Resize   ← → or h l  Width    ↓ ↑ or j k  Height    =  Balance    RET / Esc  Finish"))

(defvar workbench-resize-map
  (let ((map (make-sparse-keymap)))
    (define-key map "h" #'workbench/resize-left)
    (define-key map "l" #'workbench/resize-right)
    (define-key map "j" #'workbench/resize-down)
    (define-key map "k" #'workbench/resize-up)
    (define-key map [left] #'workbench/resize-left)
    (define-key map [right] #'workbench/resize-right)
    (define-key map [down] #'workbench/resize-down)
    (define-key map [up] #'workbench/resize-up)
    (define-key map "=" (lambda () (interactive) (balance-windows) (workbench--resize-message)))
    (define-key map (kbd "C-g") #'workbench--resize-exit)
    (define-key map (kbd "RET") #'workbench--resize-exit)
    (define-key map [return] #'workbench--resize-exit)
    (define-key map [escape] #'workbench--resize-exit)
    map)
  "Transient keymap for repeatable window resizing.
Any key not bound here exits resize mode and is re-dispatched normally.")

(defun workbench--resize-exit ()
  "Exit resize mode on the selected terminal."
  (interactive)
  (when-let* ((cancel (terminal-parameter nil 'workbench-resize-cancel)))
    (funcall cancel)))

(defun workbench/resize-mode ()
  "Enter a transient window-resize state.
Tap h/l to adjust width and j/k to adjust height, repeatedly; = balances
all windows; any other key exits and is dispatched normally.
Uses `set-transient-map' so the exit key is not swallowed."
  (interactive)
  (workbench--resize-exit)
  (workbench--resize-message)
  (let ((terminal (frame-terminal)))
    (set-terminal-parameter
     terminal 'workbench-resize-cancel
     (set-transient-map workbench-resize-map t
                        (lambda ()
                          (set-terminal-parameter terminal 'workbench-resize-cancel nil)
                          (message "Resize done"))))))

;; Apply the profile default theme after all modules have loaded.
(add-hook 'doom-init-ui-hook #'workbench--apply-default-theme)
