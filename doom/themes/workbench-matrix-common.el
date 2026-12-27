;;; workbench-matrix-common.el --- Shared Matrix faces -*- lexical-binding: t; no-byte-compile: t; -*-

(require 'doom-themes)

(defmacro workbench-define-matrix-theme (name description palette faces &optional variables)
  "Define NAME with DESCRIPTION and a variant's PALETTE, FACES and VARIABLES.
Share the semantic roles and leave font choice and display scaling to the user."
  (declare (indent 2))
  `(def-doom-theme ,name ,description
    :family 'workbench-matrix
    :background-mode 'dark

    ;; True colour, xterm-256 and basic ANSI.
    ((bg         '("#000000" "black" "black"))
     (bg-alt     bg)
     (base0      bg)
     (green      '("#00ff41" "#00ff5f" "brightgreen"))
     ,@palette
     (grey       base4)
     (highlight    green)
     (vertical-bar base3)
     (selection    base3)
     (builtin      blue)
     (comments     base6)
     (doc-comments base7)
     (constants    cyan)
     (functions    base8)
     (keywords     green)
     (methods      magenta)
     (operators    base7)
     (type         violet)
     (strings      teal)
     (variables    fg)
     (numbers      cyan)
     (region       base3)
     (error        red)
     (warning      yellow)
     (success      green)
     (vc-modified  yellow)
     (vc-added     green)
     (vc-deleted   red)

     (modeline-fg              fg)
     (modeline-fg-alt          base6)
     (modeline-bg              base2)
     (modeline-bg-alt          base1)
     (modeline-bg-inactive     base1)
     (modeline-bg-inactive-alt base0))

    ;;;; Face overrides
    (((shadow &override) :foreground base6)
     ((line-number &override) :foreground base6)
     ((line-number-current-line &override) :foreground green)
     (mode-line :background modeline-bg :foreground modeline-fg)
     (mode-line-inactive :background modeline-bg-inactive :foreground modeline-fg-alt)
     (mode-line-emphasis :foreground green)
     (cursor :background green)
     (doom-modeline-bar :background green)
     (doom-modeline-buffer-file :inherit 'mode-line-buffer-id :weight 'bold)
     (treemacs-root-face :foreground green :weight 'bold)
     (treemacs-git-modified-face :foreground yellow)
     (treemacs-git-added-face :foreground green)
     ;; Gnus inherits from this face when EWW loads. Doom's reverse link cycles.
     (gnus-group-news-low-empty :foreground base6 :weight 'normal)
     ;; Selection/highlight — visible green band on black
     (highlight :background base3 :foreground base8)
     (hl-line :background base2 :extend t)
     (minibuffer-prompt :foreground green :weight 'bold)
     (link :foreground cyan :underline t)
     (header-line :background bg-alt :foreground fg)
     (fringe :background bg :foreground base5)
     (workbench-slides-stage :background bg :foreground fg)
     (workbench-delivery-focus :background base2 :extend t)
     (workbench-selected-row :background green :foreground bg :extend t)
     (region :background base3)
     ;; Vertico/minibuffer — the workspace switcher, file picker, etc.
     (vertico-current :background base3 :foreground fg :weight 'bold)
     (completions-common-part :foreground green :weight 'bold)
     (completions-first-difference :foreground cyan)
     (orderless-match-face-0 :foreground green :weight 'bold)
     (orderless-match-face-1 :foreground cyan :weight 'bold)
     (orderless-match-face-2 :foreground violet :weight 'bold)
     (orderless-match-face-3 :foreground yellow :weight 'bold)
     ;; Doom workspace tab bar
     (+workspace-tab-selected-face :background base3 :foreground green :weight 'bold)
     (+workspace-tab-face :foreground base6)
     ;; Which-key popup
     (which-key-key-face :foreground green :weight 'bold)
     (which-key-command-description-face :foreground fg)
     (which-key-group-description-face :foreground cyan)
     ,@faces)

    ,variables))

(provide 'workbench-matrix-common)
;;; workbench-matrix-common.el ends here
