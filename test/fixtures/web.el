;;; web.el --- Synthetic EWW responses for private test Emacsen -*- lexical-binding:t; -*-

;; Single-process fixture. Tests intercept retrieval before it can reach a provider.
(require 'eww)
(defvar wb-web-requests nil)
(defun wb-web-fixture (url callback &optional args &rest _)
  (push url wb-web-requests)
  (let* ((article (equal url "https://docs.example.org/render"))
         (title (if article "Displaying an image" "Documentation search"))
         (html
          (concat
           "<html><head><title>" title "</title></head><body>"
           "<p><strong>LOCAL DEMO</strong> &nbsp; / &nbsp; Synthetic pages for offline testing</p><hr>"
           (if article
               (concat "<h1>Displaying an image</h1>"
                       "<p>Prepare the image, then display it inside an Emacs buffer.</p>"
                       "<pre>(insert-image image)</pre>"
                       "<p>The current buffer owns the inserted text. Return to the results to compare other sources.</p>")
             (concat "<h1>Emacs images</h1>"
                     "<p>3 sample results &nbsp; · &nbsp; No external requests</p>"
                     "<h2><a href='https://docs.example.org/render'>Displaying an image</a></h2>"
                     "<p>Use an image specification to place an illustration in a buffer.</p>"
                     "<h2><a href='https://docs.example.org/size'>Image size and resolution</a></h2>"
                     "<p>Compare logical window size with the number of pixels available on screen.</p>"
                     "<h2><a href='https://docs.example.org/fallback'>A text alternative</a></h2>"
                     "<p>Keep labels and navigation available on a terminal.</p>"))
           "</body></html>"))
         (data (generate-new-buffer " *synthetic-response*")))
    (with-current-buffer data
      (set-buffer-multibyte nil)
      ;; Emacs URL normalises header line endings before delivering callbacks.
      (insert "HTTP/1.1 200 OK\nContent-Type: text/html; charset=utf-8\n\n"
              (encode-coding-string html 'utf-8-unix))
      (goto-char (point-min))
      (apply callback nil args))))

(defun wb-web-journey ()
  "Run the installed Evil bindings with synchronous, offline HTML replies."
  (let* ((origin (get-buffer-create "*Local search fixture*"))
         (workspace (+workspace-current-name))
         (wb-web-requests nil)
         (work (equal workbench/profile "work"))
         (workbench-web-endpoints (default-value 'workbench-web-endpoints))
         (input "Emacs images")
         (approved nil))
    (switch-to-buffer origin)
    (text-mode)
    (evil-normal-state)
    (cl-letf (((symbol-function 'url-retrieve) #'wb-web-fixture)
              ((symbol-function 'eww-retrieve) #'wb-web-fixture)
              ((symbol-function 'browse-url) (lambda (&rest _) (error "External browser")))
              ((symbol-function 'read-string)
               (lambda (_prompt &optional initial history &rest _)
                 (unless (and (null initial) (eq history t)) (error "Unsafe query prompt"))
                 input))
              ((symbol-function 'yes-or-no-p)
               (lambda (prompt) (and approved (string-search input prompt)))))
      (when work
        (when (condition-case nil (progn (workbench/web-search) t) (user-error nil))
          (error "Unexpected work search"))
        (setq workbench-web-endpoints '(("work" . "https://search.example.org/search?q=")))
        (when (condition-case nil (progn (workbench/web-search) t) (user-error nil))
          (error "Unexpected request before confirmation"))
        (when wb-web-requests (error "Unexpected request"))
        (cl-assert (equal workspace (+workspace-current-name)))
        (cl-assert (eq origin (window-buffer)))
        (setq approved t))
      (unless (eq (key-binding (kbd "SPC s w")) 'workbench/web-search)
        (error "Missing web shortcut"))
      (call-interactively (key-binding (kbd "SPC s w")))
      (cl-assert (equal "web" (+workspace-current-name)))
      (cl-assert (derived-mode-p 'eww-mode))
      (cl-assert shr-inhibit-images)
      (cl-assert (equal wb-web-requests
                        (list (concat (workbench-web--endpoint workbench/profile) "Emacs%20images"))))
      (cl-assert (string-match-p "Displaying an image" (buffer-string)))
      (execute-kbd-macro (kbd "<tab> <return>"))
      (cl-assert (equal (eww-current-url) "https://docs.example.org/render"))
      (execute-kbd-macro (kbd "H"))
      (cl-assert (string-match-p "3 sample results" (buffer-string)))
      (cl-assert (= 2 (length wb-web-requests)))
      (let ((page (window-buffer)) (pos (point)))
        (execute-kbd-macro (kbd "q"))
        (cl-assert (eq origin (window-buffer)))
        (cl-assert (equal workspace (+workspace-current-name)))
        (execute-kbd-macro (kbd "SPC w b"))
        (cl-assert (eq page (window-buffer)))
        (cl-assert (= pos (window-point)))
        (let ((workbench-startup-workspaces '(web))) (workbench/open-startup-workspaces))
        (cl-assert (eq page (window-buffer)))
        (execute-kbd-macro (kbd "SPC w b"))
        (cl-assert (derived-mode-p 'workbench-web-mode))
        (cl-assert (eq (key-binding (kbd "/")) 'workbench/web-search))
        (execute-kbd-macro (kbd "C-c v"))
        (cl-assert (null workbench-panel--image))
        (cl-assert (string-search "Open pages" (buffer-string)))
        (execute-kbd-macro (kbd "C-c v b"))
        (cl-assert (eq page (window-buffer)))
        (cl-assert (= 2 (length wb-web-requests)))
        (setq input "https://docs.example.org/render")
        (execute-kbd-macro (kbd "o"))
        (cl-assert (equal input (eww-current-url)))
        (cl-assert (= 3 (length wb-web-requests)))
        (cl-assert (buffer-live-p page))
        (cl-assert (not (eq page (window-buffer))))
        (cl-assert (not (eq (lookup-key eww-mode-map (kbd "q")) 'workbench-web-leave))))
      (execute-kbd-macro (kbd "q"))
      (cl-assert (equal workspace (+workspace-current-name)))
      (cl-assert (eq origin (window-buffer)))
      (cl-assert (eq (key-binding (kbd "SPC s o")) '+lookup/online))
      (cl-assert (eq (key-binding (kbd "SPC s O")) '+lookup/online-select))
      t)))

(defun wb-web-frame-routes (a b)
  "Exercise independent pages and return paths in two actual clients."
  (let ((wb-web-requests nil))
    (cl-letf (((symbol-function 'url-retrieve) #'wb-web-fixture)
              ((symbol-function 'eww-retrieve) #'wb-web-fixture)
              ((symbol-function 'browse-url) (lambda (&rest _) (error "External browser"))))
      (cl-labels ((visit (frame origin url)
                    (with-selected-frame frame
                      (+workspace-switch origin)
                      (workbench-web-display-in-workspace url)
                      (cl-assert (equal (eww-current-url) url))
                      (window-buffer)))
                  (leave (frame page origin)
                    (with-selected-frame frame
                      (and (eq page (window-buffer))
                           (equal "web" (+workspace-current-name))
                           (progn (workbench-web-leave)
                                  (equal origin (+workspace-current-name)))))))
        (let* ((first (visit a "files-frame-a" "https://docs.example.org/render"))
               (second (visit b "files-frame-b" "https://docs.example.org/size")))
          (and (not (eq first second))
               (leave b second "files-frame-b")
               (leave a first "files-frame-a")
               (= 2 (length wb-web-requests))))))))

(provide 'wb-web-fixture)
