;;; test-workspace-registry.el --- Destination metadata and permissions -*- lexical-binding: t; -*-

(require 'ert)
(require 'cl-lib)
(require 'test-helper)

(ert-deftest registry/destinations-reserve-names-without-running-commands ()
  (let ((workbench--workspace-destinations (copy-tree workbench--workspace-destinations))
        (workbench-workspace-change-hook nil)
        (workbench/profile "personal") (calls 0))
    (let ((register (lambda (name)
                      (workbench-register-workspace 'example :name name :key "z"
                        :label "Example" :description "Synthetic" :icon 'example
                        :profiles '("personal")
                        :command (lambda () (cl-incf calls))
                        :status (lambda () (cl-incf calls))))))
      (funcall register "Example")
      (funcall register "Example")
      (should-error (funcall register "repos"))
      (should (= 1 (cl-count 'example workbench--workspace-destinations :key #'car)))
      (should (eq (workbench-workspace-for-name "Example" t) 'example))
      (should (workbench-workspace-available-p 'example))
      (should-not (workbench-workspace-available-p 'pace))
      (with-temp-buffer
        (setq-local workbench/profile "work")
        (should-not (workbench-workspace-available-p 'pace))
        (should-not (workbench-workspace-available-p 'example)))
      (setq workbench/profile "work")
      (should (workbench-workspace-available-p 'pace))
      (should-not (workbench-workspace-available-p 'example))
      (should-not (workbench-workspace-available-p 'resume))
      (should (zerop calls)))))

(ert-deftest registry/rejects-conflicting-keys-and-unknown-profiles ()
  (let ((workbench--workspace-destinations (copy-tree workbench--workspace-destinations))
        (workbench-workspace-change-hook nil))
    (dolist (option '((:key "a") (:key "j") (:profiles ("other")) (:name "Home")))
      (should-error (apply #'workbench-register-workspace 'example
                           :label "Example" :description "Synthetic" :icon "Z"
                           :command #'ignore option)))
    (dolist (bad '(nil "" " " "a\nb" 90))
      (should-error (workbench-register-workspace 'example :label "Example"
                      :description "Synthetic" :icon bad :command #'ignore)))
    (should-not (assq 'example workbench--workspace-destinations))))

;;; test-workspace-registry.el ends here
