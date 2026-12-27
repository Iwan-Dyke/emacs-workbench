;;; web-workspace.el --- Local browser start page and EWW workspace -*- lexical-binding: t; -*-

;; Session prepares a local buffer. Only an explicit address or approved
;; query reaches the transport in tools/web.el.
(require 'button)
(require 'cl-lib)
(require 'subr-x)
(declare-function workbench-workspace-name "../system/workspace-registry")
(declare-function hl-line-mode "hl-line")
(require 'seq)
(unless (featurep 'workbench-web) (load! "../tools/web"))
(unless (featurep 'workbench-workspace-navigation) (load! "../tools/workspace-navigation"))
(unless (featurep 'workbench-dashboard-canvas) (load! "dashboard-canvas"))
(unless (featurep 'workbench-canvas-path) (load! "../tools/canvas-path"))
(declare-function workbench-web--endpoint "../tools/web")
(declare-function workbench-web-browse "../tools/web")
(declare-function workbench/web-search "../tools/web")
(declare-function workbench/web-open-url "../tools/web")
(declare-function workbench-workspace-enter "../tools/workspace-navigation")
(declare-function workbench-workspace-return "../tools/workspace-navigation")
(declare-function workbench-view-buffer "../tools/display")
(declare-function workbench-call-with-window-recovery "../tools/display")
(declare-function workbench-panel-insert "dashboard-canvas")
(declare-function workbench-panel--changed "dashboard-canvas")
(declare-function workbench-canvas-watch "../tools/canvas-ui")
(declare-function workbench-canvas-box "../tools/canvas-ui")
(declare-function workbench-canvas-label-at "../tools/canvas-ui")
(declare-function workbench-canvas-disc "../tools/canvas-path")
(declare-function workbench-canvas-segment "../tools/canvas-path")
(unless (featurep 'workbench-web-browser) (load! "web-browser"))
(declare-function workbench/web-go "../tools/web")
(declare-function workbench-web-visit "../tools/web")
(declare-function workbench-web-saved "../tools/web-saved")
(declare-function workbench-web-attach "web-browser")
(declare-function workbench-web--style "web-browser")
(declare-function workbench-web-tabs "web-browser")
(declare-function workbench-web--owned-p "web-browser")
(declare-function workbench-web-select "web-browser")
(declare-function workbench-web--tab-label "web-browser")
(declare-function workbench-web--short "web-browser")
(declare-function workbench-web-pages "web-browser")
(declare-function workbench-web-bookmarks "web-browser")
(declare-function workbench-web-remove-mark "web-browser")
(declare-function workbench-panel-hit "dashboard-canvas")
(declare-function workbench-panel-columns "dashboard-canvas")
(declare-function workbench-panel-style-selection "dashboard-canvas")
(declare-function workbench-view-window "../tools/display")
(declare-function workbench-view-save-selections "../tools/display")
(declare-function workbench-view-restore-selections "../tools/display")
(declare-function workbench-view-highlight-rows "../tools/display")
(defvar eww-mode-hook)
(defvar workbench-web--page-address)
(defvar workbench-web--managed)
(defvar workbench/profile)
(defvar workbench-panel-keys)

(defconst workbench-web--name "*Workbench Web*")

(defun workbench-web-leave ()
  "Keep the current page, returning to the caller on this frame."
  (interactive)
  (if (equal (+workspace-current-name) (workbench-workspace-name 'web))
      (workbench-workspace-return (workbench-workspace-name 'web))
    (quit-window)))

(defvar-local workbench-web--columns 0)
(defvar-local workbench-web--rows nil)

(defun workbench-web--paint (brush width profile provider)
  "Draw the local address launcher in the active Workbench palette."
  (let ((w (- width 48)) (cx (- width 90)) (middle 48))
    (workbench-canvas-box brush 3 3 (- width 6) 168 :panel 16 :line)
    (workbench-canvas-label-at brush 0 (concat (upcase profile) "    /    EWW")
                               26 28 (- w 60) :accent)
    (workbench-canvas-label-at brush 2 "Workbench Web" 25 55 (- w 65) :fg)
    (workbench-canvas-label-at brush 1 provider 26 79 (- w (if (> width 490) 175 0)) :muted)
    ;; A latitude grid and a short orbital track use the same tint as the field.
    (when (> width 490)
      (dotimes (i 12)
        (dotimes (j 5)
          (workbench-canvas-disc brush (+ cx -69 (* 12 i)) (+ 24 (* 12 j)) 1 :line)))
      (workbench-canvas-disc brush cx middle 34 :focus)
      (workbench-canvas-disc brush cx middle 28 :accent)
      (workbench-canvas-disc brush cx middle 26 :panel)
      (workbench-canvas-box brush (- cx 13) 21 26 54 :panel 13 :accent 1)
      (dolist (dy '(-12 0 12))
        (let ((span (if (= dy 0) 27 24)))
          (workbench-canvas-segment brush (- cx span) (+ middle dy)
                                    (+ cx span) (+ middle dy) 1 :accent)))
      (workbench-canvas-segment brush cx 21 cx 75 1 :accent)
      (workbench-canvas-segment brush (- cx 51) 72 (+ cx 51) 24 2 :good)
      (workbench-canvas-disc brush (+ cx 43) 28 4 :good))
    (workbench-canvas-box brush 24 102 w 48 :bg 11 :line)
    (workbench-canvas-disc brush 47 124 7 :accent)
    (workbench-canvas-disc brush 47 124 5 :bg)
    (workbench-canvas-segment brush 52 129 58 135 2 :accent)
    (workbench-canvas-label-at brush 3 (if (string-prefix-p "Search" provider)
                                         "Search or enter address" "Enter an HTTPS site")
                               72 126 (- w 120) :fg)
    (when (> width 520)
      (workbench-canvas-label-at brush 0 "C-c l" (- width 157) 126 48 :muted 'right))
    (workbench-canvas-box brush (- width 93) 109 62 34 :accent 8)
    (workbench-canvas-label-at brush 3 "Go" (- width 93) 126 62 :bg 'centre)
    (workbench-panel-hit 24 102 w 48 #'workbench/web-go)))

(defun workbench-web--width ()
  (max 16 (- (workbench-panel-columns (workbench-view-window (current-buffer))) 2)))

(defun workbench-web--resize (window)
  (or (workbench-panel--changed window)
      (/= workbench-web--columns (workbench-web--width))))

(defun workbench-web--row (id key label detail action)
  "Add one native dashboard button. ID remains stable after resizing."
  (let* ((columns (min workbench-web--columns 110))
         (start (point))
         (room (- columns 10))
         (secondary (and detail (>= columns 68)))
         (size (if secondary (min 43 (/ room 2)) room))
         (name (workbench-web--short label size))
         details)
    (insert (format "    %-2s  " key) name)
    (when secondary
      (insert (make-string (max 2 (- (+ 10 size) (current-column))) ?\s))
      (setq details (point))
      (insert (workbench-web--short detail (- columns (current-column) 1))))
    (make-text-button start (point) 'face nil 'mouse-face 'highlight
                      'follow-link t 'help-echo (or detail label)
                      'workbench-id id 'action (lambda (_) (funcall action)))
    (add-face-text-property (+ start 4) (+ start 6) 'font-lock-keyword-face)
    (add-face-text-property (+ start 8) (+ start 8 (length name)) 'bold)
    (when details (add-face-text-property details (point) 'shadow))
    (push (cons id start) workbench-web--rows)
    (insert "\n")))

(defun workbench-web--heading (title)
  (let ((width (min 108 workbench-web--columns)))
    (insert "\n   " (propertize title 'face 'font-lock-keyword-face) "  "
            (propertize (make-string (max 0 (- width 6 (string-width title))) ?─) 'face 'shadow)
            "\n")))

(defun workbench-web--selected ()
  (when-let* ((button (button-at (point)))) (button-get button 'workbench-id)))

(defun workbench-web--restore (id)
  (goto-char (or (cdr (assoc id workbench-web--rows)) (cdar workbench-web--rows) (point-min))))

(defun workbench-web-unsave ()
  "Remove a selected bookmark after confirmation."
  (interactive)
  (let ((id (workbench-web--selected)))
    (unless (vectorp id) (user-error "Choose a saved page first"))
    (workbench-web-remove-mark id)
    (workbench-web--render)))

(defun workbench-web--site (id key title url profile)
  (workbench-web--row id key title (string-remove-prefix "https://" url)
                      (lambda () (workbench-web-visit url profile))))

(defun workbench-web--render ()
  "Render a local launcher without loading EWW or contacting a site."
  (interactive nil workbench-web-mode)
  (unless (derived-mode-p 'workbench-web-mode) (user-error "Open Web home first"))
  (let* ((inhibit-read-only t)
         (selection (workbench-view-save-selections #'workbench-web--selected))
         (profile (default-value 'workbench/profile))
         (tabs (workbench-web-tabs))
         (marks (condition-case nil (workbench-web-saved) (error 'unavailable)))
         (prefix (condition-case nil (workbench-web--endpoint profile) (user-error nil)))
         (provider (if prefix
                       (let ((host (car (split-string (substring prefix 8) "/"))))
                         (concat "Search with " (if (equal host "html.duckduckgo.com") "DuckDuckGo" host)))
                     "Direct addresses only"))
         (name (concat (upcase profile) "   /   EWW")))
    (setq workbench-web--columns (workbench-web--width) workbench-web--rows nil
          header-line-format (if (> workbench-web--columns 68)
                                 "   j/k  Move     RET  Open     a  Address     b  Tabs     q  Return"
                               "   j/k Move   RET Open   q Return"))
    (erase-buffer)
    (let ((graphic (workbench-panel-insert
                    (lambda (_) 174)
                    (lambda (brush width) (workbench-web--paint brush width profile provider))
                    (concat name "   Workbench Web   " provider))))
      (workbench-panel-style-selection graphic)
      (unless graphic
        (insert "\n   " (propertize "Workbench Web" 'face 'bold)
                "    " (propertize name 'face 'font-lock-keyword-face)
                "\n   " (propertize provider 'face 'shadow) "\n")
        (insert "   " (propertize "a   Address bar" 'face 'shadow) "\n")))
    (when (equal profile "work")
      (insert (propertize "   Confirm each new address or search before sending.\n" 'face 'shadow)))
    (workbench-web--heading "NEW TAB")
    (when prefix
      (workbench-web--row 'search "/" "Search the web" "SPC s w" #'workbench/web-search))
    (workbench-web--row 'open "o" "Open an HTTPS address" "Direct navigation" #'workbench/web-open-url)
    (when tabs
      (workbench-web--heading (format "OPEN TABS   %d" (length tabs)))
      (cl-loop for page in (seq-take tabs 5) for i from 1
               do (let ((target page))
                    (workbench-web--row target (number-to-string i)
                                        (workbench-web--tab-label target)
                                        (buffer-local-value 'workbench-web--page-address target)
                                        (lambda () (workbench-web-select target)))))
      (workbench-web--row 'pages "b" "Open pages" "Find a tab by name" #'workbench-web-pages))
    (workbench-web--heading "BOOKMARKS")
    (cond ((eq marks 'unavailable)
           (insert "   Bookmarks unavailable. Press B for details.\n"))
          (marks
           (dolist (item (seq-take marks 6))
             (workbench-web--site item "★" (aref item 0) (aref item 1) profile))
           (workbench-web--row 'saved "B" "All bookmarks" "D removes the selected bookmark"
                               #'workbench-web-bookmarks))
          (t (insert (propertize "   Press m on a page to save it here.\n" 'face 'shadow))))
    (when (equal profile "personal")
      (workbench-web--heading "QUICK LINKS")
      (workbench-web--site 'wiki "↗" "Wikipedia" "https://en.wikipedia.org/wiki/Main_Page" profile)
      (workbench-web--site 'manual "↗" "GNU Emacs manual"
                           "https://www.gnu.org/software/emacs/manual/html_node/emacs/" profile))
    (insert (propertize "\n   On a page, press ? for actions or SPC w b for this screen.\n" 'face 'shadow))
    (setq workbench-web--rows (nreverse workbench-web--rows))
    (workbench-view-restore-selections selection #'workbench-web--restore)
    (set-buffer-modified-p nil)))

(defun workbench-web-next () (interactive) (forward-button 1 t))
(defun workbench-web-previous () (interactive) (backward-button 1 t))

(defun workbench-web-number ()
  "Switch to the numbered tab shown on the start page."
  (interactive)
  (workbench-web-select (nth (- last-command-event ?1) (workbench-web-tabs))))

(defvar workbench-web-mode-map (make-sparse-keymap))
(defconst workbench-web--keys
  (append '(("/" workbench/web-search) ("o" workbench/web-open-url)
            ("a" workbench/web-go) ("C-c l" workbench/web-go)
            ("B" workbench-web-bookmarks) ("D" workbench-web-unsave)
            ("C-c r" workbench-web--render) ("b" workbench-web-pages) ("q" workbench-web-leave)
            ("j" workbench-web-next) ("k" workbench-web-previous)
            ("TAB" workbench-web-next) ("<tab>" workbench-web-next)
            ("<backtab>" workbench-web-previous)
            ("RET" push-button) ("<return>" push-button))
          (cl-loop for n from 1 to 9 collect (list (number-to-string n) 'workbench-web-number))
          workbench-panel-keys))
(dolist (entry workbench-web--keys)
  (define-key workbench-web-mode-map (kbd (car entry)) (cadr entry)))
(with-eval-after-load 'evil
  (evil-set-initial-state 'workbench-web-mode 'normal)
  (dolist (entry workbench-web--keys)
    (evil-define-key 'normal workbench-web-mode-map (kbd (car entry)) (cadr entry))))

(define-derived-mode workbench-web-mode special-mode "Web"
  "Start an explicit browser action without opening a network connection."
  (buffer-disable-undo)
  (setq-local default-directory (expand-file-name "~/")
              mode-line-format nil line-spacing 0.18 word-wrap t truncate-lines nil)
  (setq-local cursor-type nil)
  (workbench-view-highlight-rows #'workbench-web--selected)
  (hl-line-mode 1)
  (workbench-canvas-watch #'workbench-web--render #'workbench-web--resize))

(defun workbench-web-close ()
  "Close just this tab. Leave other windows and unrelated EWW buffers alone."
  (interactive)
  (unless workbench-web--managed (user-error "Select a Web tab first"))
  (let* ((here (current-buffer)) (tabs (workbench-web-tabs))
         (next (or (cadr (memq here tabs)) (car (remq here tabs)))))
    (when (and (or (text-property-not-all (point-min) (point-max) 'eww-form nil)
                   (cdr (get-buffer-window-list here nil t)))
               (not (yes-or-no-p "This tab contains a form or is open elsewhere. Close it? ")))
      (user-error "Tab kept open"))
    (when (kill-buffer here)
      (if (and next (buffer-live-p next)) (workbench-web-select next)
        (workbench/open-web)))))

(defun workbench-web--open-page (address)
  "Create a Workbench tab without changing ordinary EWW settings."
  (let ((eww-mode-hook (cons #'workbench-web--style eww-mode-hook)))
    (workbench-web-browse address))
  (when (derived-mode-p 'eww-mode) (workbench-web-attach)))

(defun workbench-web-display-in-workspace (&optional address)
  "Visit approved ADDRESS, resume a page or show the local start screen.
Restore the calling workspace if either the dashboard or EWW fails."
  (let* ((existing (+workspace-exists-p (workbench-workspace-name 'web)))
         (entered (workbench-workspace-enter (workbench-workspace-name 'web)))
         shown)
    (unwind-protect
        (workbench-call-with-window-recovery
         (lambda ()
           (cond (address (workbench-web--open-page address))
                 ((and entered existing
                       (with-current-buffer (window-buffer)
                         (and (derived-mode-p 'eww-mode)
                              (or (not workbench-web--managed)
                                  (workbench-web--owned-p (current-buffer)))))))
                 (t
                  (switch-to-buffer (workbench-view-buffer workbench-web--name 'workbench-web-mode))
                  (unless (derived-mode-p 'workbench-web-mode) (workbench-web-mode))
                  (workbench-web--render)))
           (setq shown t)))
      (when (and entered (not shown) (equal (+workspace-current-name) (workbench-workspace-name 'web)))
        (workbench-workspace-return (workbench-workspace-name 'web))))))

(defun workbench/open-web ()
  "Resume the Web workspace. Inside Web, show the local start page."
  (interactive)
  (workbench-web-display-in-workspace))

(declare-function workbench-view-release "../tools/display")

(defun workbench-web-close-workspace ()
  "Release only the current profile's Web tabs and local start page."
  (dolist (buffer (workbench-web-tabs))
    (workbench-view-release buffer 'eww-mode))
  (workbench-view-release workbench-web--name 'workbench-web-mode))

(provide 'workbench-web-workspace)
;;; web-workspace.el ends here
