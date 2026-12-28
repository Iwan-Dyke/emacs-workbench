;;; chiasmus-view.el --- Code explorer presentation and text fallback -*- lexical-binding: t; -*-

(require 'workbench-chiasmus-model
         (expand-file-name "chiasmus-model" (file-name-directory (macroexp-file-name))))
(require 'workbench-chiasmus-viewport
         (expand-file-name "chiasmus-viewport" (file-name-directory (macroexp-file-name))))
(require 'workbench-canvas-ui
         (expand-file-name "../tools/canvas-ui" (file-name-directory (macroexp-file-name))))
(autoload 'workbench-graph-paint
  (expand-file-name "chiasmus-canvas" (file-name-directory (macroexp-file-name))))
(autoload 'workbench-graph-paint-map
  (expand-file-name "chiasmus-map" (file-name-directory (macroexp-file-name))))
(autoload 'workbench-graph-text-map
  (expand-file-name "chiasmus-text" (file-name-directory (macroexp-file-name))))

(defvar-local workbench-graph--size nil)

(defun workbench-graph--geometry (window)
  (let ((frame (window-frame window)))
    (list (window-body-width window t) (window-body-height window t)
          (and (workbench-canvas-available-p frame) (workbench-canvas-pixel-scale frame))
          (frame-char-height frame) custom-enabled-themes)))

(defun workbench-graph-resized-p (window)
  (not (equal (workbench-graph--geometry window) workbench-graph--size)))

(defun workbench-graph-fit (geometry &optional map)
  "Fit a readable Canvas to GEOMETRY, bounding its backing pixel vector."
  (pcase-let ((`(,width ,height ,density ,font . ,_) geometry))
    (let* ((limit (if map (min 1.0 (sqrt (/ 8600000.0 (max 1 (* width height))))) 1.0))
           (w (floor (* limit (- width 4)))) (h (floor (* limit (- height 4))))
           (scale (if map (min (/ w 1310.0) (/ h 790.0) (max 1.0 (* .052 font)) 2.5)
                    (min (/ w 1534.0) (/ h 892.0) 2.5))))
      (when (and density (>= scale (max 0.72 (* 0.035 font))))
        (unless map (setq w (floor (* scale 1534)) h (floor (* scale 892))))
        (list w h scale (if (> (* w h density density) 8600000) 1 density))))))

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
      (line "j/k select   h/l level   RET source   i impact   m map   q hide" 'help-key-binding)
      (line "/ find   . cursor   r refresh   v view   ? keys   ·   Static links" 'shadow)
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
         (map (memq (plist-get page :level) '(repo folder)))
         (fit (and page (not text) (workbench-graph-fit geometry map)))
         (graph (plist-get page :graph)))
    (setq workbench-graph--size geometry)
    (unless graph (workbench-graph-reset-views))
    (when graph
      (push (format "%d saved files   ·   %d skipped   ·   %d ambiguous links"
                    (length (workbench-graph-files graph))
                    (workbench-graph-skipped graph) (workbench-graph-ambiguous graph)) page)
      (push :summary page))
    (erase-buffer)
    (setq-local truncate-lines (not notice) truncate-partial-width-windows nil)
    (setq workbench-graph--display
          (when fit
            (condition-case nil
                (funcall (if map #'workbench-graph-paint-map #'workbench-graph-paint)
                         page fit (plist-get workbench-graph--display :image))
              (error nil))))
    (cond
     (notice (insert "\n  " (propertize "Chiasmus" 'face 'bold) "\n\n  " notice
                     "\n\n  r refresh    q return to editor\n"))
     (workbench-graph--display
      (let ((margin (/ (- (car geometry) (car fit)) 2)))
        (when (> margin 2)
          (insert (propertize " " 'display (list 'space :width (list margin))))))
      (workbench-canvas-insert (plist-get workbench-graph--display :image) "Chiasmus code map"))
     (map (setq workbench-graph--display
                (workbench-graph-text-map
                 (plist-put page :can-switch (workbench-graph-fit geometry t)) window)))
     (t (workbench-graph--text page window)))
    (goto-char (point-min))
    (set-window-start window (point-min))
    (set-window-hscroll window 0)
    (set-buffer-modified-p nil)))

(provide 'workbench-chiasmus-view)
;;; chiasmus-view.el ends here
