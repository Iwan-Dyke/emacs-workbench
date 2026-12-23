;;; workflows/command-centre-canvas.el -*- lexical-binding: t; -*-

;; Work profile Jira board.  The pure model and layout own navigation and
;; hit-testing.  The painter draws into one Emacs 32 canvas at device scale.
;; The text team view remains available without graphical Canvas support.

(require 'cl-lib)
(require 'seq)

(declare-function workbench-view-window "../tools/display")
(declare-function workbench-view-buffer "../tools/display")
(declare-function workbench-cc--prepare-text "command-centre-text")
(declare-function workbench-cc--open-ticket "command-centre-text")
(declare-function workbench-cc--infra-pip "command-centre-text")
(declare-function workbench-cc--service-label "command-centre-text")
(declare-function workbench-canvas-make-surface "../tools/canvas-draw")
(declare-function workbench-cc-canvas--paint "command-centre-canvas-paint")
(declare-function canvas-refresh nil)
(declare-function workbench-delivery-inspect "delivery")
(declare-function workbench-cc--inspect-ticket-at-point "command-centre-text")
(declare-function workbench-delivery-read-board-ticket "delivery-ticket")

(defvar evil-normal-state-cursor)
(defvar workbench-cc--buffer-name)
(defvar workbench-cc--last-viewport)
(defvar workbench-jira-stale-days)
(defvar workbench/profile)

(defcustom workbench-cc-canvas-echo-selection t
  "Show the newly selected Jira card as native text in the echo area.
This lets screen readers follow movement on the board.  Ticket summaries
are never sent to the message log by this option."
  :type 'boolean
  :group 'workbench)

(defcustom workbench-cc-canvas-pixel-scale nil
  "Preferred backing resolution of the Jira board.
Nil follows the display.  Use 1 for faster redraws.  macOS and frames
without image scaling always use one pixel per logical pixel."
  :type '(choice (const :tag "Follow the display" nil) (const 1) (const 2))
  :group 'workbench)

(defcustom workbench-cc-canvas-zoom nil
  "Preferred Jira board size in percent, or nil for automatic fitting.
The zoom keys override this setting only in the current board buffer.
The setting controls card dimensions and type, never the canvas size."
  :type '(choice (const :tag "Fit the window" nil)
                 (const 75) (const 85) (const 100) (const 115)
                 (const 130) (const 150) (const 175) (const 200))
  :group 'workbench)

;;; ── Availability ───────────────────────────────────────────────────────────

(defun workbench-cc-canvas-available-p ()
  "Return non-nil when this Emacs can show a canvas image on this frame."
  (and (display-graphic-p) (image-type-available-p 'canvas) (fboundp 'canvas-refresh)))

(defun workbench-cc-canvas--pixel-scale (&optional frame)
  "Return the safe number of canvas pixels per logical pixel on FRAME.
On NS, `canvas-refresh' replaces the pixmap that held the transform.
Even `image-size' can report the requested size while the pixels overflow."
  (if (or (memq (window-system frame) '(ns mac))
          (not (and (fboundp 'image-transforms-p)
                    (memq 'scale (image-transforms-p frame)))))
      1
    (min 2 (max 1 (or workbench-cc-canvas-pixel-scale
                      (and (fboundp 'frame-scale-factor) (round (frame-scale-factor frame)))
                      1)))))

(load! "command-centre-canvas-model")
(load! "command-centre-canvas-paint")

;;; ── Image ──────────────────────────────────────────────────────────────────

(defvar-local workbench-cc-canvas--image nil
  "The canvas spec shown in the board buffer, reused between repaints.
Do not print it: the spec holds the whole pixel vector.")

(defun workbench-cc-canvas--image (width height k)
  "Return a canvas image of WIDTH by HEIGHT pixels displayed at 1/K that size.
Reuse the existing spec when the size matches, so a repaint only mutates its
:data vector.  Explicitly suppress the font-based default image scale."
  (let ((spec workbench-cc-canvas--image))
    (if (and spec
             (eql (plist-get (cdr spec) :scale) 1)
             (eq (plist-get (cdr spec) :data-width) width)
             (eq (plist-get (cdr spec) :data-height) height)
             (eql (plist-get (cdr spec) :width) (/ width k)))
        spec
      (setq workbench-cc-canvas--image
            (create-image (make-vector (* width height) 0) 'canvas t
                          :id 'workbench-cc-canvas :scale 1
                          :data-width width :data-height height
                          :width (/ width k) :height (/ height k)
                          :transform-smoothing nil)))))

(defun workbench-cc-canvas--refresh (image)
  "Show the changed pixels of canvas IMAGE."
  (canvas-refresh image t))

(defvar-local workbench-cc-canvas--state nil
  "Board state of the buffer: (:model M :layout L :selected KEY :image I).")

(defvar-local workbench-cc-canvas--pinch-start nil
  "Zoom percentage at the start of the current trackpad gesture.")

(defun workbench-cc-canvas--viewport (window)
  "Return logical image dimensions, scale and footer width for WINDOW.
All windows on the board share one image.  The narrowest window can be
taller than another copy, so compute the available height independently."
  (let* ((windows (or (and (eq (window-buffer window) (get-buffer workbench-cc--buffer-name))
                           (get-buffer-window-list (window-buffer window) nil 'visible))
                      (list window)))
         (width (cl-loop for w in windows minimize (window-body-width w)))
         (rows (if (>= width 156) 2 3))
         (height (cl-loop for w in windows
                          minimize (- (window-body-height w t)
                                      (* rows (frame-char-height (window-frame w)))))))
    (list (max 1 (- (window-body-width window t) 4))
          (max 1 height) (workbench-cc-canvas--pixel-scale (window-frame window)) width)))

(defun workbench-cc-canvas--hints (width &optional embedded)
  "Return command hints for WIDTH cells, including the EMBEDDED board exit."
  (let* ((actions (cond
                   ((>= width 100) '(("Tab/hjkl" "move") ("/" "find") ("s" "stale")
                                     ("i" "details") ("RET" "open") ("r" "redraw")
                                     ("R" "refresh") ("q" "quit") ("?" "help")))
                   ((>= width 72) '(("Tab" "move") ("/" "find") ("s" "stale")
                                    ("i" "details") ("RET" "open") ("R" "refresh") ("?" "help")))
                   ((>= width 44) '(("/" "find") ("s" "stale") ("i" "read") ("?" "help")))
                   ((>= width 28) '(("/" "find") ("i" "read") ("?" "help")))
                   (t '(("?" "help")))))
         (hints (mapcar (pcase-lambda (`(,key ,label))
                          (concat (propertize key 'face 'font-lock-keyword-face) " "
                                  (cond ((and embedded (equal key "q")) "back")
                                        ((equal key "RET") (if embedded "read" "Jira"))
                                        (t label))))
                        actions)))
    (string-join hints "   ")))

(defun workbench-cc-canvas--zoom-controls (zoom available)
  "Fit clickable controls for ZOOM in AVAILABLE cells, leaving room for help."
  (cl-flet ((button (text step help &optional face)
              (propertize text 'face (or face 'font-lock-keyword-face)
                          'mouse-face 'highlight 'pointer 'hand 'help-echo help
                          'workbench-cc-zoom-step step)))
    (when (>= available 15)
      (let ((compact (< available 28))
            (fit "Fit the board to the window (0)"))
        (concat (button "[-]" -1 "Smaller cards (-)")
                (unless compact (button (format " %d%% " zoom) 0 fit))
                (button "[+]" 1 "Larger cards (+)")
                (if compact " " "  ")
                (button (if compact "0" "0 fit") 0 fit
                        (unless workbench-cc-canvas-zoom 'success))
                (if compact " " "   "))))))

(defun workbench-cc-canvas--footer (infra width &optional inactive zoom embedded)
  "Fit ZOOM and INFRA to WIDTH. Hide actions when INACTIVE. Respect EMBEDDED."
  (let* ((room (max 0 (- width 5)))
         (services
          (mapconcat
           (pcase-lambda (`(,key . ,name))
             (let ((state (plist-get infra key)))
               (if (< room 40)
                   (concat name " " (workbench-cc--service-label state))
                 (concat (workbench-cc--infra-pip name state)
                         (when (and (eq key :docker) (plist-get infra :containers)
                                    (>= room 54))
                           (format " (%d)" (length (plist-get infra :containers))))))))
           '((:colima . "Colima") (:docker . "Docker") (:spark . "Spark")) "  "))
         (available (if (>= width 156) (- room (string-width services) 2) room))
         (controls (and zoom (workbench-cc-canvas--zoom-controls zoom available)))
         (space (- available (length controls)))
         (hints (concat controls
                        (cond ((not inactive) (workbench-cc-canvas--hints space embedded))
                              ((>= space 27) (concat "R refresh   ? help   q "
                                                    (if embedded "back" "quit")))
                              ((>= space 16) "R retry   ? help")
                              (t "? help")))))
    (concat "  " (truncate-string-to-width hints room)
            (cond
             ((>= width 156)
              (concat (make-string (max 2 (- room (string-width hints) (string-width services))) ?\s)
                      services))
             ((<= (string-width services) room) (concat "\n  " services))
             (t "")))))

(defun workbench-cc-canvas--paint-state (&optional page retained)
  "Repaint the board, honouring PAGE or offsets RETAINED across refreshes."
  (let* ((state workbench-cc-canvas--state)
         (image (plist-get state :image))
         (data (plist-get (cdr image) :data))
         (width (plist-get (cdr image) :data-width))
         (height (plist-get (cdr image) :data-height))
         (logical-width (plist-get (cdr image) :width))
         (k (/ width logical-width))
         (model (plist-get state :model))
         (selected (plist-get state :selected))
         (previous (plist-get state :layout))
         (layout (workbench-cc-canvas--layout model width height k selected
                                              (or previous retained) page workbench-cc-canvas-zoom)))
    (workbench-cc-canvas--paint
     (workbench-canvas-make-surface width height nil data) model layout selected previous)
    (setq workbench-cc-canvas--state (plist-put state :layout layout))
    (workbench-cc-canvas--refresh image)))

(defun workbench-cc-canvas--write-footer ()
  "Update the controls below the image without moving the selection."
  (let* ((inhibit-read-only t)
         (state workbench-cc-canvas--state)
         (layout (plist-get state :layout)))
    (save-excursion
      (goto-char (point-min))
      (forward-line 1)
      (delete-region (point) (point-max))
      (insert (workbench-cc-canvas--footer
               (plist-get state :infra) (nth 3 workbench-cc--last-viewport)
               (or (null (plist-get state :selected)) (plist-get layout :tiny))
               (plist-get layout :zoom)
               (plist-get (plist-get state :model) :embedded))))))

;;; ── Rendering ──────────────────────────────────────────────────────────────

(defun workbench-cc--render-jira-canvas (data &optional restore)
  "Display DATA as one canvas board and RESTORE the ticket after inspection."
  (let* ((buffer (workbench-view-buffer workbench-cc--buffer-name 'workbench-cc-mode))
         (window (workbench-view-window buffer))
         (viewport (workbench-cc-canvas--viewport window))
         (k (nth 2 viewport))
         (model (workbench-cc-canvas--model data workbench-jira-stale-days))
         (previous (buffer-local-value 'workbench-cc-canvas--state buffer))
         (old (or (plist-get previous :selected) restore))
         (wip (seq-find (lambda (col) (eq (plist-get col :queue) :wip))
                        (plist-get model :columns)))
         (selected (or (and old (workbench-cc-canvas--position model old) old)
                       (plist-get (car (plist-get wip :tickets)) :key)
                       (car (workbench-cc-canvas--keys model)))))
    (with-current-buffer buffer
      (let ((inhibit-read-only t)
            (image (workbench-cc-canvas--image (* k (car viewport)) (* k (cadr viewport)) k)))
        (erase-buffer)
        (workbench-cc--prepare-text 0)
        ;; A box cursor on an image outlines the entire canvas under Evil.
        (setq-local truncate-lines t word-wrap nil cursor-type nil
                    cursor-in-non-selected-windows nil evil-normal-state-cursor '(nil))
        (setq workbench-cc--last-viewport viewport
              workbench-cc-canvas--state (list :model model :selected selected :image image
                                               :infra (plist-get data :infra)))
        (workbench-cc-canvas--paint-state nil (plist-get previous :layout))
        (insert (propertize " " 'display image 'pointer 'arrow) "\n")
        (workbench-cc-canvas--write-footer)
        (goto-char (point-min))))
    buffer))

;;; ── Commands ───────────────────────────────────────────────────────────────

(defun workbench-cc-canvas-clear ()
  "Release the pixel buffer and restore cursor settings for a text view."
  (when workbench-cc-canvas--state
    (setq workbench-cc-canvas--state nil workbench-cc-canvas--image nil
          workbench-cc-canvas--pinch-start nil)
    (kill-local-variable 'evil-normal-state-cursor)
    (kill-local-variable 'cursor-in-non-selected-windows)))

(defun workbench-cc-canvas-active-p ()
  "Return non-nil when this buffer shows the canvas board.
The state can outlive the board when the buffer falls back to a text view,
so also check that the board image is still in the buffer."
  (when-let* ((image (plist-get workbench-cc-canvas--state :image)))
    (and (text-property-any (point-min) (point-max) 'display image) t)))

(defun workbench-cc-canvas--current-zoom ()
  "Return the zoom currently displayed, including any window size limit."
  (plist-get (plist-get workbench-cc-canvas--state :layout) :zoom))

(defun workbench-cc-canvas--set-zoom (zoom)
  "Reflow the cached board at ZOOM percent or restore auto fit with nil."
  (unless (workbench-cc-canvas-active-p) (user-error "No canvas board here"))
  (unless (eq zoom workbench-cc-canvas-zoom)
    (setq-local workbench-cc-canvas-zoom zoom)
    (workbench-cc-canvas--paint-state)
    (workbench-cc-canvas--write-footer)))

(defun workbench-cc-canvas--zoom (step)
  "Adjust the board by STEP presets.  Zero restores automatic fit."
  (let* ((levels workbench-cc-canvas--zoom-levels)
         (index (seq-position levels (workbench-cc-canvas--current-zoom))))
    (unless index (user-error "No canvas board here"))
    (workbench-cc-canvas--set-zoom
     (unless (zerop step)
       (nth (max 0 (min (1- (length levels)) (+ index step))) levels)))
    (let ((shown (workbench-cc-canvas--current-zoom)))
      (message "Jira board  %d%%%s" shown
               (cond ((null workbench-cc-canvas-zoom) "  ·  Auto fit")
                     ((< shown workbench-cc-canvas-zoom) "  ·  Window limit")
                     (t ""))))))

(defun workbench-cc-canvas-pinch (event)
  "Resize cards in the window under trackpad EVENT, one preset at a time."
  (interactive "e")
  (pcase-let* ((`(,_ ,pos ,dx ,dy ,ratio ,angle) event)
               (window (posn-window pos)))
    (when (window-live-p window)
      (with-selected-window window
        (when-let* ((current (workbench-cc-canvas--current-zoom)))
          ;; Like `text-scale-pinch', use the cumulative ratio from the
          ;; start of the gesture.  Only repaint when we cross a midpoint.
          (when (or (null workbench-cc-canvas--pinch-start)
                    (and (zerop dx) (zerop dy) (zerop angle)))
            (setq workbench-cc-canvas--pinch-start current))
          (let ((zoom (workbench-cc-canvas--nearest-zoom
                       (* ratio workbench-cc-canvas--pinch-start))))
            (unless (= current zoom)
              (workbench-cc-canvas--set-zoom zoom))))))))

(defun workbench-cc-canvas-zoom-in ()
  "Enlarge the cards and text on this Jira board."
  (interactive)
  (workbench-cc-canvas--zoom 1))

(defun workbench-cc-canvas-zoom-out ()
  "Make room for more Jira cards on this board."
  (interactive)
  (workbench-cc-canvas--zoom -1))

(defun workbench-cc-canvas-fit ()
  "Return this Jira board to automatic sizing."
  (interactive)
  (workbench-cc-canvas--zoom 0))

(defun workbench-cc-canvas--ticket-label (ticket column)
  "Return plain text for TICKET in COLUMN for search and the echo area."
  (substring-no-properties
   (format "%s  %s  ·  %s  ·  %s"
           (plist-get ticket :key) (plist-get ticket :summary)
           (or (plist-get ticket :assignee) "Unassigned") (plist-get column :name))))

(defun workbench-cc-canvas-select (key &optional page)
  "Highlight KEY, optionally scrolling PAGE (column index . offset)."
  (let* ((state workbench-cc-canvas--state)
         (model (plist-get state :model))
         (pos (and key (workbench-cc-canvas--position model key))))
    ;; A refresh can complete while the user is in the completion minibuffer.
    (when (and key (not pos))
      (user-error "%s is no longer on the board" key))
    (when (and key (not (equal key (plist-get state :selected))))
      (setf (plist-get workbench-cc-canvas--state :selected) key)
      (workbench-cc-canvas--paint-state page)
      (when workbench-cc-canvas-echo-selection
        (let* ((column (nth (car pos) (plist-get model :columns)))
               (ticket (nth (cdr pos) (plist-get column :tickets)))
               (message-log-max nil)
               (room (max 1 (1- (window-body-width (minibuffer-window))))))
          ;; A longer message could resize the board during navigation.
          (message "%s" (truncate-string-to-width
                         (workbench-cc-canvas--ticket-label ticket column)
                         room nil nil "…")))))))

(defun workbench-cc-canvas-move (direction)
  "Move the highlight in DIRECTION.
DIRECTION is `next', `prev', `left', `right', `up' or `down'."
  (unless workbench-cc-canvas--state (user-error "No canvas board here"))
  (let ((state workbench-cc-canvas--state))
    (workbench-cc-canvas-select
     (workbench-cc-canvas--move (plist-get state :model) (plist-get state :selected) direction))))

(defun workbench-cc-canvas-next () "Highlight the next card." (interactive) (workbench-cc-canvas-move 'next))
(defun workbench-cc-canvas-prev () "Highlight the previous card." (interactive) (workbench-cc-canvas-move 'prev))

(defun workbench-cc-canvas-left ()
  "Move the board highlight left; elsewhere run `evil-backward-char'."
  (interactive)
  (if (workbench-cc-canvas-active-p)
      (workbench-cc-canvas-move 'left)
    (call-interactively 'evil-backward-char)))

(defun workbench-cc-canvas-right ()
  "Move the board highlight right; elsewhere run `evil-forward-char'."
  (interactive)
  (if (workbench-cc-canvas-active-p)
      (workbench-cc-canvas-move 'right)
    (call-interactively 'evil-forward-char)))

(defun workbench-cc-canvas-up ()
  "Move the board highlight up; elsewhere run `evil-previous-line'."
  (interactive)
  (if (workbench-cc-canvas-active-p)
      (workbench-cc-canvas-move 'up)
    (call-interactively 'evil-previous-line)))

(defun workbench-cc-canvas-down ()
  "Move the board highlight down; elsewhere run `evil-next-line'."
  (interactive)
  (if (workbench-cc-canvas-active-p)
      (workbench-cc-canvas-move 'down)
    (call-interactively 'evil-next-line)))

(defun workbench-cc-canvas-open-selected ()
  "Open the highlighted ticket in Jira."
  (interactive)
  (when (plist-get (plist-get workbench-cc-canvas--state :layout) :tiny)
    (user-error "Enlarge the board or press i to inspect the selected ticket"))
  (if-let* ((key (plist-get workbench-cc-canvas--state :selected)))
      (workbench-cc--open-ticket key)
    (user-error "No ticket selected")))

(defun workbench-cc-canvas-find ()
  "Jump to any loaded ticket by key, summary, assignee or status."
  (interactive)
  (let* ((state workbench-cc-canvas--state)
         (completion-ignore-case t)
         (choices
          (cl-loop for column in (plist-get (plist-get state :model) :columns)
                   append (cl-loop for ticket in (plist-get column :tickets)
                                   collect (cons (workbench-cc-canvas--ticket-label ticket column)
                                                 (plist-get ticket :key))))))
    (unless choices (user-error "No tickets on this board"))
    (let* ((answer (completing-read "Find ticket: " choices nil t))
           (key (cdr (assoc answer choices))))
      (when key (workbench-cc-canvas-select key)))))

(defun workbench-cc-canvas-stale ()
  "Jump between stale active tickets, starting with the oldest."
  (interactive)
  (let* ((state workbench-cc-canvas--state)
         (stale (plist-get (plist-get state :model) :stale-keys))
         (tail (member (plist-get state :selected) stale)))
    (unless stale (user-error "No stale tickets in the loaded queues"))
    (workbench-cc-canvas-select (or (cadr tail) (car stale)))))

(defun workbench-cc-canvas--insert-ticket (ticket name)
  "Insert the full TICKET in status NAME with explicit, user-activated actions."
  (let ((key (plist-get ticket :key))
        (updated (or (plist-get ticket :updated) "")))
    (insert (propertize key 'face 'font-lock-keyword-face)
            (propertize (concat "   /   " name) 'face 'shadow) "\n\n"
            (propertize (plist-get ticket :summary) 'face '(:weight bold :height 1.15))
            "\n\n" (propertize "Assignee   " 'face 'shadow)
            (or (plist-get ticket :assignee) "Unassigned") "\n"
            (propertize "Updated    " 'face 'shadow)
            (if (string-empty-p updated) "Unknown" updated) "\n\n")
    (insert-text-button "Open in Jira" 'follow-link t
                        'action (lambda (_) (workbench-cc--open-ticket key)))
    (insert "    ")
    (insert-text-button "Copy key" 'follow-link t
                        'action (lambda (_) (kill-new key) (message "Copied %s" key)))
    (insert "\n\n")))

(defun workbench-cc-canvas--insert-controls (model)
  "Insert full status messages and keyboard help for MODEL."
  (if-let* ((notice (plist-get model :notice)))
      (insert (string-join notice "\n") "\n\n")
    (when-let* ((warning (plist-get model :warning)))
      (insert (propertize warning 'face 'warning) "\n")
      (dolist (lane (plist-get model :columns))
        (when-let* ((reason (plist-get lane :error)))
          (insert (plist-get lane :name) "   " reason "\n")))
      (insert "\n")))
  (insert (propertize "Board controls\n\n" 'face 'bold))
  (when (plist-get model :embedded)
    (insert "The board counts all In Progress issues, including Feature parents.\n"
            "The delivery overview counts current workflow work only.\n\n"))
  (dolist (entry `(("Arrows or hjkl" "Move between cards")
                   ("- / + / 0" "Smaller cards / larger cards / fit the window")
                   ("Trackpad pinch" "Zoom the board without changing editor text")
                   ("Tab / Shift-Tab" "Move across all queues")
                   ("Page Up / Down" "Page through a queue")
                   ("Mouse wheel" "Scroll the queue under the pointer")
                   ("/ or C-s" "Find a key, summary, owner or status")
                   ("s" "Cycle stale tickets, oldest first")
                   ("i or I" "Read the full ticket and comments in Emacs")
                   ("RET or click" ,(if (plist-get model :embedded)
                                        "Read in Emacs. J opens Jira explicitly." "Open in Jira"))
                   ("?" "Show board controls")
                   ("r / R" "Redraw / fetch fresh data")
                   ("q" ,(if (plist-get model :embedded) "Return to workflows" "Close this window"))))
    (insert (propertize (format "%-19s" (car entry)) 'face 'font-lock-keyword-face)
            (cadr entry) "\n"))
  (insert "\n" (propertize (format "Active tickets go stale after %s without an update."
                                   (workbench-cc-canvas--threshold model))
                            'face 'shadow) "\n"))

(defun workbench-cc-canvas-info ()
  "Read the selected ticket in Emacs. Keep the board as the return point."
  (interactive)
  (let* ((state workbench-cc-canvas--state)
         (key (plist-get state :selected)))
    (cond ((not key) (workbench-cc-canvas-help))
          ((plist-get (plist-get state :model) :embedded) (workbench-delivery-inspect))
          (t (workbench-delivery-read-board-ticket key)))))

(defun workbench-cc-canvas-help ()
  "Show card summary, status messages and controls in a native window."
  (interactive)
  (let* ((state workbench-cc-canvas--state)
         (model (plist-get state :model))
         (pos (workbench-cc-canvas--position model (plist-get state :selected)))
         (column (and pos (nth (car pos) (plist-get model :columns))))
         (ticket (and pos (nth (cdr pos) (plist-get column :tickets))))
         (help-window-select t))
    (with-help-window "*Jira board help*"
      (with-current-buffer standard-output
        (setq-local word-wrap t truncate-lines nil truncate-partial-width-windows nil
                    line-prefix "  " wrap-prefix "  ")
        (insert "\n")
        (when ticket (workbench-cc-canvas--insert-ticket ticket (plist-get column :name)))
        (workbench-cc-canvas--insert-controls model)))))

(defun workbench-cc-canvas--page (direction &optional lane step)
  "Scroll LANE or the selected queue in DIRECTION by STEP cards or a page."
  (let* ((state workbench-cc-canvas--state)
         (model (plist-get state :model))
         (layout (plist-get state :layout))
         (pos (workbench-cc-canvas--position model (plist-get state :selected)))
         (lane (or lane (and pos (seq-find (lambda (c) (= (plist-get c :index) (car pos)))
                                          (plist-get layout :columns))))))
    (when (and lane (plist-get lane :more))
      (let* ((index (plist-get lane :index))
             (tickets (plist-get (nth index (plist-get model :columns)) :tickets))
             (slots (plist-get lane :slots))
             (start (plist-get lane :offset))
             (delta (* direction (or step slots)))
             (offset (max 0 (min (+ start delta) (- (length tickets) slots))))
             (row (if (and pos (= index (car pos))) (cdr pos) start))
             ;; Clamp the row separately.  A short last page must still select
             ;; the last ticket, even when the visible pages overlap.
             (ticket (nth (max 0 (min (+ row delta) (1- (length tickets)))) tickets)))
        (unless (and step (= offset start))
          (workbench-cc-canvas-select (plist-get ticket :key) (cons index offset)))))))

(defun workbench-cc-canvas-page-up ()
  "Show the preceding page of tickets."
  (interactive)
  (workbench-cc-canvas--page -1))

(defun workbench-cc-canvas-page-down ()
  "Show the following page of tickets."
  (interactive)
  (workbench-cc-canvas--page 1))

(defun workbench-cc-canvas--pointer (event)
  "Return device coordinates inside this board for mouse EVENT."
  (when-let* ((xy (posn-object-x-y (event-start event)))
              ((and (integerp (car xy)) (integerp (cdr xy))))
              (k (plist-get (plist-get workbench-cc-canvas--state :layout) :k)))
    (cons (* k (car xy)) (* k (cdr xy)))))

(defun workbench-cc-canvas-wheel (event)
  "Scroll the queue under wheel EVENT without opening a ticket."
  (interactive "e")
  (when-let* ((xy (workbench-cc-canvas--pointer event))
              (layout (plist-get workbench-cc-canvas--state :layout))
              (lane (seq-find (lambda (col)
                                (workbench-cc-canvas--inside-p (plist-get col :rect)
                                                               (car xy) (cdr xy)))
                              (plist-get layout :columns))))
    (workbench-cc-canvas--page (if (memq (event-basic-type event) '(wheel-up mouse-4))
                                   -1 1)
                               lane 1)))

(defun workbench-cc-canvas-click (event)
  "Open a card, page a queue or adjust the board size at EVENT."
  (interactive "e")
  (let* ((posn (event-start event))
         (window (posn-window posn)))
    (when (window-live-p window) (select-window window))
    (let* ((point (posn-point posn))
           (step (and (integerp point) (get-text-property point 'workbench-cc-zoom-step)))
           (layout (plist-get workbench-cc-canvas--state :layout))
           (xy (workbench-cc-canvas--pointer event)))
      (cond
       (step (workbench-cc-canvas--zoom step))
       ((null xy) (mouse-set-point event))
       (t
        (let* ((x (car xy)) (y (cdr xy))
               (key (workbench-cc-canvas--card-at layout x y))
               (lane (seq-find (lambda (col)
                                 (workbench-cc-canvas--inside-p (plist-get col :more) x y))
                               (plist-get layout :columns))))
          (cond
           (key (workbench-cc-canvas-select key)
                (if (plist-get (plist-get workbench-cc-canvas--state :model) :embedded)
                    (workbench-delivery-inspect)
                  (workbench-cc--open-ticket key)))
           (lane
            (let* ((rect (plist-get lane :more))
                   (left (< x (+ (car rect) (/ (nth 2 rect) 2))))
                   (back (and (> (plist-get lane :offset) 0)
                              (or left (= (plist-get lane :offset) (plist-get lane :hidden))))))
              (workbench-cc-canvas--page (if back -1 1) lane))))))))))

(defun workbench-cc-canvas--binding (command)
  "Let other views handle the key unless COMMAND applies to a visible board."
  (cond ((workbench-cc-canvas-active-p) command)
        ((and (eq command #'workbench-cc-canvas-info) (equal workbench/profile "work"))
         #'workbench-cc--inspect-ticket-at-point)))

(defun workbench-cc-canvas-bind-keys (bind)
  "Call BIND with each board-only key and a dynamically filtered command."
  (cl-flet ((keys (command &rest bindings)
              (dolist (key bindings)
                (funcall bind (if (stringp key) (kbd key) key)
                         (list 'menu-item "" command :filter #'workbench-cc-canvas--binding)))))
    (keys #'workbench-cc-canvas-find "/" "C-s")
    (keys #'workbench-cc-canvas-zoom-out "-" "s--" "C--" "C-x C--")
    (keys #'workbench-cc-canvas-zoom-in "+" "=" "s-+" "s-=" "C-+" "C-=" "C-x C-+" "C-x C-=")
    (keys #'workbench-cc-canvas-fit "0" "s-0" "C-0" "C-x C-0")
    (keys #'workbench-cc-canvas-pinch [pinch])
    ;; Doom's Evil Snipe takes precedence over normal state maps.
    (keys #'workbench-cc-canvas-stale "s" [remap evil-snipe-s])
    (keys #'workbench-cc-canvas-info "i" "I")
    (keys #'workbench-cc-canvas-help "?")
    (keys #'workbench-cc-canvas-page-up [prior])
    (keys #'workbench-cc-canvas-page-down [next])
    (keys #'workbench-cc-canvas-wheel [wheel-up] [wheel-down] [mouse-4] [mouse-5])
    (keys #'workbench-cc-canvas-click [mouse-1])))

(provide 'workbench-command-centre-canvas)
;;; workflows/command-centre-canvas.el ends here
