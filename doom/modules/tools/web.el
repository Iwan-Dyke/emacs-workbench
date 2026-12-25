;;; web.el --- Opt-in typed web search for Workbench -*- lexical-binding: t; -*-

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
    (require 'eww)
    (require 'url-util)
    (unless (libxml-available-p)
      (user-error "EWW needs an Emacs build with libxml2"))
    (let ((eww-retrieve-command nil) ; Use Emacs URL, never shell arguments.
          (eww-url-transformers nil)
          (eww-mode-hook (cons (lambda () (setq-local shr-inhibit-images t))
                               eww-mode-hook)))
      (eww (concat prefix (url-hexify-string query)) t))))

(provide 'workbench-web)
;;; web.el ends here
