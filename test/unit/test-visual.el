;;; test/unit/test-visual.el --- Tests for visual enhancement module -*- lexical-binding: t; -*-

(require 'ert)
(require 'cl-lib)
(require 'test-helper)

;; Stub lin-mode since the package won't be installed in batch
(unless (fboundp 'lin-mode)
  (defun lin-mode (&optional _arg) nil))
(unless (fboundp 'global-org-modern-mode)
  (defun global-org-modern-mode (&optional _arg) nil))

(workbench-test-load-module "modules/system/visual.el")

;;; ── Lin configuration ──────────────────────────────────────────────────────

(ert-deftest visual/first-dashboard-leaves-highlighting-usable-in-another-buffer ()
  "Exercise the first dashboard before Agenda or another mode loads hl-line."
  ;; This needs a cold Emacs. A previous test can have loaded hl-line already.
  (let ((source (expand-file-name "modules/tools/display.el" doom-user-dir)))
    (with-temp-buffer
      (let ((status
             (call-process
              (expand-file-name invocation-name invocation-directory) nil t nil
              "-Q" "--batch" "-l" source "--eval"
              (prin1-to-string
               '(progn
                  (with-temp-buffer
                    (workbench-view-highlight-rows #'ignore)
                    ;; Lin normally loads hl-line from this buffer's mode hook.
                    (require 'hl-line)
                    (unless (eq hl-line-face 'workbench-dashboard-line)
                      (error "Dashboard lost its local face")))
                  (with-temp-buffer
                    (hl-line-mode 1)
                    (unless (and hl-line-mode (default-boundp 'hl-line-face)
                                 (not (eq hl-line-face 'workbench-dashboard-line)))
                      (error "No independent default for the next buffer"))))))))
        (ert-info ((buffer-string)) (should (equal 0 status)))))))

(ert-deftest visual/dashboard-highlight-keeps-custom-lin-faces-local ()
  (let ((original (bound-and-true-p lin-face)))
    (with-temp-buffer
      (setq-local lin-face 'lin-magenta)
      (workbench-view-highlight-rows #'ignore)
      (should (equal (funcall hl-line-range-function) '(1 . 1)))
      (should (eq lin-face 'lin-magenta))
      (should (eq hl-line-face 'workbench-dashboard-line))
      (setq-local lin-face 'lin-blue)
      (workbench-view-highlight-rows #'ignore)
      (should (eq lin-face 'workbench-selected-row)))
    (should (eq (bound-and-true-p lin-face) original))))

(ert-deftest visual/lin-on-files-and-agenda-without-global-mode ()
  (dolist (hook '(org-agenda-mode-hook dired-mode-hook))
    (should (memq #'lin-mode (default-value hook)))))

(ert-deftest visual/lin-on-repos-mode-hook ()
  "lin-mode is added to workbench-repos-mode-hook."
  (should (memq #'lin-mode (default-value 'workbench-repos-mode-hook))))

(ert-deftest visual/lin-on-cc-mode-hook ()
  "lin-mode is added to workbench-cc-mode-hook."
  (should (memq #'lin-mode (default-value 'workbench-cc-mode-hook))))

;;; ── Hl-line in project dashboard ───────────────────────────────────────────

(ert-deftest visual/hl-line-in-workbench-buffers ()
  "special-mode-hook enables hl-line in *workbench:* buffers."
  ;; The hook adds a lambda that checks buffer name prefix
  (let ((hook-fns (default-value 'special-mode-hook)))
    (should (cl-some #'functionp hook-fns))))

;;; ── Org-modern configuration ───────────────────────────────────────────────

(ert-deftest visual/org-modern-stars-configured ()
  (should (eq org-modern-star 'replace))
  (should (equal org-modern-replace-stars "◉○◈◇▸")))

(ert-deftest visual/org-modern-progress-has-numeric-width ()
  (should (integerp org-modern-progress))
  (should (> org-modern-progress 0)))

(ert-deftest visual/org-modern-checkbox-configured ()
  "org-modern-checkbox is configured with unicode checkboxes."
  (should (bound-and-true-p org-modern-checkbox))
  (should (= (length org-modern-checkbox) 3)))

(ert-deftest visual/org-modern-list-configured ()
  "org-modern-list maps - and + to bullets."
  (should (bound-and-true-p org-modern-list))
  (should (assq ?- org-modern-list))
  (should (assq ?+ org-modern-list)))

(ert-deftest visual/org-modern-table-disabled ()
  "org-modern-table is nil (keep standard org tables)."
  (should-not org-modern-table))

(defvar dimmer-buffer-exclusion-regexps)

(ert-deftest visual/dimmer-keeps-package-and-user-exclusions ()
  (let ((dimmer-buffer-exclusion-regexps (list "my-logs" "Echo")))
    (cl-letf (((symbol-function 'dimmer-mode) #'ignore))
      (workbench-test-load-module "modules/system/visual.el")
      (dolist (name '("my-logs" "Echo" "*Treemacs*" "*vterm*" "*which-key*"))
        (should (seq-some (lambda (re) (string-match-p re name))
                          dimmer-buffer-exclusion-regexps))))))

;;; ── Agenda visual tweaks ───────────────────────────────────────────────────

(ert-deftest visual/agenda-block-separator ()
  "Agenda block separator uses a horizontal line character."
  (should (equal org-agenda-block-separator ?─)))

;;; ── hl-line named function ─────────────────────────────────────────────────

(ert-deftest visual/hl-line-hook-is-named-function ()
  "special-mode-hook uses the named function, not a lambda."
  (should (memq #'workbench--maybe-enable-hl-line (default-value 'special-mode-hook))))

(ert-deftest visual/hl-line-activates-for-workbench-buffers ()
  "workbench--maybe-enable-hl-line enables hl-line in *workbench:* buffers."
  (with-temp-buffer
    (rename-buffer "*workbench:test*" t)
    (special-mode)
    (workbench--maybe-enable-hl-line)
    (should (bound-and-true-p hl-line-mode))))

(ert-deftest visual/hl-line-skips-non-workbench-buffers ()
  "workbench--maybe-enable-hl-line does NOT enable hl-line in other buffers."
  (with-temp-buffer
    (rename-buffer "*Help*" t)
    (special-mode)
    (workbench--maybe-enable-hl-line)
    (should-not (bound-and-true-p hl-line-mode))))

;;; ── Matrix theme font ──────────────────────────────────────────────────────

(ert-deftest visual/matrix-respects-existing-terminals-and-restores-spacing ()
  (let ((saved (default-value 'line-spacing))
        (custom-enabled-themes '(workbench-matrix))
        (workbench--previous-line-spacing :inactive))
    (unwind-protect
        (with-temp-buffer
          (setq major-mode 'vterm-mode)
          (setq-default line-spacing 1)
          (run-hooks 'doom-load-theme-hook)
          (should (equal (default-value 'line-spacing) 2))
          (should-not line-spacing)
          (with-temp-buffer
            (setq major-mode 'vterm-mode)
            (run-hooks 'vterm-mode-hook)
            (should-not line-spacing))
          (run-hooks 'doom-load-theme-hook)
          (setq custom-enabled-themes '(workbench-wayne-tech))
          (run-hooks 'doom-load-theme-hook)
          (should (equal (default-value 'line-spacing) 1))
          (should (equal line-spacing 1))
          (should-not (local-variable-p 'line-spacing)))
      (setq custom-enabled-themes nil)
      (run-hooks 'doom-load-theme-hook)
      (setq-default line-spacing saved))))

(ert-deftest visual/matrix-theme-no-font-override ()
  "Matrix theme should not set font family/height in face overrides."
  (let* ((theme-file (expand-file-name "doom/themes/workbench-matrix-common.el"
                                        workbench-test-root))
         (content (with-temp-buffer
                    (insert-file-contents theme-file)
                    (buffer-string))))
    ;; The face overrides section starts after "Face overrides". Check that
    ;; no (default :family ...) face spec exists there.
    (let ((face-section (when (string-match "Face overrides" content)
                          (substring content (match-beginning 0)))))
      (should face-section)
      (should-not (string-match-p "default.*:family" face-section))
      (should-not (string-match-p "default.*:height" face-section)))))

;;; ── Languages config ───────────────────────────────────────────────────────

(workbench-test-load-module "modules/tools/languages.el")

(ert-deftest visual/markdown-preview-creates-missing-directory ()
  "The first theme load must work before Pandoc has a config directory."
  (let ((workbench/markdown-preview-css
         (expand-file-name "pandoc/preview-theme.css" user-emacs-directory)))
    (workbench/generate-markdown-preview-css)
    (should (file-regular-p workbench/markdown-preview-css))))

(ert-deftest visual/markdown-optional-resources-are-checked-per-render ()
  (let* ((process-environment (copy-sequence process-environment))
         (config (make-temp-file "preview config " t))
         (workbench/markdown-preview-css (expand-file-name "pandoc/theme.css" config))
         (filter (expand-file-name "pandoc/mermaid.lua" config)))
    (unwind-protect
        (progn
          (setenv "XDG_CONFIG_HOME" config)
          (let ((args (workbench--pandoc-arguments)))
            (should (equal (cadr (member "--css" args)) workbench/markdown-preview-css))
            (should-not (member "--lua-filter" args)))
          (write-region "" nil filter nil 'silent)
          (should (equal (cadr (member "--lua-filter" (workbench--pandoc-arguments))) filter))
          (delete-file filter)
          (should-not (member "--lua-filter" (workbench--pandoc-arguments))))
      (delete-directory config t))))

(ert-deftest visual/markdown-read-only-config-uses-static-or-unstyled-output ()
  (let* ((config (make-temp-file "preview" t))
         (workbench/markdown-preview-css (expand-file-name "generated.css" config))
         (fallback (expand-file-name "preview.css" config)))
    (unwind-protect
        (cl-letf (((symbol-function 'workbench/generate-markdown-preview-css)
                   (lambda () (signal 'file-error '("Read only")))))
          (should-not (member "--css" (workbench--pandoc-arguments)))
          (write-region "" nil fallback nil 'silent)
          (should (equal (cadr (member "--css" (workbench--pandoc-arguments))) fallback)))
      (delete-directory config t))))

(ert-deftest visual/markdown-missing-and-failing-pandoc ()
  (should (memq #'workbench--markdown-compile +markdown-compile-functions))
  (cl-letf (((symbol-function 'executable-find) #'ignore))
    (should-not (workbench--markdown-compile 1 1 (current-buffer))))
  (cl-letf (((symbol-function 'executable-find) (lambda (_) "pandoc"))
            ((symbol-function 'workbench--pandoc-arguments) #'ignore)
            ((symbol-function 'call-process-region) (lambda (&rest _) 83)))
    (should-error (workbench--markdown-compile 1 1 (current-buffer)) :type 'user-error)))

(ert-deftest visual/pandoc-paths-not-hardcoded ()
  "Markdown command should not contain hardcoded absolute user paths."
  (let* ((lang-file (expand-file-name "doom/modules/tools/languages.el"
                                       workbench-test-root))
         (content (with-temp-buffer
                    (insert-file-contents lang-file)
                    (buffer-string))))
    (should-not (string-match-p "/Users/" content))
    (should (string-match-p "expand-file-name" content))))

(provide 'test-visual)
;;; test-visual.el ends here
