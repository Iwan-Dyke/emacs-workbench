;;; test-profile-state.el --- Local storage shared by Slides and PACE -*- lexical-binding: t; -*-

(require 'test-helper)
(workbench-test-load-module "modules/tools/profile-state")

(defmacro workbench-test-state (&rest body)
  (declare (indent 0))
  `(workbench-test-with-temp-dir state
     (let ((process-environment (copy-sequence process-environment))
           (workbench/profile "personal"))
       (setenv "XDG_STATE_HOME" state)
       ,@body)))

(ert-deftest profile-state/profile-bound-destinations-and-existing-paths ()
  (workbench-test-state
    (let ((path (workbench-state-file "slide-folders.json")))
      (should (equal path (expand-file-name "emacs-workbench/personal/slide-folders.json" state)))
      (should-not (file-exists-p (file-name-directory path)))
      (let ((workbench/profile "work"))
        (should-not (equal path (workbench-state-file "slide-folders.json")))
        (should (equal (expand-file-name "work/delivery/test.json" state)
                       (workbench-state-file "delivery/test.json" state))))
      (let ((workbench/profile "unknown"))
        (should-error (workbench-state-file "slide-folders.json") :type 'user-error)))))

(ert-deftest profile-state/project-environment-cannot-redirect-profile-or-lock ()
  (workbench-test-state
    (let ((path (workbench-state-file "test.json"))
          (project (expand-file-name "project" state)))
      (with-temp-buffer
        (setq-local process-environment (copy-sequence process-environment))
        (setenv "XDG_STATE_HOME" project)
        (should (equal path (workbench-state-file "test.json")))
        (workbench-state-call-with-lock
         (workbench-state-file "test.json")
         (lambda () (should (eq t (file-locked-p path)))))
        (should-not (file-exists-p project))))))

(ert-deftest profile-state/remote-absolute-and-traversal-rejected ()
  (workbench-test-state
    (dolist (name '("/other" "../work/stop" "a/../b" "a//b" ".hidden" "~/" "" "a\nb"))
      (should-error (workbench-state-file name) :type 'user-error))
    (should-error (workbench-state-file "state" "/ssh:example.invalid:/tmp") :type 'user-error)
    (should-error (workbench-state-file "state" "relative") :type 'user-error)
    (should-error (workbench-state-read-bytes "/ssh:example.invalid:/tmp") :type 'user-error)))

(ert-deftest profile-state/bounded-byte-round-trip-and-private-modes ()
  (workbench-test-state
    (let ((target (workbench-state-file "preview.json"))
          (bytes (encode-coding-string "Résumé 日本語" 'utf-8-unix)))
      (should-not (workbench-state-read-bytes target))
      (workbench-state-write-bytes target bytes)
      (should (equal bytes (workbench-state-read-bytes target)))
      (should (= (file-modes target) #o600))
      (should (= (file-modes (file-name-directory target)) #o700))
      (let ((workbench-state-byte-limit (length bytes)))
        (should-error (workbench-state-read-bytes target) :type 'user-error)
        (should-error (workbench-state-write-bytes target bytes) :type 'user-error))
      (should (equal bytes (workbench-state-read-bytes target))))))

(ert-deftest profile-state/refuses-linked-profile-file-and-dead-link ()
  (workbench-test-state
    (let* ((path (workbench-state-file "preview.json"))
           (other (expand-file-name "other" state)))
      (make-directory (file-name-directory path) t)
      (make-symbolic-link other path)
      (should-error (workbench-state-read-bytes path) :type 'user-error)
      (with-temp-file other (insert "unchanged"))
      (should-error (workbench-state-read-bytes path) :type 'user-error)
      (should-error (workbench-state-write-bytes path (unibyte-string 42)) :type 'user-error)
      (should (equal "unchanged" (workbench-state-read-bytes other)))
      (make-symbolic-link state (expand-file-name "delivery" (file-name-directory path)))
      (should-error (workbench-state-file "delivery/plan.json") :type 'user-error))))

(ert-deftest profile-state/rename-failure-keeps-prior-bytes-and-cleans-stage ()
  (workbench-test-state
    (let ((path (workbench-state-file "preview.json")))
      (workbench-state-write-bytes path (unibyte-string 65))
      (cl-letf (((symbol-function 'rename-file)
                 (lambda (&rest _) (signal 'file-error '("Synthetic failure")))))
        (should-error (workbench-state-write-bytes path (unibyte-string 66)) :type 'file-error))
      (should (equal "A" (workbench-state-read-bytes path)))
      (should-not (directory-files (file-name-directory path) nil "^\\.workbench-")))))

;;; test-profile-state.el ends here

(ert-deftest profile-state/no-buffer-local-persona-or-linked-base ()
  (workbench-test-state
    (with-temp-buffer
      (setq-local workbench/profile "work")
      (should-error (workbench-state-file "resume.json") :type 'user-error))
    (let ((alias (expand-file-name "alias" state)))
      (make-symbolic-link state alias)
      (should-error (workbench-state-file "shared.json" alias) :type 'user-error))))

(ert-deftest profile-state/lock-works-without-editor-lockfiles-and-releases-on-error ()
  (workbench-test-state
    (let ((path (workbench-state-file "profile.json")) (create-lockfiles nil) entered)
      (should-error
       (workbench-state-call-with-lock
        path (lambda ()
               (setq entered t)
               (should (eq t (file-locked-p path)))
               (should-error (workbench-state-call-with-lock path #'ignore) :type 'user-error)
               (signal 'file-error '("test"))))
       :type 'file-error)
      (should entered)
      (should-not (file-locked-p path)))))
