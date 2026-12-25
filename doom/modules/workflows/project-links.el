;;; project-links.el --- Profile settings and lazy project actions -*- lexical-binding: t; -*-

;; The two sources use one local view. Neither scans or starts a process at load.
(defcustom workbench-resume-projects nil
  "Personal checkouts to show in Home, in preferred order.
Use full paths to individual local Git checkouts. With no pins leave
the existing Home alone. See docs/project-links.md."
  :group 'workbench :type '(repeat directory) :risky t)

(defcustom workbench-feature-links nil
  "Private mappings from a work PACE Feature to local source, decisions and tests.
Each entry has :key, :team, :root and :links. A link is a list
(KIND RELATIVE-FILE LINE TITLE [SYMBOL]). See docs/project-links.md."
  :group 'workbench :type '(repeat plist) :risky t)

(let ((here (file-name-directory (macroexp-file-name))))
  (autoload 'workbench/resume (expand-file-name "links-resume" here)
    "Show pinned personal projects and saved next steps." t)
  (autoload 'workbench/remember-project (expand-file-name "links-resume" here)
    "Save a personal next step from a project file." t)
  (autoload 'workbench/feature-links (expand-file-name "links-feature" here)
    "Show the selected PACE Feature's code, decisions and tests." t))

(provide 'workbench-project-links)
;;; project-links.el ends here
