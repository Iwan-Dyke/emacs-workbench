;;; agenda.el --- Work Agenda selection, commands and request ownership -*- lexical-binding: t; -*-

(require 'workbench-agenda-data
         (expand-file-name "agenda-data" (file-name-directory (macroexp-file-name))))
(require 'workbench-agenda-canvas
         (expand-file-name "agenda-canvas" (file-name-directory (macroexp-file-name))))
(require 'workbench-agenda-text
         (expand-file-name "agenda-text" (file-name-directory (macroexp-file-name))))
(declare-function workbench-workspace-leave-view "../tools/workspace-navigation")
(declare-function workbench-workspace-name "../system/workspace-registry")
(declare-function workbench-workspace-notify "../system/workspace-registry")
(declare-function workbench/find-action "../system/action-search")
(declare-function safe-persp-name "ext:persp-mode")
(defvar workbench-action-local-entries)
(defvar evil-normal-state-cursor)

(defconst workbench-agenda--buffer "*Work Agenda*")
(defvar-local workbench-agenda--grant nil)
(defvar-local workbench-agenda--org nil)
(defvar-local workbench-agenda--job nil)
(defvar-local workbench-agenda--saving nil)
(defvar-local workbench-agenda--snapshot nil)
(defvar-local workbench-agenda--tile nil)
(defvar-local workbench-agenda--checked nil)
(defvar-local workbench-agenda--error nil)
(defvar-local workbench-agenda--notice nil)
(defvar-local workbench-agenda--section "open")
(defvar-local workbench-agenda--rows nil)
(defvar-local workbench-agenda--index 0)
(defvar-local workbench-agenda--detail nil)
(defvar-local workbench-agenda--layout nil)
(defvar-local workbench-agenda--start 0)
(defvar-local workbench-agenda--height nil)

