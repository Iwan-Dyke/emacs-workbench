;;; test/unit/test-command-centre.el --- Tests for command centre logic -*- lexical-binding: t; -*-

(require 'ert)
(require 'cl-lib)
(require 'test-helper)

(workbench-test-load-module "modules/tools/jira.el")
(workbench-test-load-module "modules/workflows/command-centre-data.el")
(workbench-test-load-module "modules/workflows/command-centre-svg.el")

;; The test load! macro resolves relative to doom-user-dir; use the workflows
;; directory here to load the real controller and its sibling modules.
(let ((doom-user-dir (expand-file-name "modules/workflows/" doom-user-dir)))
  (load (expand-file-name "command-centre.el" doom-user-dir) nil t))

;;; ── Shared personal Jira cache ────────────────────────────────────────────

(ert-deftest cc-refresh/empty-tickets-clear-shared-cache ()
  "Completing the last ticket removes it from the shared Org data."
  (let* ((workbench/command-centre-view 'ic)
         (workbench-cc--data nil)
         (workbench-cc--fetch-failure-count 0)
         (workbench-jira--timer nil)
         (workbench-jira--cache '(:tickets ((:key "OLD-1")) :done nil :next nil))
         (workbench-jira--cache-time nil)
         (hook-calls 0)
         (workbench-jira-after-refresh-hook
          (list (lambda () (cl-incf hook-calls)))))
    (cl-letf (((symbol-function 'workbench-cc--async-collect)
               (lambda (callback) (funcall callback '(:tickets nil :done nil :next nil))))
              ((symbol-function 'workbench-cc--render-current) #'ignore))
      (workbench-cc-refresh))
    (should-not (workbench-jira-cache-tickets))
    (should workbench-jira--cache-time)
    (should (= hook-calls 1))))

(ert-deftest cc-refresh/failed-and-absent-fields-preserve-shared-cache ()
  "An IC refresh never stores an error plist or erases an absent field."
  (let* ((workbench/command-centre-view 'ic)
         (workbench-cc--data nil)
         (workbench-cc--fetch-failure-count 0)
         (workbench-jira--timer nil)
         (workbench-jira--cache '(:tickets ((:key "OLD-1"))
                                           :done ((:key "DONE-1")) :next ((:key "NEXT-1"))))
         (workbench-jira--cache-time nil)
         (workbench-jira-after-refresh-hook nil))
    (cl-letf (((symbol-function 'workbench-cc--async-collect)
               (lambda (callback)
                 (funcall callback '(:tickets ((:key "NEW-1")) :done (:error "offline")))))
              ((symbol-function 'workbench-cc--render-current) #'ignore))
      (workbench-cc-refresh))
    (should (equal (workbench-jira-cache-tickets) '((:key "NEW-1"))))
    (should (equal (plist-get workbench-jira--cache :done) '((:key "DONE-1"))))
    (should (equal (plist-get workbench-jira--cache :next) '((:key "NEXT-1"))))))

(ert-deftest cc-refresh/team-results-keep-personal-scope-after-view-switch ()
  "In-flight team results cannot replace personal done/next after a view change."
  (let ((workbench/command-centre-view 'team-lead)
        (workbench-cc--data nil)
        (workbench-cc--fetch-failure-count 0)
        (workbench-jira--timer nil)
        (workbench-jira--cache '(:tickets ((:key "OLD-1"))
                                          :done ((:key "PERSONAL-1")) :next nil))
        (workbench-jira--cache-time nil)
        (workbench-jira-after-refresh-hook nil)
        callback)
    (cl-letf (((symbol-function 'workbench-cc--async-collect)
               (lambda (fn) (setq callback fn)))
              ((symbol-function 'workbench-cc--render-current) #'ignore))
      (workbench-cc-refresh)
      (setq workbench/command-centre-view 'ic)
      (funcall callback '(:tickets nil :done ((:key "TEAM-1")) :next ((:key "TEAM-2")))))
    (should-not (workbench-jira-cache-tickets))
    (should (equal (plist-get workbench-jira--cache :done) '((:key "PERSONAL-1"))))
    (should-not (plist-get workbench-jira--cache :next))))

(ert-deftest cc-refresh/missing-personal-tickets-do-not-publish-team-cache ()
  "A team-only result without :tickets leaves the shared cache untouched."
  (let* ((workbench/command-centre-view 'team-lead)
         (workbench-cc--data nil)
         (workbench-cc--fetch-failure-count 0)
         (workbench-jira--timer nil)
         (original '(:tickets ((:key "OLD-1")) :done nil :next nil))
         (workbench-jira--cache original)
         (workbench-jira--cache-time '(1 0 0 0))
         (hook-calls 0)
         (workbench-jira-after-refresh-hook
          (list (lambda () (cl-incf hook-calls)))))
    (cl-letf (((symbol-function 'workbench-cc--async-collect)
               (lambda (callback) (funcall callback '(:done ((:key "TEAM-1"))))))
              ((symbol-function 'workbench-cc--render-current) #'ignore))
      (workbench-cc-refresh))
    (should (eq workbench-jira--cache original))
    (should (equal workbench-jira--cache-time '(1 0 0 0)))
    (should (zerop hook-calls))))

(ert-deftest cc-data/infra-status-allows-missing-tools ()
  "Collect infrastructure status even when optional commands are absent."
  (let ((exec-path nil))
    (should (equal (workbench-cc--infra-status)
                   '(:colima nil :containers nil :spark nil)))))

;;; ── Colour math ────────────────────────────────────────────────────────────

(ert-deftest cc-svg/darken-black-stays-black ()
  "Darkening black by any amount stays black."
  (should (equal (workbench-cc--darken "#000000" 0.5) "#000000")))

(ert-deftest cc-svg/darken-white-by-half ()
  "Darkening white by 0.5 gives mid-grey."
  (let ((result (workbench-cc--darken "#ffffff" 0.5)))
    (should (equal result "#808080"))))

(ert-deftest cc-svg/darken-by-zero ()
  "Darkening by 0 returns the same colour."
  (should (equal (workbench-cc--darken "#4fa6ed" 0) "#4fa6ed")))

(ert-deftest cc-svg/darken-by-one ()
  "Darkening by 1 returns black."
  (should (equal (workbench-cc--darken "#4fa6ed" 1) "#000000")))

(ert-deftest cc-svg/darken-nil-returns-fallback ()
  "Darkening nil colour returns fallback."
  (should (equal (workbench-cc--darken nil 0.5) "#333333")))

(ert-deftest cc-svg/lighten-black-by-half ()
  "Lightening black by 0.5 gives mid-grey."
  (let ((result (workbench-cc--lighten "#000000" 0.5)))
    (should (equal result "#808080"))))

(ert-deftest cc-svg/lighten-white-stays-white ()
  "Lightening white by any amount stays white."
  (should (equal (workbench-cc--lighten "#ffffff" 0.5) "#ffffff")))

(ert-deftest cc-svg/lighten-by-zero ()
  "Lightening by 0 returns the same colour."
  (should (equal (workbench-cc--lighten "#4fa6ed" 0) "#4fa6ed")))

(ert-deftest cc-svg/lighten-nil-returns-fallback ()
  "Lightening nil colour returns fallback."
  (should (equal (workbench-cc--lighten nil 0.5) "#444444")))

;;; ── Attention items ────────────────────────────────────────────────────────

(ert-deftest cc-data/attention-items-empty-for-fresh-tickets ()
  "No attention items for tickets updated today."
  (let ((now (format-time-string "%Y-%m-%dT%H:%M:%S%z")))
    (let ((tickets (list (list :key "X-1" :assignee "A" :updated now))))
      (should (null (workbench-cc--team-attention-items tickets))))))

(ert-deftest cc-data/attention-items-flags-stale-14-days ()
  "Tickets stale >14 days get 'two-week rule' reason."
  (let* ((old (format-time-string "%Y-%m-%dT%H:%M:%S%z"
               (time-subtract (current-time) (days-to-time 16))))
         (tickets (list (list :key "X-2" :assignee "B" :updated old))))
    (let ((result (workbench-cc--team-attention-items tickets)))
      (should (= (length result) 1))
      (should (equal (plist-get (car result) :reason) "two-week rule")))))

(ert-deftest cc-data/attention-items-flags-7-days ()
  "Tickets stale >7 days get 'no update 7+ days' reason."
  (let* ((old (format-time-string "%Y-%m-%dT%H:%M:%S%z"
               (time-subtract (current-time) (days-to-time 9))))
         (tickets (list (list :key "X-3" :assignee "C" :updated old))))
    (let ((result (workbench-cc--team-attention-items tickets)))
      (should (= (length result) 1))
      (should (equal (plist-get (car result) :reason) "no update 7+ days")))))

(ert-deftest cc-data/attention-items-flags-3-days ()
  "Tickets stale >3 days get 'may need check-in' reason."
  (let* ((old (format-time-string "%Y-%m-%dT%H:%M:%S%z"
               (time-subtract (current-time) (days-to-time 5))))
         (tickets (list (list :key "X-4" :assignee "D" :updated old))))
    (let ((result (workbench-cc--team-attention-items tickets)))
      (should (= (length result) 1))
      (should (equal (plist-get (car result) :reason) "may need check-in")))))

(ert-deftest cc-data/attention-items-sorted-by-days ()
  "Attention items sorted most stale first."
  (let* ((old-16 (format-time-string "%Y-%m-%dT%H:%M:%S%z"
                   (time-subtract (current-time) (days-to-time 16))))
         (old-5 (format-time-string "%Y-%m-%dT%H:%M:%S%z"
                  (time-subtract (current-time) (days-to-time 5))))
         (tickets (list (list :key "X-A" :assignee "A" :updated old-5)
                        (list :key "X-B" :assignee "B" :updated old-16))))
    (let ((result (workbench-cc--team-attention-items tickets)))
      (should (= (length result) 2))
      (should (equal (plist-get (car result) :key) "X-B")))))

(ert-deftest cc-data/attention-items-skips-nil-days ()
  "Tickets with unparseable dates (nil days) are skipped."
  (let ((tickets (list (list :key "X-5" :assignee "E" :updated "2 hours ago"))))
    (let ((result (workbench-cc--team-attention-items tickets)))
      (should (null result)))))

(ert-deftest cc-data/attention-items-empty-list ()
  "Empty ticket list returns no attention items."
  (should (null (workbench-cc--team-attention-items '()))))

;;; ── Error predicates ───────────────────────────────────────────────────────

(ert-deftest cc-data/error-p-on-error-plist ()
  "error-p returns t for (:error reason) plist."
  (should (workbench-jira-error-p '(:error "fetch failed"))))

(ert-deftest cc-data/error-p-on-normal-list ()
  "error-p returns nil for normal ticket list."
  (should-not (workbench-jira-error-p '((:key "X-1")))))

(ert-deftest cc-data/error-reason-extracts-message ()
  "error-reason returns the reason string."
  (should (equal (workbench-jira-error-reason '(:error "timeout")) "timeout")))

(provide 'test-command-centre)
;;; test-command-centre.el ends here
