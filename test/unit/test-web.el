;;; test-web.el --- Network-free Workbench search tests -*- lexical-binding:t; -*-
(require 'test-helper)
(workbench-test-load-module "modules/tools/web")
(load (expand-file-name "test/fixtures/web.el" workbench-test-root) nil t)

(ert-deftest web/first-invocation-loads-eww-only-on-demand ()
  (workbench-test-fresh-emacs
   '(progn
      (workbench-test-load-module "modules/tools/web")
      (should-not (featurep 'eww))
      (require 'url)
      (let (urls)
        (cl-letf (((symbol-function 'read-string) (lambda (&rest _) "C++ & α#ref?"))
                  ((symbol-function 'url-retrieve)
                   (lambda (url &rest _) (push url urls) (current-buffer)))
                  ((symbol-function 'browse-url) (lambda (&rest _) (error "External dispatch"))))
          (workbench/web-search)
          (should (equal urls '("https://html.duckduckgo.com/html/?q=C%2B%2B%20%26%20%CE%B1%23ref%3F")))
          (should (derived-mode-p 'eww-mode))
          (should shr-inhibit-images))))))

(defmacro wb-web-trial (&rest body)
  "Exercise BODY in a fresh editor with retrieval and external browsing intercepted."
  (declare (indent 0))
  `(save-window-excursion
     (with-temp-buffer
       (switch-to-buffer (current-buffer))
       (insert "private-source")
       (let ((workbench/profile "personal")
             (workbench-web-endpoints '(("personal" . "https://search.example.org/search?q=")))
             (wb-web-requests nil)
             (initial (buffer-list)))
         (unwind-protect
             (cl-letf (((symbol-function 'url-retrieve) #'wb-web-fixture)
                       ((symbol-function 'browse-url) (lambda (&rest _) (ert-fail "External dispatch"))))
               ,@body)
           (dolist (b (buffer-list))
             (when (and (not (memq b initial)) (eq 'eww-mode (buffer-local-value 'major-mode b)))
               (kill-buffer b))))))))

(ert-deftest web/fresh-prompt-does-not-forward-region-or-clipboard ()
  (wb-web-trial
    (let ((kill-ring '("private-clipboard")) (transient-mark-mode t))
      (push-mark (point-min) nil t)
      (should (use-region-p))
      (cl-letf (((symbol-function 'read-string)
                 (lambda (_prompt &optional initial history default &rest _)
                   (should-not initial) (should-not default)
                   (should (eq history t)) (should-not history-add-new-input)
                   "Emacs images")))
        (call-interactively #'workbench/web-search))
      (should (equal '("https://search.example.org/search?q=Emacs%20images") wb-web-requests))
      (should (derived-mode-p 'eww-mode))
      (should shr-inhibit-images)
      (should (string-match-p "Displaying[[:space:]]+an[[:space:]]+image" (buffer-string))))))

(ert-deftest web/reserved-and-unicode-query-is-one-parameter ()
  (wb-web-trial
    (cl-letf (((symbol-function 'read-string) (lambda (&rest _) "  C++ & α#ref?  ")))
      (workbench/web-search)
      (should (equal (eww-current-url)
                     "https://search.example.org/search?q=C%2B%2B%20%26%20%CE%B1%23ref%3F")))))

(ert-deftest web/url-shaped-text-is-still-a-query ()
  (wb-web-trial
    (cl-letf (((symbol-function 'read-string) (lambda (&rest _) "file:///example")))
      (workbench/web-search)
      (should (equal '("https://search.example.org/search?q=file%3A%2F%2F%2Fexample")
                     wb-web-requests)))))

(ert-deftest web/empty-long-multiline-and-control-text-stay-local ()
  (wb-web-trial
    (dolist (q (list "" " \t " "a\nb" "\nalpha" "x\r" (make-string 257 ?z)))
      (cl-letf (((symbol-function 'read-string) (lambda (&rest _) q)))
        (should-error (workbench/web-search) :type 'user-error)))
    (should-not wb-web-requests)))

(ert-deftest web/work-and-unknown-refuse-before-prompt ()
  (wb-web-trial
    (dolist (profile '("work" "other" nil))
      (let ((workbench/profile profile))
        (cl-letf (((symbol-function 'read-string) (lambda (&rest _) (ert-fail "Unexpected prompt"))))
          (should-error (workbench/web-search) :type 'user-error))))
    (should-not wb-web-requests)))

(ert-deftest web/cancel-keeps-point-and-makes-no-request ()
  (wb-web-trial
    (let* ((workbench/profile "work")
           (workbench-web-endpoints '(("work" . "https://docs.example.org/search?q=")))
           (source (current-buffer)) (pos (point)))
      (cl-letf (((symbol-function 'read-string) (lambda (&rest _) "Emacs images"))
                ((symbol-function 'yes-or-no-p)
                 (lambda (s)
                   (should (string-match-p "Emacs images" s))
                   (should (string-match-p (regexp-quote "https://docs.example.org/search?q=") s))
                   nil)))
        (should-error (workbench/web-search) :type 'user-error))
      (should (eq source (current-buffer))) (should (= pos (point)))
      (should-not wb-web-requests))))

(ert-deftest web/work-confirms-per-query-and-preserves-previous-eww ()
  (wb-web-trial
    (let ((workbench/profile "work")
          (workbench-web-endpoints '(("work" . "https://docs.example.org:8443/search?q=")))
          (accepted 0))
      (cl-letf (((symbol-function 'read-string) (lambda (&rest _) "Emacs images"))
                ((symbol-function 'yes-or-no-p) (lambda (_) (cl-incf accepted))))
        (workbench/web-search)
        (let ((prior (current-buffer)))
          (workbench/web-search)
          (should (buffer-live-p prior))
          (should-not (eq prior (current-buffer))))
        (should (= accepted 2))
        (should (= 2 (length wb-web-requests)))
        (should (equal "https://docs.example.org:8443/search?q=Emacs%20images" (car wb-web-requests)))))))

(ert-deftest web/unsafe-or-ambiguous-endpoint-is-refused ()
  (wb-web-trial
    (dolist (prefix '("file:///tmp?q=" "http://search.example.org/search?q="
                      "https://name@search.example.org/?q=" "https://search.example.org/?x=1&q="
                      "https://search.example.org/path?q=%s" "https://search.example.org/?q=#x"
                      "https://search.example.org/\n?q=" "https://?q="))
      (let ((workbench-web-endpoints (list (cons "personal" prefix))))
        (should-error (workbench/web-search) :type 'user-error)))
    (should-not wb-web-requests)))

(ert-deftest web/endpoint-changed-in-recursive-edit-refuses ()
  (wb-web-trial
    (cl-letf (((symbol-function 'read-string)
               (lambda (&rest _)
                 (setq workbench-web-endpoints '(("personal" . "https://other.example.org/?q=")))
                 "Emacs images")))
      (should-error (workbench/web-search) :type 'user-error)
      (should-not wb-web-requests))))

(ert-deftest web/ignore-local-grants-and-profile ()
  (wb-web-trial
    (let ((workbench/profile "work"))
      (setq-local workbench/profile "personal" workbench-web-endpoints
                  '(("work" . "https://other.example.org/?q=")))
      (cl-letf (((symbol-function 'read-string) (lambda (&rest _) (ert-fail "Local grant used"))))
        (should-error (workbench/web-search) :type 'user-error))
      (should-not wb-web-requests))))

(ert-deftest web/follows-source-and-returns-to-results-in-eww ()
  (wb-web-trial
    (let ((eww-retrieve-command nil) (external (default-value 'browse-url-browser-function))
          (source (current-buffer)))
      (cl-letf (((symbol-function 'read-string) (lambda (&rest _) "Emacs images")))
        (workbench/web-search))
      (shr-next-link)
      (eww-follow-link)
      (should (equal (eww-current-url) "https://docs.example.org/render"))
      (should (string-match-p "insert-image" (buffer-string)))
      (eww-back-url)
      (should (string-match-p "3[[:space:]]+sample[[:space:]]+results" (buffer-string)))
      (should (= 2 (length wb-web-requests)))
      (should (eq external (default-value 'browse-url-browser-function)))
      (should (eq external (buffer-local-value 'browse-url-browser-function source))))))
