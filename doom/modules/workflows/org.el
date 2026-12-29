;;; workflows/org.el -*- lexical-binding: t; -*-

;; Org workflow module (ADR 0065).
;; Provides: org-roam setup, jira.org sync from shared Jira cache,
;; custom agenda views, ADR discovery, capture templates.

(require 'cl-lib)
(require 'subr-x)
(require 'workbench-jira
         (expand-file-name "../tools/jira" (file-name-directory (macroexp-file-name))))

(defvar org-agenda-custom-commands)
(defvar org-agenda-files)
(defvar org-capture-templates)
(defvar org-directory)
(defvar org-indent-agent-timer)
(defvar org-indent-agentized-buffers)
(defvar workbench/profile)
(defvar workbench-knot-profiles)
(declare-function workbench-agenda-cached-status "agenda")
(autoload 'workbench-agenda-open
  (expand-file-name "agenda" (file-name-directory (macroexp-file-name))))
(defvar org-roam-db-location)
(defvar org-roam-directory)
(declare-function org-roam-db-sync "ext:org-roam-db")
(declare-function org-end-of-subtree "org")
(declare-function org-entry-get "org")
(declare-function org-indent-initialize-agent "org-indent")
(declare-function workbench-view-release "../tools/display")

(defvar org-agenda-buffer-name)
(defvar org-agenda-window-setup)
(declare-function org-agenda-redo "org-agenda")

;;; ── Org Directory ──────────────────────────────────────────────────────────

(setq org-directory (file-name-as-directory (or (bound-and-true-p org-directory) "~/org/")))

(defvar workbench-org--jira-file nil
  "Path to the generated jira.org file.")

(defun workbench-org--jira-file ()
  "Resolve the Jira export relative to the current Org directory."
  (or workbench-org--jira-file (expand-file-name "jira.org" org-directory)))

(defun workbench-org--jira-enabled-p ()
  "Only a profile configured for a personal queue may use its Jira export."
  (cl-every (lambda (s) (and (stringp s) (not (string-blank-p s))))
            (list workbench-jira-project workbench-jira-user)))

(defun workbench-org--agenda-files ()
  "Do not infer Jira access from a file left by a different daemon."
  (append (when (workbench-org--jira-enabled-p) (list (workbench-org--jira-file)))
          (mapcar (lambda (name) (expand-file-name name org-directory))
                  '("inbox.org" "projects/" "weeknotes/"))))

(after! org
  (setq org-agenda-files (workbench-org--agenda-files)))

;;; ── Org-roam ───────────────────────────────────────────────────────────────

(after! org-roam
  (setq org-roam-directory org-directory
        org-roam-db-location (expand-file-name ".org-roam.db" org-directory))
  ;; Ensure the DB is built on first use
  (unless (file-exists-p org-roam-db-location)
    (org-roam-db-sync)))

;;; ── Jira → Org Sync ────────────────────────────────────────────────────────

(defun workbench-org--format-ticket (ticket)
  "Format TICKET plist as an org heading string."
  (let ((key (plist-get ticket :key))
        (summary (plist-get ticket :summary))
        (type (or (plist-get ticket :type) "Story"))
        (updated (or (plist-get ticket :updated) "")))
    (concat "* TODO " key " " summary "\n"
            ":PROPERTIES:\n"
            ":ID: " key "\n"
            ":TYPE: WorkItem\n"
            ":ISSUE_TYPE: " type "\n"
            ":STATUS: " workbench-jira-status-wip "\n"
            ":UPDATED: " updated "\n"
            ":END:\n")))

(defconst workbench-org--jira-header
  "#+title: Jira — %s\n#+filetags: :jira:generated:\n")

(defun workbench-org--generated-content (header body)
  "Mark the generated BODY under HEADER so that later edits are detectable."
  (concat header "# Workbench generated: " (secure-hash 'sha256 (concat header body)) "\n\n" body))

(defun workbench-org--generated-body (text header)
  "Return the intact generated body of TEXT with HEADER, or nil."
  (when (and text (string-prefix-p header text)
             (string-match "# Workbench generated: \\([[:xdigit:]]+\\)\n\n" text (length header))
             (= (match-beginning 0) (length header)))
    (let ((body (substring text (match-end 0))))
      (when (equal (match-string 1 text) (secure-hash 'sha256 (concat header body)))
        body))))

(defun workbench-org--jira-content (tickets)
  "Render TICKETS with an edit guard that survives daemon restarts."
  (workbench-org--generated-content
   (format workbench-org--jira-header workbench-jira-status-wip)
   (if tickets (mapconcat #'workbench-org--format-ticket tickets "\n")
     "No tickets loaded.\n")))

(defun workbench-org--jira-generated-p (text)
  "Recognize an intact generated file, including the previous plain format."
  (let ((legacy (format workbench-org--jira-header "In Progress")))
    (or (and (string-match "\\`#\\+title: Jira — \\([^\n]+\\)\n" text)
             (workbench-org--generated-body text (format workbench-org--jira-header
                                                          (match-string 1 text))))
        (when (string-prefix-p legacy text)
          ;; Old exports have no checksum. Only accept complete generated rows.
          (let ((rest (substring text (length legacy))))
            (or (equal rest "\nNo tickets loaded.\n")
                (string-match-p
                 (concat "\\`\\(?:\n\\* TODO [^\n]*\n:PROPERTIES:\n:ID: [^\n]+\n"
                         ":TYPE: WorkItem\n:ISSUE_TYPE: [^\n]*\n"
                         ":STATUS: In Progress\n:UPDATED: [^\n]*\n:END:\n\\)+\\'")
                 rest)))))))

(defun workbench-org--export-text (target)
  "Read TARGET as text, or return nil if it does not exist."
  (when (file-exists-p target)
    (with-temp-buffer (insert-file-contents target) (buffer-string))))

(defun workbench-org--export-busy-p (file target)
  "Detect a modified visiting buffer or an existing lock on FILE or TARGET."
  (let ((buffer (find-buffer-visiting file)))
    (or (and buffer (buffer-modified-p buffer))
        (file-locked-p target)
        (and (not (equal file target)) (file-locked-p file)))))

(defun workbench-org--replace-file (file target previous content)
  "Stage CONTENT beside TARGET. Publish only if FILE still holds PREVIOUS.
Return non-nil after renaming.  A concurrent edit or retargeted symlink
leaves the current file alone and discards the staged copy."
  (make-directory (file-name-directory target) t)
  (let ((stage (make-nearby-temp-file (concat target "."))))
    (unwind-protect
        (progn
          (let ((coding-system-for-write 'utf-8-unix))
            (with-temp-file stage (insert content)))
          (when-let* ((modes (file-modes target)))
            (set-file-modes stage modes))
          (when (and (equal target (file-truename file))
                     (not (workbench-org--export-busy-p file target))
                     (equal previous (workbench-org--export-text target)))
            (rename-file stage target (and previous t))
            t))
      (when (file-exists-p stage) (delete-file stage)))))

(defun workbench-org--update-export (file render)
  "Update FILE using RENDER, protecting local changes in memory and on disk.
RENDER takes the existing nonempty text or nil and returns new text, or nil
if it cannot safely regenerate the file.  Return written, edited or unchanged."
  (let* ((target (file-truename file))
         (existing (workbench-org--export-text target))
         (content (unless (workbench-org--export-busy-p file target)
                    (funcall render (unless (string-empty-p (or existing "")) existing)))))
    (cond
     ((and content (equal content existing)) 'unchanged)
     ((and content (workbench-org--replace-file file target existing content))
      (when-let* ((buf (find-buffer-visiting file))
                  ((not (buffer-modified-p buf))))
        (with-current-buffer buf (revert-buffer t t t)))
      'written)
     (t
      (message "Workbench: %s is edited, locked or changed during refresh. Skipping."
               (file-name-nondirectory file))
      'edited))))

(defun workbench-org--write-jira-file (tickets)
  "Update jira.org only for successful TICKETS and an unedited export."
  (unless (workbench-jira-error-p tickets)
    (workbench-org--update-export
     (workbench-org--jira-file)
     (lambda (existing)
       (when (or (null existing) (workbench-org--jira-generated-p existing))
         (workbench-org--jira-content tickets))))))

(defvar-local workbench-org--today nil
  "Series that this buffer displayed when Workbench opened Today.")
(defvar-local workbench-org--outdated nil
  "Non-nil after a Jira export changed underneath Today.")

(defun workbench-org--series ()
  "Identify the displayed series even when point is between blocks."
  (when (derived-mode-p 'org-agenda-mode)
    (get-text-property (point-min) 'org-series-redo-cmd)))

(defun workbench-org--on-display (window)
  "Rebuild only our own outdated Today when WINDOW displays it again."
  (when (and (window-live-p window) (eq (window-buffer window) (current-buffer))
             workbench-org--outdated workbench-org--today
             (equal workbench-org--today (workbench-org--series)))
    (setq workbench-org--outdated nil)
    (with-selected-window window
      (let ((org-agenda-window-setup 'current-window)
            (inhibit-message t))
        (condition-case nil
            (progn
              (org-agenda-redo)
              (workbench-org--watch-today))
          (error
           (setq workbench-org--outdated t)
           (display-warning 'workbench "Today needs a refresh. Press r in Agenda." :warning)))))))

(defun workbench-org--release-today ()
  (workbench-jira-stop-timer 'agenda))

(defun workbench-org-close-agenda ()
  "Release the generated Agenda buffers, leaving all source notes alone."
  (workbench-view-release "*Work Agenda*" 'workbench-agenda-mode)
  (when-let* ((buffer (and (boundp 'org-agenda-buffer-name)
                           (get-buffer org-agenda-buffer-name))))
    (with-current-buffer buffer
      (when (and workbench-org--today (equal workbench-org--today (workbench-org--series)))
        (workbench-view-release buffer 'org-agenda-mode)))))

(defun workbench-org--watch-today ()
  "Watch the buffer created by our Today command, leaving other agendas alone."
  (when-let* ((buffer (and (boundp 'org-agenda-buffer-name)
                           (get-buffer org-agenda-buffer-name))))
    (with-current-buffer buffer
      (when-let* ((series (workbench-org--series)))
        (setq workbench-org--today series workbench-org--outdated nil)
        (when (workbench-org--jira-enabled-p)
          (workbench-jira-start-timer 'agenda)
          (add-hook 'kill-buffer-hook #'workbench-org--release-today nil t)
          (add-hook 'change-major-mode-hook #'workbench-org--release-today nil t))
        (add-hook 'window-buffer-change-functions #'workbench-org--on-display nil t)))))

(defun workbench-org--mark-today ()
  "Defer a redraw until Today is shown. Never steal the active window."
  (when-let* ((buffer (and (boundp 'org-agenda-buffer-name)
                           (get-buffer org-agenda-buffer-name))))
    (with-current-buffer buffer
      (when (and workbench-org--today (equal workbench-org--today (workbench-org--series)))
        (setq workbench-org--outdated t)
        (when (get-buffer-window buffer 'visible)
          (message "Jira export changed. Press r in Today to refresh"))))))

(defun workbench-org/sync-jira ()
  "Sync In Progress tickets from the shared Jira cache to jira.org.
When called interactively, ensures the cache is populated first.
When called from the refresh hook, the cache is already fresh."
  (interactive)
  (when (and (called-interactively-p 'any) (not (workbench-org--jira-enabled-p)))
    (user-error "Configure Jira for this profile first"))
  (when (called-interactively-p 'any)
    (workbench-jira-ensure-cache :tickets))
  (when (and (workbench-org--jira-enabled-p)
             (plist-member (workbench-jira-cache) :tickets))
    (condition-case nil
        (when (eq 'written (workbench-org--write-jira-file (workbench-jira-cache-tickets)))
          (workbench-org--mark-today))
      ;; A read-only agenda must not prevent other refresh hooks or the
      ;; command centre from receiving a successful Jira result.
      (file-error
       (let ((notice "Jira export failed. Check the Org directory and file permissions."))
         (if (called-interactively-p 'any)
             (user-error "%s" notice)
           (display-warning 'workbench notice)))))))

;; Hook into the shared Jira refresh so jira.org stays current
(add-hook 'workbench-jira-after-refresh-hook #'workbench-org/sync-jira)

;;; ── Agenda Views ───────────────────────────────────────────────────────────

(defun workbench-org--stale-skip ()
  "Skip entries with a recent or missing UPDATED property.
Keep unparseable dates visible so the user can investigate."
  (let* ((updated (org-entry-get nil "UPDATED"))
         (days (and updated (workbench-jira-days-since-update updated))))
    (when (or (not updated) (and days (not (workbench-jira-stale-p days))))
      (org-end-of-subtree t))))

(defun workbench-org--agenda-commands ()
  "Build agenda views using the active profile's Jira settings."
  (append
   (if (workbench-org--jira-enabled-p)
       `(("d" ,(format "Today — %s + scheduled" workbench-jira-status-wip)
          ((todo "TODO"
                 ((org-agenda-overriding-header ,(format "%s (Jira)" workbench-jira-status-wip))
                  (org-agenda-files (list (workbench-org--jira-file)))))
           (agenda ""
                   ((org-agenda-span 'day)
                    (org-agenda-overriding-header "Scheduled Today")))))
         ("s" ,(format "Stale — no update in over %d days" workbench-jira-stale-days)
          ((todo "TODO"
                 ((org-agenda-overriding-header ,(format "Stale Items (over %d days)" workbench-jira-stale-days))
                  (org-agenda-files (list (workbench-org--jira-file)))
                  (org-agenda-skip-function #'workbench-org--stale-skip))))))
     '(("d" "Today" agenda "" ((org-agenda-span 'day)
                               (org-agenda-overriding-header "Scheduled Today")))))
   '(("w" "Weeknotes" alltodo ""
      ((org-agenda-overriding-header "Weeknotes")
       (org-agenda-files (list (expand-file-name "weeknotes/" org-directory)))))
     ("i" "Inbox — uncategorised"
      ((alltodo ""
                ((org-agenda-overriding-header "Inbox")
                 (org-agenda-files (list (expand-file-name "inbox.org" org-directory))))))))))

(after! org
  (setq org-agenda-custom-commands (workbench-org--agenda-commands)))

(defun workbench-org--finish-indent (_buffer)
  "Retire Org's idle agent when it has finished the last queued buffer.
Waiting one more idle tick lets a fast reopen replace the timer handle,
leaving its predecessor running indefinitely."
  (when (and (boundp 'org-indent-agentized-buffers)
             (null org-indent-agentized-buffers)
             (timerp (bound-and-true-p org-indent-agent-timer))
             (eq (timer--function org-indent-agent-timer) #'org-indent-initialize-agent))
    (cancel-timer org-indent-agent-timer)))

(add-hook 'org-indent-post-buffer-init-functions #'workbench-org--finish-indent)

(defun workbench-org/open-weeknote ()
  "Open the current ISO week's weeknote file."
  (interactive)
  (let* ((week (format-time-string "%G-W%V" (current-time)))
         (file (expand-file-name (format "weeknotes/%s.org" week) org-directory)))
    (make-directory (file-name-directory file) t)
    (find-file file)))

;;; ── Capture Templates ──────────────────────────────────────────────────────

(after! org
  (setq org-capture-templates
        `(("n" "Note" entry
           (file+headline ,(expand-file-name "notes/notes.org" org-directory) "Notes")
           "* %?\n:PROPERTIES:\n:ID: %(org-id-new)\n:TYPE: Note\n:CREATED: %U\n:END:\n\n"
           :empty-lines 1)
          ("d" "Decision" entry
           (file+headline ,(expand-file-name "projects/decisions.org" org-directory) "Decisions")
           "* %?\n:PROPERTIES:\n:ID: %(org-id-new)\n:TYPE: Decision\n:CREATED: %U\n:END:\n\n** Context\n\n** Decision\n\n** Consequences\n\n"
           :empty-lines 1)
          ("m" "Meeting" entry
           (file+headline ,(expand-file-name "notes/meetings.org" org-directory) "Meetings")
           "* %? :meeting:\n:PROPERTIES:\n:ID: %(org-id-new)\n:TYPE: Note\n:CREATED: %U\n:END:\n\n** Attendees\n\n** Discussion\n\n** Actions\n\n"
           :empty-lines 1))))

;;; ── ADR Discovery ──────────────────────────────────────────────────────────

(defvar workbench-org-adr-scan-root (or (bound-and-true-p workbench-code-root) "~/code/")
  "Root directory to scan for repos containing design_decisions/.")

(defun workbench-org--adr-repos ()
  "Find repositories with a design_decisions directory under the scan root.
Skips symlinks to prevent traversal into unexpected locations."
  (let ((root (expand-file-name workbench-org-adr-scan-root)))
    (when (file-directory-p root)
      (seq-filter (lambda (d)
                    (and (not (file-symlink-p d))
                         (not (file-symlink-p (expand-file-name "design_decisions" d)))
                         (file-directory-p (expand-file-name "design_decisions" d))))
                  (directory-files root t "^[^.]")))))

(defun workbench-org--adr-files (repo-dir)
  "Return markdown ADR files in REPO-DIR/design_decisions/."
  (let ((dd (expand-file-name "design_decisions" repo-dir)))
    (when (file-directory-p dd)
      (seq-filter (lambda (file)
                    (and (file-regular-p file) (not (file-symlink-p file))))
                  (directory-files dd t "\\.md$")))))

(defun workbench-org--adr-title (file)
  "Extract the title from an ADR markdown FILE (first # heading)."
  (with-temp-buffer
    (insert-file-contents file nil 0 500)
    (goto-char (point-min))
    (if (re-search-forward "^#\\s-+\\(.+\\)" nil t)
        (match-string 1)
      (file-name-sans-extension (file-name-nondirectory file)))))

(defun workbench-org--adr-node-id (repo-name filename)
  "Generate a stable node ID from REPO-NAME and FILENAME."
  (format "%s/%s" repo-name (file-name-sans-extension filename)))

(defun workbench-org--adr-node-file (repo-name)
  "Return the org file path for ADR nodes from REPO-NAME."
  (expand-file-name (format "projects/%s-adrs.org" repo-name) org-directory))

(defun workbench-org--adr-entry (repo file title)
  "Format one ADR heading for REPO and FILE with TITLE."
  (let ((id (workbench-org--adr-node-id repo (file-name-nondirectory file))))
    (concat "* " title "\n:PROPERTIES:\n:ID: " id "\n:TYPE: Decision\n"
            ":SOURCE: " file "\n:PROJECT: " repo "\n:END:\n"
            "[[file:" file "][Source]]\n")))

(defun workbench-org--adr-content (repo files existing)
  "Build the ADR export for REPO from FILES, retaining missing IDs as stale.
Return nil if EXISTING does not match a known, unedited export format."
  (let* ((header (concat "#+title: " repo " — ADRs\n#+filetags: :adr:" repo ":\n"))
         (body (or (workbench-org--generated-body existing header)
                   ;; Older exports have no digest. Require a full round-trip.
                   (and existing (string-prefix-p (concat header "\n") existing)
                        (substring existing (1+ (length header))))))
         (live (mapcar #'file-name-nondirectory files))
         (previous nil)
         (stale nil))
    (when body
      (with-temp-buffer
        (insert body)
        (goto-char (point-min))
        (while (re-search-forward
                "^\\* \\(.+\\)\n:PROPERTIES:\n:ID: [^\n]+\n:TYPE: Decision\n:SOURCE: \\(.+\\)$"
                nil t)
          (let ((title (match-string 1)) (source (match-string 2)))
            (push (workbench-org--adr-entry repo source title) previous)
            (unless (member (file-name-nondirectory source) live)
              (push (workbench-org--adr-entry
                     repo source (concat (string-remove-suffix " :STALE:" title) " :STALE:"))
                    stale))))))
    (when (or (null existing)
              (and previous (equal (string-join (nreverse previous) "\n") body)))
      (workbench-org--generated-content
       header
       (string-join
        (append (mapcar (lambda (file)
                          (workbench-org--adr-entry repo file (workbench-org--adr-title file)))
                        files)
                (nreverse stale))
        "\n")))))

(defun workbench-org/discover-adrs ()
  "Update generated Org decision indexes in stable order.
Preserve local edits and retain deleted source nodes with a STALE tag
while their project's design_decisions directory remains present."
  (interactive)
  (let ((repos (workbench-org--adr-repos))
        (total 0) (changed 0) (edited 0))
    (dolist (repo repos)
      (let* ((name (file-name-nondirectory repo))
             (files (workbench-org--adr-files repo))
             (output (workbench-org--adr-node-file name)))
        (cl-incf total (length files))
        (when (or files (file-exists-p output))
          (pcase (workbench-org--update-export
                  output (lambda (existing) (workbench-org--adr-content name files existing)))
            ('written (cl-incf changed))
            ('edited (cl-incf edited))))))
    (when (and (> changed 0) (fboundp 'org-roam-db-sync))
      (org-roam-db-sync))
    (message "ADR discovery: %d decisions in %d projects, %d files updated, %d with local edits skipped"
             total (length repos) changed edited)))

;;; ── Open Agenda ────────────────────────────────────────────────────────────

(defun workbench-org/open-today ()
  "Open the original Org Today view, including configured Jira tickets."
  (interactive)
  (org-agenda nil "d")
  (workbench-org--watch-today))

(defun workbench-org-notebook-p ()
  "Check only for a work grant. Resolve the paths on explicit launch."
  (and (equal workbench/profile "work") (equal (default-value 'workbench/profile) "work")
       (boundp 'workbench-knot-profiles)
       (assoc "work" (default-value 'workbench-knot-profiles))))

(defun workbench-org-agenda-home-status ()
  "Describe the work grant or its in-memory counts without loading the reader."
  (when-let* ((grant (workbench-org-notebook-p)))
    (or (and (featurep 'workbench-agenda) (workbench-agenda-cached-status grant))
        "Notebook actions")))

(defun workbench-org/open-agenda ()
  "Open Work Agenda with a local work grant, otherwise use Org Today."
  (interactive)
  (if (workbench-org-notebook-p)
      (workbench-agenda-open #'workbench-org/open-today)
    (workbench-org/open-today)))

(defun workbench-org/open-jira-file ()
  "Open jira.org directly."
  (interactive)
  (unless (workbench-org--jira-enabled-p)
    (user-error "Configure Jira for this profile first"))
  (find-file (workbench-org--jira-file)))

(provide 'workbench-org)
