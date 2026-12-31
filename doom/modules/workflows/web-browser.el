;;; web-browser.el --- Workbench tabs and native page controls -*- lexical-binding: t; -*-

;; Do not load EWW until the user asks to navigate. Only pages opened by
;; Workbench participate in the tab strip or get local key bindings.
(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(unless (featurep 'workbench-web-saved) (load! "../tools/web-saved"))
(declare-function workbench-view-graphics-p "../tools/display")
(declare-function workbench-web-saved "../tools/web-saved")
(declare-function workbench-web-save-mark "../tools/web-saved")
(declare-function workbench-web-https-p "../tools/web")
(declare-function workbench-web-visit "../tools/web")
(declare-function workbench-web--profile "../tools/web")
(declare-function workbench/web-go "../tools/web")
(declare-function workbench/web-open-url "../tools/web")
(declare-function evil-local-set-key "ext:evil-core")
(declare-function eww-back-url "eww")
(declare-function eww-forward-url "eww")
(declare-function eww-reload "eww")
(declare-function eww-render "eww")
(declare-function eww-readable "eww")
(declare-function eww-toggle-images "eww")
(declare-function eww-browse-with-external-browser "eww")
(declare-function eww-copy-page-url "eww")
(declare-function shr-next-link "shr")
(declare-function shr-previous-link "shr")
(defvar eww-data)
(defvar workbench-action-local-entries)
(defvar url-http-response-status)
(defvar url-callback-function)
(defvar url-callback-arguments)
(defvar eww-history)
(defvar eww-history-position)
(defvar shr-inhibit-images)
(defvar shr-max-width)
(defvar shr-fill-text)
(defvar evil-state)
(defvar shr-use-colors)
(defvar workbench/profile)

(defvar workbench-web--tabs nil "Live Workbench pages in creation order.")
(defvar-local workbench-web--managed nil "Owning daemon profile, or nil for ordinary EWW.")
(defvar-local workbench-web--page-label nil)
(defvar-local workbench-web--page-address nil)
(defvar-local workbench-web--mark nil)

(defun workbench-web--owned-p (page)
  "Whether PAGE belongs to the current profile, including on late EWW replies."
  (and (buffer-live-p page)
       (let ((owner (buffer-local-value 'workbench-web--managed page)))
         (and owner (equal owner (default-value 'workbench/profile))))))

(defun workbench-web-tabs ()
  "Return this profile's live tabs in stable order across windows."
  (seq-filter #'workbench-web--owned-p workbench-web--tabs))

(defun workbench-web--stop-transfers (&optional request)
  "Stop only this tab's REQUEST, or all its outstanding transfers on close."
  ;; URL creates a fresh transport buffer, including after a redirect.
  ;; Only stop an in-flight EWW response explicitly targeting this page.
  ;; Idle pooled connections and ordinary EWW tabs have no such owner.
  (let ((page (current-buffer)))
    (when (workbench-web--owned-p page)
      (dolist (job (process-list))
        (when-let* ((response (process-buffer job))
                    ((buffer-live-p response)) ((not (eq response page))))
          (with-current-buffer response
            (when (and (not buffer-file-name)
                       (local-variable-p 'url-callback-function)
                       (memq url-callback-function '(eww-render workbench-web--receive))
                       (local-variable-p 'url-callback-arguments)
                       (memq page url-callback-arguments)
                       (or (not request) (memq request url-callback-arguments)))
              (set-process-sentinel job #'ignore)
              (delete-process job)
              (kill-buffer response))))))))

(defun workbench-web--forget ()
  (workbench-web--stop-transfers)
  (setq workbench-web--tabs (delq (current-buffer) workbench-web--tabs))
  (force-mode-line-update t))

(defun workbench-web--plain (text)
  "Keep untrusted web labels on one line with no inherited display properties."
  (string-trim (replace-regexp-in-string
                "[[:cntrl:]\u2028-\u202e\u2066-\u2069]+" " "
                (substring-no-properties (or text "")))))

(defun workbench-web--short (text width)
  (truncate-string-to-width text (max 1 width) nil nil "…"))

(defun workbench-web--address (url)
  "Show the scheme, host and path. Exclude credentials, query and fragment."
  (let ((case-fold-search t))
    (if (and (stringp url)
             (string-match "\\`\\(https?://\\)\\([^/?#]+\\)\\([^?#]*\\)" url))
        (let ((scheme (match-string 1 url)) (host (match-string 2 url))
              (path (match-string 3 url)))
          (workbench-web--plain (concat scheme (car (last (split-string host "@"))) path)))
      "Local page")))

(defun workbench-web--tab-label (page)
  (or (buffer-local-value 'workbench-web--page-label page) "Loading…"))

(defun workbench-web-select (page)
  "Switch to PAGE without reloading, retaining its point and history."
  (unless (memq page (workbench-web-tabs)) (user-error "That tab has closed"))
  (switch-to-buffer page))

(defun workbench-web--step (delta)
  (let* ((tabs (workbench-web-tabs)) (n (length tabs))
         (index (cl-position (current-buffer) tabs)))
    (when (zerop n) (user-error "No open pages yet"))
    (workbench-web-select (nth (mod (+ (or index (if (> delta 0) -1 0)) delta) n) tabs))))

(defun workbench-web-next-tab () (interactive) (workbench-web--step 1))
(defun workbench-web-previous-tab () (interactive) (workbench-web--step -1))

(defun workbench-web--choose (prompt entries)
  "Pick a value from numbered ENTRIES, including duplicate page titles."
  (unless entries (user-error "Nothing to select"))
  (let* ((options (cl-loop for (label . value) in entries for n from 1
                           collect (cons (format "%02d  %s" n label) value)))
         (history-add-new-input nil)
         (choice (completing-read prompt options nil t nil t)))
    (or (cdr (assoc choice options)) (user-error "No selection"))))

(defun workbench-web-pages ()
  "Switch to an open tab by title or address."
  (interactive)
  (let ((tabs (workbench-web-tabs)))
    (unless tabs (user-error "No open pages yet"))
    (workbench-web-select
     (if (null (cdr tabs)) (car tabs)
       (workbench-web--choose
        "Switch tab: "
        (mapcar (lambda (page)
                  (cons (concat (workbench-web--tab-label page) "   "
                                (buffer-local-value 'workbench-web--page-address page)) page))
                tabs))))))

(defun workbench-web-open-link ()
  "Open the HTTPS link at point as a separate Workbench tab."
  (interactive)
  (let ((url (get-text-property (point) 'shr-url)))
    (unless url (user-error "Move to a link first"))
    (workbench-web-visit url workbench-web--managed)))

(defun workbench-web-find-link ()
  "Filter links using Workbench completion. RET at the result follows it."
  (interactive)
  (let (links)
    (save-excursion
      (goto-char (point-min))
      (while (< (point) (point-max))
        (let ((url (get-text-property (point) 'shr-url))
              (end (next-single-property-change (point) 'shr-url nil (point-max))))
          (when (stringp url)
            (push (cons (concat (workbench-web--short
                                 (workbench-web--plain (buffer-substring-no-properties (point) end)) 80)
                                "   " (workbench-web--address url)) (point)) links))
          (goto-char end))))
    (unless links (user-error "No links on this page"))
    (goto-char (workbench-web--choose "Jump to link: " (nreverse links)))
    (message "RET follows this link. T opens it in a new tab")))

(defun workbench-web-bookmarks ()
  "Open a saved address through the same checks as a typed address."
  (interactive)
  (let ((marks (workbench-web-saved)) (profile (default-value 'workbench/profile)))
    (unless marks (user-error "No bookmarks yet. Press m on a page to save it"))
    (workbench-web-visit
     (workbench-web--choose
      "Open bookmark: "
      (mapcar (lambda (item) (cons (concat (aref item 0) "   " (aref item 1)) (aref item 1)))
              marks))
     profile)))

(defun workbench-web--bookmark-status (marks)
  (setq workbench-web--mark
        (seq-find (lambda (item) (equal (aref item 1) workbench-web--page-address)) marks)))

(defun workbench-web--bookmarks-changed ()
  (let ((marks (workbench-web-saved)))
    (dolist (page (workbench-web-tabs))
      (with-current-buffer page (workbench-web--bookmark-status marks))))
  (force-mode-line-update t))

(defun workbench-web-remove-mark (mark)
  (let ((profile (default-value 'workbench/profile)))
    (when (yes-or-no-p (format "Remove “%s” from bookmarks? " (aref mark 0)))
      (unless (equal profile (default-value 'workbench/profile)) (user-error "Profile changed"))
      (workbench-web-save-mark (aref mark 0) (aref mark 1) t)
      (workbench-web--bookmarks-changed)
      (message "Bookmark removed"))))

(defun workbench-web-bookmark ()
  "Toggle a bookmark for the current HTTPS page in this profile only."
  (interactive)
  (when (and workbench-web--managed (not (workbench-web--owned-p (current-buffer))))
    (user-error "Profile changed. Open the page in this profile first"))
  (let* ((url (plist-get eww-data :url))
         (profile (default-value 'workbench/profile))
         (base (workbench-web--address url)))
    (unless (workbench-web-https-p url) (user-error "Only HTTPS pages can be bookmarked"))
    (workbench-web--bookmark-status (workbench-web-saved))
    (if workbench-web--mark (workbench-web-remove-mark workbench-web--mark)
      (when (and (not (equal url base))
                 (not (yes-or-no-p (format "Save %s without query or fragment? " base))))
        (user-error "Nothing saved"))
      (let* ((history-add-new-input nil)
             (name (read-string "Bookmark name: " (workbench-web--short
                                                  (if (equal base url) workbench-web--page-label base)
                                                  120) t)))
        (unless (equal profile (default-value 'workbench/profile)) (user-error "Profile changed"))
        (workbench-web-save-mark (string-trim name) base)
        (workbench-web--bookmarks-changed)
        (message "Saved in %s Web bookmarks" profile)))))

(defun workbench-web-reader ()
  "Toggle EWW's reader view using the source of the current page."
  (interactive)
  (unless (plist-get eww-data :source) (user-error "Reader needs a loaded HTML page"))
  (let ((response (plist-get eww-data :workbench-http)))
    (eww-readable 'toggle)
    ;; EWW builds a fresh history entry for the same document.
    (when response (setq eww-data (plist-put eww-data :workbench-http response)))))

(defconst workbench-web--page-keys
  '(("a" workbench/web-go "Address or search")
    ("o" workbench/web-open-url "Open HTTPS address")
    ("b" workbench-web-pages "Switch tab")
    ("M-n" workbench-web-next-tab "Next tab")
    ("M-p" workbench-web-previous-tab "Previous tab")
    ("T" workbench-web-open-link "Open link in new tab")
    ("f" workbench-web-find-link "Jump to link by name")
    ("H" eww-back-url "Back")
    ("L" eww-forward-url "Forward")
    ("r" eww-reload "Reload page")
    ("R" workbench-web-reader "Toggle reader")
    ("M-I" eww-toggle-images "Toggle images and reload")
    ("m" workbench-web-bookmark "Save or remove bookmark")
    ("B" workbench-web-bookmarks "Open bookmark")
    ("C-s" isearch-forward "Find on page")
    ("C-c y" eww-copy-page-url "Copy page URL")
    ("C-c e" eww-browse-with-external-browser "Open externally")))

(defun workbench-web--page-action (key)
  "Use the same registered command for the toolbar and KEY on this page."
  (cadr (assoc key workbench-action-local-entries)))

(defun workbench-web-actions ()
  "Filter available commands by name, or learn the key for next time."
  (interactive)
  (let ((command (workbench-web--choose
                  "Web action: "
                  (cl-loop for (key cmd label) in workbench-action-local-entries
                           collect (cons (format "%-32s %s" label key) cmd)))))
    (call-interactively command)))

(defun workbench-web--control (label help action &optional face)
  "Make a mouse control that operates in the clicked window, even in a split."
  (let ((map (make-sparse-keymap)))
    (when action
      (let ((click (lambda (event)
                     (interactive "e")
                     (let ((window (posn-window (event-start event))))
                       (when (window-live-p window)
                         (select-window window)
                         (if (commandp action) (call-interactively action)
                           (funcall action)))))))
        (dolist (area '(header-line tab-line))
          (define-key map (vector area 'down-mouse-1) #'ignore)
          (define-key map (vector area 'mouse-1) click))))
    ;; Strings returned from :eval still undergo mode-line percent expansion.
    (setq label (string-replace "%" "%%" label))
    (when (and (workbench-view-graphics-p) (string-prefix-p " " label))
      (setq label (copy-sequence label))
      (put-text-property 0 1 'display '(space :width 1 :height 1.65 :ascent 70) label))
    (propertize label 'face (or face (if action 'mode-line-emphasis 'shadow))
                'mouse-face (and action 'highlight) 'pointer (if action 'hand 'arrow)
                'local-map map 'help-echo help)))

(defun workbench-web--tab-line ()
  "Show a stable slice of tabs around the active page, plus a full picker."
  (let* ((tabs (workbench-web-tabs)) (n (length tabs))
         (width (max 20 (- (window-total-width) 4)))
         (slot (max 1 (min (max n 1) (/ (- width 18) 17))))
         (index (or (cl-position (current-buffer) tabs) 0))
         (offset (max 0 (min (- n slot) (- index (/ slot 2)))))
         (room (max 3 (min 28 (/ (- width 17) slot)))))
    (concat
     (workbench-web--control " Web " "Web home · SPC w b"
                             (workbench-web--page-action "C-c h") 'font-lock-keyword-face)
     (when (>= width 28)
       (mapconcat
        (lambda (page)
          (let ((active (eq page (current-buffer))))
            (workbench-web--control
             (concat " " (workbench-web--short (workbench-web--tab-label page) (- room 2)) " ")
             (or (buffer-local-value 'workbench-web--page-address page) "Open tab")
             (lambda () (workbench-web-select page))
             (if active '(:inherit mode-line-emphasis :weight bold :underline t) 'shadow))))
        (seq-take (nthcdr offset tabs) slot) " "))
     (workbench-web--control " + " "New tab · a" #'workbench/web-go)
     (workbench-web--control (format (if (= n 1) " %d tab " " %d tabs ") n) "All tabs · b" #'workbench-web-pages 'shadow))))

(defun workbench-web--toolbar ()
  "Keep the address and actions reachable as the split narrows."
  (let* ((width (max 16 (- (window-total-width) 5)))
         (wide (>= width 94))
         (tls (plist-get (plist-get eww-data :peer) :warnings))
         (address (or workbench-web--page-address "Loading…"))
         (left (concat
                (workbench-web--control (if wide " ← Back " " ← ") "Back · H"
                                        (and (< eww-history-position (length eww-history)) #'eww-back-url))
                (workbench-web--control (if wide " Forward → " " → ") "Forward · L"
                                        (and (> eww-history-position 1) #'eww-forward-url))
                (when (>= width 36)
                  (workbench-web--control " ↻ " "Reload · r" #'eww-reload))))
         (right (concat
                 (when (>= width 40)
                   (workbench-web--control (if workbench-web--mark " ★ " " ☆ ") "Bookmark · m"
                                           #'workbench-web-bookmark
                                           (and workbench-web--mark 'warning)))
                 (when (>= width 74)
                   (concat
                    (workbench-web--control " Reader " "Toggle reader · R" #'workbench-web-reader
                                            (and (plist-get eww-data :readable) 'success))
                    (workbench-web--control (if shr-inhibit-images " Images off " " Images on ")
                                            "Toggle images · M-I" #'eww-toggle-images
                                            (if shr-inhibit-images 'shadow 'success))))
                 (when wide (workbench-web--control " Find " "Find on page · C-s" #'isearch-forward))
                 (workbench-web--control (if wide " More " " … ") "All page actions · ?" #'workbench-web-actions)
                 (when (>= width 52)
                   (workbench-web--control " × " "Close tab · x" (workbench-web--page-action "x")))))
         (room (max 1 (- width (string-width left) (string-width right) 2))))
    (concat left
            (workbench-web--control
             (concat " " (truncate-string-to-width (if tls (concat "TLS warning  " address) address)
                                                  room nil ?\s "…") " ")
             (concat (if tls "Certificate warning · " "") address " · Address or search (a)")
             #'workbench/web-go (if tls 'error '(:inherit highlight :weight normal)))
            right)))

(defun workbench-web--page-changed (&rest _)
  "Restore browser controls after EWW updates its own header, including history."
  (when (workbench-web--owned-p (current-buffer))
    (let* ((url (plist-get eww-data :url))
           (address (workbench-web--address url))
           (title (workbench-web--plain (plist-get eww-data :title))))
      (unless (equal address workbench-web--page-address)
        (setq workbench-web--page-address address)
        (workbench-web--bookmark-status (ignore-errors (workbench-web-saved))))
      (setq workbench-web--page-label
            (if (or (string-empty-p title) (string-prefix-p "https://" title))
                (string-remove-prefix "https://" address)
              (workbench-web--short title 140)))
      (setq-local header-line-format '(:eval (workbench-web--toolbar)))
      (force-mode-line-update t))))

(defun workbench-web--record-response (status page)
  "Retain only the response code with the EWW history entry for PAGE.
EWW calls this in the transport buffer, before discarding its headers."
  (when (workbench-web--owned-p page)
    (let ((code (bound-and-true-p url-http-response-status)))
      (with-current-buffer page
        (setq eww-data
              (plist-put eww-data :workbench-http
                         (cond ((and (integerp code) (<= 100 code 599)) code)
                               ((plist-get status :error) 'failed))))))))

(defun workbench-web--response ()
  "Don't infer a status from the title or page body."
  (let ((code (plist-get eww-data :workbench-http)))
    (cond ((eq code 'failed) (propertize "Request failed  " 'face 'error))
          ((integerp code)
           (propertize (format "HTTP %d  " code) 'face
                       (cond ((>= code 400) 'error) ((>= code 300) 'warning) (t 'success))))
          (t ""))))

(defun workbench-web--abandon (page request &optional failed)
  "Settle REQUEST on PAGE without replacing a completed document on reload."
  (when (workbench-web--owned-p page)
    (with-current-buffer page
      (when failed (workbench-web--stop-transfers request))
      (when-let* ((entry (seq-find (lambda (item) (eq request (plist-get item :workbench-request)))
                                   (cons eww-data eww-history))))
        ;; EWW shares the entry with history. Adding a missing key via
        ;; setf can prepend it to the local binding and lose the update.
        (plist-put entry :workbench-request nil)
        (when failed (plist-put entry :workbench-http 'failed))
        ;; Back can save a Loading placeholder, even after a second request.
        ;; Keep Forward local and leave any retry up to the reader.
        (when (plist-get request :loading)
          (let ((text (if failed "Page unavailable. Press r to reload."
                        "Page left before loading finished. Press r to reload.")))
            (plist-put entry :text text)
            (plist-put entry :point 1)
            (when (eq entry eww-data)
              (let ((inhibit-read-only t))
                (erase-buffer) (insert text) (goto-char (point-min))))))))))

(defun workbench-web--receive (status url point page encode request)
  "Render only the latest REQUEST for PAGE's current history entry."
  (if (and (workbench-web--owned-p page)
           (eq request (plist-get (buffer-local-value 'eww-data page) :workbench-request)))
      (progn
        (with-current-buffer page (setf (plist-get eww-data :workbench-request) nil))
        (workbench-web--record-response status page)
        (eww-render status url point page encode))
    ;; EWW normally consumes the response buffer. We own it on discard.
    (kill-buffer (current-buffer))
    (workbench-web--abandon page request)))

(defun workbench-web--retrieve (retrieve url callback args)
  "Tag requests for managed EWW history entries, including same-URL reloads."
  (let ((page (and (eq callback 'eww-render) (nth 2 args))))
    (if (not (workbench-web--owned-p page))
        (funcall retrieve url callback args)
      (let (request started)
        (with-current-buffer page
          ;; A fresh identity per attempt, even if URLs and points coincide.
          (let ((prior (plist-get eww-data :workbench-request)))
            (setq request (list :loading (or (null (cadr args)) (plist-get prior :loading))))
            (setq eww-data (plist-put eww-data :workbench-request request))))
        (unwind-protect
            (prog1 (funcall retrieve url #'workbench-web--receive
                            (list (car args) (cadr args) page (nth 3 args) request))
              (setq started t))
          (unless started (workbench-web--abandon page request t)))))))

(with-eval-after-load 'eww
  (advice-add 'eww-retrieve :around #'workbench-web--retrieve)
  ;; EWW replaces header-line-format even when restoring cached history,
  ;; which does not run eww-after-render-hook.
  (advice-add 'eww-update-header-line-format :after #'workbench-web--page-changed))

(defun workbench-web--margins (window)
  "Fit the reading column to this WINDOW without reloading or dropping input."
  (when (and (window-live-p window)
             (eq (window-buffer window) (current-buffer)))
    (let* ((space (window-total-width window))
           (inset (if (< space 48) 0 (max 2 (/ (- space 96) 2)))))
      (unless (= (or (car (window-margins window)) 0) inset)
        (set-window-margins window inset inset)))))

(defun workbench-web--style ()
  "Use the active theme, reflow paragraphs on resize, and respect image choices."
  (setq-local workbench-web--managed (workbench-web--profile)
              shr-max-width 94 shr-fill-text nil shr-use-colors nil
              line-spacing 0.20 truncate-lines nil truncate-partial-width-windows nil)
  (add-hook 'window-buffer-change-functions #'workbench-web--margins nil t)
  (add-hook 'window-size-change-functions #'workbench-web--margins nil t)
  (when-let* ((window (get-buffer-window (current-buffer)))) (workbench-web--margins window)))

(defun workbench-web--status ()
  "Preview link targets without showing query strings in the status bar."
  (let* ((url (get-text-property (point) 'shr-url))
         (space (max 10 (- (window-total-width) 12)))
         (state (if (bound-and-true-p evil-state) (upcase (symbol-name evil-state)) "WEB"))
         (badge (concat " " (upcase workbench-web--managed) " · " state "  "))
         (response (workbench-web--response))
         (hint (cond (url (concat "↗ " (workbench-web--address url)))
                     ((< space 64) "? Actions   q Return")
                     (t "TAB Links    RET Follow    T New tab    ? Actions    q Return"))))
    (concat (propertize badge 'face 'font-lock-keyword-face)
            response (string-replace "%" "%%"
                                     (workbench-web--short hint (- space (length badge) (length response)))))))

(defun workbench-web-attach (home close leave)
  "Attach page controls, using the owner's HOME, CLOSE and LEAVE commands."
  (unless (derived-mode-p 'eww-mode) (user-error "Expected an EWW page"))
  (when (and workbench-web--managed (not (workbench-web--owned-p (current-buffer))))
    (user-error "Profile changed. Open the page in this profile first"))
  (unless (memq (current-buffer) workbench-web--tabs)
    (setq-local workbench-web--managed (workbench-web--profile))
    ;; Both finders use the same fixed labels. Page titles, addresses and
    ;; bookmarks never become command names or completion history.
    (setq-local workbench-action-local-entries
                (append workbench-web--page-keys
                        (list (list "C-c h" home "Web home")
                              (list "x" close "Close tab")
                              (list "q" leave "Return to workspace"))))
    (setq workbench-web--tabs (append (seq-filter #'buffer-live-p workbench-web--tabs)
                                     (list (current-buffer))))
    (add-hook 'kill-buffer-hook #'workbench-web--forget nil t)
    (add-hook 'change-major-mode-hook #'workbench-web--forget nil t)
    (use-local-map (copy-keymap (current-local-map)))
    (dolist (entry (append workbench-action-local-entries
                           '(("?" workbench-web-actions) ("C-c l" workbench/web-go)
                             ("<tab>" shr-next-link) ("<backtab>" shr-previous-link))))
      (let ((key (kbd (car entry))) (command (cadr entry)))
        (local-set-key key command)
        (when (featurep 'evil) (evil-local-set-key 'normal key command))))
    (setq-local tab-line-format '(:eval (workbench-web--tab-line))
                mode-line-format '((:eval (workbench-web--status)) "   %p")))
  (workbench-web--page-changed))

(provide 'workbench-web-browser)
;;; web-browser.el ends here
