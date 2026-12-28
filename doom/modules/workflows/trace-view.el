;;; workflows/trace-view.el --- Navigate static code paths -*- lexical-binding: t; -*-

(require 'button)
(require 'seq)
(require 'text-property-search)

(require 'subr-x)
(require 'cl-lib)

;; Only the results view retains the displayed snapshot, its live buffer
;; flags and the row to restore. The controller owns the query and process.
(defvar-local workbench-trace--data nil)
(defvar-local workbench-trace--watched nil)
(defvar-local workbench-trace--selection nil)

(defun workbench-trace--watch-buffer (buffer)
  "Remember BUFFER's initial state when opened or previewed during this trace."
  (unless (assq buffer workbench-trace--watched)
    (push (list buffer (buffer-chars-modified-tick buffer) (buffer-modified-p buffer))
          workbench-trace--watched)))

(defun workbench-trace--watch (root)
  "Record live buffers covered by this trace without visiting any files."
  (let ((scope (plist-get workbench-trace--data :scope)))
    (setq workbench-trace--watched nil)
    (dolist (buffer (buffer-list))
      (when-let* ((path (buffer-local-value 'buffer-file-name buffer))
                  ((string-prefix-p root path))
                  ((member (substring path (length root)) scope)))
        (workbench-trace--watch-buffer buffer)))))

(defun workbench-trace--header ()
  "Use live buffer flags only. Redisplay must not read files or run processes."
  (let ((data workbench-trace--data) dirty stale)
    (pcase-dolist (`(,buffer ,tick ,modified) workbench-trace--watched)
      (when (buffer-live-p buffer)
        (cond ((buffer-modified-p buffer) (setq dirty t))
              ((or modified (/= (buffer-chars-modified-tick buffer) tick)) (setq stale t)))))
    (let* ((width (window-body-width))
           (hint (cond ((< width 60) "  q close")
                       ((not data) "  t target   f from   r retry   q close")
                       ((< width 100) "  RET jump   r refresh   q close")
                       (t "  RET jump   i preview   r refresh   q close")))
           (warning (cond (dirty "unsaved edits excluded") (stale "changed since trace")))
           (count (length (plist-get data :scope))))
      (concat (propertize " Trace " 'face 'bold)
              (when (and data (or (not warning) (>= width 86)))
                (format " ·  %d saved file%s" count (if (= count 1) "" "s")))
              (when warning (propertize (concat " ·  " warning) 'face 'warning))
              "  ·" hint))))

(define-derived-mode workbench-trace-mode special-mode "Trace"
  "Explore one project without changing editor sharing or starting an agent."
  (buffer-disable-undo)
  (setq-local truncate-lines t
              header-line-format '(:eval (workbench-trace--header))))

(defun workbench-trace--notice (target text face &optional keep-selection)
  "Clear all results for TARGET. On retry keep the row across loading notices."
  (setq workbench-trace--selection
        (and keep-selection (or (get-text-property (point) 'workbench-row)
                                workbench-trace--selection))
        workbench-trace--data nil workbench-trace--watched nil)
  (let ((inhibit-read-only t))
    (erase-buffer)
    (insert "  " (propertize target 'face 'bold) "\n\n  "
            (propertize text 'face face) "\n")
    (setq-local truncate-lines nil truncate-partial-width-windows nil)
    (goto-char (point-min))
    (set-buffer-modified-p nil)))

(defun workbench-trace--row (item prefix width section activate &optional focus)
  (let* ((name (plist-get item :name))
         (file (plist-get item :file))
         (line (plist-get item :line)))
    (unless (and (stringp name) (not (string-match-p "[[:cntrl:]]" name))
                 (stringp file) (member file (plist-get workbench-trace--data :scope))
                 (not (string-match-p "[[:cntrl:]]" file)) (natnump line) (> line 0))
      (user-error "Invalid source location from Trace"))
    (let* ((callback (plist-get item :callback))
           (display-name (if callback
                             (concat (string-remove-prefix "key/" (string-remove-prefix "hook/" name))
                                     " → " callback)
                           (string-remove-prefix "test/" name)))
           (reference (format "%s:%d" file line))
           (room (max 20 (- width (string-width prefix) 3)))
           (column (if (and (< width 96) (string-prefix-p "test/" name))
                       (max (floor (* room 0.56))
                            (- room (string-width (file-name-nondirectory reference)) 1))
                     (min 52 (floor (* room 0.56)))))
           (title (truncate-string-to-width display-name (- column 2) nil nil "…"))
           (space (- room column))
           (end (string-width reference))
           (label (if (> end space)
                      (concat "…" (truncate-string-to-width reference end (1+ (- end space))))
                    reference)))
      (insert-text-button
       (concat (propertize prefix 'face (if focus 'success 'shadow))
               (propertize title 'face (if focus '(bold success) 'default))
               (propertize (make-string (- column (string-width title)) ?\s) 'face 'default)
               (propertize label 'face 'shadow))
       'workbench-location item 'workbench-row (list section name file callback)
       'action activate 'follow-link t
       'mouse-face 'highlight 'help-echo (concat display-name "  " reference))
      (insert "\n"))))

(defun workbench-trace--render (data root from activate)
  "Display DATA under ROOT from entry FROM. Bind each row to ACTIVATE."
  (setq workbench-trace--data data)
  (workbench-trace--watch root)
  (let* ((inhibit-read-only t)
         (window (get-buffer-window (current-buffer) t))
         (width (min 120 (window-body-width window)))
         (target (plist-get data :target))
         (flow (plist-get data :flow))
         (binding (seq-find (lambda (item)
                              (equal (plist-get item :callback) (plist-get (car flow) :name)))
                            (plist-get data :bindings)))
         (skipped (plist-get data :skipped))
         (ambiguous (plist-get data :ambiguous))
         (omitted (plist-get data :omitted))
         (index 0))
    (setq-local truncate-lines t)
    (erase-buffer)
    (insert "  " (propertize (plist-get target :name) 'face 'bold)
            (if (< width (+ 65 (string-width (plist-get target :name)))) "\n  " "    ")
            (propertize (format "Callers %d   Calls %d   Indirect %d   Hooks %d   Tests %d\n"
                                (length (plist-get data :callers)) (length (plist-get data :callees))
                                (length (plist-get data :indirect)) (length (plist-get data :hooks))
                                (length (plist-get data :relatedTests))) 'face 'shadow))
    (insert (propertize "  j/k move   TAB next section   f from   t target   y copy review\n"
                        'face 'shadow))
    (unless (zerop (+ skipped ambiguous omitted))
      (insert "  " (propertize
                    (string-join (delq nil (list (when (> skipped 0) (format "Skipped files %d" skipped))
                                                 (when (> ambiguous 0) (format "Ambiguous links %d" ambiguous))
                                                 (when (> omitted 0) (format "Omitted rows %d" omitted))))
                                 "   ")
                    'face 'warning) "\n"))
    (insert "\n  " (propertize (if flow "Possible flow"
                                 (concat "No path found from " from))
                               'face (if flow 'font-lock-keyword-face 'warning)))
    (when binding
      (insert (propertize (concat "   " (string-remove-prefix "key/" (plist-get binding :name)))
                          'face 'bold)))
    (insert "\n")
    (dolist (item (or flow (list target)))
      (let ((focus (equal item target)))
        (cl-incf index)
        (workbench-trace--row item (if focus "  ◆  " (format " %2d  " index)) width :flow activate focus)))
    (pcase-dolist (`(,key . ,title) '((:callers . "Direct callers") (:callees . "Calls")
                                     (:bindings . "Leader keys") (:hooks . "Hook registrations")
                                     (:indirect . "Indirect callers")
                                     (:relatedTests . "Candidate tests")))
      (when-let* ((items (plist-get data key)))
        (insert "\n  " (propertize title 'face 'font-lock-keyword-face)
                (propertize (format "  %d\n" (length items)) 'face 'shadow))
        (dolist (item items) (workbench-trace--row item "     " width key activate))))
    (insert (propertize "\n  Check callbacks, configuration and process boundaries separately.\n"
                        'face 'shadow))
    (goto-char (point-min))
    (if-let* ((selected workbench-trace--selection)
              (match (text-property-search-forward 'workbench-row selected #'equal)))
        (goto-char (prop-match-beginning match))
      (goto-char (point-min))
      (forward-button 1))
    (setq workbench-trace--selection nil)
    (set-buffer-modified-p nil)
    (when window
      ;; Forcing the top of the buffer into view moves point on redisplay
      ;; when the restored result is further down than the window height.
      (set-window-start window (point-min) t)
      (set-window-point window (point)))))

(defun workbench/trace-next (&optional count)
  "Move forward COUNT evidence rows."
  (interactive "p")
  (forward-button (or count 1) t))

(defun workbench/trace-previous (&optional count)
  "Move back COUNT evidence rows."
  (interactive "p")
  (backward-button (or count 1) t))

(defun workbench/trace-section ()
  "Move to the next section of trace results."
  (interactive)
  (unless (re-search-forward "^$" nil t) (goto-char (point-min)))
  (forward-button 1 t))

(provide 'workbench-trace-view)
;;; trace-view.el ends here
