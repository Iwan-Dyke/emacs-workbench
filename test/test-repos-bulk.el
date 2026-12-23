;;; test-repos-bulk.el --- Optional real-time Git queue rehearsal -*- lexical-binding: t; -*-

;; Run with "just test-repos-bulk".  The regular suite tests timer races
;; on a simulated clock.  This check uses the production timers and Git.
(require 'test-helper)
(workbench-test-load-module "modules/workflows/repos")

(ert-deftest repos-bulk/real-local-fetch-then-fast-forward ()
  (workbench-test-with-temp-dir root
    (let* ((base (expand-file-name "upstream" root))
           (active (expand-file-name "checkouts" root))
           (workbench-repos-roots (list active))
           (workbench-repos--buffer-name "*local pacing test*")
           (workbench-repos-after-pull-hook nil)
           (process-environment (append '("GIT_ALLOW_PROTOCOL=file" "GIT_TERMINAL_PROMPT=0"
                                          "GIT_CONFIG_GLOBAL=/dev/null" "GIT_CONFIG_NOSYSTEM=1")
                                        process-environment))
           (count 127)
           (git-job (symbol-function 'workbench-repos--git-job))
           (start (float-time)) launches marks)
      (cl-labels
          ((git (dir &rest args)
             (should (zerop (apply #'call-process "git" nil nil nil "-C" dir "-c"
                                   "user.name=Example" "-c" "user.email=example@example.invalid" args))))
           (await-batch (kind)
             (let ((deadline (+ (float-time) 120 (* count workbench-repos-network-interval))))
               (while (and workbench-repos--fetch-in-progress (< (float-time) deadline))
                 (accept-process-output nil 0.2))
               (should-not workbench-repos--fetch-in-progress)
               (should-not workbench-repos--failures)
               (message "After %s, %d total launches in %.3fs, minimum gap %.5fs"
                        kind (length launches) (- (float-time) start)
                        (cl-loop for (a b) on launches while b minimize (- a b))))))
        (make-directory active)
        (git root "init" "-q" "-b" "main" base)
        (git base "commit" "--quiet" "--allow-empty" "-m" "sample")
        (dotimes (i count)
          (git active "clone" "-q" base (format "repo-%03d" i)))
        (git base "commit" "--quiet" "--allow-empty" "-m" "incoming")
        (let ((scan (float-time)))
          (workbench-repos-refresh)
          (while (gethash 'repos workbench-async--processes)
            (accept-process-output nil 0.1))
          (message "Scanned %d local checkouts in %.3fs" count (- (float-time) scan)))
        (should (= count (length workbench-repos--statuses)))
        (add-hook 'workbench-repos-after-pull-hook (lambda (path) (push path marks)))
        (setq start (float-time))
        (cl-letf (((symbol-function 'workbench-repos--git-job)
                   (lambda (&rest args)
                     (push (float-time) launches)
                     (when (zerop (% (length launches) 20))
                       (message "Launch %d at %.3fs" (length launches) (- (float-time) start)))
                     (apply git-job args))))
          (workbench-repos-fetch-all)
          (await-batch 'fetch)
          (should (= count (length (workbench-repos--pullable workbench-repos--statuses))))
          (workbench-repos-pull-all)
          (await-batch 'pull))
        (should (= (* 2 count) (length launches)))
        (should (= count (length (delete-dups marks))))
        (should (cl-every (lambda (r) (and (zerop (plist-get r :behind))
                                            (equal "incoming" (plist-get r :last-msg))))
                          workbench-repos--statuses))
        ;; Allow for the timestamp probes on opposite sides of a function call.
        (should (cl-loop for (a b) on launches while b
                         always (>= (- a b) (- workbench-repos-network-interval 0.002))))))))

;;; test-repos-bulk.el ends here
