;;; workflows/slides-markdown-page.el --- Static public Slidev content -*- lexical-binding: t; -*-

;; The scanner owns visibility, notes and code boundaries. This layer may
;; read images under the deck root, never arbitrary imports or a project.
(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'workbench-slides-content
         (expand-file-name "slides-content" (file-name-directory (macroexp-file-name))))

(defun workbench-slides--markdown-code (body)
  "Recognize one complete fenced block with a simple language name."
  (let* ((lines (split-string body "\n"))
         (open (car lines)))
    (when (and (cdr lines)
               (string-match (rx bos (* blank) (group (or (>= 3 "`") (>= 3 "~")))
                                 (* blank) (group (* (any alnum "_#+.-"))) (* blank)
                                 (? "{" (+ (any digit ",-")) "}" (* blank)) eos) open))
      (let ((delimiter (match-string 1 open))
            (language (match-string 2 open))
            (code (butlast (cdr lines))))
        (when (and (equal (string-trim (car (last lines))) delimiter)
                   (not (seq-some (lambda (s) (string-prefix-p delimiter (string-trim-left s))) code)))
          (cons (if (string-empty-p language) "text" language) code))))))

(defun workbench-slides--markdown-prose (text)
  "Remove paired inline code and strong delimiters from public TEXT."
  (dolist (marker '("`" "**"))
    (let ((m (regexp-quote marker)))
      (setq text (replace-regexp-in-string (concat m "\\(.+?\\)" m) "\\1" text t))))
  text)

(defconst workbench-slides--markdown-wrapper
  (rx "<" (? "/") (or "v-clicks" "v-click" "v-after" "VClicks" "VClick"
                       "div" "span" "strong" "em" "b" "i" "kbd" "small" "p")
      (* (+ blank) (or "v-click" "v-after"
                       (seq (or "class" "id" "at" "every") "="
                            (or (seq "\"" (* (not (any "\"<>\n"))) "\"")
                                (seq "'" (* (not (any "'<>\n"))) "'")))))
      (* blank) ">")
  "Only remove inert styling and reveal wrappers. Never unwrap conditions.")

(defconst workbench-slides--markdown-picture
  (rx (or (seq "![" (* (not (any "[]\n"))) "](" (group (+ (not (any "()\n")))) ")")
          (seq "<img" (+ blank)
               (* (or "alt" "width" "height" "class" "style") "="
                  (or (seq "\"" (* (not (any "\"<>\n"))) "\"")
                      (seq "'" (* (not (any "'<>\n"))) "'")) (+ blank))
               "src=" (group (any "\"'")) (group (+ (not (any "'\"<>\n")))) (backref 2)
               (* (not (any "<>\n"))) ">")))
  "Literal image references, never Vue bindings.")

(defun workbench-slides--markdown-picture (file ref)
  "Restrict REF to FILE's directory, including Slidev's public/ convention."
  (let ((path (if (string-match-p (rx bos "/" (not (any "/"))) ref)
                  (concat "public" ref) ref)))
    (condition-case nil (workbench-slides--picture file path)
      (user-error nil) (file-error nil))))

(defun workbench-slides--markdown-static (file text meta)
  "Return (PUBLIC-TEXT PICTURES NOTICE) for one slide, without evaluation.
An unsupported element is local to its slide. Never emit project source,
component attributes, paths or external URLs as substitutes for visuals."
  (let ((layout (cdr (assoc "layout" meta)))
        (art (or (cdr (assoc "image" meta)) (cdr (assoc "background" meta))))
        refs pictures notice)
    (cl-labels
        ((omit (reason)
           (unless file (user-error "Unsupported Slidev content in note preview"))
           (setq notice reason) "")
         (capture (ref)
           (unless file (user-error "A note preview cannot read external images"))
           (if (< (length refs) 4) (push ref refs)
             (omit "More than four pictures on this slide"))
           ""))
      (cond
       ((assoc "src" meta)
        (setq text (omit "Imported slide requires Slidev")))
       ((and layout (string-prefix-p "iframe" layout))
        (omit "Embedded website omitted"))
       ((or art (member layout '("image" "image-left" "image-right")))
        (if art (capture art) (omit "Image missing from the slide options"))))
      ;; Slidev often appends per-slide CSS. Keep the public content before
      ;; the embedded code, without trying to interpret it or its selectors.
      (when (string-match (rx bol (* blank) "<" (or "script" "style" "template") word-end) text)
        (setq text (substring text 0 (match-beginning 0)))
        (omit "Embedded code or style omitted"))
      (when (string-match-p (rx "<" alpha (* (not (any ">\n"))) (+ blank)
                                (or (seq (or "v-if" "v-show") (* blank) "=")
                                    "v-else" (seq "hidden" (or blank ">" "/" "="))
                                    (seq "class=" (any "'\"") (*? nonl) word-start "hidden" word-end)
                                    (seq "style=" (any "'\"") (*? nonl)
                                         (or "display" "visibility" "opacity") (* blank) ":" (* blank)
                                         (or "none" "hidden" "0"))))
                            text)
        (omit "Conditional or embedded content omitted")
        (setq refs nil
              text (if (string-match (rx bos (+ "#") blank (+ (not (any "<\n"))) eol) text)
                       (match-string 0 text) "")))
      (setq text (replace-regexp-in-string (rx "<br" (* blank) (? "/") ">") "\n" text t t)
            text (replace-regexp-in-string workbench-slides--markdown-wrapper "" text t t)
            text (replace-regexp-in-string
                  workbench-slides--markdown-picture
                  (lambda (s) (capture (or (match-string 1 s) (match-string 3 s)))) text t t)
            text (replace-regexp-in-string
                  (rx "<" alpha (* (not (any "<>\n"))) "/>")
                  (lambda (_) (omit "Slidev component omitted")) text t t))
      ;; Retain complete public lines before the first unknown component.
      ;; Neither its opening line nor nested content belongs in the preview.
      (when (string-match (rx (or "{{" "<<<" "!["
                                  (seq "<" (? "/") alpha)
                                  (seq bol (* blank) (or "hide" "disabled" "src") ":")))
                          text)
        (let* ((start (match-beginning 0))
               (end (cl-position ?\n text :end start :from-end t)))
          (omit "Dynamic Slidev content omitted")
          (setq text (substring text 0 (or end 0))
                refs nil)))
      ;; Only touch the filesystem after the visibility checks for the
      ;; entire page. Never resolve the children of unknown components.
      (dolist (ref refs)
        (if-let* ((image (workbench-slides--markdown-picture file ref)))
            (push image pictures)
          (omit "Image unavailable or outside the local preview limits")))
      (list (string-trim text) pictures notice))))

(defun workbench-slides--markdown-page (file text meta number start begin)
  "Build public slide NUMBER with source positions START and BEGIN."
  (let* ((layout (or (cdr (assoc "workbenchLayout" meta)) (cdr (assoc "layout" meta))))
         (heading (rx bos (+ "#") (+ blank) (group (+ nonl))))
         (raw (if (string-match heading text) (string-trim (substring text (match-end 0))) text))
         (code (workbench-slides--markdown-code raw))
         (diagram (member (car code) '("mermaid" "plantuml")))
         (static (cond
                  ((assoc "src" meta) (workbench-slides--markdown-static file "" meta))
                  (diagram (list (string-remove-suffix raw text) nil "Diagram requires Slidev"))
                  ;; Keep literal examples out of the image resolver.
                  ((or code (and (string-match-p
                                  (rx (or (seq bol (* blank) (or "```" "~~~"))
                                          (seq "`" (* (not (any "`\n"))) "!["))) raw)
                                 (not (string-match-p (rx (or "{{" (seq "<" alpha))) text))))
                   (list text))
                  (t (workbench-slides--markdown-static file text meta))))
         (public (car static))
         (pictures (nth 1 static))
         (notice (nth 2 static))
         (has-title (string-match heading public))
         (title (if has-title (string-trim (match-string 1 public))
                  (or (cdr (assoc "title" meta)) (cdr (assoc "name" meta))
                      (format "Slide %d" number))))
         (body (if has-title (string-trim (substring public (match-end 0))) public))
         (only (and (not (cdr pictures)) (string-empty-p body)
                    (not (and has-title (assoc "background" meta)))
                    (not (member layout '("image-left" "image-right"))) (car pictures)))
         (focus (and code (string-match (rx bos (*? nonl) "{" (group (+ (any digit ",-")))
                                             "}" (* blank) eol) body)
                     (match-string 1 body))))
    (when (or diagram (assoc "src" meta)) (setq code nil))
    (unless (member layout '(nil "default" "cover" "intro" "section" "center" "statement"
                              "end" "two-cols" "image" "image-left" "image-right"
                              "timeline" "trend" "fact" "full" "quote"))
      (setq notice (or notice "Custom layout simplified") layout "default"))
    (when (and notice (not file)) (user-error "Unsupported Slidev content in note preview"))
    (when (and notice (string-empty-p body) (not pictures))
      (setq body notice))
    (list :title (workbench-slides--markdown-prose title)
          :body (if only (file-name-nondirectory only) body)
          :code code :focus focus :image only :pictures (unless only pictures)
          :display-body (unless code (workbench-slides--markdown-prose body))
          :layout layout :art (cdr (assoc "workbenchArt" meta)) :notice notice
          :start start :begin (or begin start)
          :plain (and (not code) (string-match-p (rx bol (* blank) (or "```" "~~~")) body)))))

(provide 'workbench-slides-markdown-page)
;;; slides-markdown-page.el ends here
