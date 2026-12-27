;;; workbench-wayne-tech-theme.el --- Wayne Tech in ice blue on midnight glass -*- lexical-binding: t; no-byte-compile: t; -*-

(require 'workbench-console-common
         (expand-file-name "workbench-console-common" (file-name-directory load-file-name)))

(workbench-define-console-theme workbench-wayne-tech
  "Wayne Tech in ice blue on midnight glass."
  scanner "WAYNE TECH"
  ;; True colour, xterm-256 and basic ANSI.
  ((bg          '("#050c14" "black" "black"))
   (fg          '("#dceefa" "#d7d7ff" "brightwhite"))
   (base0       '("#02070c" "black" "black"))
   (base1       '("#0b1825" "#121212" "black"))
   (base2       '("#102437" "#1c1c1c" "black"))
   (base3       '("#10344e" "#303030" "brightblack"))
   (base4       '("#25475f" "#444444" "brightblack"))
   (base5       '("#487891" "#626262" "brightblack"))
   (base6       '("#8baec3" "#87afd7" "white"))
   (base7       '("#aecfe0" "#afd7ff" "white"))
   (base8       '("#f0fbff" "#ffffff" "brightwhite"))
   (red         '("#ff8794" "#ff8787" "brightred"))
   (orange      '("#ffb599" "#ffaf87" "brightyellow"))
   (yellow      '("#ffd8a2" "#ffd75f" "brightyellow"))
   (green       '("#85dcd1" "#87d7af" "green"))
   (teal        '("#9cdde0" "#87d7d7" "brightcyan"))
   (blue        '("#72bbed" "#87afff" "brightblue"))
   (dark-blue   '("#286594" "#005faf" "blue"))
   (magenta     '("#a0c5ff" "#afd7ff" "brightblue"))
   (violet      '("#bfd1ff" "#afafff" "brightmagenta"))
   (cyan        '("#a4e7ff" "#87d7ff" "brightcyan"))
   (dark-cyan   '("#468caf" "#5fafd7" "cyan"))
   (highlight   '("#6edbff" "#5fd7ff" "brightcyan"))
   (instrument  blue)
   (badge       cyan)
   (keywords    highlight)
   (numbers     violet)
   (warning     orange)))

;;; workbench-wayne-tech-theme.el ends here
