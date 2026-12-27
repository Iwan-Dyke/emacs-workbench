;;; workbench-tardis-theme.el --- TARDIS OS for the Twelfth Doctor in amber and deep petrol -*- lexical-binding: t; no-byte-compile: t; -*-

(require 'workbench-console-common
         (expand-file-name "workbench-console-common" (file-name-directory load-file-name)))

(workbench-define-console-theme workbench-tardis
  "TARDIS OS for the Twelfth Doctor in amber and deep petrol."
  orrery "TARDIS OS"
  ;; True colour, xterm-256 and basic ANSI.
  ((bg          '("#05131d" "black" "black"))
   (fg          '("#e2f1f1" "#d7ffff" "brightwhite"))
   (base0       '("#020a11" "black" "black"))
   (base1       '("#0b222f" "#121212" "black"))
   (base2       '("#0f2d3d" "#1c1c1c" "black"))
   (base3       '("#133949" "#005f5f" "brightblack"))
   (base4       '("#235061" "#005f5f" "cyan"))
   (base5       '("#3f7583" "#5f8787" "cyan"))
   (base6       '("#88aebb" "#87afaf" "white"))
   (base7       '("#a5c9d1" "#afd7d7" "white"))
   (base8       '("#fff4d9" "#ffffd7" "brightwhite"))
   (red         '("#ff897b" "#ff8787" "brightred"))
   (orange      '("#ffb14c" "#ffaf5f" "brightyellow"))
   (yellow      '("#ffdb88" "#ffd787" "brightyellow"))
   (green       '("#89dbc0" "#87d7af" "brightgreen"))
   (teal        '("#98ded2" "#87d7d7" "brightgreen"))
   (blue        '("#83c7f3" "#87d7ff" "brightblue"))
   (dark-blue   '("#226489" "#005f87" "blue"))
   (magenta     '("#f0c196" "#ffaf87" "yellow"))
   (violet      '("#ffe0a8" "#ffd7af" "yellow"))
   (cyan        '("#58d8ec" "#5fd7ff" "brightcyan"))
   (dark-cyan   '("#388e9f" "#5fafaf" "cyan"))
   (highlight   orange)
   (instrument  cyan)
   (badge       cyan)
   (keywords    orange)
   (numbers     orange)
   (warning     yellow)))

;;; workbench-tardis-theme.el ends here
