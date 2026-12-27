;;; workbench-matrix-terminal-theme.el --- Matrix with text-only Workbench views -*- lexical-binding: t; no-byte-compile: t; -*-

(require 'workbench-matrix-common
         (expand-file-name "workbench-matrix-common" (file-name-directory load-file-name)))

(workbench-define-matrix-theme workbench-matrix-terminal
  "Matrix with text-only Workbench views."
  ((fg         '("#72ed96" "#87ff87" "green"))
   (fg-alt     '("#82bd97" "#87af87" "green"))
   (base1      '("#07170f" "black" "black"))
   (base2      '("#0b2419" "#121212" "black"))
   (base3      '("#103e29" "#005f00" "brightblack"))
   (base4      '("#1d5038" "#005f00" "brightblack"))
   (base5      '("#407956" "#5f875f" "green"))
   (base6      '("#68aa82" "#87af87" "green"))
   (base7      '("#8dcfa3" "#87d7af" "green"))
   (base8      '("#dbffe2" "#d7ffd7" "white"))
   (red        '("#ff8077" "#ff8787" "brightred"))
   (orange     '("#f6ae6e" "#ffaf5f" "yellow"))
   (teal       '("#57dc9e" "#5fd7af" "green"))
   (yellow     '("#ffd275" "#ffd787" "yellow"))
   (blue       '("#64e7ab" "#5fffaf" "brightgreen"))
   (dark-blue  '("#1e6a46" "#005f5f" "green"))
   (magenta    '("#91f5bf" "#87ffaf" "brightgreen"))
   (violet     '("#adf7bb" "#afffaf" "brightgreen"))
   (cyan       '("#69f5ce" "#5fffd7" "brightcyan"))
   (dark-cyan  '("#409877" "#5faf87" "cyan")))
  ((variable-pitch :inherit 'default)
   (workbench-slides-title :foreground green :weight 'bold)
   (workbench-delivery-title :foreground green :weight 'bold)
   (workbench-delivery-heading :foreground green :weight 'bold)
   (workbench-dashboard-title :foreground green :weight 'bold)
   (workbench-dashboard-project-name :foreground green :weight 'bold)
   (workbench-dashboard-heading :foreground green :weight 'bold))
  ((doom-modeline-icon nil)
   (treemacs-no-png-images t)
   (dirvish-mode-line-bar-image-width 0)))

;;; workbench-matrix-terminal-theme.el ends here
