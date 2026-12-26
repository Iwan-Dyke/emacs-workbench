;;; workbench-matrix-theme.el --- black and green -*- lexical-binding: t; no-byte-compile: t; -*-
;;; Commentary:
;;; The Matrix — pure black background, phosphor green foreground.
;;; Code:

(require 'doom-themes)

(def-doom-theme workbench-matrix
  "Black and green terminal theme."
  :family 'workbench-matrix
  :background-mode 'dark

  ;; name        default       256         16
  ((bg         '("#000000" "black"     "black"        ))
   (fg         '("#00ff41" "#00ff00"   "green"        ))
   (bg-alt     '("#050a05" "black"     "black"        ))
   (fg-alt     '("#1a7a2e" "#005f00"   "green"        ))

   (base0      '("#000000" "black"     "black"        ))
   (base1      '("#021a02" "#1e1e1e"   "brightblack"  ))
   (base2      '("#0a2a0a" "#2e2e2e"   "brightblack"  ))
   (base3      '("#0f3a0f" "#262626"   "brightblack"  ))
   (base4      '("#1a4a1a" "#3f3f3f"   "brightblack"  ))
   (base5      '("#2d6b2d" "#525252"   "brightblack"  ))
   (base6      '("#4b9e4b" "#878787"   "brightblack"  ))
   (base7      '("#5aad5a" "#979797"   "brightblack"  ))
   (base8      '("#b0ffb0" "#dfdfdf"   "white"        ))

   (grey       base4)
   (red        '("#ff2020" "#ff6655"   "red"          ))
   (orange     '("#7aff41" "#00ff00"   "green"        ))
   (green      '("#00ff41" "#00ff00"   "green"        ))
   (teal       '("#00cc66" "#44b9b1"   "brightgreen"  ))
   (yellow     '("#80ff00" "#ECBE7B"   "yellow"       ))
   (blue       '("#00ff99" "#51afef"   "brightblue"   ))
   (dark-blue  '("#006633" "#2257A0"   "blue"         ))
   (magenta    '("#00ff80" "#00ff00"   "green"        ))
   (violet     '("#66ffaa" "#00ff00"   "green"        ))
   (cyan       '("#33ffcc" "#46D9FF"   "brightcyan"   ))
   (dark-cyan  '("#00804d" "#5699AF"   "cyan"         ))

   ;; Syntax classes — phosphor glow hierarchy (bright → dim)
   (highlight    green)
   (vertical-bar (doom-darken base3 0.2))
   (selection    '("#1a4a1a" "#005f00"   "green"        ))
   (builtin      '("#33ff66" "#00ff00"   "green"        ))  ; bright phosphor
   (comments     base6)
   (doc-comments base7)                                      ; brighter than comments for distinction
   (constants    '("#00ffcc" "#00ff00"   "cyan"         ))  ; distinct cyan-green
   (functions    '("#66ff99" "#00ff00"   "green"        ))  ; bright — active phosphor
   (keywords     '("#00ff41" "#00ff00"   "green"        ))  ; full intensity phosphor
   (methods      cyan)
   (operators    base7)                                      ; bumped from base6
   (type         '("#99ffbb" "#00ff00"   "green"        ))  ; lighter green — structure
   (strings      '("#00cc88" "#00ff00"   "green"        ))  ; teal-green — data
   (variables    '("#b0ffb0" "#dfdfdf"   "white"        ))  ; pale green — max phosphor
   (numbers      '("#33ffaa" "#00ff00"   "green"        ))  ; mint — literals
   (region       `(,(doom-lighten (car base3) 0.4) ,@(doom-lighten (cdr base1) 0.35)))
   (error        red)
   (warning      yellow)
   (success      green)
   (vc-modified  yellow)
   (vc-added     green)
   (vc-deleted   red)

   ;; Theme-specific
   (modeline-fg          fg)
   (modeline-fg-alt      base6)
   (modeline-bg          base2)
   (modeline-bg-alt      base1)
   (modeline-bg-inactive base1)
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
   (treemacs-root-face :foreground green :weight 'bold :height 1.1)
   (treemacs-git-modified-face :foreground yellow)
   (treemacs-git-added-face :foreground green)
   ;; Gnus inherits from this face when EWW loads. Doom's reverse link cycles.
   (gnus-group-news-low-empty :foreground base5 :weight 'normal)
   ;; Selection/highlight — visible green band on black
   (highlight :background base3 :foreground fg)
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
   (which-key-group-description-face :foreground cyan))

  ;;;; Variable overrides
  ())

;;; workbench-matrix-theme.el ends here
