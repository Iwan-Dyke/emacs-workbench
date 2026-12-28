;;; delivery-test-helper.el --- Synthetic PACE profile, plan and tickets -*- lexical-binding: t; -*-

(require 'test-helper)
(workbench-test-load-module "modules/tools/jira")
(workbench-test-load-module "modules/tools/canvas-draw")
(workbench-test-load-module "modules/workflows/repos-data")
(workbench-test-load-module "modules/workflows/command-centre")
(load (expand-file-name "test/fixtures/delivery-plan.el" workbench-test-root) nil t)

(defmacro test-delivery--work (&rest body)
  "Run BODY in a private work scope without a real Jira identity."
  (declare (indent 0))
  `(workbench-test-with-temp-dir root
     (let ((workbench/profile "work")
           (workbench/command-centre-view 'delivery)
           (workbench-jira-project "WB")
           (workbench-jira-team-id "team")
           (workbench-jira-user "test@example.invalid")
           (workbench-jira-status-wip "In Progress")
           (workbench-jira-status-next "Next")
           (workbench-jira-status-backlog "Backlog")
           (workbench-jira-status-done "Done")
           (workbench-delivery-state-directory root)
           (workbench-delivery-default-limit 1)
           (workbench-delivery-fields nil)
           (workbench-cc--data nil))
       ,@body)))

(defun test-delivery--read (text)
  (json-parse-string text :object-type 'hash-table :array-type 'array :null-object nil))

(defun test-delivery--snapshot (&rest entries)
  "Return a complete synthetic response with optional overriding ENTRIES."
  (append entries (list :wip nil :backlog nil :next nil :done nil :due nil :recent nil
                        :yesterday nil :assigned nil :board-wip-count 0 :tickets nil :checked (float-time))))

(defun test-flow--story (key status &optional parent)
  "Produce a prepared synthetic Story with KEY, STATUS and PARENT."
  (list :key key :parent (or parent "WB-10") :status status :type "Story"
        :summary key :assignee "Unaffected" :comment-state 'empty
        :evidence '(:value "Fewer errors" :acceptance "Reconcile every row")))

(defun test-flow--data (&rest children)
  "Project CHILDREN under one active Feature with a valid synthetic queue."
  (let* ((feature '(:key "WB-10" :type "Feature" :status "In Progress"))
         (rows (cons feature children)))
    (list :families (list :state 'complete :rows rows)
          :evidence (mapcar (lambda (i) (cons (plist-get i :key) i)) rows)
          :wip (seq-filter (lambda (i) (equal (plist-get i :status) "In Progress")) rows)
          :next (seq-filter #'workbench-delivery--todo-p rows)
          :yesterday nil :assigned nil :checked (float-time))))

(defmacro test-flow--scenario (&rest forms)
  "Evaluate FORMS with a disposable two-person workflow and three Stories."
  (declare (indent 0))
  `(workbench-test-with-temp-dir root
     (let* ((workbench/profile "work") (workbench-jira-project "WB")
            (workbench-jira-status-wip "In Progress") (workbench-delivery-state-directory root)
            (workbench-delivery--plan (workbench-test-delivery-plan))
            (workbench-delivery--selected "A") (workbench-delivery--token nil)
            (workbench-cc--data
             (test-flow--data (test-flow--story "WB-101" "In Progress")
                              (test-flow--story "WB-110" "To Do")
                              (test-flow--story "WB-111" "To Do")))
            (workbench-delivery--model nil))
       (setf (plist-get workbench-delivery--plan :flows)
             (list (car (plist-get workbench-delivery--plan :flows)))
             (plist-get workbench-delivery--plan :people)
             (seq-take (plist-get workbench-delivery--plan :people) 2))
       (cl-labels ((refresh-model ()
                     (setq workbench-delivery--model
                           (workbench-delivery--model workbench-delivery--plan workbench-cc--data))))
         (refresh-model)
         ,@forms))))

(defun test-flow--task (key parent &optional status)
  "Construct synthetic open Task KEY under PARENT using STATUS."
  (list :key key :parent parent :type "Task" :status (or status "In Progress")
        :created "2020-01-08T04:00:00Z" :updated "2020-01-08T05:00:00Z"
        :summary "Validate a sample" :assignee "Mina" :comment-state 'empty))

(provide 'delivery-test-helper)

;;; delivery-test-helper.el ends here
