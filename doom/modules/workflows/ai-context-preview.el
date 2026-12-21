;;; workflows/ai-context-preview.el -*- lexical-binding: t; -*-

;; Render only the snapshot supplied by the sharing workflow. Switching
;; between the summary and JSON never re-reads the editor or changes access.
(require 'json)
(require 'seq)
(require 'subr-x)

(defvar-local workbench-context--preview-data nil)
(defvar-local workbench-context--raw nil)

(defun workbench-context--preview-buffer (&optional frame)
  "Return the live preview owned by FRAME, defaulting to the selected frame."
  (let ((buffer (frame-parameter frame 'workbench-context-preview)))
    (and (buffer-live-p buffer)
         (eq (buffer-local-value 'major-mode buffer) 'workbench-ai-preview-mode)
         buffer)))

(defun workbench-context--discard-preview (frame)
  "Discard only FRAME's private snapshot, even when sharing was never enabled."
  (when (frame-live-p frame)
    (when-let* ((buffer (workbench-context--preview-buffer frame)))
      (kill-buffer buffer))
    (set-frame-parameter frame 'workbench-context-preview nil)))

(defun workbench-context--require-preview ()
  "Keep preview-only commands safe when invoked from M-x in another window."
  (unless (and (eq (current-buffer) (workbench-context--preview-buffer))
               (eq (current-buffer) (window-buffer)))
    (user-error "Use this command in the AI preview opened with SPC a v")))

(defun workbench/quit-ai-preview ()
  "Close the preview and discard its copy of the source."
  (interactive)
  (workbench-context--require-preview)
  (quit-window t))

(defun workbench-context--insert-summary (view)
  "Present the excerpt and cached diagnostics in VIEW for human inspection."
  (let* ((editor (plist-get view :editor))
         (point (plist-get editor :point))
         (excerpt (plist-get editor :excerpt))
         (diagnostics (plist-get editor :diagnostics)))
    (insert (propertize (plist-get editor :path) 'face 'bold)
            (format "  L%d C%d" (plist-get point :line) (plist-get point :column))
            (if (eq t (plist-get editor :modified)) (propertize "  unsaved" 'face 'warning) "")
            "\n")
    (insert (propertize (capitalize (plist-get excerpt :kind)) 'face 'font-lock-keyword-face)
            (format " from line %d" (plist-get (plist-get excerpt :start) :line))
            (if (eq (plist-get excerpt :truncated) t) "  (partial)" "")
            (format "  ·  %s / %s" (plist-get view :profile) (plist-get view :project))
            (if (equal (plist-get view :scope) "./") "" (concat "/" (plist-get view :scope)))
            "\n\n"
            (plist-get excerpt :text) "\n")
    (when (length> (plist-get diagnostics :items) 0)
      (insert (propertize "\nCached diagnostics\n" 'face 'bold))
      (seq-doseq (item (plist-get diagnostics :items))
        (insert (format "L%s  %s  %s\n" (plist-get (plist-get item :at) :line)
                        (plist-get item :severity) (plist-get item :message)))))
    (when (length> (plist-get view :otherWindows) 0)
      (insert (propertize "\nOther visible files\n" 'face 'bold))
      (seq-doseq (other (plist-get view :otherWindows))
        (insert (plist-get other :path)
                (if (eq t (plist-get other :modified)) "  unsaved" "") "\n")))))

(defun workbench-context--render-preview ()
  (let ((inhibit-read-only t))
    (erase-buffer)
    (if workbench-context--raw
        (progn
          ;; json-serialize may return unibyte UTF-8. Insert characters instead.
          (json-insert workbench-context--preview-data)
          (json-pretty-print-buffer))
      (workbench-context--insert-summary workbench-context--preview-data))
    (goto-char (point-min))
    (setq-local header-line-format
                (format " AI snapshot  ·  TAB show %s  ·  q close"
                        (if workbench-context--raw "summary" "JSON")))))

(defun workbench/toggle-ai-preview-json ()
  "Switch between the readable snapshot and its JSON without querying again."
  (interactive)
  (workbench-context--require-preview)
  (setq workbench-context--raw (not workbench-context--raw))
  (workbench-context--render-preview))

(define-derived-mode workbench-ai-preview-mode special-mode "AI preview"
  "Inspect one editor snapshot without enabling context sharing."
  (buffer-disable-undo)
  (setq-local truncate-lines nil truncate-partial-width-windows nil))

(define-key workbench-ai-preview-mode-map "q" #'workbench/quit-ai-preview)
(define-key workbench-ai-preview-mode-map (kbd "TAB") #'workbench/toggle-ai-preview-json)
(define-key workbench-ai-preview-mode-map [tab] #'workbench/toggle-ai-preview-json)
(after! evil
  (evil-set-initial-state 'workbench-ai-preview-mode 'normal)
  (evil-define-key 'normal workbench-ai-preview-mode-map
    "q" #'workbench/quit-ai-preview
    (kbd "TAB") #'workbench/toggle-ai-preview-json
    [tab] #'workbench/toggle-ai-preview-json))

(defun workbench-context--show-preview (view)
  "Show VIEW in the selected frame, reusing only its own preview."
  (let ((buffer (or (workbench-context--preview-buffer)
                    (generate-new-buffer "*AI context preview*"))))
    (set-frame-parameter nil 'workbench-context-preview buffer)
    (with-current-buffer buffer
      (workbench-ai-preview-mode)
      (setq workbench-context--preview-data view)
      (workbench-context--render-preview))
    (pop-to-buffer buffer
                   '((display-buffer-in-side-window) (side . bottom) (window-height . 0.4)))))
