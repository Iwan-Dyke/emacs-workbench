;;; test/unit/test-org.el --- Unit tests for workflows/org.el -*- lexical-binding: t; -*-

(require 'test-helper)
(require 'org)

;; Stub org-roam so after! block doesn't fail
(provide 'org-roam)
(unless (boundp 'org-roam-directory)
  (defvar org-roam-directory nil))
(unless (boundp 'org-roam-db-location)
  (defvar org-roam-db-location nil))
(unless (fboundp 'org-roam-db-sync)
  (defun org-roam-db-sync () nil))

(workbench-test-load-module "modules/workflows/knot-config")

;; Load the module under test — use a temp org-directory
(workbench-test-load-module "modules/workflows/org")

(ert-deftest org-workspace/finishing-the-last-note-retires-its-indent-agent ()
  ;; A second note can open before Org's next idle tick.  Use the actual
  ;; agent, isolated from any notes the test runner might have open.
  (require 'org-indent)
  (let ((org-indent-agentized-buffers nil)
        (org-indent-agent-timer nil)
        (org-indent-agent-resume-timer nil)
        (org-startup-indented nil)
        (existing (copy-sequence timer-idle-list)))
    (unwind-protect
        (with-temp-buffer
          (org-mode)
          (org-indent-mode 1)
          (with-temp-buffer
            (org-mode)
            (org-indent-mode 1)
            (org-indent-initialize-agent)
            (should (memq org-indent-agent-timer timer-idle-list)))
          (org-indent-initialize-agent)
          (should-not org-indent-agentized-buffers)
          (should-not (memq org-indent-agent-timer timer-idle-list)))
      (dolist (timer (seq-difference timer-idle-list existing #'eq))
        (when (eq (timer--function timer) #'org-indent-initialize-agent)
          (cancel-timer timer))))))

(ert-deftest org-jira/loads-its-settings-without-requesting-a-refresh ()
  (workbench-test-fresh-emacs
   '(progn
      (require 'org)
      (fset 'org-roam-db-sync #'ignore)
      (should-not (featurep 'workbench-jira))
      (workbench-test-load-module "modules/workflows/org")
      (should (featurep 'workbench-jira))
      (should-not (workbench-org--jira-enabled-p))
      (should-not workbench-jira--timer)
      (should-not workbench-jira--timer-clients))))

;;; ── workbench-org--format-ticket ───────────────────────────────────────────

(ert-deftest org-format-ticket/produces-correct-heading ()
  (let ((ticket '(:key "WB-42" :summary "Fix the build" :type "Bug" :updated "2025-07-01")))
    (let ((result (workbench-org--format-ticket ticket)))
      (should (string-prefix-p "* TODO WB-42 Fix the build\n" result))
      (should (string-match-p ":ID: WB-42" result))
      (should (string-match-p ":TYPE: WorkItem" result))
      (should (string-match-p ":ISSUE_TYPE: Bug" result))
      (should (string-match-p ":STATUS: In Progress" result))
      (should (string-match-p ":UPDATED: 2025-07-01" result)))))

(ert-deftest org-jira/custom-workflow-labels-and-edit-guard ()
  "Changes to the configured queue are legitimate, hand edits are not."
  (let* ((workbench-jira-project "WB")
         (workbench-jira-user "agent@example.invalid")
         (workbench-jira-status-wip "Building")
         (workbench-jira-stale-days 6)
         (tickets '((:key "WB-7" :summary "Custom workflow")))
         (generated (workbench-org--jira-content tickets)))
    (should (string-search "#+title: Jira — Building" generated))
    (should (string-search ":STATUS: Building" generated))
    (let ((commands (workbench-org--agenda-commands)))
      (should (string-search "Building" (prin1-to-string (assoc "d" commands))))
      (should (string-search "6 days" (prin1-to-string (assoc "s" commands))))
      (should-not (string-search "14+" (prin1-to-string commands))))
    (let ((workbench-jira-status-wip "Active"))
      (should (workbench-org--jira-generated-p generated))
      (should-not (workbench-org--jira-generated-p
                   (replace-regexp-in-string "Jira — Building" "Jira — Active" generated))))))

(ert-deftest org-jira/stale-and-team-agree-at-the-threshold ()
  (let ((workbench-jira-stale-days 6))
    (with-temp-buffer
      (org-mode)
      (insert "* TODO Example\n:PROPERTIES:\n:UPDATED: example\n:END:\n")
      (goto-char (point-min))
      (cl-letf (((symbol-function 'workbench-jira-days-since-update) (lambda (_) 6)))
        (should (workbench-org--stale-skip)))
      (goto-char (point-min))
      (cl-letf (((symbol-function 'workbench-jira-days-since-update) (lambda (_) 6.01)))
        (should-not (workbench-org--stale-skip))))))

(ert-deftest org-format-ticket/handles-missing-optional-fields ()
  "When :type and :updated are absent, defaults apply."
  (let ((ticket '(:key "XY-1" :summary "Minimal ticket")))
    (let ((result (workbench-org--format-ticket ticket)))
      (should (string-prefix-p "* TODO XY-1 Minimal ticket\n" result))
      (should (string-match-p ":ISSUE_TYPE: Story" result))
      (should (string-match-p ":UPDATED: \n" result)))))

;;; ── workbench-org--adr-title ───────────────────────────────────────────────

(ert-deftest org-adr-title/extracts-heading-from-markdown ()
  (workbench-test-with-temp-file f "# ADR 0001 — Use Doom Emacs\n\nSome content.\n"
    (should (equal (workbench-org--adr-title f) "ADR 0001 — Use Doom Emacs"))))

(ert-deftest org-adr-title/falls-back-to-filename ()
  (workbench-test-with-temp-file f "No heading here, just prose.\nMore lines.\n"
    ;; temp files have random names, so just verify it returns something non-nil
    ;; that is the filename without extension
    (let ((result (workbench-org--adr-title f)))
      (should result)
      (should (equal result (file-name-sans-extension (file-name-nondirectory f)))))))

(ert-deftest org-adr-title/handles-h2-not-h1 ()
  "Only # headings count, not ## sub-headings."
  (workbench-test-with-temp-file f "## Sub heading only\n\nContent.\n"
    (let ((result (workbench-org--adr-title f)))
      ;; Should fall back to filename since ## doesn't match ^#\\s-+
      ;; Actually ^#\\s-+ will match ## too in Emacs regex (\\s- is whitespace)
      ;; Let's check the regex: ^#\\s-+\\(.+\\) — this matches "# " but also "## "
      ;; because ^# matches first # then \\s-+ matches "# " or " "
      ;; Wait, "## Sub heading" — ^# matches "#", \\s-+ needs whitespace but next char is "#"
      ;; So ## won't match. Good — fallback to filename.
      (should (equal result (file-name-sans-extension (file-name-nondirectory f)))))))

;;; ── workbench-org--adr-node-id ─────────────────────────────────────────────

(ert-deftest org-adr-node-id/combines-repo-and-filename ()
  (should (equal (workbench-org--adr-node-id "my-repo" "0001-use-doom.md")
                 "my-repo/0001-use-doom")))

(ert-deftest org-adr-node-id/handles-nested-extension ()
  (should (equal (workbench-org--adr-node-id "project" "0042-ci.pipeline.md")
                 "project/0042-ci.pipeline")))

;;; ── workbench-org--write-jira-file ─────────────────────────────────────────

(ert-deftest org-write-jira-file/writes-correct-content ()
  (workbench-test-with-temp-dir dir
    (let ((org-directory dir)
          (workbench-org--jira-file nil))
      (setq workbench-org--jira-file (expand-file-name "jira.org" dir))
      (let ((tickets '((:key "WB-1" :summary "First" :type "Story" :updated "2025-07-01")
                       (:key "WB-2" :summary "Second" :type "Bug" :updated "2025-07-02"))))
        (workbench-org--write-jira-file tickets)
        (let ((content (with-temp-buffer
                         (insert-file-contents (expand-file-name "jira.org" dir))
                         (buffer-string))))
          (should (string-match-p "#\\+title: Jira" content))
          (should (string-match-p "In Progress" content))
          (should (string-match-p "#\\+filetags: :jira:generated:" content))
          (should (string-match-p "\\* TODO WB-1 First" content))
          (should (string-match-p "\\* TODO WB-2 Second" content))
          (should (string-match-p ":ISSUE_TYPE: Bug" content)))))))

(ert-deftest org-write-jira-file/handles-empty-ticket-list ()
  (workbench-test-with-temp-dir dir
    (let ((org-directory dir)
          (workbench-org--jira-file nil))
      (setq workbench-org--jira-file (expand-file-name "jira.org" dir))
      (workbench-org--write-jira-file nil)
      (let ((content (with-temp-buffer
                       (insert-file-contents (expand-file-name "jira.org" dir))
                       (buffer-string))))
        (should (string-match-p "No tickets loaded\\." content))
        (should-not (string-match-p "\\* TODO" content))))))

(ert-deftest org-write-jira-file/handles-error-ticket-list ()
  "Error plist does NOT overwrite jira.org — preserves existing content."
  (workbench-test-with-temp-dir dir
    (let ((org-directory dir)
          (workbench-org--jira-file nil))
      (setq workbench-org--jira-file (expand-file-name "jira.org" dir))
      ;; Write valid content first
      (workbench-org--write-jira-file '((:key "WB-1" :summary "Real ticket" :type "Story" :updated "2025-07-01")))
      ;; Now attempt write with error — should NOT overwrite
      (workbench-org--write-jira-file '(:error "jira CLI not found"))
      (let ((content (with-temp-buffer
                       (insert-file-contents (expand-file-name "jira.org" dir))
                       (buffer-string))))
        ;; Original content preserved
        (should (string-match-p "Real ticket" content))
        ;; Error message NOT written to file
        (should-not (string-match-p "No tickets loaded" content))))))
;;; ── Stale skip function ────────────────────────────────────────────────────

(ert-deftest org/stale-skip-skips-recent ()
  "Entries updated within 14 days are skipped."
  (let ((recent (format-time-string "%Y-%m-%dT%H:%M:%S%z"
                  (time-subtract (current-time) (days-to-time 3)))))
    (with-temp-buffer
      (org-mode)
      (insert "* TODO X-1 Test\n:PROPERTIES:\n:UPDATED: " recent "\n:END:\n")
      (goto-char (point-min))
      (should (workbench-org--stale-skip)))))

(ert-deftest org/stale-skip-shows-old ()
  "Entries updated >14 days ago are shown."
  (let ((old (format-time-string "%Y-%m-%dT%H:%M:%S%z"
               (time-subtract (current-time) (days-to-time 20)))))
    (with-temp-buffer
      (org-mode)
      (insert "* TODO X-2 Stale\n:PROPERTIES:\n:UPDATED: " old "\n:END:\n")
      (goto-char (point-min))
      (should-not (workbench-org--stale-skip)))))

(ert-deftest org/stale-skip-skips-no-updated ()
  "Entries without UPDATED property are skipped."
  (with-temp-buffer
    (org-mode)
    (insert "* TODO X-3 No date\n:PROPERTIES:\n:END:\n")
    (goto-char (point-min))
    (should (workbench-org--stale-skip))))

(ert-deftest org/stale-skip-shows-unparseable ()
  "Entries with unparseable UPDATED are shown (not skipped) so user can investigate."
  (with-temp-buffer
    (org-mode)
    (insert "* TODO X-4 Relative\n:PROPERTIES:\n:UPDATED: 2 hours ago\n:END:\n")
    (goto-char (point-min))
    (should-not (workbench-org--stale-skip))))

(ert-deftest org/weeknote-uses-iso-week-year ()
  "Days in the same ISO week share a note across either year boundary."
  (let ((org-directory (expand-file-name "workbench-org/" user-emacs-directory))
        (process-environment (cons "TZ=UTC0" process-environment)))
    (dolist (date '((28 12 2026 "2026-W53.org")
                    (1 1 2027 "2026-W53.org")
                    (4 1 2027 "2027-W01.org")
                    (31 12 2018 "2019-W01.org")
                    (1 1 2019 "2019-W01.org")))
      (let ((time (encode-time 0 0 12 (nth 0 date) (nth 1 date) (nth 2 date))))
        (cl-letf (((symbol-function 'current-time) (lambda () time))
                  ((symbol-function 'find-file) (lambda (path) (should (file-directory-p (file-name-directory path))) path)))
          (ert-info ((format "Weeknote for %S" date))
            (should (equal (workbench-org/open-weeknote)
                           (expand-file-name (concat "weeknotes/" (nth 3 date))
                                             org-directory)))))))))

(ert-deftest org-sync/failed-first-ticket-query-preserves-agenda ()
  (workbench-test-with-temp-dir dir
    (let ((workbench-org--jira-file (expand-file-name "jira.org" dir))
          (workbench-jira-user "agent@example.invalid")
          (workbench-jira-project "WB")
          (workbench-jira--cache nil)
          (workbench-jira--cache-time nil)
          (workbench-jira-after-refresh-hook '(workbench-org/sync-jira)))
      (workbench-org--write-jira-file '((:key "WB-1" :summary "Prior session")))
      (workbench-jira-merge-cache '(:tickets (:error "offline") :done nil))
      (should (with-temp-buffer
                (insert-file-contents workbench-org--jira-file)
                (search-forward "Prior session" nil t)))
      (workbench-jira-merge-cache '(:tickets nil))
      (should (with-temp-buffer
                (insert-file-contents workbench-org--jira-file)
                (search-forward "No tickets loaded" nil t))))))

(ert-deftest org-sync/unsaved-notes-survive-refresh ()
  (workbench-test-with-temp-dir dir
    (let ((workbench-org--jira-file (expand-file-name "jira.org" dir)))
      (workbench-org--write-jira-file nil)
      (let ((buffer (find-file-noselect workbench-org--jira-file)))
        (unwind-protect
            (with-current-buffer buffer
              (goto-char (point-max))
              (insert "unsaved note")
              (workbench-org--write-jira-file '((:key "WB-2" :summary "New")))
              (should (buffer-modified-p))
              (should (string-match-p "unsaved note" (buffer-string)))
              (should (with-temp-buffer
                        (insert-file-contents workbench-org--jira-file)
                        (search-forward "No tickets loaded" nil t))))
          (with-current-buffer buffer (set-buffer-modified-p nil))
          (kill-buffer buffer))))))

(ert-deftest org-sync/preserve-content-changed-by-a-different-writer ()
  (workbench-test-with-temp-dir dir
    (let ((file (expand-file-name "jira.org" dir)))
      (with-temp-file file (insert "original"))
      (should (eq 'edited
                  (workbench-org--update-export
                   file (lambda (_)
                          (with-temp-file file (insert "new notes"))
                          "worker result"))))
      (should (equal "new notes" (with-temp-buffer (insert-file-contents file) (buffer-string))))
      (should (equal (directory-files dir nil directory-files-no-dot-files-regexp)
                     '("jira.org"))))))

(ert-deftest org-sync/do-not-follow-a-link-retargeted-during-refresh ()
  (workbench-test-with-temp-dir dir
    (let ((file (expand-file-name "jira.org" dir))
          (target (expand-file-name "export.org" dir))
          (notes (expand-file-name "personal.org" dir)))
      (with-temp-file target (insert "original"))
      (with-temp-file notes (insert "notes to keep"))
      (make-symbolic-link target file)
      (should (eq 'edited
                  (workbench-org--update-export
                   file (lambda (_)
                          (make-symbolic-link notes file t)
                          "worker result"))))
      (should (file-equal-p file notes))
      (should (equal "notes to keep" (with-temp-buffer (insert-file-contents file) (buffer-string))))
      (should (equal "original" (with-temp-buffer (insert-file-contents target) (buffer-string)))))))

(ert-deftest org-sync/honour-existing-file-locks-even-when-creation-is-disabled ()
  (workbench-test-with-temp-dir dir
    (let ((workbench-org--jira-file (expand-file-name "jira.org" dir))
          (create-lockfiles t))
      (workbench-org--write-jira-file nil)
      (unwind-protect
          (progn
            (lock-file workbench-org--jira-file)
            (should (file-locked-p workbench-org--jira-file))
            (let ((create-lockfiles nil))
              (should (eq 'edited (workbench-org--write-jira-file
                                   '((:key "WB-3" :summary "new"))))))
            (should (file-locked-p workbench-org--jira-file)))
        (unlock-file workbench-org--jira-file))
      (should (with-temp-buffer
                (insert-file-contents workbench-org--jira-file)
                (search-forward "No tickets loaded" nil t))))))

(ert-deftest org-sync/failed-replacement-keeps-previous-file ()
  (workbench-test-with-temp-dir dir
    (let ((workbench-org--jira-file (expand-file-name "jira.org" dir)))
      (workbench-org--write-jira-file nil)
      (cl-letf (((symbol-function 'rename-file)
                 (lambda (&rest _) (signal 'file-error '("Cannot publish")))))
        (should-error (workbench-org--write-jira-file '((:key "WB-3" :summary "new")))
                      :type 'file-error))
      (should (equal (directory-files dir nil directory-files-no-dot-files-regexp)
                     '("jira.org")))
      (should (with-temp-buffer
                (insert-file-contents workbench-org--jira-file)
                (search-forward "No tickets loaded" nil t))))))

(ert-deftest org-sync/legacy-migration-preserves-mode-and-symlink ()
  (workbench-test-with-temp-dir dir
    (let* ((workbench-org--jira-file (expand-file-name "jira.org" dir))
           (target (expand-file-name "original.org" dir)))
      (with-temp-file target
        (insert "#+title: Jira — In Progress\n#+filetags: :jira:generated:\n\n"
                "* TODO WB-1 Old\n:PROPERTIES:\n:ID: WB-1\n:TYPE: WorkItem\n"
                ":ISSUE_TYPE: Task\n:STATUS: In Progress\n:UPDATED: \n:END:\n"))
      (set-file-modes target #o640)
      (make-symbolic-link target workbench-org--jira-file)
      (workbench-org--write-jira-file '((:key "WB-2" :summary "Résumé")))
      (should (file-symlink-p workbench-org--jira-file))
      (should (= (file-modes target) #o640))
      (should (with-temp-buffer
                (insert-file-contents target)
                (and (search-forward "Résumé" nil t)
                     (workbench-org--jira-generated-p (buffer-string))))))))

(ert-deftest org-sync/read-only-export-keeps-other-cache-consumers-running ()
  (let* ((workbench-jira-project "WB")
         (workbench-jira-user "agent@example.invalid")
         (workbench-jira--cache nil)
         (workbench-jira--cache-time nil)
         (other-ran nil) warning
         (workbench-jira-after-refresh-hook
          (list #'workbench-org/sync-jira (lambda () (setq other-ran t)))))
    (cl-letf (((symbol-function 'workbench-org--write-jira-file)
               (lambda (_) (signal 'file-error '("Read only" "/fixture/private-file"))))
              ((symbol-function 'display-warning)
               (lambda (_category text &rest _) (setq warning text)))
              ((symbol-function 'workbench-jira-ensure-cache) #'ignore))
      (workbench-jira-merge-cache '(:tickets ((:key "WB-12"))))
      (should other-ran)
      (should (equal (workbench-jira-cache-tickets) '((:key "WB-12"))))
      (should (string-search "Jira export failed" warning))
      (should-not (string-search "private-file" warning))
      (let ((failure (should-error (call-interactively #'workbench-org/sync-jira)
                                   :type 'user-error)))
        (should (equal (error-message-string failure) warning))))))

(ert-deftest org-adr/discovery-marks-deletions-and-restores-stable-nodes ()
  (workbench-test-with-temp-dir dir
    (let* ((workbench-org-adr-scan-root dir)
           (org-directory (expand-file-name "org" dir))
           (decisions (expand-file-name "demo/design_decisions" dir))
           (source (expand-file-name "001-first.md" decisions))
           (file (workbench-org--adr-node-file "demo"))
           (syncs 0))
      (make-directory decisions t)
      (with-temp-file source (insert "# First decision\n"))
      (cl-letf (((symbol-function 'org-roam-db-sync) (lambda () (cl-incf syncs))))
        (workbench-org/discover-adrs)
        (workbench-org/discover-adrs)
        (should (= syncs 1))
        (delete-file source)
        (workbench-org/discover-adrs)
        (should (with-temp-buffer (insert-file-contents file)
                                  (search-forward "First decision :STALE:" nil t)))
        (workbench-org/discover-adrs)
        (should (= syncs 2))
        (with-temp-file source (insert "# Recovered\n"))
        (workbench-org/discover-adrs)
        (should (= syncs 3))
        (with-temp-buffer
          (insert-file-contents file)
          (should (search-forward "* Recovered" nil t))
          (should (search-forward ":ID: demo/001-first" nil t))
          (should-not (string-search ":STALE:" (buffer-string))))))))

(ert-deftest org-adr/discovery-respects-drafts-and-saved-edits ()
  (workbench-test-with-temp-dir dir
    (let* ((workbench-org-adr-scan-root dir)
           (org-directory (expand-file-name "org" dir))
           (decisions (expand-file-name "demo/design_decisions" dir))
           (source (expand-file-name "001.md" decisions))
           (file (workbench-org--adr-node-file "demo")))
      (make-directory decisions t)
      (with-temp-file source (insert "# Existing\n"))
      (workbench-org/discover-adrs)
      (with-temp-file source (insert "# Changed\n"))
      (let ((buf (find-file-noselect file)))
        (unwind-protect
            (with-current-buffer buf
              (goto-char (point-max))
              (insert "personal note\n")
              (workbench-org/discover-adrs)
              (should (buffer-modified-p))
              (with-temp-buffer
                (insert-file-contents file)
                (should (search-forward "* Existing" nil t)))
              (save-buffer))
          (kill-buffer buf)))
      (workbench-org/discover-adrs)
      (with-temp-buffer
        (insert-file-contents file)
        (should (search-forward "personal note" nil t))))))

(ert-deftest org-adr/only-intact-legacy-exports-migrate ()
  (let* ((source "/tmp/demo/design_decisions/001.md")
         (legacy (concat "#+title: demo — ADRs\n#+filetags: :adr:demo:\n\n"
                         "* Existing\n:PROPERTIES:\n:ID: demo/001\n:TYPE: Decision\n"
                         ":SOURCE: " source "\n:PROJECT: demo\n:END:\n"
                         "[[file:" source "][Source]]\n"))
         (migrated (workbench-org--adr-content "demo" nil legacy)))
    (should (string-search "# Workbench generated:" migrated))
    (should (string-search "Existing :STALE:" migrated))
    (should-not (workbench-org--adr-content "demo" nil (concat legacy "draft\n")))
    (should-not (workbench-org--adr-content "demo" nil
                                             (string-replace "Existing" "Edited" migrated)))))

(ert-deftest org-adr/ignore-symlinks-and-sort-source-paths ()
  (workbench-test-with-temp-dir root
    (let* ((workbench-org-adr-scan-root root)
           (repo (expand-file-name "demo" root))
           (dd (expand-file-name "design_decisions" repo))
           (other (expand-file-name "other" root)))
      (make-directory dd t)
      (make-directory other)
      (dolist (name '("002.md" "001.md"))
        (with-temp-file (expand-file-name name dd) (insert "# Title\n")))
      (make-symbolic-link dd (expand-file-name "design_decisions" other))
      (make-symbolic-link (expand-file-name "002.md" dd) (expand-file-name "copy.md" dd))
      (make-directory (expand-file-name "folder.md" dd))
      (should (equal (workbench-org--adr-repos) (list repo)))
      (should (equal (mapcar #'file-name-nondirectory (workbench-org--adr-files repo))
                     '("001.md" "002.md"))))))

(ert-deftest org-agenda/no-jira-unless-both-personal-fields-are-set ()
  (dolist (pair '((nil nil) ("WB" nil) (nil "sample") ("WB" "  ")))
    (let ((workbench-jira-project (car pair))
          (workbench-jira-user (cadr pair)))
      (should-not (member (workbench-org--jira-file) (workbench-org--agenda-files)))
      (let ((commands (workbench-org--agenda-commands)))
        (should (assoc "d" commands))
        (should-not (assoc "s" commands))
        (should-not (string-match-p "jira" (prin1-to-string commands))))
      (should-error (workbench-org/open-jira-file) :type 'user-error))))

(ert-deftest org-agenda/disabled-profile-preserves-an-existing-export ()
  (workbench-test-with-temp-dir root
    (let* ((org-directory root)
           (workbench-org--jira-file nil)
           (workbench-jira-user nil)
           (workbench-jira-project nil)
           (workbench-jira--cache '(:tickets nil))
           (export (workbench-org--jira-file)))
      (with-temp-file export (insert "other profile"))
      (workbench-org/sync-jira)
      (should (equal "other profile" (workbench-org--export-text export))))))

(ert-deftest org-agenda/only-new-export-marks-today ()
  (workbench-test-with-temp-dir root
    (let* ((org-directory root)
           (workbench-jira-user "example")
           (workbench-jira-project "WB")
           (workbench-jira--cache '(:tickets nil))
           (workbench-org--jira-file nil)
           (count 0))
      (cl-letf (((symbol-function 'workbench-org--mark-today)
                 (lambda () (cl-incf count))))
        (workbench-org/sync-jira)
        (workbench-org/sync-jira)
        (should (= 1 count))))))

(ert-deftest org-agenda/another-view-is-never-rebuilt ()
  (with-temp-buffer
    (let ((workbench-org--today '(first-view))
          (workbench-org--outdated t))
      (save-window-excursion
        (switch-to-buffer (current-buffer))
        (cl-letf (((symbol-function 'workbench-org--series) (lambda () '(other-view)))
                  ((symbol-function 'org-agenda-redo) (lambda () (ert-fail "Redrew another agenda"))))
          (workbench-org--on-display (selected-window))
          (should workbench-org--outdated))))))

(ert-deftest org-agenda/notebook-requires-the-work-daemon-and-its-own-grant ()
  (let ((workbench-knot-profiles '(("personal" "/personal" "/python")))
        (workbench/profile "work"))
    (cl-letf (((symbol-function 'workbench-org/open-today) (lambda () 'today))
              ((symbol-function 'workbench-agenda-open)
               (lambda (today)
                 (should (eq today #'workbench-org/open-today))
                 'notebook)))
      (should (eq 'today (workbench-org/open-agenda)))
      (push '("work" "/work" "/python") workbench-knot-profiles)
      (should (eq 'notebook (workbench-org/open-agenda)))
      (setq workbench/profile "personal")
      (should (eq 'today (workbench-org/open-agenda)))
      (with-temp-buffer
        (setq-local workbench/profile "work")
        (should (eq 'today (workbench-org/open-agenda)))))))

;;; test-org.el ends here
