;;; chiasmus-file-canvas.el --- Local starts, calls and ends on Canvas -*- lexical-binding: t; -*-

(require 'workbench-chiasmus-map
         (expand-file-name "chiasmus-map" (file-name-directory (macroexp-file-name))))
(require 'workbench-chiasmus-flow
         (expand-file-name "chiasmus-flow" (file-name-directory (macroexp-file-name))))

(defun workbench-file-map--header (page width)
  (let* ((file (cadr (plist-get page :focus))) (data (plist-get page :data))
         (x (- width 757)) (status (plist-get page :status)))
    (workbench-map--box 0 0 width 84 :panel)
    (workbench-map--logo 27 25)
    (workbench-map--label 80 30 (if data "Data flow" "File flow") 8 :ink 160)
    (workbench-map--label 81 57 (plist-get page :project) 11 :low 160)
    (workbench-map--box 252 18 1 47 :rule)
    (workbench-map--location 274 29 (or data (plist-get file :name)) 4 :ink (- x 288))
    (workbench-map--location 274 57 (or status (plist-get page :data-summary) (plist-get file :file)) 11
                             (if (or status (and data (> (plist-get page :partial) 0))) :warn :low) (- x 288))
    (unless (plist-get page :reading)
      (workbench-map--button x 42 87 (if data "m   Map" "d   List") 'definitions)
      (workbench-map--button (+ x 98) 42 92 "f   Find" 'pick)
      (workbench-map--zoom-controls page width))
    (workbench-map--size-controls page width)
    (workbench-map--rule 0 83 width)))

(defun workbench-file-map--name (item x y w font ink)
  "Drop a long namespace before shortening the distinctive end of a name."
  (let ((name (workbench-flow-name item (- w 2) (lambda (s) (workbench-map--width font s)))))
    (workbench-map--label x y name font ink w)))

(defun workbench-file-map--card (page item x y w h _zoom)
  "Mark each card's role in the file separately from its declared kind."
  (let* ((role (gethash item (workbench-graph-layout-roles (plist-get page :layout))))
         (link (plist-get page :relation)) (chain (plist-get page :chain))
         (selected (eq item (plist-get page :target)))
         (peer (workbench-graph-peer-side page item))
         (muted (or (and chain (not (workbench-graph-on-chain-p chain item)))
                    (and link (not selected) (not peer))))
         (accent (cond (muted :dim) ((eq role 'start) :green) ((eq role 'end) :purple)
                       ((eq role 'loop) :warn) ((eq role 'single) :dim) (t :low)))
         (ink (cond (selected :active) (muted :dim) (t :ink)))
         (border (cond (selected :active) (peer :wire) ((and chain (not muted)) :low) (t :edge)))
         (cy (+ y (/ h 2.0))) (font (if (> w 238) 2 9)))
    (when selected (workbench-map--box (- x 4) (- y 4) (+ w 8) (+ h 8) :ring 11))
    (workbench-map--box x y w h (cond (selected :on) (muted :graph) (t :card)) 8 border (if selected 2 1))
    (cond
     ((and (> w 155) (>= h 51))
      (let* ((lines (and (>= h 69)
                         (workbench-flow-split-name (plist-get item :name) (- w 26)
                                                    (lambda (s) (workbench-map--width font s)))))
             (top (- cy (if lines 21 14))) (line (format "L%d" (plist-get item :line)))
             (kind (pcase (plist-get item :kind)
                     ('entry "Entry") ('key "Key") ('hook "Hook") ('test "Test")))
             (label (or (plist-get item :data-kind) (workbench-graph-role-label role)))
             (space (- w 24 (workbench-map--width 7 line))))
        (workbench-map--dot (+ x 15) top 3.5 accent)
        (workbench-map--label (+ x 27) top (if (and kind (> space 145))
                                               (concat label "  ·  " kind) label)
                              0 accent (- space 12))
        (workbench-map--label (+ x w -88) top line 7 :dim 76 'right)
        (if lines
            (progn
              (workbench-map--label (+ x 12) cy (car lines) font ink (- w 24))
              (workbench-map--label (+ x 12) (+ cy 19) (cdr lines) font ink (- w 24)))
          (workbench-file-map--name item (+ x 12) (+ cy 12) (- w 24) font ink))))
     ((and (> w 74) (> h 20))
      (let* ((label (when (and (not (plist-get page :data)) (> w 101) (memq role '(start end loop)))
                      (workbench-graph-role-label role)))
             (pad (if label (+ (workbench-map--width 0 label) 9) 0)))
        (when label (workbench-map--label (+ x 8) cy label 0 accent pad))
        (workbench-file-map--name item (+ x 8 pad) cy (- w 16 pad) 9 ink)))
     (t (workbench-map--box (+ x 2) (- cy 1) (max 1 (- w 4)) 2 (if selected ink accent))))
    (workbench-map--card-hit page item nil x y w h)))

(defun workbench-file-map--peers (page side x top)
  "Show a local neighbour's name, direction and evidence. Tab visits every link."
  (let* ((incoming (eq side :left)) (ink (if incoming :purple :green))
         (links (plist-get page side)) (n (length links)))
    (workbench-map--label x top (format "%s   %d" (if (plist-get page :data)
                                                     (if incoming "Inputs" "Feeds")
                                                   (if incoming "Called by" "Calls")) n) 9 ink 132)
    (when (> n 3)
      (workbench-map--label (+ x 133) top "Tab all" 11 :low 65 'right)
      (workbench-map--hit (+ x 133) (- top 13) 65 26 'inspect))
    (unless links
      (workbench-map--label x (+ top 32)
                            (if (workbench-graph-filter (plist-get page :graph))
                                "None in this view" "None mapped") 11 :dim 198))
    (cl-loop for (item . count) in links for i from 0 below 3 for y = (+ top 32 (* i 29))
             for kind = (workbench-graph-step-kind page item side)
             for line = (format "L%d" (plist-get item :line))
             for room = (- 167 (workbench-map--width 7 line)) do
             (workbench-map--stroke-span x y 17 0 ink kind)
             (workbench-file-map--name item (+ x 24) y room 11 :body)
             (workbench-map--label (+ x 128) y line 7 :dim 70 'right)
             (workbench-map--hit x (- y 14) 200 28 (list side item count kind)))))

(defun workbench-file-map--detail (page x y)
  (let* ((link (plist-get page :relation)) (outside (plist-get page :outside))
         (target (plist-get page :target))
         (hover (and (not link) (plist-get page :hover) (not (eq target (plist-get page :preview)))))
         (layout (plist-get page :layout)))
    (workbench-map--box x y 462 228 :panel 10 :edge)
    ;; The code preview follows the pointer. The links stay with the selection.
    (if hover
        (workbench-map--location (+ x 19) (+ y 28)
                                 (format "Selected   %s   L%d" (plist-get target :name) (plist-get target :line))
                                 2 :active 424)
      (let ((title
             (if link
                 (let ((links (workbench-graph-relations page)))
                   (format "Link %d of %d" (1+ (cl-position link links :test #'equal)) (length links)))
               (or (plist-get target :data-kind)
                   (pcase (gethash target (workbench-graph-layout-roles layout))
                     ('start "Local start") ('end "Local end") ('loop "Local loop")
                     ('single "Unlinked here") (_ "In this file"))))))
        (workbench-map--label (+ x 19) (+ y 28) title 2 :ink 168))
      (workbench-map--label (+ x 189) (+ y 28)
                            (if (plist-get page :data) (format "%d downstream" (plist-get page :downstream))
                              (workbench-graph-layout-summary layout)) 9 :low 252 'right))
    (workbench-map--rule (+ x 1) (+ y 51) 460)
    (if link
        (let ((pair (plist-get page :example)))
          (workbench-map--label (+ x 19) (+ y 76)
                                (workbench-graph-fact-label (plist-get page :fact)) 9 :active 410)
          (cl-loop for item in (list (car pair) (cdr pair)) for label in '("From" "To")
                   for cy from (+ y 110) by 33 do
                   (workbench-map--label (+ x 19) cy label 1 :low)
                   (workbench-map--location (+ x 82) cy (plist-get item :name) 2 :ink 291)
                   (workbench-map--label (+ x 376) cy (format "L%d" (plist-get item :line)) 7 :low 65 'right)))
      (workbench-file-map--peers page :left (+ x 20) (+ y 76))
      (workbench-file-map--peers page :right (+ x 242) (+ y 76)))
    (workbench-map--rule (+ x 1) (+ y 180) 460)
    (if link
        (progn
          (workbench-map--button (+ x 19) (+ y 204) 127 "Tab   Back" 'inspect)
          (workbench-map--button (+ x 159) (+ y 204) 135
                                 (if (plist-get page :data) "p   Code" "p   Pair") 'example)
          (workbench-map--button (+ x 305) (+ y 204) 138 "RET   Follow" 'open t))
      (if (plist-get page :data)
          (progn
            (workbench-map--button (+ x 19) (+ y 204) 191
                                   (if (plist-get page :impact-map) "i   Back" "i   Impact") 'impact)
            (workbench-map--button (+ x 225) (+ y 204) 218
                                   (if (plist-get target :owner) "RET   View code" "RET   Trace column") 'enter t))
        (workbench-map--label (+ x 19) (+ y 204)
                              (format "Other files    %d in   ·   %d out" (car outside) (cdr outside)) 11 :low 246)
        (workbench-map--button (+ x 269) (+ y 204) 174 "x   Expand flow" 'flow t)))))

(defun workbench-file-map--footer (page width y)
  (let ((x 17) (reading (plist-get page :reading)) (link (plist-get page :relation)))
    (workbench-map--box 0 (- y 29) width 58 :panel)
    (workbench-map--rule 0 (- y 29) width)
    (dolist (item (cond (reading '(("j/k" "Scroll") ("h/l" "Pan") ("PgUp/Dn" "Page") ("BS" "Back")
                                   ("RET" "Open source")))
                        (link (list '("j/k" "Link") '("RET" "Follow") '("Tab" "Back")
                                    (list "p" (if (plist-get page :data) "Code" "Pair"))))
                        ((plist-get page :data)
                         '(("hjkl" "Move") ("BS" "Back") ("Tab" "Links") ("p" "Code") ("s" "Source")
                           ("HJKL" "Pan") ("D" "Code map" data-toggle)))
                        (t '(("hjkl" "Move") ("RET" "Function") ("BS" "Back") ("Tab" "Links")
                             ("^" "Start" start) ("$" "End" end)
                             ("p" "Code") ("s" "Source") ("HJKL" "Pan")))))
      (let ((next (workbench-map--hint x y (car item) (cadr item))))
        (when (nth 2 item) (workbench-map--hit x (- y 17) (- next x 10) 34 (nth 2 item)))
        (setq x next)))
    (when (and (> width 1440) (not reading) (not link) (not (plist-get page :data)))
      (setq x (workbench-map--hint x y "i" "Impact")))
    (workbench-map--hint x y "?" "Keys")
    (workbench-map--button (- width 99) y 80 "q   Hide" 'hide)))

(defun workbench-graph-paint-definitions (page fit previous)
  "Draw the local call map above its saved code and the selected function's links."
  (let* ((width (floor (car fit) (nth 2 fit))) (height (floor (cadr fit) (nth 2 fit)))
         (reading (plist-get page :reading)) (top (- height 357))
         (view (unless reading (workbench-graph-viewport page (list 0 84 width (- top 84)))))
         (result
          (workbench-map--paint
           (append view page) fit previous
           (lambda (data)
             (unless reading
               (workbench-map--plane data #'workbench-file-map--card)
               (workbench-map--mask-controls data)
               (workbench-map--box 0 top width (- height top) :bg)
               (workbench-map--guide data width top)
               (workbench-file-map--detail data (- width 481) (+ top 58)))
             (apply #'workbench-map--preview data (plist-get data :code-box))
             (workbench-file-map--header data width)
             (workbench-file-map--footer data width (- height 29))))))
    (append view result)))

(provide 'workbench-chiasmus-file-canvas)
;;; chiasmus-file-canvas.el ends here
