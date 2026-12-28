;;; key-steps.el --- Cross-check live menus against action search -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'which-key)

(defun wb-check-short-menu-actions ()
  "Check every visible command except the finder itself in this pane."
  (let* ((workbench-short-key-menus t)
         (leader (if (memq evil-state '(insert emacs)) "M-SPC" "SPC"))
         (keys (cl-loop for (_ . row) in (workbench-actions--choices)
                        append (workbench-action-keys row)))
         (prefixes (append (list leader "C-x")
                           (mapcar (lambda (group) (concat leader " " (car group)))
                                   workbench--short-groups)))
         visible missing)
    (dolist (prefix prefixes)
      (dolist (raw (which-key--get-current-bindings (kbd prefix)))
        (when-let* ((pair (which-key--maybe-replace raw))
                    ((not (string-suffix-p " Esc" (car pair))))
                    ;; The displayed label strips brackets from function keys.
                    (key (car raw)))
          (let ((cmd (key-binding (kbd key))))
            (unless (or (keymapp cmd) (eq cmd 'workbench/find-action))
              (push key visible)
              (unless (and (commandp cmd) (member key keys))
                (push key missing)))))))
    (unless (and (member (concat leader " w /") visible) (member "C-x H" visible))
      (error "Incomplete menus in %s (%s)" major-mode evil-state))
    (when missing
      (error "Missing actions in %s (%s) for %S" major-mode evil-state missing))
    t))

;;; key-steps.el ends here
