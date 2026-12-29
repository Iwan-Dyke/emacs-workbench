;;; workbench-matrix-theme.el --- Matrix with graphical Workbench views -*- lexical-binding: t; no-byte-compile: t; -*-

(require 'workbench-matrix-common
         (expand-file-name "workbench-matrix-common" (file-name-directory load-file-name)))

(workbench-define-matrix-theme workbench-matrix
  "Matrix with graphical Workbench views."
  ;; Keep the same phosphor hue across Doom's colour roles. The brightest
  ;; green is reserved for interaction, the softer levels for sustained reading.
  ((fg         '("#55e572" "#5fd75f" "green"))
   (base1      '("#000701" "black" "black"))
   (base2      '("#021804" "black" "black"))
   (base3      '("#083914" "#005f00" "brightblack"))
   (base4      '("#125523" "#005f00" "brightblack"))
   (base5      '("#168b36" "#008700" "green"))
   (base6      '("#41b458" "#5faf5f" "green"))
   (base7      '("#5fc976" "#5fd75f" "green"))
   (base8      '("#a1ffb2" "#afffaf" "brightgreen"))
   (fg-alt     base7)
   (red        base8)
   ;; Reserve warm ink for PACE signals. Keep selection and editor faces green.
   (pace-red   '("#ff7474" "#ff5f5f" "brightred"))
   (pace-amber '("#e9bf75" "#ffd787" "yellow"))
   (orange     '("#81ee95" "#87ff87" "brightgreen"))
   (teal       '("#30cd57" "#00d75f" "green"))
   (yellow     '("#74ff87" "#87ff87" "brightgreen"))
   (blue       '("#49ef68" "#5fff5f" "brightgreen"))
   (dark-blue  base4)
   (magenta    orange)
   (violet     yellow)
   (cyan       '("#29ef55" "#00ff5f" "brightgreen"))
   (dark-cyan  base5))

  ;; Retain distinguishable cues without relying on different hues.
  (((font-lock-keyword-face &override) :weight 'bold)
   (success :foreground teal)
   (warning :foreground yellow :weight 'bold)
   (error :foreground red :weight 'bold :underline t)
   (isearch :background green :foreground bg :weight 'bold)
   (lazy-highlight :background base3 :foreground base8 :weight 'bold)
   (workbench-delivery-violation :foreground pace-red :weight 'bold)
   (workbench-delivery-warning :foreground pace-amber)
   (workbench-cc-decoration :foreground green)
   (workbench-cc-metadata :foreground base6)))

;;; workbench-matrix-theme.el ends here
