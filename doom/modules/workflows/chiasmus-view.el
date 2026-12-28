;;; chiasmus-view.el --- Code explorer presentation and text fallback -*- lexical-binding: t; -*-

(require 'workbench-chiasmus-model
         (expand-file-name "chiasmus-model" (file-name-directory (macroexp-file-name))))
(require 'workbench-chiasmus-viewport
         (expand-file-name "chiasmus-viewport" (file-name-directory (macroexp-file-name))))
(require 'workbench-chiasmus-flow
         (expand-file-name "chiasmus-flow" (file-name-directory (macroexp-file-name))))
(require 'workbench-canvas-ui
         (expand-file-name "../tools/canvas-ui" (file-name-directory (macroexp-file-name))))
(autoload 'workbench-graph-paint
  (expand-file-name "chiasmus-canvas" (file-name-directory (macroexp-file-name))))
(autoload 'workbench-graph-paint-map
  (expand-file-name "chiasmus-map" (file-name-directory (macroexp-file-name))))
(autoload 'workbench-graph-paint-flow
  (expand-file-name "chiasmus-flow-canvas" (file-name-directory (macroexp-file-name))))
(autoload 'workbench-graph-paint-definitions
  (expand-file-name "chiasmus-file-canvas" (file-name-directory (macroexp-file-name))))
(autoload 'workbench-graph-text-map
  (expand-file-name "chiasmus-text" (file-name-directory (macroexp-file-name))))
(autoload 'workbench-graph-text-definitions
  (expand-file-name "chiasmus-text" (file-name-directory (macroexp-file-name))))
(autoload 'workbench-graph-text-details
  (expand-file-name "chiasmus-text" (file-name-directory (macroexp-file-name))))

(defvar-local workbench-graph--size nil)
(defvar-local workbench-graph--ui-percent 100
  "Canvas interface size relative to the automatic fit in this popup.")

(defun workbench-graph--geometry (window)
  (let ((frame (window-frame window)))
    (list (window-body-width window t) (window-body-height window t)
          (and (workbench-canvas-available-p frame) (workbench-canvas-pixel-scale frame))
          (frame-char-height frame) custom-enabled-themes)))

(defun workbench-graph-resized-p (window)
  (not (equal (workbench-graph--geometry window) workbench-graph--size)))

