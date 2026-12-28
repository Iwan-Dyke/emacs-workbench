;;; test-knot-slides.el --- Saved note to in-memory preview -*- lexical-binding: t; -*-

(require 'knot-test-helper)
(workbench-test-load-module "modules/workflows/slides")

(ert-deftest knot-slides/reader-commands-and-preview-follow-mode-lifetime ()
  (with-temp-buffer
    (workbench-knot-reader-mode 1)
    (should (eq #'workbench-knot-return (lookup-key workbench-knot-reader-mode-map (kbd "C-c C-g"))))
    (should (eq #'workbench-knot-preview-slides
                (lookup-key workbench-knot-reader-mode-map (kbd "C-c C-p"))))
    (should (eq #'workbench-knot-preview-slides workbench-slides-buffer-preview-function))
    (workbench-knot-reader-mode -1)
    (should-not workbench-slides-buffer-preview-function)))

(defmacro workbench-test-with-note (format body &rest forms)
  (declare (indent 2))
  `(save-window-excursion
     (with-temp-buffer
       (switch-to-buffer (current-buffer))
       (let* ((reader (current-buffer))
              (model (json-parse-string
                      "{\"nodes\":{\"n\":{\"type\":\"note\",\"title\":\"Demo\",\"revision\":\"rev-one\"}},
                        \"sources\":{\"rev-one\":{\"body\":\"body-key\",\"note\":\"n\"}},\"bodies\":{}}"))
              (config (list workbench/profile temporary-file-directory "/usr/bin/python3"))
              (s (make-workbench-knot--session :config config :model model))
              (workbench-knot--current s))
         (puthash "format" ,format (workbench-knot--get s "sources" "rev-one"))
         (puthash "body-key" ,body (workbench-knot--get s "bodies"))
         (cl-letf (((symbol-function 'workbench-knot--configuration) (lambda () config))
                   ((symbol-function 'workbench-slides--open-file-or-resume)
                    (lambda (&rest _) (ert-fail "Resumed an unrelated deck"))))
           (workbench-knot--populate s reader "n" "rev-one" nil)
           (unwind-protect (progn ,@forms)
             (with-current-buffer reader (set-buffer-modified-p nil))))))))

(ert-deftest knot-slides/preview-excludes-notes-and-returns-without-file-io ()
  (workbench-test-with-note "org"
      "* One\nPublic\n** Notes\nHidden\n* COMMENT Hidden\n* Invisible :noexport:\nHidden\n* Two\nSecond"
    (let (asked)
      (cl-letf (((symbol-function 'yes-or-no-p) (lambda (msg) (setq asked msg) t))
                ((symbol-function 'write-region) (lambda (&rest _) (ert-fail "Wrote a file")))
                ((symbol-function 'workbench-slides--read) (lambda (_) (ert-fail "Read a file"))))
        (call-interactively #'workbench/open-slides))
      (should (string-search "rev-one" asked))
      (should (string-search "2 public slides" asked))
      (should (derived-mode-p 'workbench-slides-mode))
      (cl-letf (((symbol-function 'window-body-width) (lambda (&rest _) 150)))
        (let ((header (workbench-slides--header)))
          (should (string-search "E export PNGs" header))
          (should (string-search "e note" header))
          (should-not (string-search "examples" header))))
      (cl-letf (((symbol-function 'window-body-width) (lambda (&rest _) 48)))
        (let ((header (workbench-slides--header)))
          (should (string-search "q return" header))
          (should (<= (string-width header) 48))))
      (should-not (plist-get workbench-slides--deck :file))
      (should (string-search "Public" (buffer-string)))
      (should-not (string-search "Hidden" (prin1-to-string workbench-slides--deck)))
      (workbench-slides-next)
      (should (equal "Two" (plist-get (workbench-slides--page) :title)))
      (should-error (workbench-slides-reload) :type 'user-error)
      (workbench-slides-quit)
      (should (eq (current-buffer) reader))
      (should-not (buffer-modified-p)))))

(ert-deftest knot-slides/markdown-hides-annotations-and-preview-ends-with-owner ()
  (workbench-test-with-note "markdown" "# Opening\nPublic\n<!-- Secret -->\n---\n# Finish\nDone"
    (cl-letf (((symbol-function 'yes-or-no-p) (lambda (_) t)))
      (workbench-knot-preview-slides)
      (let ((preview (current-buffer)))
        (should (= 2 (length (workbench-slides--pages))))
        (should-not (string-search "Secret" (prin1-to-string workbench-slides--deck)))
        (with-current-buffer reader (text-mode))
        (should-not (buffer-live-p preview))))))

(ert-deftest knot-slides/rechecks-after-prompt-and-before-export ()
  (workbench-test-with-note "org" "* One\nPublic"
    (cl-letf (((symbol-function 'yes-or-no-p) (lambda (_) (setq workbench-knot--conflict t))))
      (should-error (workbench/open-slides) :type 'user-error)
      (should (eq (current-buffer) reader)))
    (setq workbench-knot--conflict nil)
    (cl-letf (((symbol-function 'yes-or-no-p) (lambda (_) t)))
      (workbench/open-slides)
      (with-current-buffer reader (insert "draft"))
      (should-error (funcall workbench-slides--preview-check) :type 'user-error)
      (should-error (workbench-slides-export "must-not-export") :type 'user-error)
      (workbench-slides-source)
      (should (eq (current-buffer) reader)))))

(ert-deftest knot-slides/drafts-stale-pending-missing-and-different-heads-never-resume ()
  (workbench-test-with-note "org" "* One"
    (cl-letf (((symbol-function 'yes-or-no-p) (lambda (_) (ert-fail "Offered invalid preview"))))
      (dolist (field '(workbench-knot--historical workbench-knot--missing workbench-knot--writing
                       workbench-knot--save-error workbench-knot--conflict))
        (cl-progv (list field) '(t)
          (should-error (workbench/open-slides) :type 'user-error)))
      (let ((workbench-knot--revision nil)) (should-error (workbench/open-slides) :type 'user-error))
      (let ((workbench/profile "other")) (should-error (workbench/open-slides) :type 'user-error))
      (setf (workbench-knot--reader s) 'running)
      (should-error (workbench/open-slides) :type 'user-error)
      (setf (workbench-knot--reader s) nil (workbench-knot--stale s) "offline")
      (should-error (workbench/open-slides) :type 'user-error)
      (setf (workbench-knot--stale s) nil)
      (insert "draft")
      (should-error (workbench/open-slides) :type 'user-error)
      (set-buffer-modified-p nil)
      (should-error (workbench/open-slides) :type 'user-error)
      (should (eq reader (current-buffer))))))

(ert-deftest knot-slides/never-resolve-image-paths-from-a-fileless-note ()
  (dolist (input '(("org" "* A\n[[file:secret.png]]") ("markdown" "# A\n![x](image.jpg)")))
    (should-error (workbench-slides-read-text (car input) (cadr input) "Test") :type 'user-error)))

(ert-deftest knot-slides/closing-session-releases-preview-and-retains-dirty-reader ()
  (workbench-test-with-note "org" "* One\nPublic"
    (cl-letf (((symbol-function 'yes-or-no-p) (lambda (_) t)))
      (workbench-knot-preview-slides)
      (let ((first (current-buffer)))
        (switch-to-buffer reader)
        (workbench-knot-preview-slides)
        (should-not (buffer-live-p first)))
      (let ((preview (current-buffer)))
        (with-current-buffer reader (insert "draft"))
        (workbench-knot--release-readers s)
        (should-not (buffer-live-p preview))
        (should (buffer-live-p reader))
        (with-current-buffer reader
          (should (buffer-modified-p))
          (should-not workbench-knot--owner))))))

(defun workbench-test-knot--interrupt-export (interrupt)
  "Run INTERRUPT in the preview after encoding a page, before publication."
  (workbench-test-load-module "modules/workflows/slides-export")
  (workbench-test-with-note "org" "* One\nPublic"
    (workbench-test-with-temp-dir dir
      (let ((target (expand-file-name "deck" dir)) encoded)
        (cl-letf (((symbol-function 'yes-or-no-p) (lambda (_) t))
                  ((symbol-function 'workbench-slides--paint) (lambda (&rest _) t))
                  ((symbol-function 'workbench-canvas-make-surface) (lambda (&rest _) 'surface))
                  ((symbol-function 'workbench-canvas-write-png)
                   (lambda (_surface file)
                     (with-temp-file file (insert "sample"))
                     (setq encoded t)
                     (funcall interrupt s))))
          (workbench-knot-preview-slides)
          (let ((preview (current-buffer)))
            (should-error (workbench-slides-export target) :type 'user-error)
            (should encoded)
            (should-not (directory-files dir nil directory-files-no-dot-files-regexp))
            (should (buffer-live-p reader))
            (when (buffer-live-p preview) (kill-buffer preview))))))))

(ert-deftest knot-slides/recheck-before-publishing-after-a-refresh-during-png-export ()
  (workbench-test-knot--interrupt-export
   (lambda (s) (setf (workbench-knot--stale s) "Failed refresh"))))

(ert-deftest knot-slides/closing-the-preview-during-encoding-cancels-publication ()
  (workbench-test-knot--interrupt-export (lambda (_) (kill-buffer (current-buffer)))))
