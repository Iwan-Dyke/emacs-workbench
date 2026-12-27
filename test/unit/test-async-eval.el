;;; test/unit/test-async-eval.el --- Tests for tools/async-eval.el -*- lexical-binding: t; -*-

(require 'ert)
(require 'cl-lib)
(require 'test-helper)

;; async-eval is loaded as a foundational module by test-helper.

;;; ── TestExtractResult ───────────────────────────────────────────────────────
;; Parsing the result sexp out of raw child stdout, which may carry noise
;; (obsolete-macro warnings, `message' output) before the result.

(ert-deftest async-eval/extract/clean-output ()
  "Reads the result sexp when stdout contains only the wrapped result."
  (let ((text (concat "\n" workbench-async--result-begin "\n"
                      "(:repos 3 :dirty 1)\n"
                      workbench-async--result-end "\n")))
    (should (equal (workbench-async--extract-result text)
                   '(:repos 3 :dirty 1)))))

(ert-deftest async-eval/extract/ignores-leading-warning-noise ()
  "Leading warning noise before the sentinel is ignored; result parses correctly.
This is the regression: in Emacs 31.1 loading a module emits an obsolete-macro
warning to stdout, which the old point-min `read' mistook for the result."
  (let ((text (concat
               ".config/doom/modules/tools/shell.el: Warning: 'when-let' is an "
               "obsolete macro (as of 31.1); use 'when-let*' instead.\n"
               "Some other message line\n"
               "\n" workbench-async--result-begin "\n"
               "(:ok t :count 42)\n"
               workbench-async--result-end "\n")))
    (should (equal (workbench-async--extract-result text)
                   '(:ok t :count 42)))))

(ert-deftest async-eval/extract/list-of-plists ()
  "Reads a list result (as the repos scan produces) despite leading noise."
  (let ((text (concat "warning: something noisy\n"
                      "\n" workbench-async--result-begin "\n"
                      "((:name \"a\" :state clean) (:name \"b\" :state dirty))\n"
                      workbench-async--result-end "\n")))
    (should (equal (workbench-async--extract-result text)
                   '((:name "a" :state clean) (:name "b" :state dirty))))))

(ert-deftest async-eval/extract/missing-sentinel-returns-nil ()
  "Output without the start sentinel yields nil (treated as unparseable)."
  (should (null (workbench-async--extract-result
                 "just a warning, no result sentinel here")))
  (should (null (workbench-async--extract-result ""))))

(ert-deftest async-eval/extract/non-string-returns-nil ()
  "Non-string input yields nil rather than erroring."
  (should (null (workbench-async--extract-result nil))))

(ert-deftest async-eval/extract/reads-only-first-sexp ()
  "Only the single sexp following the start sentinel is read."
  (let ((text (concat "\n" workbench-async--result-begin "\n"
                      "(:a 1) (:b 2)\n"
                      workbench-async--result-end "\n")))
    (should (equal (workbench-async--extract-result text) '(:a 1)))))

;;; ── TestAsyncEval ────────────────────────────────────────────────────────────
;; End-to-end: spawn a real child Emacs and confirm the callback receives the
;; parsed value even when the child prints noise before `(prin1 result)'.

(ert-deftest async-eval/callback-receives-parsed-result ()
  "A child whose stdout carries leading noise still yields the parsed result."
  (let ((done nil)
        (received 'unset))
    (workbench-async-eval
     'test-noise
     ;; FORM returns the value (new contract). It also writes noise to stdout
     ;; first, mimicking an obsolete-macro warning emitted while FORM runs.
     '(progn
        (princ "Warning: 'when-let' is an obsolete macro (as of 31.1)\n")
        (list :ok t :n 7))
     (lambda (result)
       (setq received result done t))
     20 "test-noise")
    (workbench-test-wait-for (lambda () done))
    (should done)
    (should (equal received '(:ok t :n 7)))))

(ert-deftest async-eval/callback-nil-when-form-returns-nil ()
  "A child whose FORM returns nil yields nil to the callback (round-trips)."
  (let ((done nil)
        (received 'unset))
    (workbench-async-eval
     'test-nil
     '(progn
        (princ "some noisy warning before the result\n")
        nil)
     (lambda (result)
       (setq received result done t))
     20 "test-nil")
    (workbench-test-wait-for (lambda () done))
    (should done)
    (should (null received))))

(ert-deftest async-eval/extract/marker-in-result-string ()
  (let* ((result (concat "A result containing\n" workbench-async--result-end "\nand more text"))
         (output (concat "\n" workbench-async--result-begin "\n"
                         (prin1-to-string result) "\n"
                         workbench-async--result-end "\n")))
    (should (equal (workbench-async--extract-result output) result))))

(ert-deftest async-eval/extract/rejects-missing-end-marker ()
  (should-not (workbench-async--extract-result
               (concat "\n" workbench-async--result-begin "\n(:incomplete t)"))))

(ert-deftest async-eval/replacement-suppresses-old-callback ()
  (let (results)
    (workbench-async-eval 'test-replacement '(sleep-for 10)
                          (lambda (value) (push value results)) 3)
    (workbench-async-eval 'test-replacement ''(:new t)
                          (lambda (value) (push value results)) 3)
    (should (workbench-test-wait-for (lambda () results) 5))
    (should (equal results '((:new t))))))

(ert-deftest async-eval/callback-nil-when-process-cannot-start ()
  (let ((received 'unset))
    (cl-letf (((symbol-function 'make-process)
               (lambda (&rest _) (signal 'file-error '("test spawn failure")))))
      (workbench-async-eval 'test-spawn-failure t
                           (lambda (value) (setq received value))))
    (should (null received))
    (should-not (gethash 'test-spawn-failure workbench-async--processes))))

(ert-deftest async-eval/large-forms-round-trip-without-command-line-limits ()
  (let* ((payload (concat "A\tline\r\nMálaga 🐕" (make-string 175000 ?x)))
         (received nil)
         (done nil))
    (workbench-async-eval
     'test-long (list 'list (list 'length payload) (list 'substring payload 0 17))
     (lambda (value) (setq received value done t)) 10)
    (should (workbench-test-wait-for (lambda () done) 12))
    (should (equal received (list (length payload) (substring payload 0 17))))
    (should-not (gethash 'test-long workbench-async--processes))))

(ert-deftest async-eval/serialized-configuration-is-absent-from-process-list ()
  (let ((name "example-person@example.invalid") command received)
    (let ((print-length 2) (print-level 2))
      (workbench-async-eval
       'test-config (list 'list name "one" "two" "three")
       (lambda (result) (setq received result)) 10)
      (let ((entry (gethash 'test-config workbench-async--processes)))
        (when entry (setq command (process-command (car entry))))))
    (should (workbench-test-wait-for (lambda () received) 4))
    (should (equal received (list name "one" "two" "three")))
    (should command)
    (should-not (seq-some (lambda (arg) (string-search name arg)) command))))

(ert-deftest async-eval/refresh-from-deleted-directory-and-timeout-cleanup ()
  (let ((default-directory (file-name-as-directory (make-temp-name
                                                   (expand-file-name "gone-" temporary-file-directory))))
        results)
    (workbench-async-eval 'test-dir '(list :ok t) (lambda (value) (push value results)) 10)
    (should (workbench-test-wait-for (lambda () results) 5))
    (should (equal results '((:ok t))))
    (workbench-async-eval 'test-dir '(sleep-for 10) (lambda (value) (push value results)) 0.2)
    (let* ((entry (gethash 'test-dir workbench-async--processes))
           (buf (process-buffer (car entry))))
      (should (workbench-test-wait-for (lambda () (= 2 (length results))) 4))
      (should-not (gethash 'test-dir workbench-async--processes))
      (should-not (buffer-live-p buf))
      (should-not (process-live-p (car entry)))
      (should (equal results '(nil (:ok t)))))))

(ert-deftest async-eval/send-error-cleans-up-and-finishes-once ()
  (let (output process results)
    (cl-letf (((symbol-function 'process-send-string)
               (lambda (proc _)
                 (setq process proc output (process-buffer proc))
                 (error "test send failure"))))
      (workbench-async-eval 'send-error t (lambda (value) (push value results))))
    (should (equal results '(nil)))
    (should-not (process-live-p process))
    (should-not (buffer-live-p output))
    (should-not (gethash 'send-error workbench-async--processes))))

(ert-deftest async-eval/replacement-during-send-retains-the-new-owner ()
  (let ((send (symbol-function 'process-send-string)) results replacing)
    (cl-letf (((symbol-function 'process-send-string)
               (lambda (proc text)
                 (if replacing
                     (funcall send proc text)
                   (setq replacing t)
                   (workbench-async-eval 'send-replace ''fresh (lambda (v) (push v results)))
                   (error "original request superseded")))))
      (workbench-async-eval 'send-replace ''old (lambda (v) (push v results))))
    (should (workbench-test-wait-for (lambda () results)))
    (should (equal results '(fresh)))
    (should-not (gethash 'send-replace workbench-async--processes))))

(ert-deftest async-run/output-is-data-including-errors-and-unicode ()
  (let ((argv (list (executable-find "sh") "-c" "printf '%s' \"$1\" >&2; exit 4"
                    "test" "(error \"λ\")"))
        result)
    (workbench-async-run 'raw argv (lambda (&rest args) (setq result args)) :limit 100)
    (should (workbench-test-wait-for (lambda () result)))
    (should (equal result '(4 "(error \"λ\")")))))

(ert-deftest async-run/size-limit-cleans-up-once ()
  (let (results)
    (workbench-async-run 'limit (list (executable-find "printf") "too long")
                         (lambda (&rest args) (push args results)) :limit 3)
    (should (workbench-test-wait-for (lambda () results)))
    (should (equal results '((limit ""))))
    (should-not (gethash 'limit workbench-async--processes))))

(ert-deftest async-run/limit-counts-utf8-bytes-without-returning-a-prefix ()
  (dolist (limit '(3 4))
    (let (result)
      (workbench-async-run 'byte-limit (list (executable-find "printf") "λλ")
                           (lambda (&rest args) (setq result args)) :private t :limit limit)
      (should (workbench-test-wait-for (lambda () result)))
      (should (equal result (if (= limit 4) '(0 "λλ") '(limit ""))))
      (should-not (gethash 'byte-limit workbench-async--processes)))))

(ert-deftest async-eval/private-collectors-isolate-stderr-and-callback-errors ()
  (let (result messages)
    (cl-letf (((symbol-function 'message)
               (lambda (format &rest args) (when format (push (apply #'format format args) messages)))))
      (workbench-async-eval
       'private-form '(progn (message "private-fixture diagnostic") 42)
       (lambda (value) (setq result value) (error "private-fixture callback")))
      (let* ((p (car (gethash 'private-form workbench-async--processes)))
             (sink (process-get p 'workbench-async--stderr)))
        (should (workbench-test-wait-for (lambda () result)))
        (should (equal result 42))
        (should (processp sink))
        (should-not (process-live-p sink))
        (should-not (seq-find (lambda (m) (string-search "private-fixture" m)) messages))))))

(ert-deftest async-run/explicit-cancel-never-delivers ()
  (let (called)
    (workbench-async-run 'cancel (list (executable-find "sleep") "10")
                         (lambda (&rest _) (setq called t)))
    (let* ((entry (gethash 'cancel workbench-async--processes))
           (buffer (process-buffer (car entry))))
      (should (workbench-async-cancel 'cancel))
      (should-not (buffer-live-p buffer))
      (should-not (process-live-p (car entry)))
      (should-not (workbench-async-cancel 'cancel))
      (should-not called))))

(ert-deftest async-run/private-registers-before-input-and-discards-stderr ()
  (let ((send (symbol-function 'process-send-string)) owner during sink result)
    (cl-letf (((symbol-function 'process-send-string)
               (lambda (p text)
                 (setq during (and (eq p owner)
                                   (eq p (car (gethash 'wb-private workbench-async--processes)))))
                 (funcall send p text))))
      (workbench-async-run
       'wb-private (list (executable-find "sh") "-c" "printf 'worker warning' >&2; cat")
       (lambda (status text) (setq result (list status text)))
       :input "λ" :private t
       :started (lambda (proc)
                  (setq owner proc sink (process-get proc 'workbench-async--stderr)))))
    (should during)
    (should (workbench-test-wait-for (lambda () result) 5))
    (should (equal result '(0 "λ")))
    (should sink)
    (should-not (process-live-p sink))
    (should-not (buffer-live-p (process-buffer owner)))
    (should-not (gethash 'wb-private workbench-async--processes))))

(ert-deftest async-run/private-worker-cancel-timeout-and-limit-release-stderr ()
  (dolist (action '(cancel timeout limit))
    (let (sink owner results)
      (unwind-protect
          (progn
            (workbench-async-run
             'wb-cleanup (if (eq action 'limit) (list (executable-find "printf") "four")
                           (list (executable-find "sleep") "6"))
             (lambda (&rest args) (push args results))
             :private t :timeout 0.5 :limit 3
             :started (lambda (p) (setq owner p sink (process-get p 'workbench-async--stderr))))
            (if (eq action 'cancel)
                (progn (workbench-async-cancel 'wb-cleanup) (should-not results))
              (should (workbench-test-wait-for (lambda () results) 4))
              (should (equal results (list (list action "")))))
            (should owner)
            (should sink)
            (should-not (process-live-p owner))
            (should-not (process-live-p sink))
            (should-not (gethash 'wb-cleanup workbench-async--processes)))
        (workbench-async-cancel 'wb-cleanup)))))

(ert-deftest async-run/private-errors-do-not-log-worker-data ()
  (let ((start (symbol-function 'make-process)) messages called)
    (cl-letf (((symbol-function 'message)
               (lambda (format-string &rest args)
                 (when format-string (push (apply #'format format-string args) messages))))
              ((symbol-function 'make-process)
               (lambda (&rest args)
                 (if (equal (plist-get args :command) '("worker-failed"))
                     (error "example-private-path")
                   (apply start args)))))
      (workbench-async-run 'wb-redact '("worker-failed")
                           (lambda (status _) (setq called status) (error "example-private-note"))
                           :private t)
      (should (eq called 'failed))
      (should-not (seq-some (lambda (text) (string-match-p "example-private" text)) messages))
      (should-not (gethash 'wb-redact workbench-async--processes)))))

(provide 'test-async-eval)
;;; test/unit/test-async-eval.el ends here
