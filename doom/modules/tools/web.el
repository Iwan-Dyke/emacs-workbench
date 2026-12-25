;;; web.el --- Explicit EWW searches and HTTPS addresses -*- lexical-binding: t; -*-

(require 'subr-x)
(declare-function url-hexify-string "url-util")

(defvar workbench/profile)
(defvar eww-retrieve-command)
(defvar eww-url-transformers)
(defvar eww-mode-hook)
(defvar shr-inhibit-images)
(declare-function eww "eww" (url &optional new-buffer buffer))

(defvar workbench-web-endpoints
  '(("personal" . "https://html.duckduckgo.com/html/?q="))
  "Explicit (PROFILE . HTTPS-PREFIX) entries for typed web searches.
Use trusted local configuration only.  Each prefix must end in a single
empty query parameter, for example https://search.example.org/search?q=.
Work needs its own approved entry.  Do not include credentials or tokens.")
(put 'workbench-web-endpoints 'risky-local-variable t)

(defvar workbench-web-display-function #'workbench-web-browse
  "Display an approved address. Workbench supplies the workspace destination.")
(put 'workbench-web-display-function 'risky-local-variable t)

(defun workbench-web-browse (address)
  "Open ADDRESS in a new EWW buffer, leaving ordinary browser settings alone."
  (let ((eww-retrieve-command nil)
        (eww-url-transformers nil)
        (eww-mode-hook (cons (lambda () (setq-local shr-inhibit-images t))
                             eww-mode-hook)))
    (eww address t)))

(defun workbench-web--display (address)
  "Check prerequisites before letting the display function change workspace."
  (require 'eww)
  (unless (libxml-available-p)
    (user-error "EWW needs an Emacs build with libxml2"))
  (funcall (default-value 'workbench-web-display-function) address))

(defun workbench-web--endpoint (profile)
  "Resolve a trusted PROFILE prefix, ignoring buffer and directory overrides."
  (unless (member profile '("personal" "work"))
    (user-error "Choose a Workbench profile first"))
  (let ((prefix (cdr (assoc profile (default-value 'workbench-web-endpoints))))
        (case-fold-search nil))
    (unless prefix
      (user-error "Web search is off for %s. Configure an approved endpoint first" profile))
    (unless (and (stringp prefix)
                 (string-match-p
                  (rx string-start "https://" (+ (any "a-zA-Z0-9-"))
                      (* "." (+ (any "a-zA-Z0-9-")))
                      (? ":" (+ (any "0-9"))) "/" (* (any "a-zA-Z0-9._~/-"))
                      "?" (+ (any "a-zA-Z0-9_-")) "=" string-end)
                  prefix))
      (user-error "Use an HTTPS search prefix ending in /path?q="))
    (substring-no-properties prefix)))

(defun workbench-web--query (prefix)
  "Read a single line, starting empty and without adding to minibuffer history."
  (let* ((history-add-new-input nil)
         (raw (read-string (format "Web · %s  " (car (split-string (substring prefix 8) "/")))
                           nil t))
         (query (string-trim (substring-no-properties raw))))
    (when (or (string-empty-p query) (> (length query) 256)
              (string-match-p "[[:cntrl:]\u2028\u2029]" raw))
      (user-error "Type a single search line of 1 to 256 characters"))
    query))

;;;###autoload
(defun workbench/web-search ()
  "Send only a typed query to this profile's endpoint and open a fresh EWW.
Work searches require explicit confirmation.  The resulting page is a
normal web buffer, subject to EWW history, redirects and browsing policy."
  (interactive)
  (let* ((profile (and (default-boundp 'workbench/profile) (default-value 'workbench/profile)))
         (prefix (workbench-web--endpoint profile))
         (query (workbench-web--query prefix)))
    (when (and (equal profile "work")
               (not (yes-or-no-p (format "Send “%s” to %s? " query prefix))))
      (user-error "Search cancelled"))
    ;; A recursive edit can change the daemon's settings during a prompt.
    (unless (and (equal profile (default-value 'workbench/profile))
                 (equal prefix (workbench-web--endpoint profile)))
      (user-error "Web settings changed. Start again"))
    (require 'url-util)
    (workbench-web--display (concat prefix (url-hexify-string query)))))

(defun workbench/web-open-url ()
  "Visit an explicitly typed HTTPS address. Never turn an address into a query."
  (interactive)
  (let ((profile (and (default-boundp 'workbench/profile) (default-value 'workbench/profile))))
    (unless (member profile '("personal" "work"))
      (user-error "Choose a Workbench profile first"))
    ;; EWW's interactive prompt can suggest a selection or search ambiguous
    ;; input. Keep navigation independent of both the editor and search.
    (let ((address (let ((history-add-new-input nil))
                     (substring-no-properties (read-string "Open HTTPS address: " nil t)))))
      (let ((case-fold-search nil))
        (unless (and (string-match-p
                      (rx string-start "https://" (+ (any "a-zA-Z0-9-"))
                          (* "." (+ (any "a-zA-Z0-9-"))) (? ":" (+ (any "0-9")))
                          (? (any "/?#") (* nonl)) string-end)
                      address)
                     (not (string-match-p
                           (rx (or space cntrl "\\" (any "\u2028-\u202e\u2066-\u2069")))
                           address)))
          (user-error "Enter a full https:// address without spaces or credentials")))
      (when (and (equal profile "work")
                 (not (yes-or-no-p (format "Open %s in the work browser? " address))))
        (user-error "Navigation cancelled"))
      (unless (equal profile (default-value 'workbench/profile))
        (user-error "Profile changed. Start again"))
      (workbench-web--display address))))

(provide 'workbench-web)
;;; web.el ends here
