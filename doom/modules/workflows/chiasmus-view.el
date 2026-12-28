;;; chiasmus-view.el --- Code explorer presentation and text fallback -*- lexical-binding: t; -*-

(require 'workbench-chiasmus-model
         (expand-file-name "chiasmus-model" (file-name-directory (macroexp-file-name))))
(unless (featurep 'workbench-canvas-ui) (load! "../tools/canvas-ui"))
(declare-function workbench-canvas-available-p "../tools/canvas-ui")
(declare-function workbench-canvas-pixel-scale "../tools/canvas-ui")
(declare-function workbench-canvas-insert "../tools/canvas-ui")
(autoload 'workbench-graph-paint
  (expand-file-name "chiasmus-canvas" (file-name-directory (macroexp-file-name))))

(defvar-local workbench-graph--display nil)
(defvar-local workbench-graph--size nil)

(defun workbench-graph--geometry (window)
  (let ((frame (window-frame window)))
    (list (window-body-width window t) (window-body-height window t)
          (and (workbench-canvas-available-p frame) (workbench-canvas-pixel-scale frame))
          (frame-char-height frame) custom-enabled-themes)))

(defun workbench-graph-resized-p (window)
  (not (equal (workbench-graph--geometry window) workbench-graph--size)))

(defun workbench-graph-fit (geometry)
  "Fit a readable Canvas to GEOMETRY, bounding its backing pixel vector."
  (pcase-let ((`(,width ,height ,density ,font . ,_) geometry))
    (let ((scale (min (/ (- width 4) 1534.0) (/ (- height 4) 892.0) 2.5)))
      (when (and density (>= scale (max 0.72 (* 0.035 font))))
        (let ((w (floor (* scale 1534))) (h (floor (* scale 892))))
          (list w h scale (if (> (* w h density density) 8600000) 1 density)))))))

(defun workbench-graph-hit (pos)
  "Resolve an image or text POS using the layout actually displayed."
  (if-let* ((xy (posn-object-x-y pos))
            (scale (plist-get workbench-graph--display :scale)))
      (let ((x (/ (car xy) scale)) (y (/ (cdr xy) scale)))
        (cl-loop for (l top w h action) in (plist-get workbench-graph--display :hits)
                 when (and (<= l x (+ l w)) (<= top y (+ top h))) return action))
    (and (integerp (posn-point pos)) (get-text-property (posn-point pos) 'workbench-graph-item))))

(defun workbench-graph--text (page window)
  "Render the same navigation and verified source lines in a native buffer."
  (let* ((graph (plist-get page :graph))
         (level (plist-get page :level)) (target (plist-get page :target))
         (impact (plist-get page :impact)) (choice (plist-get page :choice))
         (rows (workbench-graph-rows page (max 3 (- (window-body-height window) 23))))
         (width (max 20 (- (window-body-width window) 5))))
    (cl-labels
        ((line (label face &optional item)
           (insert "  " (propertize (truncate-string-to-width label width nil nil "…")
                                    'face face 'workbench-graph-item item) "\n"))
         (links (title items)
           (line (format "%s  ·  %d" title (length items)) 'bold)
           (dolist (item (seq-take items 3))
             (line (format "  %s   %s" (plist-get item :name) (workbench-graph-at item))
                   'default item))))
      (line (format "Chiasmus   /   %s   /   %s" (plist-get page :project)
                    (pcase level ('repo "Repository") ('impact "Change impact")
                      (_ (capitalize (symbol-name level))))) 'bold)
      (line "h/l level   j/k select   i impact   RET open   q hide" 'help-key-binding)
      (line "/ find   g refresh   v view   ·   Static links from saved files" 'shadow)
      (line (format "%s   ·   %s" (workbench-graph-language-label graph) (plist-get page :summary)) 'shadow)
      (when-let* ((status (plist-get page :status))) (line status 'warning))
      (when target
        (line (if (plist-get target :line)
                  (format "%s   %s" (plist-get target :name) (workbench-graph-at target t))
                (workbench-graph-at target t))
              'font-lock-function-name-face))
      (line (format "%s   %d / %d"
                    (pcase level ('repo "Folders") ('folder "Files") ('file "Definitions")
                      ('function "Incoming · target · outgoing")
                      ('impact (concat (plist-get page :section-title) "   Tab section")))
                    (if choice (1+ (plist-get page :index)) 0) (length (plist-get page :items))) 'bold)
      (unless rows (line "No matching locations in this scope" 'shadow))
      (dolist (item rows)
        (let ((selected (eq item choice)))
          (line (format "%s %s   %s" (if selected "›" " ") (plist-get item :name)
                        (workbench-graph-summary graph item))
                (if selected 'highlight 'default) item)))
      (when (memq level '(file function impact))
        (when choice
          (line (workbench-graph-at choice t) 'font-lock-function-name-face 'open)
          (if-let* ((lines (plist-get page :lines)))
              (cl-loop for s in (seq-take lines 5) for i from (plist-get choice :line)
                       do (line (format "%4d   %s" i s) 'default 'open))
            (line "Source unavailable or changed. Refresh with g" 'warning))))
      (if (eq level 'impact)
          (links "Direct callers" (plist-get impact :direct))
        (links "Incoming" (mapcar #'car (plist-get page :left)))
        (links "Outgoing" (mapcar #'car (plist-get page :right))))
      (line (format "%d indirect callers   ·   %d events   ·   %d candidate tests"
                    (length (plist-get impact :indirect)) (length (plist-get impact :events))
                    (length (plist-get impact :tests))) 'shadow))))

(defun workbench-graph-clear ()
  "Release any backing image, hit map and source preview."
  (let ((inhibit-read-only t))
    (erase-buffer)
    (setq workbench-graph--display nil workbench-graph--size nil)
    (set-buffer-modified-p nil)))

(defun workbench-graph-display (window text notice page)
  "Render PAGE in WINDOW. Respect forced TEXT and use NOTICE while loading."
  (let* ((inhibit-read-only t)
         (geometry (workbench-graph--geometry window))
         (fit (and page (not text) (workbench-graph-fit geometry)))
         (graph (plist-get page :graph)))
    (setq workbench-graph--size geometry)
    (when graph
      (push (format "%d saved files   ·   %d skipped   ·   %d ambiguous links"
                    (- (hash-table-count (workbench-graph-paths graph))
                       (length (workbench-graph-folders graph)))
                    (workbench-graph-skipped graph) (workbench-graph-ambiguous graph)) page)
      (push :summary page))
    (erase-buffer)
    (setq-local truncate-lines (not notice) truncate-partial-width-windows nil)
    (setq workbench-graph--display
          (when fit
            (condition-case nil
                (workbench-graph-paint page fit (plist-get workbench-graph--display :image))
              (error nil))))
    (cond
     (notice (insert "\n  " (propertize "Chiasmus" 'face 'bold) "\n\n  " notice
                     "\n\n  g refresh    q return to editor\n"))
     (workbench-graph--display
      (let ((margin (/ (- (car geometry) (car fit)) 2)))
        (when (> margin 2)
          (insert (propertize " " 'display (list 'space :width (list margin))))))
      (workbench-canvas-insert (plist-get workbench-graph--display :image) "Chiasmus code map"))
     (t (workbench-graph--text page window)))
    (goto-char (point-min))
    (set-window-start window (point-min))
    (set-window-hscroll window 0)
    (set-buffer-modified-p nil)))

(provide 'workbench-chiasmus-view)
;;; chiasmus-view.el ends here
