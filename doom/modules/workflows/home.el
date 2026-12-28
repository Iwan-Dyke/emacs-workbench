;;; workflows/home.el --- Frame-local destination picker -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'button)
(require 'seq)
(require 'subr-x)
(unless (featurep 'workbench-dashboard-canvas) (load! "dashboard-canvas"))
(load! "home-canvas")
(declare-function workbench-home-canvas-insert "home-canvas")
(declare-function workbench-home-canvas-move "home-canvas")
(declare-function workbench-workspace-catalogue "session")
(declare-function workbench-workspace-activate "session")
(declare-function workbench-workspace-for-name "../system/workspace-registry")
(declare-function workbench-workspace-available-p "../system/workspace-registry")
(declare-function workbench-view-choose-private "../tools/display")
(declare-function workbench-view-numbered-actions "../tools/display")
(declare-function +workspace-list-names "ext:workspaces")
(defvar workbench--workspace-destinations)
(declare-function workbench/close-workspace "session")
(defvar workbench-workspace-home-function)
(declare-function workbench-workspace-enter "../tools/workspace-navigation")
(declare-function workbench-workspace-return "../tools/workspace-navigation")
(declare-function workbench/open-project-workspace "coding")
(declare-function workbench/find-action "../system/action-search")
(declare-function workbench-workspace-shortcut "../system/action-search")
(defvar workbench-action-local-entries)
(declare-function workbench-canvas-watch "../tools/canvas-ui")
(declare-function workbench-view-empty-range "../tools/display")
(declare-function workbench-panel--changed "dashboard-canvas")
(declare-function workbench-panel-columns "dashboard-canvas")
(declare-function evil-local-set-key "ext:evil-core")
(defvar +workspaces-main)
(defvar workbench--startup-workspaces-opened)
(defvar workbench/profile)
(defvar workbench--recent-projects)
(defvar workbench-resume-projects)
(defvar workbench-panel-keys)
(defvar workbench-panel--image)
(defvar workbench-panel--hits)
(defvar workbench-home--entering nil)
(defvar-local workbench-home--tiles nil)
(defvar-local workbench-home--projects nil)
(defvar-local workbench-home--selected nil)
(defvar-local workbench-home--columns 1)
(defvar-local workbench-home--layout nil)
(defvar-local workbench-home--dimensions nil)
(defvar-local workbench-home--summary nil)
(defvar-local workbench-home--shortcuts nil)
(defvar-local workbench-home--owner nil)

(defcustom workbench-home-pinned-projects nil
  "Extra local checkout paths for this profile's Home, in preferred order.
Personal Home also includes the existing Resume pins."
  :group 'workbench :type '(repeat directory) :risky t)

(defun workbench-home--project-list ()
  "Read in-memory pins and recent roots.  Check directories only on selection."
  (let* ((personal (equal (default-value 'workbench/profile) "personal"))
         (pins (append (default-value 'workbench-home-pinned-projects)
                       (and personal (boundp 'workbench-resume-projects)
                            (default-value 'workbench-resume-projects))))
         (recent (and (boundp 'workbench--recent-projects) (default-value 'workbench--recent-projects)))
         seen result)
    (dolist (path (append pins recent))
      (when (and (< (length result) 3) (stringp path)
                 ;; Reject special names before even autoloading TRAMP.
                 (not (find-file-name-handler path 'file-remote-p))
                 (file-name-absolute-p path) (not (string-match-p "[[:cntrl:]]" path)))
        (let ((root (file-name-as-directory (expand-file-name (substring-no-properties path)))))
          (unless (member root seen)
            (push root seen)
            (push (list :id root :label nil
                        :key (number-to-string (length seen))
                        :status (if (member path pins) "Pinned" "Recent"))
                  result)))))
    ;; Show the shortest distinguishing suffix, entirely from the saved paths.
    (dolist (item result)
      (let* ((root (plist-get item :id))
             (parts (split-string root "/" t))
             (label (or (car (last parts)) "/")))
        (while (and (cdr parts)
                    (cl-some (lambda (other)
                               (and (not (equal root other))
                                    (string-suffix-p (concat "/" label "/") other)))
                             seen))
          (setq parts (butlast parts)
                label (concat (car (last parts)) "/" label)))
        (setf (plist-get item :label) label)))
    (nreverse result)))

(defun workbench-home--items ()
  (append workbench-home--tiles workbench-home--projects))

(defun workbench-home--index ()
  (or (cl-position workbench-home--selected (workbench-home--items)
                   :key (lambda (item) (plist-get item :id)) :test #'equal) 0))

(defun workbench-home--state-label (state)
  (pcase state
    ('active "In use") ('inactive "Resume") ('closed "Closed")
    ('failed "Retry") ('opening "Opening") (_ "Not opened")))

(defun workbench-home--size (&optional window)
  "Measure WINDOW even when another client has input focus."
  (list (workbench-panel-columns window) (window-body-height window t)
        (window-body-height window)))

(defun workbench-home--changed (window)
  (or (not (equal workbench-home--dimensions (workbench-home--size window)))
      (workbench-panel--changed window)))

(defun workbench-home--text-pair (margin width left right)
  "Keep LEFT and RIGHT in WIDTH columns, stacking them on narrow terminals."
  (let ((gap (- width (string-width left) (string-width right))))
    (insert margin (truncate-string-to-width left width nil nil "…")
            (if (>= gap 2) (make-string gap ?\s) (concat "\n" margin))
            (truncate-string-to-width right width nil nil "…") "\n")))

(define-button-type 'workbench-home-destination
  'face nil 'follow-link t 'mouse-face 'highlight)

(defun workbench-home--text-row (item margin width)
  "Draw ITEM as a text button using MARGIN and WIDTH. Return its selected position."
  (let* ((id (plist-get item :id))
         (state (plist-get item :state))
         (current (equal workbench-home--selected id))
         (key (plist-get item :key))
         (name (plist-get item :label))
         (purpose (plist-get item :description))
         (status (string-join (delq nil (list (plist-get item :status)
                                             (and state (workbench-home--state-label state))))
                              "  /  "))
         (lead (concat (if current " > " "   ")
                       (propertize (if key (format "[%s]  " key) "     ")
                                   'face 'font-lock-keyword-face)
                       (propertize name 'face 'bold)))
         (column (if (< width 92) 22 26))
         (room (- width 3 (string-width status)))
         (start (+ (point) (length margin))))
    (when (and purpose (>= room (+ column 16)) (<= (+ 2 (string-width lead)) column))
      (setq lead (concat lead (make-string (- column (string-width lead)) ?\s)
                         (truncate-string-to-width purpose (- room column) nil nil "…"))))
    (workbench-home--text-pair
     margin width lead
     (propertize status 'face (pcase state
                                ('failed 'warning) ((or 'active 'inactive) 'success)
                                (_ 'shadow))))
    (make-text-button start (1- (point)) :type 'workbench-home-destination
                      'workbench-home-id id 'help-echo (or purpose name)
                      'action (lambda (_) (workbench-home-visit id)))
    (when current
      (add-face-text-property start (1- (point)) 'workbench-selected-row)
      start)))

(defun workbench-home--text ()
  "Use native text, fixed columns and the same actions on a TTY or a desktop."
  (setq workbench-home--columns 1 workbench-panel--image nil workbench-panel--hits nil)
  (let* ((columns (workbench-panel-columns))
         (width (max 1 (min 104 (- columns 2))))
         (margin (make-string (max 0 (/ (- columns width) 2)) ?\s))
         (height (if (and (display-graphic-p) (bound-and-true-p text-scale-mode))
                     (floor (window-body-height nil t) (max 1 (window-font-height)))
                   (window-body-height)))
         (roomy (and (>= width 72) (>= height (+ 15 (* 2 (length (workbench-home--items)))))))
         (rule (concat margin (propertize (make-string width ?─) 'face 'shadow) "\n"))
         (title (concat (propertize ">_ " 'face 'font-lock-keyword-face)
                        (propertize "Workbench / Home" 'face 'bold)))
         (profile (capitalize (default-value 'workbench/profile)))
         selected)
    (workbench-home--text-pair margin width title
                               (propertize profile 'face 'font-lock-keyword-face))
    (insert rule)
    (workbench-home--text-pair margin width workbench-home--summary
                               (propertize "SPC ?  Find an action" 'face 'font-lock-keyword-face))
    (dolist (group (list (list "Workspaces" "Session" workbench-home--tiles)
                         (list "Pinned and recent" "Project" workbench-home--projects)))
      (when (nth 2 group)
        (insert "\n")
        (workbench-home--text-pair margin width
                                   (propertize (car group) 'face 'font-lock-keyword-face)
                                   (propertize (cadr group) 'face 'shadow))
        (insert rule)
        (dolist (item (nth 2 group))
          (when-let* ((at (workbench-home--text-row item margin width))) (setq selected at))
          (when roomy (insert "\n")))))
    (insert rule)
    (workbench-home--text-pair margin width
                               (if (>= width 53) "j/k Move   Enter Open   / Find   x Close   q Back"
                                 "j/k Move  RET Open")
                               (propertize "SPC w  Workspaces" 'face 'font-lock-keyword-face))
    (goto-char (or selected (point-min)))
    ;; Count actual rows, including any wrapped labels. Keep native terminal
    ;; spacing and avoid pushing the selected text button out of a short pane.
    (let ((pad (cond ((and roomy (display-graphic-p))
                      (/ (- height (line-number-at-pos (point-max))) 2))
                     (roomy 3) ((> height 25) 1) (t 0))))
      (when (> pad 0)
        (save-excursion
          (goto-char (point-min))
          (insert (make-string pad ?\n)))))))

(defun workbench-home--render ()
  "Draw cached choices, preserving the stable selection across layout changes."
  (let ((inhibit-read-only t))
    (setq workbench-home--dimensions (workbench-home--size))
    (erase-buffer)
    (setq workbench-home--layout
          (workbench-home-canvas-insert
           (list :tiles workbench-home--tiles :projects workbench-home--projects
                 :profile (default-value 'workbench/profile) :summary workbench-home--summary
                 :selection workbench-home--selected :index (workbench-home--index))
           #'workbench-home-visit #'workbench/find-action #'workbench-home--select))
    (if workbench-home--layout
        (progn
          (setq workbench-home--columns (plist-get workbench-home--layout :columns))
          (goto-char (point-min)))
      (workbench-home--text))
    (set-buffer-modified-p nil)))

(defun workbench-home--select (index)
  (let* ((items (workbench-home--items))
         (old (workbench-home--index))
         (next (min (1- (length items)) (max 0 index))))
    (when (and items (/= next old))
      (setq workbench-home--selected (plist-get (nth next items) :id))
      (unless (and workbench-home--layout
                   (not (workbench-home--changed (selected-window)))
                   (workbench-home-canvas-move workbench-home--layout workbench-home--tiles old next))
        (workbench-home--render)))))

(defun workbench-home--move (step)
  (workbench-home--select (+ (workbench-home--index) step)))

(defun workbench-home-next () (interactive) (workbench-home--move 1))
(defun workbench-home-previous () (interactive) (workbench-home--move -1))
(defun workbench-home-up () (interactive) (workbench-home--move (- workbench-home--columns)))
(defun workbench-home-down () (interactive) (workbench-home--move workbench-home--columns))
(defun workbench-home-first () (interactive) (workbench-home--select 0))
(defun workbench-home-last () (interactive) (workbench-home--select (1- (length (workbench-home--items)))))
(defun workbench-home-next-page ()
  (interactive) (workbench-home--move (or (plist-get workbench-home--layout :size) 5)))
(defun workbench-home-previous-page ()
  (interactive) (workbench-home--move (- (or (plist-get workbench-home--layout :size) 5))))
(defun workbench-home-back ()
  (interactive)
  (when (assoc +workspaces-main (frame-parameter nil 'workbench-workspace-returns))
    (workbench-workspace-return +workspaces-main)))

(defun workbench-home-visit (id)
  "Activate the same ID for keyboard, text button and Canvas targets."
  (unless (cl-find id (workbench-home--items) :key (lambda (item) (plist-get item :id)) :test #'equal)
    (user-error "Destination changed. Refresh Home"))
  (setq workbench-home--selected id)
  (if (stringp id)
      (if (and (not (file-remote-p id)) (file-directory-p id))
          (workbench/open-project-workspace id)
        (user-error "That local project is unavailable"))
    (workbench-workspace-activate id)))

(defun workbench-visit-workspace (id)
  "Resume registered ID anywhere, recording the selection when on Home."
  (if (derived-mode-p 'workbench-home-mode)
      (workbench-home-visit id)
    (workbench-workspace-activate id)))

(defun workbench-home--choice (label key description value)
  "Align LABEL, the optional Home KEY and DESCRIPTION in a picker row for VALUE."
  (cons (concat (format "%-17s  " label)
                (propertize (format "%-10s" (or (and key (fboundp 'workbench-workspace-shortcut)
                                                    (workbench-workspace-shortcut key))
                                               ""))
                            'face 'font-lock-keyword-face)
                (when (> (window-body-width) 55) (propertize description 'face 'shadow)))
        value))

(defun workbench/choose-workspace ()
  "Find a Home destination or a live tab by name, without running providers."
  (interactive)
  (let* ((destinations
          (cl-loop for (id . spec) in workbench--workspace-destinations
                   when (workbench-workspace-available-p id)
                   collect (workbench-home--choice
                            (plist-get spec :label) (plist-get spec :key)
                            (plist-get spec :description) id)))
         (tabs (cl-loop for name in (+workspace-list-names)
                        unless (or (equal name +workspaces-main)
                                   (workbench-workspace-for-name name t))
                        collect (workbench-home--choice name nil "Open tab" name)))
         (choice (workbench-view-choose-private
                  "Workspace: "
                  (cons (workbench-home--choice "Home" "h" "Workspaces and projects" :home)
                        (append destinations tabs)) t)))
    (cond ((eq choice :home) (workbench/open-home))
          ((stringp choice)
           (unless (and (+workspace-exists-p choice)
                        (not (workbench-workspace-for-name choice t)))
             (user-error "Tab changed. Choose a workspace again"))
           (workbench-workspace-enter choice))
          (choice (workbench-visit-workspace choice)))))

(defun workbench-home--target ()
  (or (get-text-property (point) 'workbench-home-id) workbench-home--selected))

(defun workbench-home-open ()
  "Open or resume the selected destination."
  (interactive)
  (workbench-home-visit (workbench-home--target)))

(defun workbench-home-shortcut ()
  "Activate a destination by its displayed key."
  (interactive)
  (let ((key (char-to-string last-command-event)))
    (when-let* ((item (cl-find key (workbench-home--items)
                               :key (lambda (row) (plist-get row :key)) :test #'equal)))
      (workbench-home-visit (plist-get item :id)))))

(defun workbench-home-close ()
  "Close the selected workspace after confirming the end of its session."
  (interactive)
  (let ((target (workbench-home--target)))
    (unless (and target (symbolp target)) (user-error "Select a workspace to close"))
    (workbench/close-workspace target)))

(defvar workbench-home-mode-map (make-sparse-keymap))
(define-key workbench-home-mode-map [remap workbench/close-workspace] #'workbench-home-close)
(defconst workbench-home--keys
  (append '(("j" workbench-home-down) ("<down>" workbench-home-down)
            ("k" workbench-home-up) ("<up>" workbench-home-up)
            ("h" workbench-home-previous) ("<left>" workbench-home-previous)
            ("l" workbench-home-next) ("<right>" workbench-home-next)
            ("TAB" workbench-home-next) ("<tab>" workbench-home-next)
            ("<backtab>" workbench-home-previous)
            ("g g" workbench-home-first) ("G" workbench-home-last)
            ("<next>" workbench-home-next-page) ("<prior>" workbench-home-previous-page)
            ("<wheel-down>" workbench-home-down) ("<wheel-up>" workbench-home-up)
            ("<mouse-5>" workbench-home-down) ("<mouse-4>" workbench-home-up)
            ("RET" workbench-home-open) ("<return>" workbench-home-open)
            ("x" workbench-home-close) ("q" workbench-home-back)
            ("R" workbench-home-refresh) ("/" workbench/choose-workspace)
            ("?" workbench/find-action))
          workbench-panel-keys))

(defun workbench-home--bind ()
  "Install only shortcuts advertised by this frame's current catalogue."
  ;; Tell the finder about this profile's live tiles, including local tools.
  ;; Project paths and status text stay out of the completion candidates.
  (setq-local workbench-action-local-entries
              (append
               '(("RET" workbench-home-open "Open selected workspace" "tile resume")
                 ("x" workbench-home-close "Close workspace" "selected tile stop"))
               (cl-loop for tile in workbench-home--tiles
                        for key = (plist-get tile :key)
                        for state = (plist-get tile :state)
                        when (and key (not (eq state 'opening)))
                        collect (list key 'workbench-home-shortcut
                                      (format "%s workspace · %s"
                                              (pcase state
                                                ((or 'active 'inactive) "Resume")
                                                ('failed "Retry") (_ "Open"))
                                              (plist-get tile :label))
                                      (concat "home tile open " (plist-get tile :description))))
               (workbench-view-numbered-actions
                "Home project" 'workbench-home-shortcut (length workbench-home--projects))))
  (let ((keys (delq nil (mapcar (lambda (item) (plist-get item :key)) (workbench-home--items)))))
    (unless (equal keys workbench-home--shortcuts)
      (dolist (key workbench-home--shortcuts)
        (local-unset-key key)
        (when (featurep 'evil) (evil-local-set-key 'normal key nil)))
      (setq workbench-home--shortcuts keys)
      (dolist (key keys)
        (local-set-key key #'workbench-home-shortcut)
        (when (featurep 'evil) (evil-local-set-key 'normal key #'workbench-home-shortcut))))))

(defun workbench-home-refresh (&optional only-changes)
  "Refresh the catalogue and local counts. Never start an application.
With ONLY-CHANGES, skip repainting another client's unchanged Home."
  (interactive)
  (let* ((tiles (workbench-workspace-catalogue))
         (projects (workbench-home--project-list))
         (count (cl-count-if (lambda (item) (memq (plist-get item :state) '(active inactive))) tiles))
         (files (cl-count-if (lambda (b) (and (buffer-modified-p b)
                                              (buffer-local-value 'buffer-file-name b)))
                             (buffer-list)))
         (summary (format "%d of %d open   ·   %d unsaved %s"
                          count (length tiles) files (if (= files 1) "file" "files"))))
    (unless (and only-changes (equal tiles workbench-home--tiles)
                 (equal projects workbench-home--projects) (equal summary workbench-home--summary))
      (setq workbench-home--tiles tiles workbench-home--projects projects
            workbench-home--summary summary
            workbench-home--selected (plist-get (nth (workbench-home--index) (workbench-home--items)) :id))
      (workbench-home--bind)
      (workbench-home--render))))

(define-derived-mode workbench-home-mode special-mode "Home"
  "Choose a workspace. Return here with SPC w h, or Ctrl-x then Shift-H."
  (buffer-disable-undo)
  ;; Home paints the selected destination itself. A global current-line
  ;; overlay would replace its bright background and leave black on black.
  (setq-local hl-line-range-function #'workbench-view-empty-range)
  (use-local-map (copy-keymap workbench-home-mode-map))
  (setq-local default-directory (expand-file-name "~/") mode-line-format nil
              cursor-type nil truncate-lines nil line-spacing nil
              evil-normal-state-cursor '(nil))
  (dolist (binding workbench-home--keys)
    (local-set-key (kbd (car binding)) (cadr binding))
    (when (featurep 'evil) (evil-local-set-key 'normal (kbd (car binding)) (cadr binding))))
  (workbench-canvas-watch #'workbench-home--render #'workbench-home--changed))

(with-eval-after-load 'evil
  (evil-set-initial-state 'workbench-home-mode 'normal))

(defun workbench-home-show ()
  "Give each frame its own Home selection and viewport."
  (let* ((frame (selected-frame))
         (current (frame-parameter frame 'workbench-home-buffer))
         (buffer (if (and (buffer-live-p current)
                          (eq frame (buffer-local-value 'workbench-home--owner current)))
                     current
                   (generate-new-buffer "*Workbench Home*"))))
    (unless (eq (window-buffer) buffer) (switch-to-buffer buffer))
    (set-buffer buffer)
    (unless (derived-mode-p 'workbench-home-mode)
      (workbench-home-mode)
      (setq workbench-home--owner frame)
      (set-frame-parameter frame 'workbench-home-buffer buffer))
    (workbench-home-refresh)))

(defun workbench/open-home ()
  "Return to this frame's Home without resetting the previous session."
  (interactive)
  (let ((workbench-home--entering t))
    (workbench-workspace-enter +workspaces-main))
  (workbench-home-show))

(setq workbench-workspace-home-function #'workbench/open-home)

(defun workbench-home-restore (&rest _)
  "Restore Home when persp brings a dashboard back. Never replace a file."
  (when (and workbench--startup-workspaces-opened (not workbench-home--entering)
             (equal (+workspace-current-name) +workspaces-main)
             (not (frame-parent (selected-frame)))
             (with-current-buffer (window-buffer)
               (or (derived-mode-p 'workbench-home-mode)
                   (and (member (buffer-name) '("*scratch*" "*doom*"))
                        (not buffer-file-name) (not (buffer-modified-p))))))
    (workbench-home-show))
  (when workbench--startup-workspaces-opened
    (workbench-home--refresh-visible (selected-frame))))

(defun workbench-home--forget-frame (frame)
  (when-let* ((buffer (frame-parameter frame 'workbench-home-buffer))
              ((buffer-live-p buffer))
              ((eq frame (buffer-local-value 'workbench-home--owner buffer))))
    (kill-buffer buffer)))

(defun workbench-home--refresh-visible (&optional except)
  "Refresh visible Home views, skipping EXCEPT when handling a switch."
  (dolist (frame (frame-list))
    (when-let* (((not (eq frame except)))
                (buffer (frame-parameter frame 'workbench-home-buffer))
                ((buffer-live-p buffer))
                ((eq frame (buffer-local-value 'workbench-home--owner buffer)))
                (window (get-buffer-window buffer frame)))
      (with-selected-window window (workbench-home-refresh t)))))

(add-hook 'server-after-make-frame-hook #'workbench-home-restore 80)
(add-hook 'delete-frame-functions #'workbench-home--forget-frame)
(add-hook 'after-delete-frame-functions #'workbench-home--refresh-visible)
(add-hook 'workbench-workspace-change-hook #'workbench-home--refresh-visible)
(add-hook 'persp-activated-functions #'workbench-home-restore 90)

(provide 'workbench-home)
;;; home.el ends here
