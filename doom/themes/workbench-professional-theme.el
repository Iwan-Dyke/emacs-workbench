;;; workbench-professional-theme.el --- White, mint and black -*- lexical-binding: t; no-byte-compile: t; -*-

(require 'workbench-console-common
         (expand-file-name "workbench-console-common" (file-name-directory load-file-name)))

(workbench-define-console-theme workbench-professional
  "White surfaces, mint selections and black type with dark green accents."
  nil nil
  ;; True colour, xterm-256 and basic ANSI. Keep light greens for fills.
  ((bg          '("#ffffff" "#ffffff" "white"))
   (fg          '("#101411" "#121212" "black"))
   (base0       bg)
   (base1       '("#f7fbf8" "#ffffff" "white"))
   (base2       '("#e5f7e9" "#d7ffd7" "white"))
   (base3       '("#bbf2c9" "#afffaf" "brightgreen"))
   (base4       '("#bdcfc3" "#bcbcbc" "green"))
   (base5       '("#586c60" "#626262" "brightblack"))
   (base6       '("#47564d" "#444444" "black"))
   (base7       '("#293b30" "#303030" "black"))
   (base8       '("#000000" "black" "black"))
   (green       '("#096330" "#005f00" "green"))
   (teal        '("#11603f" "#005f5f" "green"))
   (blue        '("#15422b" "#005f00" "black"))
   (cyan        '("#004e35" "#005f5f" "black"))
   (violet      '("#295436" "#005f00" "green"))
   (magenta     base7)
   (dark-blue   base3)
   (dark-cyan   base2)
   ;; Warnings are bold and errors are also underlined by the shared faces.
   (orange      base7)
   (yellow      base7)
   (red         base8)
   (highlight   green)
   (instrument  green)
   (badge       blue)
   (keywords    green)
   (numbers     violet)
   (warning     yellow)
   (removed     '("#f2f3f2" "#eeeeee" "white"))
   (removed-hi  '("#dfe3e0" "#dadada" "white")))
  :background light
  :faces
  (;; Retain distinct matches, prompts and warnings without extra hues.
   (isearch-group-1 :foreground base8 :background base3 :weight 'bold)
   (isearch-group-2 :foreground bg :background base7 :weight 'bold)
   (help-key-binding :foreground blue :background base2 :weight 'bold)
   (doom-modeline-debug-visual :inherit 'doom-modeline :foreground green :weight 'bold)
   (dired-broken-symlink :inherit 'error :foreground bg :background base7)
   (diff-error :inherit 'error :foreground bg :background base7)
   ;; Use mint only for additions. Doom normally tints removals with the region.
   (diff-removed :foreground fg :background removed)
   (magit-diff-added :foreground blue :background base2 :extend t)
   (magit-diff-added-highlight :foreground blue :background base3 :weight 'bold :extend t)
   (magit-diff-removed :foreground base7 :background removed :extend t)
   (magit-diff-removed-highlight :foreground fg :background removed-hi :weight 'bold :extend t)
   (magit-diff-added-indicator :foreground green :weight 'bold)
   (magit-diff-removed-indicator :foreground base8 :weight 'bold)
   (magit-diff-base-indicator :foreground base7 :weight 'bold)
   (magit-diff-whitespace-warning :foreground bg :background base8)
   (magit-diff-hunk-heading :foreground fg :background base4 :extend t)
   (magit-diff-hunk-heading-highlight :foreground bg :background base7 :weight 'bold :extend t)
   (magit-diff-hunk-heading-selection :foreground base3 :background base7 :weight 'bold :extend t)
   (magit-diff-lines-heading :foreground bg :background fg :extend t)
   (magit-diff-our-heading :foreground fg :background removed-hi :extend t)
   (magit-diff-base-heading :foreground fg :background base4 :extend t)
   (magit-diff-their-heading :foreground blue :background base3 :extend t)
   ;; Keep nested Org headings and today's date legible on white.
   ((outline-6 &override) :foreground base6)
   ((outline-7 &override) :foreground base7)
   ((outline-8 &override) :foreground blue)
   ((org-agenda-date-today &override) :foreground green)
   (org-upcoming-distant-deadline :foreground base6)
   (org-headline-todo :inherit 'org-todo)
   (org-date-selected :foreground blue :background base3 :weight 'bold)
   (org-dispatcher-highlight :inherit 'highlight :weight 'bold)
   (org-mode-line-clock-overrun :foreground bg :background base8 :weight 'bold)
   ((org-modern-date-active &override) :foreground fg :background base2)
   ((org-modern-time-active &override) :foreground bg :background green)
   ((org-modern-time-inactive &override) :foreground bg :background base6)
   ;; Keep black and dim terminal output visible on white.
   (ansi-color-black :foreground fg :background bg)
   (ansi-color-bright-black :foreground base6 :background base4)
   (term-color-black :foreground fg :background bg)
   (vterm-color-black :foreground fg :background bg)
   (vterm-color-bright-black :foreground base6 :background base4)))

;;; workbench-professional-theme.el ends here
