;;; workflows/delivery-store.el --- Private, recoverable plans -*- lexical-binding: t; -*-

(require 'json)
(require 'cl-lib)
(declare-function workbench-delivery--path "delivery-plan")
(declare-function workbench-delivery--empty-plan "delivery-plan")
(declare-function workbench-delivery--validate "delivery-plan")

(defun workbench-delivery--json-object (record)
  "Serialize a planning RECORD without ambiguous JSON lists or nulls."
  (cl-loop for (key value) on record by #'cddr
           when value append
           (list key (pcase key
                       ((or :flows :people) (vconcat (mapcar #'workbench-delivery--json-object value)))
                       (:items (vconcat value))
                       (_ value)))))

(defun workbench-delivery--read-bytes (path)
  "Read local PATH, rejecting symlinks and oversized or non-regular state."
  (when (file-symlink-p path) (user-error "Refusing a linked delivery file"))
  (when (file-exists-p path)
    (unless (and (file-regular-p path) (< (file-attribute-size (file-attributes path)) 1048576))
      (user-error "Check the local delivery file"))
    (with-temp-buffer
      (set-buffer-multibyte nil)
      (insert-file-contents-literally path)
      (buffer-string))))

(defun workbench-delivery--decode (bytes)
  "Read and validate BYTES as data. Never evaluate the plan as Lisp."
  (condition-case nil
      (workbench-delivery--validate
       (json-parse-string (decode-coding-string bytes 'utf-8-unix)
                          :object-type 'plist :array-type 'list :null-object nil :false-object nil))
    (error (user-error "Invalid delivery plan. Use M-x workbench-delivery-recover"))))

(defun workbench-delivery--load ()
  "Return (PLAN . TOKEN) for the current work profile."
  (let* ((path (workbench-delivery--path))
         (bytes (workbench-delivery--read-bytes path)))
    (when (and (not bytes) (file-exists-p (concat path ".bak")))
      (user-error "Missing plan. Use M-x workbench-delivery-recover"))
    (if bytes (cons (workbench-delivery--decode bytes) (secure-hash 'sha256 bytes))
      (cons (workbench-delivery--empty-plan) nil))))

(defun workbench-delivery--atomic-write (path bytes)
  "Replace private PATH atomically from BYTES on the same filesystem."
  (let ((temp (make-temp-file (expand-file-name ".plan-" (file-name-directory path))))
        (coding-system-for-write 'no-conversion)
        (write-region-inhibit-fsync nil))
    (unwind-protect
        (progn
          (set-file-modes temp #o600)
          (write-region bytes nil temp nil 'silent)
          (rename-file temp path t))
      (when (file-exists-p temp) (delete-file temp)))))

(defun workbench-delivery--store (plan token &optional recover)
  "Commit validated PLAN only if TOKEN still matches. Return (PLAN . TOKEN).
RECOVER replaces damaged state from the backup and retains the damaged copy."
  (let* ((path (workbench-delivery--path))
         (directory (directory-file-name (file-name-directory path)))
         (backup (concat path ".bak"))
         (default-file-modes (default-file-modes)))
    (unwind-protect
        (progn
          (set-default-file-modes #o700)
          (make-directory directory t))
      (set-default-file-modes default-file-modes))
    (when (file-symlink-p directory) (user-error "Use a private delivery directory"))
    (set-file-modes directory #o700)
    (when (file-locked-p path) (user-error "Another editor is saving this delivery plan"))
    (lock-file path)
    (unwind-protect
        (let* ((old (workbench-delivery--read-bytes path))
               (actual (and old (secure-hash 'sha256 old)))
               (new (if recover
                        (workbench-delivery--decode
                         (or (workbench-delivery--read-bytes backup)
                             (user-error "No delivery backup available")))
                      (copy-tree (workbench-delivery--validate plan)))))
          (unless (or recover (and (equal actual token)
                                   (or old (not (file-exists-p backup)))))
            (user-error "Plan changed elsewhere. Reload it before editing"))
          (when (and old (not recover)) (workbench-delivery--decode old))
          (cl-incf (plist-get new :revision))
          (let ((bytes (encode-coding-string
                        (concat (json-serialize (workbench-delivery--json-object new)) "\n")
                        'utf-8-unix)))
            (when (>= (length bytes) 1048576) (user-error "Delivery plan exceeds 1 MiB"))
            (setq new (workbench-delivery--decode bytes))
            (when old
              (workbench-delivery--atomic-write (if recover (concat path ".replaced") backup) old))
            (workbench-delivery--atomic-write path bytes)
            (cons new (secure-hash 'sha256 bytes))))
      (unlock-file path))))

(provide 'workbench-delivery-store)
;;; delivery-store.el ends here
