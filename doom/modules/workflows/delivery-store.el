;;; workflows/delivery-store.el --- Private, recoverable plans -*- lexical-binding: t; -*-

(require 'json)
(require 'cl-lib)
(unless (featurep 'workbench-profile-state) (load! "../tools/profile-state"))
(defvar workbench-state-byte-limit)
(declare-function workbench-state-call-with-lock "../tools/profile-state")
(declare-function workbench-state-read-bytes "../tools/profile-state")
(declare-function workbench-state-write-bytes "../tools/profile-state")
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

(defalias 'workbench-delivery--read-bytes #'workbench-state-read-bytes)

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

(defalias 'workbench-delivery--atomic-write #'workbench-state-write-bytes)

(defun workbench-delivery--store (plan token &optional recover)
  "Commit validated PLAN only if TOKEN still matches. Return (PLAN . TOKEN).
RECOVER replaces damaged state from the backup and retains the damaged copy."
  (let* ((path (workbench-delivery--path))
         (directory (directory-file-name (file-name-directory path)))
         (backup (concat path ".bak")))
    (with-file-modes #o700 (make-directory directory t))
    (when (file-symlink-p directory) (user-error "Use a private delivery directory"))
    (set-file-modes directory #o700)
    (workbench-state-call-with-lock
      path
      (lambda ()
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
            (when (>= (length bytes) workbench-state-byte-limit)
              (user-error "Delivery plan exceeds 1 MiB"))
            (setq new (workbench-delivery--decode bytes))
            (when old
              (workbench-delivery--atomic-write (if recover (concat path ".replaced") backup) old))
            (workbench-delivery--atomic-write path bytes)
            (cons new (secure-hash 'sha256 bytes))))))))

(provide 'workbench-delivery-store)
;;; delivery-store.el ends here
