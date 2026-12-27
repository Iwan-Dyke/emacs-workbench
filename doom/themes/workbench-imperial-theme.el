;;; workbench-imperial-theme.el --- Imperial tactical displays in scarlet, black and bone -*- lexical-binding: t; no-byte-compile: t; -*-

(require 'workbench-console-common
         (expand-file-name "workbench-console-common" (file-name-directory load-file-name)))

(workbench-define-console-theme workbench-imperial
  "Imperial tactical displays in scarlet, black and bone."
  fleet "IMPERIAL"
  ;; True colour, xterm-256 and basic ANSI.
  ((bg          '("#070506" "black" "black"))
   (fg          '("#f3e9e7" "#ffd7d7" "brightwhite"))
   (base0       '("#030202" "black" "black"))
   (base1       '("#140e10" "#121212" "black"))
   (base2       '("#201317" "#1c1c1c" "black"))
   (base3       '("#381116" "#5f0000" "black"))
   (base4       '("#512228" "#5f0000" "red"))
   (base5       '("#88424b" "#875f5f" "red"))
   (base6       '("#bc999b" "#af8787" "white"))
   (base7       '("#d9bdba" "#d7afaf" "white"))
   (base8       '("#fff6ed" "#ffffff" "brightwhite"))
   (red         '("#ff7373" "#ff8787" "brightred"))
   (orange      '("#ffb689" "#ffaf87" "brightyellow"))
   (yellow      '("#ffce9c" "#ffd7af" "yellow"))
   (green       '("#e1d7c9" "#d7d7af" "white"))
   (teal        '("#dfb4a3" "#d7af87" "white"))
   (blue        '("#f99791" "#ff8787" "brightred"))
   (dark-blue   '("#92393c" "#870000" "red"))
   (magenta     '("#f6d0bd" "#ffd7af" "brightwhite"))
   (violet      '("#ffaca5" "#ffafaf" "brightred"))
   (cyan        '("#fff0df" "#ffd7d7" "brightwhite"))
   (dark-cyan   '("#ae6164" "#af5f5f" "red"))
   (highlight   '("#ff444d" "#ff5f5f" "brightred"))
   (instrument  highlight)
   (badge       blue)
   (keywords    red)
   (numbers     orange)
   (warning     yellow)))

;;; workbench-imperial-theme.el ends here
