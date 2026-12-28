;;; test-delivery-model.el --- Workflow ownership, assignments and daily outcomes -*- lexical-binding: t; -*-

(require 'delivery-test-helper)

(ert-deftest delivery/assigned-stories-follow-the-account-id-and-show-work-without-a-feature ()
  (test-delivery--work
    (let* ((workbench-jira-status-wip "In Progress")
           (members '((:id "jira:acc-1" :name "Mina") (:id "jira:acc-2" :name "Mina")
                      (:id "local:x" :name "Ivo")))
           (feature '(:key "WB-10" :doing ((:key "WB-2"))))
           (data (test-delivery--snapshot
                  :assigned (list (list :key "WB-1" :status "To Do" :parent "WB-10" :account-id "acc-1")
                                  (list :key "WB-2" :status "In Progress" :account-id "acc-1")
                                  (list :key "WB-4" :status "To Do" :account-id "acc-1")
                                  (list :key "WB-3" :status "To Do" :parent "WB-99" :account-id "acc-2"))))
           (people (workbench-delivery--assigned-people members feature (workbench-delivery--assignments data)))
           (row (list :assigned people)))
      ;; Two people share a display name. Only the account ID separates them.
      (should (equal '("WB-2" "WB-1" "WB-4") (mapcar (lambda (s) (plist-get s :key))
                                                     (plist-get (nth 0 people) :stories))))
      (should (equal "not under this Feature"
                     (plist-get (nth 2 (plist-get (nth 0 people) :stories)) :note)))
      (should (equal '("WB-3") (mapcar (lambda (s) (plist-get s :key))
                                       (plist-get (nth 1 people) :stories))))
      ;; WB-2 is a Story of the Feature. WB-1 names it as parent. Neither is tagged.
      (should (equal '(nil nil) (mapcar (lambda (s) (plist-get s :note))
                                        (seq-take (plist-get (nth 0 people) :stories) 2))))
      (should (equal "Feature WB-99" (plist-get (car (plist-get (nth 1 people) :stories)) :note)))
      ;; A name-only member is never matched to a Jira account.
      (should-not (plist-get (nth 2 people) :linked))
      (should-not (plist-get (nth 2 people) :stories))
      (should (string-match-p "WB-2, WB-1  \\+1" (workbench-delivery--assigned-summary row)))
      (should (string-match-p "Ivo  link a Jira account" (workbench-delivery--assigned-summary row)))
      ;; A failed read says so, and never reports nobody.
      (let* ((bad (plist-put (copy-sequence data) :assigned '(:error "x")))
             (failed (workbench-delivery--assigned-people
                      members feature (workbench-delivery--assignments bad))))
        (should (equal "Assigned Stories unavailable"
                       (workbench-delivery--assigned-summary (list :assigned failed))))))))

