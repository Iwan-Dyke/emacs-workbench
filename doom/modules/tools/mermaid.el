;;; tools/mermaid.el -*- lexical-binding: t; -*-

;; Mermaid diagram rendering via ob-mermaid (org-babel) and mermaid-mode.
;; Requires: mmdc (npm install -g @mermaid-js/mermaid-cli)

(defvar ob-mermaid-cli-path)
(defvar org-babel-default-header-args:mermaid)
(defvar mermaid-mmdc-location)
(defvar mermaid-output-format)

;;; ── ob-mermaid (org-babel integration) ─────────────────────────────────────

(defvar org-babel-load-languages)

(after! org
  (add-to-list 'org-babel-load-languages '(mermaid . t) t)
  (org-babel-do-load-languages 'org-babel-load-languages org-babel-load-languages))

(after! ob-mermaid
  (unless (bound-and-true-p ob-mermaid-cli-path)
    (setq ob-mermaid-cli-path (or (executable-find "mmdc") "mmdc")))
  ;; Org derives :file for a named block and respects an explicit filename.
  (unless (assq :file-ext org-babel-default-header-args:mermaid)
    (push '(:file-ext . "png") org-babel-default-header-args:mermaid)))

;;; ── mermaid-mode (standalone .mmd editing) ─────────────────────────────────

(after! mermaid-mode
  (setq mermaid-mmdc-location (or (executable-find "mmdc") "mmdc")
        mermaid-output-format ".png"))

(provide 'workbench-mermaid)
