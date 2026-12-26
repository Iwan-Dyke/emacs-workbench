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

(defun workbench-web--profile ()
  "Read the active daemon profile, ignoring buffer-local values."
  (let ((name (and (default-boundp 'workbench/profile) (default-value 'workbench/profile))))
    (unless (member name '("personal" "work"))
      (user-error "Choose a Workbench profile first"))
    name))

(defun workbench-web--read (prompt)
  "Read a clean line with no default, region, completion or saved history."
  (let* ((history-add-new-input nil)
         (value (substring-no-properties (read-string prompt nil t))))
    (when (or (string-empty-p (string-trim value))
              (string-match-p "[[:cntrl:]\u2028-\u202e\u2066-\u2069]" value))
      (user-error "Enter a single line without control characters"))
    value))

(defun workbench-web--search (profile prefix raw)
  "Validate RAW and send a query only to the original approved PREFIX."
  (let ((query (string-trim raw)))
    (when (> (length query) 256)
      (user-error "Type a search of at most 256 characters"))
    (when (and (equal profile "work")
               (not (yes-or-no-p (format "Send “%s” to %s? " query prefix))))
      (user-error "Search cancelled"))
    (unless (and (equal profile (workbench-web--profile))
                 (equal prefix (workbench-web--endpoint profile)))
      (user-error "Web settings changed. Start again"))
    (require 'url-util)
    (workbench-web--display (concat prefix (url-hexify-string query)))))

;;;###autoload
(defun workbench/web-search ()
  "Send only a typed search to this profile's configured provider."
  (interactive)
  (let* ((profile (workbench-web--profile))
         (prefix (workbench-web--endpoint profile)))
    (workbench-web--search
     profile prefix
     (workbench-web--read (format "Web · %s  " (car (split-string (substring prefix 8) "/")))))))

(defun workbench-web-https-p (address)
  "Accept only an explicit HTTPS ADDRESS without user information."
  (let ((case-fold-search nil))
    (and (stringp address)
         (string-match-p
          (rx string-start "https://" (+ (any "a-zA-Z0-9-"))
              (* "." (+ (any "a-zA-Z0-9-"))) (? ":" (+ (any "0-9")))
              (? (any "/?#") (* nonl)) string-end)
          address)
         (not (string-match-p
               (rx (or space cntrl "\\" (any "\u2028-\u202e\u2066-\u2069")))
               address)))))

(defun workbench-web-visit (address &optional profile)
  "Open ADDRESS directly, keeping all work prompts and profile checks."
  (setq profile (or profile (workbench-web--profile)))
  (unless (workbench-web-https-p address)
    (user-error "Enter a full https:// address without spaces or credentials"))
  (unless (equal profile (workbench-web--profile)) (user-error "Profile changed. Start again"))
  (setq address (substring-no-properties address))
  (when (and (equal profile "work")
             (not (yes-or-no-p (format "Open %s in the work browser? " address))))
    (user-error "Navigation cancelled"))
  (unless (equal profile (workbench-web--profile)) (user-error "Profile changed. Start again"))
  (workbench-web--display address))

(defun workbench/web-open-url ()
  "Visit an explicitly typed HTTPS address. Never search the input."
  (interactive)
  (let ((profile (workbench-web--profile)))
    (workbench-web-visit (workbench-web--read "Open HTTPS address: ") profile)))

(defun workbench/web-go ()
  "Open an HTTPS site or search. Refuse ambiguous addresses and local paths."
  (interactive)
  (let* ((profile (workbench-web--profile))
         (prefix (ignore-errors (workbench-web--endpoint profile)))
         (input (string-trim (workbench-web--read
                              (if prefix "Search or enter address: " "Enter HTTPS site: "))))
         (case-fold-search nil))
    (cond
     ((string-prefix-p "https://" input) (workbench-web-visit input profile))
     ((string-match-p (rx string-start
                          (or "localhost" (seq (+ (any "a-zA-Z0-9-"))
                                               (+ "." (+ (any "a-zA-Z0-9-")))))
                          (or string-end (any ":/?#"))) input)
      (workbench-web-visit (concat "https://" input) profile))
     ((or (string-match-p (rx string-start (or (any "/.~\\") (seq (+ (not space)) ":"))) input)
          (string-match-p (rx (or "://" "@" "\\")) input)
          (and (not (string-match-p " " input)) (string-match-p "[./?#]" input)))
      (user-error "Check the HTTPS address or use SPC s w to search explicitly"))
     ((not prefix) (user-error "Search is off for %s. Enter an HTTPS site" profile))
     (t (workbench-web--search profile prefix input)))))

(provide 'workbench-web)
;;; web.el ends here
