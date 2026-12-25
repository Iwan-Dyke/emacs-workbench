;;; delivery-people-view.el --- People, directory and local allocation -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(defvar workbench-delivery--plan)
(defvar workbench-delivery--model)
(defvar workbench-delivery--allocation)
(defvar workbench-delivery--directory)
(defvar workbench-delivery--people-request)
(defvar workbench-delivery--people-page-size)
(defvar workbench-delivery--positions)
(declare-function workbench-delivery--field "delivery-text-core")
(declare-function workbench-delivery--ink "delivery-text-core")
(declare-function workbench-delivery--keys-label "delivery-text-core")
(declare-function workbench-delivery--line "delivery-text-core")
(declare-function workbench-delivery--muted "delivery-text-core")
(declare-function workbench-delivery--section "delivery-text-core")
(declare-function workbench-delivery--start-text "delivery-text-core")

(declare-function workbench-delivery--person "delivery-plan")
(declare-function workbench-delivery--by-id "delivery-plan")
(declare-function workbench-delivery--display-name "delivery-plan")
(declare-function workbench-delivery--name-only "delivery-plan")
(declare-function workbench-delivery--outcome "delivery-model")
(declare-function workbench-delivery--people-label "delivery-model")
(declare-function workbench-delivery--row-wip "delivery-model")

(defvar workbench-delivery--text-width)

(defun workbench-delivery--home-name (id)
  "Resolve a stable workflow ID for local display."
  (plist-get (workbench-delivery--by-id (plist-get workbench-delivery--model :rows) id) :flow))

