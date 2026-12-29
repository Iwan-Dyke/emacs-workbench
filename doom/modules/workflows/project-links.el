;;; project-links.el --- Settings for pinned projects and Feature links -*- lexical-binding: t; -*-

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

(provide 'workbench-project-links)
;;; project-links.el ends here
