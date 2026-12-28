;;; chiasmus-observe.el --- Explicit, local calls for a saved graph -*- lexical-binding: t; -*-

(require 'workbench-chiasmus-model
         (expand-file-name "chiasmus-model" (file-name-directory (macroexp-file-name))))
(require 'workbench-trace-source
         (expand-file-name "trace-source" (file-name-directory (macroexp-file-name))))
(declare-function +workspace-current "ext:workspaces")

(defvar workbench-graph-observe--active nil "Dynamically bound during one synchronous observation.")

(defun workbench-graph-observe-verify (graph scope since path)
  "Verify PATH against the current profile and the exact text parsed for GRAPH."
  (let* ((expected (plist-get (workbench-graph-find graph path) :hash))
         (name (and expected (workbench-trace-source-file scope path since))))
    (unless (and name
                 (with-temp-buffer
                   (set-buffer-multibyte nil)
                   (insert-file-contents-literally name nil 0 2000001)
                   ;; The adapter's UTF-8 decoder strips one leading BOM.
                   (goto-char (point-min))
                   (when (looking-at-p "\357\273\277") (forward-char 3))
                   (equal expected (secure-hash 'sha256 (current-buffer) (point) (point-max)))))
      (user-error "Recording does not match saved code. Refresh with r"))
    name))

(defun workbench-graph-observe--source (path)
  "Return the canonical saved source for a local Lisp load-history PATH."
  (when (and (stringp path) (file-name-absolute-p path) (not (file-remote-p path)))
    (let ((file (file-truename path)))
      (cond ((string-suffix-p ".el" file) file)
            ((and (string-suffix-p ".elc" file)
                  (not (file-newer-than-file-p (substring file 0 -1) file)))
             (substring file 0 -1))))))

(defun workbench-graph-observe--loaded (wanted)
  "Resolve WANTED in one pass of `load-history', newest definition first.
Only explicit defun entries can supply a source. A later redefinition in a
different checkout must shadow any older match. Never load an autoload."
  (let ((result (make-hash-table :test 'eq)))
    (dolist (record load-history)
      (let (source)
        (dolist (entry (cdr record))
          (cond
           ((eq (car-safe entry) 'defun)
            (let* ((symbol (cdr entry)) (node (gethash symbol wanted)))
              (when node
                (remhash symbol wanted)
                (unless (eq node 'ambiguous)
                  (unless source
                    (setq source (or (workbench-graph-observe--source (car record)) 'unknown)))
                  (puthash symbol (cons source node) result)))))
           ((eq (car-safe entry) 'define-symbol-props)
            (dolist (symbol (alist-get 'defun (cdr entry))) (remhash symbol wanted)))))))
    result))

(defun workbench-graph-observe-targets (graph scope since)
  "Return the exact loaded Elisp definitions from this scoped snapshot.
A different checkout, duplicate, alias, macro or unloaded file is ineligible."
  (unless (workbench-trace-source-root-p scope) (user-error "Reopen the project in its original profile"))
  (let ((unique (make-hash-table :test 'eq)) (live (make-hash-table :test 'eq))
        (verified (make-hash-table :test 'equal)) (root (workbench-context--scope-root scope)))
    (seq-doseq (node (workbench-graph-nodes graph))
      (when-let* (((memq (plist-get node :kind) '(entry definition)))
                  ((string-suffix-p ".el" (plist-get node :file)))
                  (name (plist-get node :name))
                  ((not (string-prefix-p "workbench-graph-observe-" name)))
                  (symbol (intern-soft name)) (fn (symbol-function symbol))
                  ((not (symbolp fn))) ((not (autoloadp fn))) ((functionp fn))
                  ((not (subrp fn))) ((not (macrop fn))))
        (puthash symbol (if (gethash symbol unique) 'ambiguous node) unique)))
    (maphash
     (lambda (symbol pair)
       (when-let* ((node (cdr pair)) (path (plist-get node :file))
                   ((equal (car pair) (expand-file-name path root))))
         (unless (gethash path verified)
           (workbench-graph-observe-verify graph scope since path)
           (puthash path t verified))
         (puthash symbol node live))) (workbench-graph-observe--loaded unique))
    (when (zerop (hash-table-count live))
      (user-error "No matching loaded Elisp in this map. Use o f for a saved run"))
    live))

(defun workbench-graph-observe--caller (target sources)
  "Find the immediate named caller of TARGET, never an arbitrary ancestor.
Backtrace frames also contain arguments. Read only the evaluated flag and
function slot, discarding the frame immediately even for an indirect call.
Advising the caller itself puts its original function object on the stack.
Match that exact identity in SOURCES. Never step past an unknown closure."
  (cl-loop for depth from 1 to 32
           for frame = (backtrace-frame depth target) while frame
           for fn = (cadr frame)
           when (and (car frame) (not (memq fn '(funcall apply))))
           return (gethash fn sources)))

(defun workbench-graph-observe--owner (scope policy)
  (and (eq (selected-frame) (workbench-context--scope-frame scope))
       (equal policy workbench-context-exclude-regexp)
       (workbench-context--profile-p scope)
       (eq (+workspace-current) (workbench-context--scope-workspace scope))))

(defun workbench-graph-observe-action (live scope action)
  "Return distinct caller and callee pairs seen during ACTION.
LIVE is a symbol-to-node table from `workbench-graph-observe-targets'.
Never install an idle recorder. Remove probes even after quit or failure."
  (when workbench-graph-observe--active (user-error "Observation already running"))
  (let ((thread (current-thread)) (seen (make-hash-table :test 'equal))
        (sources (copy-hash-table live)) (workbench-graph-observe--active 'setup)
        (policy workbench-context-exclude-regexp) probes)
    (unless (workbench-graph-observe--owner scope policy)
      (user-error "Return to the original Chiasmus workspace"))
    (maphash (lambda (symbol node)
               (let ((fn (symbol-function symbol)))
                 ;; A shared function object has no unique source identity.
                 (puthash fn (if (gethash fn sources) 'ambiguous node) sources)))
             live)
    (unwind-protect
        (progn
          (maphash
           (lambda (symbol node)
             (let ((probe
                    (lambda (&rest _)
                      (when (and (eq workbench-graph-observe--active t)
                                 (eq thread (current-thread)))
                        ;; Avoid recursion through the profile/workspace checks.
                        (let ((workbench-graph-observe--active 'checking))
                          (when-let* ((from (workbench-graph-observe--caller symbol sources))
                                      ((not (eq from node))) ((not (eq from 'ambiguous)))
                                      ((workbench-graph-observe--owner scope policy)))
                            (puthash (cons (plist-get from :id) (plist-get node :id))
                                     (cons from node) seen)))))))
               (push (cons symbol probe) probes)
               (advice-add symbol :before probe)))
           live)
          (let ((workbench-graph-observe--active t))
            (funcall action)))
      (let ((inhibit-quit t))
        (dolist (pair probes) (advice-remove (car pair) (cdr pair)))))
    (hash-table-values seen)))

(defun workbench-graph-observe-run (graph scope since live action)
  "Observe ACTION once. Recheck the owner and files before returning a view."
  (let ((policy workbench-context-exclude-regexp)
        (pairs (workbench-graph-observe-action live scope action))
        (verified (make-hash-table :test 'equal)))
    (unless (and (workbench-graph-observe--owner scope policy)
                 (workbench-trace-source-root-p scope))
      (user-error "The project changed. Recording discarded"))
    (unless pairs (user-error "No calls between mapped functions observed. Map unchanged"))
    (pcase-dolist (`(,from . ,to) pairs)
      (dolist (node (list from to))
        (let ((path (plist-get node :file)))
          (unless (gethash path verified)
            (workbench-graph-observe-verify graph scope since path)
            (puthash path t verified)))))
    (workbench-graph-observed graph pairs 'emacs)))

(defun workbench-graph-observe--read (file)
  "Read one explicit local JSON FILE without visiting it or running modes."
  (unless (and (not (file-remote-p file)) (string-suffix-p ".json" file)
               (not (file-symlink-p file)) (file-regular-p file)
               (< (file-attribute-size (file-attributes file)) 2000000))
    (user-error "Choose a regular local .json recording under 2 MB"))
  (condition-case nil
      (with-temp-buffer
        (set-buffer-multibyte nil)
        (insert-file-contents-literally file nil 0 2000000)
        (when (< (buffer-size) 2000000)
          (json-parse-string (decode-coding-string (buffer-string) 'utf-8)
                             :object-type 'hash-table :array-type 'array)))
    (error nil)))

(defun workbench-graph-observe-import (graph scope since file)
  "Import a trusted run FILE. Resolve all endpoints exactly or discard the run.
IDs are local to the recording, never shared with a scan. Only a mapped file
can be rechecked on disk. A report cannot introduce a new source path."
  (unless (workbench-trace-source-root-p scope) (user-error "Reopen the original project"))
  (let ((run (workbench-graph-observe--read file))
        (lookup (make-hash-table :test 'equal)) (paths (make-hash-table :test 'equal))
        (seen (make-hash-table :test 'equal)) pairs)
    (cl-labels ((check (valid)
                  (unless valid (user-error "Invalid recording or wrong map. Check scope and refresh with r")))
                (index (items i)
                  (check (and (natnump i) (< i (length items)))) (aref items i)))
      (check (and (hash-table-p run) (equal (gethash "kind" run) "chiasmus-run")
                  (eq (gethash "version" run) 1)))
      (let ((files (gethash "files" run)) (nodes (gethash "nodes" run)) (edges (gethash "edges" run)))
        (check (and (vectorp files) (<= 1 (length files) 400)
                    (vectorp nodes) (<= 2 (length nodes) (length (workbench-graph-nodes graph)))
                    (vectorp edges) (<= 1 (length edges) 100000)))
        (seq-doseq (row files)
          (check (and (vectorp row) (= 2 (length row)) (stringp (aref row 0)) (stringp (aref row 1))))
          (let* ((path (aref row 0)) (item (workbench-graph-find graph path)))
            (check (and (not (gethash path paths)) (equal (plist-get item :hash) (aref row 1))))
            (puthash path t paths)
            (workbench-graph-observe-verify graph scope since path)
            (dolist (node (workbench-graph-members graph item))
              (when (memq (plist-get node :kind) '(entry definition test))
                (let ((key (list path (plist-get node :line) (plist-get node :name))))
                  (puthash key (if (gethash key lookup) 'ambiguous node) lookup))))))
        (dotimes (i (length nodes))
          (let ((row (aref nodes i)))
            (check (and (vectorp row) (= 3 (length row)) (natnump (aref row 1)) (stringp (aref row 2))))
            (let* ((key (list (aref (index files (aref row 0)) 0) (aref row 1) (aref row 2)))
                   (node (gethash key lookup)))
              (check (consp node))
              (remhash key lookup)
              (aset nodes i node))))
        (seq-doseq (row edges)
          (check (and (vectorp row) (= 2 (length row))))
          (let ((a (index nodes (aref row 0))) (b (index nodes (aref row 1))))
            (check (not (eq a b)))
            (unless (gethash row seen)
              (puthash row t seen)
              (push (cons a b) pairs)))))
      (workbench-graph-observed graph (nreverse pairs) 'import))))

(provide 'workbench-chiasmus-observe)
;;; chiasmus-observe.el ends here
