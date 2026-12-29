;;; test-slides-markdown.el --- Safe Slidev input and layouts -*- lexical-binding: t; -*-

(require 'test-helper)
(workbench-test-load-module "modules/workflows/slides")
(workbench-test-load-module "modules/workflows/slides-stage")

(ert-deftest slides-md/example-fits-every-layout-and-keeps-the-public-source ()
  (let* ((deck (workbench-slides--read workbench-slides--example-markdown))
         (pages (plist-get deck :slides)))
    (should (equal (plist-get deck :title) "Delivery lab / 01"))
    (should (equal (plist-get deck :art) "layers"))
    (should (= 6 (length pages)))
    (should (equal "The 7am feed" (plist-get (aref pages 0) :title)))
    (should-not (string-search "Fictional timings" (prin1-to-string deck)))
    (should (equal (mapcar (lambda (s) (plist-get s :layout)) pages)
                   '(nil "two-cols" nil "trend" nil "center")))
    (should (equal "    return (" (nth 2 (plist-get (aref pages 4) :code))))
    (should (equal "3-4" (plist-get (aref pages 4) :focus)))
    (with-temp-buffer
      (insert-file-contents workbench-slides--example-markdown)
      (cl-loop for slide across pages
               do (goto-char (plist-get slide :begin))
               (should (looking-at-p (regexp-quote (concat "# " (plist-get slide :title)))))))
    (dolist (width '(640 1280 1920))
      (let ((s (workbench-canvas-make-surface width (* 9 (/ width 16)))))
        (dotimes (i (length pages)) (should (workbench-slides--paint s deck i)))))))

(ert-deftest slides-md/hidden-pages-and-notes-never-reach-viewer-or-text ()
  (workbench-test-with-temp-file file
      (concat "---\ntitle: 'Trip' # deck name\ntheme: default\ninfo: |\n  secret\n---\n\n"
              "# Public\nWe <!-- secret -->rode.\n<!--\n---\n# secret\n```\n-->\n"
              "---\n# For later\ndisabled: true\n---\n\n# secret\n"
              "---\nhide: true\n---\n\nOther secret\n"
              "---\n\n```yaml\nhide: true\n```\n# secret\n"
              "---\nhide: false\nlayout: center\n---\n\n# Arrived\n**We** made `it`.\n")
    (let* ((deck (workbench-slides--read-markdown file))
           (pages (plist-get deck :slides)))
      (should (equal (plist-get deck :title) "Trip"))
      (should (= 2 (length pages)))
      (should-not (string-match-p "secret" (prin1-to-string deck)))
      (should (equal (plist-get (aref pages 0) :body) "We rode."))
      (should (equal (plist-get (aref pages 1) :body) "**We** made `it`."))
      (should (equal (plist-get (aref pages 1) :display-body) "We made it."))
      (should-not (find-buffer-visiting file))
      (with-temp-buffer
        (workbench-slides-mode)
        (setq workbench-slides--deck deck)
        (workbench-slides-first)
        (should (equal (buffer-string) "Public\n\nWe rode."))
        (workbench-slides-next)
        (should (equal (buffer-string) "Arrived\n\n**We** made `it`."))))))

(ert-deftest slides-md/notes-excluded-but-literal-code-fences-and-dividers-survive ()
  (dolist (fence '("```" "~~~~"))
    (workbench-test-with-temp-file file
        (concat "# Code\n" fence "text\n    ---\n---\n<!-- literal -->\n"
                "  (error \"must not run\")\n" fence "\n<!-- secret -->\n---\n\n# Next")
      (let* ((deck (workbench-slides--read-markdown file))
             (pages (plist-get deck :slides)))
        (should (= 2 (length pages)))
        (should (equal (plist-get (aref pages 0) :code)
                       '("text" "    ---" "---" "<!-- literal -->" "  (error \"must not run\")")))
        (should-not (string-search "secret" (prin1-to-string deck)))
        (should (workbench-slides--paint (workbench-canvas-make-surface 640 360) deck 0))))))

(ert-deftest slides-md/reject-ambiguous-or-active-content-without-running-projects ()
  (dolist (text '("<!-- hidden" "---\nlayout: center\n" "# Demo\n```python\nsecret"
                  "---\nlayout: iframe\n---\n\n# Remote"
                  "---\nsrc: ./secret.md\n---\n\n" "# Vue\n<SomeComponent />"
                  "---\ndisabled: true\n---\n\n# All hidden"
                  "# Example\n{{ $slidev }}\n" "# Image\n![remote](https://example.invalid/p.png)"
                  "# Graph\n```mermaid\ngraph LR\nA-->B\n```\n"))
    (workbench-test-with-temp-file file text
      (cl-letf (((symbol-function 'call-process) (lambda (&rest _) (error "Executed a command")))
                ((symbol-function 'start-process) (lambda (&rest _) (error "Started a process")))
                ((symbol-function 'url-retrieve) (lambda (&rest _) (error "Fetched a URL"))))
        (should-error (workbench-slides--read-markdown file) :type 'user-error)))))

(ert-deftest slides-md/two-columns-render-both-sides-or-preserve-raw-content ()
  (let* ((s (workbench-canvas-make-surface 1280 720))
         (page (list :title "Before" :layout "two-cols"
                     :body "- Wait\n::right::\n# After\n- Ready"))
         (deck (list :title "Compare" :slides (vector page))) labels)
    (cl-letf (((symbol-function 'workbench-canvas-label-at)
               (lambda (_brush _style label x &rest _) (push (cons label x) labels))))
      (should (workbench-slides--paint s deck 0))
      (should (< (cdr (assoc "Before" labels)) (cdr (assoc "After" labels))))
      (should (< (cdr (assoc "Wait" labels)) (cdr (assoc "Ready" labels))))
      (setf (plist-get page :body) "- First\n::right::\n- No heading")
      (should-not (workbench-slides--paint s deck 0)))))

(ert-deftest slides-md/preview-edit-same-slide-and-recover-from-failed-reload ()
  (workbench-test-with-temp-dir dir
    (let ((file (expand-file-name "slides.MD" dir))
          (workbench-slides--name "*slides-md-test*")
          (workbench-test--current-workspace "slides"))
      (with-temp-file file (insert "# Repeat\nOne\n---\nlayout: center\n---\n\n# Repeat\nTwo\n"))
      (unwind-protect
          (save-window-excursion
            (find-file file)
            (goto-char (point-min))
            (search-forward "layout")
            (call-interactively #'workbench/open-slides)
            (should (= 1 workbench-slides--index))
            (workbench-slides-source)
            (should (looking-at-p "# Repeat\nTwo"))
            (goto-char (point-max))
            (insert "<!-- secret")
            (should-error (call-interactively #'workbench/open-slides) :type 'user-error)
            (save-buffer)
            (switch-to-buffer workbench-slides--name)
            (let ((previous workbench-slides--deck))
              (should-error (workbench-slides-reload) :type 'user-error)
              (should (eq previous workbench-slides--deck))
              (should (= 1 workbench-slides--index))
              (should-not (string-search "secret" (buffer-string)))))
        (when-let* ((source (find-buffer-visiting file)))
          (with-current-buffer source (set-buffer-modified-p nil) (kill-buffer)))
        (when (get-buffer workbench-slides--name) (kill-buffer workbench-slides--name))))))

(provide 'test-slides-markdown)
;;; test-slides-markdown.el ends here
