;;; workflows/slides-markdown.el --- A data-only Slidev reader -*- lexical-binding: t; -*-

;; Read the saved Markdown directly. No Node, YAML evaluation, includes, Vue
;; components, mode hooks or external resources. For a web project with its
;; own theme and runtime, open a trusted Slidev PNG export instead.
(require 'cl-lib)
(require 'subr-x)
(unless (featurep 'workbench-slides-content) (load! "slides-content"))
(declare-function workbench-slides--picture "slides-content")

(defun workbench-slides--export-needed ()
  (user-error "This Slidev deck needs a PNG export. Open the exported folder with o"))

(defun workbench-slides--markdown-meta (terminator)
  "Read flat slide options up to TERMINATOR, leaving point after it.
Ignore unrelated settings. Never return a raw YAML block as slide content."
  (let (meta)
    (while (and (not (eobp)) (not (looking-at-p terminator)))
      (let ((line (buffer-substring-no-properties (point) (line-end-position))))
        (cond
         ((string-match-p (rx bos (* blank) (or "#" eos)) line))
         ((string-match (rx bos (group (+ (any alnum "_-"))) ":" (* blank) (group (* nonl))) line)
          (let ((key (match-string 1 line)) (value (string-trim (match-string 2 line))))
            (when (member key '("hide" "disabled" "src" "layout" "title" "name"
                                "workbenchArt" "workbenchLayout" "image" "background"))
              (cond
               ((member key '("hide" "disabled"))
                ;; A quoted "false" is a nonempty string in Slidev.
                (unless (string-match-p (rx bos "false" (or eos (seq (+ blank) "#"))) value)
                  (push '("skip" . t) meta)))
               (t
                (if (string-match (rx bos (group (any "'\"")) (group (*? nonl))
                                      (backref 1) (* blank) (? "#" (* nonl)) eos) value)
                    (setq value (match-string 2 value))
                  (setq value (replace-regexp-in-string (rx (+ blank) "#" (* nonl) eos) "" value)))
                (push (cons key value) meta))))))
         ;; Skip nested options and multiline descriptions. Ambiguous
         ;; visibility settings and complex YAML require the actual exporter.
         ((and (string-match-p (rx bos blank) line)
               (not (string-match-p (rx bos (+ blank) (or "hide" "disabled" "src") ":") line))))
         (t (workbench-slides--export-needed))))
      (forward-line 1))
    (when (eobp) (user-error "Unclosed Slidev metadata. Leave a blank line after a plain ---"))
    (forward-line 1)
    meta))

(defun workbench-slides--markdown-strip (line hidden)
  "Return (PUBLIC-TEXT . INSIDE-COMMENT) for LINE starting in state HIDDEN.
Consume comment delimiters before interpreting any following separators."
  (let ((from 0) parts)
    (while (string-match (if hidden "-->" "<!--") line from)
      (unless hidden (push (substring line from (match-beginning 0)) parts))
      (setq from (match-end 0) hidden (not hidden)))
    (unless hidden (push (substring line from) parts))
    (cons (apply #'concat (nreverse parts)) hidden)))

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
          (when (member language '("mermaid" "plantuml")) (workbench-slides--export-needed))
          (cons (if (string-empty-p language) "text" language) code))))))

(defun workbench-slides--markdown-prose (text)
  "Remove paired inline code and strong delimiters from public TEXT."
  (dolist (marker '("`" "**"))
    (let ((m (regexp-quote marker)))
      (setq text (replace-regexp-in-string (concat m "\\(.+?\\)" m) "\\1" text t))))
  text)

(defun workbench-slides--markdown-page (file text meta number start begin)
  "Build public slide NUMBER with source positions START and BEGIN."
  (let* ((heading (string-match (rx bos (1+ "#") (+ blank) (group (+ nonl))) text))
         (title (if heading (string-trim (match-string 1 text))
                  (or (cdr (assoc "title" meta)) (cdr (assoc "name" meta))
                      (format "Slide %d" number))))
         (body (if heading (string-trim (substring text (match-end 0))) text))
         (code (workbench-slides--markdown-code body))
         (focus (and code (string-match (rx bos (*? (not (any "\n"))) "{"
                                             (group (+ (any digit ",-"))) "}" (* blank) eol) body)
                     (match-string 1 body)))
         (picture (cond ((and (string-empty-p body) (assoc "image" meta))
                         (cdr (assoc "image" meta)))
                        ((string-match (rx bos "![" (* (not (any "[]\n"))) "]("
                                           (group (+ (not (any "()\n")))) ")" eos) body)
                         (match-string 1 body))))
         (layout (or (cdr (assoc "workbenchLayout" meta)) (cdr (assoc "layout" meta)))))
    (when (or (assoc "src" meta) (assoc "background" meta)
              (and (not picture) (or (assoc "image" meta) (equal layout "image")))
              (and (not picture) (not code)
                   (string-match-p (rx (or "{{" "<<<" "!["
                                           (seq bol (* blank) (or "hide" "disabled" "src") ":")
                                           (seq "<" (? "/") alpha (* (not (any ">\n"))) ">")))
                                   text))
              (and layout (not (member layout '("default" "cover" "intro" "section"
                                                "center" "statement" "end" "two-cols"
                                                "image" "timeline" "trend")))))
      (workbench-slides--export-needed))
    (list :title (workbench-slides--markdown-prose title)
          :body (if (and picture (string-empty-p body)) picture body)
          :code code :focus focus :image (and picture (workbench-slides--picture file picture))
          :display-body (unless code (workbench-slides--markdown-prose body))
          :layout layout :art (cdr (assoc "workbenchArt" meta)) :start start :begin (or begin start)
          :plain (and (not code) (string-match-p (rx bol (* blank) (or "```" "~~~")) body)))))

(defun workbench-slides--read-markdown (file &optional text)
  "Parse Slidev FILE or fileless TEXT, omitting notes and disabled pages."
  (with-temp-buffer
    (if file (insert-file-contents file) (insert text))
    (goto-char (point-min))
    (when (eq (char-after) #xfeff) (forward-char 1))
    (let ((start (point)) (number 0) meta begin fence hidden lines pages title art)
      (cl-labels
          ((finish ()
             (let ((text (string-trim (mapconcat #'identity (nreverse lines) "\n"))))
               (unless (assoc "skip" meta)
                 (when (zerop number)
                   (setq title (cdr (assoc "title" meta))
                         art (cdr (assoc "workbenchArt" meta))))
                 (when (or (not (string-empty-p text)) (assoc "src" meta) (assoc "image" meta)
                           (assoc "background" meta))
                   (push (workbench-slides--markdown-page file text meta (cl-incf number) start begin)
                         pages))))
             (setq lines nil meta nil begin nil))
           (emit (s pos)
             (unless (or begin (string-blank-p s)) (setq begin pos))
             (push s lines)))
        (while (not (eobp))
          (let* ((pos (point))
                 (line (buffer-substring-no-properties pos (line-end-position))))
            (forward-line 1)
            (cond
             (fence
              (emit line pos)
              (when (string-match-p fence line) (setq fence nil)))
             ((and (not hidden) (string-match-p (rx bos (>= 3 "-") (* blank) eos) line))
              (finish)
              (setq start pos)
              (when (and (not (string-prefix-p "----" line))
                         (not (looking-at-p (rx (* blank) (or eol "<!--"))))
                         ;; Also accept straight Markdown with a heading just
                         ;; after the divider. A YAML comment before a key
                         ;; still belongs to metadata.
                         (not (and (looking-at-p (rx (+ "#") blank))
                                   (save-excursion
                                     (while (looking-at-p "#") (forward-line 1))
                                     (not (looking-at-p (rx (+ (any alnum "_-")) ":")))))))
                (setq meta (workbench-slides--markdown-meta (rx "---" (* blank) eol)))))
             ((and (not hidden) (not begin)
                   (string-match-p (rx bos "```" (or "yaml" "yml") (* blank) eos) line))
              (setq meta (append (workbench-slides--markdown-meta (rx "```" (* blank) eol)) meta)))
             ((and (not hidden)
                   (string-match (rx bos (* blank) (group (or (>= 3 "`") (>= 3 "~")))) line))
              (let ((opening (match-string 1 line)))
                (setq fence (concat "^[ \t]*" opening (substring opening 0 1) "*[ \t]*$")))
              (emit line pos))
             (t (pcase-let ((`(,public . ,inside) (workbench-slides--markdown-strip line hidden)))
                  (setq hidden inside)
                  (emit public pos))))))
        (when (or fence hidden) (user-error "Unclosed code fence or speaker note in Slidev deck"))
        (finish))
      (unless pages (user-error "No visible Markdown slides in this deck"))
      (list :file file :title (or title (and file (file-name-base file))) :art art
            :slides (vconcat (nreverse pages))))))

(provide 'workbench-slides-markdown)
;;; slides-markdown.el ends here
