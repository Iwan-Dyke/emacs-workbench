;;; system/workspace-registry.el --- Profile workspace destinations -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'subr-x)
(defvar workbench/profile)
(defvar workbench/valid-profiles)
(defvar workbench--workspace-destinations nil
  "Ordered alist from stable ID to workspace metadata and lifecycle markers.")
(defvar workbench-workspace-change-hook nil
  "Refresh visible catalogues after registration or a lifecycle change.")
(defvar workbench-workspace-registration-hook nil
  "Refresh bindings when a definition changes, independent of session activity.")

(defun workbench-workspace-notify ()
  "Publish a change to the existing workspace catalogue."
  (run-hooks 'workbench-workspace-change-hook))

(cl-defun workbench-register-workspace
    (id &key (name (symbol-name id)) label description icon command
        (profiles workbench/valid-profiles) key keywords status close)
  "Register ID for PROFILES.  NAME reserves a Doom workspace even when closed.
LABEL, DESCRIPTION, ICON and optional one-letter KEY describe its Home tile.
KEYWORDS is optional plain text for the action finder.
COMMAND is a function of no arguments called inside the new workspace.
Optional STATUS returns a short string from memory only.  Optional CLOSE
releases resources owned by the workspace, never the user's editing buffers.
Registration is safe before packages load and never runs those functions."
  (unless (and id (symbolp id) (not (keywordp id))
               (cl-every (lambda (s) (and (stringp s) (not (string-blank-p s))
                                          (not (string-match-p "[[:cntrl:]]" s))))
                         (list name label description (if (symbolp icon) (symbol-name icon) icon)))
               (not (member name '("Home" "nil"))) (or (null keywords) (stringp keywords))
               (or (and icon (symbolp icon)) (stringp icon))
               (or (and command (symbolp command)) (functionp command))
               (cl-every (lambda (fn) (or (symbolp fn) (functionp fn))) (list status close))
               (consp profiles) (cl-every (lambda (p) (member p workbench/valid-profiles)) profiles)
               (or (null key) (and (stringp key) (string-match-p "\\`[A-Za-z]\\'" key)
                                   (not (member key '("h" "j" "k" "l" "g" "G" "q" "x" "R"))))))
    (error "Invalid Workbench workspace registration for %s" id))
  (dolist (other workbench--workspace-destinations)
    (let ((spec (cdr other)))
      (when (and (not (eq (car other) id))
                 (or (equal name (plist-get spec :name))
                     (equal name (plist-get spec :live-name))
                     (and key (equal key (plist-get spec :key))
                          (cl-intersection profiles (plist-get spec :profiles) :test #'equal))))
        (error "Workspace name or shortcut is already registered for %s" (car other)))))
  (let* ((cell (assq id workbench--workspace-destinations))
         (old (cdr cell))
         (spec (list :name name :label label :description description :icon icon
                     :command command :profiles profiles :key key :keywords keywords
                     :status status :close close
                     :live-name (plist-get old :live-name) :phase (plist-get old :phase))))
    (if cell
        (setcdr cell spec)
      (setq workbench--workspace-destinations
            (append workbench--workspace-destinations (list (cons id spec))))))
  (run-hooks 'workbench-workspace-registration-hook)
  (workbench-workspace-notify)
  id)

(defun workbench-workspace-name (id)
  "Return the live or reserved Doom name of ID."
  (let ((entry (alist-get id workbench--workspace-destinations)))
    (or (plist-get entry :live-name) (plist-get entry :name)
        (user-error "Unknown workspace %s" id))))

(defun workbench-workspace-for-name (name &optional reserved)
  "Find a workspace by its live NAME.  With RESERVED include unclaimed names."
  (cl-loop for (id . spec) in workbench--workspace-destinations
           when (or (equal name (workbench-workspace-name id))
                    (and reserved (equal name (plist-get spec :name))))
           return id))

(defun workbench-workspace-available-p (id)
  "Only use destinations explicitly registered for the daemon's profile."
  (let ((profile (default-value 'workbench/profile)))
    (and (equal profile workbench/profile)
         (member profile (plist-get (alist-get id workbench--workspace-destinations) :profiles)))))

;; Keep metadata independent of the packages implementing the commands.
(workbench-register-workspace 'pace :name "PACE" :key "p" :label "PACE" :icon 'delivery
  :description "Team workflows and Jira" :profiles '("work") :keywords "delivery command centre"
  :command 'workbench-cc-open :status 'workbench-cc-home-status :close 'workbench-cc-close)
(workbench-register-workspace 'resume :key "u" :label "Resume" :icon 'resume
  :description "Saved steps and local edits" :profiles '("personal") :keywords "unfinished personal projects"
  :command 'workbench/resume)
(workbench-register-workspace 'repos :key "r" :label "Repos" :icon 'branch
  :description "Checkouts and Git changes" :keywords "repositories"
  :command 'workbench/open-repos :status 'workbench-repos-home-status :close 'workbench-repos-close)
(workbench-register-workspace 'ai :key "a" :label "AI assistant" :icon 'assistant
  :description "Full screen coding session"
  :command 'workbench/open-default-ai-workspace :status 'workbench-ai-home-status :close 'workbench-ai-close)
(workbench-register-workspace 'files :key "f" :label "Files" :icon 'folder
  :description "Browse folders and previews" :command 'workbench/open-files :close 'workbench-files-close)
(workbench-register-workspace 'knot :name "KNOT" :key "n" :label "KNOT" :icon 'graph
  :description "Notes, graph and questions" :keywords "knowledge"
  :command 'workbench/open-knot :status 'workbench-knot-home-status)
(workbench-register-workspace 'web :key "w" :label "Web" :icon 'globe
  :description "Search and read in Emacs" :keywords "browser eww"
  :command 'workbench/open-web :close 'workbench-web-close-workspace)
(workbench-register-workspace 'slides :key "s" :label "Slides" :icon 'slides
  :description "Browse and present decks" :keywords "powerpoint org slidev presentations"
  :command 'workbench/open-slide-library :close 'workbench-slides-close)
(workbench-register-workspace 'agenda :key "d" :label "Agenda" :icon 'calendar
  :description "Tasks and schedule" :keywords "todo to-do calendar day priorities notebook actions"
  :command 'workbench-org/open-agenda
  :status 'workbench-org-agenda-home-status :close 'workbench-org-close-agenda)
(workbench-register-workspace 'weeknote :key "t" :label "Weeknote" :icon 'note
  :description "This week’s working notes" :command 'workbench-org/open-weeknote)

(provide 'workbench-workspace-registry)
;;; workspace-registry.el ends here
