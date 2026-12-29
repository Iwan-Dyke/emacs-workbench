;;; test/unit/test-jira.el --- Unit tests for tools/jira.el -*- lexical-binding: t; -*-

(require 'test-helper)

;; Load the module under test
(workbench-test-load-module "modules/tools/jira")
(workbench-test-load-module "modules/tools/shell")

(ert-deftest jira-error-reason/file-errors-do-not-disclose-arguments ()
  (cl-letf (((symbol-function 'executable-find)
             (lambda (&rest _) (signal 'file-error '("private-path" "private-argument")))))
    (should (equal '(:error "jira unavailable")
                   (workbench-shell-run nil '("jira" "issue" "list"))))))

;;; ── Error predicates ───────────────────────────────────────────────────────

(ert-deftest jira-error-p/recognises-error ()
  (should (workbench-jira-error-p '(:error "something broke"))))

(ert-deftest jira-error-p/rejects-success ()
  (should-not (workbench-jira-error-p '(:ok "output"))))

(ert-deftest jira-error-p/rejects-nil ()
  (should-not (workbench-jira-error-p nil)))

(ert-deftest jira-error-p/rejects-plain-list ()
  (should-not (workbench-jira-error-p '((:key "WB-1")))))

(ert-deftest jira-error-reason/extracts-message ()
  (should (equal (workbench-jira-error-reason '(:error "jira not found"))
                 "jira not found")))

;;; ── Date math ──────────────────────────────────────────────────────────────

(ert-deftest jira-days-since-update/recent-date ()
  (let* ((yesterday (format-time-string "%Y-%m-%dT%H:%M:%S%z"
                      (time-subtract (current-time) (seconds-to-time 86400)))))
    (let ((days (workbench-jira-days-since-update yesterday)))
      (should days)
      (should (< (abs (- days 1.0)) 0.1)))))

(ert-deftest jira-days-since-update/old-date ()
  (let* ((ten-days-ago (format-time-string "%Y-%m-%dT%H:%M:%S%z"
                         (time-subtract (current-time) (seconds-to-time (* 10 86400))))))
    (let ((days (workbench-jira-days-since-update ten-days-ago)))
      (should days)
      (should (< (abs (- days 10.0)) 0.1)))))

(ert-deftest jira-days-since-update/unparseable-returns-nil ()
  (should-not (workbench-jira-days-since-update "not-a-date")))

(ert-deftest jira-days-since-update/nil-returns-nil ()
  (should-not (workbench-jira-days-since-update nil)))

;;; ── Fetch ticket parsing ───────────────────────────────────────────────────

(ert-deftest jira-fetch-tickets/parses-csv-output ()
  (let ((workbench-jira-project "WB")
        (workbench-jira-user "test@example.com"))
    (cl-letf (((symbol-function 'workbench-shell-run)
               (lambda (&rest _)
                 (list :ok "WB-42,Build pipeline,Story,2025-01-15"))))
      (let ((result (workbench-jira--fetch-tickets)))
        (should (= 1 (length result)))
        (should (equal (plist-get (car result) :key) "WB-42"))
        (should (equal (plist-get (car result) :summary) "Build pipeline"))
        (should (equal (plist-get (car result) :type) "Story"))
        (should (equal (plist-get (car result) :updated) "2025-01-15"))))))

(ert-deftest jira-fetch-tickets/multiple-lines ()
  (let ((workbench-jira-project "WB")
        (workbench-jira-user "test@example.com"))
    (cl-letf (((symbol-function 'workbench-shell-run)
               (lambda (&rest _)
                 (list :ok "WB-1,First,Story,2025-01-01\nWB-2,Second,Bug,2025-01-02"))))
      (let ((result (workbench-jira--fetch-tickets)))
        (should (= 2 (length result)))
        (should (equal (plist-get (cadr result) :key) "WB-2"))
        (should (equal (plist-get (cadr result) :type) "Bug"))))))

(ert-deftest jira-fetch-tickets/empty-output-returns-empty-list ()
  (let ((workbench-jira-project "WB")
        (workbench-jira-user "test@example.com"))
    (cl-letf (((symbol-function 'workbench-shell-run)
               (lambda (&rest _) (list :ok ""))))
      (should (null (workbench-jira--fetch-tickets))))))

(ert-deftest jira-fetch-tickets/no-config-returns-error ()
  (let ((workbench-jira-project nil)
        (workbench-jira-user nil))
    (let ((result (workbench-jira--fetch-tickets)))
      (should (workbench-jira-error-p result)))))

(ert-deftest jira-fetch-tickets/shell-error-propagates ()
  (let ((workbench-jira-project "WB")
        (workbench-jira-user "test@example.com"))
    (cl-letf (((symbol-function 'workbench-shell-run)
               (lambda (&rest _) (list :error "jira exited 1"))))
      (let ((result (workbench-jira--fetch-tickets)))
        (should (workbench-jira-error-p result))
        (should (equal (workbench-jira-error-reason result) "jira exited 1"))))))

;; Regression: `--plain` padded columns with varying tab runs, which shifted
;; assignees into the wrong field and showed tickets as Unassigned.
(ert-deftest jira-parse-csv/handles-quotes-newlines-and-empty-fields ()
  (let ((rows (workbench-jira--parse-csv
               (concat "WB-1,\"Fix, \"\"quoted\"\"\nsummary\",Ada Lovelace,2026-01-01\n"
                       "WB-2,Short,,2026-01-02")
               '(:key :summary :assignee :updated))))
    (should (= 2 (length rows)))
    (should (equal (plist-get (car rows) :summary) "Fix, \"quoted\"\nsummary"))
    (should (equal (plist-get (car rows) :assignee) "Ada Lovelace"))
    (should (equal (plist-get (cadr rows) :assignee) ""))
    (should (equal (plist-get (cadr rows) :updated) "2026-01-02"))))

;;; ── Fetch done parsing ─────────────────────────────────────────────────────

(ert-deftest jira-fetch-done/limits-to-3 ()
  (let ((workbench-jira-project "WB")
        (workbench-jira-user "test@example.com"))
    (cl-letf (((symbol-function 'workbench-shell-run)
               (lambda (&rest _)
                 (list :ok "WB-1,A\nWB-2,B\nWB-3,C\nWB-4,D\nWB-5,E"))))
      (let ((result (workbench-jira--fetch-done)))
        (should (= 3 (length result)))))))

;;; ── Fetch next parsing ─────────────────────────────────────────────────────

(ert-deftest jira-fetch-next/limits-to-3 ()
  (let ((workbench-jira-project "WB"))
    (cl-letf (((symbol-function 'workbench-shell-run)
               (lambda (&rest _)
                 (list :ok "WB-10,X,Story\nWB-11,Y,Bug\nWB-12,Z,Task\nWB-13,W,Story"))))
      (let ((result (workbench-jira--fetch-next)))
        (should (= 3 (length result)))))))

(ert-deftest jira-fetch-next/no-project-returns-error ()
  (let ((workbench-jira-project nil))
    (should (workbench-jira-error-p (workbench-jira--fetch-next)))))

;;; ── Attention items ────────────────────────────────────────────────────────

;; Load command-centre-data for the attention function
(workbench-test-load-module "modules/workflows/command-centre-data")

(ert-deftest attention-items/empty-tickets-returns-nil ()
  (should (null (workbench-cc--team-attention-items '()))))

(ert-deftest attention-items/fresh-tickets-not-flagged ()
  (let* ((today (format-time-string "%Y-%m-%dT%H:%M:%S%z"))
         (tickets (list (list :key "WB-1" :assignee "Alice" :updated today))))
    (should (null (workbench-cc--team-attention-items tickets)))))

(ert-deftest attention-items/4-day-ticket-flagged-check-in ()
  (let* ((four-days (format-time-string "%Y-%m-%dT%H:%M:%S%z"
                      (time-subtract (current-time) (seconds-to-time (* 4 86400)))))
         (tickets (list (list :key "WB-5" :assignee "Bob" :updated four-days))))
    (let ((result (workbench-cc--team-attention-items tickets)))
      (should (= 1 (length result)))
      (should (equal (plist-get (car result) :reason) "may need check-in")))))

(ert-deftest attention-items/8-day-ticket-flagged-no-update ()
  (let* ((eight-days (format-time-string "%Y-%m-%dT%H:%M:%S%z"
                       (time-subtract (current-time) (seconds-to-time (* 8 86400)))))
         (tickets (list (list :key "WB-6" :assignee "Carol" :updated eight-days))))
    (let ((result (workbench-cc--team-attention-items tickets)))
      (should (= 1 (length result)))
      (should (equal (plist-get (car result) :reason) "no update 7+ days")))))

(ert-deftest attention-items/15-day-ticket-flagged-two-week-rule ()
  (let* ((fifteen-days (format-time-string "%Y-%m-%dT%H:%M:%S%z"
                         (time-subtract (current-time) (seconds-to-time (* 15 86400)))))
         (tickets (list (list :key "WB-7" :assignee "Dave" :updated fifteen-days))))
    (let ((result (workbench-cc--team-attention-items tickets)))
      (should (= 1 (length result)))
      (should (equal (plist-get (car result) :reason) "two-week rule")))))

(ert-deftest attention-items/sorted-by-staleness-desc ()
  (let* ((four-days (format-time-string "%Y-%m-%dT%H:%M:%S%z"
                      (time-subtract (current-time) (seconds-to-time (* 4 86400)))))
         (fifteen-days (format-time-string "%Y-%m-%dT%H:%M:%S%z"
                         (time-subtract (current-time) (seconds-to-time (* 15 86400)))))
         (tickets (list (list :key "WB-A" :assignee "A" :updated four-days)
                        (list :key "WB-B" :assignee "B" :updated fifteen-days))))
    (let ((result (workbench-cc--team-attention-items tickets)))
      (should (= 2 (length result)))
      (should (equal (plist-get (car result) :key) "WB-B"))
      (should (equal (plist-get (cadr result) :key) "WB-A")))))

;;; ── Regression tests ────────────────────────────────────────────────────────

(ert-deftest jira/regression-cache-fresh-with-zero-interval-always-stale ()
  "With refresh-interval=0, cache is never fresh — every call blocks."
  (let ((workbench-jira-refresh-interval 0)
        (workbench-jira--cache-time (current-time)))
    ;; Cache was JUST set, but interval is 0 so it's immediately stale
    (should-not (workbench-jira-cache-fresh-p))))

(ert-deftest jira/regression-cache-fresh-nil-time-is-not-fresh ()
  "Cache with nil time is not fresh."
  (let ((workbench-jira--cache-time nil)
        (workbench-jira-refresh-interval 300))
    (should-not (workbench-jira-cache-fresh-p))))

(ert-deftest jira/regression-cache-fresh-recent-time-is-fresh ()
  "Cache set just now should be fresh."
  (let ((workbench-jira--cache-time (current-time))
        (workbench-jira-refresh-interval 300))
    (should (workbench-jira-cache-fresh-p))))

(ert-deftest jira/comment-dates-accept-both-cli-formats ()
  (let ((system-time-locale "C"))
    (dolist (fmt '("%a, %d %b %y" "%A, %d %B %Y"))
      (should (eq 0 (workbench-jira--comment-age (format-time-string fmt)))))))

(ert-deftest jira/comment-before-today-is-not-current ()
  (let ((now (date-to-time "2021-11-29 23:59:50")))
    (cl-letf (((symbol-function 'current-time) (lambda () now)))
      (should (= 5 (workbench-jira--comment-age "Wed, 24 Nov 21")))
      (should-not (workbench-jira--comment-age "Tue, 30 Nov 21")))))

(ert-deftest jira/no-comment-does-not-borrow-the-issue-date ()
  (let ((details (workbench-jira--parse-details "Bug  Done  ⌛ Sun, 13 Dec 20  🔑 WB-12\n# Title")))
    (should-not (workbench-jira--comment-age (plist-get details :date)))
    (should-not (workbench-jira--comment-age "unparseable"))))

(ert-deftest jira/parse-current-cli-metadata-and-unicode-author ()
  (let ((details (workbench-jira--parse-details
                  (concat "🐞 Bug  Done  ⌛ Sun, 13 Dec 20  🔑 WB-12  👪 W2-9  💭 1 comments\n"
                          "# Example\n\n Ana O’Neill-Sø • Wed, 24 Nov 21 • Latest comment\n\n"
                          "  First line\nNext line\n"))))
    (should (equal details '(:parent "W2-9" :author "Ana O’Neill-Sø"
                             :date "Wed, 24 Nov 21" :comment "First line"))))
  (should (equal (plist-get (workbench-jira--parse-details "Parent: WB-2") :parent) "WB-2")))

(ert-deftest jira/dashboard-preserves-independent-queue-results-without-reading-missing-issues ()
  (let (calls)
    (cl-letf (((symbol-function 'workbench-jira--fetch-tickets)
               (lambda () (push 'wip calls) '(:error "Offline")))
              ((symbol-function 'workbench-jira--fetch-done)
               (lambda () (push 'done calls) nil))
              ((symbol-function 'workbench-jira--fetch-next)
               (lambda () (push 'next calls) '((:key "WB-2"))))
              ((symbol-function 'workbench-jira--ticket-details)
               (lambda (&rest _) (ert-fail "No tickets to enrich")))
              ((symbol-function 'workbench-cc--recent-repos) #'ignore)
              ((symbol-function 'workbench-cc--infra-status) #'ignore))
      (let ((snapshot (workbench-cc--collect-all)))
        (should (equal (sort calls #'string<) '(done next wip)))
        (should (workbench-jira-error-p (plist-get snapshot :tickets)))
        (should (plist-member snapshot :done))
        (should-not (plist-get snapshot :done))
        (should (equal '((:key "WB-2")) (plist-get snapshot :next)))))))

(ert-deftest jira/ic-collect-requests-details-once-per-ticket ()
  (let ((calls 0)
        (system-time-locale "C"))
    (cl-letf (((symbol-function 'workbench-jira--fetch-tickets)
               (lambda () '((:key "WB-1" :summary "Fixture" :updated "2020-01-01 11:22:33"))))
              ((symbol-function 'workbench-jira--fetch-done) #'ignore)
              ((symbol-function 'workbench-jira--fetch-next) #'ignore)
              ((symbol-function 'workbench-cc--recent-repos) #'ignore)
              ((symbol-function 'workbench-cc--infra-status) #'ignore)
              ((symbol-function 'workbench-shell)
               (lambda (&rest _)
                 (cl-incf calls)
                 (format "Taylor • %s • Latest comment\n\nReviewed" (format-time-string "%a, %d %b %y")))))
      (let ((ticket (car (plist-get (workbench-cc--collect-all) :tickets))))
        (should (= calls 1))
        (should (plist-get ticket :logged-today))
        (should (eq (plist-get ticket :days-stale) 0))
        (should (equal (plist-get ticket :comment) "Reviewed"))))))

(ert-deftest jira/ic-comment-age-independent-of-last-issue-edit ()
  (let ((now (date-to-time "2021-11-29 23:59:50")))
    (cl-letf (((symbol-function 'current-time) (lambda () now))
              ((symbol-function 'workbench-jira--fetch-tickets)
               (lambda ()
                 (list (list :key "WB-1" :updated (format-time-string "%F %T"))
                       (list :key "WB-2" :updated "2020-01-01 11:22:33")
                       (list :key "WB-3" :updated "2020-01-01 11:22:33"))))
              ((symbol-function 'workbench-jira--ticket-details)
               (lambda (key)
                 (pcase key
                   ("WB-1" (list :date "Wed, 24 Nov 21"))
                   ("WB-2" (list :parent "WB-20"))
                   (_ nil))))
              ((symbol-function 'workbench-jira--fetch-done) #'ignore)
              ((symbol-function 'workbench-jira--fetch-next) #'ignore)
              ((symbol-function 'workbench-cc--recent-repos) #'ignore)
              ((symbol-function 'workbench-cc--infra-status) #'ignore))
      (pcase-let ((`(,old ,empty ,failed) (plist-get (workbench-cc--collect-all) :tickets)))
        (should (= 5 (plist-get old :days-stale)))
        (should-not (plist-get old :logged-today))
        (should-not (plist-get empty :days-stale))
        (should-not (plist-get empty :comment-unavailable))
        (should (plist-get failed :comment-unavailable))))))

(ert-deftest jira/empty-queries-differ-from-auth-and-malformed-output ()
  (workbench-test-with-temp-dir bin
    (let ((workbench-jira-project "WB")
          (workbench-jira-user "tester")
          (exec-path (cons bin exec-path))
          (temporary-file-directory (file-name-as-directory bin))
          (command (expand-file-name "jira" bin)))
      (with-temp-file command
        (insert "#!/bin/sh\nprintf '\\033[0;31m✗\\033[0m No result found for given query in project \"WB\"\\n' >&2\nexit 1\n"))
      (set-file-modes command #o700)
      (should-not (workbench-jira--fetch-tickets))
      (with-temp-file command (insert "#!/bin/sh\necho 'Login required' >&2\nexit 1\n"))
      (should (equal (workbench-jira--fetch-tickets) '(:error "jira exited 1")))
      (with-temp-file command (insert "#!/bin/sh\necho 'Unexpected command output'\n"))
      (should (workbench-jira-error-p (workbench-jira--fetch-tickets)))
      (should (equal (directory-files bin nil directory-files-no-dot-files-regexp) '("jira"))))))

;;; ── Sentinel error safety ──────────────────────────────────────────────────

(ert-deftest jira/sentinel-kills-buffer-even-on-hook-error ()
  "The shared worker releases its output buffer even when a consumer fails."
  (let (received)
    (workbench-async-eval
     'test-sentinel-cleanup ''(:test t)
     (lambda (result)
       (setq received result)
       (error "Simulated callback error")))
    (let ((output (process-buffer (car (gethash 'test-sentinel-cleanup workbench-async--processes)))))
      (should (workbench-test-wait-for (lambda () received)))
      (should (equal received '(:test t)))
      (should-not (buffer-live-p output))
      (should-not (gethash 'test-sentinel-cleanup workbench-async--processes)))))

;;; ── Cache refresh semantics ───────────────────────────────────────────────

(ert-deftest jira/partial-refresh-does-not-make-stale-tickets-fresh ()
  (let ((workbench-jira--cache nil)
        (workbench-jira--cache-time nil)
        (workbench-jira--field-updates nil)
        (workbench-jira-after-refresh-hook nil)
        (now (current-time)) refreshed)
    (cl-letf (((symbol-function 'current-time) (lambda () now))
              ((symbol-function 'workbench-jira-refresh-sync) (lambda () (setq refreshed t))))
      (workbench-jira-merge-cache '(:tickets ((:key "WB-1"))))
      (setq now (time-add now (seconds-to-time 601)))
      (workbench-jira-merge-cache '(:tickets (:error "offline") :next nil))
      (should (workbench-jira-cache-fresh-p))
      (should (workbench-jira-cache-fresh-p :next))
      (should-not (workbench-jira-cache-fresh-p :tickets))
      (workbench-jira-ensure-cache :tickets)
      (should refreshed))))

(ert-deftest jira/last-client-stops-only-its-automatic-job-and-rejects-late-results ()
  (let ((workbench-jira-project "WB") (workbench-jira-user "fixture")
        (workbench-jira--timer nil) (workbench-jira-external-refresh-p nil)
        (workbench-jira--timer-clients nil) (workbench-jira--timer-request nil)
        cancelled published callbacks)
    (cl-letf (((symbol-function 'workbench-async-eval)
               (lambda (_key _form callback &rest _) (push callback callbacks)))
              ((symbol-function 'workbench-async-cancel) (lambda (key) (push key cancelled)))
              ((symbol-function 'workbench-jira-merge-cache)
               (lambda (data _request) (push data published))))
      (unwind-protect
          (progn
            (workbench-jira-start-timer 'agenda)
            (workbench-jira-start-timer 'manual)
            (workbench-jira-refresh t)
            (workbench-jira-stop-timer 'agenda)
            (should-not cancelled)
            (workbench-jira-stop-timer 'manual)
            (should (equal cancelled '(jira)))
            (workbench-jira-start-timer 'agenda)
            (workbench-jira-refresh t)
            (funcall (cadr callbacks) 'stale)
            (should-not published)
            (workbench-jira-refresh)
            (workbench-jira-stop-timer 'agenda)
            (should (equal cancelled '(jira)))
            (funcall (car callbacks) 'manual)
            (should (equal published '(manual))))
        (workbench-jira-stop-timer)))))

(ert-deftest jira/async-all-failed-keeps-cache-stale ()
  "A failed async refresh neither publishes old data nor marks it fresh."
  (let* ((original '(:tickets ((:key "OLD-1")) :done nil :next nil))
         (workbench-jira--cache original)
         (workbench-jira--cache-time '(1 0 0 0))
         (hook-calls 0)
         (workbench-jira-after-refresh-hook
          (list (lambda () (cl-incf hook-calls)))))
    (cl-letf (((symbol-function 'workbench-async-eval)
               (lambda (_key _form callback &rest _)
                 (funcall callback '(:tickets (:error "offline")
                                     :done (:error "offline")
                                     :next (:error "offline"))))))
      (workbench-jira-refresh))
    (should (eq workbench-jira--cache original))
    (should (equal workbench-jira--cache-time '(1 0 0 0)))
    (should (zerop hook-calls))))

(ert-deftest jira/sync-partial-refresh-clears-empty-and-preserves-failed-fields ()
  "An empty successful response clears tickets while failed fields survive."
  (let* ((original '(:tickets ((:key "OLD-1")) :done ((:key "DONE-1"))
                    :next ((:key "NEXT-1"))))
         (workbench-jira--cache original)
         (workbench-jira--cache-time nil)
         (hook-calls 0)
         (workbench-jira-after-refresh-hook
          (list (lambda () (cl-incf hook-calls)))))
    (cl-letf (((symbol-function 'workbench-jira--fetch-tickets) (lambda () nil))
              ((symbol-function 'workbench-jira--fetch-done)
               (lambda () '(:error "offline")))
              ((symbol-function 'workbench-jira--fetch-next)
               (lambda () '(:error "offline"))))
      (workbench-jira-refresh-sync))
    (should-not (workbench-jira-cache-tickets))
    (should (equal (plist-get workbench-jira--cache :done) '((:key "DONE-1"))))
    (should (equal (plist-get workbench-jira--cache :next) '((:key "NEXT-1"))))
    (should workbench-jira--cache-time)
    (should (= hook-calls 1))
    (should (equal (plist-get original :tickets) '((:key "OLD-1"))))))

(ert-deftest jira/async-missing-fields-do-not-clear-cache ()
  "Partial async result plists preserve fields that were not fetched."
  (let ((workbench-jira--cache '(:tickets ((:key "OLD-1"))
                               :done ((:key "DONE-1")) :next nil))
        (workbench-jira-after-refresh-hook nil)
        (workbench-jira--cache-time nil))
    (cl-letf (((symbol-function 'workbench-async-eval)
               (lambda (_key _form callback &rest _)
                 (funcall callback '(:tickets nil)))))
      (workbench-jira-refresh))
    (should-not (workbench-jira-cache-tickets))
    (should (equal (plist-get workbench-jira--cache :done) '((:key "DONE-1"))))
    (should workbench-jira--cache-time)))

;;; test-jira.el ends here
