;;; workflows/delivery-tasks.el --- Open Task projection -*- lexical-binding: t; -*-

;; Jira Tasks have an independent, workflow-wide limit. Never infer a
;; relationship from a display name, a supporting allocation or a subtask.
(require 'cl-lib)
(require 'seq)
(defvar workbench-jira-project)
(declare-function workbench-jira-valid-key-p "../tools/jira")
(declare-function workbench-delivery--rows "delivery-data")
(declare-function workbench-delivery--same-status-version-p "delivery-data")
(declare-function workbench-delivery--distinct "delivery-model")
(declare-function workbench-delivery--issue "delivery-model")
(declare-function workbench-delivery--known-p "delivery-model")
(declare-function workbench-delivery--keys "delivery-model")
(declare-function workbench-delivery--pace-label "delivery-pace")

(defun workbench-delivery--task-p (issue)
  "Recognise only an exact Jira Task in the current project."
  (and (equal (plist-get issue :type) "Task")
       (workbench-jira-valid-key-p (plist-get issue :key))
       (or (not workbench-jira-project)
           (string-prefix-p (concat workbench-jira-project "-") (plist-get issue :key)))))

(defun workbench-delivery--task-count (tasks planned)
  "Count active TASKS including explicit local starts in PLANNED once."
  (cl-count-if (lambda (i)
                 (and (workbench-delivery--task-p i)
                      (or (eq (plist-get i :state) 'active)
                          (and (eq (plist-get i :state) 'next)
                               (member (plist-get i :key) planned)))))
               (workbench-delivery--distinct tasks)))

(defun workbench-delivery--task-rank (issue)
  "Sort ISSUE by urgency with the oldest first within a group."
  (let ((pace (plist-get issue :pace)))
    (pcase (plist-get pace :band)
      ('violation 0)
      ('unknown 1)
      (_ (if (eq (plist-get issue :state) 'active) 2 3)))))

(defun workbench-delivery--task-map (rows data index)
  "Allocate open Tasks to ROWS once by explicit planning, parent, then owner.
Read DATA via INDEX. Never claim a Task under an unrelated project or
take a member's assigned Task away from a different Feature. Return
a team summary including unallocated Tasks. Only ROWS is modified."
  (let ((owners (make-hash-table :test 'equal))
        (parents (make-hash-table :test 'equal))
        (planned (make-hash-table :test 'equal))
        (assigned (workbench-delivery--rows data :assigned))
        (families (plist-get (plist-get data :families) :rows))
        (known (and (workbench-delivery--known-p data :tasks)
                    (not (eq (plist-get (plist-get data :families) :state) 'partial))
                    (not (memq :assigned (plist-get data :failures)))
                    (not (memq :tasks (plist-get data :limited)))))
        all outside unknown violations excess)
    (dolist (row rows)
      (let ((feature (plist-get row :feature)))
        (dolist (person (plist-get row :members))
          (puthash (plist-get person :id) row owners))
        (dolist (key (plist-get (plist-get row :flow) :items))
          (puthash key row planned))
        (dolist (key (append (plist-get row :feature-keys)
                             (workbench-delivery--keys
                              (append (plist-get row :items) (plist-get feature :doing)
                                      (plist-get feature :done) (plist-get feature :left)
                                      (plist-get feature :unknown)))))
          (puthash key row parents))))
    ;; A Task under another direct child (for example a Bug) still belongs
    ;; to the Feature. An explicit local start on that parent takes priority.
    (dolist (item families)
      (when-let* ((owner (gethash (plist-get item :parent) parents)))
        (puthash (plist-get item :key) owner parents)))
    ;; Even if the open-Task search failed, retain verified active work from
    ;; other reads. In this case every count is only a lower bound.
    (dolist (raw (workbench-delivery--distinct
                  (append (workbench-delivery--rows data :tasks)
                          families
                          (cl-loop for r in rows append (copy-sequence (plist-get r :items)))
                          (cl-loop for i in (append (workbench-delivery--rows data :wip)
                                                    (workbench-delivery--rows data :next))
                                   for detail = (cdr (assoc (plist-get i :key) (plist-get data :evidence)))
                                   when (workbench-delivery--task-p detail) collect detail)
                          assigned)))
      (when (workbench-delivery--task-p raw)
        (let* ((key (plist-get raw :key))
               (issue (workbench-delivery--issue data key index))
               (parent (plist-get issue :parent))
               (held (seq-find (lambda (i) (workbench-delivery--same-status-version-p issue i))
                               assigned))
               (account (or (plist-get issue :account-id) (plist-get held :account-id)))
               (row (or (gethash key planned) (gethash parent planned) (gethash parent parents)
                        (and (not parent) account (gethash (concat "jira:" account) owners)))))
          (cond
           ((or (not (workbench-delivery--task-p issue)) (eq (plist-get issue :state) 'unknown))
            (setq known nil))
           ((not (eq (plist-get issue :state) 'done))
            (push issue all)
            (pcase (plist-get (plist-get issue :pace) :band)
              ('violation (push issue violations))
              ('unknown (push issue unknown)))
            (if row (push issue (plist-get row :tasks)) (push issue outside)))))))
    (dolist (row rows)
      (let* ((tasks (seq-sort-by #'workbench-delivery--task-rank #'< (nreverse (plist-get row :tasks))))
             (count (workbench-delivery--task-count tasks (plist-get (plist-get row :flow) :items)))
             (complete (and known (not (eq (plist-get row :state) 'unknown)))))
        (setf (plist-get row :tasks) tasks
              (plist-get row :tasks-known) complete
              (plist-get row :task-count) count
              (plist-get row :task-excess) (> count 1))
        (when (> count 1) (push row excess))))
    (list :tasks (nreverse all) :unallocated-tasks (nreverse outside)
          :task-uncertain (not known) :task-unknown (nreverse unknown)
          :task-violations (nreverse violations) :task-exceptions (nreverse excess))))

(defun workbench-delivery--task-total (row &optional short)
  "Show active Task capacity in ROW with optional SHORT formatting."
  (let ((n (or (plist-get row :task-count) 0)))
    (format "Tasks %s/1%s"
            (if (plist-get row :tasks-known) n (if (> n 0) (format "%d+" n) "?"))
            (cond (short "") ((> n 1) " · Over limit")
                  ((not (plist-get row :tasks-known)) " · Incomplete")
                  (t "")))))

(defun workbench-delivery--task-summary (row &optional compact)
  "Give ROW a single Task line, retaining both warnings when COMPACT."
  (let* ((tasks (plist-get row :tasks))
         (violations (cl-count-if (lambda (i) (eq (plist-get (plist-get i :pace) :band) 'violation))
                                  tasks))
         (first (plist-get (car tasks) :pace))
         (count (workbench-delivery--task-total row compact)))
    (concat count
            (cond ((> violations 0) (format "   ·   %d over 1d" violations))
                  ((and compact (plist-get row :task-excess)) "   ·   Over limit")
                  ((not (plist-get row :tasks-known)) (when compact "   ·   Incomplete"))
                  (first (concat "   ·   " (workbench-delivery--pace-label first t)))))))

(defun workbench-delivery--task-alert (row)
  "Name the first exception and the remaining open Tasks of ROW."
  (let* ((tasks (plist-get row :tasks)) (first (car tasks)))
    (when (or first (not (plist-get row :tasks-known)))
      (string-join
       (delq nil
             (list (workbench-delivery--task-total row)
                   (plist-get first :key)
                   (workbench-delivery--pace-label (plist-get first :pace) t)
                   (when (cdr tasks) (format "+%d more" (length (cdr tasks))))))
       "   "))))

(provide 'workbench-delivery-tasks)
;;; delivery-tasks.el ends here
