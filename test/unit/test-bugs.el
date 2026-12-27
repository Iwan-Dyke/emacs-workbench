;;; test/unit/test-bugs.el --- Tests reproducing known bugs -*- lexical-binding: t; -*-

(require 'test-helper)
(workbench-test-load-module "modules/tools/jira")
(workbench-test-load-module "modules/workflows/repos-data")
(workbench-test-load-module "modules/workflows/command-centre")
(workbench-test-load-module "modules/workflows/coding")

;; Stub for coding tests
(unless (fboundp 'workbench/open-project-dashboard)
  (defun workbench/open-project-dashboard (&optional _dir) nil))

;;; ════════════════════════════════════════════════════════════════════════════
;;; Bug 1: Jira parsing collapses empty columns
;;;
;;; Collapsing adjacent separators shifts columns left when a field is empty.
;;; ════════════════════════════════════════════════════════════════════════════

(ert-deftest bug/jira-parsing-keeps-empty-columns ()
  "Adjacent separators (empty field) should produce an empty string column."
  (let ((workbench-jira-project "WB")
        (workbench-jira-user "test@example.com"))
    ;; Simulate jira output with an empty SUMMARY field (adjacent commas between KEY and TYPE)
    ;; Format: KEY,SUMMARY,TYPE,UPDATED
    ;; The empty SUMMARY means KEY,,TYPE,UPDATED
    (cl-letf (((symbol-function 'workbench-shell-run)
               (lambda (&rest _)
                 (list :ok "WB-99,,Bug,2025-06-01"))))
      (let* ((result (workbench-jira--fetch-tickets))
             (ticket (car result)))
        ;; With correct parsing, empty SUMMARY should be ""
        ;; KEY=WB-99, SUMMARY="", TYPE=Bug, UPDATED=2025-06-01
        (should (equal (plist-get ticket :key) "WB-99"))
        (should (equal (plist-get ticket :summary) ""))
        (should (equal (plist-get ticket :type) "Bug"))
        (should (equal (plist-get ticket :updated) "2025-06-01"))))))

;;; ════════════════════════════════════════════════════════════════════════════
;;; Bug 2: Commit message parsing truncated by pipe character
;;;
;;; `(split-string line "|" nil)` splits on ALL pipe characters, so a commit
;;; message containing `|` gets truncated — only text before the first pipe
;;; in the message is captured.
;;; ════════════════════════════════════════════════════════════════════════════

(ert-deftest bug/commit-message-truncated-by-pipe ()
  "Commit messages containing | should be captured in full."
  (let ((workbench-jira-git-author "Test User")
        (workbench-jira-code-root "/tmp/"))
    ;; Simulate git log output: epoch|relative-time|message-with-pipe
    (cl-letf (((symbol-function 'workbench-cc--recent-repos)
               (lambda () '("/tmp/myrepo")))
              ((symbol-function 'workbench-shell-lines)
               (lambda (_dir &rest _args)
                 '("1720000000|2 hours ago|fix: use A | B pattern"))))
      (let* ((commits (workbench-cc--recent-commits))
             (commit (car commits)))
        ;; The full message should be "fix: use A | B pattern"
        ;; With the bug, it's just "fix: use A " (truncated at the pipe in the message)
        (should commit)
        (should (equal (plist-get commit :msg) "fix: use A | B pattern"))))))

;;; ════════════════════════════════════════════════════════════════════════════
;;; Bug 3: Workspace lookup stops at first gap in suffixed names
;;;
;;; `workbench--find-workspace-for-directory` iterates base, base<2>, base<3>...
;;; but the while loop condition requires (+workspace-exists-p candidate) to be
;;; true to continue. If there's a gap (e.g. "foo" and "foo<3>" exist but
;;; "foo<2>" doesn't), the loop stops at <2> and never checks <3>.
;;; ════════════════════════════════════════════════════════════════════════════

(ert-deftest bug/workspace-lookup-stops-at-gap ()
  "Workspace lookup should find foo<3> even when foo<2> doesn't exist."
  (let ((workbench-test--workspaces '("foo" "foo<3>"))
        (workbench--workspace-directories (make-hash-table :test 'equal)))
    ;; Register foo<3> as belonging to /tmp/foo-third/ (use truename like real code does)
    (puthash "foo<3>" (file-name-as-directory (file-truename "/tmp/foo-third"))
             workbench--workspace-directories)
    ;; foo belongs to /tmp/foo-original/
    (puthash "foo" (file-name-as-directory (file-truename "/tmp/foo-original"))
             workbench--workspace-directories)
    ;; Look up the directory that belongs to foo<3>
    (let ((result (workbench--find-workspace-for-directory "foo" "/tmp/foo-third")))
      ;; Should find "foo<3>" — but the bug means it stops at foo<2> (doesn't exist)
      ;; and returns nil
      (should (equal result "foo<3>")))))

;;; ════════════════════════════════════════════════════════════════════════════
;;; Bug 4: Duplicate org-agenda-custom-commands — second setq overwrites first
;;;
;;; org.el sets `org-agenda-custom-commands` twice inside (after! org ...).
;;; The first block contains an inline skip-function, the second block uses
;;; `#'workbench-org--stale-skip`. The second overwrites the first entirely,
;;; making the first block dead code. Also, the first block has an "i" key for
;;; inbox that could collide with other uses.
;;; ════════════════════════════════════════════════════════════════════════════

(ert-deftest bug/org-agenda-duplicate-setq-second-wins ()
  "The second setq of org-agenda-custom-commands should win (proving first is dead code)."
  ;; Load org module which sets org-agenda-custom-commands
  (defvar org-agenda-custom-commands nil)
  (defvar org-agenda-files nil)
  (defvar org-roam-directory nil)
  (defvar org-roam-db-location nil)
  (defvar org-capture-templates nil)
  ;; Stub org functions
  (unless (fboundp 'org-roam-db-sync)
    (defun org-roam-db-sync () nil))
  (unless (fboundp 'org-agenda-skip-entry-if)
    (defun org-agenda-skip-entry-if (&rest _) nil))
  (unless (fboundp 'org-end-of-subtree)
    (defun org-end-of-subtree (&optional _) nil))
  (unless (fboundp 'org-entry-get)
    (defun org-entry-get (&rest _) nil))
  (unless (fboundp 'org-agenda)
    (defun org-agenda (&rest _) nil))
  (unless (fboundp 'org-id-new)
    (defun org-id-new () "test-id"))
  (let ((workbench-jira-project "WB")
        (workbench-jira-user "example"))
    (workbench-test-load-module "modules/workflows/org"))
  ;; The second setq includes "w" (weeknotes) and uses #'workbench-org--stale-skip
  ;; The first does NOT include "w" and uses an inline skip function.
  ;; If the second won, "w" should be present.
  (let ((keys (mapcar #'car org-agenda-custom-commands)))
    ;; Prove second block won: "w" key is present (only in second setq)
    (should (member "w" keys))
    ;; Verify the stale view ("s") uses the named function (second block's version)
    (let* ((s-entry (assoc "s" org-agenda-custom-commands))
           ;; s-entry structure: ("s" desc ((todo query ((settings...)))))
           (todo-settings (nth 2 (nth 0 (nth 2 s-entry))))
           (skip-fn (cadr (assq 'org-agenda-skip-function todo-settings))))
      ;; In a quoted list, #'workbench-org--stale-skip is stored as the form
      ;; (function workbench-org--stale-skip). Verify it references the correct function.
      (should (equal skip-fn '(function workbench-org--stale-skip)))))
  ;; No duplicate keys
  (let ((keys (mapcar #'car org-agenda-custom-commands)))
    (should (equal keys (delete-dups (copy-sequence keys))))))

;;; ════════════════════════════════════════════════════════════════════════════
(ert-deftest bug/cc-ignores-unrelated-window-size-changes ()
  "Do not even schedule a redraw if the dashboard size is unchanged."
  (save-window-excursion
    (with-temp-buffer
      (let ((workbench-cc--buffer-name (buffer-name))
            (workbench-cc--data '(:time "now"))
            (workbench/command-centre-view 'ic)
            (workbench-view--resize-timer nil))
        (switch-to-buffer (current-buffer))
        (workbench-view-buffer workbench-cc--buffer-name 'workbench-cc-mode)
        (setq workbench-cc--last-viewport (workbench-cc--viewport (selected-window)))
        (workbench-cc--on-resize (selected-frame))
        (should-not workbench-view--resize-timer)))))

;;; Bug 6: days-since-update returns nil for relative date strings
;;;
;;; `workbench-jira-days-since-update` uses `date-to-time` which only handles
;;; absolute date formats (ISO 8601 etc). Relative strings like "2 hours ago"
;;; (which jira CLI can output) return nil.
;;; ════════════════════════════════════════════════════════════════════════════

(ert-deftest bug/jira-days-since-update-nil-for-relative-dates ()
  "Relative date strings like '2 hours ago' should ideally return a number, but return nil."
  ;; This documents the limitation: relative dates can't be parsed
  (should (null (workbench-jira-days-since-update "2 hours ago")))
  (should (null (workbench-jira-days-since-update "3 days ago")))
  (should (null (workbench-jira-days-since-update "1 week ago"))))

(ert-deftest bug/jira-days-since-update-works-for-iso-dates ()
  "ISO dates should work correctly (control test)."
  (let* ((yesterday (format-time-string "%Y-%m-%dT%H:%M:%S%z"
                      (time-subtract (current-time) (seconds-to-time 86400)))))
    (let ((days (workbench-jira-days-since-update yesterday)))
      (should days)
      (should (numberp days)))))

;;; ════════════════════════════════════════════════════════════════════════════
;;; Bug 7: Jira refresh is synchronous/blocking — FIXED
;;;
;;; `workbench-jira-refresh` is now async (spawns a child Emacs process).
;;; `workbench-jira-refresh-sync` exists for callers that need blocking.
;;; This test verifies the sync version works correctly.
;;; ════════════════════════════════════════════════════════════════════════════

(ert-deftest bug/jira-refresh-calls-fetches-synchronously ()
  "workbench-jira-refresh-sync calls all three fetch functions synchronously."
  (let ((workbench-jira-project "WB")
        (workbench-jira-user "test@example.com")
        (workbench-jira--cache nil)
        (workbench-jira--cache-time nil)
        ;; This test checks fetch calls, not the Org file-writing consumer.
        (workbench-jira-after-refresh-hook nil)
        (calls nil))
    (cl-letf (((symbol-function 'workbench-jira--fetch-tickets)
               (lambda () (push 'tickets calls) '()))
              ((symbol-function 'workbench-jira--fetch-done)
               (lambda () (push 'done calls) '()))
              ((symbol-function 'workbench-jira--fetch-next)
               (lambda () (push 'next calls) '())))
      (workbench-jira-refresh-sync)
      ;; All three are called (synchronously, in sequence)
      (should (memq 'tickets calls))
      (should (memq 'done calls))
      (should (memq 'next calls))
      ;; Document that they are called in a single synchronous function —
      ;; workbench-jira-refresh is now async; this tests the sync variant
      (should (= 3 (length calls))))))

;;; ════════════════════════════════════════════════════════════════════════════
(ert-deftest bug/cc-resize-debounces-and-rechecks-the-window ()
  "A burst renders once. A reused window cancels the deferred render."
  (save-window-excursion
    (with-temp-buffer
      (let ((workbench-cc--buffer-name (buffer-name))
            (workbench-cc--data '(:time "now"))
            (workbench/command-centre-view 'ic)
            (workbench-view--resize-timer nil)
            (renders 0)
            cancelled)
        (switch-to-buffer (current-buffer))
        (workbench-view-buffer workbench-cc--buffer-name 'workbench-cc-mode)
        (cl-letf (((symbol-function 'workbench-cc--render)
                   (lambda (_) (cl-incf renders)))
                  ((symbol-function 'run-at-time)
                   (lambda (_delay _repeat fn)
                     (let ((timer (timer-create)))
                       (timer-set-function timer fn)
                       timer)))
                  ((symbol-function 'cancel-timer) (lambda (timer) (setq cancelled timer))))
          (workbench-cc--on-resize)
          (let ((first workbench-view--resize-timer))
            (workbench-cc--on-resize)
            (should (timerp first))
            (should (eq first cancelled))
            (let ((latest workbench-view--resize-timer))
              (should-not (eq first latest))
              ;; A callback already dequeued by the event loop must not
              ;; clear the replacement timer or paint the old layout.
              (funcall (timer--function first))
              (should (eq latest workbench-view--resize-timer))))
          (should (zerop renders))
          (funcall (timer--function workbench-view--resize-timer))
          (should (= renders 1))
          (workbench-cc--on-resize)
          (let ((pending workbench-view--resize-timer))
            (switch-to-buffer (other-buffer))
            (funcall (timer--function pending)))
          (should (= renders 1))
          (should-not (buffer-local-value 'workbench-view--resize-timer
                                          (get-buffer workbench-cc--buffer-name))))))))

(provide 'test-bugs)
;;; test-bugs.el ends here
