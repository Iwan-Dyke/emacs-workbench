;;; run-unit-tests.el --- Discover all Workbench ERT suites -*- lexical-binding: t; -*-

(require 'test-helper)

(let ((suites (directory-files (expand-file-name "test/unit/" workbench-test-root)
                               t "\\`test-.*\\.el\\'")))
  (unless suites (error "No Workbench test suites found"))
  (dolist (suite suites) (load suite nil t t)))
(ert-run-tests-batch-and-exit)
