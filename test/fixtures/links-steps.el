;;; links-steps.el --- Real Doom keys against local projects -*- lexical-binding: t; -*-

(require 'cl-lib)

(defun wb-links-key (&rest keys)
  (dolist (key keys)
    (let ((action (key-binding (kbd key))))
      (unless (commandp action) (error "Missing local command for %s" key))
      (call-interactively action)))
  t)

(defun wb-links-demo-root ()
  (let ((dir (expand-file-name "~/code/studio")))
    (make-directory (expand-file-name ".git" dir) t)
    (with-temp-file (expand-file-name "sample.txt" dir)
      (insert "Local fixture\nSample calculation\n"))
    dir))

(defun wb-links-personal-journey ()
  "Use the installed keys, a real project and one temporary local state file."
  (let* ((root (wb-links-demo-root))
         (workbench-resume-projects (list root))
         (workbench--suppress-initial-dashboard t))
    (workbench/open-project-workspace root)
    (find-file (expand-file-name "sample.txt" root))
    (goto-char (point-min))
    (forward-line 1)
    (let ((origin (current-buffer)))
      (cl-letf (((symbol-function 'read-string) (lambda (&rest _) "Test the calculation")))
        (wb-links-key "SPC w m"))
      (and (wb-links-key "SPC w h")
           (derived-mode-p 'workbench-links-mode)
           (equal (+workspace-current-name) +workspaces-main)
           (equal (workbench-links--id) root)
           (string-match-p "Test the calculation" (buffer-string))
           (wb-links-key "C-c v" "r" "RET")
           (eq origin (window-buffer))
           (= 2 (line-number-at-pos))
           (wb-links-key "SPC w u")
           (cl-letf (((symbol-function 'yes-or-no-p) (lambda (&rest _) t)))
             (wb-links-key "D"))
           (not (workbench-links--read-stops (workbench-links--state-file)))
           (file-exists-p (expand-file-name "sample.txt" root))))))

(defun wb-links-work-journey ()
  "Inspect local links without starting a fresh Jira read or running a test."
  (let* ((root (wb-links-demo-root))
         (workbench-feature-links
          (list (list :key "WB-10" :team workbench-jira-team-id :root root
                      :links '((source "sample.txt" 2 "Sample calculation")
                               (test "sample.txt" 1 "Check the total")
                               (decision "missing.md" 1 "Design draft")))))
         (origin (current-buffer))
         (selected (workbench-delivery--selection))
         (request (plist-get workbench-cc--data :request)))
    (and (wb-links-key "C-c e")
         (derived-mode-p 'workbench-links-mode)
         (equal (mapcar #'car (plist-get workbench-links--data :stats)) '(1 0 1))
         (equal (mapcar (lambda (r) (plist-get r :tag)) (plist-get workbench-links--data :rows))
                '("Mapped" "Not run" "Unavailable"))
         (wb-links-key "j" "C-c v" "r")
         (eq (plist-get (workbench-links--current) :kind) 'test)
         (wb-links-key "q")
         (eq (window-buffer) origin)
         (equal selected (workbench-delivery--selection))
         (equal request (plist-get workbench-cc--data :request)))))

(defun wb-links-two-frames (test)
  "Call TEST with two actual graphical clients."
  (let* ((b (seq-find (lambda (frame) (equal (frame-parameter frame 'name) "Files test frame"))
                      (frame-list)))
         (a (seq-find (lambda (frame) (and (display-graphic-p frame) (not (eq frame b))))
                      (frame-list))))
    (and a b (funcall test a b))))

(defun wb-slides-frame-routes (a b)
  (with-selected-frame a
    (+workspace-switch "files-frame-a")
    (workbench/open-slide-library))
  (with-selected-frame b
    (+workspace-switch "files-frame-b")
    (workbench/open-slide-library))
  (and (with-selected-frame b
         (workbench-slides--leave)
         (equal (+workspace-current-name) "files-frame-b"))
       (with-selected-frame a
         (workbench-slides--leave)
         (equal (+workspace-current-name) "files-frame-a"))))

(defun wb-links-frame-selections (a b)
  (let* ((root (getenv "WORKBENCH_TEST_ROOT"))
         (other (expand-file-name "~/code/missing"))
         (workbench-resume-projects (list root other))
         (first (with-selected-frame a (workbench/resume) (window-buffer)))
         (second (with-selected-frame b (workbench/resume) (workbench-links-next)
                                      (window-buffer))))
    (and (not (eq first second))
         (equal root (with-current-buffer first (workbench-links--id)))
         (equal other (with-current-buffer second (workbench-links--id)))
         (eq a (buffer-local-value 'workbench-links--frame first))
         (eq b (buffer-local-value 'workbench-links--frame second)))))

;;; links-steps.el ends here
