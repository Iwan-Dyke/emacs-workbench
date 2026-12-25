;;; links-location.el --- Local sources for Resume and Feature links -*- lexical-binding: t; -*-

;; Explicitly configured checkouts only. Reuse the existing project boundary,
;; cached Git snapshot and workspace opener without acquiring an AI grant.
(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(defvar workbench/profile)
(defvar workbench-repos--statuses)
(defvar workbench-repos--scan-time)
(defvar workbench-repos--stale-reason)
(defvar workbench--suppress-initial-dashboard)
(declare-function workbench-repos--checkout-p "repos-data")
(declare-function workbench-context--excluded-p "project-context")
(declare-function workbench-context--inside-p "project-context")
(declare-function workbench/open-project-workspace "coding")
(declare-function workbench--select-main-window "coding")
(declare-function workbench--workspace-directory "../system/core")

(defun workbench-links--persona (profile)
  (unless (and (equal workbench/profile profile)
               (equal (default-value 'workbench/profile) profile))
    (user-error "This view belongs to the %s profile" profile)))

(defun workbench-links--positive (n) (and (integerp n) (> n 0)))

(defun workbench-links--plain-p (text &optional size)
  (and (stringp text) (not (string-blank-p text)) (<= (length text) (or size 512))
       (not (string-match-p "[[:cntrl:]\u202a-\u202e\u2066-\u2069]" text))))

(defun workbench-links--root (path)
  "Verify one explicitly named local checkout. Never descend from a scan root."
  (condition-case nil
      (let ((process-environment (default-value 'process-environment)))
        (when (and (workbench-links--plain-p path 2048)
                   (file-name-absolute-p path) (not (file-remote-p path)))
          (let* ((name (directory-file-name (expand-file-name path)))
                 (base (file-name-nondirectory name)))
            (and (not (member name (list "/" (directory-file-name (expand-file-name "~/")))))
                 (not (workbench-context--excluded-p base))
                 (equal name (file-truename name)) (file-directory-p name)
                 (workbench-repos--checkout-p name)
                 (not (file-symlink-p (expand-file-name ".git" name)))
                 name))))
    (file-error nil)))

(defun workbench-links--relative-p (name)
  "Validate the stored relative NAME even for a missing checkout."
  (and (workbench-links--plain-p name 2048)
       (not (file-name-absolute-p name)) (not (file-remote-p name))
       (not (string-match-p (rx (or (seq (or string-start "/") (or "." "~"))
                                    "//" (seq "/" string-end))) name))))

(defun workbench-links--file (root relative)
  "Return an eligible file under verified ROOT. Recheck on every visit.
Following a link or descending into another checkout is never implicit."
  (condition-case nil
      (when (and root (workbench-links--relative-p relative)
                 (not (workbench-context--excluded-p relative)))
        (let* ((dir (file-name-as-directory root)) (path (expand-file-name relative dir)))
          (and (equal path (concat dir relative))
               (equal path (file-truename path))
               (workbench-context--inside-p path dir)
               (file-regular-p path) (file-readable-p path) path)))
    (file-error nil)))

(defun workbench-links--label (dir roots)
  "Use the full local path when distinct checkouts have the same name."
  (let ((base (file-name-nondirectory dir)))
    (if (seq-some (lambda (path) (and (not (equal dir path))
                                      (equal base (file-name-nondirectory path)))) roots)
        (abbreviate-file-name dir)
      base)))

(defun workbench-links--status (root)
  "Read the existing Repos snapshot by full checkout path. No Git or Jira."
  (and root
       (seq-find (lambda (row)
                   (equal root (directory-file-name (plist-get row :path))))
                 workbench-repos--statuses)))

(defun workbench-links--git-label (status)
  "Keep branch comparison, index state and unsaved edits separate."
  (if (not (memq (plist-get status :state) '(dirty clean))) "Git unavailable"
    (let ((modified (or (plist-get status :modified) 0))
          (untracked (or (plist-get status :untracked) 0))
          (ahead (or (plist-get status :ahead) 0))
          (behind (or (plist-get status :behind) 0))
          (stash (or (plist-get status :stash) 0)))
      (string-join
       (delq nil (list (and (eq (plist-get status :state) 'clean) "Clean tree")
                       (and (> modified 0) (format "%d changed" modified))
                       (and (> untracked 0) (format "%d untracked" untracked))
                       (and (> stash 0) (format "%d stashed" stash))
                       (cond ((not (plist-get status :compared)) "No comparison")
                             ((> ahead 0) (format "%d ahead" ahead)))
                       (and (plist-get status :compared) (> behind 0)
                            (format "%d behind" behind))))
       "   ·   "))))

(defun workbench-links--stamp ()
  (concat (pcase workbench-repos--stale-reason
            ('scan "Scan failed  ·  ") ('status "Status refresh failed  ·  ")
            ('nil "") (_ "Stale data  ·  "))
          (if workbench-repos--scan-time
              (format-time-string "Local Git  ·  %d %b %H:%M" workbench-repos--scan-time)
            "No local scan yet")))

(defun workbench-links--open (item)
  "Visit ITEM through the existing lightweight opener, preserving a live editor."
  (let* ((root (workbench-links--root (plist-get item :root)))
         (relative (plist-get item :file))
         (file (and relative (workbench-links--file root relative)))
         (workbench--suppress-initial-dashboard (and file t)))
    (unless root (user-error "Checkout unavailable. Check your approved path"))
    (when (and relative (not file))
      (user-error "Location unavailable. Check the link and refresh"))
    (workbench/open-project-workspace root)
    (when file
      (workbench--select-main-window)
      (unless (and (equal root (workbench-links--root root))
                   (equal file (workbench-links--file root relative)))
        (user-error "The file moved while switching projects"))
      (let ((existing (find-buffer-visiting file)))
        (find-file file)
        (unless (and (equal (workbench-links--root (workbench--workspace-directory)) root)
                     (equal (workbench-links--file root relative) file)
                     buffer-file-name (equal file (expand-file-name buffer-file-name))
                     (eq (window-buffer) (current-buffer)))
          (user-error "Editor changed while opening this link"))
        (unless (or (buffer-narrowed-p)
                    (and (eq existing (current-buffer)) (buffer-modified-p)))
          (let ((n (or (plist-get item :line) 1))
                (target (plist-get item :symbol)))
            (goto-char (point-min))
            (if (not (zerop (forward-line (min (point-max) (1- n)))))
                (message "File changed. Check the saved line")
              (when (and target
                         (search-forward target (line-end-position) t))
                (goto-char (match-beginning 0))))))))))
(provide 'workbench-links-location)
;;; links-location.el ends here
