;;; tools/languages.el -*- lexical-binding: t; -*-

(after! lsp-mode
  (setq lsp-headerline-breadcrumb-enable nil
        lsp-enable-suggest-server-download nil
        ;; Detect the project root from the current project instead of prompting
        ;; on the first file opened in each new project.
        lsp-auto-guess-root t))

(when (executable-find "sqls")
  (add-hook 'sql-mode-hook #'lsp-deferred))

;; ─── Markdown ────────────────────────────────────────────────────────────────
;; Render via pandoc into xwidget-webkit (in-Emacs) or browser.
;; C-c C-c p (SPC m p) to preview rendered HTML.
;;
;; The preview stylesheet is GENERATED from the live Emacs theme so the preview
;; matches whatever theme is active and recolours when you switch themes. The
;; generator reads resolved face colours (not theme-specific APIs), so it works
;; for any theme. Output goes to pandoc/preview-theme.css; the hand-written
;; pandoc/preview.css is kept as a static fallback.

(defvar workbench/markdown-preview-css
  (expand-file-name "pandoc/preview-theme.css"
                    (or (getenv "XDG_CONFIG_HOME") "~/.config"))
  "Path to the theme-generated markdown preview stylesheet.")

(defun workbench--face-color (face attr fallback)
  "Resolve ATTR (:foreground/:background) of FACE to a hex string, or FALLBACK."
  (let ((c (face-attribute face attr nil t)))
    (if (and (stringp c) (string-prefix-p "#" c)) c
      (let ((rgb (ignore-errors (color-name-to-rgb c))))
        (if rgb (apply #'color-rgb-to-hex (append rgb '(2))) fallback)))))

(defun workbench--mix (a b frac)
  "Blend hex colours A and B; FRAC is the weight of B (0.0-1.0)."
  (let ((ra (color-name-to-rgb a)) (rb (color-name-to-rgb b)))
    (if (and ra rb)
        (apply #'color-rgb-to-hex
               (append (cl-mapcar (lambda (x y) (+ (* (- 1 frac) x) (* frac y))) ra rb)
                       '(2)))
      a)))

(defun workbench/generate-markdown-preview-css ()
  "Write a markdown preview stylesheet derived from the active Emacs theme."
  (require 'color)
  (let* ((bg      (workbench--face-color 'default :background "#1b2333"))
         (fg      (workbench--face-color 'default :foreground "#e6edf3"))
         (accent  (workbench--face-color 'font-lock-keyword-face :foreground "#297fd5"))
         (accent2 (workbench--face-color 'font-lock-function-name-face :foreground "#7c9cff"))
         (string  (workbench--face-color 'font-lock-string-face :foreground "#3fb950"))
         (comment (workbench--face-color 'font-lock-comment-face :foreground "#7f8fa9"))
         (heading (workbench--face-color 'font-lock-type-face :foreground accent))
         (surface   (workbench--mix bg fg 0.05))
         (surface-2 (workbench--mix bg fg 0.10))
         (border    (workbench--mix bg fg 0.18))
         (code-bg   (workbench--mix bg fg 0.07))
         (accent-soft (workbench--mix bg accent 0.18))
         (css (format "/* AUTO-GENERATED from the active Emacs theme. Do not edit;
   regenerated on markdown preview and on theme switch.
   See modules/tools/languages.el. */
:root{--bg:%s;--surface:%s;--surface-2:%s;--border:%s;--text:%s;--muted:%s;
--accent:%s;--accent2:%s;--heading:%s;--string:%s;--code-bg:%s;--accent-soft:%s;}
html{font-size:16px;}
body{max-width:48rem;margin:2rem auto;padding:0 1.25rem;line-height:1.65;
 font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;
 color:var(--text);background:var(--bg);}
h1,h2,h3,h4{line-height:1.25;margin-top:1.6em;font-weight:700;}
h1{font-size:2em;padding-bottom:.3em;border-bottom:2px solid var(--border);
 background:linear-gradient(90deg,var(--heading),var(--accent));
 -webkit-background-clip:text;background-clip:text;-webkit-text-fill-color:transparent;}
h2{color:var(--heading);padding-bottom:.2em;border-bottom:1px solid var(--border);}
h2::before{content:'';display:inline-block;width:8px;height:16px;margin-right:9px;
 vertical-align:-2px;background:linear-gradient(180deg,var(--accent),var(--heading));border-radius:2px;}
h3{color:var(--accent);}
h4{color:var(--muted);text-transform:uppercase;letter-spacing:.05em;font-size:.95em;}
strong{color:var(--accent2);}em{color:var(--muted);}
a{color:var(--accent);text-decoration:none;border-bottom:1px dotted var(--accent);}
a:hover{color:var(--accent2);border-bottom-style:solid;}
ul li::marker{color:var(--accent);}ol li::marker{color:var(--accent2);font-weight:700;}
hr{border:0;height:1px;margin:2.4rem 0;background:linear-gradient(90deg,transparent,var(--muted),transparent);}
code,pre{font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;}
code{background:var(--code-bg);color:var(--accent);padding:.15em .4em;border-radius:5px;
 border:1px solid var(--border);font-size:.9em;}
pre{background:var(--code-bg);color:var(--text);padding:1rem;border-radius:10px;
 overflow-x:auto;border:1px solid var(--border);}
pre code{background:none;padding:0;border:0;color:inherit;}
table{border-collapse:separate;border-spacing:0;width:100%%;margin:1.2rem 0;background:var(--surface);
 border:1px solid var(--border);border-radius:10px;overflow:hidden;}
th,td{padding:.5rem .7rem;text-align:left;border-bottom:1px solid var(--border);vertical-align:top;}
th{background:var(--surface-2);color:var(--accent);border-bottom:2px solid var(--border);}
tr:last-child td{border-bottom:0;}
tr:nth-child(even) td{background:var(--surface-2);}
tbody tr:hover td{background:var(--accent-soft);}
blockquote{border-left:4px solid var(--accent);margin:1.2rem 0;padding:.5rem 1rem;
 background:var(--surface);border-radius:8px;color:var(--text);}
blockquote strong{color:var(--accent);}
img,svg{max-width:100%%;}
.mermaid-rendered{width:100%%;overflow-x:auto;margin:1.5rem 0;text-align:center;}
.mermaid-rendered svg{max-width:none;height:auto;min-width:900px;}
"
                      bg surface surface-2 border fg comment
                      accent accent2 heading string code-bg accent-soft)))
    (make-directory (file-name-directory workbench/markdown-preview-css) t)
    (with-temp-file workbench/markdown-preview-css (insert css))
    workbench/markdown-preview-css))

(after! markdown-mode
  ;; Generate once now so the file exists for the first preview.
  (ignore-errors (workbench/generate-markdown-preview-css))
  (setq markdown-command `("pandoc" "-f" "markdown" "-t" "html5" "--standalone"
                           "--metadata" "title= "
                           "--css" ,workbench/markdown-preview-css
                           "--embed-resources"
                           "--lua-filter" ,(expand-file-name "pandoc/mermaid.lua"
                                                            (or (getenv "XDG_CONFIG_HOME")
                                                                "~/.config")))
        markdown-fontify-code-blocks-natively t
        markdown-enable-wiki-links nil)
  ;; Prefer xwidget-webkit for in-Emacs rendering when available
  (when (featurep 'xwidget-internal)
    (setq markdown-browse-url-func #'xwidget-webkit-browse-url)))

;; Regenerate the preview stylesheet whenever the theme changes, and refresh it
;; just before each preview so it always reflects the current theme.
(add-hook 'doom-load-theme-hook #'workbench/generate-markdown-preview-css)
(advice-add 'markdown-preview :before
            (lambda (&rest _) (ignore-errors (workbench/generate-markdown-preview-css))))

(provide 'workbench-languages)