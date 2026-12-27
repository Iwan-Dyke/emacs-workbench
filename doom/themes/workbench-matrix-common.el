;;; workbench-matrix-common.el --- Shared phosphor palette -*- lexical-binding: t; no-byte-compile: t; -*-

(require 'doom-themes)

(defmacro workbench-define-matrix-theme (name description terminal)
  "Define NAME with DESCRIPTION and the compact TERMINAL or graphical palette.
Each entry point declares one independent Doom theme.  Keep the user's font,
including its family and size, and reserve full intensity for interaction."
  `(def-doom-theme ,name ,description
    :family 'workbench-matrix
    :background-mode 'dark

    ;; True colour, xterm-256 and basic ANSI.  Body copy is quieter on glass.
    ((bg         ',(if terminal '("#000000" "black" "black") '("#030b08" "black" "black")))
     (fg         ',(if terminal '("#72ed96" "#87ff87" "green") '("#c0f6d5" "#afffd7" "white")))
     (bg-alt     ',(if terminal '("#000000" "black" "black") '("#07150f" "black" "black")))
     (fg-alt     '("#82bd97" "#87af87" "green"))

     (base0      '("#000000" "black" "black"))
     (base1      '("#07170f" "black" "black"))
     (base2      '("#0b2419" "#121212" "black"))
     (base3      '("#103e29" "#005f00" "brightblack"))
     (base4      '("#1d5038" "#005f00" "brightblack"))
     (base5      '("#407956" "#5f875f" "green"))
     (base6      '("#68aa82" "#87af87" "green"))
     (base7      '("#8dcfa3" "#87d7af" "green"))
     (base8      '("#dbffe2" "#d7ffd7" "white"))

     (grey       base4)
     (red        '("#ff8077" "#ff8787" "brightred"))
     (orange     '("#f6ae6e" "#ffaf5f" "yellow"))
     (green      ',(if terminal '("#00ff41" "#00ff5f" "brightgreen") '("#34f585" "#5fff87" "brightgreen")))
     (teal       '("#57dc9e" "#5fd7af" "green"))
     (yellow     '("#ffd275" "#ffd787" "yellow"))
     (blue       '("#64e7ab" "#5fffaf" "brightgreen"))
     (dark-blue  '("#1e6a46" "#005f5f" "green"))
     (magenta    '("#91f5bf" "#87ffaf" "brightgreen"))
     (violet     '("#adf7bb" "#afffaf" "brightgreen"))
     (cyan       '("#69f5ce" "#5fffd7" "brightcyan"))
     (dark-cyan  '("#409877" "#5faf87" "cyan"))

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
     ,@(when terminal
         '((variable-pitch :inherit 'default)
           (workbench-slides-title :foreground green :weight 'bold)
           (workbench-delivery-title :foreground green :weight 'bold)
           (workbench-delivery-heading :foreground green :weight 'bold)
           (workbench-dashboard-title :foreground green :weight 'bold)
           (workbench-dashboard-project-name :foreground green :weight 'bold)
           (workbench-dashboard-heading :foreground green :weight 'bold))))

    ,(when terminal
       '((doom-modeline-icon nil)
         (treemacs-no-png-images t)
         (dirvish-mode-line-bar-image-width 0)))))

(provide 'workbench-matrix-common)
;;; workbench-matrix-common.el ends here
