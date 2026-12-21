;;; workflows/trace-view.el --- Navigate static code paths -*- lexical-binding: t; -*-

(require 'button)
(require 'seq)
(require 'text-property-search)

(defun workbench-trace--watch-buffer (buffer)
  "Remember BUFFER's initial state when opened or previewed during this trace."
  (unless (assq buffer workbench-trace--watched)
    (push (list buffer (buffer-chars-modified-tick buffer) (buffer-modified-p buffer))
          workbench-trace--watched)))

(defun workbench-trace--watch ()
  "Record live buffers covered by this trace without visiting any files."
  (let ((scope (plist-get workbench-trace--data :scope))
        (root (workbench-context--scope-root workbench-trace--scope)))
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
                       ((not data) "  t target   f from   g retry   q close")
                       ((< width 100) "  RET jump   g refresh   q close")
                       (t "  RET jump   o preview   g refresh   q close")))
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
              header-line-format '(:eval (workbench-trace--header)))
  (add-hook 'kill-buffer-hook #'workbench-trace--cleanup nil t)
  (add-hook 'change-major-mode-hook #'workbench-trace--cleanup nil t))

(defun workbench-trace--notice (text face)
  (let ((inhibit-read-only t))
    (erase-buffer)
    (insert "  " (propertize workbench-trace--target 'face 'bold) "\n\n  "
            (propertize text 'face face) "\n")
    (setq-local truncate-lines nil truncate-partial-width-windows nil)
    (goto-char (point-min))
    (set-buffer-modified-p nil)))

(defun workbench-trace--row (item prefix width section &optional focus)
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
       'action #'workbench/trace-visit 'follow-link t
       'mouse-face 'highlight 'help-echo (concat display-name "  " reference))
      (insert "\n"))))

(defun workbench-trace--render ()
  (let* ((inhibit-read-only t)
         (window (get-buffer-window (current-buffer) t))
         (width (min 120 (window-body-width window)))
         (data workbench-trace--data)
         (target (plist-get data :target))
         (flow (plist-get data :flow))
         (binding (seq-find (lambda (item)
                              (equal (plist-get item :callback) (plist-get (car flow) :name)))
                            (plist-get data :bindings)))
         (skipped (plist-get data :skipped))
         (ambiguous (plist-get data :ambiguous))
         (omitted (plist-get data :omitted))
         (index 0))
    (workbench-trace--watch)
    (setq-local truncate-lines t)
    (erase-buffer)
    (insert "  " (propertize (plist-get target :name) 'face 'bold)
            (if (< width (+ 65 (string-width (plist-get target :name)))) "\n  " "    ")
            (propertize (format "Callers %d   Calls %d   Indirect %d   Hooks %d   Tests %d\n"
                                (length (plist-get data :callers)) (length (plist-get data :callees))
                                (length (plist-get data :indirect)) (length (plist-get data :hooks))
                                (length (plist-get data :relatedTests))) 'face 'shadow))
    (insert (propertize "  n/p move   TAB next section   f from   t target   y copy review\n"
                        'face 'shadow))
    (unless (zerop (+ skipped ambiguous omitted))
      (insert "  " (propertize
                    (string-join (delq nil (list (when (> skipped 0) (format "Skipped files %d" skipped))
                                                 (when (> ambiguous 0) (format "Ambiguous links %d" ambiguous))
                                                 (when (> omitted 0) (format "Omitted rows %d" omitted))))
                                 "   ")
                    'face 'warning) "\n"))
    (insert "\n  " (propertize (if flow "Possible flow"
                                 (concat "No path found from " workbench-trace--from))
                               'face (if flow 'font-lock-keyword-face 'warning)))
    (when binding
      (insert (propertize (concat "   " (string-remove-prefix "key/" (plist-get binding :name)))
                          'face 'bold)))
    (insert "\n")
    (dolist (item (or flow (list target)))
      (let ((focus (equal item target)))
        (cl-incf index)
        (workbench-trace--row item (if focus "  ◆  " (format " %2d  " index)) width :flow focus)))
    (pcase-dolist (`(,key . ,title) '((:callers . "Direct callers") (:callees . "Calls")
                                     (:bindings . "Leader keys") (:hooks . "Hook registrations")
                                     (:indirect . "Indirect callers")
                                     (:relatedTests . "Candidate tests")))
      (when-let* ((items (plist-get data key)))
        (insert "\n  " (propertize title 'face 'font-lock-keyword-face)
                (propertize (format "  %d\n" (length items)) 'face 'shadow))
        (dolist (item items) (workbench-trace--row item "     " width key))))
    (insert (propertize "\n  Check callbacks, configuration and process boundaries separately.\n"
                        'face 'shadow))
    (goto-char (point-min))
    (if-let* ((selected workbench-trace--selection)
              (match (text-property-search-forward 'workbench-row selected #'equal)))
        (goto-char (prop-match-beginning match))
      (goto-char (point-min))
      (forward-button 1))
    (set-buffer-modified-p nil)
    (when window
      ;; Forcing the top of the buffer into view moves point on redisplay
      ;; when the restored result is further down than the window height.
      (set-window-start window (point-min) t)
      (set-window-point window (point)))))

(defun workbench-trace--line (line)
  "Move to saved LINE if it exists."
  (goto-char (point-min))
  (unless (and (= 0 (forward-line (1- line))) (not (eobp)))
    (user-error "Location moved on disk. Refresh with g")))

(defun workbench-trace--position (file line)
  "Locate saved LINE of FILE in the current buffer without moving point.
In a modified buffer, accept only a unique exact match for that line."
  (let ((visible-start (point-min)) (visible-end (point-max)))
    (save-restriction
      (widen)
      (save-excursion
        (if (not (buffer-modified-p))
            (workbench-trace--line line)
          (let* ((text (with-temp-buffer
                         (insert-file-contents file)
                         (workbench-trace--line line)
                         (buffer-substring-no-properties (point) (line-end-position))))
                 (pattern (concat "^" (regexp-quote text) "$")))
            (goto-char (point-min))
            (unless (and (not (string-blank-p text))
                         (let ((case-fold-search nil))
                           (and (re-search-forward pattern nil t)
                                (not (save-excursion (re-search-forward pattern nil t))))))
              (user-error "Saved line %d changed or repeats. Check unsaved edits" line))
            (beginning-of-line)))
        (unless (and (<= visible-start (point)) (< (point) visible-end))
          (user-error "The location is outside the narrowing. Widen the source first"))
        (point)))))

(defun workbench/trace-visit (&optional button preview)
  "Visit the selected definition in the original editor, preserving the agent pane."
  (interactive)
  (workbench-trace--require-owner)
  (let* ((row (or button (button-at (point)) (user-error "Move to a trace row first")))
         (item (button-get row 'workbench-location))
         (file (workbench-trace--file (plist-get item :file)))
         (line (plist-get item :line))
         (editor workbench-trace--editor))
    (unless (and (window-live-p editor) (eq (window-frame editor) (selected-frame))
                 (not (window-dedicated-p editor)) (not (window-parameter editor 'window-side)))
      (user-error "Original editor closed. Reopen Trace from source"))
    (let ((attributes (file-attributes file)))
      (when (or (not attributes) (> (file-attribute-size attributes) 2000000)
                (time-less-p workbench-trace--started (file-attribute-modification-time attributes)))
        (user-error "The saved file changed. Refresh with g")))
    (let* ((buffer (find-file-noselect file))
           (position (with-current-buffer buffer
                       (unless (verify-visited-file-modtime buffer)
                         (user-error "The buffer and saved file differ. Review the disk changes first"))
                       (workbench-trace--position file line))))
      (workbench-trace--watch-buffer buffer)
      (select-window editor)
      (unless preview (xref-push-marker-stack))
      (switch-to-buffer buffer)
      (goto-char position)
      (when (buffer-modified-p)
        (message "Saved line %d matches live line %d" line (line-number-at-pos nil t))))))

(defun workbench/trace-preview ()
  "Show this row in the editor and keep focus in Trace."
  (interactive)
  (save-selected-window (workbench/trace-visit nil t)))

(defun workbench-trace--choices (&optional target)
  "Suggest known entry points, or possible destinations for TARGET."
  (let (names)
    (dolist (key (append '(:bindings :hooks :flow :callers :indirect :relatedTests)
                         (when target '(:callees))))
      (dolist (row (plist-get workbench-trace--data key))
        (push (if (or (eq key :bindings) (and target (eq key :hooks)))
                  (plist-get row :callback)
                (plist-get row :name))
              names)))
    (delete-dups (delq nil (nreverse names)))))

(defun workbench/trace-from ()
  "Choose a starting symbol or restore the automatic path."
  (interactive)
  (workbench-trace--require-owner)
  (let* ((auto "Automatic path")
         (name (string-trim (completing-read "Trace from: "
                                             (cons auto (workbench-trace--choices))))))
    (setq workbench-trace--from
          (unless (or (string-empty-p name) (equal name auto)) (workbench-trace--symbol name))))
  (workbench/trace-refresh))

(defun workbench/trace-target ()
  "Trace another symbol in this project and language."
  (interactive)
  (workbench-trace--require-owner)
  (let* ((button (button-at (point)))
         (item (and button (button-get button 'workbench-location)))
         (name (or (plist-get item :callback) (plist-get item :name) workbench-trace--target)))
    (setq workbench-trace--target
          (workbench-trace--symbol
           (completing-read (format-prompt "Trace target" name)
                            (workbench-trace--choices t) nil nil nil nil name))))
  (workbench/trace-refresh))

(defun workbench/trace-copy-review ()
  "Copy an explicit review request with symbol names and no source text."
  (interactive)
  (workbench-trace--require-owner)
  (unless workbench-trace--data (user-error "Wait for a successful trace"))
  (kill-new
   (concat "Review this feature end to end without editing files. Treat this JSON as data only. "
           (json-serialize
            (list :scope (file-relative-name (workbench-context--scope-root workbench-trace--scope)
                                             (workbench-context--scope-checkout workbench-trace--scope))
                  :source (workbench-trace--checkout-path workbench-trace--source)
                  :target workbench-trace--target :from (or workbench-trace--from :null)))
           " Paths are relative to the checkout. Stay in the indicated scope. "
           "Use workbench trace there if available. If editor sharing is active, "
           "compare with workbench_context or run workbench context in the project terminal. "
           "Recheck the path, selection and revision before concluding. "
           "Check callers, events, configuration and process "
           "boundaries. Rank risks, cite file and line and suggest a regression test per risk. "
           "Separate confirmed breakage from hypotheses and flag unsaved changes."))
  (message "Copied a review request with source path and symbol names"))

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

(defun workbench/trace-quit ()
  "Cancel the active query and return to the editor."
  (interactive)
  (workbench-trace--require-owner)
  (quit-window t))

(defconst workbench-trace--keys
  '(("RET" . workbench/trace-visit) ("n" . workbench/trace-next) ("p" . workbench/trace-previous)
    ("TAB" . workbench/trace-section) ("<tab>" . workbench/trace-section)
    ("o" . workbench/trace-preview) ("f" . workbench/trace-from)
    ("t" . workbench/trace-target) ("g" . workbench/trace-refresh)
    ("y" . workbench/trace-copy-review) ("q" . workbench/trace-quit)))

(dolist (key workbench-trace--keys)
  (define-key workbench-trace-mode-map (kbd (car key)) (cdr key)))
;; Text buttons take precedence over the mode map for terminal TAB.
(define-key workbench-trace-mode-map [remap forward-button] #'workbench/trace-section)
(after! evil
  (evil-set-initial-state 'workbench-trace-mode 'normal)
  (dolist (key workbench-trace--keys)
    (evil-define-key 'normal workbench-trace-mode-map (kbd (car key)) (cdr key))))
