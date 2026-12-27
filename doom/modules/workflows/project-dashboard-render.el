;;; workflows/project-dashboard-render.el -*- lexical-binding: t; -*-

;; Rendering for the project dashboard: faces, icons, section renderers.

(require 'nerd-icons nil t)
(require 'cl-lib)
(require 'button)
(defvar workbench--dashboard-actions)
(defvar workbench-panel--image)

(declare-function workbench-view-graphics-p "../tools/display")
(declare-function workbench-insert-groups "../tools/display")
(declare-function workbench--dashboard-preview "project-dashboard-data")
(declare-function workbench-panel-columns "dashboard-canvas")
(declare-function workbench-panel-heading "dashboard-canvas")
(declare-function workbench-view-window "../tools/display")

;;; ── Icons ──────────────────────────────────────────────────────────────────

;; NOTE: Unlike `workbench-icon' (shared, in display.el) which applies face via
;; propertize, this passes extra ARGS (including :face) directly to nerd-icons.
;; Cannot defalias to workbench-icon due to different face-application strategy.
(defun workbench--dashboard-icon (fn name &rest args)
  "Call nerd-icons FN with NAME and ARGS, returning empty string if unavailable."
  (or (and (not workbench-panel--image) (fboundp fn) (workbench-view-graphics-p)
           (let ((glyph (apply fn name args)))
             (and (stringp glyph) (seq-every-p #'char-displayable-p glyph) glyph)))
      ""))

;;; ── Faces ──────────────────────────────────────────────────────────────────

(defgroup workbench-dashboard nil
  "Faces for the workbench project dashboard."
  :group 'workbench)

(defface workbench-dashboard-heading
  '((t :inherit bold :height 1.2))
  "Face for dashboard section headings."
  :group 'workbench-dashboard)

(defface workbench-dashboard-project-name
  '((t :inherit bold :height 1.4))
  "Face for the project name."
  :group 'workbench-dashboard)

(defface workbench-dashboard-path
  '((t :inherit shadow))
  "Face for the project path."
  :group 'workbench-dashboard)

(defface workbench-dashboard-branch
  '((t :inherit font-lock-constant-face :weight bold))
  "Face for the git branch name."
  :group 'workbench-dashboard)

(defface workbench-dashboard-clean
  '((t :inherit success))
  "Face for clean git status."
  :group 'workbench-dashboard)

(defface workbench-dashboard-dirty
  '((t :inherit warning))
  "Face for dirty git status."
  :group 'workbench-dashboard)

(defface workbench-dashboard-commit-hash
  '((t :inherit font-lock-comment-face))
  "Face for commit hashes."
  :group 'workbench-dashboard)

(defface workbench-dashboard-commit-msg
  '((t :inherit default))
  "Face for commit messages."
  :group 'workbench-dashboard)

(defface workbench-dashboard-commit-time
  '((t :inherit shadow))
  "Face for commit relative time."
  :group 'workbench-dashboard)

(defface workbench-dashboard-bar
  '((t :inherit font-lock-function-name-face))
  "Face for language bar characters."
  :group 'workbench-dashboard)

(defface workbench-dashboard-key
  '((t :inherit font-lock-keyword-face :weight bold))
  "Face for action keybinding hints."
  :group 'workbench-dashboard)

(defface workbench-dashboard-separator
  '((t :inherit shadow))
  "Face for section separators."
  :group 'workbench-dashboard)

;;; ── Primitives ─────────────────────────────────────────────────────────────

(defvar workbench--dashboard-bar-width 20
  "Character width of language percentage bars.")

(defun workbench--dashboard-separator (&optional character)
  "Insert a rule of CHARACTER that fits the project pane."
  (unless workbench-panel--image
    (insert "  " (propertize (make-string (max 1 (min 41 (- (window-body-width) 5)))
                                           (or character ?─))
                              'face 'workbench-dashboard-separator)
            "\n")))

(defun workbench--dashboard-render-heading (icon text)
  "Insert ICON and TEXT as a section heading."
  (if workbench-panel--image
      (workbench-panel-heading text (- (workbench-panel-columns (workbench-view-window (current-buffer))) 2))
    (insert "  " (if (string-empty-p icon) "" (concat icon " "))
            (propertize text 'face 'workbench-dashboard-heading) "\n")))

;;; ── Section Renderers ──────────────────────────────────────────────────────

(defun workbench--dashboard-render-overview (data)
  "Render the overview section from DATA plist."
  (insert "\n")
  (insert "  " (workbench--dashboard-icon 'nerd-icons-octicon "nf-oct-repo" :face 'workbench-dashboard-project-name)
          " " (propertize (plist-get data :name) 'face 'workbench-dashboard-project-name) "\n")
  (insert "  " (propertize (plist-get data :path) 'face 'workbench-dashboard-path) "\n")
  (when-let* ((desc (plist-get data :description)))
    (insert "  " (propertize desc 'face 'shadow) "\n"))
  (insert "\n")
  (let ((size (plist-get data :size))
        (contribs (plist-get data :contributors)))
    (when (or size contribs)
      (insert "  ")
      (when size
        (insert (workbench--dashboard-icon 'nerd-icons-octicon "nf-oct-file") " "
                (propertize (format "%d files" (plist-get size :files)) 'face 'shadow))
        (let ((lines (plist-get size :lines)))
          (when (> lines 0)
            (insert (propertize (if (< lines 1000)
                                    (format ", %d lines" lines)
                                  (format ", %.1fk lines" (/ lines 1000.0)))
                                'face 'shadow)))))
      (when contribs
        (when size (insert "    "))
        (insert (workbench--dashboard-icon 'nerd-icons-octicon "nf-oct-people") " ")
        (let ((first t))
          (dolist (c contribs)
            (unless first (insert (propertize ", " 'face 'shadow)))
            (when (string-match "\\`\\s-*[0-9]+\t\\(.+\\)" c)
              (insert (propertize (match-string 1 c) 'face 'shadow)))
            (setq first nil))))
      (insert "\n")))
  (insert "\n"))

