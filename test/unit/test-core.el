;;; test/unit/test-core.el --- Unit tests for system/core.el -*- lexical-binding: t; -*-

(require 'test-helper)
(require 'check-declare)

(ert-deftest core/test-helper/a-compiled-sibling-cannot-shadow-source ()
  (workbench-test-with-temp-dir dir
    (let ((doom-user-dir (file-name-as-directory dir)))
      (dolist (file '("outer" "inner"))
        (let ((path (expand-file-name (concat file ".el") dir)))
          (with-temp-file path
            (insert ";;; -*- lexical-binding: t; -*-\n(error \"Loaded obsolete bytecode\")\n"))
          (should (byte-compile-file path))
          (with-temp-file path
            (insert (if (equal file "outer") "(load! \"inner\")\n" "(ignore)\n")))))
      (should (workbench-test-load-module "outer"))
      (should (workbench-test-load-module "outer.el")))))

(ert-deftest core/modules/declared-functions-have-a-source ()
  "Catch renamed and moved functions across the production module tree.
Package declarations are also checked when the dependency is installed."
  (should-not (check-declare-directory (expand-file-name "doom/modules" workbench-test-root))))

(ert-deftest core/profile/daemon-beats-stale-environment ()
  (should (equal "work" (workbench--detect-profile "workbench-work" "personal"))))

(ert-deftest core/profile/overrides-see-the-registry-in-precedence-order ()
  (let ((workbench/profile "work") seen)
    (cl-letf (((symbol-function 'workbench--load-profile-file)
               (lambda (file)
                 (should (workbench-workspace-available-p 'pace))
                 (push file seen))))
      (workbench--load-profile-settings))
    (should (equal (nreverse seen) '("work.el" "local.el" "secrets.el")))))

(ert-deftest core/test-helper/required-features-fail-loudly ()
  (should-error (require 'workbench-missing-dependency-for-test) :type 'file-missing)
  (should-not (require 'workbench-missing-dependency-for-test nil t)))

;;; ── Daemon name detection ──────────────────────────────────────────────────

(ert-deftest core/profile/daemon-workbench-personal ()
  "Daemon name 'workbench-personal' yields profile 'personal'."
  (should (equal (workbench--detect-profile "workbench-personal" nil)
                 "personal")))

(ert-deftest core/profile/daemon-workbench-work ()
  "Daemon name 'workbench-work' yields profile 'work'."
  (should (equal (workbench--detect-profile "workbench-work" nil)
                 "work")))

(ert-deftest core/profile/daemon-unknown-falls-back-to-personal ()
  "Unknown daemon name (workbench-foo) falls back to 'personal'."
  (should (equal (workbench--detect-profile "workbench-foo" nil)
                 "personal")))

;;; ── Non-workbench daemon / env var fallback ────────────────────────────────

(ert-deftest core/profile/non-workbench-daemon-uses-env ()
  "Non-workbench daemon name uses WORKBENCH_PROFILE env var."
  (should (equal (workbench--detect-profile "server" "work")
                 "work")))

(ert-deftest core/profile/non-workbench-daemon-env-personal ()
  "Non-workbench daemon name with env set to personal."
  (should (equal (workbench--detect-profile "server" "personal")
                 "personal")))

(ert-deftest core/profile/non-workbench-daemon-env-unknown ()
  "Non-workbench daemon name with unknown env value falls back to personal."
  (should (equal (workbench--detect-profile "server" "staging")
                 "personal")))

;;; ── No daemon, no env var ──────────────────────────────────────────────────

(ert-deftest core/profile/no-daemon-no-env-defaults-personal ()
  "No daemon, no env var → defaults to 'personal'."
  (should (equal (workbench--detect-profile nil nil)
                 "personal")))

(ert-deftest core/profile/no-daemon-env-work ()
  "No daemon but env var set to 'work'."
  (should (equal (workbench--detect-profile nil "work")
                 "work")))

(ert-deftest core/profile/daemon-t-no-env ()
  "Daemon returns t (non-string) with no env → defaults to personal."
  (should (equal (workbench--detect-profile t nil)
                 "personal")))

(ert-deftest shell/missing-command-and-directory ()
  (let ((missing "workbench-missing-tool-29adf"))
    (should-not (workbench-shell nil missing))
    (should (equal (workbench-shell-or-error nil missing)
                   (list :error (concat missing " not found")))))
  (workbench-test-with-temp-dir dir
    (let ((gone (expand-file-name "gone" dir)))
      (should-not (workbench-shell gone "pwd"))
      (should (eq :error (car (workbench-shell-or-error gone "pwd")))))))

(ert-deftest shell/signal-is-a-failure ()
  (cl-letf (((symbol-function 'call-process) (lambda (&rest _) "Terminated")))
    (should-not (workbench-shell nil "sh"))
    (should (equal (workbench-shell-or-error nil "sh")
                   '(:error "sh: Terminated")))))

(ert-deftest shell/diagnostics-are-not-data ()
  (should (equal (workbench-shell nil "sh" "-c" "echo warning >&2; echo data")
                 "data"))
  (should (equal (workbench-shell-or-error nil "sh" "-c" "echo warning >&2")
                 '(:ok "")))
  (should-not (workbench-shell nil "sh" "-c" "exit 0"))
  (should (equal (workbench-shell-or-error nil "sh" "-c" "exit 7")
                 '(:error "sh exited 7"))))

(provide 'test-core)
;;; test-core.el ends here