(defun workbench-graph-fit (geometry &optional map)
  "Fit Canvas to GEOMETRY using the frame font as the size reference.
MAP fills the window so a smaller UI leaves more room for the graph.
Keep the pixel budget and hit coordinates independent of the UI size."
  (pcase-let ((`(,width ,height ,density ,font . ,_) geometry))
    (let* ((limit (if map (min 1.0 (sqrt (/ 8600000.0 (max 1 (* width height))))) 1.0))
           (w (floor (* limit (- width 4)))) (h (floor (* limit (- height 4))))
           (cap (min 2.5 (/ w (if map 1310.0 1534.0)) (/ h (if map 790.0 892.0))))
           (auto (min cap (max .94 (* .046 font))))
           (scale (min cap (max .68 (* auto (/ workbench-graph--ui-percent 100.0))))))
      (when (and density (>= cap (max .70 (* .031 font))))
        (unless map (setq w (floor (* scale 1534)) h (floor (* scale 892))))
        (list w h scale (if (> (* w h density density) 8600000) 1 density))))))

(defun workbench-graph-resize-ui (window map step)
  "Change UI size by STEP in WINDOW, or restore automatic sizing at zero.
Do not accumulate invisible steps beyond the fit limit."
  (let* ((geometry (workbench-graph--geometry window))
         (before (nth 2 (workbench-graph-fit geometry map)))
         (next (if (zerop step) 100 (max 70 (min 150 (+ workbench-graph--ui-percent step)))))
         (after (let ((workbench-graph--ui-percent next))
                  (nth 2 (workbench-graph-fit geometry map)))))
    (cond ((zerop step) (setq workbench-graph--ui-percent 100))
          ((not before) (user-error "Text uses the editor or terminal font"))
          ((and (= before after) (>= (abs (- next 100)) (abs (- workbench-graph--ui-percent 100))))
           (message "At the size limit for this window. z 0 restores automatic size"))
          (t (setq workbench-graph--ui-percent next)))))

(defun workbench-graph-clear ()
  "Release any backing image, hit map and source preview."
  (workbench-graph-track-cards nil)
  (let ((inhibit-read-only t))
    (erase-buffer)
    (setq workbench-graph--display nil workbench-graph--size nil)
    (set-buffer-modified-p nil)))

(defun workbench-graph-code-size (window text expanded level)
  "Size of a saved code slice in rows and monospace columns."
  (if-let* ((fit (and (not text)
                      (workbench-graph-fit (workbench-graph--geometry window) (memq level '(local flow))))))
      (cond ((memq level '(local flow))
             (let ((w (floor (car fit) (nth 2 fit))) (h (floor (cadr fit) (nth 2 fit))))
               (cons (if expanded (1+ (floor (- h 274) 25)) 6)
                     (floor (- w (cond (expanded 150) ((eq level 'local) 620) (t 455))) 10))))
            (expanded '(24 . 100)) ((eq level 'file) '(6 . 56)) (t '(8 . 100)))
    (cons (if expanded (max 1 (min 200 (- (window-body-height window) 6))) 12)
          (max 8 (- (window-body-width window) 11)))))

(defun workbench-graph-display (window text notice page)
  "Render PAGE in WINDOW. Respect forced TEXT and use NOTICE while loading."
  (let* ((inhibit-read-only t)
         (geometry (workbench-graph--geometry window))
         (map (memq (plist-get page :level) '(repo folder)))
         (flow (eq (plist-get page :level) 'flow))
         (local (workbench-graph-file-map-p page))
         (fit (and page (not text) (workbench-graph-fit geometry (or map flow local))))
         (graph (plist-get page :graph)))
    (setq workbench-graph--size geometry)
    (unless graph (workbench-graph-reset-views))
    (when flow (setq page (workbench-flow-visible page)))
    (when graph
      (when fit
        (let ((auto (let ((workbench-graph--ui-percent 100))
                      (nth 2 (workbench-graph-fit geometry (or map flow local))))))
          (setq page (append (list :ui-percent (round (* 100 (/ (nth 2 fit) auto)))) page))))
      (when (and (eq (workbench-graph-filter graph) 'observed)
                 (not (alist-get 'observed (workbench-graph-totals graph))))
        (push "No calls recorded yet. Press o to observe." page)
        (push :observe-hint page))
      (push (format "%d saved files   ·   %d skipped   ·   %d ambiguous links"
                    (length (workbench-graph-files graph))
                    (workbench-graph-skipped graph) (workbench-graph-ambiguous graph)) page)
      (push :summary page))
    (erase-buffer)
    (setq-local truncate-lines (not notice) truncate-partial-width-windows nil)
    (setq workbench-graph--display
          (when fit
            (condition-case nil
                (funcall (cond (map #'workbench-graph-paint-map)
                               (local #'workbench-graph-paint-definitions)
                               (flow #'workbench-graph-paint-flow)
                               (t #'workbench-graph-paint))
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
     ((and local (not (plist-get page :reading)))
      (setq workbench-graph--display (workbench-graph-text-definitions page window)))
     (t (workbench-graph-text-details page window)))
    (workbench-graph-track-cards
     (and (not map) (not (plist-get page :reading)) (plist-get workbench-graph--display :image)))
    (goto-char (point-min))
    (set-window-start window (point-min))
    (set-window-hscroll window 0)
    (set-buffer-modified-p nil)))

(provide 'workbench-chiasmus-view)
;;; chiasmus-view.el ends here
