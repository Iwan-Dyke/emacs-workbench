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
        (should (equal (buffer-string) "Arrived\n\nWe made it."))
        (setq workbench-slides--text t)
        (workbench-slides--render)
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

(ert-deftest slides-md/ambiguous-visibility-and-incomplete-input-still-fail-closed ()
  (dolist (text '("<!-- hidden" "---\nlayout: center\n" "# Demo\n~~~python\nsecret"
                  "---\ndisabled: true\n---\n\n# All hidden"
                  "---\n{ hide: true }\n---\n# Private"
                  "---\n  disabled: true\n---\n# Private"))
    (workbench-test-with-temp-file file text
      (should-error (workbench-slides--read-markdown file) :type 'user-error))))

(ert-deftest slides-md/unsupported-pages-preserve-neighbours-without-reading-the-project ()
  (dolist (body '("layout: iframe\nurl: https://example.invalid/secret\n---\n# Remote"
                  "src: ./secret.md\n---" "\n# Vue\n<SecretChart />"
                  "\n# Example\n{{ secret() }}" "\n# Example\n<<< ./secret.ts"
                  "\n# Demo\n![secret](https://example.invalid/secret.png)"
                  "\n# Missing\n![secret](../secret.png)"
                  "\n# Image\n<img src=\"/ssh:secret:/private.png\" />"
                  "\n# Graph\n~~~mermaid\ngraph LR\nsecret-->B\n~~~"
                  "\n# Code\n<script setup>\nconst secret = 1\n</script>"))
    (workbench-test-with-temp-file file
        (concat "# Opening\nReady\n---\n" body "\n---\n\n# Closing\nDone")
      (cl-letf (((symbol-function 'call-process) (lambda (&rest _) (ert-fail "Executed a command")))
                ((symbol-function 'start-process) (lambda (&rest _) (ert-fail "Started a process")))
                ((symbol-function 'url-retrieve) (lambda (&rest _) (ert-fail "Fetched a URL"))))
        (let* ((deck (workbench-slides--read-markdown file))
               (pages (plist-get deck :slides)))
          (should (= 3 (length pages)))
          (should (equal "Opening" (plist-get (aref pages 0) :title)))
          (should (plist-get (aref pages 1) :notice))
          (should (equal "Done" (plist-get (aref pages 2) :body)))
          (should-not (string-match-p "secret" (prin1-to-string pages))))))))

(ert-deftest slides-md/fileless-readers-still-reject-unsupported-input ()
  (dolist (text '("<!-- hidden" "---\nlayout: center\n" "# Demo\n```python\nsecret"
                  "---\nlayout: iframe\n---\n\n# Remote"
                  "---\nsrc: ./secret.md\n---\n\n" "# Vue\n<SomeComponent />"
                  "---\ndisabled: true\n---\n\n# All hidden"
                  "# Example\n{{ $slidev }}\n" "# Image\n![remote](https://example.invalid/p.png)"
                  "# Graph\n```mermaid\ngraph LR\nA-->B\n```\n"))
    (should-error (workbench-slides-read-text "markdown" text "Note") :type 'user-error)))

(ert-deftest slides-md/never-expand-conditional-html-or-code-samples-as-media ()
  (workbench-test-with-temp-file file
      (concat "# Demo\n<div v-if=\"false\">\nSecret\n![ignored](private.png)\n</div>\n"
              "---\n\n# Code\nExample\n~~~markdown\n![Literal](sample.jpg)\n~~~")
    (cl-letf (((symbol-function 'workbench-slides--picture)
               (lambda (&rest _) (ert-fail "Read a non-public image"))))
      (let ((pages (plist-get (workbench-slides--read-markdown file) :slides)))
        (should (equal "Demo" (plist-get (aref pages 0) :title)))
        (should-not (string-match-p "Secret" (prin1-to-string pages)))
        (should (string-match-p "sample.jpg" (plist-get (aref pages 1) :body)))))))

(ert-deftest slides-md/reveal-lists-backgrounds-and-simple-markup-remain-readable ()
  (workbench-test-with-temp-file file
      (concat "---\nbackground: https://example.invalid/secret.jpg\n---\n"
              "# Welcome\n\n<v-clicks>\n\n- **Open**\n- Read\n\n</v-clicks>\n<!-- Secret -->\n"
              "---\nlayout: fact\n---\n# <span class=\"highlight\">99%</span>\n"
              "Ready<br>Today\n---\nlayout: custom\n---\n# Cost\n<Plot />\nSaved **time**.\n"
              "---\nlayout: image-right\ndisabled: true\nimage: ../secret.png\n---\n# Secret")
    (let* ((deck (workbench-slides--read-markdown file))
           (pages (plist-get deck :slides)))
      (should (equal '("Welcome" "99%" "Cost") (mapcar (lambda (p) (plist-get p :title)) pages)))
      (should-not (string-match-p "[Ss]ecret" (prin1-to-string pages)))
      (should (equal "- Open\n- Read" (plist-get (aref pages 0) :display-body)))
      (should (plist-get (aref pages 0) :notice))
      (should (equal "Ready\nToday" (plist-get (aref pages 1) :body)))
      (should (equal "Saved time." (plist-get (aref pages 2) :display-body)))
      (should (plist-get (aref pages 2) :notice)))))

(ert-deftest slides-md/local-artwork-beside-text-uses-only-the-deck-and-public-directory ()
  (workbench-test-with-temp-dir root
    (let ((file (expand-file-name "slides.md" root))
          (chart (expand-file-name "public/plot.png" root)))
      (make-directory (file-name-directory chart))
      (write-region "test" nil chart nil 'silent)
      (with-temp-file file
        (insert "---\nlayout: image-left\nimage: /plot.png\n---\n# First\nReady\n"
                "---\nlayout: image-right\nimage: ./public/plot.png\n---\n# Second\nRead\n"
                "---\n\n# Third\nExplore\n\n![Plot](./public/plot.png)\n"
                "---\n\n# Last\n<img src=\"/plot.png\" alt=\"Diagram\" />\nDone"))
      (let* ((deck (workbench-slides--read-saved file)) (pages (plist-get deck :slides)))
        (should (= 4 (length pages)))
        (should (equal '("Ready" "Read" "Explore" "Done")
                       (mapcar (lambda (p) (plist-get p :body)) pages)))
        (cl-loop for p across pages do
                 (should (equal (list chart) (plist-get p :pictures)))
                 (should-not (plist-get p :notice))
                 (should-not (plist-get p :image)))))))

(ert-deftest slides-md/inline-design-and-fenced-content-read-as-a-presentation ()
  (workbench-test-with-temp-file file
      (concat "---\ncolorSchema: light\n---\n<div class=\"label\">Field&nbsp;test</div>\n"
              "# **Findings**\nRead [the results](https://example.invalid) today.\n"
              "---\nbackground: '#632348'\n---\n# Code\n## Example\n"
              "- Read **one** row\n~~~python\nif value:\n    display(\"**literal**\")\n~~~\n"
              "<!-- Speaker secret -->\n---\nText immediately after a break.\n")
    (let* ((deck (workbench-slides--read-markdown file))
           (pages (plist-get deck :slides))
           (surface (workbench-canvas-make-surface 1280 720)))
      (should (= 3 (length pages)))
      (should (equal "Findings" (plist-get (aref pages 0) :title)))
      (should-not (string-search "secret" (prin1-to-string deck)))
      (should (equal "Field test" (plist-get (aref pages 0) :caption)))
      (should (equal "Read the results today." (plist-get (aref pages 0) :display-body)))
      (should (workbench-slides--paint surface deck 0))
      (should (= #xffffffff (aref (workbench-canvas-surface-vec surface) 0)))
      (should-not (plist-get (aref pages 1) :notice))
      (should (workbench-slides--paint surface deck 1))
      (should (= #xff632348 (aref (workbench-canvas-surface-vec surface) 0)))
      (should (equal "Text immediately after a break." (plist-get (aref pages 2) :body)))
      (with-temp-buffer
        (workbench-slides-mode)
        (workbench-slides--install deck)
        (workbench-slides-first)
        (should (equal (buffer-string) "Field test\nFindings\n\nRead the results today."))
        (workbench-slides-next)
        (should (string-search "    display(\"**literal**\")" (buffer-string)))
        (should (string-search "Read one row" (buffer-string)))
        (should-not (string-match-p "~~~\\|## Example" (buffer-string)))))))

(ert-deftest slides-md/local-layout-colours-and-labelled-values-stay-with-their-page ()
  (workbench-test-with-temp-file file
      (concat "<div class=\"label\">02 &nbsp; / &nbsp; TRAVEL</div>\n\n# Next trains\n\n"
              "<div class=\"times\"><div>08:20 <small>Central</small></div>"
              "<div>09:10 <small>Harbour</small></div></div>\n"
              "<style scoped>\n.slidev-layout {background: #fff2dd; color: #182447;}\n"
              ".times {display:flex}\n</style>\n<!-- private -->\n"
              "---\n\n# Next\n<div>North</div><div>South</div>\n"
              "<style>.slidev-layout {background-color: #abc; color: #abc}</style>")
    (let* ((deck (workbench-slides--read-markdown file))
           (pages (plist-get deck :slides)) (first (aref pages 0)) (next (aref pages 1)))
      (should (equal "Next trains" (plist-get first :title)))
      (should (equal "02 / TRAVEL" (plist-get first :caption)))
      (should (equal '(("08:20" . "Central") ("09:10" . "Harbour")) (plist-get first :figures)))
      (should (equal "#fff2dd" (plist-get first :background)))
      (should (= #xff182447 (plist-get (workbench-slides--palette first) :fg)))
      (should (equal "#aabbcc" (plist-get next :background)))
      (should (= #xff000000 (plist-get (workbench-slides--palette next) :fg)))
      (should (equal "North\nSouth" (plist-get next :body)))
      (should-not (string-match-p "private\\|display:flex" (prin1-to-string pages)))
      (dolist (width '(640 1280))
        (let ((surface (workbench-canvas-make-surface width (/ (* 9 width) 16))))
          (should (workbench-slides--paint surface deck 0))
          (should (= #xfffff2dd (aref (workbench-canvas-surface-vec surface) 0))))))
    (with-temp-buffer
      (workbench-slides-mode)
      (setq workbench-slides--deck (workbench-slides--read-markdown file))
      (workbench-slides-first)
      (dolist (label '("02 / TRAVEL" "Next trains" "08:20" "Central" "09:10" "Harbour"))
        (should (string-search label (buffer-string)))))))

(ert-deftest slides-md/colours-are-literal-and-never-loaded-from-code-or-urls ()
  (workbench-test-with-temp-file file
      (concat "# Local\nA\n<style>.slidev-layout {background: url(https://example.invalid/private);"
              "color: var(--private)}</style>\n---\n\n# Next\n"
              "~~~css\n<style>.slidev-layout {background:#abc}</style>\n~~~\n"
              "---\n\n# Last\n<script>private</script>\n"
              "<style>.slidev-layout {background:#fe0}</style>\n")
    (cl-letf (((symbol-function 'url-retrieve) (lambda (&rest _) (ert-fail "Remote request"))))
      (let ((pages (plist-get (workbench-slides--read-markdown file) :slides)))
        (should-not (string-search "private" (prin1-to-string pages)))
        (should (string-search "background:#abc" (plist-get (aref pages 1) :body)))
        (seq-do (lambda (page) (should-not (plist-get page :background))) pages)))))

(ert-deftest slides-md/ordinary-markdown-after-a-divider-is-not-yaml ()
  (workbench-test-with-temp-file file
      (concat "# First\nOne\n---\n<v-clicks>\n- Second\n</v-clicks>\n"
              "---\n![Plot](./missing.png)\n---\n~~~sh\necho hi\n~~~\n"
              "---\n# Last\nReady")
    (let ((pages (plist-get (workbench-slides--read-markdown file) :slides)))
      (should (= (length pages) 5))
      (should (equal (plist-get (aref pages 1) :body) "- Second"))
      (should (plist-get (aref pages 2) :notice))
      (should (equal (plist-get (aref pages 3) :code) '("sh" "echo hi")))
      (should (equal (plist-get (aref pages 4) :title) "Last")))))

(ert-deftest slides-md/only-literal-visible-references-are-resolved ()
  (workbench-test-with-temp-file file
      (concat "# Opening\nUse `![plot](literal.png)` here.\n"
              "---\n\n# Dynamic\nStill public.\n<Panel>\n![chart](private.jpg)\n</Panel>\n"
              "---\n\n# Picture\n<img :src=\"variable.png\" />\n"
              "---\n\n# Rule\nKeep this.\n<style scoped>\n.hidden { background: red }\n</style>\n"
              "---\n\n# Notes\n<img src=\"private.png\" style=\"display: none\" />\n")
    (cl-letf (((symbol-function 'workbench-slides--picture)
               (lambda (&rest _) (ert-fail "Read a non-public picture"))))
      (let ((pages (plist-get (workbench-slides--read-markdown file) :slides)))
        (should (string-search "literal.png" (plist-get (aref pages 0) :body)))
        (should (plist-get (aref pages 1) :notice))
        (should (equal (plist-get (aref pages 1) :body) "Still public."))
        (should (plist-get (aref pages 2) :notice))
        (should (equal (plist-get (aref pages 3) :body) "Keep this."))
        (should (plist-get (aref pages 4) :notice))
        (should-not (string-match-p "private\\|variable\\|hidden" (prin1-to-string pages)))))))

(ert-deftest slides-md/cover-background-keeps-its-public-heading ()
  (workbench-test-with-temp-dir root
    (let ((file (expand-file-name "slides.md" root))
          (art (expand-file-name "cover.jpg" root)))
      (write-region "example" nil art nil 'silent)
      (with-temp-file file (insert "---\nlayout: cover\nbackground: ./cover.jpg\n---\n# Title"))
      (let ((page (aref (plist-get (workbench-slides--read-markdown file) :slides) 0)))
        (should (equal (plist-get page :title) "Title"))
        (should (equal (plist-get page :pictures) (list art)))
        (should-not (plist-get page :image))))))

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
          (workbench-test--current-workspace "Slides"))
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

(ert-deftest slides-md/mixed-examples-do-not-disable-visibility-or-real-picture-checks ()
  (workbench-test-with-temp-file file
      (concat "# Lab\n**Observe**\n![Plot](chart.png)\n"
              "~~~html\n<div>{{ user }}</div>\n![literal](skip.jpg)\n~~~\n"
              "Keep `a*b*c` and 2*3*4, remove *emphasis*.\n"
              "---\n# Next\n~~~sh\ntrue\n~~~\n<<< private.ts\n")
    (let (read)
      (cl-letf (((symbol-function 'workbench-slides--picture)
                 (lambda (_file ref) (push ref read) "/checked/chart.png")))
        (let* ((pages (plist-get (workbench-slides--read-markdown file) :slides))
               (first (aref pages 0)) (second (aref pages 1)))
          (should (equal read '("chart.png")))
          (should (equal (plist-get first :pictures) '("/checked/chart.png")))
          (should (member '(code . "<div>{{ user }}</div>") (plist-get first :blocks)))
          (should (member '(code . "![literal](skip.jpg)") (plist-get first :blocks)))
          (should (member '(text . "Keep a*b*c and 2*3*4, remove emphasis.")
                          (plist-get first :blocks)))
          (should (plist-get second :notice))
          (should-not (string-search "private.ts" (prin1-to-string second))))))))

(provide 'test-slides-markdown)
;;; test-slides-markdown.el ends here
