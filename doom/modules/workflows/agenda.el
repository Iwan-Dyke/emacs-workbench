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
(declare-function evil-normalize-keymaps "ext:evil-core")
(declare-function safe-persp-name "ext:persp-mode")
(defvar workbench-action-local-entries)
(defvar evil-normal-state-cursor)

(defconst workbench-agenda--buffer "*Work Agenda*")
(defvar-local workbench-agenda--grant nil)
(defvar-local workbench-agenda--org nil)
(defvar-local workbench-agenda--job nil)
(defvar-local workbench-agenda--saving nil)
(defvar-local workbench-agenda--review nil)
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
(defvar workbench-agenda-mode-map (make-sparse-keymap))
(defvar workbench-agenda-review-map (make-sparse-keymap))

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

(defun workbench-agenda--actions ()
  (workbench-agenda-commands (plist-get (workbench-agenda--row) :status)
                             (plist-get workbench-agenda--snapshot :note_limit)))

(defun workbench-agenda--writable ()
  (and workbench-agenda--snapshot (not workbench-agenda--job) (not workbench-agenda--error)
       (not workbench-agenda--review)))

(defun workbench-agenda--summary ()
  (cond (workbench-agenda--saving
         (pcase workbench-agenda--saving
           ("pull" "Pulling KNOT…") ("preview" "Checking local changes…")
           ("push" "Pushing reviewed changes…") (_ "Saving decision to KNOT…")))
        (workbench-agenda--job "Reading local KNOT…")
        (workbench-agenda--error workbench-agenda--error)
        (workbench-agenda--checked
         (concat (or (workbench-agenda-sync-status workbench-agenda--notice)
                     workbench-agenda--notice (format-time-string "%A %e %B"))
                 (format-time-string "   ·   Local KNOT  %H:%M" workbench-agenda--checked)))
        (t "KNOT not loaded")))

