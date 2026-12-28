;;; chiasmus-source.el --- Read a bounded slice of a saved definition -*- lexical-binding: t; -*-

(require 'workbench-chiasmus-model
         (expand-file-name "chiasmus-model" (file-name-directory (macroexp-file-name))))
(require 'workbench-trace-source
         (expand-file-name "trace-source" (file-name-directory (macroexp-file-name))))

(defun workbench-graph-insert-source (graph scope since path &optional require-hash)
  "Insert only the saved PATH authorised for SCOPE and GRAPH since SINCE.
Call in a fresh temporary buffer.  Verify the literal bytes before decoding
anything.  REQUIRE-HASH rejects old snapshots without file digests."
  (let* ((entry (workbench-graph-find graph path))
         (expected (plist-get entry :hash))
         (name (and (eq (plist-get entry :kind) 'file)
                    (or expected (not require-hash))
                    (workbench-trace-source-file scope path since))))
    (unless name (user-error "No saved source in this map. Refresh with r"))
    (set-buffer-multibyte nil)
    (insert-file-contents-literally name nil 0 2000001)
    (goto-char (point-min))
    ;; The adapter's UTF-8 decoder strips one leading BOM.
    (when (looking-at-p "\357\273\277") (delete-char 3))
    (when (or (> (buffer-size) 2000000)
              (and expected (not (equal expected (secure-hash 'sha256 (current-buffer))))))
      (user-error "Map does not match saved code. Refresh with r"))
    name))

(defun workbench-graph-source--excerpt (graph item)
  "Bound an unverified span by the next definition, EOF or 40 lines."
  (let* ((file (workbench-graph-find graph (plist-get item :file)))
         (line (plist-get item :line))
         (next (seq-find (lambda (n) (> (plist-get n :line) line))
                         (workbench-graph-members graph file))))
    (save-excursion
      (let ((start (point)))
        (forward-line (if next (min 40 (- (plist-get next :line) line)) 40))
        (count-lines start (point))))))

(defun workbench-graph-source--line ()
  "Decode one display line without running file handlers or major modes."
  (let* ((end (line-end-position)) (stop (min end (+ (point) 8192)))
         (raw (decode-coding-string (buffer-substring-no-properties (point) stop) 'utf-8-unix))
         (text (string-replace "\t" "    " (string-remove-suffix "\r" raw))))
    (concat (replace-regexp-in-string "[[:cntrl:]\u202a-\u202e\u2066-\u2069]" " " text)
            (when (< stop end) "…"))))

(defun workbench-graph-source-slice (graph scope since item size &optional row column)
  "Return only ITEM's visible saved lines, clipped to SIZE (rows . columns).
ROW and COLUMN are relative to the definition.  No visited buffer, local
variables, language mode, subprocess or editor edits participate in a peek."
  (condition-case nil
      (with-temp-buffer
        (workbench-graph-insert-source graph scope since (plist-get item :file))
        (let ((line (plist-get item :line)) (end (plist-get item :end)))
          (workbench-trace--line line)
          (let* ((count (if (zerop end) (workbench-graph-source--excerpt graph item)
                          (1+ (- end line))))
                 (top (max 0 (min (or row 0) (- count (car size)))))
                 (n (min (car size) (- count top)))
                 (width 0) lines)
            (forward-line top)
            (dotimes (_ n)
              (when (eobp) (error "Incomplete saved definition"))
              (let ((text (workbench-graph-source--line)))
                (setq width (max width (string-width text)))
                (push text lines))
              (forward-line 1))
            (let ((left (max 0 (min (or column 0) (- width (cdr size))))))
              (list :row top :col left :total count :excerpt (zerop end) :first (+ line top)
                    :lines (mapcar (lambda (s)
                                     (truncate-string-to-width s (+ left (cdr size)) left nil "…"))
                                   (nreverse lines)))))))
    (error nil)))

(provide 'workbench-chiasmus-source)
;;; chiasmus-source.el ends here
