;;; web-saved.el --- Explicit, profile-local Web bookmarks -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'seq)
(unless (featurep 'workbench-profile-state) (load! "profile-state"))
(unless (featurep 'workbench-web) (load! "web"))
(declare-function workbench-state-file "profile-state")
(declare-function workbench-state-read-bytes "profile-state")
(declare-function workbench-state-call-with-lock "profile-state")
(declare-function workbench-state-write-bytes "profile-state")
(declare-function workbench-web-https-p "web")

(defun workbench-web--valid-mark-p (item)
  "A saved ITEM is a pair of plain strings, never a full query or fragment."
  (and (vectorp item) (= (length item) 2)
       (stringp (aref item 0)) (<= 1 (length (aref item 0)) 140)
       (not (string-match-p "[[:cntrl:]\u2028-\u202e\u2066-\u2069]" (aref item 0)))
       (workbench-web-https-p (aref item 1))
       (not (string-match-p "[?#]" (aref item 1)))))

(defun workbench-web-saved ()
  "Read the current profile's bookmarks, without creating files."
  (when-let* ((bytes (workbench-state-read-bytes (workbench-state-file "web/bookmarks.json"))))
    (let ((items (json-parse-string (decode-coding-string bytes 'utf-8))))
      (unless (and (vectorp items) (seq-every-p #'workbench-web--valid-mark-p items))
        (user-error "Cannot read Web bookmarks. Check bookmarks.json"))
      (append items nil))))

(defun workbench-web-save-mark (title url &optional remove)
  "Save TITLE and URL, or REMOVE only that exact entry after confirmation."
  (let ((path (workbench-state-file "web/bookmarks.json"))
        (item (vector (substring-no-properties title) (substring-no-properties url))))
    (unless (workbench-web--valid-mark-p item)
      (user-error "Choose a short label and HTTPS address without a query or fragment"))
    (workbench-state-call-with-lock
     path
     (lambda ()
       (unless (equal path (workbench-state-file "web/bookmarks.json"))
         (user-error "Web profile changed"))
       (let* ((entries (workbench-web-saved))
              (prior (seq-find (lambda (it) (equal url (aref it 1))) entries)))
         (cond
          (remove
           (unless (equal item prior) (user-error "Bookmark changed. Refresh and try again"))
           (setq entries (delete prior entries)))
          (prior (user-error "Already saved as %s" (aref prior 0)))
          (t (push item entries)))
         (workbench-state-write-bytes
          path (encode-coding-string (json-serialize (vconcat entries)) 'utf-8)))))))

(provide 'workbench-web-saved)
;;; web-saved.el ends here