(ert-deftest delivery/inline-tickets-include-the-plan-and-jira-assignment-only-once ()
  (test-delivery--work
    (let* ((data (test-delivery--snapshot
                  :assigned '((:key "WB-1" :type "Story" :status "In Progress" :summary "A"
                               :account-id "one" :assignee "Mina")
                              (:key "WB-9" :type "Feature" :status "In Progress" :account-id "one"))
                  :families '(:state complete :rows ((:key "WB-9" :type "Feature" :status "In Progress")))
                  :wip '((:key "WB-1" :type "Story" :status "In Progress")
                         (:key "WB-5" :type "Task" :status "In Progress"))
                  :tasks nil))
           (plan (workbench-delivery--change (workbench-delivery--empty-plan) 'create "A" "Flow"))
           (plan (workbench-delivery--change plan 'register "jira:one" "Mina"))
           (plan (workbench-delivery--change plan 'move "jira:one" "A"))
           (plan (workbench-delivery--change plan 'start "A" "WB-5"))
           (model (workbench-delivery--model plan data))
           (row (car (plist-get model :rows)))
           (layout (workbench-delivery--rows-layout '(1440 800 1 100) model "A" nil nil "WB-5")))
      (should (= 2 (workbench-delivery--assigned-count row)))
      (should (string-match-p "·   2 active" (workbench-delivery--wip-label row)))
      (should-not (string-match-p "active" (workbench-delivery--wip-label
                                            (list :flow '(:limit 1) :wip 0 :state 'empty))))
      (should (equal '("WB-1" "WB-5") (workbench-delivery--keys (plist-get row :tickets))))
      (should (equal "Mina" (plist-get (car (plist-get row :tickets)) :assignee)))
      (should (plist-get (car (plist-get row :tickets)) :also-assigned))
      (should-not (plist-get (cadr (plist-get row :tickets)) :also-assigned))
      (should (assoc '("A" . "WB-1") (plist-get layout :hits)))
      (should (assoc '("A" . "WB-5") (plist-get layout :hits)))
      (should-not (assoc '("A" . "WB-9") (plist-get layout :hits))))))

(defun test-delivery--history (&rest entries)
  "Build a Jira search reply from ENTRIES of (KEY ACCOUNT RESOLVED)."
  (test-delivery--read
   (format "{\"isLast\":true,\"issues\":[%s]}"
           (mapconcat (lambda (e)
                        (format "{\"key\":\"%s\",\"fields\":{\"summary\":\"S %s\",\"resolutiondate\":\"%s\",
                                 \"assignee\":{\"accountId\":\"%s\",\"displayName\":\"N %s\"}}}"
                                (nth 0 e) (nth 0 e) (nth 2 e) (nth 1 e) (nth 1 e)))
                      entries ","))))

(ert-deftest delivery/working-days-without-a-delivery-skip-weekends ()
  (let ((workbench-delivery-time-zone "UTC") (workbench-delivery-count-weekends nil))
    ;; Friday 18 Dec 2026 to Monday 21 Dec is one working day. To Wednesday is three.
    (should (= 0 (workbench-delivery--days-without "2026-12-18" "2026-12-18")))
    (should (= 1 (workbench-delivery--days-without "2026-12-18" "2026-12-21")))
    (should (= 3 (workbench-delivery--days-without "2026-12-18" "2026-12-23")))
    (should (= 1 (workbench-delivery--days-without "2026-12-17" "2026-12-18")))
    (let ((workbench-delivery-count-weekends t))
      (should (= 5 (workbench-delivery--days-without "2026-12-18" "2026-12-23"))))))

(ert-deftest delivery/yesterday-uses-distinct-issues-and-linking-uses-only-account-ids ()
  (test-delivery--work
    (let* ((workbench-delivery-time-zone "UTC") (workbench-delivery-count-weekends nil)
           (workbench-jira-status-wip "In Progress")
           (checked (float-time (date-to-time "2026-12-23T09:00:00+0000")))
           (members '((:id "jira:acc-1" :name "Mina") (:id "jira:acc-2" :name "Ivo")
                      (:id "local:x" :name "Pia")))
           (rows (workbench-delivery--history-rows
                  (test-delivery--history
                   ;; Two issues linked to Mina resolved yesterday and one to Ivo on Friday.
                   '("WB-1" "acc-1" "2026-12-22T10:00:00.000+0000")
                   '("WB-2" "acc-1" "2026-12-22T15:30:00.000+0000")
                   '("WB-3" "acc-2" "2026-12-18T09:00:00.000+0000")
                   ;; Someone outside this workflow with the same display name never counts.
                   '("WB-4" "acc-9" "2026-12-22T11:00:00.000+0000"))))
           (data (list :assigned nil :checked checked :history (list :rows rows :fetched checked)))
           (people (workbench-delivery--assigned-people members nil (workbench-delivery--assignments data)))
           (row (list :assigned people
                      :delivered (workbench-delivery--delivery-state members data))))
      (should (= 4 (length rows)))
      (should (equal "No active Jira assignment    ·    WB-2 resolved 2026-12-22"
                     (workbench-delivery--person-context (nth 0 people))))
      (should (equal "No active Jira assignment    ·    WB-3 resolved 2026-12-18"
                     (workbench-delivery--person-context (nth 1 people))))
      (should-not (plist-get (nth 1 people) :delivered))
      (should (equal "Link a Jira account" (workbench-delivery--person-context (nth 2 people))))
      ;; Yesterday includes all recorded resolutions linked to the workflow's accounts.
      (should (equal '("WB-1" "WB-2")
                     (mapcar (lambda (r) (plist-get r :key))
                             (sort (copy-sequence (plist-get (plist-get row :delivered) :yesterday))
                                   (lambda (a b) (string< (plist-get a :key) (plist-get b :key)))))))
      (should (equal "2 issues resolved yesterday" (workbench-delivery--delivery-summary row)))
      ;; Without a resolution yesterday, show a dated reference at workflow level.
      (let* ((quiet (list :checked checked
                          :history (list :rows (seq-filter (lambda (r) (equal "acc-2" (plist-get r :account-id)))
                                                           rows)
                                         :fetched checked)))
             (qrow (list :assigned (workbench-delivery--assigned-people members nil (workbench-delivery--assignments quiet))
                         :delivered (workbench-delivery--delivery-state members quiet))))
        (should (equal "WB-3 resolved 3 working days ago"
                       (workbench-delivery--delivery-summary qrow))))
      ;; An unreadable history says so and never reports a clean record.
      (let* ((bad (list :checked checked :history '(:error network)))
             (brow (list :delivered (workbench-delivery--delivery-state members bad))))
        (should (equal "Delivery history unavailable" (workbench-delivery--delivery-summary brow))))
      ;; Nobody linked to Jira: ask for accounts, count nothing.
      (should (string-match-p "Link Jira accounts"
                              (workbench-delivery--delivery-summary
                               (list :delivered (workbench-delivery--delivery-state
                                                 '((:id "local:x")) data))))))))

(ert-deftest delivery/history-request-uses-only-exact-account-ids ()
  (let ((workbench-jira-project "WB") url)
    (cl-letf (((symbol-function 'workbench-delivery--api-get)
               (lambda (_job resource callback) (setq url resource) (funcall callback 'ok))))
      (workbench-delivery--api-history '("712020:abc" "bad id\" OR 1=1") #'ignore)
      (let ((jql (url-unhex-string url)))
        (should (string-match-p "assignee in (\"712020:abc\")" jql))
        (should-not (string-match-p "OR 1=1" jql))
        (should (string-match-p "resolved >= startOfDay" jql)))
      (let (reply)
        (workbench-delivery--api-history nil (lambda (r) (setq reply r)))
        (should (eq reply 'configuration))))))

(ert-deftest delivery/a-feature-held-by-someone-in-the-workflow-is-its-feature ()
  (test-delivery--work
    (let* ((workbench-jira-status-wip "In Progress")
           (workbench-delivery-feature-types '("Feature"))
           ;; Workflow C starts without a Feature linked by hand.
           (plan (workbench-delivery--change (workbench-test-delivery-plan) 'feature "C" nil))
           (held (lambda (&rest stories)
                   (test-delivery--snapshot :assigned stories)))
           (feature-of (lambda (data id)
                         (workbench-delivery--by-id
                          (plist-get (workbench-delivery--model plan data) :rows) id))))
      ;; Workflow C has Jules (jira:six). Jules holds Feature WB-70 and C has no Feature.
      (let ((row (funcall feature-of
                          (funcall held (list :key "WB-70" :type "Feature" :status "In Progress"
                                              :summary "Held" :account-id "six"))
                          "C")))
        (should (equal '("WB-70") (plist-get row :feature-keys)))
        (should (equal "WB-70" (plist-get (plist-get row :feature) :key)))
        (should (equal "Jules" (plist-get (plist-get row :feature) :source)))
        (should-not (plist-get row :feature-warning))
        ;; Work under the held Feature is not tagged as outside it.
        (should-not (plist-get row :mismatch)))
      ;; Two held Features are an exception that carries both and a warning.
      (let ((row (funcall feature-of
                          (funcall held
                                   (list :key "WB-70" :type "Feature" :status "In Progress" :account-id "six")
                                   (list :key "WB-71" :type "Feature" :status "In Progress" :account-id "six"))
                          "C")))
        (should (equal '("WB-70" "WB-71") (plist-get row :feature-keys)))
        (should (plist-get row :feature-warning))
        (should (plist-get (plist-get row :feature) :multiple))
        (should (equal '("WB-70" "WB-71") (plist-get (plist-get row :feature) :keys)))
        (should (= 2 (length (plist-get row :feature-objects)))))
      ;; A Feature linked by hand stays, and a different held one makes it an exception.
      (let ((row (funcall feature-of
                          (funcall held (list :key "WB-99" :type "Feature" :status "In Progress"
                                              :account-id "one"))
                          "A")))
        (should (equal '("WB-10" "WB-99") (plist-get row :feature-keys)))
        (should (plist-get row :feature-warning)))
      ;; The same Feature held and linked by hand is one Feature, not an exception.
      (let ((row (funcall feature-of
                          (funcall held (list :key "WB-10" :type "Feature" :status "In Progress"
                                              :account-id "one"))
                          "A")))
        (should (equal '("WB-10") (plist-get row :feature-keys)))
        (should-not (plist-get row :feature-warning)))
      ;; A Feature another workflow links by hand belongs to that workflow only.
      (let ((row (funcall feature-of
                          (funcall held (list :key "WB-10" :type "Feature" :status "In Progress"
                                              :account-id "six"))
                          "C")))
        (should-not (member "WB-10" (plist-get row :feature-keys))))
      (should-not (plist-get
                   (funcall feature-of
                            (funcall held '(:key "WB-invalid" :type "Feature" :status "In Progress"
                                             :account-id "six")) "C")
                   :feature-keys))
      ;; A Story is never taken for a Feature. Nobody holding one means no Feature.
      (let ((row (funcall feature-of
                          (funcall held (list :key "WB-5" :type "Story" :status "In Progress"
                                              :account-id "six"))
                          "C")))
        (should-not (plist-get row :feature-keys))
        (should-not (plist-get row :feature))))))

(ert-deftest delivery/distinct-preserves-first-record-and-source-order ()
  (let* ((first '(:key "WB-1" :summary "First"))
         (second '(:key "WB-2"))
         (rows (list first second '(:key "WB-1" :summary "Later"))))
    (should (equal (list first second) (workbench-delivery--distinct rows)))
    (should (= (length rows) 3))))

(ert-deftest delivery/one-assignment-pass-per-workflow-and-history-index-per-snapshot ()
  (test-delivery--work
    (let* ((plan (workbench-delivery--change (workbench-test-delivery-plan) 'feature "B" nil))
           (start (copy-tree plan))
           (held (symbol-function 'workbench-delivery--held-features))
           (latest (symbol-function 'workbench-delivery--latest-resolutions))
           (scans 0) (indexes 0)
           (data (test-delivery--snapshot
                  :assigned '((:key "WB-11" :type "Feature" :status "In Progress" :account-id "one"))
                  :next '((:key "WB-4" :parent "WB-11" :status "Next")
                          (:key "WB-105" :status "Next")
                          (:key "WB-5" :status "Next") (:key "WB-5" :status "Next" :summary "Later"))))
           (original (copy-tree data)))
      (cl-letf (((symbol-function 'workbench-delivery--held-features)
                 (lambda (&rest args) (cl-incf scans) (apply held args)))
                ((symbol-function 'workbench-delivery--latest-resolutions)
                 (lambda (snapshot) (cl-incf indexes) (funcall latest snapshot))))
        (cl-flet ((choices ()
                    (let* ((rows (plist-get (workbench-delivery--model plan data) :rows))
                           (row (workbench-delivery--by-id rows "B")))
                      (workbench-delivery--keys (plist-get row :candidates)))))
          (should (equal '("WB-5") (choices)))
          (should (= scans 3))
          (should (= indexes 1))
          (should (equal data original))
          (should (equal plan start))
          ;; No retained claim when the next read no longer assigns the Feature.
          (setq data (plist-put data :assigned nil))
          (should (equal '("WB-4" "WB-5") (choices)))
          (should (= indexes 2)))))))

(ert-deftest delivery/page-navigation-never-touches-the-resolution-history ()
  ;; The return stack and the delivery history once shared a name, so going back wiped it.
  (should-not (eq 'workbench-delivery--history 'workbench-delivery--resolutions))
  (with-temp-buffer
    (let ((workbench-delivery--resolutions (list :rows '((:key "WB-1")) :fetched 1))
          (workbench-delivery--history nil)
          (workbench-delivery--page 'overview)
          (workbench-delivery--selected "A") (workbench-delivery--target nil)
          (workbench-delivery--ticket nil) (workbench-delivery--model nil) (workbench-delivery--new-page nil)
          (workbench-delivery--canvas nil) (workbench-cc--data nil))
      (cl-letf (((symbol-function 'workbench-delivery-render) #'ignore)
                ((symbol-function 'workbench-delivery--request-detail) #'ignore)
                ((symbol-function 'workbench-delivery--cancel-detail) #'ignore))
        (workbench-delivery--goto 'tasks)
        (should (equal '((:key "WB-1")) (plist-get workbench-delivery--resolutions :rows)))
        (workbench-delivery-back)
        (workbench-delivery-overview)
        (should (equal '((:key "WB-1")) (plist-get workbench-delivery--resolutions :rows)))
        (should (eq 'overview workbench-delivery--page))))))

(ert-deftest delivery/the-lead-is-listed-before-the-other-people ()
  (test-delivery--work
    (let* ((plan (workbench-test-delivery-plan))
           (names (lambda (p id field) (mapcar (lambda (m) (plist-get m :name))
                                               (workbench-delivery--members p id field)))))
      ;; Workflow A has Mina (lead) then Ivo. Make Ivo the lead and he moves up.
      (should (equal '("Mina" "Ivo") (funcall names plan "A" :home)))
      (let ((swapped (workbench-delivery--change plan 'lead "A" "jira:two")))
        (should (equal '("Ivo" "Mina") (funcall names swapped "A" :home)))
        (should (string-match-p "\\`Ivo (lead), Mina"
                                (workbench-delivery--people-label
                                 (list :flow (workbench-delivery--flow swapped "A")
                                       :members (workbench-delivery--members swapped "A" :home))))))
      ;; With no lead the plan order stays. Supporting people are never reordered.
      (let ((none (workbench-delivery--change plan 'lead "A" nil)))
        (should (equal '("Mina" "Ivo") (funcall names none "A" :home)))))))

(defun test-delivery--families (&rest keys)
  "Return a complete Stories read in which each of KEYS is a Feature with no children."
  (list :state 'complete
        :rows (mapcar (lambda (key) (list :key key :type "Feature" :summary (concat "T " key))) keys)))

(defun test-delivery--held (&rest entries)
  "Return synthetic assigned Features from ENTRIES of (KEY ACCOUNT STATUS)."
  (cl-loop for (key account status) in entries
           collect (list :key key :account-id account :status status :type "Feature"
                         :summary (concat "T " key))))

(ert-deftest delivery/only-features-in-progress-in-this-project-count ()
  (test-delivery--work
    (let* ((workbench-jira-status-wip "In Progress")
           (workbench-delivery-feature-types '("Feature"))
           (plan (workbench-delivery--change (workbench-test-delivery-plan) 'feature "C" nil))
           (feature-of (lambda (held id &rest families)
                         (workbench-delivery--by-id
                          (plist-get (workbench-delivery--model
                                      plan (plist-put (apply #'test-delivery--snapshot
                                                             (list :families (apply #'test-delivery--families families)))
                                                      :assigned held))
                                     :rows)
                          id)))
           (read (lambda (&rest entries)
                   (apply #'test-delivery--held entries))))
      ;; Jules (account six) has Features in Backlog and To Do, one in another project and
      ;; one In Progress here. Only the one in progress here counts.
      (let ((row (funcall feature-of
                          (funcall read '("WB-70" "six" "Backlog") '("WB-71" "six" "To Do")
                                   '("OTH-9" "six" "In Progress") '("WB-72" "six" "In Progress"))
                          "C" "WB-72")))
        (should (equal '("WB-72") (plist-get row :feature-keys)))
        (should-not (plist-get row :feature-warning))
        (should (equal "T WB-72" (plist-get (plist-get row :feature) :summary))))
      ;; Two people in one workflow each work on one: together that is two Features.
      (let ((row (funcall feature-of
                          (funcall read '("WB-80" "one" "In Progress") '("WB-81" "two" "In Progress")
                                   '("WB-82" "two" "To Do"))
                          "A" "WB-10" "WB-80" "WB-81")))
        (should (equal '("WB-10" "WB-80" "WB-81") (plist-get row :feature-keys)))
        (should (plist-get row :feature-warning)))
      ;; Exactly one Feature across the group is not a warning, and nobody else's counts.
      (let ((row (funcall feature-of (funcall read '("WB-90" "six" "In Progress") '("WB-91" "nine" "In Progress"))
                          "C" "WB-90")))
        (should (equal '("WB-90") (plist-get row :feature-keys)))
        (should-not (plist-get row :feature-warning)))
      ;; Only another project's Feature, or only idle ones, means no Feature at all.
      (let ((row (funcall feature-of (funcall read '("OTH-9" "six" "In Progress") '("WB-70" "six" "Backlog")) "C")))
        (should-not (plist-get row :feature-keys))
        (should-not (plist-get row :feature)))
      ;; Without the read, active work still links a Feature so nothing vanishes offline.
      (let* ((data (test-delivery--snapshot
                    :families (test-delivery--families "WB-70")
                    :assigned (list (list :key "WB-70" :type "Feature" :status "In Progress" :account-id "six")
                                    (list :key "OTH-1" :type "Feature" :status "In Progress" :account-id "six"))))
             (row (workbench-delivery--by-id
                   (plist-get (workbench-delivery--model plan data) :rows) "C")))
        (should (equal '("WB-70") (plist-get row :feature-keys))))
      ;; The headline count tells you how many workflows need attention.
      (let ((model (workbench-delivery--model
                    plan (plist-put (test-delivery--snapshot
                                     :families (test-delivery--families "WB-70" "WB-71"))
                                    :assigned (funcall read '("WB-70" "six" "In Progress") '("WB-71" "six" "In Progress"))))))
        (should (= 1 (plist-get model :feature-exceptions)))))))

(ert-deftest delivery/the-assigned-feature-read-asks-only-for-exact-accounts ()
  (let ((workbench-jira-project "WB") (workbench-delivery-feature-types '("Feature")) url)
    (cl-letf (((symbol-function 'workbench-delivery--api-get)
               (lambda (_job resource callback) (setq url resource) (funcall callback 'ok))))
      (workbench-delivery--api-assigned '("712020:abc" "bad id\" OR 1=1") #'ignore)
      (let ((jql (url-unhex-string url)))
        (should (string-match-p "assignee in (\"712020:abc\")" jql))
        (should (string-match-p "assignee,issuetype,parent,updated,statuscategorychangedate,subtasks" jql))
        (should (string-match-p "statusCategory = \"In Progress\"" jql))
        (should-not (string-match-p "OR 1=1" jql))
        ;; The project read covers both active Features and assigned Stories.
        (should (string-match-p "project = WB " jql)))
      (let (reply)
        (workbench-delivery--api-assigned nil (lambda (r) (setq reply r)))
        (should (eq reply 'configuration))))))

(ert-deftest delivery/a-weekend-does-not-turn-a-friday-resolution-into-todays-work ()
  (let* ((workbench-delivery-time-zone "Pacific/Kiritimati")
         (workbench-delivery-count-weekends nil)
         (friday (workbench-delivery--time "2026-12-18T09:00:00+1400"))
         (sunday (workbench-delivery--time "2026-12-20T10:00:00+1400"))
         (record (list :key "WB-1" :account-id "test" :time friday))
         (history (list :fetched friday :rows (list record record))))
    (cl-flet ((label (now)
                (let ((state (workbench-delivery--delivery-state
                              '((:id "jira:test")) (list :checked now :history history))))
                  (workbench-delivery--delivery-summary (list :delivered state)))))
      (should (equal "WB-1 resolved today" (label friday)))
      (should (equal "1 issue resolved yesterday" (label (+ friday 86400))))
      (should (equal "WB-1 resolved 2026-12-18" (label sunday)))
      (should (equal "WB-1 resolved 1 working day ago" (label (+ sunday 86400))))
      (setf (plist-get history :limited) t)
      (should (equal "Partial resolution history" (label sunday))))))

(ert-deftest delivery/a-feature-in-progress-is-the-workflows-one-item ()
  (test-delivery--work
    (let* ((workbench-jira-status-wip "In Progress")
           (workbench-delivery-feature-types '("Feature"))
           (plan (workbench-delivery--change
                  (workbench-delivery--change (workbench-test-delivery-plan) 'feature "C" nil)
                  'create "Z" "Zed"))
           (plan (workbench-delivery--change plan 'move "jira:six" "Z"))
           (wip (lambda (&rest features)
                  (let* ((held (apply #'test-delivery--held features))
                         (model (workbench-delivery--model
                                 plan (plist-put (test-delivery--snapshot
                                                  :families (test-delivery--families "WB-70" "WB-71"))
                                                 :assigned held)))
                         (row (workbench-delivery--by-id (plist-get model :rows) "Z")))
                    row))))
      ;; One Feature in progress reads 1/1. One still in To Do or Backlog reads 0/1.
      (let ((row (funcall wip '("WB-70" "six" "In Progress") '("WB-71" "six" "To Do"))))
        (should (= 1 (plist-get row :wip)))
        (should (equal "1/1" (workbench-delivery--row-wip row)))
        (should (eq 'active (plist-get row :state)))
        ;; The card names the Feature it is working on, not "unavailable".
        (should (equal "T WB-70" (workbench-delivery--outcome row))))
      (let ((row (funcall wip '("WB-70" "six" "Backlog"))))
        (should (equal "0/1" (workbench-delivery--row-wip row)))
        (should (eq 'empty (plist-get row :state))))
      ;; Two in progress is over the limit of one, which is the exception you want flagged.
      (let ((row (funcall wip '("WB-70" "six" "In Progress") '("WB-71" "six" "In Progress"))))
        (should (equal "2/1" (workbench-delivery--row-wip row)))
        (should (string-match-p "\\+1 more" (workbench-delivery--outcome row)))
        (should (> (plist-get row :wip) (plist-get (plist-get row :flow) :limit))))
      ;; All consumers, including the start gate, see one Feature slot.
      (let ((row (funcall wip '("WB-70" "six" "In Progress"))))
        (should (= 1 (plist-get row :wip)))
        (should (zerop (plist-get row :story-count))))
      ;; The team total includes it, and the workflow counts as active.
      (let* ((held (test-delivery--held '("WB-70" "six" "In Progress")))
             (model (workbench-delivery--model
                                 plan (plist-put (test-delivery--snapshot
                                                  :families (test-delivery--families "WB-70" "WB-71"))
                                                 :assigned held))))
        (should (>= (plist-get model :wip) 1))
        (should (>= (plist-get model :active) 1))))))

(ert-deftest delivery/changed-parent-does-not-reserve-the-same-story-twice ()
  (test-delivery--work
    (let* ((plan (workbench-test-delivery-plan))
           (data (test-delivery--snapshot
                  :families '(:state complete
                              :rows ((:key "WB-10" :type "Feature")
                                     (:key "WB-20" :type "Feature")
                                     (:key "WB-30" :type "Feature")
                                     (:key "WB-101" :type "Story" :parent "WB-20" :status "In Progress")))
                  :wip '((:key "WB-101") (:key "WB-102")) :done '((:key "WB-103"))))
           (model (workbench-delivery--model plan data))
           (a (car (plist-get model :rows)))
           (b (cadr (plist-get model :rows))))
      (should (= 2 (plist-get model :wip)))
      (should (plist-get a :mismatch))
      (should (equal '("WB-101") (plist-get b :conflict)))
      (should (equal "?/1" (workbench-delivery--row-wip b)))
      (should (equal "Check allocation" (workbench-delivery--row-label b)))
      (should-not (plist-get model :outside-count))
      (should (equal plan (workbench-test-delivery-plan))))))

(ert-deftest delivery/a-completion-only-appears-in-the-done-branch ()
  (test-delivery--work
    (let* ((plan (workbench-test-delivery-plan))
           (data (test-delivery--snapshot
                  :yesterday '((:key "WB-103"))
                  :families '(:state complete
                              :rows ((:key "WB-30" :type "Feature")
                                     (:key "WB-103" :parent "WB-30" :type "Story" :status "Done")
                                     (:key "WB-105" :parent "WB-30" :type "Story" :status "To Do")))))
           (row (nth 2 (plist-get (workbench-delivery--model plan data) :rows)))
           (branch (workbench-delivery--branch row)))
      (should (equal "0/1" (workbench-delivery--row-wip row)))
      (should (equal '("WB-103") (workbench-delivery--keys (cdr (assoc "Done" branch)))))
      (should-not (cdr (assoc "In progress" branch)))
      (should (equal '("WB-105") (workbench-delivery--keys (cdr (assoc "Next" branch)))))
      (setf (plist-get data :next) '(:error "offline"))
      (should-not (cdr (assoc "Next" (workbench-delivery--branch
                                      (nth 2 (plist-get (workbench-delivery--model plan data) :rows)))))))))

(ert-deftest delivery/removed-child-keeps-parent-and-visible-evidence-in-both-trees ()
  (test-delivery--work
    (let* ((a '(:id "A" :flow (:id "A" :name "Reporting" :limit 1) :state empty :wip 0))
           (b '(:id "B" :flow (:id "B" :name "Ingestion" :limit 1 :exception "Joint cutover")
                :state active :wip 2
                :focus (:key "WB-3" :state active :pace (:kind story :band violation :days 3)
                        :evidence (:dependency "Platform access"))))
           (model (list :name "Team" :rows (list a b) :freshness "Updated" :wip 2
                        :active 1 :team-limit 3)))
      (dolist (width '(50 140))
        (with-temp-buffer
          (let ((workbench-delivery--page 'overview)
                (workbench-delivery--selected "B")
                (workbench-delivery--target '("B" . "WB-9"))
                (workbench-delivery--expanded t)
                (workbench-delivery--model model))
            (cl-letf (((symbol-function 'window-body-width) (lambda (&rest _) width)))
              (workbench-delivery--render-text (selected-window)))
            (should (equal "B" (workbench-delivery--selection)))
            (should (equal "B" (get-text-property (point) 'delivery-row)))
            (should (equal "WB-3" (workbench-delivery--key)))
            (dolist (s '("Dependency" "Violation" "Joint cutover" "2/1"))
              (should (string-match-p (regexp-quote s) (buffer-string))))))))))

(ert-deftest delivery/a-nomination-that-left-the-queue-does-not-hide-the-remaining-stories ()
  (test-delivery--work
    (let* ((plan (workbench-delivery--change
                  (workbench-delivery--change (workbench-delivery--empty-plan) 'create "A" "One")
                  'next "A" "WB-1"))
           (data (test-delivery--snapshot :wip '((:key "WB-1"))
                                         :next '((:key "WB-2" :status "To Do" :summary "First")
                                                 (:key "WB-3" :status "To Do" :summary "Second"))))
           (row (car (plist-get (workbench-delivery--model plan data) :rows))))
      (should (equal "First" (workbench-delivery--next-label row)))
      (should (equal '("WB-2" "WB-3") (workbench-delivery--keys (plist-get row :candidates))))
      (should (equal "WB-1" (plist-get row :previous-choice)))
      (should (equal "WB-1" (plist-get (workbench-delivery--flow plan "A") :next)))
      (should-not (plist-get row :next))
      (should-not (plist-get row :items)))))

;;; test-delivery-model.el ends here