(defun workbench-agenda--empty ()
  (cond ((or (not workbench-agenda--snapshot) workbench-agenda--error) (workbench-agenda--summary))
        ((not (plist-get workbench-agenda--snapshot :items))
         "No tasks published yet. Refresh after adding a source-backed task.")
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
          :row (workbench-agenda--row) :rows workbench-agenda--rows :actions (workbench-agenda--actions)
          :index workbench-agenda--index :start workbench-agenda--start
          :verified (and workbench-agenda--snapshot t)
          :focus (cl-count-if (lambda (item) (and (equal (plist-get item :status) "open")
                                                  (equal (plist-get item :priority) "focus"))) items)
          :empty (workbench-agenda--empty) :writable (workbench-agenda--writable)
          :sync (plist-get workbench-agenda--snapshot :sync_available)
          :message (workbench-agenda--summary)
          :warning (or workbench-agenda--error
                       (memq workbench-agenda--notice
                             '(sync-dirty sync-changed sync-setup sync-unsupported))))))

(defun workbench-agenda--changed (_window)
  (unless (or workbench-agenda--detail workbench-agenda--review)
    (or (not (equal workbench-agenda--height (workbench-agenda-height)))
        (workbench-panel--changed nil))))

(defun workbench-agenda--entries (model)
  "Offer only the decisions currently possible in command search."
  (let* ((item (plist-get model :row))
         (choices (and (plist-get model :writable) (plist-get model :actions))))
    (append
     (seq-filter (lambda (entry) (assoc (car entry) choices))
                 '(("1" workbench-agenda-focus "Move action into Focus" "priority now")
                   ("2" workbench-agenda-queue "Move action to Next" "priority")
                   ("3" workbench-agenda-later "Save action for Later" "priority")
                   ("a" workbench-agenda-accept "Accept suggestion into Next")
                   ("x" workbench-agenda-complete "Complete task" "done tick completion note how")
                   ("d" workbench-agenda-dismiss "Dismiss task")
                   ("u" workbench-agenda-reopen "Reopen task")))
     (when item '(("i" workbench-agenda-details "Toggle source evidence" "source details" "RET")
                  ("j" workbench-agenda-next "Next action")
                  ("k" workbench-agenda-previous "Previous action")
                  ("g g" workbench-agenda-first "First action in the list")
                  ("G" workbench-agenda-last "Last action in the list")))
     (when (plist-get model :searchable)
       '(("/" workbench-agenda-find "Find a task" "search list page")))
     (when (and (plist-get model :sync) (plist-get model :writable))
       '(("p" workbench-agenda-pull "Pull work KNOT changes" "sync fast forward")
         ("P" workbench-agenda-push "Review work KNOT push" "sync publish")))
     '(("l" workbench-agenda-next-list "Next list" "review done dismissed" "TAB")
       ("h" workbench-agenda-previous-list "Previous list" "open" "<backtab>")
       ("o" workbench-agenda-org "Open scheduled Today and Jira" "org")
       ("r" workbench-agenda-refresh "Refresh Work Agenda")
       ("q" workbench-agenda-back "Go back")))))

(defun workbench-agenda--draw ()
  "Render cached data only. Keep the complete passage available as native text."
  (let ((inhibit-read-only t)
        (map (if workbench-agenda--review workbench-agenda-review-map workbench-agenda-mode-map))
        (model (workbench-agenda--model))
        (dispatch #'workbench-agenda--dispatch))
    (unless (eq (current-local-map) map)
      (use-local-map map)
      (when (fboundp 'evil-normalize-keymaps) (evil-normalize-keymaps)))
    (setq-local workbench-action-local-entries
                (if workbench-agenda--review
                    '(("P" workbench-agenda-push "Confirm reviewed push")
                      ("q" workbench-agenda-back "Cancel push"))
                  (workbench-agenda--entries model))
                workbench-agenda--height (workbench-agenda-height))
    (erase-buffer)
    (setq workbench-agenda--layout
          (unless (or workbench-agenda--detail workbench-agenda--review)
            (workbench-agenda-canvas model dispatch)))
    (cond
     (workbench-agenda--review
      (workbench-panel-clear)
      (workbench-agenda-push-review workbench-agenda--review dispatch))
     (workbench-agenda--detail
      (workbench-panel-clear)
      (workbench-agenda-evidence model dispatch))
     (workbench-agenda--layout
      (setq workbench-agenda--start (plist-get workbench-agenda--layout :start))
      (goto-char (point-min)))
     (t (workbench-agenda-text model dispatch)))
    (set-buffer-modified-p nil)
    (when (or workbench-agenda--layout workbench-agenda--detail workbench-agenda--review)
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
        workbench-agenda--tile nil workbench-agenda--review nil
        workbench-agenda--error "Check your work KNOT grant, then refresh"))

(defun workbench-agenda--failure (reply writing)
  "Describe a failed operation without displaying subprocess diagnostics."
  (concat (when workbench-agenda--snapshot "Stale · ")
          (pcase reply
            ('conflict "Changed in KNOT · r to reload before editing")
            ('checklist "Check the Work Agenda decisions note in KNOT")
            ('evidence "Task evidence failed validation · check the source")
            ('task-contract "Update KNOT to a release with knot.tasks/1, then refresh")
            ((guard (equal writing "pull")) "Pull unconfirmed · check KNOT, then r to reload")
            ((guard (equal writing "push")) "Push unconfirmed · r to reload, P to review pending commits")
            ((guard (equal writing "preview")) "Push preview unavailable · check KNOT and press r")
            ((guard writing) "Save unconfirmed · r to check KNOT")
            ('limit "Agenda too large · check KNOT")
            (_ "KNOT unavailable · check setup and press r"))))

(defun workbench-agenda--receive (job reply &optional notice)
  "Never let a late response replace newer evidence or decisions."
  (when (and (eq job workbench-agenda--job) (derived-mode-p 'workbench-agenda-mode))
    (let* ((writing workbench-agenda--saving)
           (sync (member writing '("pull" "preview" "push")))
           (keep (plist-get (workbench-agenda--row) :id))
           (reload (or (and (equal writing "pull") (eq reply 'sync-pulled))
                       (and (equal writing "push") (eq reply 'sync-pushed)))))
      (setq workbench-agenda--job nil workbench-agenda--saving nil)
      (cond
       ((eq reply 'revoked) (workbench-agenda--forget))
       (reload (workbench-agenda--request nil reply))
       ((and (equal writing "preview") (consp reply)
             (equal (plist-get reply :state) "sync_review"))
        (setq workbench-agenda--review reply))
       ((and sync (memq reply '(sync-dirty sync-clean sync-changed sync-setup sync-unsupported)))
        (setq workbench-agenda--notice reply))
       ((and (not sync) (consp reply) (plist-member reply :items))
        (setq workbench-agenda--snapshot reply workbench-agenda--error nil
              workbench-agenda--notice
              (or notice (and writing (workbench-agenda-confirmation
                                       writing (plist-get reply :sync_available))))
              workbench-agenda--checked (current-time))
        (workbench-agenda--project keep))
       (t (setq workbench-agenda--error (workbench-agenda--failure reply writing))))
      (unless reload
        (workbench-agenda--draw)
        (workbench-agenda--publish)))))

(defun workbench-agenda--request (&optional update notice)
  (when workbench-agenda--saving (user-error "Wait for the current KNOT operation"))
  (let ((grant (workbench-agenda-grant))
        (buffer (current-buffer))
        (job (make-symbol "agenda")))
    (when workbench-agenda--job (workbench-async-cancel workbench-agenda--job))
    (setq workbench-agenda--job nil workbench-agenda--review nil)
    (unless (and grant (or (and (not update) (not workbench-agenda--grant))
                           (equal grant workbench-agenda--grant)))
      (workbench-agenda--forget)
      (workbench-agenda--draw)
      (when update (user-error "The work KNOT grant changed. Refresh first")))
    (when grant
      (setq workbench-agenda--grant grant workbench-agenda--job job
            workbench-agenda--saving (or (plist-get update :command) (plist-get update :sync)))
      (workbench-agenda--draw)
      (condition-case nil
          (workbench-agenda-request
           grant job update
           (lambda (reply)
             (when (buffer-live-p buffer)
               (with-current-buffer buffer (workbench-agenda--receive job reply notice)))))
        (error (workbench-agenda--receive job nil))))))

(defun workbench-agenda-refresh ()
  "Read the latest verified KNOT tasks."
  (interactive)
  (workbench-agenda--request))

(defun workbench-agenda--sync (operation)
  (unless (workbench-agenda--writable) (user-error "Wait for a successful local KNOT refresh"))
  (unless (plist-get workbench-agenda--snapshot :sync_available)
    (user-error "Update KNOT for Pull and Push, then refresh"))
  (workbench-agenda--request (list :sync operation)))

(defun workbench-agenda-pull ()
  "Fast-forward the configured work dataset only when its checkout is clean."
  (interactive)
  (workbench-agenda--sync "pull"))

(defun workbench-agenda-push ()
  "Review all work KNOT changes locally. Only confirm a still-visible proposal."
  (interactive)
  (if-let* ((review workbench-agenda--review))
      (let ((confirmed (yes-or-no-p
                        (concat (workbench-agenda-push-summary review) "  ·  Push to work KNOT? "))))
        (unless (eq review workbench-agenda--review)
          (user-error "The push preview changed. Review it again"))
        (if confirmed
            (workbench-agenda--request (list :sync "push" :token (plist-get review :token)))
          (workbench-agenda-back)))
    (workbench-agenda--sync "preview")))

(defun workbench-agenda--read-completion (limit)
  "Ask how the action was completed. Empty input skips the note, C-g cancels."
  (let* ((history-add-new-input nil) (message-log-max nil)
         (text (string-trim (substring-no-properties
                             (read-string "How did you complete it?  Optional · RET save · C-g cancel  "
                                          nil t)))))
    (unless (string-empty-p text)
      (unless (workbench-agenda-note-p text limit)
        (user-error "Use one line of up to %d characters. Task still open" limit))
      text)))

(defun workbench-agenda--decide (command)
  "Submit a single decision against the evidence currently on screen."
  (let* ((snapshot workbench-agenda--snapshot)
         (row (or (workbench-agenda--row) (user-error "Select an action first")))
         (status (plist-get row :status))
         (limit (plist-get snapshot :note_limit)) note)
    (unless (workbench-agenda--writable) (user-error "Wait for a successful KNOT refresh"))
    (unless (seq-some (lambda (item) (eq (nth 2 item) command)) (workbench-agenda--actions))
      (user-error "Use the actions shown for %s" (capitalize status)))
    (when (or (not (eq command 'dismiss)) (y-or-n-p "Move this action to Dismissed? "))
      (when (and (eq command 'complete) limit)
        (setq note (workbench-agenda--read-completion limit)))
      (unless (and (eq snapshot workbench-agenda--snapshot)
                   (eq row (workbench-agenda--row)) (workbench-agenda--writable))
        (user-error "Agenda changed. Check the selected action first"))
      (workbench-agenda--request
       (append (list :id (plist-get row :id) :command (symbol-name command)
                     :revision (plist-get row :revision) :expected (plist-get snapshot :expected))
               (when note (list :completion_note note)))))))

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
  (cond (workbench-agenda--review
         (setq workbench-agenda--review nil)
         (workbench-agenda--draw))
        (workbench-agenda--detail (workbench-agenda-details))
        (t (workbench-workspace-leave-view 'agenda))))

(defun workbench-agenda--dispatch (action)
  "Route image and text targets through the same commands as the keyboard."
  (pcase action
    ('back (workbench-agenda-back))
    ('org (workbench-agenda-org))
    ('refresh (workbench-agenda-refresh))
    ('pull (workbench-agenda-pull))
    ('push (workbench-agenda-push))
    ('find (workbench-agenda-find))
    ('details (workbench-agenda-details))
    ((pred stringp) (workbench-agenda--list action))
    (`(,kind . ,id)
     (when-let* ((index (cl-position id workbench-agenda--rows
                                     :key (lambda (item) (plist-get item :id)) :test #'equal)))
       (cond ((eq kind 'check)
              (workbench-agenda--select index)
              (workbench-agenda-complete))
             ((= index workbench-agenda--index) (workbench-agenda-details))
             (t (workbench-agenda--select index)))))
    (_ (workbench-agenda--decide action))))

(workbench-view-bind-keys
 workbench-agenda-review-map
 '((("q" "C-g" "<escape>") workbench-agenda-back)
   ("P" workbench-agenda-push) ("?" workbench/find-action)
   (("j" "<down>") scroll-up-line) (("k" "<up>") scroll-down-line)
   ("g g" beginning-of-buffer) ("G" end-of-buffer)))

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
   ("p" workbench-agenda-pull) ("P" workbench-agenda-push)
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
    (user-error "Wait for the KNOT operation before closing Agenda")))

(add-hook 'persp-before-kill-functions #'workbench-agenda--guard-close)

(defun workbench-agenda--on-display (window)
  "Refresh on a return visit, without running a background monitor."
  (when (eq (window-buffer window) (current-buffer))
    (cond
     ((and workbench-agenda--grant (not (equal workbench-agenda--grant (workbench-agenda-grant))))
      (workbench-agenda--forget)
      (workbench-agenda--draw))
     ((and (not workbench-agenda--job) (not workbench-agenda--review) workbench-agenda--checked
           (> (float-time (time-since workbench-agenda--checked)) 30))
      (workbench-agenda-refresh)))))

(define-derived-mode workbench-agenda-mode special-mode "Work Agenda"
  "Prioritise KNOT tasks. Press i for evidence and ? for commands."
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
  "Show KNOT tasks in the work daemon, keeping ORG as the Today command."
  (unless (and (equal (default-value 'workbench/profile) "work") (equal workbench/profile "work"))
    (user-error "KNOT tasks require the work profile"))
  (let ((buffer (workbench-view-buffer workbench-agenda--buffer 'workbench-agenda-mode)))
    (switch-to-buffer buffer)
    (unless (derived-mode-p 'workbench-agenda-mode) (workbench-agenda-mode))
    (setq workbench-agenda--org org)
    (unless workbench-agenda--job (workbench-agenda-refresh))))

(provide 'workbench-agenda)
;;; agenda.el ends here