(defun workbench--dashboard-sync (git)
  "Describe GIT's local tracking refs without implying a recent fetch."
  (let ((ahead (plist-get git :ahead)) (behind (plist-get git :behind))
        (upstream (plist-get git :upstream)))
    (cond ((not upstream) "No upstream configured")
          ((not (plist-get git :compared)) "Tracking comparison unavailable")
          ((and (zerop ahead) (zerop behind)) (concat "Even with " upstream))
          (t (format "%d behind    %d ahead    %s" behind ahead upstream)))))

(defun workbench--dashboard-render-git (data)
  "Render the git section from DATA plist."
  (workbench--dashboard-separator)
  (workbench--dashboard-render-heading (workbench--dashboard-icon 'nerd-icons-devicon "nf-dev-git_branch") "Git")
  (cond
   ((not data) (insert "    " (propertize "not a git repository" 'face 'shadow) "\n\n"))
   ((eq (plist-get data :state) 'unknown)
    (insert "    " (propertize "Git status unavailable" 'face 'warning) "\n\n"))
   (t
    (insert "    " (workbench--dashboard-icon 'nerd-icons-octicon "nf-oct-git_branch")
            " " (propertize (plist-get data :branch) 'face 'workbench-dashboard-branch))
    (let ((mod (plist-get data :modified))
          (unt (plist-get data :untracked)))
      (if (and (zerop mod) (zerop unt))
          (insert "  " (workbench--dashboard-icon 'nerd-icons-octicon "nf-oct-check" :face 'workbench-dashboard-clean)
                  " " (propertize "clean" 'face 'workbench-dashboard-clean))
        (insert "  " (workbench--dashboard-icon 'nerd-icons-octicon "nf-oct-dot_fill" :face 'workbench-dashboard-dirty)
                " " (propertize (format "%d modified" mod) 'face 'workbench-dashboard-dirty))
        (when (> unt 0)
          (insert (propertize (format " +%d untracked" unt) 'face 'shadow)))))
    (insert "\n    " (propertize (workbench--dashboard-sync data)
                               'face (if (> (plist-get data :behind) 0) 'warning 'shadow))
            "\n")
    (when-let* ((commit (plist-get data :last-commit)))
      (insert "    " (workbench--dashboard-icon 'nerd-icons-octicon "nf-oct-git_commit") " "
              (if (string-match "\\([a-f0-9]+\\) \\(.*\\) (\\(.*\\))" commit)
                  (concat (propertize (match-string 1 commit) 'face 'workbench-dashboard-commit-hash)
                          " " (propertize (match-string 2 commit) 'face 'workbench-dashboard-commit-msg)
                          " " (propertize (concat "(" (match-string 3 commit) ")") 'face 'workbench-dashboard-commit-time))
                commit)
              "\n"))
    (insert "\n"))))

(defun workbench--dashboard-render-languages (data)
  "Render language breakdown from DATA alist."
  (when data
    (workbench--dashboard-separator)
    (let ((total (float (apply #'+ (mapcar #'cdr data))))
          (width (max 3 (min workbench--dashboard-bar-width (- (window-body-width) 23)))))
      (workbench--dashboard-render-heading
       (workbench--dashboard-icon 'nerd-icons-faicon "nf-fa-code")
       (format "Languages · %d files with extensions" total))
      (when (> total 0)
        (dolist (pair data)
          (let* ((pct (round (* 100.0 (/ (cdr pair) total))))
                 (filled (max 1 (round (* width (/ (cdr pair) total)))))
                 (empty (max 0 (- width filled))))
            (insert (format "    %-9s " (if (equal (car pair) "Other") "Other"
                                           (concat "." (car pair))))
                    (propertize (make-string filled ?█) 'face 'workbench-dashboard-bar)
                    (propertize (make-string empty ?░) 'face 'shadow)
                    (format " %3d%%\n" pct))))))
    (insert "\n")))

(defun workbench--dashboard-insert-items (items)
  "Wrap ITEMS between labels, keeping each shortcut or command intact."
  (workbench-insert-groups items (- (workbench-panel-columns (workbench-view-window (current-buffer))) 2))
  (insert "\n"))

(defun workbench--dashboard-render-commands (detected)
  "Render the cached task runner and recipes in DETECTED."
  (when detected
    (workbench--dashboard-separator)
    (workbench--dashboard-render-heading
     (workbench--dashboard-icon 'nerd-icons-codicon "nf-cod-terminal")
     (format "Commands (%s)" (car detected)))
    (pcase (cdr detected)
      (`(:error ,reason)
       (insert "    " (propertize reason 'face 'warning) ". Press [R] to retry.\n\n"))
      ('nil
       (insert "    " (propertize (if (string-suffix-p "justfile" (car detected) t)
                                    "No public recipes." "No literal Make targets.")
                                  'face 'shadow) "\n\n"))
      (commands
       (workbench--dashboard-insert-items
        (mapcar (lambda (recipe) (propertize recipe 'face 'font-lock-function-name-face))
                commands))))))

(defun workbench--dashboard-render-dependencies (data)
  "Render dependencies status from DATA list."
  (when data
    (workbench--dashboard-separator)
    (workbench--dashboard-render-heading (workbench--dashboard-icon 'nerd-icons-codicon "nf-cod-package") "Dependencies")
    (dolist (dep data)
      (let ((ready (plist-get dep :ready))
            (tool (plist-get dep :tool))
            (hint (plist-get dep :hint)))
        (insert "    "
                (if ready
                    (workbench--dashboard-icon 'nerd-icons-octicon "nf-oct-check" :face 'workbench-dashboard-clean)
                  (workbench--dashboard-icon 'nerd-icons-octicon "nf-oct-x" :face 'workbench-dashboard-dirty))
                " "
                (propertize tool 'face 'font-lock-type-face)
                "  "
                (propertize hint 'face (if ready 'shadow 'workbench-dashboard-dirty))
                "\n")))
    (insert "\n")))

(defun workbench--dashboard-render-cicd (data)
  "Render CI/CD pipeline info from DATA plist."
  (when data
    (workbench--dashboard-separator)
    (workbench--dashboard-render-heading
     (workbench--dashboard-icon 'nerd-icons-codicon "nf-cod-rocket") (format "CI/CD (%s)" (plist-get data :source)))
    (insert "    " (workbench--dashboard-icon 'nerd-icons-octicon "nf-oct-workflow")
            " " (propertize (plist-get data :pipeline) 'face 'font-lock-constant-face) "\n")
    (when-let* ((steps (plist-get data :steps)))
      (insert "    ")
      (let ((first t))
        (dolist (step steps)
          (unless first
            (insert (propertize " → " 'face 'workbench-dashboard-separator)))
          (insert (propertize step 'face 'font-lock-function-name-face))
          (setq first nil)))
      (insert "\n"))
    (when-let* ((trigger (plist-get data :trigger)))
      (insert "    " (workbench--dashboard-icon 'nerd-icons-codicon "nf-cod-zap") " "
              (propertize (string-join trigger ", ") 'face 'shadow) "\n"))
    (insert "\n")))

(defun workbench--dashboard-render-recent (data &optional contributors)
  "Render recent activity from DATA with optional CONTRIBUTORS."
  (when (or (plist-get data :commits) (plist-get data :changed))
    (workbench--dashboard-separator)
    (when-let* ((commits (plist-get data :commits)))
      (workbench--dashboard-render-heading (workbench--dashboard-icon 'nerd-icons-octicon "nf-oct-history")
                                           "Recent commits")
      (dolist (c commits)
        (insert "    " (workbench--dashboard-icon 'nerd-icons-octicon "nf-oct-git_commit") " "
                (if (string-match "\\([a-f0-9]+\\) \\(.*\\)" c)
                    (concat (propertize (match-string 1 c) 'face 'workbench-dashboard-commit-hash)
                            " " (match-string 2 c))
                  c)
                "\n"))
      (when contributors
        (insert "     " (propertize
                         (concat "Contributors   "
                                 (string-join (mapcar (lambda (c)
                                                        (replace-regexp-in-string "^[ 0-9]+\t" "" c))
                                                      contributors)
                                              ", "))
                         'face 'shadow) "\n")))
    (when-let* ((changed (plist-get data :changed)))
      (insert "\n")
      (workbench--dashboard-render-heading "" "Tracked changes")
      (dolist (f (seq-take changed 10))
        (insert "    " (workbench--dashboard-icon 'nerd-icons-octicon "nf-oct-diff") " "
                (propertize f 'face 'font-lock-string-face) "\n")))
    (insert "\n")))

(define-button-type 'workbench-dashboard-action
  'face nil 'follow-link t 'action #'call-interactively)

(defun workbench--dashboard-render-actions (_directory overview)
  "Build clickable actions from the project keymap and OVERVIEW."
  (workbench--dashboard-insert-items
   (cl-loop for (key label command condition) in workbench--dashboard-actions
            when (or (not condition) (plist-get overview condition))
            collect (make-text-button
                     (concat (propertize (format "[%s] " key) 'face 'workbench-dashboard-key)
                             label)
                     nil :type 'workbench-dashboard-action
                     'button-data command 'help-echo (symbol-name command)))))

(cl-defun workbench--dashboard-render-readme
    (directory &optional (preview (workbench--dashboard-preview directory)))
  "Render the cached README PREVIEW for DIRECTORY."
  (let ((readme (car preview)))
    (when readme
      (workbench--dashboard-separator ?═)
      (workbench--dashboard-render-heading "" "README   [r]")
      (insert "\n")
      (let ((rendered (with-temp-buffer
                        (insert (cdr preview))
                        ;; Disable file-local variables and eval to prevent
                        ;; malicious README files from executing code.
                        (let ((enable-local-variables nil)
                              (enable-local-eval nil))
                          (delay-mode-hooks
                            (cond ((string-suffix-p ".org" readme) (org-mode))
                                  ((and (string-suffix-p ".md" readme) (fboundp 'markdown-mode))
                                   (markdown-mode))))
                          (font-lock-ensure))
                        (buffer-string))))
        (let ((start (point)))
          (insert rendered)
          (when workbench-panel--image
            (add-text-properties start (point) '(line-prefix "  " wrap-prefix "  "))))
        (unless (string-suffix-p "\n" rendered)
          (insert "\n"))))))
