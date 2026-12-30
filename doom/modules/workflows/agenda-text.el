;;; agenda-text.el --- Native Work Agenda and full notebook evidence -*- lexical-binding: t; -*-

(require 'button)
(require 'workbench-agenda-model
         (expand-file-name "agenda-model" (file-name-directory (macroexp-file-name))))

(defun workbench-agenda--link (label action dispatch &optional selected)
  (insert-text-button label 'follow-link t 'face (if selected 'highlight 'link)
                      'action (lambda (_) (funcall dispatch action))))

(defun workbench-agenda--text-actions (model dispatch)
  (when-let* ((item (plist-get model :row)) ((plist-get model :writable)))
    (pcase-dolist (`(,key ,label ,action) (workbench-agenda-commands (plist-get item :status)))
      (workbench-agenda--link (format "[%s] %s" key label) action dispatch
                              (and (equal (plist-get item :status) "open")
                                   (equal (symbol-name action) (plist-get item :priority))))
      (insert "   "))
    (insert "\n")))

(defun workbench-agenda--text-header (model dispatch)
  (insert (propertize "Work Agenda" 'face '(:inherit bold :height 1.3)) "    ")
  (when (plist-get model :searchable)
    (workbench-agenda--link "[/] Find" 'find dispatch)
    (insert "   "))
  (workbench-agenda--link "[o] Org & Jira" 'org dispatch)
  (insert "   ")
  (workbench-agenda--link "[r] Refresh" 'refresh dispatch)
  (insert "\n" (propertize (plist-get model :message)
                            'face (if (plist-get model :warning) 'warning 'shadow)) "\n\n")
  (pcase-dolist (`(,section ,title ,count) (plist-get model :tabs))
    (workbench-agenda--link
     (format " %s %s " title (if (plist-get model :verified) count "–"))
     section dispatch (equal section (plist-get model :section)))
    (insert " "))
  (insert "\n\n"))

(defun workbench-agenda--text-row (row selected writable dispatch)
  (let* ((status (plist-get row :status))
         (open (equal status "open"))
         (label (capitalize (if open (plist-get row :priority) status))))
    (insert (propertize (if selected "› " "  ") 'face 'font-lock-keyword-face))
    (if (and open writable)
        (workbench-agenda--link "[ ]" (cons 'check (plist-get row :id)) dispatch)
      (insert (pcase status ("done" "[x]") ("review" "[?]") ("dismissed" "[-]") (_ "[ ]"))))
    (insert (propertize (format " %-10s " label) 'face 'font-lock-keyword-face))
    (workbench-agenda--link (plist-get row :title) (cons 'select (plist-get row :id))
                            dispatch selected)
    (insert "\n      " (propertize (concat (workbench-agenda-location row) "    ·    "
                                          (workbench-agenda-date row)) 'face 'shadow) "\n")
    (when selected
      (insert "\n      " (propertize "Source   " 'face 'bold)
              (plist-get row :quote) "\n      "
              (propertize (concat "Task   ·   " (workbench-agenda-kind row)) 'face 'bold)
              "   " (plist-get row :why) "\n"))
    (insert "\n")))

(defun workbench-agenda-text (model dispatch)
  "Insert MODEL without Org markup evaluation, retaining DISPATCH actions."
  (workbench-agenda--text-header model dispatch)
  (workbench-agenda--text-actions model dispatch)
  (insert (propertize "j/k move   h/l lists   i evidence   q back   ? keys\n\n" 'face 'shadow))
  (if (null (plist-get model :rows))
      (progn (insert (plist-get model :empty) "\n") (goto-char (point-min)))
    (let (selection)
      (dolist (row (plist-get model :rows))
        (let ((active (eq row (plist-get model :row))))
          (when active (setq selection (point)))
          (workbench-agenda--text-row row active (plist-get model :writable) dispatch)))
      (goto-char (or selection (point-min))))))

(defun workbench-agenda-evidence (model dispatch)
  "Show the full pinned passage and the reviewer's explanation separately."
  (let* ((row (plist-get model :row))
         (status (plist-get row :status)))
    (insert "\n")
    (workbench-agenda--link "‹ Work Agenda   [q]" 'back dispatch)
    (insert "    " (propertize (format "Action %d of %d" (1+ (plist-get model :index))
                                        (length (plist-get model :rows))) 'face 'shadow))
    (insert "\n\n" (propertize (plist-get row :title) 'face '(:inherit bold :height 1.45)) "\n"
            (propertize (capitalize status) 'face 'font-lock-keyword-face)
            (if (equal status "open") (concat "  ·  " (capitalize (plist-get row :priority))) "")
            "    " (propertize (plist-get model :message)
                               'face (if (plist-get model :warning) 'warning 'shadow))
            "\n\n")
    (workbench-agenda--text-actions model dispatch)
    (insert "\n" (propertize "Source evidence" 'face '(:inherit font-lock-keyword-face
                                                              :weight bold :height 1.12))
            "\n" (workbench-agenda-location row)
            (if (plist-get row :page) (format "  ·  line %d" (plist-get row :line)) "")
            "\n\n" (propertize (plist-get row :quote) 'face '(:height 1.12)) "\n\n"
            (propertize "Task explanation" 'face '(:inherit font-lock-keyword-face
                                                       :weight bold :height 1.12))
            "\n" (workbench-agenda-kind row) "\n\n" (plist-get row :why) "\n\n"
            (propertize (concat "Imported " (substring (plist-get row :created) 0 10)
                                (when-let* ((changed (plist-get row :changed)))
                                  (concat "   ·   Last decision " (substring changed 0 10)))
                                "   ·   Dates in UTC") 'face 'shadow)
            "\n\nj/k move between actions   / find   q return   r refresh\n")
    (add-text-properties (point-min) (point-max) '(line-prefix "   " wrap-prefix "   "))
    (goto-char (point-min))))

(provide 'workbench-agenda-text)
;;; agenda-text.el ends here