(defun workbench-delivery--people-text ()
  "Group people by home, including those without a current allocation."
  (let ((model workbench-delivery--model) (people (plist-get workbench-delivery--plan :people)))
    (workbench-delivery--start-text "PEOPLE" "Team allocation"
                                    '("m" "move" "s" "support" "L" "lead" "a" "add name" "A" "browse Jira" "D" "forget"))
    (insert "\n" (workbench-delivery--muted
                   (format (if (< workbench-delivery--text-width 72)
                               "%s people  ·  %s available  ·  Local plan\n"
                             "%s people     ·     %s available     ·     Local planning only\n")
                           (length people) (length (plist-get model :free)))))
    (unless people
      (insert "\nPress " (workbench-delivery--ink "A" 'bold) " to choose from Jira or "
              (workbench-delivery--ink "a" 'bold) " to type a name. No account ID needed.\n"))
    (dolist (row (append (plist-get model :rows) '(nil)))
      (let ((flow (plist-get row :flow)))
        (workbench-delivery--section
         (if flow (format (if (< workbench-delivery--text-width 72)
                              "%s  ·  %d home  %d supporting"
                            "%s    ·    %d home    %d supporting")
                          (plist-get flow :name) (length (plist-get row :members))
                          (length (plist-get row :support)))
           "No home workflow"))
        (let ((members (if flow (plist-get row :members)
                         (seq-remove (lambda (p) (plist-get p :home)) people))))
          (unless members (insert (workbench-delivery--muted "    Nobody allocated here\n")))
          (dolist (p members)
            (let ((id (plist-get p :id))
                  (support (workbench-delivery--home-name (plist-get p :support))))
              (workbench-delivery--line
               id "    " (workbench-delivery--ink (format "%-18s  " (workbench-delivery--display-name workbench-delivery--plan p))
                                                   'bold)
               (workbench-delivery--muted (cond ((equal id (plist-get flow :lead)) "Work lead")
                                                (flow "Collaborator") (support "Supporting")
                                                (t "Available")))
               (if support (workbench-delivery--ink
                            (concat (if (< workbench-delivery--text-width 72) "\n       → " "       →   ")
                                    "Supporting " (plist-get support :name))
                            'success) "")))))
        (when-let* ((helpers (plist-get row :support)))
          (insert (workbench-delivery--muted "    Joining temporarily    ")
                  (mapconcat (lambda (p) (workbench-delivery--display-name workbench-delivery--plan p))
                             helpers ", ") "\n"))))))

(defun workbench-delivery--directory-text ()
  "Show one page of suggestions with clear provenance and stable IDs."
  (let* ((page workbench-delivery--directory)
         (people (plist-get page :people))
         (roster (plist-get workbench-delivery--plan :people))
         (query (plist-get page :query))
         (offset (or (plist-get page :offset) 0))
         (failure (plist-get page :error))
         (time (plist-get page :verified))
         (compact (< workbench-delivery--text-width 74)))
    (workbench-delivery--start-text
     "PEOPLE   /   JIRA" "Choose a person"
     '("/" "search" "j k" "select" "m / RET" "move" "s" "support" "a" "add name"))
    (insert "\n" (workbench-delivery--muted "Project suggestions only. Moves stay local.\n"))
    (when (workbench-delivery--name-only workbench-delivery--plan)
      (workbench-delivery--keys-label '("C" "link to an existing local name")))
    (unless (string-empty-p (or query ""))
      (workbench-delivery--field "Name search" query))
    (cond
     (workbench-delivery--people-request
      (insert (workbench-delivery--muted "Reading the project directory…\n")))
     (failure
      (insert (workbench-delivery--ink
               (pcase failure
                 ('configuration "Jira Cloud directory unavailable. Check the jira-cli configuration.")
                 ('credentials "Directory sign-in unavailable. Check Jira Cloud authentication.")
                 ('permission "Jira denied the project directory request.")
                 ('query "Jira needs a name. Press / to search.")
                 ('rate "Jira has limited requests. Retry later.")
                 (_ "Jira directory unavailable."))
               'warning)
              (workbench-delivery--muted "    R retry\n"))))
    (when (or time failure)
      (workbench-delivery--section
       (if time (format "%s   ·   %d   ·   %s"
                        (if failure "Last project results" "Assignable in Jira") (length people)
                        (format-time-string "%H:%M" (seconds-to-time time)))
         "From tickets opened here"))
      (unless people
        (insert (workbench-delivery--muted
                 (if time "No matches in this range. Try another range or / to search.\n"
                   "No matching assignees. Press a to add someone by name.\n"))))
      (dolist (person people)
        (let* ((id (plist-get person :id))
               (known (workbench-delivery--by-id roster id))
               (flow (workbench-delivery--home-name (plist-get known :home)))
               (label (workbench-delivery--display-name (list :people people) person)))
          (workbench-delivery--line
           id (workbench-delivery--ink (format (if compact "%-18s" "%-28s") label) 'bold)
           (if (and compact (> (string-width label) 24)) "\n   " "   ")
           (workbench-delivery--muted (cond (flow (plist-get flow :name))
                                            (known "In plan   ·   No home")
                                            (t "Add to plan"))))))
      (when time
        (insert "\n" (workbench-delivery--muted
                      (format "Jira range %d–%d before filtering\n"
                              (1+ offset) (+ offset workbench-delivery--people-page-size))))
        (workbench-delivery--keys-label '("[" "previous range" "]" "next range" "R" "refresh"))))))

(defun workbench-delivery--allocate-text ()
  "Show a keyboard allocation preview with the exact effect before Return."
  (let* ((action (plist-get workbench-delivery--allocation :action))
         (candidate (plist-get workbench-delivery--allocation :new))
         (person (or candidate (workbench-delivery--person workbench-delivery--plan
                                                           (plist-get workbench-delivery--allocation :id))))
         (support (eq action 'support))
         (home (workbench-delivery--home-name (plist-get person :home)))
         (compact (< workbench-delivery--text-width 84))
         (indent (if compact "\n   " "\n       "))
         (name (if candidate
                   (workbench-delivery--display-name
                    (list :people (plist-get workbench-delivery--directory :people)) person)
                 (workbench-delivery--display-name workbench-delivery--plan person))))
    (workbench-delivery--start-text
     (cond (support "PEOPLE    /    TEMPORARY SUPPORT")
           (candidate "PEOPLE    /    ADD TO WORKFLOW") (t "PEOPLE    /    CHANGE HOME"))
     (format (if support "Where can %s help?" "Where will %s work?") name)
     '("j k" "choose workflow" "RET" "confirm" "q" "cancel"))
    (insert "\n" (workbench-delivery--ink
                   (cond ((and support home) (format "%s stays in %s." name (plist-get home :name)))
                         (support "No home workflow will be assigned.")
                         (candidate "New to your local plan.")
                         (home (format "Current home    %s" (plist-get home :name)))
                         (t "No current home.")) 'bold)
            (workbench-delivery--muted
             (if compact "\nJira and WIP stay unchanged.\n"
               "     Jira assignees, statuses and WIP stay unchanged.\n")))
    (when (and home (not support) (equal (plist-get home :lead) (plist-get person :id)))
      (insert (workbench-delivery--ink "Moving out of this workflow also clears its lead.\n" 'warning)))
    (workbench-delivery--section (if support "Support a workflow" "Choose a home"))
    (dolist (row (plist-get workbench-delivery--model :rows))
      (let* ((flow (plist-get row :flow)) (id (plist-get row :id)))
        (unless (and support (equal id (plist-get person :home)))
          (insert "\n")
          (workbench-delivery--line
           id (if compact "" "    ")
           (workbench-delivery--ink (format "%-20s  " (plist-get flow :name)) 'bold)
           (workbench-delivery--ink (format "WIP %s" (workbench-delivery--row-wip row))
                                    'font-lock-constant-face)
           (if compact indent "      ") (workbench-delivery--outcome row)
           indent (workbench-delivery--muted (workbench-delivery--people-label row)))
          (unless compact (insert "\n")))))
    (when (plist-get person (if support :support :home))
      (when compact (insert "\n"))
      (workbench-delivery--line
       'clear (if compact "" "    ")
       (workbench-delivery--muted (if support "End temporary support" "Remove home allocation"))))
    (unless workbench-delivery--positions
      (insert (workbench-delivery--muted "No other workflow is available to support.\n")))
    (insert "\n" (workbench-delivery--muted "Local plan only. Press q to leave without saving.\n"))))

(provide 'workbench-delivery-people-view)
;;; delivery-people-view.el ends here
