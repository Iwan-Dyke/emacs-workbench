;;; knot-questions.el --- Guided native questions using KNOT's own engine -*- lexical-binding: t; -*-

(require 'workbench-knot-types
         (expand-file-name "knot-types" (file-name-directory (macroexp-file-name))))
(require 'workbench-knot-config
         (expand-file-name "knot-config" (file-name-directory (macroexp-file-name))))

(declare-function workbench-knot--active-p "knot-data")
(declare-function workbench-knot--get "knot-data")
(declare-function workbench-knot--pipe "knot-data")
(declare-function workbench-knot--relation "knot-data")
(declare-function workbench-knot--repage "knot-ui")
(defvar workbench-knot--role)

(defun workbench-knot--cancel-question (desk)
  (when-let* ((proc (workbench-knot--desk-job desk)))
    (setf (workbench-knot--desk-job desk) nil
          (workbench-knot--desk-stamp desk) nil)
    (when (process-live-p proc) (delete-process proc))))

(defun workbench-knot--answer-p (s desk answer)
  "Reject stale or foreign references before making a passage clickable."
  (and (hash-table-p answer)
       (equal (workbench-knot--desk-query desk) (gethash "spec" answer))
       (assoc (gethash "ask" answer) workbench-knot--presets)
       (or (stringp (gethash "sparql" answer))
           (and (natnump (gethash "total" answer)) (natnump (gethash "offset" answer))
                (if (gethash "heading" answer)
                    (cl-every (lambda (item) (and (stringp (gethash "name" item))
                                                  (stringp (gethash "spec" item))))
                              (gethash "choices" answer))
                  (and (and (natnump (gethash "width" answer)) (> (gethash "width" answer) 0))
                       (= (length (gethash "rows" answer))
                          (* (gethash "width" answer)
                             (min 12 (- (gethash "total" answer) (gethash "offset" answer)))))
                       (cl-every
                        (lambda (row)
                          (let* ((key (gethash "id" row))
                                 (edge (and key (workbench-knot--relation s key)))
                                 (pins (and edge (gethash "pins" edge))))
                            (and edge (stringp (gethash "verb" row)) (gethash "pins" row)
                                 (cl-every (lambda (n) (and (natnump n) (< n (length pins))))
                                           (gethash "pins" row)))))
                        (gethash "rows" answer))))))))

(defun workbench-knot--answer-key (desk)
  (list (workbench-knot--desk-query desk) (workbench-knot--desk-picker desk)
        (workbench-knot--desk-needle desk) (workbench-knot--desk-offset desk)))

(defun workbench-knot--use-answer (desk answer)
  "Keep twelve parameterised answer pages for this frame and snapshot only."
  (let ((key (workbench-knot--answer-key desk)))
    (setf (workbench-knot--desk-cache desk)
          (cons (cons key answer)
                (seq-take (assoc-delete-all key (workbench-knot--desk-cache desk)) 11))))
  (setf (workbench-knot--desk-answer desk) answer)
  (when (gethash "offset" answer)
    (setf (workbench-knot--desk-offset desk)
          (/ (gethash "offset" answer) (if (gethash "heading" answer) 20 12))))
  (when (equal "claims" (gethash "ask" answer))
    (setf (workbench-knot--desk-builder desk) (gethash "spec" answer))))

(defun workbench-knot--question-base (desk stamp)
  "Drop cached references when the model changes, even in a hidden tab."
  (unless (equal stamp (workbench-knot--desk-cache-stamp desk))
    ;; A hidden tab may skip a model that is subsequently reverted. Reset
    ;; the last request too, or returning to its old stamp skips the query.
    (setf (workbench-knot--desk-stamp desk) nil
          (workbench-knot--desk-problem desk) nil
          (workbench-knot--desk-cache desk) nil
          (workbench-knot--desk-cache-stamp desk) stamp
          (workbench-knot--desk-answer desk) nil)
    (workbench-knot--cancel-question desk)))

(defun workbench-knot--question-finish (s frame desk proc answer)
  (when (and (eq proc (workbench-knot--desk-job desk))
             (not (and (processp proc) (process-live-p proc))))
    (setf (workbench-knot--desk-job desk) nil)
    (when (and (workbench-knot--active-p s) (frame-live-p frame)
               (equal (workbench-knot--desk-stamp desk) (workbench-knot--get s "question_stamp")))
      (if (ignore-errors (workbench-knot--answer-p s desk answer))
          (workbench-knot--use-answer desk answer)
        (setf (workbench-knot--desk-problem desk)
              (or (and answer (gethash "error" answer)) "Invalid response or query timed out.")))
      (with-selected-frame frame (workbench-knot--repage s)))))

(defun workbench-knot--ensure-question (s desk &optional force)
  "Resolve a question against the very snapshot displayed in Library and Graph."
  (let ((stamp (workbench-knot--get s "question_stamp")) (frame (selected-frame)))
    (when (and stamp (or force (not (equal stamp (workbench-knot--desk-stamp desk)))))
      (workbench-knot--question-base desk stamp)
      (workbench-knot--cancel-question desk)
      (setf (workbench-knot--desk-stamp desk) stamp
            (workbench-knot--desk-answer desk) nil (workbench-knot--desk-problem desk) nil)
      (if-let* ((answer (cdr (assoc (workbench-knot--answer-key desk)
                                    (workbench-knot--desk-cache desk))))
                ((workbench-knot--answer-p s desk answer)))
          (workbench-knot--use-answer desk answer)
        (condition-case nil
            (let* ((node (workbench-knot--question-node))
                   (engines (workbench-knot--get s "engines"))
                   (script (expand-file-name "../../../tools/knot_questions.cjs" workbench-knot--directory))
                   (process-environment '("LANG=C.UTF-8")))
              (if (and node (stringp engines) (file-name-absolute-p engines) (not (file-remote-p engines)))
                  (let ((args (json-serialize
                               (list :version 1 :spec (workbench-knot--desk-query desk)
                                     :picker (workbench-knot--desk-picker desk)
                                     :search (workbench-knot--desk-needle desk)
                                     :page (workbench-knot--desk-offset desk))
                               :null-object nil)))
                    (workbench-knot--pipe
                     s (list node script engines)
                     (concat (substring args 0 -1) ",\"model\":" (workbench-knot--get s "question_input") "}")
                     (lambda (proc) (setf (workbench-knot--desk-job desk) proc))
                     (lambda (proc answer)
                       (workbench-knot--question-finish s frame desk proc answer))))
                (setf (workbench-knot--desk-problem desk)
                      "Questions needs Node and KNOT's viewer modules. Set workbench-knot-node-program.")))
          (error (setf (workbench-knot--desk-problem desk) "Could not start Questions.")))))))

(defun workbench-knot--sync-questions (s)
  ;; No background queries for other perspectives, readers or hidden tabs.
  (maphash
   (lambda (frame desk)
     (workbench-knot--question-base desk (workbench-knot--get s "question_stamp"))
     (when (and (frame-live-p frame) (eq 'questions (workbench-knot--desk-tab desk)))
       (with-selected-frame frame
         (when (seq-some (lambda (win)
                           (memq (buffer-local-value 'workbench-knot--role (window-buffer win))
                                 '(questions presets)))
                         (window-list nil 'no-minibuffer))
           (workbench-knot--ensure-question s desk)))))
   (workbench-knot--desks s)))

(provide 'workbench-knot-questions)
;;; knot-questions.el ends here