(defun workbench-agenda-cached-status (grant)
  "Read counts only for the same configured GRANT. Do no path or file checks."
  (when-let* ((buffer (get-buffer workbench-agenda--buffer))
              (tile (buffer-local-value 'workbench-agenda--tile buffer))
              ((equal (car tile) grant)))
    (cdr tile)))

(defun workbench-agenda--publish ()
  "Send only counts to Home, never notebook contents."
  (setq workbench-agenda--tile
        (when workbench-agenda--grant
          (cons (copy-tree (assoc "work" (default-value 'workbench-knot-profiles)))
                (if workbench-agenda--error "Refresh needed"
                  (let ((tabs (workbench-agenda-tabs (plist-get workbench-agenda--snapshot :items))))
                    (format "%d open · %d review" (caddr (car tabs)) (caddr (cadr tabs))))))))
  (when (fboundp 'workbench-workspace-notify) (workbench-workspace-notify)))

(defun workbench-agenda--row ()
  (nth workbench-agenda--index workbench-agenda--rows))

(defun workbench-agenda--writable ()
  (and workbench-agenda--snapshot (not workbench-agenda--job) (not workbench-agenda--error)))

(defun workbench-agenda--summary ()
  (cond (workbench-agenda--saving "Saving decision to KNOT…")
        (workbench-agenda--job "Reading local KNOT…")
        (workbench-agenda--error workbench-agenda--error)
        (workbench-agenda--checked
         (concat (or workbench-agenda--notice (format-time-string "%A %e %B"))
                 (format-time-string "   ·   Local KNOT  %H:%M" workbench-agenda--checked)))
        (t "KNOT not loaded")))

(defun workbench-agenda--empty ()
  (cond ((or (not workbench-agenda--snapshot) workbench-agenda--error) (workbench-agenda--summary))
        ((not (plist-get workbench-agenda--snapshot :items))
         "No notebook actions published yet. Refresh after the next supervised import.")
        ((equal workbench-agenda--section "review") "No actions waiting for your judgement.")
        ((equal workbench-agenda--section "open")
         (if (seq-some (lambda (row) (equal (plist-get row :status) "review"))
                       (plist-get workbench-agenda--snapshot :items))
             "Nothing open. Press l to check suggestions in Review."
           "No open actions."))
        ((equal workbench-agenda--section "done") "Completed actions will appear here.")
        (t "Nothing dismissed.")))

(defun workbench-agenda--model ()
  (let ((items (plist-get workbench-agenda--snapshot :items)))
    (list :tabs (workbench-agenda-tabs items) :section workbench-agenda--section
          :searchable (and items t)
          :row (workbench-agenda--row) :rows workbench-agenda--rows
          :index workbench-agenda--index :start workbench-agenda--start
          :verified (and workbench-agenda--snapshot t)
          :focus (cl-count-if (lambda (item) (and (equal (plist-get item :status) "open")
                                                  (equal (plist-get item :priority) "focus"))) items)
          :empty (workbench-agenda--empty) :writable (workbench-agenda--writable)
          :message (workbench-agenda--summary) :warning workbench-agenda--error)))

(defun workbench-agenda--changed (_window)
  (unless workbench-agenda--detail
    (or (not (equal workbench-agenda--height (workbench-agenda-height)))
        (workbench-panel--changed nil))))

(defun workbench-agenda--entries (model)
  "Offer only the decisions currently possible in command search."
  (let* ((item (plist-get model :row))
         (choices (and item (plist-get model :writable)
                       (workbench-agenda-commands (plist-get item :status)))))
    (append
     (seq-filter (lambda (entry) (assoc (car entry) choices))
                 '(("1" workbench-agenda-focus "Move action into Focus" "priority now")
                   ("2" workbench-agenda-queue "Move action to Next" "priority")
                   ("3" workbench-agenda-later "Save action for Later" "priority")
                   ("a" workbench-agenda-accept "Accept suggestion into Next")
                   ("x" workbench-agenda-complete "Complete notebook action" "done tick")
                   ("d" workbench-agenda-dismiss "Dismiss notebook action")
                   ("u" workbench-agenda-reopen "Reopen notebook action")))
     (when item '(("i" workbench-agenda-details "Toggle notebook evidence" "source details" "RET")
                  ("j" workbench-agenda-next "Next action")
                  ("k" workbench-agenda-previous "Previous action")
                  ("g g" workbench-agenda-first "First action in the list")
                  ("G" workbench-agenda-last "Last action in the list")))
     (when (plist-get model :searchable)
       '(("/" workbench-agenda-find "Find a notebook action" "search list page")))
     '(("l" workbench-agenda-next-list "Next list" "review done dismissed" "TAB")
       ("h" workbench-agenda-previous-list "Previous list" "open" "<backtab>")
       ("o" workbench-agenda-org "Open scheduled Today and Jira" "org")
       ("r" workbench-agenda-refresh "Refresh Work Agenda")
       ("q" workbench-agenda-back "Go back")))))

(defun workbench-agenda--draw ()
  "Render cached data only. Keep the complete passage available as native text."
  (let ((inhibit-read-only t)
        (model (workbench-agenda--model))
        (dispatch #'workbench-agenda--dispatch))
    (setq-local workbench-action-local-entries (workbench-agenda--entries model)
                workbench-agenda--height (workbench-agenda-height))
    (erase-buffer)
    (setq workbench-agenda--layout
          (unless workbench-agenda--detail (workbench-agenda-canvas model dispatch)))
    (cond
     (workbench-agenda--detail
      (workbench-panel--set-margins)
      (setq workbench-panel--image nil workbench-panel--hits nil workbench-panel--layout nil)
      (workbench-agenda-evidence model dispatch))
     (workbench-agenda--layout
      (setq workbench-agenda--start (plist-get workbench-agenda--layout :start))
      (goto-char (point-min)))
     (t (workbench-agenda-text model dispatch)))
    (set-buffer-modified-p nil)
    (when (or workbench-agenda--layout workbench-agenda--detail)
      (dolist (window (get-buffer-window-list (current-buffer) nil t))
        (set-window-start window (point-min) t)
        (set-window-vscroll window 0)))))

(defun workbench-agenda--project (&optional keep)
  "Rebuild the visible section, following KEEP through a priority change."
  (setq workbench-agenda--rows
        (workbench-agenda-rows (plist-get workbench-agenda--snapshot :items)
                               workbench-agenda--section)
        workbench-agenda--index (workbench-agenda-position workbench-agenda--rows
                                                           keep workbench-agenda--index))
  (unless (and keep (equal keep (plist-get (workbench-agenda--row) :id)))
    (setq workbench-agenda--detail nil)))

(defun workbench-agenda--forget ()
  (setq workbench-agenda--snapshot nil workbench-agenda--rows nil
        workbench-agenda--detail nil workbench-agenda--index 0 workbench-agenda--start 0
        workbench-agenda--checked nil workbench-agenda--grant nil workbench-agenda--notice nil
        workbench-agenda--tile nil
        workbench-agenda--error "Check your work KNOT grant, then refresh"))

(defun workbench-agenda--failure (reply writing)
  "Describe a failed operation without displaying subprocess diagnostics."
  (concat (when workbench-agenda--snapshot "Stale · ")
          (pcase reply
            ('conflict "Changed in KNOT · r to reload before editing")
            ('checklist "Check the Work Agenda decisions note in KNOT")
            ('evidence "Notebook evidence failed validation · check the import")
            ((guard writing) "Save unconfirmed · r to check KNOT")
            ('limit "Agenda too large · check KNOT")
            (_ "KNOT unavailable · check setup and press r"))))

(defun workbench-agenda--receive (job reply)
  "Never let a late response replace newer evidence or decisions."
  (when (and (eq job workbench-agenda--job) (derived-mode-p 'workbench-agenda-mode))
    (let ((writing workbench-agenda--saving)
          (keep (plist-get (workbench-agenda--row) :id)))
      (setq workbench-agenda--job nil workbench-agenda--saving nil)
      (cond
       ((eq reply 'revoked) (workbench-agenda--forget))
       ((consp reply)
        (setq workbench-agenda--snapshot reply workbench-agenda--error nil
              workbench-agenda--notice (and writing (workbench-agenda-confirmation writing))
              workbench-agenda--checked (current-time))
        (workbench-agenda--project keep))
       (t (setq workbench-agenda--error (workbench-agenda--failure reply writing))))
      (workbench-agenda--draw)
      (workbench-agenda--publish))))

(defun workbench-agenda--request (&optional update)
  (when workbench-agenda--saving (user-error "Waiting for KNOT to confirm the decision"))
  (let ((grant (workbench-agenda-grant))
        (buffer (current-buffer))
        (job (make-symbol "agenda")))
    (when workbench-agenda--job (workbench-async-cancel workbench-agenda--job))
    (setq workbench-agenda--job nil)
    (unless (and grant (or (and (not update) (not workbench-agenda--grant))
                           (equal grant workbench-agenda--grant)))
      (workbench-agenda--forget)
      (workbench-agenda--draw)
      (when update (user-error "The work KNOT grant changed. Refresh first")))
    (when grant
      (setq workbench-agenda--grant grant workbench-agenda--job job
            workbench-agenda--saving (plist-get update :command))
      (workbench-agenda--draw)
      (condition-case nil
          (workbench-agenda-request
           grant job update
           (lambda (reply)
             (when (buffer-live-p buffer)
               (with-current-buffer buffer (workbench-agenda--receive job reply)))))
        (error (workbench-agenda--receive job nil))))))

(defun workbench-agenda-refresh ()
  "Read the latest verified notebook actions."
  (interactive)
  (workbench-agenda--request))

(defun workbench-agenda--decide (command)
  "Submit a single decision against the evidence currently on screen."
  (let* ((snapshot workbench-agenda--snapshot)
         (row (or (workbench-agenda--row) (user-error "Select an action first")))
         (status (plist-get row :status)))
    (unless (workbench-agenda--writable) (user-error "Wait for a successful KNOT refresh"))
    (unless (seq-some (lambda (item) (eq (nth 2 item) command)) (workbench-agenda-commands status))
      (user-error "Use the actions shown for %s" (capitalize status)))
    (when (or (not (eq command 'dismiss)) (y-or-n-p "Move this action to Dismissed? "))
      (unless (and (eq snapshot workbench-agenda--snapshot)
                   (eq row (workbench-agenda--row)) (workbench-agenda--writable))
        (user-error "Agenda changed. Check the selected action first"))
      (workbench-agenda--request
       (list :id (plist-get row :id) :command (symbol-name command)
             :revision (plist-get row :revision)
             :expected (plist-get workbench-agenda--snapshot :expected))))))

(defun workbench-agenda--select (index)
  (let ((old workbench-agenda--index))
    (setq workbench-agenda--index (workbench-agenda-position workbench-agenda--rows nil index))
    (unless (or (= old workbench-agenda--index)
                (and workbench-agenda--layout (not workbench-agenda--notice)
                     (not (workbench-agenda--changed nil))
                     (workbench-agenda-canvas-move workbench-agenda--layout
                                                   (workbench-agenda--model) old)))
      (setq workbench-agenda--notice nil)
      (workbench-agenda--draw))))

(defun workbench-agenda--list (section &optional id)
  (setq workbench-agenda--section section workbench-agenda--index 0
        workbench-agenda--detail nil workbench-agenda--notice nil)
  (workbench-agenda--project id)
  (workbench-agenda--draw))

(defun workbench-agenda-find ()
  "Jump to a cached action across all four lists, without saving history."
  (interactive)
  (let* ((snapshot workbench-agenda--snapshot)
         (choices
          (cl-loop for row in (plist-get snapshot :items)
                   for status = (plist-get row :status)
                   for label = (if (equal status "open")
                                   (concat "Open · " (capitalize (plist-get row :priority)))
                                 (capitalize status))
                   collect (cons (string-join (list (plist-get row :title) label
                                                    (workbench-agenda-location row)) "    ")
                                 row)))
         (target (workbench-view-choose-private "Find action  " choices)))
    (unless (and target (eq snapshot workbench-agenda--snapshot))
      (user-error "Check the latest list and select the action again"))
    (workbench-agenda--list (plist-get target :status) (plist-get target :id))))

(defun workbench-agenda--cycle (delta)
  (let* ((keys (mapcar #'car workbench-agenda-sections))
         (i (cl-position workbench-agenda--section keys :test #'equal)))
    (workbench-agenda--list (nth (mod (+ i delta) (length keys)) keys))))

(defun workbench-agenda-next () (interactive) (workbench-agenda--select (1+ workbench-agenda--index)))
(defun workbench-agenda-previous () (interactive) (workbench-agenda--select (1- workbench-agenda--index)))
(defun workbench-agenda-first () (interactive) (workbench-agenda--select 0))
(defun workbench-agenda-last () (interactive) (workbench-agenda--select (length workbench-agenda--rows)))
(defun workbench-agenda-next-list () (interactive) (workbench-agenda--cycle 1))
(defun workbench-agenda-previous-list () (interactive) (workbench-agenda--cycle -1))
(defun workbench-agenda-focus () (interactive) (workbench-agenda--decide 'focus))
(defun workbench-agenda-queue () (interactive) (workbench-agenda--decide 'next))
(defun workbench-agenda-later () (interactive) (workbench-agenda--decide 'later))
(defun workbench-agenda-complete () (interactive) (workbench-agenda--decide 'complete))
(defun workbench-agenda-accept () (interactive) (workbench-agenda--decide 'accept))
(defun workbench-agenda-reopen () (interactive) (workbench-agenda--decide 'reopen))
(defun workbench-agenda-dismiss () (interactive) (workbench-agenda--decide 'dismiss))

(defun workbench-agenda-details ()
  (interactive)
  (when (workbench-agenda--row)
    (setq workbench-agenda--detail (not workbench-agenda--detail))
    (workbench-agenda--draw)))

(defun workbench-agenda-org ()
  "Visit the original Today agenda with its Jira, scheduling and Org commands."
  (interactive)
  (funcall workbench-agenda--org))

(defun workbench-agenda-back ()
  (interactive)
  (if workbench-agenda--detail (workbench-agenda-details)
    (workbench-workspace-leave-view 'agenda)))

(defun workbench-agenda--dispatch (action)
  "Route image and text targets through the same commands as the keyboard."
  (pcase action
    ('back (workbench-agenda-back))
    ('org (workbench-agenda-org))
    ('refresh (workbench-agenda-refresh))
    ('find (workbench-agenda-find))
    ('details (workbench-agenda-details))
    ((pred stringp) (workbench-agenda--list action))
    (`(,kind . ,id)
     (when-let* ((index (cl-position id workbench-agenda--rows
                                     :key (lambda (item) (plist-get item :id)) :test #'equal)))
       (cond ((eq kind 'check)
              (setq workbench-agenda--index index)
              (workbench-agenda-complete))
             ((= index workbench-agenda--index) (workbench-agenda-details))
             (t (workbench-agenda--select index)))))
    (_ (workbench-agenda--decide action))))

(defvar workbench-agenda-mode-map (make-sparse-keymap))
(workbench-view-bind-keys
 workbench-agenda-mode-map
 '((("j" "<down>" "<wheel-down>" "<mouse-5>") workbench-agenda-next)
   (("k" "<up>" "<wheel-up>" "<mouse-4>") workbench-agenda-previous)
   (("l" "<right>" "TAB" "<tab>") workbench-agenda-next-list)
   (("h" "<left>" "<backtab>") workbench-agenda-previous-list)
   ("g g" workbench-agenda-first) ("G" workbench-agenda-last)
   ("1" workbench-agenda-focus) ("2" workbench-agenda-queue) ("3" workbench-agenda-later)
   ("x" workbench-agenda-complete) ("u" workbench-agenda-reopen)
   ("a" workbench-agenda-accept) ("d" workbench-agenda-dismiss)
   (("i" "RET" "<return>") workbench-agenda-details)
   ("o" workbench-agenda-org) ("r" workbench-agenda-refresh)
   ("/" workbench-agenda-find)
   ("q" workbench-agenda-back) ("?" workbench/find-action))
 'workbench-agenda-mode)
(workbench-view-bind-keys workbench-agenda-mode-map workbench-panel-keys)

(defun workbench-agenda--release ()
  (when workbench-agenda--job (workbench-async-cancel workbench-agenda--job))
  (setq workbench-agenda--job nil)
  (workbench-agenda--forget))

(defun workbench-agenda--guard-close (persp)
  (when-let* ((buffer (get-buffer workbench-agenda--buffer))
              ((buffer-local-value 'workbench-agenda--saving buffer))
              ((equal (workbench-workspace-name 'agenda) (safe-persp-name persp))))
    (user-error "Wait for KNOT to confirm the decision before closing Agenda")))

(add-hook 'persp-before-kill-functions #'workbench-agenda--guard-close)

(defun workbench-agenda--on-display (window)
  "Refresh on a return visit, without running a background monitor."
  (when (eq (window-buffer window) (current-buffer))
    (cond
     ((and workbench-agenda--grant (not (equal workbench-agenda--grant (workbench-agenda-grant))))
      (workbench-agenda--forget)
      (workbench-agenda--draw))
     ((and (not workbench-agenda--job) workbench-agenda--checked
           (> (float-time (time-since workbench-agenda--checked)) 30))
      (workbench-agenda-refresh)))))

(define-derived-mode workbench-agenda-mode special-mode "Work Agenda"
  "Prioritise notebook actions. Press i for evidence and ? for commands."
  (buffer-disable-undo)
  (setq-local hl-line-range-function #'workbench-view-empty-range
              cursor-type nil evil-normal-state-cursor '(nil) truncate-lines nil
              word-wrap t truncate-partial-width-windows nil line-spacing nil
              default-directory (expand-file-name "~/"))
  (add-hook 'kill-buffer-query-functions (lambda () (not workbench-agenda--saving)) nil t)
  (add-hook 'kill-buffer-hook #'workbench-agenda--release nil t)
  (add-hook 'change-major-mode-hook #'workbench-agenda--release nil t)
  (add-hook 'window-buffer-change-functions #'workbench-agenda--on-display nil t)
  (workbench-canvas-watch #'workbench-agenda--draw #'workbench-agenda--changed))

(defun workbench-agenda-open (org)
  "Show notebook actions in the work daemon, keeping ORG as the Today command."
  (unless (and (equal (default-value 'workbench/profile) "work") (equal workbench/profile "work"))
    (user-error "Notebook actions require the work profile"))
  (let ((buffer (workbench-view-buffer workbench-agenda--buffer 'workbench-agenda-mode)))
    (switch-to-buffer buffer)
    (unless (derived-mode-p 'workbench-agenda-mode) (workbench-agenda-mode))
    (setq workbench-agenda--org org)
    (unless workbench-agenda--job (workbench-agenda-refresh))))

(provide 'workbench-agenda)
;;; agenda.el ends here
