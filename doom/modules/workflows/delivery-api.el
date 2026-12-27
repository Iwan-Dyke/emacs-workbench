;;; workflows/delivery-api.el --- Scoped Jira Cloud reads -*- lexical-binding: t; -*-

;; Use the existing credentials for fields the CLI search projection omits,
;; the project directory and partial comment threads. No mutation endpoints.
(require 'subr-x)
(require 'json)
(require 'cl-lib)
(require 'seq)
(require 'url-util)
(defvar workbench/profile)
(defvar workbench-jira-project)
(declare-function workbench-async-run "../tools/async-eval")
(declare-function workbench-jira-valid-key-p "../tools/jira")

(defconst workbench-delivery--people-page-size 100)
(defconst workbench-delivery--comment-page-size 50)

(defun workbench-delivery--jira-config ()
  "Read only simple top-level connection settings from the local CLI config.
Never look in the current project, load YAML directives or follow a TRAMP path."
  (let* ((root (or (getenv "XDG_CONFIG_HOME") "~/.config"))
         (path (or (getenv "JIRA_CONFIG_FILE") (concat root "/.jira/.config.yml"))))
    (when (and (file-name-absolute-p path) (not (file-remote-p path))
               (file-regular-p path) (file-readable-p path))
      (with-temp-buffer
        (insert-file-contents path nil 0 (* 1024 1024))
        (let ((case-fold-search nil) settings)
          (while (re-search-forward
                  "^\\(server\\|login\\|auth_type\\|installation\\):[ \t]*\\(['\"]?\\)\\([^ \t\n\r\"']+\\)\\2[ \t\r]*$"
                  nil t)
            (push (cons (match-string 1) (match-string 3)) settings))
          settings)))))

(defun workbench-delivery--connection ()
  "Return Jira Cloud base URL and curl authentication input, or a failure.
Only reuse the configured CLI authentication for an HTTPS Cloud origin.
Keep the request and credentials off the command line and out of history."
  (let* ((config (ignore-errors (workbench-delivery--jira-config)))
         (server (or (getenv "JIRA_SERVER") (alist-get "server" config nil nil #'equal)))
         (login (or (getenv "JIRA_LOGIN") (alist-get "login" config nil nil #'equal)))
         (installation (or (getenv "JIRA_INSTALLATION")
                           (alist-get "installation" config nil nil #'equal) "cloud"))
         (auth (downcase (or (getenv "JIRA_AUTH_TYPE")
                             (alist-get "auth_type" config nil nil #'equal) "basic")))
         (token (getenv "JIRA_API_TOKEN"))
         (case-fold-search t))
    (cond
     ((not (and server (string-match-p
                        "\\`https://\\(?:[a-z0-9-]+\\.atlassian\\.net\\|api\\.atlassian\\.com/ex/jira/[0-9a-f-]+\\)/?\\'"
                        server)
                (equal (downcase installation) "cloud")))
      'configuration)
     ((not (member auth '("basic" "bearer"))) 'credentials)
     ((or (not token) (string-empty-p token))
      (if (and (equal auth "basic") (file-readable-p "~/.netrc"))
          (cons (string-remove-suffix "/" server) "netrc\n")
        'credentials))
     ((or (and (equal auth "basic") (not login))
          (string-match-p "[[:cntrl:]\"\\\\]" token)) 'credentials)
     (t
      (cons (string-remove-suffix "/" server)
            (concat "header = \"Authorization: "
                    (if (equal auth "bearer") (concat "Bearer " token)
                      (concat "Basic "
                              (base64-encode-string
                               (encode-coding-string (concat login ":" token) 'utf-8) t)))
                    "\"\n"))))))

(defun workbench-delivery--api-response (exit output)
  "Decode a bounded JSON response from curl EXIT and OUTPUT.
Never propagate server error pages, credentials or diagnostic text."
  (cond
   ((not (eq exit 0)) 'network)
   ((not (string-match "\n\\([0-9]\\{3\\}\\)\\'" output)) 'network)
   (t
    (pcase (match-string 1 output)
      ("200" (condition-case nil
                 (or (json-parse-string (substring output 0 (match-beginning 0))
                                        :null-object nil :false-object :false)
                     'invalid)
               (error 'invalid)))
      ("400" 'query)
      ("401" 'credentials)
      ("403" 'permission)
      ("429" 'rate)
      (_ 'network)))))

(defun workbench-delivery--work-profile-p ()
  (and (equal (default-value 'workbench/profile) "work")
       (equal workbench/profile "work")))

(defun workbench-delivery--api-get (job resource callback)
  "Read a fixed Jira RESOURCE asynchronously for JOB. Deliver to CALLBACK.
Do not load .curlrc, accept redirects, invoke a shell or write response files."
  (let ((connection (and (workbench-delivery--work-profile-p)
                         (workbench-delivery--connection))))
    (if (not (consp connection))
        (funcall callback (or connection 'configuration))
      (let ((default-directory (expand-file-name "~/"))
            (process-environment (copy-sequence process-environment)))
        (setenv "JIRA_API_TOKEN" nil)
        (workbench-async-run
         job '("curl" "-q" "--silent" "--proto" "=https" "--globoff"
               "--connect-timeout" "4" "--max-time" "12" "--max-filesize" "4194304"
               "--header" "Accept: application/json" "--write-out" "\n%{http_code}"
               "--config" "-")
         (lambda (exit output)
           (funcall callback (if (workbench-delivery--work-profile-p)
                                 (workbench-delivery--api-response exit output)
                               'configuration)))
         :input (concat (cdr connection) "url = \"" (car connection) "/rest/api/3/" resource "\"\n")
         :timeout 15 :limit 4194320 :label "Jira read" :private t)))))

(defun workbench-delivery--api-people (query offset callback)
  "Find assignable people for one project. Send QUERY at OFFSET to CALLBACK."
  (if (not (and (stringp workbench-jira-project)
                (string-match-p "\\`[A-Za-z][A-Za-z0-9_]*\\'" workbench-jira-project)
                (natnump offset) (< offset 1000) (stringp query) (<= (length query) 100)))
      (funcall callback 'configuration)
    (workbench-delivery--api-get
     'delivery-people
     (format "user/assignable/multiProjectSearch?projectKeys=%s&startAt=%d&maxResults=%d&query=%s"
             workbench-jira-project offset workbench-delivery--people-page-size
             (url-hexify-string query))
     callback)))

(defconst workbench-delivery--history-days 28
  "How many days of resolutions to read for the delivery counter.")

(defun workbench-delivery--api-history (accounts callback)
  "Read what the Jira ACCOUNTS resolved recently, in one request, for CALLBACK.
Exact account IDs only. Jira's own resolution date is the only source of a date."
  (let ((ids (seq-filter (lambda (id) (and (stringp id) (string-match-p "\\`[A-Za-z0-9:_-]+\\'" id)))
                         (delete-dups (copy-sequence accounts)))))
    (if (not (and ids (<= (length ids) 30) (stringp workbench-jira-project)
                  (string-match-p "\\`[A-Za-z][A-Za-z0-9_]*\\'" workbench-jira-project)))
        (funcall callback 'configuration)
      (workbench-delivery--api-get
       'delivery-history
       (format "search/jql?jql=%s&fields=resolutiondate,assignee,summary,issuetype&maxResults=100"
               (url-hexify-string
                (format "project = %s AND assignee in (%s) AND resolved >= startOfDay(\"-%dd\") ORDER BY resolved DESC"
                        workbench-jira-project (mapconcat #'prin1-to-string ids ",")
                        workbench-delivery--history-days)))
       callback))))

(defun workbench-delivery--api-assigned (accounts callback)
  "Read active tickets and child references for exact ACCOUNTS in one project.
Use Jira IDs from this reply, never match on the returned display name."
  (let ((ids (seq-filter (lambda (id)
                           (and (stringp id) (string-match-p "\\`[A-Za-z0-9:_-]+\\'" id)))
                         (delete-dups (copy-sequence accounts)))))
    (if (not (and ids (<= (length ids) 30) (stringp workbench-jira-project)
                  (string-match-p "\\`[A-Za-z][A-Za-z0-9_]*\\'" workbench-jira-project)))
        (funcall callback 'configuration)
      (workbench-delivery--api-get
       'delivery-assigned
       (format (concat "search/jql?jql=%s&fields=summary,status,assignee,issuetype,parent,"
                       "updated,statuscategorychangedate,subtasks&maxResults=100")
               (url-hexify-string
                (format "project = %s AND assignee in (%s) AND statusCategory = \"In Progress\" ORDER BY updated DESC"
                        workbench-jira-project (mapconcat #'prin1-to-string ids ","))))
       callback))))

(defun workbench-delivery--api-starts (keys callback)
  "Read only the status, category change and version of active KEYS.
CALLBACK receives a single bounded page, never one request per ticket."
  (if (not (and keys (<= (length keys) 100) (stringp workbench-jira-project)
                (string-match-p "\\`[A-Za-z][A-Za-z0-9_]*\\'" workbench-jira-project)
                (cl-every (lambda (key)
                            (and (workbench-jira-valid-key-p key)
                                 (string-prefix-p (concat workbench-jira-project "-") key)))
                          keys)))
      (funcall callback 'configuration)
    (workbench-delivery--api-get
     'delivery-starts
     (format "search/jql?jql=%s&fields=status,statuscategorychangedate,updated&maxResults=100"
             (url-hexify-string
              (format "project = %s AND key in (%s) AND statusCategory = \"In Progress\""
                      workbench-jira-project (string-join keys ","))))
     callback)))

(defun workbench-delivery--worker-search (reader keys)
  "Run bounded READER on KEYS inside the existing collection worker.
Use the same HTTPS client and deadline as interactive reads. No second
refresh owner or independent callback can race the snapshot merge."
  (let ((deadline (+ (float-time) 16)) result)
    (funcall reader keys (lambda (reply) (setq result (or reply 'invalid))))
    (while (and (not result) (< (float-time) deadline))
      (accept-process-output nil 0.05))
    (or result 'network)))

(defun workbench-delivery--api-comments (key offset callback)
  "Read the next visible comments for selected issue KEY at OFFSET into CALLBACK."
  (if (not (and (workbench-jira-valid-key-p key) (natnump offset)))
      (funcall callback 'configuration)
    (workbench-delivery--api-get
     'delivery-comments
     (format "issue/%s/comment?orderBy=-created&startAt=%s&maxResults=%s"
             key offset workbench-delivery--comment-page-size)
     callback)))

(provide 'workbench-delivery-api)
;;; delivery-api.el ends here
