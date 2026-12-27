;;; system/monitor.el --- Match frame text to the current display -*- lexical-binding: t; -*-

(require 'cl-lib)

(defcustom workbench-monitor-scaling t
  "Size each graphical frame for its monitor, keeping Doom's font choice."
  :group 'workbench :type 'boolean)

(defcustom workbench-monitor-scales nil
  "Local font multipliers by monitor name or (WIDTH HEIGHT), name first.
An entry replaces automatic sizing for that monitor.  For example,
((\"DP-1\" . 1.25) ((3840 2160) . 1.5)).  Use 1.0 to keep the native size."
  :group 'workbench
  :type '(alist :key-type (choice string (list integer integer)) :value-type number))

(defvar workbench-frame-font-change-functions nil
  "Functions called with FRAME when its font changes without a window resize.")

(defun workbench-monitor--density (geometry mm backing)
  "Estimate logical pixels per inch from GEOMETRY, MM and BACKING.
Monitors can rotate without swapping their reported physical dimensions.
Reject implausible sizes and inconsistent readings from virtual displays."
  (when-let* ((w (nth 2 geometry)) (h (nth 3 geometry))
              (mw (car mm)) (mh (cadr mm))
              ((cl-every (lambda (n) (and (numberp n) (> n 0))) (list w h mw mh)))
              ((<= 100 (min mw mh) (max mw mh) 2000)))
    (let ((x (/ (* 25.4 (max w h)) (max mw mh) backing))
          (y (/ (* 25.4 (min w h)) (min mw mh) backing)))
      (when (and (<= (abs (- x y)) (* .08 x)) (<= 50 x 350))
        (/ (+ x y) 2.0)))))

(defun workbench-monitor--scale (monitor system)
  "Return the target text scale for MONITOR on SYSTEM.
PGTK reports device geometry.  NS already uses logical screen points."
  (let* ((geometry (alist-get 'geometry monitor))
         (factor (alist-get 'scale-factor monitor))
         (backing (if (and (eq system 'pgtk) (numberp factor) (> factor 1)) factor 1))
         (dpi (workbench-monitor--density geometry (alist-get 'mm-size monitor) backing))
         (short (and (numberp (nth 2 geometry)) (numberp (nth 3 geometry))
                     (/ (min (nth 2 geometry) (nth 3 geometry)) backing))))
    (cond
     ;; A combined desktop is not a single high-density monitor.
     ((equal (alist-get 'source monitor) "fallback") 1.0)
     ;; Remote desktops sometimes synthesize millimetres at exactly 96 dpi.
     ;; Width alone would mistake a 5120 x 1440 ultrawide for a 5K panel.
     ((and short (>= short 2000) (or (not dpi) (< (abs (- dpi 96)) 0.2))) 1.5)
     ((or (not dpi) (< dpi 105)) 1.0)
     ((< dpi 118) 1.15)
     ((< dpi 134) 1.30)
     ((< dpi 156) 1.5)
     ((< dpi 180) 1.75)
     (t 2.0))))

(defun workbench-monitor--height (monitor system base pixels)
  "Size BASE decipoints for MONITOR without applying desktop scaling twice.
PIXELS is the native font's pixel size, before any Workbench adjustment."
  (let* ((override (or (cdr (assoc (alist-get 'name monitor) workbench-monitor-scales))
                       (cdr (assoc (nthcdr 2 (alist-get 'geometry monitor))
                                   workbench-monitor-scales))))
         (target (workbench-monitor--scale monitor system))
         ;; 720 decipoints per inch. A 110-decipoint font rendered at
         ;; 22 pixels already includes 150% text scaling at 96 dpi.
         (native (if (and pixels (memq system '(x pgtk w32)))
                     (max 1.0 (/ (* 720.0 pixels) (* 96 base))) 1.0))
         (scale (/ target native)))
    (cond ((not workbench-monitor-scaling) base)
          ((and (numberp override) (<= 0.5 override 3)) (round (* base override)))
          ((<= scale 1.04) base)
          ;; Round once to a renderable pixel size before converting back.
          (pixels (round (* base (round (* scale pixels))) pixels))
          (t (round (* base scale))))))

(defun workbench-monitor--font-pixels (frame)
  "Read the resolved pixel size even when FRAME's face is still a font spec."
  (let* ((font (face-attribute 'default :font frame))
         (size (or (and (fontp font 'font-object) (font-get font :size))
                   (and (fboundp 'font-info)
                        (ignore-errors (aref (font-info (frame-parameter frame 'font) frame) 2))))))
    (and (integerp size) (> size 0) size)))

(defun workbench/show-display-scale ()
  "Show the monitor identity and actual text size for this frame."
  (interactive)
  (if (not (display-graphic-p))
      (message "Terminal · font size is controlled by your terminal")
    (let* ((monitor (frame-monitor-attributes))
           (geometry (alist-get 'geometry monitor))
           (message-log-max nil))
      (message "%s · %s · %d px per row · %s"
               (or (alist-get 'name monitor) "Unnamed display")
               (if geometry (format "%s×%s" (nth 2 geometry) (nth 3 geometry))
                 "Unknown resolution")
               (frame-char-height)
               (if (frame-parameter nil 'workbench-monitor-font)
                   "Workbench adjusted" "Native size")))))

(defun workbench-monitor--apply (frame monitor)
  "Apply MONITOR to FRAME using its original face as an absolute baseline."
  ;; Match the resolved font, not the requested height. Redisplay can
  ;; normalise 166 decipoints to 165 for exactly the same 22-pixel font.
  (let* ((saved (frame-parameter frame 'workbench-monitor-font))
         (owned (and saved (equal (plist-get saved :font) (frame-parameter frame 'font))))
         (base (if owned (plist-get saved :base) (face-attribute 'default :height frame)))
         (pixels (if owned (plist-get saved :pixels) (workbench-monitor--font-pixels frame)))
         (target (workbench-monitor--height monitor (window-system frame) base pixels)))
    (when (and saved (not owned)) (set-frame-parameter frame 'workbench-monitor-font nil))
    (unless (= target (if owned (plist-get saved :target) base))
      ;; Leave the frame's outer size, fullscreen state and buffer zoom alone.
      (let ((frame-inhibit-implied-resize t))
        (set-face-attribute 'default frame :height target))
      (set-frame-parameter frame 'workbench-monitor-font
                           (unless (= target base)
                             (list :font (frame-parameter frame 'font) :base base
                                   :pixels pixels :target target)))
      (run-hook-with-args 'workbench-frame-font-change-functions frame))))

(defun workbench-monitor--frame-p (frame)
  "Only manage graphical editor frames, never TTYs or popups."
  (and (frame-live-p frame) (display-graphic-p frame)
       (not (frame-parent frame))
       (not (frame-parameter frame 'tooltip))
       (not (eq (frame-parameter frame 'minibuffer) 'only))))

(defvar workbench-monitor--timer nil
  "One pending check for this daemon.  It retains no frames.")

(defun workbench-monitor--cancel ()
  (when (timerp workbench-monitor--timer)
    (cancel-timer workbench-monitor--timer)
    (setq workbench-monitor--timer nil)))

(defun workbench-monitor--refresh ()
  "Reconcile the live frames once per display connection.
PGTK can change monitors without a move, resize or focus event.  Only
keep checking while such a connection has multiple physical monitors."
  (workbench-monitor--cancel)
  (let* ((frames (cl-remove-if-not #'workbench-monitor--frame-p (frame-list)))
         (terminals (delete-dups (mapcar #'frame-terminal frames)))
         watch)
    (dolist (terminal terminals)
      (let ((monitors (ignore-errors (display-monitor-attributes-list terminal))))
        (when (and workbench-monitor-scaling (cdr monitors)
                   (eq (framep-on-display terminal) 'pgtk))
          (setq watch t))
        (dolist (monitor monitors)
          (dolist (frame (alist-get 'frames monitor))
            (when (memq frame frames)
              ;; A disappearing display or unavailable bitmap size should
              ;; never interrupt startup or prevent another client updating.
              (condition-case-unless-debug nil
                  (workbench-monitor--apply frame monitor)
                (error
                 (when (and (frame-live-p frame)
                            (not (frame-parameter frame 'workbench-monitor-warned)))
                   (set-frame-parameter frame 'workbench-monitor-warned t)
                   (display-warning 'workbench "Could not adjust this frame's display scale.")))))))))
    (when (and watch (not workbench-monitor--timer))
      (setq workbench-monitor--timer (run-at-time 0.75 nil #'workbench-monitor--refresh)))))

(defun workbench-monitor--schedule (&rest _)
  "Coalesce movement, hotplug and theme changes outside redisplay."
  (workbench-monitor--cancel)
  (when (cl-some #'workbench-monitor--frame-p (frame-list))
    (setq workbench-monitor--timer (run-at-time 0.15 nil #'workbench-monitor--refresh))))

(defun workbench-monitor--resized (frame)
  "Recheck FRAME if resizing changed which monitor holds most of it."
  (when (and (workbench-monitor--frame-p frame) (frame-size-changed-p frame))
    (workbench-monitor--schedule)))

;; Doom has installed its fonts by this point. Size Home before its first paint.
(add-hook 'server-after-make-frame-hook #'workbench-monitor--refresh 20)
(add-hook 'window-setup-hook #'workbench-monitor--refresh 20)
(add-hook 'window-size-change-functions #'workbench-monitor--resized)
(dolist (hook '(after-make-frame-functions after-delete-frame-functions
                move-frame-functions display-monitors-changed-functions
                after-setting-font-hook enable-theme-functions disable-theme-functions))
  (add-hook hook #'workbench-monitor--schedule))

(provide 'workbench-monitor)
;;; monitor.el ends here
