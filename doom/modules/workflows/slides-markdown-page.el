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

(defun workbench-slides--protect-code (text &optional unquote)
  "Mask fenced and inline examples so markup filters cannot read their images.
Each placeholder carries its own literal text. An identical character in
the source has no property and cannot refer to a removed example."
  (if (not (string-match-p (rx (or "`" "~~~")) text)) text
    (let (fence)
      (mapconcat
       (lambda (line)
         (cond
          (fence (when (string-match-p fence line) (setq fence nil))
                 (propertize "\ufffc" 'literal line))
          ((string-match (rx bos (* blank) (group (or (>= 3 "`") (>= 3 "~")))) line)
           (let ((marker (match-string 1 line)))
             (setq fence (concat "^[ \t]*" marker (substring marker 0 1) "*[ \t]*$")))
           (propertize "\ufffc" 'literal line))
          (t (replace-regexp-in-string
              (rx "`" (group (+ (not (any "`\n")))) "`")
              (lambda (s) (propertize "\ufffc" 'literal (if unquote (match-string 1 s) s)))
              line t t))))
       (split-string text "\n") "\n"))))

(defun workbench-slides--restore-code (text)
  (replace-regexp-in-string "\ufffc" (lambda (s) (or (get-text-property 0 'literal s) s)) text t t))

(defun workbench-slides--markdown-prose (text)
  "Keep readable labels from public TEXT, without resolving links."
  (let ((case-fold-search nil)
        (text (workbench-slides--protect-code text t)))
    (dolist (pair '(("&nbsp;" . " ") ("&lt;" . "<") ("&gt;" . ">")
                    ("&quot;" . "\"") ("&amp;" . "&")))
      (setq text (replace-regexp-in-string (car pair) (cdr pair) text t t)))
    (setq text (replace-regexp-in-string
                (rx "[" (group (+ (not (any "[]\n")))) "](" (* (not (any ")\n"))) ")")
                "\\1" text t))
    (dolist (marker '("**" "__" "~~"))
      (let ((m (regexp-quote marker)))
        (setq text (replace-regexp-in-string (concat m "\\(.+?\\)" m) "\\1" text t))))
    (workbench-slides--restore-code
     (replace-regexp-in-string
      (rx (group (or bol blank)) "*" (group (not (any " \n*")) (* (not (any "*\n")))) "*")
      "\\1\\2" text t))))

(defun workbench-slides--markdown-blocks (body)
  "Split mixed prose and fenced code into public rows for Canvas and the reader.
Treat the contents of each code example as literal, including Markdown syntax."
  (let (fence rows)
    (dolist (line (split-string body "\n"))
      (cond
       (fence (if (string-match-p fence line) (setq fence nil)
                (push (cons 'code line) rows)))
       ((string-match (rx bos (* blank) (group (or (>= 3 "`") (>= 3 "~")))
                          (* blank) (group (* (any alnum "+#._-")))) line)
        (let ((marker (match-string 1 line)) (language (match-string 2 line)))
          (setq fence (concat "^[ \t]*" marker (substring marker 0 1) "*[ \t]*$"))
          (unless (string-empty-p language) (push (cons 'label (upcase language)) rows))))
       ((string-blank-p line) (push '(gap . "") rows))
       ((string-match-p (rx bos (* blank) "::" (+ (any alnum "-_")) "::" (* blank) eos) line)
        (push '(gap . "") rows))
       (t
        (let* ((kind (cond ((string-match (rx bos (* blank) (+ "#") (+ blank)) line) 'heading)
                           ((string-match (rx bos (* blank) (any "*+-") (+ blank)) line) 'item)
                           ((string-match (rx bos (* blank) ">" (* blank)) line) 'quote)))
               (value (if kind (substring line (match-end 0)) line)))
          (push (cons (or kind 'text) (workbench-slides--markdown-prose value)) rows)))))
    (nreverse rows)))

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

(defun workbench-slides--layout-colours (suffix)
  "Read only opaque colour literals in a simple, slide-local layout rule.
SUFFIX begins at the first omitted element, outside notes and code."
  (let ((case-fold-search nil) bg fg)
    (when (and (< (length suffix) 16384)
               (string-match (rx bos (* blank) "<style" (? (+ blank) "scoped") (* blank) ">"
                                 (* space) ".slidev-layout" (* space) "{"
                                 (group (* (not (any "{}<>")))) "}") suffix))
      (dolist (entry (split-string (match-string 1 suffix) ";" t "[ \t\n]+"))
        (when (string-match (rx bos (group (or "background" "background-color" "color"))
                                (* space) ":" (* space) (group (+ (any alnum "#"))) eos) entry)
          (let ((key (match-string 1 entry)) (value (match-string 2 entry)))
            (when (string-match-p (rx bos (or "#" "white" "black")) value)
              (if (equal key "color") (setq fg (workbench-slides--solid value))
                (setq bg (workbench-slides--solid value))))))))
    (when bg (list :background bg :foreground fg))))

(defun workbench-slides--markdown-static (file text meta)
  "Return (PUBLIC-TEXT PICTURES NOTICE COLOURS) without evaluation.
An unsupported element is local to its slide. Never emit project source,
component attributes, paths or external URLs as substitutes for visuals."
  (let ((layout (cdr (assoc "layout" meta)))
        (art (or (cdr (assoc "image" meta))
                 (let ((bg (cdr (assoc "background" meta))))
                   (unless (workbench-slides--solid bg) bg))))
        refs pictures notice colours)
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
      ;; Never evaluate CSS, follow resources or read past a script/template.
      (when (string-match (rx bol (* blank) "<" (or "script" "style" "template") word-end) text)
        (let ((end (match-beginning 0)))
          (when (and file (< (- (length text) end) 16384))
            (setq colours (workbench-slides--layout-colours (substring text end))))
          (setq text (substring text 0 end)))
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
            text (replace-regexp-in-string
                  workbench-slides--markdown-wrapper
                  (lambda (tag) (cond ((member tag '("</div>" "</p>")) "\n")
                                     ((equal tag "<small>") "\t")
                                     (t ""))) text t t)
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
      (list (string-trim text) pictures notice colours))))

(defun workbench-slides--labelled-values (body)
  "Keep two or three complete value/label rows from static block markup."
  (let ((rows (workbench-slides--pairs
               body (rx bos (* blank) (group digit (* (any alnum ".:+%/-")))
                        (* " ") "\t" (* blank) (group (+ (not (any "\t\n")))) eos))))
    (and (<= 2 (length rows) 3) rows)))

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
                  (t (workbench-slides--markdown-static
                      file (workbench-slides--protect-code text) meta))))
         (public (workbench-slides--restore-code (car static)))
         (pictures (nth 1 static))
         (notice (nth 2 static))
         (colours (nth 3 static))
         ;; A small label or a reveal wrapper can precede the title. Do
         ;; not promote a commented line inside a code block to the title.
         (has-title (or (string-match heading public)
                        (and (not (string-match-p (rx bol (* blank) (or "```" "~~~")) public))
                             (string-match (rx bol "# " (group (+ nonl))) public))))
         (title (if has-title (string-trim (match-string 1 public))
                  (or (cdr (assoc "title" meta)) (cdr (assoc "name" meta))
                      (format "Slide %d" number))))
         (after (and has-title (match-end 0)))
         (lead (and (not pictures) has-title (> has-title 0)
                    (string-trim (substring public 0 has-title))))
         (caption (and lead (string-match-p (rx bos (** 1 72 (not (any "\n\t"))) eos) lead)
                       (replace-regexp-in-string (rx (+ blank)) " " (workbench-slides--markdown-prose lead))))
         (body (cond (caption (string-trim (substring public after)))
                     (has-title (string-trim (concat (substring public 0 has-title) (substring public after))))
                     (t public)))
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
          :markdown t :caption caption
          :figures (when (and (not code) (string-search "<small>" text))
                     (workbench-slides--labelled-values body))
          :background (or (workbench-slides--solid (cdr (assoc "background" meta)))
                          (plist-get colours :background)
                          (workbench-slides--solid (cdr (assoc "colorSchema" meta))))
          :foreground (plist-get colours :foreground)
          :display-body (unless code (workbench-slides--markdown-prose body))
          :layout layout :art (cdr (assoc "workbenchArt" meta)) :notice notice
          :start start :begin (or begin start)
          :blocks (when (and (not code) (not (equal layout "two-cols"))
                             (string-match-p (rx bol (* blank) (or "```" "~~~" ">" "::"
                                                                    (seq (+ "#") blank)
                                                                    (seq "*" blank))) body))
                    (workbench-slides--markdown-blocks body)))))

(provide 'workbench-slides-markdown-page)
;;; slides-markdown-page.el ends here
