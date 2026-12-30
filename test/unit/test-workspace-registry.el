;;; test-workspace-registry.el --- Destination metadata and permissions -*- lexical-binding: t; -*-

(require 'ert)
(require 'cl-lib)
(require 'test-helper)

(ert-deftest registry/built-in-tabs-use-the-same-title-as-home-and-the-workspace-menu ()
  (dolist (expected '((pace . "PACE") (resume . "Resume") (repos . "Repos") (ai . "AI")
                      (files . "Files") (knot . "KNOT") (web . "Web") (slides . "Slides")
                      (agenda . "Agenda") (weeknote . "Weeknote")))
    (let* ((id (car expected)) (name (cdr expected))
           (spec (alist-get id workbench--workspace-destinations)))
      (should (equal (plist-get spec :label) name))
      (should (equal (workbench-workspace-name id) name))
      (should (eq (workbench-workspace-for-name name) id))
      ;; Existing tabs still require an exact match for resource ownership.
      (should-not (workbench-workspace-for-name (downcase name))))))

(ert-deftest registry/renamed-tabs-reserve-both-names-but-only-own-the-live-tab ()
  (let ((workbench--workspace-destinations (copy-tree workbench--workspace-destinations)))
    (setf (plist-get (alist-get 'repos workbench--workspace-destinations) :live-name) "My Git")
    (should (workbench-workspace-name-reserved-p "my git"))
    (should (workbench-workspace-name-reserved-p "REPOS"))
    (should (eq (workbench-workspace-for-name "My Git") 'repos))
    (should-not (workbench-workspace-for-name "my git"))
    (should-not (workbench-workspace-for-name "Repos"))))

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
      (should-error (funcall register "Repos"))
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
