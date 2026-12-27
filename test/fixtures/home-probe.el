;;; home-probe.el --- Observe cold start before Workbench loads -*- lexical-binding: t; -*-

;; Observe calls even if the process or timer has already gone by inspection.
;; Never log arguments, contacts, process commands or user data.
(defvar wb-home-starts nil)
(defvar wb-home-probes nil)

(defun wb-home-record (service &rest _)
  (push service wb-home-starts))

(defun wb-home-network (&rest args)
  (when (and (plist-get args :host) (not (eq (plist-get args :family) 'local)))
    (push 'network wb-home-starts)))

(defun wb-home-program (program &rest _)
  "Observe both short-lived synchronous programs and managed processes."
  (when (and (stringp program)
             (member (file-name-nondirectory program)
                     '("jira" "kiro-cli" "codex" "claude" "knot" "docker" "colima"
                       "curl" "wget" "soffice" "pdftoppm" "libreoffice")))
    (push 'application-process wb-home-starts)))

(defun wb-home-process (&rest args)
  (wb-home-program (car (plist-get args :command))))

(dolist (fn '(workbench-async-eval workbench-async-run workbench-jira-start-timer
              workbench-cc-refresh workbench-repos-refresh workbench/open-files
              workbench-org/open-agenda workbench--launch-vterm-agent workbench/open-knot
              workbench/open-web workbench/open-slide-library workbench/open-slides
              workbench/resume workbench-web-browse make-network-process
              call-process make-process))
  (let ((observer (pcase fn
                    ('make-network-process #'wb-home-network)
                    ('make-process #'wb-home-process)
                    ('call-process #'wb-home-program)
                    (_ (apply-partially #'wb-home-record fn)))))
    (push (cons fn observer) wb-home-probes)
    (advice-add fn :before observer)))

(defun wb-home-cold-p ()
  "Check for a quiet first frame with synthetic Jira configuration present."
  (dolist (pair wb-home-probes) (advice-remove (car pair) (cdr pair)))
  (setq wb-home-probes nil)
  (with-selected-frame (seq-find #'display-graphic-p (frame-list))
    (set-buffer (window-buffer))
    (and (equal (+workspace-list-names) '("Home"))
         (equal (+workspace-current-name) "Home")
         (derived-mode-p 'workbench-home-mode)
         (eq evil-state 'normal)
         (assq 'pace workbench--workspace-destinations)
         (eq (not (null (memq 'pace (mapcar (lambda (i) (plist-get i :id)) workbench-home--tiles))))
             (equal workbench/profile "work"))
         (not (or workbench-jira--timer workbench-cc--timer
                  (featurep 'workbench-knot-workspace)
                  (> (hash-table-count workbench-async--processes) 0)
                  (seq-some (lambda (b) (with-current-buffer b (derived-mode-p 'vterm-mode)))
                            (buffer-list))
                  (seq-some #'get-buffer '("*command-centre*" "*repos*" "*Org Agenda*"
                                          "*Slide Library*" "*Workbench Web*" "*eww*"
                                          "*Resume projects*"))))
         (null wb-home-starts))))

;;; home-probe.el ends here
