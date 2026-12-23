;;; workflows/delivery-ticket.el --- Read the original ticket in Emacs -*- lexical-binding: t; -*-

(require 'subr-x)
(require 'color)
(defvar workbench/profile)
(defvar workbench-cc--data)
(defvar workbench-cc--buffer-name)
(defvar workbench-delivery--page)
(defvar workbench-delivery--pending)
(defvar workbench-delivery--detail-error)
(defvar workbench-delivery--text-width)
(defvar workbench-delivery--ticket)
(defvar workbench-delivery--hero-shown nil "Non-nil while a graphic header carries the status block.")
(defvar workbench-delivery--hero-feature nil "The Feature record whose Stories this page lists.")
(defvar workbench-jira-status-wip)
(defvar workbench-delivery-feature-types)
(defvar-local workbench-delivery--sticky nil "Cons of the sticky header text and whether a graphic header exists.")
(declare-function workbench-delivery--hero-image "delivery-paint")
(declare-function workbench-delivery--feature "delivery-stories")
(declare-function workbench-delivery--signal "delivery-model")
(declare-function workbench-delivery--type-violation-p "delivery-report")
(declare-function workbench-delivery--approved-ticket-types "delivery-report")
(declare-function workbench-cc--owner-p "command-centre")
(declare-function workbench-delivery--fetch-ticket "delivery-session")
(declare-function workbench-delivery--cancel-detail "delivery-session")
(declare-function workbench-delivery--issue "delivery-model")
(declare-function workbench-delivery--age-label "delivery-model")
(declare-function workbench-delivery--time "delivery-evidence")
(declare-function workbench-delivery--pace-label "delivery-pace")
(declare-function workbench-delivery--pace-tone "delivery-pace")
(declare-function workbench-delivery--stale-p "delivery-model")
(declare-function workbench-delivery--comment-summary "delivery-model")
(declare-function workbench-delivery--section "delivery-text")
(declare-function workbench-delivery--ink "delivery-text")
(declare-function workbench-delivery--muted "delivery-text")
(declare-function workbench-delivery--field "delivery-text")
(declare-function workbench-delivery--start-text "delivery-text")

(defun workbench-delivery--date (date)
  "Show DATE in local time with its independent elapsed age."
  (if-let* ((stamp (workbench-delivery--time date)))
      (format "%s  (%s)" (format-time-string "%d %b %Y, %H:%M" (seconds-to-time stamp))
              (workbench-delivery--age-label date))
    "Unknown"))

(defun workbench-delivery--tint (amount)
  "Return the default background nudged toward the foreground by AMOUNT, or nil."
  (let ((bg (color-name-to-rgb (or (face-background 'default nil t) "#000000")))
        (fg (color-name-to-rgb (or (face-foreground 'default nil t) "#ffffff"))))
    (when (and bg fg)
      (apply #'color-rgb-to-hex
             (append (cl-mapcar (lambda (b f) (+ b (* amount (- f b)))) bg fg) '(2))))))

(defun workbench-delivery--link-host (url)
  "Return the host of URL, or the URL itself when it has none."
  (if (string-match "\\`https?://\\([^/?#]+\\)" url) (match-string 1 url) url))

(defun workbench-delivery--markdown-inline (line)
  "Return LINE of markdown with its inline marks shown as faces, not markers."
  (let ((pos 0) (out nil)
        (re (concat "`\\([^`]+\\)`"                       ; 1 code
                    "\\|\\*\\*\\(.+?\\)\\*\\*"             ; 2 strong
                    "\\|~~\\(.+?\\)~~"                       ; 3 strike
                    "\\|\\[\\([^]]+\\)\\](\\([^)\n ]+\\))"   ; 4 text 5 url
                    "\\|\\*\\([^* \n]\\(?:[^*\n]*[^* \n]\\)?\\)\\*")))  ; 6 em
    (while (string-match re line pos)
      ;; Read the match first: the link branch runs another regex of its own.
      (let ((end (match-end 0)))
      (push (substring line pos (match-beginning 0)) out)
      (cond
       ((match-string 1 line) (push (propertize (match-string 1 line) 'face 'font-lock-string-face) out))
       ((match-string 2 line)
        (let ((text (match-string 2 line)))
          ;; A bold label such as "Value:" reads as a small heading.
          (push (propertize text 'face (if (string-suffix-p ":" (string-trim text))
                                           '(:inherit font-lock-keyword-face :weight bold)
                                         'bold))
                out)))
       ((match-string 3 line) (push (propertize (match-string 3 line) 'face '(:strike-through t)) out))
       ((match-string 4 line)
        (let ((text (match-string 4 line)) (url (match-string 5 line)))
          (push (propertize text 'face 'link 'help-echo url) out)
          ;; Show where it goes, not the whole address.
          (push (propertize (format " ↗ %s" (workbench-delivery--link-host url)) 'face 'shadow) out)))
       ((match-string 6 line) (push (propertize (match-string 6 line) 'face 'italic) out)))
      (setq pos end)))
    (push (substring line pos) out)
    (apply #'concat (nreverse out))))

(defun workbench-delivery--join-soft-breaks (markdown)
  "Rejoin lines that an author broke by hand in the middle of a sentence.
A line ends in a hard break when it carries two trailing blanks. Keep that break
after a full stop, colon or similar, or before a list, heading, quote or code
fence. Otherwise the break was only line wrapping, so join the lines."
  (let (out)
    (dolist (line (split-string markdown "\n"))
      (let ((prev (car out)))
        (if (and prev
                 (string-match-p "  \\'" prev)
                 (not (string-match-p "[.:;!?)]\\s-*\\'" prev))
                 (not (string-match-p "\\`\\s-*\\'" prev))
                 (string-match-p "\\S-" line)
                 (not (string-match-p "\\`\\s-*\\(?:[-*] \\|[0-9]+\\. \\|#\\|> \\|```\\||\\)" line)))
            (setcar out (concat (string-trim-right prev) " " (string-trim-left line)))
          (push line out))))
    (string-join (nreverse out) "\n")))

(defun workbench-delivery--markdown-text (markdown)
  "Return MARKDOWN as text with headings, emphasis, code, quotes and links styled.
Headings differ in size and colour and the larger ones carry a rule, so the
sections of a long description are easy to find."
  (let ((fenced nil) (in-list nil) (first t) (tint (workbench-delivery--tint 0.07)))
    (mapconcat
     (lambda (raw)
       (let ((line (string-trim-right raw))
             (was-first (prog1 first (setq first nil))))
         (cond
          ((string-match "\\`\\s-*```\\(.*\\)" line)
           (let ((lang (string-trim (match-string 1 line))))
             (setq fenced (not fenced) in-list nil)
             (if fenced
                 (propertize (if (string-empty-p lang) " code " (format " %s " lang))
                             'face `(:inherit shadow :slant italic ,@(and tint (list :background tint))))
               "")))
          (fenced (propertize (concat "  " line "  ")
                              'face `(:inherit font-lock-string-face ,@(and tint (list :background tint)
                                                                             (list :extend t)))))
          ((string-match "\\`\\(#+\\) +\\(.*\\)" line)
           (let* ((level (length (match-string 1 line))) (text (match-string 2 line))
                  (height (pcase level (1 1.4) (2 1.25) (3 1.1) (_ 1.0)))
                  (head (propertize text 'face `(:inherit font-lock-keyword-face :weight bold
                                                 :height ,height))))
             (setq in-list nil)
             (concat (if was-first "" "\n") head
                     (when (<= level 2)
                       (concat "\n" (propertize (make-string (min 48 (max 12 (* 2 (string-width text)))) ?─)
                                                'face 'shadow))))))
          ((string-match "\\`> ?\\(.*\\)" line)
           (setq in-list nil)
           (concat (propertize "▎ " 'face 'shadow)
                   (propertize (workbench-delivery--markdown-inline (match-string 1 line))
                               'face 'font-lock-comment-face)))
          ((string-match-p "\\`\\(?:---+\\|\\*\\*\\*+\\)\\s-*\\'" line)
           (propertize (make-string 24 ?─) 'face 'shadow))
          ((string-match "\\`\\(\\s-*\\)\\(\\(?:[-*]\\|[0-9]+\\.\\)\\) \\(.*\\)" line)
           (let* ((indent (match-string 1 line)) (marker (match-string 2 line)) (text (match-string 3 line))
                  (depth (/ (length indent) 2)))
             (setq in-list t)
             (concat indent
                     (propertize (if (string-match-p "\\`[0-9]" marker) (concat marker " ")
                                   (concat (nth (mod depth 3) '("•" "◦" "▪")) " "))
                                 'face 'shadow)
                     (workbench-delivery--markdown-inline text))))
          ;; A wrapped line inside a list item keeps its indent. Elsewhere leading
          ;; blanks from a hard break would only push the text sideways.
          ((and in-list (string-match-p "\\`\\s-+\\S-" line)) (workbench-delivery--markdown-inline line))
          (t (when (string-empty-p line) (setq in-list nil))
             (workbench-delivery--markdown-inline (string-trim-left line))))))
     (split-string (workbench-delivery--join-soft-breaks markdown) "\n")
     "\n")))

(defun workbench-delivery--reading-width ()
  "Return a comfortable line length: the window, capped at 100 columns."
  (max 40 (min 100 (- workbench-delivery--text-width 6))))

(defun workbench-delivery--wrap-text (text width)
  "Wrap TEXT at WIDTH columns, keeping faces and hanging indents under bullets.
Code lines and lines that already fit are left alone."
  (mapconcat
   (lambda (line)
     (let* ((plain (substring-no-properties line))
            (prefix (if (string-match "\\`\\(?:[ ]*\\(?:[•◦▪] \\|[0-9]+\\. \\|▎ \\)\\|[ ]*\\)" plain)
                        (match-string 0 plain) ""))
            (hang (make-string (string-width prefix) ?\s))
            (code (eq 'font-lock-string-face (get-text-property (min (max 0 (1- (length line))) 2) 'face line))))
       (if (or (<= (string-width plain) width) code (string-empty-p (string-trim plain)))
           line
         (let ((pos (length prefix)) (rows nil) (start 0) (col (string-width prefix)) (last-space nil))
           (while (< pos (length line))
             (when (eq (aref line pos) ?\s) (setq last-space pos))
             (cl-incf col (char-width (aref line pos)))
             (when (and (> col width) last-space (> last-space start))
               (push (substring line start last-space) rows)
               (setq start (1+ last-space) pos last-space last-space nil
                     col (string-width hang)))
             (cl-incf pos))
           (push (substring line start) rows)
           (mapconcat #'identity
                      (cl-loop for row in (nreverse rows) for i from 0
                               collect (if (= i 0) row (concat hang row)))
                      "\n")))))
   (split-string text "\n") "\n"))

(defun workbench-delivery--status-badge (status)
  "Return STATUS as a coloured badge, or a plain unknown label."
  (let ((face (cond ((null status) 'shadow)
                    ((string-match-p "\\`\\(?:Done\\|Closed\\|Resolved\\)\\'" status) 'success)
                    ((string-match-p "Block" status) 'error)
                    ((equal status workbench-jira-status-wip) 'font-lock-keyword-face)
                    ((string-match-p "Review\\|Progress" status) 'font-lock-keyword-face)
                    (t 'shadow))))
    (propertize (format " %s " (or status "Status unknown"))
                'face `(:inherit ,face :weight bold :inverse-video t))))

(defun workbench-delivery--header-line (key issue)
  "Keep KEY, its status and owner in view while scrolling through ISSUE."
  (concat " " (propertize key 'face '(:inherit font-lock-keyword-face :weight bold))
          (when-let* ((type (plist-get issue :type)))
            (propertize (concat "  ·  " type) 'face 'shadow))
          "  " (workbench-delivery--status-badge (plist-get issue :status))
          (when-let* ((who (plist-get issue :assignee)))
            (propertize (concat "  " who) 'face 'shadow))
          (when-let* ((summary (plist-get issue :summary)))
            (propertize (concat "  —  " (truncate-string-to-width summary 70 nil nil "…")) 'face 'default))))

(defun workbench-delivery--metadata (issue failed)
  "Insert the Jira fields common to evidence and the original ISSUE.
FAILED distinguishes an unsuccessful read from an explicitly empty field."
  (let ((status (plist-get issue :status))
        (history (plist-get issue :status-since)))
    (when (or failed workbench-delivery--pending (plist-get issue :unavailable))
      (insert (workbench-delivery--ink
               (cond (failed "Detail unavailable. Showing the last verified fields. R retries.\n")
                     (workbench-delivery--pending (if (plist-get issue :full) "Updating ticket…\n"
                                                       "Reading the original issue…\n"))
                     (t "Issue fields unavailable. R retries.\n"))
               (if workbench-delivery--pending 'shadow 'warning))))
    (when (workbench-delivery--type-violation-p issue)
      (workbench-delivery--field
       "Type violation"
       (format "%s   ·   Approved for delivery   %s" (plist-get issue :type)
               (string-join (workbench-delivery--approved-ticket-types) ", "))
       'error))
    (unless workbench-delivery--hero-shown
    (insert (workbench-delivery--status-badge status)
            (workbench-delivery--muted "   Priority  ") (or (plist-get issue :priority) "Unknown")
            (workbench-delivery--muted (if (< workbench-delivery--text-width 94)
                                            "\nJira assignee   " "   ·   Jira assignee  "))
            (or (plist-get issue :assignee)
                (if (plist-get issue :assignee-known) "Unassigned" "Unknown"))
            ;; A due date matters only when there is one.
            (if-let* ((due (plist-get issue :due)))
                (concat (workbench-delivery--muted "   ·   Due  ") due)
              "")
            "\n")
    (workbench-delivery--field "Created" (workbench-delivery--date (plist-get issue :created)))
    (workbench-delivery--field "Last update" (workbench-delivery--date (plist-get issue :updated))
                               (and (workbench-delivery--stale-p issue) 'warning)))
    (if-let* ((pace (plist-get issue :pace)))
        (let ((start (plist-get pace :since))
              (task (eq (plist-get pace :kind) 'task)))
          (workbench-delivery--field
           (if task "Working time" "Working days")
           (concat (workbench-delivery--pace-label pace)
                   (pcase (plist-get pace :kind)
                     ('task (when start (concat "   ·   Created " (workbench-delivery--date start))))
                     (_ (when start (concat "   ·   In progress since " (workbench-delivery--date start))))))
           (pcase (workbench-delivery--pace-tone pace)
             (:bad 'error) (:warn 'warning) (_ nil)))
          (unless (eq (plist-get pace :kind) 'feature)
            (workbench-delivery--field
             "Policy" (if task "1h target   ·   Violation after 1 working day open"
                        "1 working day target   ·   Violation after 2 working days in progress"))))
      (when history
        (workbench-delivery--field "In this status" (workbench-delivery--date history))))
    (when-let* (((not workbench-delivery--hero-shown)) (resolved (plist-get issue :resolved)))
      (workbench-delivery--field "Resolved" (workbench-delivery--date resolved)))
    (workbench-delivery--field "Latest comment" (if failed "Comments unavailable"
                                                  (workbench-delivery--comment-summary issue)))))

(defun workbench-delivery--children-feature (issue)
  "Group the direct children of Feature ISSUE by state, for any child type.
Jira reports each child's status with the Feature, so work filed as Sub-tasks
still shows its progress. Return nil when ISSUE has no children."
  (let ((total 0) done doing todo discarded unknown)
    (dolist (child (seq-filter (lambda (l) (equal (plist-get l :relation) "Child"))
                               (plist-get issue :related)))
      (let ((status (plist-get child :status)))
        (cl-incf total)
        (cond ((null status) (push child unknown))
              ((string-match-p "\\`\\(?:Done\\|Closed\\|Resolved\\)\\'" status) (push child done))
              ((string-match-p "Discard\\|Won.t\\|Cancel" status) (push child discarded))
              ((or (equal status workbench-jira-status-wip) (string-match-p "Progress\\|Review" status))
               (push child doing))
              (t (push child todo)))))
    (when (> total 0)
      (list :children t :complete t :total total
            :done (nreverse done) :doing (nreverse doing) :todo (nreverse todo)
            :discarded (nreverse discarded) :unknown (nreverse unknown)))))

(defun workbench-delivery--feature-stories-text (feature)
  "List the Stories of FEATURE by state, each one a link that opens that ticket."
  (workbench-delivery--section
   (format "%s   ·   %d" (if (plist-get feature :children) "Children" "Stories")
           (or (plist-get feature :total) 0))
   'stories)
  (dolist (group '((:doing "In progress" font-lock-keyword-face) (:todo "To do" shadow)
                   (:backlog "Backlog" shadow) (:unknown "Status unknown" warning)
                   (:done "Done" success) (:discarded "Discarded" shadow)))
    (when-let* ((stories (plist-get feature (car group))))
      (insert "\n" (propertize (format "%s  ·  %d" (upcase (nth 1 group)) (length stories))
                               'face 'shadow) "\n")
      (dolist (story stories)
        (let ((start (point)) (key (plist-get story :key)))
          (insert "  " (propertize "●" 'face (nth 2 group)) "  "
                  (propertize key 'face 'font-lock-constant-face) "   "
                  (or (plist-get story :summary) "")
                  (if-let* ((who (plist-get story :assignee)))
                      (propertize (concat "    —  " who) 'face 'shadow) "")
                  "\n")
          (add-text-properties start (1- (point))
                               (list 'delivery-link key 'mouse-face 'highlight 'pointer 'hand
                                     'help-echo "Read this ticket in Emacs")))))))

(defun workbench-delivery--related-text (related)
  "Show Jira relationships in RELATED, keeping the original keys."
  (when related
    (workbench-delivery--section "Related work")
    (dolist (link related)
      (let ((start (point)) (key (plist-get link :key)))
        (workbench-delivery--field (plist-get link :relation)
                                   (string-trim (concat key "    " (plist-get link :summary))))
        (when (eq workbench-delivery--page 'source)
          (add-text-properties start (1- (point))
                               (list 'delivery-link key 'mouse-face 'highlight 'pointer 'hand
                                     'help-echo "Read this ticket in Emacs")))))
    (when (eq workbench-delivery--page 'source)
      (insert (workbench-delivery--muted "TAB next link    RET read in Emacs\n")))))

(defun workbench-delivery--comments-text (issue failed &optional full)
  "Show recent excerpts or the FULL chronological thread for ISSUE.
Keep the last recorded text visibly labelled if the read FAILED."
  (let* ((state (plist-get issue :comment-state))
         (comments (plist-get issue :comments))
         (count (length comments))
         (total (plist-get issue :comment-total)))
    (workbench-delivery--section
     (cond ((not full) "Recent comments")
           ((and (eq state 'verified) (not failed)) (format "Comments   ·   %d" count))
           (t "Comments"))
     'comments)
    (cond
     ((and workbench-delivery--pending (not (memq state '(empty verified))))
      (insert (workbench-delivery--muted "Reading comments…\n")))
     ((or failed (memq state '(nil unavailable)))
      (insert (workbench-delivery--ink
               (if comments "Comments unavailable    ·    Last recorded text\n"
                 "Comments unavailable\n") 'warning)))
     ((eq state 'empty) (insert (workbench-delivery--muted "No comments\n")))
     ((eq state 'partial)
      (insert (workbench-delivery--ink
               (format "Partial comments    ·    %s of %s%s\n" count (or total "unknown")
                       (if (plist-get issue :comment-error) "    ·    More unavailable" "")) 'warning))))
    (when (and full (plist-get issue :comment-offset))
      (if (derived-mode-p 'help-mode)
          (progn
            (insert-text-button
             "Load older comments" 'follow-link t
             'action (lambda (_) (workbench-delivery-read-board-ticket (plist-get issue :key) issue)))
            (insert "\n"))
        (insert (workbench-delivery--ink "M" 'font-lock-keyword-face)
                (workbench-delivery--muted "  Load older comments\n"))))
    (dolist (comment (if full comments (last comments 3)))
      (let ((body (plist-get comment :body)))
        (when full (insert "\n"))
        (insert (workbench-delivery--ink (or (plist-get comment :author) "Unknown author") 'bold)
                (workbench-delivery--muted
                 (concat "     " (workbench-delivery--date (plist-get comment :created)) "\n"))
                (if full (workbench-delivery--wrap-text body (workbench-delivery--reading-width))
                  (truncate-string-to-width body 520 nil nil "…"))
                "\n")))))

(defun workbench-delivery--ticket-body (issue failed)
  "Render ISSUE with its actual description and thread. Label FAILED reads."
  (insert "\n")
  (workbench-delivery--metadata issue failed)
  (when (and (plist-get issue :full)
             (not (workbench-delivery--signal (plist-get issue :evidence) :value)))
    (workbench-delivery--field
     "Business value" (if (or failed (not (plist-get issue :description-known)))
                          "Value unavailable" "Value not recorded") 'shadow))
  (workbench-delivery--field "Reporter" (plist-get issue :reporter))
  (when-let* ((labels (plist-get issue :labels)))
    (workbench-delivery--field "Labels" (string-join labels "   ·   ")))
  (workbench-delivery--section "Description" 'description)
  (insert (or (and (plist-get issue :description-md)
                   (workbench-delivery--wrap-text
                    (workbench-delivery--markdown-text (plist-get issue :description-md))
                    (workbench-delivery--reading-width)))
              (and (plist-get issue :description)
                   (workbench-delivery--wrap-text (plist-get issue :description)
                                                  (workbench-delivery--reading-width)))
              (cond ((and workbench-delivery--pending (not (plist-get issue :full)))
                     (workbench-delivery--muted "Reading description…"))
                    ((and (plist-get issue :description-known) (not failed)) "No description recorded")
                    (t "Description unavailable")))
          "\n")
  (let ((e (plist-get issue :evidence)))
    (when (plist-get e :sources)
      (workbench-delivery--section "Mapped Jira fields")
      (dolist (pair (plist-get e :sources))
        (workbench-delivery--field (cdr pair) (plist-get e (car pair))))))
  (when (and workbench-delivery--hero-feature
             (> (or (plist-get workbench-delivery--hero-feature :total) 0) 0))
    (workbench-delivery--feature-stories-text workbench-delivery--hero-feature))
  (workbench-delivery--comments-text issue failed t)
  ;; A Feature's children are listed above with their state, so do not repeat them.
  (workbench-delivery--related-text
   (if (and workbench-delivery--hero-feature (> (or (plist-get workbench-delivery--hero-feature :total) 0) 0))
       (seq-remove (lambda (l) (equal (plist-get l :relation) "Child")) (plist-get issue :related))
     (plist-get issue :related)))
  (insert "\n"))

(defun workbench-delivery--source-text ()
  "Inspect original ticket fields and all returned comments in this buffer."
  (let* ((key workbench-delivery--ticket)
         (issue (workbench-delivery--issue workbench-cc--data key)))
    (let* ((window (get-buffer-window (current-buffer) t))
           (feature (and (member (plist-get issue :type) workbench-delivery-feature-types)
                         (let ((f (workbench-delivery--feature key workbench-cc--data)))
                           (if (and (plist-get f :complete) (> (or (plist-get f :total) 0) 0))
                               f
                             (workbench-delivery--children-feature issue)))))
           (hero (and (plist-get issue :key)
                      (condition-case nil (workbench-delivery--hero-image issue feature window)
                        (error nil)))))
      (workbench-delivery--start-text
       (concat key (when-let* ((type (plist-get issue :type))) (concat "   ·   " type)))
       (if hero "" (or (plist-get issue :summary) key))
       '("d" "description" "c" "comments" "v" "value" "R" "reload" "J" "open Jira"))
      (when hero
        ;; Retain searchable, copyable text behind the graphical heading.
        (insert "\n" (propertize (or (plist-get issue :summary) key)
                                   'display (car hero) 'pointer 'arrow) "\n"))
      ;; Keep the ticket in view once the graphic header has scrolled away.
      (setq workbench-delivery--sticky (cons (workbench-delivery--header-line key issue) (and hero t)))
      (setq-local header-line-format
                  '(:eval (and workbench-delivery--sticky
                               (or (not (cdr workbench-delivery--sticky)) (> (window-start) 400))
                               (car workbench-delivery--sticky))))
      (let ((workbench-delivery--hero-shown (and hero t))
            (workbench-delivery--hero-feature feature))
        (workbench-delivery--ticket-body issue (equal workbench-delivery--detail-error key))))))

(defun workbench-delivery-read-board-ticket (key &optional more)
  "Read KEY from the standalone Canvas board, optionally extending MORE.
This older view does not own a delivery plan or its evidence cache."
  (unless (equal workbench/profile "work") (user-error "Jira details require the work profile"))
  (let ((owner (get-buffer workbench-cc--buffer-name)) (help-window-select t)
        (request (list key)) buffer)
    (with-help-window "*Jira ticket*"
      (with-current-buffer standard-output
        (setq buffer (current-buffer))
        (setq-local word-wrap t truncate-lines nil truncate-partial-width-windows nil
                    line-prefix "  " wrap-prefix "  " workbench-delivery--pending request)
        (add-hook 'kill-buffer-hook #'workbench-delivery--cancel-detail nil t)
        (add-hook 'quit-window-hook #'workbench-delivery--cancel-detail nil t)
        (insert "\n" key "    Reading ticket…\n")))
    (workbench-delivery--fetch-ticket
     key
     (lambda (issue waiting)
       (when (and (buffer-live-p buffer) (workbench-cc--owner-p owner))
         (with-current-buffer buffer
           (when (eq request workbench-delivery--pending)
             (let ((inhibit-read-only t)
                   (ok (equal key (plist-get issue :key)))
                   (saved (point)))
               (unless waiting (setq workbench-delivery--pending nil))
               (erase-buffer)
               (insert "\n" (workbench-delivery--ink key 'font-lock-keyword-face)
                       (workbench-delivery--muted "    ·    q back to board\n\n")
                       (workbench-delivery--ink (or (plist-get issue :summary) "Ticket unavailable")
                                                'workbench-delivery-title) "\n")
               (when ok (workbench-delivery--ticket-body issue nil))
               (goto-char (min saved (point-max)))
               (set-buffer-modified-p nil)
               ok)))))
     more)))

(provide 'workbench-delivery-ticket)
;;; delivery-ticket.el ends here
