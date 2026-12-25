;;; profile-state.el --- Local paths and small private files -*- lexical-binding: t; -*-

;; Callers own the schema, permission to read/write, change tokens,
;; retention and backups. This layer never evaluates content or follows
;; a linked state file. Different formats must not be merged by this layer.

(require 'subr-x)
(require 'seq)
(defvar workbench/profile)
(defconst workbench-state-byte-limit 1048576
  "Exclusive byte limit for a small Workbench state file.")

(defun workbench-state-file (relative &optional base)
  "Resolve RELATIVE under the active profile without creating anything.
BASE overrides the default emacs-workbench directory under XDG_STATE_HOME.
Only fixed local file names and profile-specific subdirectories are allowed."
  (unless (and (default-boundp 'workbench/profile)
               (member (default-value 'workbench/profile) '("personal" "work"))
               (equal (default-value 'workbench/profile) workbench/profile))
    (user-error "Open a Workbench profile first"))
  (unless (and (stringp relative)
               (seq-every-p (lambda (part)
                              (string-match-p "\\`[[:alnum:]_-][[:alnum:]_.-]*\\'" part))
                            (split-string relative "/" nil)))
    (user-error "Choose a relative state file name"))
  ;; A project environment (for example, direnv) must not move the daemon's
  ;; settings or its writer lock into a project checkout.
  (let* ((process-environment (default-value 'process-environment))
         (xdg (getenv "XDG_STATE_HOME"))
         (dir (or base (expand-file-name "emacs-workbench"
                                          (if (and xdg (file-name-absolute-p xdg))
                                              xdg "~/.local/state")))))
    (unless (and (file-name-absolute-p dir) (not (file-remote-p dir))
                 (not (file-symlink-p (directory-file-name dir))))
      (user-error "Use an absolute local state directory"))
    (dolist (part (cons workbench/profile (butlast (split-string relative "/"))))
      (setq dir (expand-file-name part dir))
      (when (file-symlink-p dir) (user-error "Refusing a linked profile directory")))
    (expand-file-name (file-name-nondirectory relative) dir)))

(defun workbench-state--check (path)
  "Reject remote, linked and non-regular targets before file operations."
  (unless (and (stringp path) (file-name-absolute-p path) (not (file-remote-p path))
               (not (file-symlink-p (directory-file-name (file-name-directory path))))
               (not (file-symlink-p path))
               (or (not (file-exists-p path)) (file-regular-p path)))
    (user-error "Use a regular local state file")))

(defun workbench-state-read-bytes (path)
  "Return literal bytes of PATH or nil if absent. Never truncate a record."
  (workbench-state--check path)
  (when (file-exists-p path)
    (with-temp-buffer
      (set-buffer-multibyte nil)
      (insert-file-contents-literally path nil 0 workbench-state-byte-limit)
      (when (>= (buffer-size) workbench-state-byte-limit)
        (user-error "State file must be smaller than 1 MiB"))
      (buffer-string))))

(defun workbench-state-call-with-lock (path update)
  "Run UPDATE with PATH locked against other Workbench writers.
Read and validate the latest state inside UPDATE. Never hold this lock
across an interactive prompt or asynchronous operation."
  (workbench-state--check path)
  (with-file-modes #o700 (make-directory (file-name-directory path) t))
  (let ((create-lockfiles t))
    (when (file-locked-p path) (user-error "Another editor is saving this state"))
    (lock-file path)
    (unwind-protect
        (progn
          (unless (eq (file-locked-p path) t)
            (user-error "Cannot lock this state file"))
          (funcall update))
      (unlock-file path))))

(defun workbench-state-write-bytes (path bytes)
  "Atomically replace PATH from unibyte BYTES with mode 0600.
Stage beside the destination. Do not change permissions of existing parents."
  (workbench-state--check path)
  (unless (and (stringp bytes) (not (multibyte-string-p bytes))
               (< (length bytes) workbench-state-byte-limit))
    (user-error "Provide encoded state smaller than 1 MiB"))
  (let ((dir (file-name-directory path))
        (coding-system-for-write 'no-conversion)
        (write-region-inhibit-fsync nil))
    (with-file-modes #o700 (make-directory dir t))
    (let ((stage (make-temp-file (expand-file-name ".workbench-" dir))))
      (unwind-protect
          (progn
            (set-file-modes stage #o600)
            (write-region bytes nil stage nil 'silent)
            (workbench-state--check path)
            (rename-file stage path t))
        (when (file-exists-p stage) (delete-file stage))))))

(provide 'workbench-profile-state)
;;; profile-state.el ends here
