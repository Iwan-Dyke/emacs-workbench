;;; links-resume.el --- A short list of personal projects -*- lexical-binding: t; -*-
(require 'json)
(require 'cl-lib)
(require 'subr-x)
(require 'seq)
(unless (featurep 'workbench-links-view) (load! "links-view"))
(unless (featurep 'workbench-profile-state) (load! "../tools/profile-state"))
(declare-function workbench-links--file "links-location")
(declare-function workbench-links--git-label "links-location")
(declare-function workbench-links--label "links-location")
(declare-function workbench-links--persona "links-location")
(declare-function workbench-links--plain-p "links-location")
(declare-function workbench-links--positive "links-location")
(declare-function workbench-links--relative-p "links-location")
(declare-function workbench-links--root "links-location")
(declare-function workbench-links--stamp "links-location")
(declare-function workbench-repos-cached-status "repos-cache")
(declare-function workbench-links-show "links-view")
(declare-function workbench-links-update-visible "links-view")
(defvar workbench-repos-snapshot-functions)
(defvar workbench-repos--stale-reason)
(defvar workbench-resume-projects)
(declare-function workbench-workspace-name "../system/workspace-registry")
(declare-function workbench-workspace-enter "../tools/workspace-navigation")
(declare-function workbench-state-file "../tools/profile-state")
(declare-function workbench-state-read-bytes "../tools/profile-state")
(declare-function workbench-state-call-with-lock "../tools/profile-state")
(declare-function workbench-state-write-bytes "../tools/profile-state")
(declare-function workbench--workspace-directory "../system/core")

(defun workbench-links--state-file ()
  "Locate the private stops file without creating a directory."
  (workbench-links--persona "personal")
  (workbench-state-file "resume.json"))

(defun workbench-links--valid-stop-p (entry)
  "Check one saved ENTRY without reading a project or requiring its presence."
  (let ((root (plist-get entry :root))
        (saved (plist-get entry :saved)))
    (and (workbench-links--plain-p root 2048)
         (file-name-absolute-p root) (not (file-remote-p root))
         (workbench-links--relative-p (plist-get entry :file))
         (workbench-links--plain-p (plist-get entry :next) 160)
         (workbench-links--positive (plist-get entry :line))
         ;; Last UTC second in year 9999. Never format an arbitrary bignum.
         (workbench-links--positive saved) (<= saved 253402300799))))

(defun workbench-links--read-stops (path)
  "Read bounded personal handoffs only. Refuse unknown data on write too."
  (when-let* ((bytes (workbench-state-read-bytes path)))
    (condition-case nil
        (let* ((doc (json-parse-string (decode-coding-string bytes 'utf-8-unix)
                                       :object-type 'plist :array-type 'array))
               (entries (plist-get doc :stops)))
          (unless (and (equal 1 (plist-get doc :version))
                       (equal "personal" (plist-get doc :profile))
                       (vectorp entries) (<= (length entries) 50)
                       (seq-every-p #'workbench-links--valid-stop-p entries)
                       (= (length entries)
                          (length (delete-dups (mapcar (lambda (s) (plist-get s :root))
                                                        entries)))))
            (error "Bad handoff"))
          (append entries nil))
      (error (user-error "Check resume.json. No data was replaced")))))

(defun workbench-links--save-stop (root entry &optional expected)
  "Replace one stop for ROOT or delete it when ENTRY is nil.
When removing from the UI, require EXPECTED to still be the saved stop."
  (when (and entry (not (and (workbench-links--valid-stop-p entry)
                             (equal root (plist-get entry :root)))))
    (user-error "Check the project and saved step"))
  (let ((path (workbench-links--state-file)))
    (workbench-state-call-with-lock
     path
     (lambda ()
       (let* ((prior (workbench-links--read-stops path))
              (same (lambda (p) (equal (plist-get p :root) root)))
              (other (seq-remove same prior))
              (rows (if entry (cons entry other) other)))
         (when (and expected (not (equal expected (seq-find same prior))))
           (user-error "This step changed. Refresh Resume first"))
         (when (> (length rows) 50) (user-error "Remove an old step first"))
         (workbench-state-write-bytes
          path (encode-coding-string
                (json-serialize (list :version 1 :profile "personal" :stops (vconcat rows)))
                'utf-8-unix)))))))

(defun workbench-links--projects ()
  "Ignore remote and relative entries. Keep a missing local pin visible."
  (workbench-links--persona "personal")
  (let ((process-environment (default-value 'process-environment)))
    (delete-dups
     (cl-loop for name in (default-value 'workbench-resume-projects)
              when (and (workbench-links--plain-p name 2048) (file-name-absolute-p name)
                        (not (file-remote-p name)))
              collect (directory-file-name (expand-file-name name))))))

(defun workbench-links--approved-file (root name)
  (let ((dir (file-name-as-directory root)))
    (when (and name (not (file-remote-p name)))
      (let ((path (expand-file-name name)))
        (when (string-prefix-p dir path)
          (let ((relative (substring path (length dir))))
            (and (workbench-links--file root relative) relative)))))))

(defun workbench/remember-project (next)
  "Save an explicit NEXT step, file and line. Never capture buffer text."
  (interactive
   (progn
     (workbench-links--persona "personal")
     (let ((history-add-new-input nil))
       (list (read-string "Next step to save locally: " nil t nil t)))))
  (workbench-links--persona "personal")
  (let* ((dir (workbench--workspace-directory))
         (root (and dir (workbench-links--root dir)))
         (relative (and root (member root (workbench-links--projects))
                        (workbench-links--approved-file root buffer-file-name))))
    (unless relative (user-error "Use a saved file in an approved personal project workspace"))
    (unless (workbench-links--plain-p next 160) (user-error "Use one line of 1–160 characters"))
    (workbench-links--save-stop
     root (list :root root :file relative :line (line-number-at-pos nil t)
                :saved (floor (float-time)) :next (substring-no-properties next)))
    (workbench-links-update-visible #'workbench-links--resume)
    (message "Saved the next step locally. Edits remain in Emacs")))

(defun workbench-links--live-files (root)
  "Count edited files by location without reading the edits."
  (when root
    (delete-dups
     (cl-loop for b in (buffer-list)
              when (buffer-modified-p b)
              append (when-let* ((file (buffer-local-value 'buffer-file-name b))
                                 (relative (workbench-links--approved-file root file)))
                       (list relative))))))

(defun workbench-links--project-row (dir all stops)
  (let* ((root (workbench-links--root dir))
         (status (workbench-repos-cached-status root))
         (stop (seq-find (lambda (s) (equal (plist-get s :root) dir)) stops))
         (live (workbench-links--live-files root))
         (file (or (plist-get stop :file) (car live)))
         (ok (and root (or (not file) (workbench-links--file root file))))
         (label (workbench-links--label dir all))
         (step (plist-get stop :next))
         (branch (plist-get status :branch))
         (unsaved (length live)))
    (list :id dir :root dir :file file :line (plist-get stop :line)
          :kind 'project :name label :heading (or step label)
          :stop stop :saved (plist-get stop :saved) :live unsaved
          :tag (cond ((not root) "Checkout missing") ((not ok) "File moved")
                     ((> unsaved 0) (format "%d unsaved" unsaved))
                     ((or (not status) (eq 'unknown (plist-get status :state))) "No Git data")
                     (workbench-repos--stale-reason "Stale Git data")
                     (step "Saved step") (t "Pinned"))
          :tone (cond ((or (not ok) (> unsaved 0) workbench-repos--stale-reason
                           (not status) (eq 'unknown (plist-get status :state))) 'warning)
                      (step 'success) (t 'shadow))
          :left (string-join (delq nil (list (and step label) branch)) "  /  ")
          :right (workbench-links--git-label status)
          :detail (when file
                    (concat file (when stop (format "  ·  line %d  ·  %s"
                                                   (plist-get stop :line)
                                                   (format-time-string "%d %b  %H:%M" (plist-get stop :saved))))))
          :valid (and ok t))))

(defun workbench-links--resume ()
  "Show explicit stops first. Preserve the user's order for other pins."
  (let* ((all (workbench-links--projects))
         (stops (and all (workbench-links--read-stops (workbench-links--state-file))))
         (rows (mapcar (lambda (r) (workbench-links--project-row r all stops)) all)))
    ;; File order is explicit, including two edits in the same clock second.
    (setq rows (cl-stable-sort
                rows #'< :key (lambda (row)
                                (or (cl-position (plist-get row :root) stops :test #'equal
                                                 :key (lambda (s) (plist-get s :root)))
                                    (length stops)))))
    (list :kind 'personal :eyebrow "PERSONAL   /   HOME" :title "Pick up where you left off"
          :caption (workbench-links--stamp)
          :notice (if rows "SPC P m saves a next step from a project file."
                    "Set workbench-resume-projects to choose personal checkouts.")
          :stats (list (list (length rows) "Projects")
                       (list (cl-count-if (lambda (p) (plist-get p :saved)) rows) "Saved steps")
                       (list (cl-loop for row in rows sum (plist-get row :live)) "Unsaved files"))
          :rows rows)))

(defun workbench-links--after-repos (_owner)
  "Show the initial Repos result even when Home opened before the scan finished."
  (when (default-value 'workbench-resume-projects)
    (workbench-links-update-visible #'workbench-links--resume)))

(add-hook 'workbench-repos-snapshot-functions #'workbench-links--after-repos)

(defun workbench/resume ()
  "Open the personal Resume workspace, preserving the original buffer."
  (interactive)
  (let ((data (workbench-links--resume)))
    (workbench-workspace-enter (workbench-workspace-name 'resume))
    (set-buffer (window-buffer))
    (workbench-links-show
     "*Resume projects*" data #'workbench-links--resume
     (lambda (row)
       (workbench-links--save-stop (plist-get row :root) nil (plist-get row :stop))))))

(provide 'workbench-links-resume)
;;; links-resume.el ends here
