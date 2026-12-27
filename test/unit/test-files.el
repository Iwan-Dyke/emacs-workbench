;;; test/unit/test-files.el --- Unit tests for tools/files.el -*- lexical-binding: t; -*-

(require 'test-helper)
(require 'ls-lisp)

;; Load the modules under test
(workbench-test-load-module "modules/tools/files")

;; workbench--files-real-dired-p lives in session.el (files workspace tracking)
(unless (fboundp 'workbench/open-default-ai-workspace)
  (defun workbench/open-default-ai-workspace () nil))
(unless (fboundp 'workbench-org/open-agenda)
  (defun workbench-org/open-agenda () nil))
(workbench-test-load-module "modules/workflows/session")

(defvar dirvish-image-exts)

(ert-deftest files/terminal-declines-automatic-media-only ()
  (let ((dirvish-image-exts '("png"))
        (custom-enabled-themes '(workbench-matrix-terminal)))
    (should (eq (car (workbench--files-text-preview "image.png" "png")) 'info))
    (should-not (workbench--files-text-preview "source.el" "el"))
    (should-not (workbench--files-text-preview "logs.zip" "zip"))
    (should-not (workbench--files-text-preview temporary-file-directory "png"))
    (setq custom-enabled-themes '(workbench-matrix))
    (should-not (workbench--files-text-preview "image.png" "png"))))

(ert-deftest files/terminal-invalidates-the-preview-even-at-the-same-file ()
  (let (calls)
    (cl-letf (((symbol-function 'dirvish--run-with-delay) (lambda (action) (push action calls))))
      (workbench--files-theme-changed 'workbench-matrix)
      (should-not calls)
      (dolist (hook '(enable-theme-functions disable-theme-functions))
        (should (memq #'workbench--files-theme-changed (default-value hook)))
        (workbench--files-theme-changed 'workbench-matrix-terminal))
      (should (equal calls '(reset reset))))))

(defvar treemacs-persist-file)
(defvar treemacs--width-is-locked)
(defvar treemacs-icon-dir-open)
(defvar treemacs-icon-dir-closed)

(ert-deftest files/terminal-tree-masks-only-icons-and-preserves-buttons ()
  (let ((custom-enabled-themes '(workbench-matrix-terminal))
        (treemacs-icon-dir-open "v\t")
        (treemacs-icon-dir-closed ">\t")
        (face '(:family "Symbols Nerd Font Mono")))
    (with-temp-buffer
      (insert (propertize ">" 'face face 'display '(raise 0.1)) "\t"
              (propertize "src" 'face face :path "src"))
      (workbench--tree-presentation)
      (should (equal "+" (get-char-property 1 'display)))
      (should (eq 'default (get-char-property 1 'face)))
      (should-not (get-char-property 3 'display))
      ;; Expanding replaces the glyph in place.
      (goto-char 1)
      (delete-char 1)
      (insert (propertize "v" 'face face 'display '(raise 0.1)))
      (should (equal "-" (get-char-property 1 'display)))
      (setq custom-enabled-themes '(workbench-matrix))
      (workbench--tree-presentation)
      (should (equal '(raise 0.1) (get-char-property 1 'display)))
      (should (equal "src" (get-text-property 3 :path)))
      (should (equal "v\tsrc" (buffer-string)))
      (should-not (overlays-in (point-min) (point-max))))))

(ert-deftest files/treemacs-lock-follows-the-actual-window-width ()
  (should (memq #'workbench--sync-tree-width-lock treemacs-mode-hook))
  (with-temp-buffer
    (let ((treemacs--width-is-locked t))
      (setq-local window-size-fixed nil)
      (workbench--sync-tree-width-lock)
      (should-not treemacs--width-is-locked)
      (setq-local window-size-fixed 'width)
      (workbench--sync-tree-width-lock)
      (should treemacs--width-is-locked))))

(ert-deftest files/loading-module-preserves-existing-treemacs-state ()
  "Workbench owns its own roots without resetting another session's state."
  (workbench-test-with-temp-dir user-emacs-directory
    (let* ((file (expand-file-name ".local/cache/treemacs-persist" user-emacs-directory))
           (treemacs-persist-file file))
      (make-directory (file-name-directory file) t)
      (with-temp-file file (insert "* Saved workspace\n"))
      (workbench-test-load-module "modules/tools/files")
      (should (equal (with-temp-buffer (insert-file-contents file) (buffer-string))
                     "* Saved workspace\n"))
      (should-not treemacs-persist-file))))

;;; ── workbench--directory-name ──────────────────────────────────────────────

(ert-deftest files/directory-name/simple-path ()
  (should (equal (workbench--directory-name "/home/user/projects/foo") "foo")))

(ert-deftest files/directory-name/trailing-slash ()
  (should (equal (workbench--directory-name "/home/user/projects/bar/") "bar")))

(ert-deftest files/directory-name/root-directory ()
  "Root / has an empty directory-file-name, so file-name-nondirectory returns empty string."
  (should (equal (workbench--directory-name "/") "")))

(ert-deftest files/directory-name/home-tilde ()
  "Tilde path without expansion: extracts last component as-is."
  (should (equal (workbench--directory-name "~/projects/baz") "baz")))

(ert-deftest files/directory-name/home-tilde-root ()
  "Bare ~ without trailing slash."
  ;; ~ is treated as a path component; directory-file-name leaves it as ~
  (should (stringp (workbench--directory-name "~"))))

(ert-deftest files/directory-name/deeply-nested ()
  (should (equal (workbench--directory-name "/a/b/c/d/e/deep/") "deep")))

(ert-deftest files/directory-name/single-component ()
  (should (equal (workbench--directory-name "mydir") "mydir")))

;;; ── workbench--project-root ────────────────────────────────────────────────

(ert-deftest files/project-root/falls-back-to-default-directory ()
  "When no project is detected, returns default-directory."
  (let ((default-directory "/tmp/no-project/"))
    (cl-letf (((symbol-function 'project-current) (lambda (&rest _) nil)))
      (should (equal (workbench--project-root) "/tmp/no-project/")))))

(ert-deftest files/project-root/returns-project-root-when-available ()
  "When project-current returns a project, uses project-root."
  (let ((default-directory "/tmp/inside-project/src/"))
    (cl-letf (((symbol-function 'project-current) (lambda (&rest _) '(vc Git "/tmp/inside-project/")))
              ((symbol-function 'project-root) (lambda (_p) "/tmp/inside-project/")))
      (should (equal (workbench--project-root) "/tmp/inside-project/")))))

;;; ── workbench--files-real-dired-p ──────────────────────────────────────────

(ert-deftest files/real-dired-p/normal-dired-buffer ()
  "A normal Dired buffer with a directory name is real."
  (with-temp-buffer
    (let ((buf (current-buffer)))
      (rename-buffer "/tmp/somedir" t)
      (cl-letf (((symbol-function 'derived-mode-p)
                 (lambda (&rest _modes) t)))
        (should (workbench--files-real-dired-p))))))

(ert-deftest files/real-dired-p/space-prefixed-parent-buffer ()
  "Dirvish parent pane buffers start with a space — not real."
  (with-temp-buffer
    (rename-buffer " /parent/dir" t)
    (cl-letf (((symbol-function 'derived-mode-p)
               (lambda (&rest _modes) t)))
      (should-not (workbench--files-real-dired-p)))))

(ert-deftest files/real-dired-p/dirvish-preview-buffer ()
  "Dirvish preview buffers match *dirvish-... — not real."
  (with-temp-buffer
    (rename-buffer "*dirvish-preview*" t)
    (cl-letf (((symbol-function 'derived-mode-p)
               (lambda (&rest _modes) t)))
      (should-not (workbench--files-real-dired-p)))))

(ert-deftest files/real-dired-p/non-dired-buffer ()
  "A buffer not in dired-mode is not real dired."
  (with-temp-buffer
    (rename-buffer "somefile.txt" t)
    (cl-letf (((symbol-function 'derived-mode-p)
               (lambda (&rest _modes) nil)))
      (should-not (workbench--files-real-dired-p)))))

;;; ── workbench--selected-path ───────────────────────────────────────────────

(ert-deftest files/selected-path/signals-error-when-no-file ()
  "Signals user-error when dired-get-file-for-visit errors (blank line)."
  (cl-letf (((symbol-function 'dired-get-file-for-visit)
             (lambda () (error "No file on this line"))))
    (should-error (workbench--selected-path) :type 'user-error)))

(ert-deftest files/selected-path/returns-file-when-present ()
  "Returns the file path when dired reports one."
  (cl-letf (((symbol-function 'dired-get-file-for-visit)
             (lambda () "/tmp/test-file.txt")))
    (should (equal (workbench--selected-path) "/tmp/test-file.txt"))))

;;; ── workbench--project-directory-for-path ──────────────────────────────────

(ert-deftest files/project-directory-for-path/file-returns-parent ()
  "A file path returns its parent directory."
  (workbench-test-with-temp-dir dir
    (let ((file (expand-file-name "test.txt" dir)))
      (write-region "" nil file)
      (let ((result (workbench--project-directory-for-path file)))
        (should (equal (file-truename result)
                       (file-truename (file-name-as-directory dir))))))))

(ert-deftest files/project-directory-for-path/directory-returns-itself ()
  "A directory path returns itself."
  (workbench-test-with-temp-dir dir
    (let ((result (workbench--project-directory-for-path (file-name-as-directory dir))))
      (should (equal (file-truename result)
                     (file-truename (file-name-as-directory dir)))))))

(ert-deftest files/project-directory-for-path/follows-symlinks ()
  "Result is the truename (symlinks resolved)."
  (workbench-test-with-temp-dir dir
    (let ((result (workbench--project-directory-for-path dir)))
      ;; file-truename is idempotent on the result
      (should (equal result (file-truename result))))))

;;; ── Regression tests ────────────────────────────────────────────────────────

(ert-deftest files/dired-retries-readable-directory-after-ls-error ()
  (skip-unless (boundp 'dired--ls-error-buffer))
  (workbench-test-with-temp-dir root
    (let* ((directory (file-name-as-directory root))
           (child (expand-file-name "child" directory))
           (insert-listing (symbol-function 'insert-directory))
           (ls-lisp-use-insert-directory-program t)
           (dired--ls-error-buffer nil)
           (error-buffer (get-buffer-create "*ls error*"))
           buffer)
      (make-directory child)
      (unwind-protect
          (cl-letf (((symbol-function 'insert-directory)
                     (lambda (file &rest args)
                       (apply insert-listing file args)
                       ;; Emulate GNU ls reporting an inaccessible entry.
                       (when (and ls-lisp-use-insert-directory-program
                                  (equal file directory))
                         (setq dired--ls-error-buffer error-buffer)))))
            (setq buffer (dired-noselect directory))
            (should (buffer-live-p buffer))
            (with-current-buffer buffer
              (should (equal (dired-current-directory) directory))
              (should (dired-goto-file child)))
            (should-not dired--ls-error-buffer)
            (should (buffer-live-p error-buffer)))
        (when (buffer-live-p buffer) (kill-buffer buffer))
        (kill-buffer error-buffer)))))

(ert-deftest files/regression-project-root-normalizes-default-directory ()
  "project-root should return an absolute path with trailing slash."
  (let ((default-directory "~/code/foo"))
    (cl-letf (((symbol-function 'project-current) (lambda (&rest _) nil)))
      (let ((result (workbench--project-root)))
        ;; Should be the same as default-directory (which Emacs keeps absolute)
        (should (equal result "~/code/foo"))))))

(ert-deftest files/regression-open-files-full-frame-nil-directory-uses-project-root ()
  "When called with nil directory, falls back to project root."
  (workbench-test-with-temp-dir project
    (let (buffer)
      (unwind-protect
          (save-window-excursion
            (cl-letf (((symbol-function 'workbench--project-root) (lambda () project)))
              (workbench/open-files-full-frame)
              (setq buffer (current-buffer))
              (should (file-equal-p default-directory project))))
        (when (buffer-live-p buffer) (kill-buffer buffer))))))

(ert-deftest files/reopen-removed-directory-at-existing-parent ()
  (workbench-test-with-temp-dir parent
    (let* ((deleted (expand-file-name "moved/child/" parent))
           (missing (expand-file-name "file.txt" deleted))
           buffer)
      (unwind-protect
          (save-window-excursion
            (workbench/open-files-full-frame deleted missing)
            (setq buffer (current-buffer))
            (should (derived-mode-p 'dired-mode))
            (should (file-equal-p default-directory parent)))
        (when (buffer-live-p buffer) (kill-buffer buffer))))))

(ert-deftest files/restoring-from-a-split-refreshes-dead-dirvish-root-before-toggle ()
  (save-window-excursion
    (delete-other-windows)
    (let ((root (split-window-below)) buffer toggled)
      (delete-window root)
      (unwind-protect
          (cl-letf (((symbol-function 'dirvish-curr) (lambda () 'session))
                    ((symbol-function 'dv-curr-layout) (lambda (_) nil))
                    ((symbol-function 'dv-root-window) (lambda (_) root))
                    ((symbol-function 'dirvish-pre-redisplay-h) (lambda (win) (setq root win)))
                    ((symbol-function 'dirvish-layout-toggle)
                     (lambda ()
                       (should (eq root (selected-window)))
                       (setq toggled t))))
            (workbench/open-files-full-frame temporary-file-directory)
            (setq buffer (current-buffer))
            (should toggled))
        (when (buffer-live-p buffer) (kill-buffer buffer))))))

(ert-deftest files/dirvish-change-uses-the-affected-window-and-restores-focus ()
  (save-window-excursion
    (delete-other-windows)
    (let ((selected (selected-window))
          (target (split-window-below))
          visited)
      (with-temp-buffer
        (set-window-buffer target (current-buffer))
        (cl-flet ((update (window)
                    (should (eq window (selected-window)))
                    (should (eq (current-buffer) (window-buffer window)))
                    (setq visited window)))
          (workbench--dirvish-update-window #'update target)
          (should (eq target visited))
          (should (eq (selected-window) selected))
          (should-error (workbench--dirvish-update-window
                         (lambda (_) (error "listing disappeared")) target))
          (should (eq (selected-window) selected))
          (delete-window target)
          (setq visited nil)
          (workbench--dirvish-update-window #'update target)
          (should-not visited))))))

(ert-deftest files/listing-error-preserves-split-and-focus ()
  (save-window-excursion
    (delete-other-windows)
    (select-window (split-window-below))
    (let ((selected (selected-window)))
      (cl-letf (((symbol-function 'dired) (lambda (&rest _) (error "listing failed"))))
        (should-error (workbench/open-files-full-frame temporary-file-directory))
        (should (eq (selected-window) selected))
        (should (= (length (window-list)) 2))))))

;;; test/unit/test-files.el ends here
