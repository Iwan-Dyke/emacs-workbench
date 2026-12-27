;;; test/unit/test-command-centre.el --- Tests for command centre logic -*- lexical-binding: t; -*-

(require 'ert)
(require 'cl-lib)
(require 'test-helper)

(workbench-test-load-module "modules/tools/jira.el")
(workbench-test-load-module "modules/workflows/repos-data.el")
(workbench-test-load-module "modules/workflows/command-centre-data.el")

(ert-deftest cc-data/recent-repos-handle-absent-roots-and-gitfiles ()
  (workbench-test-with-temp-dir root
    (let* ((workbench-jira-code-root (expand-file-name "code" root))
           (repo (expand-file-name "linked" workbench-jira-code-root)))
      (should-not (workbench-cc--recent-repos))
      (make-directory repo t)
      (with-temp-file (expand-file-name ".git" repo) (insert "gitdir: fixture"))
      (cl-letf (((symbol-function 'workbench-shell) (lambda (&rest _) "123")))
        (should (equal (list repo) (workbench-cc--recent-repos)))))))
(workbench-test-load-module "modules/workflows/command-centre-svg.el")

(workbench-test-load-module "modules/workflows/command-centre")

(ert-deftest cc-view/personal-activity-labels-are-explicit-in-text ()
  (with-temp-buffer
    (let ((workbench-cc--buffer-name (buffer-name)))
      (workbench-cc--render-compact
       '(:tickets ((:key "WB-1" :summary "Current" :days-stale 0 :logged-today t)
                   (:key "WB-2" :summary "Waiting" :days-stale 4)
                   (:key "WB-3" :summary "Empty" :days-stale nil)
                   (:key "WB-4" :summary "Offline" :days-stale nil :comment-unavailable t))))
      (dolist (label '("comment today" "comment 4d ago" "no comment" "comment unknown"))
        (should (string-search label (buffer-string))))
      (goto-char (point-min))
      (search-forward "comment 4d ago")
      (should (eq (get-text-property (1- (point)) 'face) 'warning))
      (should (equal (workbench-cc--ticket-on-line) "WB-2")))))

(ert-deftest cc-view/custom-status-labels-match-the-fetched-columns ()
  (with-temp-buffer
    (let ((workbench-cc--buffer-name (buffer-name))
          (workbench-jira-status-wip "Building")
          (workbench-jira-status-next "Prioritised")
          (workbench-jira-status-done "Shipped"))
      (dolist (render '(workbench-cc--render-team-lead workbench-cc--render-compact))
        (funcall render '(:time "today" :wip (:error "Offline") :tickets (:error "Offline")))
        (dolist (label '("BUILDING" "PRIORITISED" "SHIPPED"))
          (should (string-search label (buffer-string))))
        (should-not (string-search "In Progress" (buffer-string)))))))

(ert-deftest cc-data/async-collection-respects-custom-stale-threshold ()
  "The serialized child uses profile thresholds when classifying team tickets."
  (let ((workbench/command-centre-view 'team-lead)
        (workbench-jira-stale-days 7)
        form)
    (cl-letf (((symbol-function 'workbench-async-eval)
               (lambda (_key child-form _callback &rest _)
                 (setq form (copy-tree child-form)))))
      (workbench-cc--async-collect #'ignore))
    ;; Keep production module loading, configuration, and collector selection.
    ;; Replace network inputs only around the final collection expression.
    (let ((collection (car (last form)))
          (updated (format-time-string "%Y-%m-%dT%H:%M:%S%z"
                     (time-subtract (current-time) (days-to-time 10)))))
      (setcar
       (last form)
       `(progn
          (require 'cl-lib)
          (cl-letf (((symbol-function 'workbench-cc--team-tickets-by-status)
                     (lambda (status)
                       (when (equal status workbench-jira-status-wip)
                         (list (list :key "TEST-1" :assignee "Tester"
                                     :updated ,updated)))))
                    ((symbol-function 'workbench-cc--team-ticket-last-comment) #'ignore)
                    ((symbol-function 'workbench-cc--jira-tickets) #'ignore)
                    ((symbol-function 'workbench-cc--infra-status) #'ignore))
            ,collection))))
    (let (data)
      (workbench-async-eval 'test-team-child form (lambda (result) (setq data result)))
      (should (workbench-test-wait-for (lambda () data)))
      (let ((attention (plist-get data :attention)))
        (should (= (length attention) 1))
        (should (equal (plist-get (car attention) :reason) "over 7 days without update"))))))

;;; ── Shared personal Jira cache ────────────────────────────────────────────

(ert-deftest cc-refresh/empty-tickets-clear-shared-cache ()
  "Completing the last ticket removes it from the shared Org data."
  (let* ((workbench/command-centre-view 'ic)
         (workbench-cc--data nil)
         (workbench-cc--fetch-failure-count 0)
         (workbench-jira--timer nil)
         (workbench-jira--timer-clients nil)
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
         (workbench-jira--timer-clients nil)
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
         (workbench-jira--timer-clients nil)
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
         (workbench-jira--timer-clients nil)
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

;;; ── Refresh ownership lifecycle ──────────────────────────────────────────

(defmacro workbench-test-with-command-centre (&rest body)
  "Run BODY with isolated command-centre buffers, timers, and Jira state."
  (declare (indent 0))
  `(let ((workbench-cc--buffer-name (generate-new-buffer-name " *test-cc*"))
         (workbench-cc--timer nil)
         (workbench-cc--latest-refresh nil)
         (workbench-jira--field-updates nil)
         (workbench-cc--data nil)
         (workbench-cc--fetch-failure-count 0)
         (workbench-jira--timer nil)
         (workbench-jira--timer-clients nil)
         (workbench-jira-external-refresh-p nil)
         (workbench-jira-project "TEST")
         (workbench-jira-user "tester")
         (workbench-jira--cache nil)
         (workbench-jira--cache-time nil)
         (workbench-jira-after-refresh-hook nil))
     (unwind-protect
         (save-window-excursion ,@body)
       (when-let* ((buffer (get-buffer workbench-cc--buffer-name)))
         (kill-buffer buffer))
       (dolist (timer (list workbench-cc--timer workbench-jira--timer))
         (when (timerp timer) (cancel-timer timer))))))

(defvar workbench/profile)

(ert-deftest cc-cache/late-board-and-jira-replies-cannot-cross-queues ()
  (workbench-test-with-command-centre
    (let* ((workbench/profile "work")
           (workbench/command-centre-view 'ic)
           (events 0)
           (workbench-jira-after-refresh-hook (list (lambda () (cl-incf events)))))
      (dolist (start '(workbench-cc-refresh workbench-jira-refresh))
        (dolist (change '(workbench/profile workbench-jira-project workbench-jira-user
                          workbench-jira-team-id))
          (let (reply)
            (cl-letf (((symbol-function 'workbench-async-eval)
                       (lambda (_key _form fn &rest _) (setq reply fn))))
              (funcall start))
            (cl-progv (list change) '("changed")
              (funcall reply '(:tickets ((:key "TEST-3")))))
            (should-not workbench-jira--cache)
            (should-not workbench-jira--cache-time)
            (should (zerop events))))))))

(ert-deftest cc-cache/buffer-local-profile-cannot-start-collection ()
  (workbench-test-with-command-centre
    (let ((workbench/profile "personal") (workbench/command-centre-view 'ic)
          (workbench-cc--latest-refresh 17) started)
      (with-temp-buffer
        (setq-local workbench/profile "work")
        (cl-letf (((symbol-function 'workbench-async-eval)
                   (lambda (&rest _) (setq started t)))
                  ((symbol-function 'workbench-cc--collect-all) (lambda () (setq started t)))
                  ((symbol-function 'workbench-jira--fetch-tickets) (lambda () (setq started t)))
                  ((symbol-function 'workbench-jira--fetch-next) #'ignore)
                  ((symbol-function 'workbench-jira--fetch-done) #'ignore))
          (should-error (workbench-cc-refresh) :type 'user-error)
          (should-error (workbench-jira-refresh) :type 'user-error)
          (should-error (workbench-cc-refresh-sync) :type 'user-error)
          (should-error (workbench-jira-refresh-sync) :type 'user-error)
          (should-not started)
          (should (= workbench-cc--latest-refresh 17)))))))

(ert-deftest cc-cache/synchronous-results-also-recheck-the-queue-before-publishing ()
  (workbench-test-with-command-centre
    (let ((workbench/profile "work") (workbench/command-centre-view 'ic))
      (cl-letf (((symbol-function 'workbench-cc--collect-all)
                 (lambda () (setq workbench-jira-project "NEW") '(:tickets ((:key "TEST-1")))))
                ((symbol-function 'workbench-jira--fetch-tickets)
                 (lambda () (setq workbench-jira-user "other") '((:key "NEW-1"))))
                ((symbol-function 'workbench-jira--fetch-next) #'ignore)
                ((symbol-function 'workbench-jira--fetch-done) #'ignore)
                ((symbol-function 'workbench-cc--render-current) #'ignore))
        (workbench-cc-refresh-sync)
        (workbench-jira-refresh-sync)
        (should-not workbench-cc--data)
        (should-not workbench-jira--cache)))))

(ert-deftest cc-cache/older-board-result-cannot-restore-finished-tickets ()
  (workbench-test-with-command-centre
    (let ((workbench/command-centre-view 'team-lead) board jira)
      (cl-letf (((symbol-function 'workbench-cc--async-collect)
                 (lambda (fn) (setq board fn)))
                ((symbol-function 'workbench-async-eval)
                 (lambda (_key _form fn &rest _) (setq jira fn))))
        (workbench-cc-refresh)
        (workbench-jira-refresh))
      (funcall jira '(:tickets nil :next ((:key "WB-5"))))
      (let ((timestamp workbench-jira--cache-time))
        (funcall board '(:tickets ((:key "WB-1"))))
        (should (eq timestamp workbench-jira--cache-time))
        (should (equal (workbench-jira-cache) '(:tickets nil :next ((:key "WB-5")))))))))

(ert-deftest cc-cache/manual-refresh-supersedes-pending-dashboard ()
  (workbench-test-with-command-centre
    (with-current-buffer (get-buffer-create workbench-cc--buffer-name)
      (workbench-cc-mode))
    (let ((workbench/command-centre-view 'team-lead) callback)
      (cl-letf (((symbol-function 'workbench-cc--async-collect)
                 (lambda (fn) (setq callback fn)))
                ((symbol-function 'workbench-cc--collect-team-lead)
                 (lambda () '(:tickets nil :done nil)))
                ((symbol-function 'workbench-cc--render-current) #'ignore))
        (workbench-cc-refresh)
        (workbench-cc-refresh-sync)
        (funcall callback '(:tickets ((:key "OLD-1"))))
        (should (equal workbench-cc--data '(:tickets nil :done nil)))
        (should (equal (workbench-jira-cache) '(:tickets nil)))))))

(ert-deftest cc-cache/late-personal-refresh-can-still-fill-other-queues ()
  (workbench-test-with-command-centre
    (let ((workbench/command-centre-view 'team-lead) jira)
      (cl-letf (((symbol-function 'workbench-async-eval)
                 (lambda (_key _form fn &rest _) (setq jira fn)))
                ((symbol-function 'workbench-cc--collect-team-lead)
                 (lambda () '(:tickets ((:key "WB-9")) :done ((:key "TEAM-1")))))
                ((symbol-function 'workbench-cc--render-current) #'ignore))
        (workbench-jira-refresh)
        (workbench-cc-refresh-sync))
      (should-not (plist-member (workbench-jira-cache) :done))
      (funcall jira '(:tickets ((:key "WB-1")) :done ((:key "WB-3"))))
      (should (equal (workbench-jira-cache-tickets) '((:key "WB-9"))))
      (should (equal (plist-get (workbench-jira-cache) :done) '((:key "WB-3")))))))

(ert-deftest cc-lifecycle/explicit-opening-starts-periodic-refresh ()
  "Opening PACE takes over even when a manual timer is already running."
  (workbench-test-with-command-centre
   (let ((refreshes 0)
         (workbench-jira-refresh-interval 123))
     (workbench-jira-start-timer)
     (cl-letf (((symbol-function 'workbench-cc-refresh)
                (lambda () (cl-incf refreshes))))
       (workbench-cc-open))
     (should (= refreshes 1))
     (should (timerp workbench-cc--timer))
     (should (= (timer--repeat-delay workbench-cc--timer) 123))
     (should workbench-jira-external-refresh-p)
     (should-not workbench-jira--timer)
     (with-current-buffer workbench-cc--buffer-name
       (should (memq #'workbench-cc--cancel-timer-on-kill kill-buffer-hook))))))

(ert-deftest cc-lifecycle/reopening-preserves-active-fallback ()
  "Mode reentry neither duplicates the CC timer nor interrupts Jira fallback."
  (workbench-test-with-command-centre
   (cl-letf (((symbol-function 'workbench-cc-refresh) #'ignore))
     (workbench-cc-open)
     (let ((timer workbench-cc--timer))
       (setq workbench-jira-external-refresh-p nil)
       (workbench-jira-start-timer)
       (let ((fallback workbench-jira--timer))
         (workbench-cc-open)
         (should (eq timer workbench-cc--timer))
         (should (eq fallback workbench-jira--timer))
         (should-not workbench-jira-external-refresh-p))))))

(ert-deftest cc-lifecycle/hidden-owner-keeps-shared-data-current ()
  "A hidden command centre still refreshes the Jira cache used by Org."
  (workbench-test-with-command-centre
   (with-current-buffer (get-buffer-create workbench-cc--buffer-name)
     (workbench-cc-mode))
   (should-not (get-buffer-window workbench-cc--buffer-name))
   (let ((refreshes 0))
     (cl-letf (((symbol-function 'workbench-cc-refresh)
                (lambda () (cl-incf refreshes))))
       (workbench-cc--maybe-refresh))
     (should (= refreshes 1)))))

(ert-deftest cc-lifecycle/killing-owner-cleans-timers-and-restores-agenda ()
  "Killing the canonical CC buffer returns Jira ownership to a live subscriber."
  (workbench-test-with-command-centre
   (workbench-jira-start-timer 'agenda)
   (switch-to-buffer (get-buffer-create workbench-cc--buffer-name))
   (workbench-cc-mode)
   (setq workbench-cc--data '(:time "now"))
   (workbench-cc--on-resize)
   (let ((refresh-timer workbench-cc--timer)
         (resize-timer workbench-view--resize-timer))
     (should (timerp resize-timer))
     (kill-buffer workbench-cc--buffer-name)
     (should-not workbench-cc--timer)
     (should-not (memq refresh-timer timer-list))
     (should-not (memq resize-timer timer-list))
     (should-not workbench-jira-external-refresh-p)
     (should (timerp workbench-jira--timer)))))

(ert-deftest cc-lifecycle/killing-unconfigured-owner-does-not-start-jira ()
  "Returning ownership does not start an unconfigured Jira service."
  (workbench-test-with-command-centre
   (let ((workbench-jira-project nil)
         (workbench-jira-user nil))
     (with-current-buffer (get-buffer-create workbench-cc--buffer-name)
       (workbench-cc-mode))
     (kill-buffer workbench-cc--buffer-name)
     (should-not workbench-jira-external-refresh-p)
     (should-not workbench-jira--timer))))

(ert-deftest cc-lifecycle/canvas-job-failure-labels-the-last-snapshot-until-recovery ()
  (workbench-test-with-command-centre
   (with-current-buffer (get-buffer-create workbench-cc--buffer-name) (workbench-cc-mode))
   (let* ((workbench/command-centre-view 'jira-canvas)
          (snapshot '(:time "12:15" :wip ((:key "WB-1")) :tickets nil))
          (workbench-cc--data snapshot)
          (next nil)
          (renders 0))
     (cl-letf (((symbol-function 'workbench-cc-canvas-available-p) (lambda () t))
               ((symbol-function 'workbench-cc--render-current) (lambda () (cl-incf renders)))
               ((symbol-function 'workbench-cc--async-collect)
                (lambda (callback) (funcall callback next))))
       (workbench-cc-refresh)
       (should (equal (plist-get workbench-cc--data :time) "12:15"))
       (should (plist-get workbench-cc--data :refresh-failed))
       (should-not (plist-member snapshot :refresh-failed))
       (setq next '(:time "12:20" :wip nil :tickets nil))
       (workbench-cc-refresh)
       (should (equal workbench-cc--data next))
       (should (= renders 2))))))

(ert-deftest cc-lifecycle/manual-refresh-honours-the-terminal-fallback ()
  (workbench-test-with-command-centre
   (let ((workbench/command-centre-view 'jira-canvas))
     (cl-letf (((symbol-function 'workbench-cc-canvas-available-p) (lambda () nil))
               ((symbol-function 'workbench-cc--render-current) #'ignore)
               ((symbol-function 'workbench-cc--collect-team-lead)
                (lambda () '(:attention nil :tickets nil)))
               ((symbol-function 'workbench-cc--collect-jira-canvas)
                (lambda () (ert-fail "Unsupported board collector ran"))))
       (workbench-cc-refresh-sync)
       (should (plist-member workbench-cc--data :attention))))))

(ert-deftest cc-lifecycle/live-failures-enable-fallback-and-success-reclaims-it ()
  "Repeated owner failures hand off to Jira until an owner refresh succeeds."
  (workbench-test-with-command-centre
   (with-current-buffer (get-buffer-create workbench-cc--buffer-name)
     (workbench-cc-mode))
   (cl-letf (((symbol-function 'workbench-cc--async-collect)
              (lambda (callback) (funcall callback nil))))
     (dotimes (_ 3) (workbench-cc-refresh)))
   (should (timerp workbench-jira--timer))
   (should-not workbench-jira-external-refresh-p)
   (cl-letf (((symbol-function 'workbench-cc--async-collect)
              (lambda (callback) (funcall callback '(:tickets nil))))
             ((symbol-function 'workbench-cc--render-current) #'ignore))
     (workbench-cc-refresh))
   (should-not workbench-jira--timer)
   (should workbench-jira-external-refresh-p)
   (should (zerop workbench-cc--fetch-failure-count))))

(ert-deftest cc-lifecycle/old-callback-cannot-reclaim-reopened-owner ()
  "A callback from a killed CC generation cannot stop the new owner's fallback."
  (workbench-test-with-command-centre
   (with-current-buffer (get-buffer-create workbench-cc--buffer-name)
     (workbench-cc-mode))
   (let (callback)
     (cl-letf (((symbol-function 'workbench-cc--async-collect)
                (lambda (fn) (setq callback fn))))
       (workbench-cc-refresh))
     (kill-buffer workbench-cc--buffer-name)
     (with-current-buffer (get-buffer-create workbench-cc--buffer-name)
       (workbench-cc-mode))
     (setq workbench-jira-external-refresh-p nil
           workbench-cc--fetch-failure-count 2)
     (workbench-jira-start-timer)
     (let ((fallback workbench-jira--timer))
       (funcall callback '(:tickets nil))
       (should (eq fallback workbench-jira--timer))
       (should-not workbench-jira-external-refresh-p)
       (should (= workbench-cc--fetch-failure-count 2))
       (funcall callback nil)
       (should (eq fallback workbench-jira--timer))
       (should (= workbench-cc--fetch-failure-count 2))))))

(ert-deftest cc-lifecycle/configuration-alone-does-not-start-background-work ()
  (workbench-test-with-command-centre
   (workbench-jira--sync-timer)
   (should-not workbench-jira--timer)
   (should-not workbench-cc--timer)
   (should-not workbench-jira-external-refresh-p)
   (workbench-jira-start-timer 'agenda)
   (let ((jira-timer workbench-jira--timer))
     (workbench-jira-start-timer 'agenda)
     (should (eq jira-timer workbench-jira--timer))
     (workbench-jira-stop-timer 'agenda)
     (should-not workbench-jira--timer)
     (should-not (memq jira-timer timer-list)))))

(ert-deftest cc-lifecycle/close-stops-collection-and-releases-fallback ()
  (workbench-test-with-command-centre
   (with-current-buffer (get-buffer-create workbench-cc--buffer-name)
     (workbench-cc-mode))
   (dotimes (_ 3) (workbench-cc--record-refresh nil))
   (should (timerp workbench-jira--timer))
   (let (cancelled)
     (cl-letf (((symbol-function 'workbench-async-cancel) (lambda (key) (push key cancelled))))
       (workbench-cc-close))
     (should (memq 'cc cancelled)))
   (should-not (get-buffer workbench-cc--buffer-name))
   (should-not workbench-jira--timer)
   (should-not workbench-cc--timer)
   (should-not workbench-jira--timer-clients)))

(ert-deftest cc-data/infra-status-allows-missing-tools ()
  "Collect infrastructure status even when optional commands are absent."
  (let ((exec-path nil))
    (should (equal (workbench-cc--infra-status)
                   '(:colima unavailable :docker unavailable :containers nil :spark unavailable)))))

(ert-deftest cc-data/empty-output-can-mean-healthy ()
  (let ((workbench-jira-spark-url "http://localhost:8888"))
    (cl-letf (((symbol-function 'executable-find) #'identity)
              ((symbol-function 'workbench-shell-or-error)
               (lambda (_dir program &rest args)
                 (if (equal program "curl")
                     (progn
                       (should (member "--fail" args))
                       (should (member "--max-time" args))
                       '(:error "HTTP failure"))
                   '(:ok "")))))
      (should (equal (workbench-cc--infra-status)
                     '(:colima t :docker t :containers nil :spark nil))))))

(ert-deftest cc-data/failed-service-and-missing-tool-have-distinct-states ()
  (cl-letf (((symbol-function 'workbench-cc--probe)
             (lambda (cmd &rest _)
               (pcase cmd
                 ("docker" '(:ok "database\nworker"))
                 ("colima" '(:error "stopped"))))))
    (let ((infra (workbench-cc--infra-status)))
      (should (equal (plist-get infra :containers) '("database" "worker")))
      (should-not (plist-get infra :colima))
      (should (eq (plist-get infra :spark) 'unavailable))
      (should (string-match-p "n/a" (workbench-cc--infra-pip "Spark" (plist-get infra :spark))))
      (should (eq (get-text-property 0 'face (workbench-cc--infra-pip "Colima" nil)) 'error)))))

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

(ert-deftest cc-ui/return-opens-ticket-from-summary-and-redraw-keeps-key ()
  (workbench-test-with-command-centre
    (let ((workbench-cc--data '(:time "now" :wip ((:key "WB-1" :summary "First")
                                                    (:key "WB-2" :summary "Second"))))
          opened)
      (with-current-buffer (workbench-cc--render-team-lead workbench-cc--data)
        (search-forward "Second")
        (cl-letf (((symbol-function 'start-process)
                   (lambda (&rest args) (setq opened (car (last args))))))
          (workbench-cc--open-ticket-at-point))
        (should (equal opened "WB-2"))
        (workbench-cc--render-team-lead '(:time "later" :done ((:key "WB-2" :summary "Second"))))
        (should (equal (get-text-property (point) 'workbench-cc-ticket-key) "WB-2"))))))

(ert-deftest cc-ui/redraw-prefers-the-same-queue-then-follows-a-moved-ticket ()
  (workbench-test-with-command-centre
    (let ((data '(:time "now" :wip ((:key "WB-2" :summary "In progress"))
                  :attention ((:key "WB-2" :reason "Check in" :days 4)))))
      (with-current-buffer (workbench-cc--render-team-lead data)
        (search-forward "Check in")
        (workbench-cc--render-team-lead data)
        (should (string-search "Check in" (thing-at-point 'line t)))
        (workbench-cc--render-team-lead '(:time "later" :done ((:key "WB-2" :summary "Resolved"))))
        (should (string-search "Resolved" (thing-at-point 'line t)))
        (workbench-cc--render-team-lead '(:time "later"))
        (should (= (point) (point-min)))))))

(ert-deftest cc-ui/highlight-follows-tickets-without-covering-the-header ()
  (require 'hl-line)
  (workbench-test-with-command-centre
    (switch-to-buffer (get-buffer-create workbench-cc--buffer-name))
    (workbench-cc-mode)
    (hl-line-mode 1)
    (workbench-cc--render-compact '(:tickets ((:key "WB-1" :summary "Review"))))
    (should (= (overlay-end hl-line-overlay) (overlay-start hl-line-overlay)))
    (workbench-cc-next-ticket)
    (hl-line-highlight)
    (should (eq (overlay-get hl-line-overlay 'window) (selected-window)))
    (should (> (overlay-end hl-line-overlay) (point)))))

(ert-deftest cc-ui/redraw-preserves-each-windows-ticket-and-queue ()
  (dolist (render '(workbench-cc--render-team-lead workbench-cc--render-compact))
    (workbench-test-with-command-centre
      (delete-other-windows)
      (let* ((current '((:key "WB-1" :summary "In progress")))
             (data (list :time "now" :tickets current :wip current
                         :next '((:key "WB-1" :summary "Duplicate"))
                         :done '((:key "WB-3" :summary "Shipped")))))
        (switch-to-buffer (funcall render data))
        (let ((other (split-window-below)))
          (with-selected-window other (search-forward "Duplicate"))
          (search-forward "Shipped")
          ;; A refresh can finish while the user is in a different buffer.
          (with-selected-window (split-window-below)
            (switch-to-buffer (get-buffer-create "*scratch*"))
            (funcall render data)
            (should (equal (buffer-name) "*scratch*")))
          (should (equal (workbench-cc--ticket-on-line) "WB-3"))
          (with-selected-window other
            (should (equal (workbench-cc--ticket-on-line) "WB-1"))
            (should (string-search "Duplicate" (thing-at-point 'line t)))))))))

(ert-deftest cc-ui/svg-chooser-skips-failed-queues-and-private-team-tickets ()
  (let ((workbench-cc--data '(:wip ((:key "WB-3" :summary "Work"))
                              :attention ((:key "WB-3" :reason "Check in"))
                              :tickets ((:key "WB-5" :summary "Private"))
                              :next (:error "Offline")
                              :done ((:key "WB-1" :summary "Done")))))
    (cl-letf (((symbol-function 'completing-read)
               (lambda (_prompt entries &rest _)
                 (should (equal (mapcar #'cdr entries) '("WB-3" "WB-1")))
                 (caar (last entries)))))
      (should (equal (workbench-cc--choose-ticket) "WB-1")))
    (let ((workbench-cc--data '(:tickets (:error "Offline"))))
      (should-error (workbench-cc--choose-ticket) :type 'user-error))))

(ert-deftest cc-ui/team-board-makes-entire-rows-actionable ()
  (workbench-test-with-command-centre
    (let* ((workbench-cc--data
            '(:time "now" :wip ((:key "WB-2" :summary "Editable" :assignee "Owner"
                                 :comment-author "Taylor" :comment-snippet "Reviewed"))
              :attention ((:key "WB-2" :assignee "Owner" :reason "Check in" :days 4))
              :next ((:key "WB-3" :summary "Another")) :done ((:key "WB-1" :summary "Old"))))
           (truncate-partial-width-windows t)
           opened)
      (switch-to-buffer (get-buffer-create workbench-cc--buffer-name))
      (workbench-cc-mode)
      (workbench-cc--render-team-lead workbench-cc--data)
      (should-not truncate-partial-width-windows)
      (should (< (string-search "Check in" (buffer-string)) (string-search "Another" (buffer-string))))
      (search-forward "Reviewed")
      (should (equal (workbench-cc--ticket-on-line) "WB-2"))
      (should (button-at (1- (point))))
      (cl-letf (((symbol-function 'start-process)
                 (lambda (&rest args) (setq opened (car (last args))))))
        (button-activate (button-at (1- (point)))))
      (should (equal opened "WB-2"))
      (goto-char (point-min))
      (call-interactively (key-binding (kbd "TAB")))
      (should (equal (workbench-cc--ticket-on-line) "WB-2"))
      (call-interactively (key-binding [backtab]))
      (should (equal (workbench-cc--ticket-on-line) "WB-1")))))

(ert-deftest cc-ui/all-status-and-shortcut-groups-stay-together ()
  (with-temp-buffer
    (workbench-cc--insert-infra (list :docker t :spark t :colima t) 30)
    (workbench-cc--insert-footer 30)
    (dolist (token '("● Spark" "[TAB] next" "[RET] open" "[R] refresh" "[q] quit"))
      (should (string-search token (buffer-string))))
    (dolist (line (split-string (buffer-string) "\n"))
      (should (<= (string-width line) 30)))))

(ert-deftest cc-ui/resize-uses-the-remaining-window-after-a-client-leaves ()
  (workbench-test-with-command-centre
    (delete-other-windows)
    (let ((workbench/command-centre-view 'team-lead)
          (workbench-cc--data '(:time "now" :wip ((:key "WB-2" :summary "Review"))))
          redraw)
      (switch-to-buffer (get-buffer-create workbench-cc--buffer-name))
      (workbench-cc--render-current)
      (let ((small (split-window-right -30)))
        (set-window-buffer small (current-buffer))
        (workbench-cc--render-current)
        (should (= workbench-cc--last-viewport (window-body-width small)))
        (delete-window small)
        ;; The argument to after-delete-frame-functions is already dead.
        (should (memq #'workbench-cc--on-resize after-delete-frame-functions))
        (cl-letf (((symbol-function 'run-at-time)
                   (lambda (_delay _repeat fn) (setq redraw fn) (timer-create))))
          (workbench-cc--on-resize 'deleted-frame))
        (should redraw)
        (funcall redraw)
        (should (= workbench-cc--last-viewport (window-body-width)))))))

(ert-deftest cc-ui/narrow-team-board-adjusts-to-window-width ()
  (workbench-test-with-command-centre
    (let ((workbench/command-centre-view 'team-lead)
          (workbench-cc--data '(:time "now" :wip ((:key "WB-2" :summary "Testing"))))
          (width 36))
      (switch-to-buffer (get-buffer-create workbench-cc--buffer-name))
      (cl-letf (((symbol-function 'window-body-width) (lambda (&rest _) width)))
        (workbench-cc--render-current)
        (should-not (string-search (make-string width ?─) (buffer-string)))
        (should-not (workbench-cc--needs-resize-p (selected-window)))
        (setq width 140)
        (should (workbench-cc--needs-resize-p (selected-window)))
        (workbench-cc--render-current)
        (should-not (workbench-cc--needs-resize-p (selected-window)))
        (should (string-search (make-string 76 ?─) (buffer-string)))))))

(ert-deftest cc-data/unassigned-active-ticket-needs-an-owner ()
  (let* ((items (workbench-cc--team-attention-items
                 '((:key "WB-2" :assignee "Unassigned" :updated nil)
                   (:key "WB-3" :assignee "" :updated nil)
                   (:key "WB-4" :assignee "Lee" :updated nil)))))
    (should (= 2 (length items)))
    (dolist (item items)
      (should (equal (plist-get item :reason) "Needs an owner")))))

(ert-deftest cc-ui/failed-wip-is-not-a-clean-board ()
  (workbench-test-with-command-centre
    (with-current-buffer (workbench-cc--render-team-lead '(:time "now" :wip (:error "offline")))
      (should (string-match-p "offline" (buffer-string)))
      (should-not (string-match-p "No items need attention" (buffer-string)))
      (should-not (string-match-p "IN PROGRESS (0)" (buffer-string))))))

(ert-deftest cc-ui/entry-points-respect-unrelated-buffers ()
  (workbench-test-with-command-centre
    (let ((notes (get-buffer-create workbench-cc--buffer-name))
          (workbench-cc--data '(:time "today")))
      (with-current-buffer notes (insert "Draft") (set-buffer-modified-p nil))
      (cl-letf (((symbol-function 'workbench-cc-refresh) #'ignore))
        (dolist (open '(workbench-cc-open workbench-cc-redraw))
          (should-error (funcall open) :type 'user-error)
          (should (equal (with-current-buffer notes (buffer-string)) "Draft")))))))

(ert-deftest cc-ui/first-collection-failure-offers-retry ()
  (workbench-test-with-command-centre
    (cl-letf (((symbol-function 'workbench-cc--async-collect)
               (lambda (callback) (funcall callback nil))))
      (workbench-cc-open)
      (should (string-match-p "Press R to retry" (buffer-string))))))

(ert-deftest cc-ui/failed-personal-tickets-enable-fallback-despite-team-data ()
  (workbench-test-with-command-centre
    (let ((workbench/command-centre-view 'team-lead))
      (with-current-buffer (get-buffer-create workbench-cc--buffer-name)
        (workbench-cc-mode))
      (cl-letf (((symbol-function 'workbench-cc--async-collect)
                 (lambda (callback)
                   (funcall callback '(:time "now" :wip nil :tickets (:error "timeout"))))))
        (dotimes (_ 3) (workbench-cc-refresh)))
      (should (timerp workbench-jira--timer))
      (should-not workbench-jira-external-refresh-p)
      (should (equal (plist-get workbench-cc--data :time) "now")))))

(ert-deftest cc-ui/terminal-excludes-svg-and-clears-a-previously-hidden-image ()
  (workbench-test-with-command-centre
    (let ((custom-enabled-themes '(workbench-matrix-terminal))
          (workbench/command-centre-view 'ic)
          (workbench-cc--data '(:time "today" :infra (:containers ("test")))))
      (cl-letf (((symbol-function 'window-body-width) (lambda (&rest _) 950))
                ((symbol-function 'display-graphic-p) (lambda (&optional _) t))
                ((symbol-function 'image-type-available-p) (lambda (_) t))
                ((symbol-function 'workbench-cc--render-svg) (lambda (&rest _) (ert-fail "SVG"))))
        (should-not (nth 2 (workbench-cc--viewport (selected-window))))
        (with-current-buffer (get-buffer-create workbench-cc--buffer-name)
          (workbench-cc-mode)
          (setq workbench-cc--last-viewport '(900 300 1))
          (workbench-cc--theme-changed)
          (should (string-search "Docker" (buffer-string)))
          (should-not (nth 2 workbench-cc--last-viewport)))
        (setq custom-enabled-themes '(workbench-matrix))
        (should (nth 2 (workbench-cc--viewport (selected-window))))))))

(ert-deftest cc-ui/theme-switch-recolours-only-an-existing-image-without-refetch ()
  (workbench-test-with-command-centre
    (let ((workbench/command-centre-view 'ic)
          (workbench-cc--data '(:time "today"))
          draws)
      (cl-letf (((symbol-function 'workbench-cc-refresh)
                 (lambda () (ert-fail "Theme switch started a request")))
                ((symbol-function 'workbench-cc--render-svg)
                 (lambda (&rest args) (push args draws))))
        (run-hooks 'doom-load-theme-hook)
        (should-not (get-buffer workbench-cc--buffer-name))
        (with-current-buffer (get-buffer-create workbench-cc--buffer-name)
          (workbench-cc-mode)
          (setq workbench-cc--last-viewport '(900 300 1))
          (run-hooks 'doom-load-theme-hook)
          (should (equal draws (list (list workbench-cc--data 900 300 1))))
          (setq workbench-cc--last-viewport '(412 300 nil))
          (run-hooks 'doom-load-theme-hook)
          (should (= (length draws) 1)))))))

(defun workbench-test--svg (data width scale &optional zoom)
  "Capture the DOM handed to Emacs without depending on an image library."
  (workbench-test-with-command-centre
    (let (document)
      (cl-letf (((symbol-function 'workbench-cc--theme-colour) (lambda (&rest _) "#123456"))
                ((symbol-function 'svg-image)
                 (lambda (svg &rest _) (setq document svg) 'image))
                ((symbol-function 'insert-image) #'ignore)
                ((symbol-function 'insert-sliced-image) #'ignore))
        (workbench-cc--render-svg data width 960 scale zoom)
        document))))

(ert-deftest cc-svg/font-zoom-scales-type-without-overflow-or-double-backing-scale ()
  (dolist (backing '(1 2))
    (let ((svg (workbench-test--svg '(:time "today") 1920 backing 150)))
      (should (= (dom-attr svg 'width) (* 1920 backing)))
      (should (string-prefix-p "0 0 1280 " (dom-attr svg 'viewBox)))))
  (let ((width 1019) (custom-enabled-themes '(workbench-matrix)))
    (cl-letf (((symbol-function 'window-body-width) (lambda (&rest _) width))
              ((symbol-function 'frame-char-height) (lambda (&rest _) 27))
              ((symbol-function 'display-graphic-p) (lambda (&optional _) t))
              ((symbol-function 'image-type-available-p) (lambda (_) t)))
      (should-not (nth 2 (workbench-cc--viewport (selected-window))))
      (setq width 1020)
      (should (nth 2 (workbench-cc--viewport (selected-window)))))))

(ert-deftest cc-svg/wide-views-use-available-width-for-names-and-standup ()
  (let* ((name "some-extremely-lengthy-repo-name-here")
         (branch "feature/update-customer-schema")
         (data (list :time "today"
                     :repos (list (list :name name :branch branch :dirty 2 :ahead 0
                                        :behind 1 :last-commit "26 minutes ago"))
                     :commits (list (list :repo name :time "26 minutes ago" :msg "Changed files")))))
    (dolist (scale '(1 2))
      (let* ((svg (workbench-test--svg data 1600 scale))
             (labels (mapcar #'dom-text (dom-by-tag svg 'text))))
        (should (= (dom-attr svg 'width) (* 1600 scale)))
        (should (= 2 (cl-count name labels :test #'equal)))
        (dolist (label (list branch "2 changed" "Changed files" "26 minutes ago"))
          (should (member label labels)))))
    (let ((labels (mapcar #'dom-text (dom-by-tag (workbench-test--svg data 680 1) 'text))))
      (should-not (member name labels))
      (should (member "2 changed" labels))
      (should (member "26 minutes ago" labels)))))

(ert-deftest cc-view/sync-label-distinguishes-local-and-unknown-status ()
  (should (equal "?" (workbench-cc--repo-sync '(:state unknown :ahead 0 :behind 0))))
  (should (equal "local" (workbench-cc--repo-sync '(:state clean :ahead 0 :behind 0))))
  (should (equal "↑0 ↓0" (workbench-cc--repo-sync '(:upstream "origin/dev" :ahead 0 :behind 0)))))

(ert-deftest cc-svg/error-and-activity-labels-preserve-queue-boundaries ()
  (let* ((error-text (make-string 140 ?E))
         (data (list :time "today" :next (list :error error-text)
                     :done '((:key "WB-12" :summary "Done"))
                     :tickets '((:key "WB-1" :type "Bug" :summary "Test" :days-stale 6))
                     :infra '(:docker t :colima unavailable :spark nil)))
         (labels (mapcar #'dom-text (dom-by-tag (workbench-test--svg data 680 1) 'text))))
    (should (member "comment 6d ago" labels))
    (should (member "No recent repositories" labels))
    (should (member "Docker up" labels))
    (should (member "Spark down" labels))
    (should (member "Colima n/a" labels))
    (should (seq-some (lambda (s) (string-search "WB-12" s)) labels))
    (should (seq-some (lambda (s) (string-search "EEEE" s)) labels))
    (should-not (seq-some (lambda (s) (string-search error-text s)) labels))))

(ert-deftest cc-ui/tall-svg-covers-all-rows ()
  (workbench-test-with-command-centre
    (let (height rows)
      (cl-letf (((symbol-function 'workbench-cc--viewport) (lambda (_) '(900 300 1)))
                ((symbol-function 'workbench-cc--theme-colour) (lambda (&rest _) "#123456"))
                ((symbol-function 'svg-image)
                 (lambda (svg &rest _) (setq height (dom-attr svg 'height)) 'image))
                ((symbol-function 'insert-image) #'ignore)
                ((symbol-function 'insert-sliced-image)
                 (lambda (_image _string _area count &rest _) (setq rows count))))
        (workbench-cc--render
         (list :time "now" :infra (list :containers (make-list 30 "demo"))))
        (should (> height 900))
        (should (> rows 1))))))

(ert-deftest cc-ui/narrow-windows-terminals-and-no-svg-get-navigable-text ()
  (workbench-test-with-command-centre
    (let ((workbench-cc--data
           '(:time "today" :tickets ((:key "WB-12" :summary "Testing" :comment "Checked"))
             :next (:error "offline")
             :repos ((:name "A long repository" :branch "main" :dirty 0 :ahead 2 :behind 1))
             :commits ((:time "now" :repo "Workbench" :msg "Working"))
             :infra (:docker t :spark unavailable :colima t))))
      (dolist (settings '((399 t t) (1200 nil t) (1200 t nil)))
        (cl-letf (((symbol-function 'window-body-width) (lambda (&rest _) (car settings)))
                  ((symbol-function 'image-type-available-p) (lambda (&rest _) (nth 2 settings)))
                  ((symbol-function 'display-graphic-p) (lambda (&rest _) (cadr settings))))
          (with-current-buffer (workbench-cc--render workbench-cc--data)
            (should-not truncate-lines)
            (should (search-forward "Checked" nil t))
            (should (equal (workbench-cc--ticket-on-line) "WB-12"))
            (workbench-cc--render workbench-cc--data)
            (should (equal (workbench-cc--ticket-on-line) "WB-12"))
            (dolist (text '("offline" "A long repository" "↑2 ↓1" "Working" "Spark n/a" "[RET]"))
              (should (string-search text (buffer-string))))))))))

(ert-deftest cc-ui/empty-account-name-does-not-leak-nil ()
  (let ((user-full-name "  "))
    (should (member (workbench-cc--greeting)
                    '("Good morning" "Good afternoon" "Good evening"))))
  (let ((user-full-name "Taylor Example"))
    (should (string-suffix-p ", Taylor" (workbench-cc--greeting)))))

(provide 'test-command-centre)
;;; test-command-centre.el ends here
