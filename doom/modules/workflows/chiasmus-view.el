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
(autoload 'workbench-map-preview-size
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
MAP has a smaller minimum layout than a detail page with a navigation rail.
Keep the pixel budget and hit coordinates independent of the UI size."
  (pcase-let ((`(,width ,height ,density ,font . ,_) geometry))
    (let* ((limit (min 1.0 (sqrt (/ 8600000.0 (max 1 (* width height))))))
           (w (floor (* limit (- width 4)))) (h (floor (* limit (- height 4))))
           (cap (min 2.5 (/ w (if map 1310.0 1534.0)) (/ h (if map 790.0 892.0))))
           (auto (min cap (max .94 (* .046 font))))
           (scale (min cap (max .68 (* auto (/ workbench-graph--ui-percent 100.0))))))
      (when (and density (>= cap (max .70 (* .031 font))))
        (list w h scale (if (> (* w h density density) 8600000) 1 density))))))

(defun workbench-graph--shown-percent (geometry map fit)
  "Return the actual interface percentage after fitting to this window."
  (let* ((workbench-graph--ui-percent 100)
         (auto (nth 2 (workbench-graph-fit geometry map))))
    (round (* 100 (/ (nth 2 fit) auto)))))

(defun workbench-graph-resize-ui (window map step)
  "Change UI size by STEP in WINDOW, or restore automatic sizing at zero.
Do not accumulate invisible steps beyond the fit limit."
  (if (zerop step) (setq workbench-graph--ui-percent 100)
    (let* ((geometry (workbench-graph--geometry window))
           (fit (or (workbench-graph-fit geometry map)
                    (user-error "Text uses the editor or terminal font")))
           ;; A size requested on a larger monitor may be well above the current cap.
           (shown (workbench-graph--shown-percent geometry map fit))
           (next (max 70 (min 150 (+ (* 10 (round shown 10)) step))))
           (after (let ((workbench-graph--ui-percent next))
                    (nth 2 (workbench-graph-fit geometry map)))))
      (if (= (nth 2 fit) after)
          (message "At the size limit for this window. z 0 restores automatic size")
        (setq workbench-graph--ui-percent next)))))

(defun workbench-graph-clear ()
  "Release any backing image, hit map and source preview."
  (workbench-graph-track-cards nil)
  (workbench-canvas-release)
  (let ((inhibit-read-only t))
    (erase-buffer)
    (setq workbench-graph--display nil workbench-graph--size nil)
    (set-buffer-modified-p nil)))

(defun workbench-graph-code-size (window text expanded level)
  "Size of a saved code slice in rows and monospace columns."
  (if-let* ((fit (and (not text)
                      (workbench-graph-fit (workbench-graph--geometry window) (memq level '(local flow))))))
      (workbench-map-preview-size fit level expanded)
    (cons (if expanded (max 1 (min 200 (- (window-body-height window) 6))) 12)
          (max 8 (- (window-body-width window) 11)))))

(defun workbench-graph-display (window text notice page)
  "Render PAGE in WINDOW. Respect forced TEXT and use NOTICE while loading."
  (let* ((inhibit-read-only t)
         (geometry (workbench-graph--geometry window))
         (map (memq (plist-get page :level) '(repo folder)))
         (flow (eq (plist-get page :level) 'flow))
         (local (workbench-graph-file-map-p page))
         (fit (and page (not text) (not notice) (workbench-graph-fit geometry (or map flow local))))
         (graph (plist-get page :graph)))
    (setq workbench-graph--size geometry)
    (unless graph (workbench-graph-reset-views))
    (when flow (setq page (workbench-flow-visible page)))
    (when graph
      (when fit
        (setq page (append (list :ui-percent (workbench-graph--shown-percent geometry (or map flow local) fit))
                           page)))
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
    (unless workbench-graph--display (workbench-canvas-release))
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
