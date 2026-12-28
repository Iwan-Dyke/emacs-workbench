;;; chiasmus-observe.el --- Observe one explicit, local Elisp action -*- lexical-binding: t; -*-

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

(defun workbench-graph-observe--source (symbol)
  "Only consider already loaded, named Lisp functions. Never resolve autoloads."
  (let ((fn (symbol-function symbol)))
    (when (and (not (symbolp fn)) (not (autoloadp fn)) (functionp fn)
               (not (subrp fn)) (not (macrop fn)))
      (when-let* ((path (symbol-file symbol 'defun))
                  ((file-name-absolute-p path)) ((not (file-remote-p path))))
        (let ((file (file-truename path)))
          (cond ((string-suffix-p ".el" file) file)
                ((and (string-suffix-p ".elc" file)
                      (not (file-newer-than-file-p (substring file 0 -1) file)))
                 (substring file 0 -1))))))))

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
                  (symbol (intern-soft name)) ((fboundp symbol)))
        (puthash symbol (if (gethash symbol unique) 'ambiguous node) unique)))
    (maphash
     (lambda (symbol node)
       (when-let* (((not (eq node 'ambiguous)))
                   (path (plist-get node :file))
                   (loaded (workbench-graph-observe--source symbol))
                   ((equal loaded (expand-file-name path root))))
         (unless (gethash path verified)
           (workbench-graph-observe-verify graph scope since path)
           (puthash path t verified))
         (puthash symbol node live))) unique)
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

(provide 'workbench-chiasmus-observe)
;;; chiasmus-observe.el ends here
