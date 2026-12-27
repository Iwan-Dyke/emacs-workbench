;;; workbench-wayne-tech-theme.el --- Wayne Tech in graphite, ice blue and signal gold -*- lexical-binding: t; no-byte-compile: t; -*-

(require 'workbench-console-common
         (expand-file-name "workbench-console-common" (file-name-directory load-file-name)))

(workbench-define-console-theme workbench-wayne-tech
  "Wayne Tech in graphite, ice blue and signal gold."
  skyline "WAYNE TECH"
  ;; True colour, xterm-256 and basic ANSI.
  ((bg          '("#090c11" "black" "black"))
   (fg          '("#dce7ef" "#d7d7ff" "brightwhite"))
   (base0       '("#05070a" "black" "black"))
   (base1       '("#101720" "#121212" "black"))
   (base2       '("#17222e" "#1c1c1c" "black"))
   (base3       '("#213246" "#303030" "brightblack"))
   (base4       '("#2e4153" "#444444" "brightblack"))
   (base5       '("#50647a" "#626262" "brightblack"))
   (base6       '("#90a5ba" "#87afd7" "white"))
   (base7       '("#acc2d5" "#afd7ff" "white"))
   (base8       '("#f3f8ff" "#ffffff" "brightwhite"))
   (red         '("#ff8284" "#ff8787" "brightred"))
   (orange      '("#efaa71" "#ffaf5f" "brightyellow"))
   (yellow      '("#ffcc4d" "#ffd75f" "brightyellow"))
   (green       '("#80ceae" "#87d7af" "green"))
   (teal        '("#95cfcd" "#87d7d7" "brightcyan"))
   (blue        '("#83bcee" "#87afff" "brightblue"))
   (dark-blue   '("#326492" "#005faf" "blue"))
   (magenta     '("#aac8f6" "#afd7ff" "brightblue"))
   (violet      '("#c1c0ed" "#afafff" "brightmagenta"))
   (cyan        '("#91d4ff" "#87d7ff" "brightcyan"))
   (dark-cyan   '("#5895b6" "#5fafd7" "cyan"))
   (highlight   yellow)
   (instrument  blue)
   (badge       cyan)
   (keywords    yellow)
   (warning     orange)))

;;; workbench-wayne-tech-theme.el ends here
