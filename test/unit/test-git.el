;;; test/unit/test-git.el --- Unit tests for tools/git.el -*- lexical-binding: t; -*-

(require 'test-helper)

(require 'project)
(workbench-test-load-module "modules/tools/files")

;; Magit stubs
(unless (fboundp 'magit-status)
  (defun magit-status (&optional _dir) nil))

;; Define magit-status-mode as a derived mode for `derived-mode-p' checks
(unless (fboundp 'magit-status-mode)
  (define-derived-mode magit-status-mode special-mode "Magit"))

(workbench-test-load-module "modules/tools/git")

(ert-deftest popup-magit/each-toggle-uses-the-current-checkout-and-restores-the-split ()
  "Repos can navigate several checkouts through one workspace."
  (workbench-test-with-temp-dir root
    (save-window-excursion
      (delete-other-windows)
      (split-window-below)
      (let ((workbench--popup-magit-configs (make-hash-table :test 'equal))
            (workbench-test--current-workspace "Repos")
            (status (generate-new-buffer " *status*"))
            (first (expand-file-name "first/" root))
            (second (expand-file-name "second/" root))
            opened)
        (unwind-protect
            (cl-letf (((symbol-function 'magit-status)
                       (lambda (dir)
                         (setq opened dir)
                         (switch-to-buffer status))))
              (with-current-buffer status (magit-status-mode))
              (dolist (dir (list first second))
                (should (zerop (call-process "git" nil nil nil "init" "--quiet" dir)))
                (make-directory (expand-file-name "src" dir))
                (with-temp-buffer
                  (text-mode)
                  (setq default-directory (expand-file-name "src/" dir))
                  (switch-to-buffer (current-buffer))
                  (let ((original (current-window-configuration)))
                    (workbench/toggle-popup-magit)
                    (should (file-equal-p dir opened))
                    (should (eq (workbench--popup-magit-showing-p) status))
                    (should (gethash (workbench-popup-key) workbench--popup-magit-configs))
                    (should (one-window-p))
                    (setq opened nil)
                    (workbench/toggle-popup-magit)
                    (should-not opened)
                    (should (compare-window-configurations original (current-window-configuration)))
                    (should-not (gethash (workbench-popup-key) workbench--popup-magit-configs))
                    (should (buffer-live-p status))))))
          (kill-buffer status))))))

;;; ── Toggle off ─────────────────────────────────────────────────────────────

(ert-deftest popup-magit/toggle-off-removes-config ()
  "Toggling off removes the workspace entry from the hash table."
  (let ((workbench--popup-magit-configs (make-hash-table :test 'equal))
        (workbench-test--current-workspace "alpha"))
    (puthash (workbench-popup-key "alpha") (current-window-configuration) workbench--popup-magit-configs)
    (workbench/toggle-popup-magit)
    (should-not (gethash (workbench-popup-key "alpha") workbench--popup-magit-configs))))

(ert-deftest popup-magit/toggle-off-restores-layout ()
  "Toggling off calls set-window-configuration with the saved config."
  (let ((workbench--popup-magit-configs (make-hash-table :test 'equal))
        (workbench-test--current-workspace "alpha")
        (restored nil)
        (saved-config (current-window-configuration)))
    (puthash (workbench-popup-key "alpha") saved-config workbench--popup-magit-configs)
    (cl-letf (((symbol-function 'set-window-configuration)
               (lambda (c) (setq restored c))))
      (workbench/toggle-popup-magit)
      (should (eq restored saved-config)))))

(ert-deftest popup-magit/activation-clears-only-the-layout-whose-status-was-killed ()
  (save-window-excursion
    (let* ((workbench-test--current-workspace "alpha")
           (workbench--popup-magit-configs (make-hash-table :test 'equal))
           (here (workbench-popup-key)) (other (workbench-popup-key "beta")))
      (with-temp-buffer
        (magit-status-mode)
        (puthash here (current-window-configuration) workbench--popup-magit-configs)
        (puthash other 'other-layout workbench--popup-magit-configs)
        (switch-to-buffer (current-buffer))
        (run-hook-with-args 'persp-activated-functions 'frame)
        (should (gethash here workbench--popup-magit-configs)))
      (run-hook-with-args 'persp-activated-functions 'frame)
      (should-not (gethash here workbench--popup-magit-configs))
      (should (eq 'other-layout (gethash other workbench--popup-magit-configs))))))

;;; ── Showing predicate ──────────────────────────────────────────────────────

(ert-deftest popup-magit/showing-p-true-when-magit-buffer-visible ()
  "showing-p returns non-nil when a magit-status-mode buffer is in a window."
  (let ((buf (get-buffer-create "*workbench-magit:test*")))
    (unwind-protect
        (progn
          (with-current-buffer buf
            (magit-status-mode))
          (set-window-buffer (selected-window) buf)
          (should (workbench--popup-magit-showing-p)))
      (kill-buffer buf))))

(ert-deftest popup-magit/showing-p-false-when-no-magit-buffer ()
  "showing-p returns nil when no magit-status-mode buffer is displayed."
  ;; The *scratch* buffer (or whatever is current) is not magit-status-mode
  (should-not (workbench--popup-magit-showing-p)))

;;; ── Cross-workspace isolation ──────────────────────────────────────────────

(ert-deftest popup-magit/cross-workspace-isolation ()
  "Two workspaces sharing a checkout have independent return layouts."
  (save-window-excursion
    (let ((workbench--popup-magit-configs (make-hash-table :test 'equal))
          (workbench-test--current-workspace "ws-A")
          (editor (window-buffer))
          (status (generate-new-buffer " *status*")))
      (unwind-protect
          (cl-letf (((symbol-function 'magit-status) (lambda (_) (switch-to-buffer status))))
            (with-current-buffer status (magit-status-mode))
            (workbench/toggle-popup-magit)
            (let ((saved (gethash (workbench-popup-key) workbench--popup-magit-configs))
                  (workbench-test--current-workspace "ws-B"))
              (should saved)
              (switch-to-buffer editor)
              (should-not (gethash (workbench-popup-key) workbench--popup-magit-configs))
              (workbench/toggle-popup-magit)
              (should (gethash (workbench-popup-key) workbench--popup-magit-configs))
              (should (eq saved (gethash (workbench-popup-key "ws-A") workbench--popup-magit-configs)))))
        (kill-buffer status)))))

(ert-deftest popup-magit/toggling-off-in-one-ws-preserves-other ()
  "Toggling off in ws-A does not affect ws-B state."
  (let ((workbench--popup-magit-configs (make-hash-table :test 'equal))
        (workbench-test--current-workspace "ws-A"))
    (puthash (workbench-popup-key "ws-A") (current-window-configuration) workbench--popup-magit-configs)
    (puthash (workbench-popup-key "ws-B") (current-window-configuration) workbench--popup-magit-configs)
    (workbench/toggle-popup-magit)
    ;; ws-A cleared, ws-B still present
    (should-not (gethash (workbench-popup-key "ws-A") workbench--popup-magit-configs))
    (should (gethash (workbench-popup-key "ws-B") workbench--popup-magit-configs))))

;;; ── Regression tests ────────────────────────────────────────────────────────

(ert-deftest popup-magit/visible-status-dismisses-without-saved-layout ()
  "Dismiss the visible status window even after its saved layout was lost."
  (save-window-excursion
    (delete-other-windows)
    (let ((workbench--popup-magit-configs (make-hash-table :test 'equal))
          (visible (generate-new-buffer "*visible-status*"))
          (other (generate-new-buffer "*cached-status*")))
      (unwind-protect
          (progn
            (with-current-buffer visible (magit-status-mode))
            (with-current-buffer other (magit-status-mode))
            (set-window-buffer (split-window-below) visible)
            (should (workbench--popup-magit-showing-p))
            (workbench/toggle-popup-magit)
            (should-not (get-buffer-window visible))
            (should (buffer-live-p visible))
            (should (buffer-live-p other)))
        (mapc #'kill-buffer (list visible other))))))

;;; ── Dedicated window fallback ──────────────────────────────────────────────

(ert-deftest popup-magit/toggle-on-clears-dedication-when-all-windows-dedicated ()
  "A temporary popup can use a dedicated window and restore it on return."
  (save-window-excursion
    (delete-other-windows)
    (set-window-dedicated-p (selected-window) t)
    (let ((configs (make-hash-table :test 'equal))
          (editor (window-buffer)))
      (workbench-popup-show configs
                            (lambda ()
                              (should-not (window-dedicated-p))
                              (switch-to-buffer (get-buffer-create "*scratch*"))))
      (workbench-popup-hide configs)
      (should (window-dedicated-p))
      (should (eq editor (window-buffer)))
      (should (zerop (hash-table-count configs))))))

(ert-deftest popup-magit/declining-repository-creation-preserves-the-editor ()
  "Magit returns nil when a user declines to initialise a directory."
  (save-window-excursion
    (delete-other-windows)
    (split-window-below)
    (let ((workbench--popup-magit-configs (make-hash-table :test 'equal))
          (workbench-test--current-workspace "Repos")
          (original (current-window-configuration)))
      (cl-letf (((symbol-function 'magit-status) (lambda (_) nil)))
        (should-error (workbench/toggle-popup-magit) :type 'user-error))
      (should (compare-window-configurations original (current-window-configuration)))
      (should (zerop (hash-table-count workbench--popup-magit-configs))))))

(ert-deftest popup-magit/failure-restores-original-split ()
  (save-window-excursion
    (delete-other-windows)
    (split-window-below)
    (let ((workbench--popup-magit-configs (make-hash-table :test 'equal))
          (workbench-test--current-workspace "Repos")
          (original (current-window-configuration)))
      (cl-letf (((symbol-function 'magit-status) (lambda (_) (user-error "No repository"))))
        (should-error (workbench/toggle-popup-magit) :type 'user-error))
      (should (compare-window-configurations original (current-window-configuration)))
      (should-not (gethash (workbench-popup-key "Repos") workbench--popup-magit-configs)))))

(provide 'test-git)
;;; test/unit/test-git.el ends here
